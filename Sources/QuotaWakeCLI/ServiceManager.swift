import Foundation
import QuotaWakeCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum BackgroundServiceState: String, Codable {
    case running, stopped, unknown
    case notInstalled = "not_installed"
}

public struct BackgroundServiceSnapshot: Codable {
    public let platform: String
    public let state: BackgroundServiceState
    public let definitionPath: String?
    public let pid: Int32?
    public let detail: String?

    public init(platform: String, state: BackgroundServiceState, definitionPath: String?, pid: Int32? = nil, detail: String? = nil) {
        self.platform = platform; self.state = state; self.definitionPath = definitionPath
        self.pid = pid; self.detail = detail
    }
}

public enum ServicePlatform: String {
    case macOS = "macos-launchd", linux = "linux-systemd-user", windows = "windows-task-scheduler"
    public static var current: ServicePlatform {
        #if os(macOS)
        return .macOS
        #elseif os(Windows)
        return .windows
        #else
        return .linux
        #endif
    }
}

public struct ServiceCommandResult {
    public let exitCode: Int
    public let output: String
    public init(exitCode: Int, output: String = "") { self.exitCode = exitCode; self.output = output }
}

public struct PlatformServiceManager {
    public typealias CommandRunner = (String, [String]) throws -> ServiceCommandResult
    private let executableURL: URL
    private let paths: QuotaWakePaths
    private let homeDirectory: URL
    private let platform: ServicePlatform
    private let commandRunner: CommandRunner
    private let processAlive: (Int32) -> Bool
    private let allowTransientExecutable: Bool
    private let environment: [String: String]
    private let fileManager = FileManager.default

    public init(executableURL: URL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL,
                paths: QuotaWakePaths = QuotaWakePaths(), homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
                platform: ServicePlatform = .current, allowTransientExecutable: Bool = false,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                commandRunner: @escaping CommandRunner = PlatformServiceManager.execute,
                processAlive: @escaping (Int32) -> Bool = PlatformServiceManager.isProcessAlive) {
        self.executableURL = executableURL.resolvingSymlinksInPath()
        self.paths = paths; self.homeDirectory = homeDirectory; self.platform = platform
        self.commandRunner = commandRunner; self.processAlive = processAlive
        self.allowTransientExecutable = allowTransientExecutable
        self.environment = environment
    }

    // A custom state root gets its own job, so a QA/profile install cannot replace the main service.
    public var serviceIdentifier: String {
        let canonical = paths.applicationSupportDirectory.resolvingSymlinksInPath().path
        let standard = QuotaWakePaths(environment: [:], homeDirectory: homeDirectory).applicationSupportDirectory.resolvingSymlinksInPath().path
        guard canonical != standard else { return "com.jeongjin.quotawake.cli" }
        var digest: UInt64 = 14695981039346656037
        for byte in canonical.utf8 { digest = (digest ^ UInt64(byte)) &* 1099511628211 }
        return "com.jeongjin.quotawake.cli." + String(digest, radix: 16)
    }

    public var definitionURL: URL {
        switch platform {
        case .macOS: return homeDirectory.appendingPathComponent("Library/LaunchAgents/\(serviceIdentifier).plist")
        case .linux:
            let configRoot = environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) } ?? homeDirectory.appendingPathComponent(".config")
            let name = serviceIdentifier == "com.jeongjin.quotawake.cli" ? "quotawake.service" : "\(serviceIdentifier).service"
            return configRoot.appendingPathComponent("systemd/user/\(name)")
        case .windows: return paths.applicationSupportDirectory.appendingPathComponent("service.json")
        }
    }

    private var domain: String {
        #if os(Windows)
        return ""
        #else
        return "gui/\(getuid())"
        #endif
    }

    public func install() throws -> BackgroundServiceSnapshot {
        try validateExecutable()
        guard !Self.legacyAppRunning(paths: paths) else {
            throw QuotaWakeCLIError.invalidConfiguration("quit the legacy QuotaWake app and turn off its Launch at Login before installing the CLI service; see docs/MIGRATION.md")
        }
        try paths.createDirectories()
        try fileManager.createDirectory(at: definitionURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let previousDefinition = try? Data(contentsOf: definitionURL)
        let previousState = try status().state
        guard previousState != .unknown else { throw QuotaWakeCLIError.invalidConfiguration("service state is unknown; resolve it before registration") }
        do {
        switch platform {
        case .macOS:
            let payload: [String: Any] = [
                "Label": serviceIdentifier, "ProgramArguments": [executableURL.path, "daemon"],
                "RunAtLoad": true, "KeepAlive": true, "ThrottleInterval": 15, "ProcessType": "Background",
                "EnvironmentVariables": ["QUOTAWAKE_HOME": paths.applicationSupportDirectory.path],
                "StandardOutPath": paths.logsDirectory.appendingPathComponent("daemon.stdout.log").path,
                "StandardErrorPath": paths.logsDirectory.appendingPathComponent("daemon.stderr.log").path
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
            try data.write(to: definitionURL, options: .atomic)
            _ = try commandRunner("/bin/launchctl", ["bootout", domain, definitionURL.path])
            try requireSuccess(commandRunner("/bin/launchctl", ["enable", "\(domain)/\(serviceIdentifier)"]))
            try requireSuccess(commandRunner("/bin/launchctl", ["bootstrap", domain, definitionURL.path]))
        case .linux:
            let unit = """
            [Unit]
            Description=QuotaWake session readiness
            [Service]
            Type=simple
            ExecStart=\(quote(executableURL.path)) daemon
            Restart=on-failure
            RestartSec=15
            Environment=\(quote("QUOTAWAKE_HOME=" + paths.applicationSupportDirectory.path))
            [Install]
            WantedBy=default.target
            """
            try unit.write(to: definitionURL, atomically: true, encoding: .utf8)
            try requireSuccess(commandRunner("/usr/bin/systemctl", ["--user", "daemon-reload"]))
            try requireSuccess(commandRunner("/usr/bin/systemctl", ["--user", "enable", "--now", definitionURL.lastPathComponent]))
        case .windows:
            throw QuotaWakeCLIError.serviceCommandFailed("Windows service installation is a preview and is not supported by this CLI lifecycle yet")
        }
        return try waitForRunning()
        } catch {
            if let previousDefinition { try previousDefinition.write(to: definitionURL, options: .atomic) }
            else if fileManager.fileExists(atPath: definitionURL.path) { try fileManager.removeItem(at: definitionURL) }
            if previousState == .running {
                switch platform {
                case .macOS:
                    _ = try? commandRunner("/bin/launchctl", ["bootout", domain, definitionURL.path])
                    _ = try? commandRunner("/bin/launchctl", ["bootstrap", domain, definitionURL.path])
                case .linux: _ = try? commandRunner("/usr/bin/systemctl", ["--user", "daemon-reload"])
                case .windows: break
                }
            }
            throw error
        }
    }

    public func start() throws -> BackgroundServiceSnapshot {
        guard fileManager.fileExists(atPath: definitionURL.path) else { return try status() }
        if try status().state == .running { return try status() }
        switch platform {
        case .macOS:
            _ = try commandRunner("/bin/launchctl", ["bootout", domain, definitionURL.path])
            try requireSuccess(commandRunner("/bin/launchctl", ["bootstrap", domain, definitionURL.path]))
        case .linux: try requireSuccess(commandRunner("/usr/bin/systemctl", ["--user", "start", definitionURL.lastPathComponent]))
        case .windows: throw QuotaWakeCLIError.unsupportedServicePlatform
        }
        return try waitForRunning()
    }

    private func waitForRunning() throws -> BackgroundServiceSnapshot {
        let deadline = Date().addingTimeInterval(4)
        var firstRunning: Date?
        repeat {
            let snapshot = try status()
            if snapshot.state == .running {
                if let firstRunning, Date().timeIntervalSince(firstRunning) >= 1 { return snapshot }
                if firstRunning == nil { firstRunning = Date() }
            } else { firstRunning = nil }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        throw QuotaWakeCLIError.serviceCommandFailed("daemon did not remain running; inspect local daemon logs before retrying")
    }

    public func stop() throws -> BackgroundServiceSnapshot {
        guard fileManager.fileExists(atPath: definitionURL.path) else { return try status() }
        switch platform {
        case .macOS:
            let result = try commandRunner("/bin/launchctl", ["bootout", domain, definitionURL.path])
            // launchctl uses 3/113 when the job is already unloaded.
            if ![0, 3, 113].contains(result.exitCode) { try requireSuccess(result) }
        case .linux: try requireSuccess(commandRunner("/usr/bin/systemctl", ["--user", "stop", definitionURL.lastPathComponent]))
        case .windows: throw QuotaWakeCLIError.unsupportedServicePlatform
        }
        return try status()
    }

    public func uninstall() throws -> BackgroundServiceSnapshot {
        guard fileManager.fileExists(atPath: definitionURL.path) else { return try status() }
        switch platform {
        case .macOS: _ = try stop()
        case .linux:
            try requireSuccess(commandRunner("/usr/bin/systemctl", ["--user", "disable", "--now", definitionURL.lastPathComponent]))
        case .windows: throw QuotaWakeCLIError.unsupportedServicePlatform
        }
        try fileManager.removeItem(at: definitionURL)
        if platform == .linux { try requireSuccess(commandRunner("/usr/bin/systemctl", ["--user", "daemon-reload"])) }
        return try status()
    }

    public func status() throws -> BackgroundServiceSnapshot {
        guard fileManager.fileExists(atPath: definitionURL.path) else { return snapshot(.notInstalled) }
        switch platform {
        case .macOS:
            let result = try commandRunner("/bin/launchctl", ["print", "\(domain)/\(serviceIdentifier)"])
            if [3, 113].contains(result.exitCode) { return snapshot(.stopped) }
            guard result.exitCode == 0 else { return snapshot(.unknown, detail: "launchctl status could not be read") }
            let lines = result.output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let isRunning = lines.contains("state = running")
            let pid = lines.first(where: { $0.hasPrefix("pid = ") }).flatMap { Int32($0.dropFirst(6)) }
            guard isRunning, let pid, pid > 0, processAlive(pid) else { return snapshot(.stopped, detail: "registered; no live daemon process") }
            return snapshot(.running, pid: pid)
        case .linux:
            let result = try commandRunner("/usr/bin/systemctl", ["--user", "show", definitionURL.lastPathComponent, "--property=ActiveState,MainPID", "--no-pager"])
            guard result.exitCode == 0 else { return snapshot(.unknown, detail: "systemd user session unavailable") }
            let values = result.output.split(separator: "\n")
            let pid = values.first(where: { $0.hasPrefix("MainPID=") }).flatMap { Int32($0.dropFirst(8)) }
            if values.contains("ActiveState=active"), let pid, pid > 0, processAlive(pid) { return snapshot(.running, pid: pid) }
            return snapshot(.stopped)
        case .windows: return snapshot(.unknown, detail: "Windows service lifecycle is not verified")
        }
    }

    private func snapshot(_ state: BackgroundServiceState, pid: Int32? = nil, detail: String? = nil) -> BackgroundServiceSnapshot {
        BackgroundServiceSnapshot(platform: platform.rawValue, state: state,
                                  definitionPath: state == .notInstalled ? nil : definitionURL.path, pid: pid, detail: detail)
    }

    private func validateExecutable() throws {
        guard !executableURL.path.contains(where: { $0.isNewline }), !paths.applicationSupportDirectory.path.contains(where: { $0.isNewline }) else {
            throw QuotaWakeCLIError.invalidConfiguration("service executable and state paths cannot contain newlines")
        }
        let parts = executableURL.pathComponents
        let transient = parts.contains(".build") || parts.contains("Downloads") || executableURL.path.hasPrefix("/private/tmp/")
            || executableURL.path.hasPrefix("/tmp/") || executableURL.path.hasPrefix("/private/var/folders/")
            || executableURL.path.hasPrefix("/var/folders/")
        guard allowTransientExecutable || !transient else {
            throw QuotaWakeCLIError.invalidConfiguration("install the CLI into ~/.local/bin first: quotawake install; then use that installed command for service install")
        }
        guard fileManager.isExecutableFile(atPath: executableURL.path) else { throw QuotaWakeCLIError.invalidConfiguration("the service executable is unavailable") }
    }

    private func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "%", with: "%%") + "\""
    }

    private func requireSuccess(_ result: ServiceCommandResult) throws {
        guard result.exitCode == 0 else { throw QuotaWakeCLIError.serviceCommandFailed(RunLogSanitizer.sanitize(result.output.isEmpty ? "service command failed (\(result.exitCode))" : result.output)) }
    }

    public static func execute(_ executable: String, _ arguments: [String]) throws -> ServiceCommandResult {
        let request = QuotaProbeRequest(tool: .codex, executableURL: URL(fileURLWithPath: executable), arguments: arguments,
                                        environment: ProcessInfo.processInfo.environment,
                                        runDirectory: FileManager.default.temporaryDirectory, timeoutSeconds: 10)
        let result = try QuotaProbeProcessRunner().run(request)
        guard !result.timedOut else { throw QuotaWakeCLIError.serviceCommandFailed("service command timed out") }
        return ServiceCommandResult(exitCode: result.exitCode ?? -1, output: result.stdout + result.stderr)
    }

    public static func isProcessAlive(_ pid: Int32) -> Bool {
        #if os(Windows)
        return false
        #else
        return pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
        #endif
    }

    public static func legacyAppRunning(paths: QuotaWakePaths) -> Bool {
        #if os(macOS)
        let standard = QuotaWakePaths(environment: [:]).applicationSupportDirectory.resolvingSymlinksInPath()
        guard paths.applicationSupportDirectory.resolvingSymlinksInPath() == standard else { return false }
        let result = try? execute("/usr/bin/pgrep", ["-x", "QuotaWake"])
        return result?.exitCode == 0 && result?.output.split(whereSeparator: \.isNewline).contains(where: { Int32($0) != nil }) == true
        #else
        return false
        #endif
    }
}

public final class DaemonLease {
    private let pidFile: URL
    private let lock: ProcessFileLock
    private var ownsLease = false
    public init(pidFile: URL, fileManager: FileManager = .default) {
        self.pidFile = pidFile
        self.lock = ProcessFileLock(file: pidFile.deletingLastPathComponent().appendingPathComponent("daemon.lock"))
    }
    public func acquire() throws {
        guard try lock.acquire() else { throw QuotaWakeCLIError.daemonAlreadyRunning(nil) }
        do { try "\(ProcessInfo.processInfo.processIdentifier)\n".write(to: pidFile, atomically: true, encoding: .utf8) }
        catch { lock.release(); throw error }
        ownsLease = true
    }
    public func release() {
        guard ownsLease else { return }
        try? FileManager.default.removeItem(at: pidFile)
        ownsLease = false
        lock.release()
    }
    deinit { lock.release() }
}
