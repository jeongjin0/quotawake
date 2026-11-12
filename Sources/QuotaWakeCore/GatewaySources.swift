import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum GatewayKind: String, Codable, CaseIterable {
    case opencodex, cliproxy
    public var defaultEndpoint: String {
        switch self {
        case .opencodex: return "http://127.0.0.1:10100"
        case .cliproxy: return "http://127.0.0.1:8317"
        }
    }
}
public struct GatewaySource: Codable, Equatable, Identifiable {
    public let id: String
    public let kind: GatewayKind
    public let endpoint: String
    public let keyEnvironment: String?
    public let keyFile: String?
    public let instanceID: String
    public init(id: String, kind: GatewayKind, endpoint: String, keyEnvironment: String? = nil, keyFile: String? = nil) {
        self.id = id; self.kind = kind; self.endpoint = endpoint; self.keyEnvironment = keyEnvironment; self.keyFile = keyFile
        self.instanceID = UUID().uuidString
    }
    public func validate() throws {
        try ProfileStore.validateID(id)
        guard let url = URLComponents(string: endpoint), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else {
            throw AccountConfigurationError.invalid("gateway endpoint must be an explicit loopback http(s) origin, without credentials, path or query")
        }
        guard (keyEnvironment != nil) != (keyFile != nil) else { throw AccountConfigurationError.invalid("choose exactly one management key reference: key-env or key-file") }
        if let name = keyEnvironment, name.range(of: "^[A-Z][A-Z0-9_]{1,127}\\z", options: .regularExpression) == nil {
            throw AccountConfigurationError.invalid("key-env must name an environment variable; never pass a token as its value")
        }
        if let keyFile, !keyFile.hasPrefix("/") { throw AccountConfigurationError.invalid("key-file must be an absolute path to an existing private management-key file") }
    }
}

public struct GatewaySourceStore {
    public let paths: QuotaWakePaths
    public init(paths: QuotaWakePaths) { self.paths = paths }
    private var file: URL { paths.applicationSupportDirectory.appendingPathComponent("sources.json") }
    public func load() throws -> [GatewaySource] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let sources = try JSONDecoder().decode([GatewaySource].self, from: Data(contentsOf: file))
        for source in sources { try source.validate() }
        guard Set(sources.map(\.id)).count == sources.count else { throw AccountConfigurationError.invalid("duplicate source identifiers") }
        return sources
    }
    public func find(_ id: String) throws -> GatewaySource {
        guard let source = try load().first(where: { $0.id == id }) else { throw AccountConfigurationError.invalid("unknown source '\(id)'") }
        return source
    }
    public func add(_ source: GatewaySource) throws {
        try source.validate()
        try mutate { values in
            guard values.count < 32 else { throw AccountConfigurationError.invalid("at most 32 sources are supported") }
            guard !values.contains(where: { $0.id == source.id || ($0.kind == source.kind && $0.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == source.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) }) else {
                throw AccountConfigurationError.invalid("source identifier or endpoint is already registered")
            }
            values.append(source)
        }
    }
    public func remove(_ id: String) throws {
        try mutate { values in
            guard values.contains(where: { $0.id == id }) else { throw AccountConfigurationError.invalid("unknown source '\(id)'") }
            values.removeAll { $0.id == id }
        }
    }
    private func mutate(_ body: (inout [GatewaySource]) throws -> Void) throws {
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("sources.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("source settings are busy; retry") }
        defer { lock.release() }
        var values = try load(); try body(&values)
        try paths.createDirectories()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(values).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

public enum GatewayCredential {
    public static func read(_ source: GatewaySource, environment: [String: String] = ProcessInfo.processInfo.environment) throws -> String {
        let value: String
        if let name = source.keyEnvironment {
            guard let configured = environment[name], !configured.isEmpty else { throw AccountConfigurationError.invalid("management credential environment is unavailable; a protected key-file reference also works after terminal exit") }
            value = configured
        } else if let path = source.keyFile {
            let url = URL(fileURLWithPath: path)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let mode = attributes[.posixPermissions] as? Int, mode & 0o077 == 0,
                  ((attributes[.size] as? NSNumber)?.intValue ?? 8193) <= 8192 else {
                throw AccountConfigurationError.invalid("management key file must be a private regular file (chmod 600), at most 8 KiB")
            }
            #if !os(Windows)
            guard (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { throw AccountConfigurationError.invalid("management key file must belong to this OS user") }
            #endif
            value = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        } else { throw AccountConfigurationError.invalid("management credential reference is missing") }
        guard !value.isEmpty, value.count <= 8192, !value.contains("\n"), !value.contains("\r") else {
            throw AccountConfigurationError.invalid("invalid management credential; expected one token, not a provider auth export")
        }
        return value
    }
    public static func isConfigured(_ source: GatewaySource) -> Bool { (try? read(source)) != nil }
}

public struct AccountQuotaWindow: Codable, Equatable {
    public let kind: String
    public let usedPercent: Double?
    public let resetAt: Date?
    public let observedAt: Date?
    public let source: String
    public init(kind: String, usedPercent: Double?, resetAt: Date?, observedAt: Date?, source: String) {
        self.kind = kind; self.usedPercent = usedPercent; self.resetAt = resetAt; self.observedAt = observedAt; self.source = source
    }
}

public struct GatewayAccountView: Codable, Equatable, Identifiable {
    public let id: String
    public let sourceID: String
    public let provider: String
    public let label: String
    public let state: String
    public let executionOwner: String
    public let automationStatus: String
    public let supportsVerification: Bool
    public let windows: [AccountQuotaWindow]
}

/// Stored privately for targeted operations. Public status never emits upstream refs or filenames.
public struct CachedGatewayAccount: Codable {
    public let upstreamReference: String
    public let view: GatewayAccountView
}
public struct GatewayObservation: Codable {
    public let sourceID: String
    public let instanceID: String
    public var attemptedAt: Date
    public var observedAt: Date?
    public var state: String
    public var error: String?
    public var accounts: [CachedGatewayAccount]
}
public struct GatewayCache {
    public let paths: QuotaWakePaths
    public init(paths: QuotaWakePaths) { self.paths = paths }
    private func file(_ id: String) throws -> URL {
        try ProfileStore.validateID(id)
        return paths.applicationSupportDirectory.appendingPathComponent("Sources/\(id).json")
    }
    public func load(_ id: String) throws -> GatewayObservation? {
        let url = try file(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GatewayObservation.self, from: Data(contentsOf: url))
    }
    public func save(_ observation: GatewayObservation) throws {
        let url = try file(observation.sourceID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(observation).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
