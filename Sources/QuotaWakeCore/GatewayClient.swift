import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ManagementHTTPResult {
    public let status: Int
    public let data: Data
    public init(status: Int, data: Data) { self.status = status; self.data = data }
}

/// No redirects, ambient proxy, cookies, credential persistence, or unbounded bodies.
private final class ManagementTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let completed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var data = Data()
    private var status = 0
    private var failed = false
    private let limit = 2 * 1024 * 1024
    func run(_ request: URLRequest) throws -> ManagementHTTPResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        #if canImport(Darwin)
        configuration.connectionProxyDictionary = [:]
        #endif
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        task.resume()
        let finished = completed.wait(timeout: .now() + 11) == .success
        if !finished { task.cancel() }
        session.invalidateAndCancel()
        lock.lock(); defer { lock.unlock() }
        guard finished, !failed else { throw AccountConfigurationError.invalid("management request failed, timed out, redirected, or exceeded the response limit") }
        return ManagementHTTPResult(status: status, data: data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        lock.lock(); failed = true; lock.unlock()
        completionHandler(nil)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let allowed = response.expectedContentLength <= Int64(limit)
        if !allowed { failed = true }
        lock.unlock()
        completionHandler(allowed ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        lock.lock()
        let allowed = data.count + chunk.count <= limit
        if allowed { data.append(chunk) } else { failed = true }
        lock.unlock()
        if !allowed { dataTask.cancel() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); if error != nil { failed = true }; lock.unlock()
        completed.signal()
    }
}

public struct GatewayVerification: Codable {
    public let sourceID: String
    public let accountID: String
    public let inferenceVerified: Bool
    public let windowConfirmed: Bool
    public let message: String
}

public struct GatewayClient {
    public typealias Transport = (URLRequest) throws -> ManagementHTTPResult
    public let paths: QuotaWakePaths
    private let transport: Transport
    private let credentials: (GatewaySource) throws -> String
    private let now: () -> Date
    public init(paths: QuotaWakePaths, transport: Transport? = nil, credentials: @escaping (GatewaySource) throws -> String = { try GatewayCredential.read($0) }, now: @escaping () -> Date = Date.init) {
        self.paths = paths; self.transport = transport ?? { try ManagementTransfer().run($0) }; self.credentials = credentials; self.now = now
    }
    @discardableResult
    public func refresh(_ source: GatewaySource, minimumAge: TimeInterval = 0) throws -> GatewayObservation {
        try source.validate()
        let configurationLock = try sourceLock(source)
        defer { configurationLock.release() }
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("Sources/\(source.id).lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("source observation is busy; retry") }
        defer { lock.release() }
        let cache = GatewayCache(paths: paths)
        let old = (try? cache.load(source.id)).flatMap { $0.instanceID == source.instanceID ? $0 : nil }
        if let old, now().timeIntervalSince(old.attemptedAt) < minimumAge { return old }
        var result = GatewayObservation(sourceID: source.id, instanceID: source.instanceID, attemptedAt: now(), observedAt: old?.observedAt, state: "unavailable", error: nil, accounts: old?.accounts ?? [])
        do {
            let route = source.kind == .opencodex ? "/api/quota-pool" : "/v8/management/credentials"
            let payload = try request(source, route: route)
            result.accounts = try decode(payload, source: source, previous: old?.accounts ?? [])
            result.observedAt = now(); result.state = "observed"
        } catch {
            // Never persist upstream bodies, errors, emails, filenames, or credential values.
            result.error = "source unavailable; check its management endpoint, version and credential reference"
        }
        try cache.save(result)
        return result
    }
    public func verify(_ source: GatewaySource, accountID: String, confirmUsage: Bool) throws -> GatewayVerification {
        guard confirmUsage else { throw AccountConfigurationError.invalid("verification sends a minimal inference request; repeat with --confirm-usage to acknowledge usage") }
        guard source.kind == .cliproxy else { throw AccountConfigurationError.invalid("OpenCodex owns account activation; QuotaWake only observes this source") }
        let configurationLock = try sourceLock(source)
        defer { configurationLock.release() }
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("Sources/\(source.id).lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("source operation is busy; retry") }
        defer { lock.release() }
        let cache = try GatewayCache(paths: paths).load(source.id)
        guard let cache, cache.instanceID == source.instanceID, cache.state == "observed", let observed = cache.observedAt, now().timeIntervalSince(observed) < 300,
              let account = cache.accounts.first(where: { $0.view.id == accountID }), account.view.supportsVerification else {
            throw AccountConfigurationError.invalid("refresh this source, then select a current account ID that supports verification")
        }
        // auth_index is an opaque credential selector, never an account label or guessed ID.
        let body = try JSONSerialization.data(withJSONObject: ["auth_index": account.upstreamReference])
        let payload = try request(source, route: "/v8/management/credentials/verify", body: body)
        guard let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any], object["verified"] as? Bool == true else {
            throw AccountConfigurationError.invalid("inference verification was not confirmed by CLIProxy; quota-window state remains unknown")
        }
        return GatewayVerification(sourceID: source.id, accountID: accountID, inferenceVerified: true, windowConfirmed: false,
            message: "Inference completed. A new quota window is not confirmed; local cooldown clearing is not a provider reset.")
    }
    private func request(_ source: GatewaySource, route: String, body: Data? = nil) throws -> Data {
        try source.validate()
        guard let url = URL(string: source.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + route) else { throw AccountConfigurationError.invalid("invalid management origin") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("Bearer \(try credentials(source))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body { request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let response = try transport(request)
        guard (200..<300).contains(response.status), response.data.count <= 2 * 1024 * 1024 else { throw AccountConfigurationError.invalid("management response was not successful") }
        return response.data
    }
    private func sourceLock(_ source: GatewaySource) throws -> ProcessFileLock {
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("sources.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("source settings are busy; retry") }
        do {
            guard try GatewaySourceStore(paths: paths).find(source.id).instanceID == source.instanceID else { throw AccountConfigurationError.invalid("source registration changed; reload its configuration") }
        } catch { lock.release(); throw error }
        return lock
    }
    public func decode(_ data: Data, source: GatewaySource, previous: [CachedGatewayAccount] = []) throws -> [CachedGatewayAccount] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AccountConfigurationError.invalid("invalid management response") }
        let entries: [[String: Any]]
        if source.kind == .opencodex {
            guard object["schema"] as? String == "ocx.quota-pool/1", let providers = object["providers"] as? [[String: Any]] else { throw AccountConfigurationError.invalid("unsupported OpenCodex quota-pool schema") }
            entries = providers.flatMap { $0["accounts"] as? [[String: Any]] ?? [] }
        } else {
            guard let files = object["files"] as? [[String: Any]] else { throw AccountConfigurationError.invalid("unsupported CLIProxy credential schema") }
            entries = files
        }
        guard entries.count <= 1000 else { throw AccountConfigurationError.invalid("too many accounts in management response") }
        var seen = Set<String>()
        return try entries.map { entry in
            let refKey = source.kind == .opencodex ? "accountRef" : "auth_index"
            guard let reference = entry[refKey] as? String, !reference.isEmpty, reference.count <= 512, seen.insert(reference).inserted else { throw AccountConfigurationError.invalid("missing or duplicate account references") }
            let old = previous.first { $0.upstreamReference == reference }
            let id = old?.view.id ?? "a-" + UUID().uuidString.lowercased().prefix(12)
            let provider = safeWord(entry["provider"] as? String ?? entry["type"] as? String ?? "unknown")
            var windows: [AccountQuotaWindow] = []
            var state = "unknown"
            if source.kind == .opencodex {
                let incoming = entry["state"] as? String ?? "unknown"
                state = ["available", "exhausted", "paused", "reauth", "unknown"].contains(incoming) ? incoming : "unknown"
                for window in entry["windows"] as? [[String: Any]] ?? [] {
                    let percent = (window["usedPercent"] as? NSNumber)?.doubleValue
                    let evidence = window["source"] as? String ?? "unknown"
                    windows.append(AccountQuotaWindow(kind: safeWord(window["kind"] as? String ?? "custom"),
                        usedPercent: percent.flatMap { $0.isFinite && (0...100).contains($0) ? $0 : nil },
                        resetAt: date(window["resetsAt"]), observedAt: date(window["observedAt"]),
                        source: ["measured", "header", "estimated"].contains(evidence) ? evidence : "unknown"))
                }
            } else {
                // CLIProxy's passive signals are provider-specific, not a universal quota percentage.
                // Deliberately keep windows unknown until a typed provider contract is implemented.
                if entry["disabled"] as? Bool == true { state = "paused" }
                else if entry["requires_sign_in"] as? Bool == true { state = "reauth" }
                else if entry["quota_blocked"] as? Bool == true { state = "exhausted" }
            }
            return CachedGatewayAccount(upstreamReference: reference, view: GatewayAccountView(id: String(id), sourceID: source.id, provider: provider,
                label: "\(provider) \(id)", state: state, executionOwner: source.kind.rawValue,
                automationStatus: source.kind == .opencodex ? "source_owned_not_reported" : "observe_only",
                supportsVerification: source.kind == .cliproxy && ["claude", "codex"].contains(provider), windows: windows))
        }
    }
    private func safeWord(_ value: String) -> String {
        value.range(of: "^[a-zA-Z0-9_-]{1,40}\\z", options: .regularExpression) == nil ? "unknown" : value.lowercased()
    }
    private func date(_ value: Any?) -> Date? {
        guard let value = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: value)
    }
}
