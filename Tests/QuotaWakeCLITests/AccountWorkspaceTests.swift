import Foundation
import XCTest
@testable import QuotaWakeCLI
@testable import QuotaWakeCore

final class AccountWorkspaceTests: XCTestCase {
    func testProfilesHaveIndependentQuotaAndRootPauseApplies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuotaWakeWorkspace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = QuotaWakePaths(applicationSupportDirectory: root.appendingPathComponent("state"))
        var settings = AppSettings.default
        settings.firstRunCompleted = true; settings.tools.claude.enabled = false; settings.tools.codex.enabled = false
        settings.background.launchAtLoginEnabled = true; settings.readiness.paused = true
        try SettingsStore(paths: paths).save(settings)
        let store = ProfileStore(paths: paths)
        for name in ["work", "personal"] {
            let auth = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: auth, withIntermediateDirectories: true)
            let profile = try store.add(CLIProfile(id: name, tool: .claude, configDirectory: auth.path, mode: .automatic))
            let percent: Double = name == "work" ? 100 : 25
            try QuotaWindowStateStore(paths: store.paths(for: profile)).save(QuotaWindowState(tool: .claude, source: .claudeUsageProbe,
                confidence: .exactReset, classification: .limitReached(resetAt: Date().addingTimeInterval(500)), observedAt: Date(),
                resetAt: Date().addingTimeInterval(500), usedPercent: percent, summary: "fixture"))
        }
        let context = QuotaWakeCLIContext(paths: paths)
        let rows = try context.accounts()
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.id == "work" }?.windows[0].usedPercent, 100)
        XCTAssertEqual(rows.first { $0.id == "personal" }?.windows[0].usedPercent, 25)
        XCTAssertEqual(Set(rows.map(\.executionOwner)), ["quotawake"])
    }
    func testCLIParsesNewFlowsAndKeepsVerificationExplicit() throws {
        XCTAssertNoThrow(try QuotaWakeCommand.parseAsRoot(["tui", "--once"]))
        XCTAssertNoThrow(try QuotaWakeCommand.parseAsRoot(["profile", "add", "work", "--tool", "claude", "--config-dir", "/tmp/work"]))
        XCTAssertNoThrow(try QuotaWakeCommand.parseAsRoot(["source", "add", "pool", "--kind", "opencodex", "--endpoint", "http://localhost:3456", "--key-env", "OCX_ADMIN_KEY"]))
        XCTAssertNoThrow(try QuotaWakeCommand.parseAsRoot(["source", "add", "pool", "--kind", "opencodex", "--key-env", "OCX_ADMIN_KEY"]))
        XCTAssertNoThrow(try QuotaWakeCommand.parseAsRoot(["source", "verify", "pool", "a-test", "--confirm-usage"]))
        XCTAssertNoThrow(try QuotaWakeCommand.parseAsRoot(["setup", "--interactive"]))
    }
    func testGatewayOnlySetupRequiresSourceAndDisablesDefaultAccounts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuotaWakeSourceSetup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = QuotaWakePaths(applicationSupportDirectory: root)
        let context = QuotaWakeCLIContext(paths: paths, detector: CLIPathDetector(homeDirectory: root, commonBinDirectories: [], environment: [:]))
        XCTAssertThrowsError(try context.setup(providers: []))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.settingsFile.path))
        try GatewaySourceStore(paths: paths).add(GatewaySource(id: "pool", kind: .opencodex, endpoint: GatewayKind.opencodex.defaultEndpoint, keyEnvironment: "FIXTURE_KEY"))
        let result = try context.setup(providers: [])
        XCTAssertTrue(result.setupComplete)
        XCTAssertTrue(result.providers.allSatisfy { !$0.enabled })
        XCTAssertFalse(result.backgroundReadinessEnabled)
        XCTAssertThrowsError(try Setup.parse(["--sources-only", "--providers", "claude"]))
        XCTAssertThrowsError(try Setup.parse(["--sources-only", "--interactive"]))
    }
    func testObserverOnlyDoctorDoesNotRequireActivityButNeedsFreshSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("QuotaWakeObserver-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = QuotaWakePaths(applicationSupportDirectory: root)
        var settings = AppSettings.default
        settings.firstRunCompleted = true; settings.tools.claude.enabled = false; settings.tools.codex.enabled = false
        settings.background.launchAtLoginEnabled = true
        try SettingsStore(paths: paths).save(settings)
        let key = root.appendingPathComponent("fixture-key")
        try "fixture".write(to: key, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key.path)
        let source = GatewaySource(id: "proxy", kind: .cliproxy, endpoint: "http://127.0.0.1:9234", keyFile: key.path)
        try GatewaySourceStore(paths: paths).add(source)
        let context = QuotaWakeCLIContext(paths: paths, serviceStatus: { BackgroundServiceSnapshot(platform: "test", state: .running, definitionPath: nil, pid: 123) }, activityStatus: { .activityUnavailable })
        XCTAssertFalse(try context.doctor().ready)
        _ = try GatewayClient(paths: paths, transport: { _ in ManagementHTTPResult(status: 200, data: Data(#"{"files":[]}"#.utf8)) }).refresh(source)
        XCTAssertTrue(try context.doctor().ready)
        let pool = GatewaySource(id: "pool", kind: .opencodex, endpoint: "http://127.0.0.1:9234", keyFile: key.path)
        try GatewaySourceStore(paths: paths).add(pool)
        _ = try GatewayClient(paths: paths, transport: { _ in ManagementHTTPResult(status: 200, data: Data(#"{"schema":"ocx.quota-pool/1","providers":[{"accounts":[{"provider":"openai","accountRef":"opaque","state":"available","windows":[{"kind":"weekly","usedPercent":50,"source":"measured","observedAt":"2020-01-01T00:00:00Z"}]}]}]}"#.utf8)) }).refresh(pool)
        let row = try XCTUnwrap(context.accounts().first { $0.source == "pool" })
        XCTAssertTrue(row.stale, "a fresh HTTP response cannot make old provider quota evidence fresh")
        XCTAssertTrue(row.reason.contains("Source responded"))
    }
}
