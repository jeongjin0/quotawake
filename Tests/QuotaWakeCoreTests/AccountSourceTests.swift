import Foundation
import XCTest
@testable import QuotaWakeCore

final class AccountSourceTests: XCTestCase {
    func testProfilesIsolateStateAndRejectDuplicateAuthContexts() throws {
        let f = try AccountFixture(); defer { f.cleanup() }
        let store = ProfileStore(paths: f.paths)
        let one = try store.add(CLIProfile(id: "work", tool: .claude, configDirectory: f.auth.path))
        XCTAssertEqual(one.mode, .observeOnly)
        XCTAssertEqual(one.executionEnvironment["CLAUDE_CONFIG_DIR"], f.auth.path)
        XCTAssertThrowsError(try store.add(CLIProfile(id: "copy", tool: .claude, configDirectory: f.auth.path)))
        let other = f.root.appendingPathComponent("other-auth")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let two = try store.add(CLIProfile(id: "personal", tool: .claude, configDirectory: other.path))
        XCTAssertNotEqual(store.paths(for: one).runDirectory, store.paths(for: two).runDirectory)
        XCTAssertNotEqual(store.paths(for: one).quotaStateDirectory, store.paths(for: two).quotaStateDirectory)
        _ = try store.setMode("work", mode: .automatic)
        XCTAssertTrue(try SettingsStore(paths: store.paths(for: one)).load().background.launchAtLoginEnabled)
        XCTAssertFalse(try SettingsStore(paths: store.paths(for: two)).load().background.launchAtLoginEnabled)
        try store.remove("work")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.paths(for: one).settingsFile.path))
        XCTAssertThrowsError(try store.add(CLIProfile(id: "work", tool: .codex, configDirectory: f.auth.path)))
        XCTAssertNoThrow(try store.add(CLIProfile(id: "work", tool: .claude, configDirectory: f.auth.path)))
    }
    func testUnsafeIDsAndRemoteOrCredentialBearingOriginsAreRejected() throws {
        for id in ["../escape", "Work", "a/b", "", "a\n"] { XCTAssertThrowsError(try ProfileStore.validateID(id)) }
        for origin in ["https://example.com", "http://localhost.evil.test", "http://user:key@localhost:123", "http://127.0.0.1/path", "http://127.0.0.1?key=value", "file:///tmp/a"] {
            XCTAssertThrowsError(try GatewaySource(id: "pool", kind: .opencodex, endpoint: origin, keyEnvironment: "TEST_KEY").validate())
        }
        XCTAssertNoThrow(try GatewaySource(id: "pool", kind: .opencodex, endpoint: "http://127.0.0.1:1234", keyEnvironment: "TEST_KEY").validate())
    }
    func testPrivateCredentialReferencesRejectWorldReadableFiles() throws {
        let f = try AccountFixture(); defer { f.cleanup() }
        let file = f.root.appendingPathComponent("management-key")
        try "fixture-token\n".write(to: file, atomically: true, encoding: .utf8)
        let source = GatewaySource(id: "pool", kind: .opencodex, endpoint: "http://localhost:1234", keyFile: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertThrowsError(try GatewayCredential.read(source))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(try GatewayCredential.read(source), "fixture-token")
    }
    func testOpenCodexPreservesUnknownWindowsStableIDsAndEvidence() throws {
        let f = try AccountFixture(); defer { f.cleanup() }
        let source = f.source(.opencodex)
        let client = GatewayClient(paths: f.paths)
        let payload = Data(#"{"schema":"ocx.quota-pool/1","providers":[{"accounts":[{"provider":"openai","accountRef":"opaque-one","label":"private@example.com","state":"available","windows":[{"kind":"burst_5h","usedPercent":0,"source":"measured","observedAt":"2026-11-12T10:00:00Z","resetsAt":"2026-11-12T15:00:00Z"},{"kind":"weekly","source":"estimated","observedAt":"2026-11-12T10:00:00Z"}]}]}]}"#.utf8)
        let first = try client.decode(payload, source: source)
        let next = try client.decode(payload, source: source, previous: first)
        XCTAssertEqual(first[0].view.id, next[0].view.id)
        XCTAssertEqual(first[0].view.windows[0].usedPercent, 0)
        XCTAssertNil(first[0].view.windows[1].usedPercent)
        XCTAssertEqual(first[0].view.automationStatus, "source_owned_not_reported")
        XCTAssertFalse(first[0].view.supportsVerification)
        XCTAssertFalse(first[0].view.label.contains("@"))
        XCTAssertThrowsError(try client.decode(Data(#"{"schema":"v-next","providers":[]}"#.utf8), source: source))
    }
    func testPassiveRefreshNeverVerifiesAndUnavailableSourceRetainsDatedObservation() throws {
        let f = try AccountFixture(); defer { f.cleanup() }
        let source = f.source(.cliproxy); try GatewaySourceStore(paths: f.paths).add(source)
        var requests: [String] = []
        let good = GatewayClient(paths: f.paths, transport: { request in
            requests.append(request.url!.path)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-token")
            return ManagementHTTPResult(status: 200, data: Data(#"{"files":[{"auth_index":"opaque-index","provider":"codex","email":"private@example.com","access_token":"SHOULD-NOT-PERSIST","status_message":"private text","quota_blocked":false}]}"#.utf8))
        }, credentials: { _ in "fixture-token" })
        let initial = try good.refresh(source)
        XCTAssertEqual(requests, ["/v8/management/credentials"])
        XCTAssertEqual(initial.accounts[0].view.state, "unknown")
        XCTAssertTrue(initial.accounts[0].view.windows.isEmpty)
        let bad = GatewayClient(paths: f.paths, transport: { _ in throw AccountConfigurationError.invalid("SECRET-UPSTREAM-ERROR") }, credentials: { _ in "fixture-token" })
        let failed = try bad.refresh(source)
        XCTAssertEqual(failed.state, "unavailable")
        XCTAssertEqual(try XCTUnwrap(failed.observedAt).timeIntervalSince1970, try XCTUnwrap(initial.observedAt).timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(failed.accounts[0].view.id, initial.accounts[0].view.id)
        let encoded = try String(contentsOf: f.paths.applicationSupportDirectory.appendingPathComponent("Sources/pool.json"), encoding: .utf8)
        for forbidden in ["SHOULD-NOT-PERSIST", "private@example.com", "SECRET-UPSTREAM-ERROR", "fixture-token", "private text"] { XCTAssertFalse(encoded.contains(forbidden)) }
    }
    func testVerificationRequiresUsageAcknowledgementPinsAccountAndNeverClaimsWindow() throws {
        let f = try AccountFixture(); defer { f.cleanup() }
        let source = f.source(.cliproxy); try GatewaySourceStore(paths: f.paths).add(source)
        var posts = 0
        let client = GatewayClient(paths: f.paths, transport: { request in
            if request.httpMethod == "POST" {
                posts += 1
                XCTAssertEqual(request.url!.path, "/v8/management/credentials/verify")
                let object = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
                XCTAssertEqual(object, ["auth_index": "opaque-index"])
                return ManagementHTTPResult(status: 200, data: Data(#"{"verified":true,"credential":{"token":"not-stored"}}"#.utf8))
            }
            return ManagementHTTPResult(status: 200, data: Data(#"{"files":[{"auth_index":"opaque-index","provider":"codex"}]}"#.utf8))
        }, credentials: { _ in "fixture-token" })
        let observed = try client.refresh(source)
        let id = observed.accounts[0].view.id
        XCTAssertThrowsError(try client.verify(source, accountID: id, confirmUsage: false))
        XCTAssertEqual(posts, 0)
        let result = try client.verify(source, accountID: id, confirmUsage: true)
        XCTAssertTrue(result.inferenceVerified)
        XCTAssertFalse(result.windowConfirmed)
        XCTAssertEqual(posts, 1)
        let store = GatewaySourceStore(paths: f.paths)
        try store.remove("pool")
        let replacement = f.source(.cliproxy); try store.add(replacement)
        XCTAssertThrowsError(try client.verify(source, accountID: id, confirmUsage: true))
        XCTAssertThrowsError(try client.verify(replacement, accountID: id, confirmUsage: true))
        XCTAssertEqual(posts, 1)
    }
}
private struct AccountFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuotaWakeAccounts-\(UUID().uuidString)")
    let paths: QuotaWakePaths
    let auth: URL
    init() throws {
        paths = QuotaWakePaths(applicationSupportDirectory: root.appendingPathComponent("state"))
        auth = root.appendingPathComponent("auth")
        try FileManager.default.createDirectory(at: auth, withIntermediateDirectories: true)
        try SettingsStore(paths: paths).save(.default)
    }
    func source(_ kind: GatewayKind) -> GatewaySource { GatewaySource(id: "pool", kind: kind, endpoint: "http://127.0.0.1:9234", keyEnvironment: "FIXTURE_KEY") }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}
