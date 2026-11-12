import Foundation
import QuotaWakeCore

public enum QuotaWakeCLIError: Error, CustomStringConvertible, Equatable {
    case invalidProvider(String)
    case noProviderDetected
    case providerUnavailable(ToolKind, CLIResolutionStatus)
    case backgroundReadinessDisabled
    case daemonAlreadyRunning(Int32?)
    case unsupportedServicePlatform
    case serviceCommandFailed(String)
    case invalidConfiguration(String)

    public var description: String {
        switch self {
        case let .invalidProvider(value):
            return "unknown provider '\(value)'; expected claude or codex"
        case .noProviderDetected:
            return "no runnable Claude or Codex CLI was detected"
        case let .providerUnavailable(tool, status):
            return "\(tool.rawValue) is unavailable (\(status.rawValue)); run 'quotawake doctor'"
        case .backgroundReadinessDisabled:
            return "background readiness is disabled; run 'quotawake service install' or enable it in config"
        case let .daemonAlreadyRunning(pid):
            if let pid {
                return "a QuotaWake daemon is already running with pid \(pid)"
            }
            return "a QuotaWake daemon already appears to be running"
        case .unsupportedServicePlatform:
            return "background service installation is not supported on this platform yet"
        case let .serviceCommandFailed(message):
            return message
        case let .invalidConfiguration(message):
            return message
        }
    }
}

public struct ProviderSnapshot: Codable, Equatable {
    public let provider: String
    public let enabled: Bool
    public let cliStatus: String
    public let executablePath: String?
    public let confidence: String?
    public let classification: String?
    public let observedAt: Date?
    public let resetAt: Date?
    public let usedPercent: Double?
    public let weeklyUsedPercent: Double?
    public let summary: String?
}

public struct QuotaWakeStatusSnapshot: Codable, Equatable {
    public let version: String
    public let setupComplete: Bool
    public let backgroundReadinessEnabled: Bool
    public let paused: Bool
    public let activityMode: String
    public let configPath: String
    public let providers: [ProviderSnapshot]
    public let serviceState: String
}

public struct DoctorSnapshot: Codable, Equatable {
    public let ready: Bool
    public let configurationReady: Bool
    public let serviceState: String
    public let activityState: String
    public let authentication: String
    public let configDirectory: String
    public let providers: [ProviderSnapshot]
    public let problems: [String]
}

public struct SendSnapshot: Codable, Equatable {
    public let provider: String
    public let status: String
    public let exitCode: Int?
    public let durationMs: Int
    public let summary: String
}

public struct QuotaWakeCLIContext {
    public let paths: QuotaWakePaths
    public let settingsStore: SettingsStore
    public let logStore: RunLogStore
    public let quotaStateStore: QuotaWindowStateStore
    public let detector: CLIPathDetector
    public let now: () -> Date
    public let serviceStatus: () throws -> BackgroundServiceSnapshot
    public let activityStatus: () -> ActivityGateResult
    public let executionEnvironment: [String: String]

    public init(
        paths: QuotaWakePaths = QuotaWakePaths(),
        detector: CLIPathDetector = CLIPathDetector(),
        now: @escaping () -> Date = Date.init,
        serviceStatus: (() throws -> BackgroundServiceSnapshot)? = nil,
        activityStatus: @escaping () -> ActivityGateResult = { ActivityGate().evaluate() },
        executionEnvironment: [String: String] = [:]
    ) {
        self.paths = paths
        self.settingsStore = SettingsStore(paths: paths)
        self.logStore = RunLogStore(paths: paths)
        self.quotaStateStore = QuotaWindowStateStore(paths: paths)
        self.detector = detector
        self.now = now
        self.serviceStatus = serviceStatus ?? { try PlatformServiceManager(paths: paths).status() }
        self.activityStatus = activityStatus
        self.executionEnvironment = ["CLAUDE_CONFIG_DIR": ProfileStore.defaultDirectory(.claude), "CODEX_HOME": ProfileStore.defaultDirectory(.codex)].merging(executionEnvironment) { _, value in value }
    }

    public func parseProvider(_ raw: String?) throws -> ToolKind? {
        guard let raw, !raw.isEmpty else {
            return nil
        }
        guard let tool = ToolKind(rawValue: raw.lowercased()) else {
            throw QuotaWakeCLIError.invalidProvider(raw)
        }
        return tool
    }

    public func setup(
        providers: Set<ToolKind>? = nil,
        claudePath: String? = nil,
        codexPath: String? = nil,
        enableBackground: Bool = false
    ) throws -> QuotaWakeStatusSnapshot {
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("profiles.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("profile operation is busy; retry setup") }
        defer { lock.release() }
        var settings = try settingsStore.load()
        if let claudePath {
            settings.tools.claude.manualPath = claudePath
        }
        if let codexPath {
            settings.tools.codex.manualPath = codexPath
        }

        let requested = providers ?? Set(ToolKind.allCases)
        let profiles = try ProfileStore(paths: paths).load()
        var detectedCount = 0
        for tool in ToolKind.allCases {
            if profiles.contains(where: { $0.tool == tool && $0.configDirectory == ProfileStore.defaultDirectory(tool) }) {
                settings.tools[tool].enabled = false
                continue
            }
            guard requested.contains(tool) else {
                settings.tools[tool].enabled = false
                continue
            }
            let result = detector.resolve(tool: tool, manualPath: settings.tools[tool].manualPath)
            if result.status == .found {
                settings.tools[tool].enabled = true
                detectedCount += 1
            } else if providers != nil {
                throw QuotaWakeCLIError.providerUnavailable(tool, result.status)
            } else {
                settings.tools[tool].enabled = false
            }
        }
        let hasProfiles = !(try ProfileStore(paths: paths).load()).isEmpty
        let hasSources = !(try GatewaySourceStore(paths: paths).load()).isEmpty
        guard detectedCount > 0 || hasProfiles || hasSources else {
            throw QuotaWakeCLIError.noProviderDetected
        }

        settings.firstRunCompleted = true
        if enableBackground {
            settings.background.launchAtLoginEnabled = true
        }
        try settingsStore.save(settings)
        return try status()
    }

    public func status() throws -> QuotaWakeStatusSnapshot {
        let settings = try settingsStore.load()
        let providers = ToolKind.allCases.map { tool in
            providerSnapshot(tool: tool, settings: settings)
        }
        return QuotaWakeStatusSnapshot(
            version: QuotaWakeCore.currentVersion,
            setupComplete: settings.firstRunCompleted,
            backgroundReadinessEnabled: settings.background.launchAtLoginEnabled,
            paused: settings.readiness.paused,
            activityMode: settings.readiness.activeOnly ? "active-only" : "always",
            configPath: paths.settingsFile.path,
            providers: providers,
            serviceState: (try? serviceStatus().state.rawValue) ?? "unknown"
        )
    }

    public func doctor() throws -> DoctorSnapshot {
        let settings = try settingsStore.load()
        let providers = ToolKind.allCases.map { tool in
            providerSnapshot(tool: tool, settings: settings)
        }
        var problems: [String] = []
        if !settings.firstRunCompleted {
            problems.append("setup is incomplete; run 'quotawake setup'")
        }
        for provider in providers where provider.enabled && provider.cliStatus != CLIResolutionStatus.found.rawValue {
            problems.append("\(provider.provider): \(provider.cliStatus)")
        }
        let profiles = try ProfileStore(paths: paths).load()
        let sources = try GatewaySourceStore(paths: paths).load()
        do { try ProfileStore(paths: paths).validateOwnership(settings: settings) }
        catch { problems.append(String(describing: error)) }
        if !providers.contains(where: { $0.enabled }) && profiles.isEmpty && sources.isEmpty { problems.append("no account source is configured; run 'quotawake setup'") }
        for profile in profiles {
            let result = detector.resolve(tool: profile.tool, manualPath: profile.executablePath)
            if result.status != .found { problems.append("profile \(profile.id): CLI \(result.status.rawValue)") }
        }
        for source in sources {
            if !GatewayCredential.isConfigured(source) { problems.append("source \(source.id): management credential unavailable; use its protected key file for service access") }
            if source.keyEnvironment != nil && settings.background.launchAtLoginEnabled { problems.append("source \(source.id): terminal environment is not passed into the installed service; use an existing protected key-file reference for background observation") }
            let cache = try? GatewayCache(paths: paths).load(source.id)
            if cache?.instanceID != source.instanceID || cache?.state != "observed" || cache?.observedAt.map({ now().timeIntervalSince($0) > 600 }) ?? true {
                problems.append("source \(source.id): no fresh successful observation; run source refresh \(source.id)")
            }
        }
        let configurationReady = problems.isEmpty
        let hasAutomaticCLI = providers.contains(where: { $0.enabled }) || profiles.contains(where: { $0.mode == .automatic })
        let service = (try? serviceStatus().state.rawValue) ?? "unknown"
        if !settings.background.launchAtLoginEnabled { problems.append("background readiness is off; run 'quotawake service install'") }
        if service != "running" { problems.append("background service is \(service); run 'quotawake service status' or 'quotawake service start'") }
        if settings.readiness.paused && hasAutomaticCLI { problems.append("automatic readiness is paused; set readiness.paused false to resume") }
        let activity: String
        switch activityStatus() {
        case .active: activity = "active"
        case .idle: activity = "idle"
        case .activityUnavailable:
            activity = "unavailable"
            if settings.readiness.activeOnly && hasAutomaticCLI { problems.append("user activity cannot be checked; automatic sends remain blocked") }
        case .suppressedPowerState:
            activity = "suppressed"
            if hasAutomaticCLI { problems.append("power state currently suppresses automatic sends") }
        }
        #if os(Windows)
        if settings.readiness.activeOnly && hasAutomaticCLI {
            problems.append("automatic active-only sends are fail-closed on Windows in this preview")
        }
        #endif
        return DoctorSnapshot(
            ready: problems.isEmpty,
            configurationReady: configurationReady,
            serviceState: service,
            activityState: activity,
            authentication: "not_checked",
            configDirectory: paths.applicationSupportDirectory.path,
            providers: providers,
            problems: problems
        )
    }

    public func observe(provider: ToolKind? = nil) throws -> [ProviderSnapshot] {
        let settings = try settingsStore.load()
        let tools = selectedTools(provider, settings: settings)
        try validateSelectedTools(tools, settings: settings)
        guard try makePoller().observeNow(provider: provider) else {
            throw QuotaWakeCLIError.invalidConfiguration("another QuotaWake operation is already running")
        }

        return tools.map { providerSnapshot(tool: $0, settings: settings) }
    }

    public func send(provider: ToolKind? = nil) throws -> [SendSnapshot] {
        let settings = try settingsStore.load()
        let tools = selectedTools(provider, settings: settings)
        try validateSelectedTools(tools, settings: settings)
        return try makePoller().sendNow(provider: provider).map { entry in
            SendSnapshot(
                provider: entry.tool.rawValue,
                status: entry.status.rawValue,
                exitCode: entry.exitCode,
                durationMs: entry.durationMs,
                summary: entry.errorSummary ?? entry.stdoutSummary
            )
        }
    }

    public func logs(limit: Int) throws -> [RunLogEntry] {
        Array(try logStore.readAll().sorted { $0.startedAt > $1.startedAt }.prefix(max(0, limit)))
    }

    public func makePoller() -> QuotaReadinessPoller {
        let runner = ToolRunner(logStore: logStore, executionEnvironment: executionEnvironment)
        return QuotaReadinessPoller(
            paths: paths,
            settingsStore: settingsStore,
            logStore: logStore,
            quotaStateStore: quotaStateStore,
            commandsProvider: {
                let settings = (try? settingsStore.load()) ?? .default
                return ToolKind.allCases.map { tool in
                    detector.resolve(tool: tool, manualPath: settings.tools[tool].manualPath)
                }
            },
            runner: runner,
            quotaObserverProvider: { command, paths in
                guard command.status == .found, let binary = command.executableURL else { return nil }
                let environment = ProcessInfo.processInfo.environment.merging(executionEnvironment) { _, right in right }
                switch command.tool {
                case .claude: return ClaudeQuotaAdapter(executableURL: binary, runDirectory: paths.runDirectory, parentEnvironment: environment)
                case .codex: return CodexQuotaAdapter(executableURL: binary, runDirectory: paths.runDirectory, parentEnvironment: environment)
                }
            }
        )
    }

    public func updateConfiguration(key: String, value: String) throws -> AppSettings {
        let lock = ProcessFileLock(file: paths.applicationSupportDirectory.appendingPathComponent("profiles.lock"))
        guard try lock.acquire() else { throw AccountConfigurationError.invalid("profile operation is busy; retry configuration change") }
        defer { lock.release() }
        var settings = try settingsStore.load()
        switch key {
        case "prompt":
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw QuotaWakeCLIError.invalidConfiguration("prompt cannot be empty")
            }
            settings.prompt = value
        case "readiness.paused":
            settings.readiness.paused = try parseBoolean(value)
        case "readiness.active-only":
            settings.readiness.activeOnly = try parseBoolean(value)
        case "readiness.idle-seconds":
            guard let seconds = Int(value), (0...86_400).contains(seconds) else {
                throw QuotaWakeCLIError.invalidConfiguration("idle seconds must be an integer from 0 to 86400")
            }
            settings.readiness.idleThresholdSeconds = seconds
        case "readiness.cooldown-minutes":
            guard let minutes = Int(value), (0...10_080).contains(minutes) else {
                throw QuotaWakeCLIError.invalidConfiguration("cooldown minutes must be an integer from 0 to 10080")
            }
            settings.readiness.minimumSendCooldownMinutes = minutes
        case "background.enabled":
            settings.background.launchAtLoginEnabled = try parseBoolean(value)
        case "provider.claude.enabled":
            settings.tools.claude.enabled = try parseBoolean(value)
        case "provider.codex.enabled":
            settings.tools.codex.enabled = try parseBoolean(value)
        case "provider.claude.path":
            settings.tools.claude.manualPath = value.isEmpty ? nil : value
        case "provider.codex.path":
            settings.tools.codex.manualPath = value.isEmpty ? nil : value
        default:
            throw QuotaWakeCLIError.invalidConfiguration("unknown config key '\(key)'")
        }
        try ProfileStore(paths: paths).validateOwnership(settings: settings)
        try settingsStore.save(settings)
        return settings
    }

    private func selectedTools(_ provider: ToolKind?, settings: AppSettings) -> [ToolKind] {
        if let provider {
            return [provider]
        }
        return ToolKind.allCases.filter { settings.tools[$0].enabled }
    }

    private func validateSelectedTools(_ tools: [ToolKind], settings: AppSettings) throws {
        guard !tools.isEmpty else {
            throw QuotaWakeCLIError.noProviderDetected
        }
        for tool in tools {
            guard settings.tools[tool].enabled else {
                throw QuotaWakeCLIError.invalidConfiguration("\(tool.rawValue) is disabled in QuotaWake configuration")
            }
            let command = resolve(tool, settings: settings)
            guard command.status == .found else {
                throw QuotaWakeCLIError.providerUnavailable(tool, command.status)
            }
        }
    }

    private func resolve(_ tool: ToolKind, settings: AppSettings) -> ResolvedToolCommand {
        detector.resolve(tool: tool, manualPath: settings.tools[tool].manualPath)
    }

    private func providerSnapshot(tool: ToolKind, settings: AppSettings) -> ProviderSnapshot {
        let command = resolve(tool, settings: settings)
        let state = (try? quotaStateStore.load(tool: tool)) ?? nil
        return ProviderSnapshot(
            provider: tool.rawValue,
            enabled: settings.tools[tool].enabled,
            cliStatus: command.status.rawValue,
            executablePath: command.executableURL?.path,
            confidence: state?.confidence.rawValue,
            classification: state.map { classificationName($0.classification) },
            observedAt: state?.observedAt,
            resetAt: state?.resetAt,
            usedPercent: state?.usedPercent,
            weeklyUsedPercent: state?.weeklyUsedPercent,
            summary: state?.summary
        )
    }

    private func classificationName(_ classification: QuotaSourceClassification) -> String {
        switch classification {
        case .sent: return "sent"
        case .limitReached: return "limit_reached"
        case .authRequired: return "auth_required"
        case .apiBillingEnvPresent: return "api_billing_env_present"
        case .usageLimitNoReset: return "usage_limit_no_reset"
        case .quotaUnavailable: return "quota_unavailable"
        case .unknownFailure: return "unknown_failure"
        }
    }

    private func parseBoolean(_ raw: String) throws -> Bool {
        switch raw.lowercased() {
        case "true", "yes", "1", "on": return true
        case "false", "no", "0", "off": return false
        default:
            throw QuotaWakeCLIError.invalidConfiguration("expected a boolean value, got '\(raw)'")
        }
    }
}

public enum CLIJSON {
    public static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(data: try encoder.encode(value), encoding: .utf8) ?? "{}"
    }
}
