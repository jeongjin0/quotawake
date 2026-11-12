import Foundation

public enum ProfileMode: String, Codable, CaseIterable { case observeOnly = "observe-only", automatic }
public struct CLIProfile: Codable, Equatable, Identifiable {
    public let id: String
    public let tool: ToolKind
    public let configDirectory: String
    public var executablePath: String?
    public var mode: ProfileMode
    public init(id: String, tool: ToolKind, configDirectory: String, executablePath: String? = nil, mode: ProfileMode = .observeOnly) {
        self.id = id; self.tool = tool; self.configDirectory = configDirectory; self.executablePath = executablePath; self.mode = mode
    }
    public var executionEnvironment: [String: String] {
        [tool == .claude ? "CLAUDE_CONFIG_DIR" : "CODEX_HOME": configDirectory]
    }
}

public enum AccountConfigurationError: Error, CustomStringConvertible {
    case invalid(String)
    public var description: String { if case let .invalid(message) = self { return message }; return "invalid account configuration" }
}

public struct ProfileStore {
    public let paths: QuotaWakePaths
    public init(paths: QuotaWakePaths) { self.paths = paths }
    public var file: URL { paths.applicationSupportDirectory.appendingPathComponent("profiles.json") }
    public func load() throws -> [CLIProfile] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let values = try JSONDecoder().decode([CLIProfile].self, from: Data(contentsOf: file))
        for value in values {
            try Self.validateID(value.id)
            guard !value.id.hasPrefix("default-") else { throw AccountConfigurationError.invalid("profile names beginning default- are reserved") }
            guard value.configDirectory.hasPrefix("/") else { throw AccountConfigurationError.invalid("profile config directory must be absolute") }
        }
        guard Set(values.map(\.id)).count == values.count else { throw AccountConfigurationError.invalid("duplicate profile identifiers in profiles.json") }
        let contexts = values.map { "\($0.tool.rawValue):\(URL(fileURLWithPath: $0.configDirectory).resolvingSymlinksInPath().path)" }
        guard Set(contexts).count == values.count else { throw AccountConfigurationError.invalid("duplicate CLI authentication contexts in profiles.json") }
        return values
    }
    public func paths(for profile: CLIProfile) -> QuotaWakePaths {
        QuotaWakePaths(applicationSupportDirectory: paths.applicationSupportDirectory.appendingPathComponent("Accounts/\(profile.id)"))
    }
    public func find(_ id: String) throws -> CLIProfile {
        guard let profile = try load().first(where: { $0.id == id }) else { throw AccountConfigurationError.invalid("unknown profile '\(id)'") }
        return profile
    }
    public func withOperation<T>(_ body: () throws -> T) throws -> T {
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("profiles.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("profile operation is busy; retry") }
        defer { lock.release() }
        return try body()
    }
    @discardableResult
    public func add(_ input: CLIProfile) throws -> CLIProfile {
        try Self.validateID(input.id)
        guard !input.id.hasPrefix("default-") else { throw AccountConfigurationError.invalid("profile names beginning default- are reserved") }
        let config = URL(fileURLWithPath: (input.configDirectory as NSString).expandingTildeInPath).resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: config.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AccountConfigurationError.invalid("config directory must already exist; log in using the official CLI first")
        }
        let profile = CLIProfile(id: input.id, tool: input.tool, configDirectory: config.path, executablePath: input.executablePath, mode: input.mode)
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("profiles.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("profile settings are busy; retry") }
        defer { lock.release() }
        var values = try load()
        guard values.count < 32 else { throw AccountConfigurationError.invalid("at most 32 profiles are supported") }
        guard !values.contains(where: { $0.id == profile.id }) else { throw AccountConfigurationError.invalid("profile already exists; use profile mode or remove it first") }
        guard !values.contains(where: { $0.tool == profile.tool && $0.configDirectory == profile.configDirectory }) else {
            throw AccountConfigurationError.invalid("this CLI authentication context is already registered under another profile")
        }
        let defaultDirectory = Self.defaultDirectory(profile.tool)
        let parentSettings = try SettingsStore(paths: paths).load()
        if profile.configDirectory == defaultDirectory && parentSettings.tools[profile.tool].enabled {
            throw AccountConfigurationError.invalid("this context is already the default \(profile.tool.rawValue) account; disable provider.\(profile.tool.rawValue).enabled before registering it")
        }
        let childPaths = paths(for: profile)
        let binding = childPaths.applicationSupportDirectory.appendingPathComponent("profile.json")
        if FileManager.default.fileExists(atPath: childPaths.applicationSupportDirectory.path) {
            guard let data = try? Data(contentsOf: binding), let previous = try? JSONDecoder().decode(CLIProfile.self, from: data),
                  previous.tool == profile.tool, previous.configDirectory == profile.configDirectory else {
                throw AccountConfigurationError.invalid("this name retains another authentication context's history; choose a new profile name")
            }
        }
        var settings = parentSettings
        settings.firstRunCompleted = true
        for tool in ToolKind.allCases { settings.tools[tool].enabled = tool == profile.tool }
        settings.tools[profile.tool].manualPath = profile.executablePath
        settings.background.launchAtLoginEnabled = profile.mode == .automatic
        try SettingsStore(paths: childPaths).save(settings)
        try JSONEncoder().encode(profile).write(to: binding, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: binding.path)
        values.append(profile)
        try save(values)
        return profile
    }
    @discardableResult
    public func setMode(_ id: String, mode: ProfileMode) throws -> CLIProfile {
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("profiles.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("profile settings are busy; retry") }
        defer { lock.release() }
        var values = try load()
        guard let index = values.firstIndex(where: { $0.id == id }) else { throw AccountConfigurationError.invalid("unknown profile '\(id)'") }
        let previous = values[index]
        values[index].mode = mode
        var settings = try SettingsStore(paths: paths(for: previous)).load()
        let oldSettings = settings
        settings.background.launchAtLoginEnabled = mode == .automatic
        try SettingsStore(paths: paths(for: previous)).save(settings)
        do { try save(values) } catch { try? SettingsStore(paths: paths(for: previous)).save(oldSettings); throw error }
        return values[index]
    }
    public func remove(_ id: String) throws {
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("profiles.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("profile settings are busy; retry") }
        defer { lock.release() }
        let values = try load()
        guard values.contains(where: { $0.id == id }) else { throw AccountConfigurationError.invalid("unknown profile '\(id)'") }
        try save(values.filter { $0.id != id })
        // The inactive namespace and its logs are deliberately retained for rollback.
    }
    private func save(_ values: [CLIProfile]) throws {
        try paths.createDirectories()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(values).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    public static func validateID(_ value: String) throws {
        guard value.range(of: "^[a-z][a-z0-9-]{0,31}\\z", options: .regularExpression) != nil else {
            throw AccountConfigurationError.invalid("use an identifier of 1–32 lowercase letters, digits or hyphens, starting with a letter")
        }
    }
    public static func defaultDirectory(_ tool: ToolKind) -> String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(tool == .claude ? ".claude" : ".codex").resolvingSymlinksInPath().path
    }
    public func validateOwnership(settings: AppSettings) throws {
        for profile in try load() where settings.tools[profile.tool].enabled && URL(fileURLWithPath: profile.configDirectory).resolvingSymlinksInPath().path == Self.defaultDirectory(profile.tool) {
            throw AccountConfigurationError.invalid("profile \(profile.id) duplicates an enabled default account; disable provider.\(profile.tool.rawValue).enabled")
        }
    }
}
