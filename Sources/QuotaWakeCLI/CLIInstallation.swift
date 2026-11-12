import Foundation
import QuotaWakeCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct InstallationReceipt: Codable {
    public let executablePath: String
    public let version: String
    public let previousAvailable: Bool
    public let serviceState: String
    public let dataPreserved: Bool
    public let next: [String]
}

/// Installs only an explicitly supplied local binary. No remote code or release is fetched.
public struct CLIInstallation {
    public let prefix: URL
    public let paths: QuotaWakePaths
    private let verify: (URL) throws -> String
    private let manager: (URL) -> PlatformServiceManager
    private let fm = FileManager.default

    public init(prefix: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local"),
                paths: QuotaWakePaths = QuotaWakePaths(),
                verify: @escaping (URL) throws -> String = CLIInstallation.verifyBinary,
                manager: ((URL) -> PlatformServiceManager)? = nil) {
        self.prefix = prefix.standardizedFileURL; self.paths = paths; self.verify = verify
        self.manager = manager ?? { PlatformServiceManager(executableURL: $0, paths: paths) }
    }
    public var executableURL: URL { prefix.appendingPathComponent("bin/quotawake") }
    public var previousURL: URL { prefix.appendingPathComponent("bin/quotawake.previous") }

    public func install(from source: URL, upgrading: Bool = false) throws -> InstallationReceipt {
        let lock = ProcessFileLock(file: prefix.appendingPathComponent(".quotawake-install.lock"))
        guard try lock.acquire() else { throw QuotaWakeCLIError.invalidConfiguration("another install or update is running") }
        defer { lock.release() }
        let source = source.resolvingSymlinksInPath()
        guard source.path != executableURL.resolvingSymlinksInPath().path else {
            throw QuotaWakeCLIError.invalidConfiguration("already running from the installation path; use 'upgrade --from <new-local-binary>'")
        }
        let version = try verify(source)
        let service = manager(executableURL)
        let oldState = try service.status()
        if oldState.state == .unknown { throw QuotaWakeCLIError.invalidConfiguration("service state is unknown; resolve it before replacing its executable") }
        let existed = fm.fileExists(atPath: executableURL.path)
        if existed && !upgrading { throw QuotaWakeCLIError.invalidConfiguration("CLI is already installed; use 'quotawake upgrade --from <new-local-binary>'") }
        try fm.createDirectory(at: executableURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staged = executableURL.deletingLastPathComponent().appendingPathComponent(".quotawake-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: source, to: staged)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        // Verify the bytes actually staged, before disturbing a running service.
        _ = try verify(staged)
        if oldState.state == .running { _ = try service.stop() }
        do {
            if existed { try Data(contentsOf: executableURL).write(to: previousURL, options: .atomic); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: previousURL.path) }
            try replace(staged, executableURL)
            if oldState.state == .running {
                _ = try service.start()
                var running = try service.status()
                let deadline = Date().addingTimeInterval(3)
                while running.state != .running && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.1)
                    running = try service.status()
                }
                guard running.state == .running else { throw QuotaWakeCLIError.invalidConfiguration("updated daemon did not start; restoring the previous binary") }
            }
            return receipt(version: version, state: try service.status().state.rawValue)
        } catch {
            if existed && fm.fileExists(atPath: previousURL.path) {
                try? restorePrevious()
                if oldState.state == .running { _ = try? service.start() }
            } else if !existed { try? fm.removeItem(at: executableURL) }
            throw error
        }
    }

    public func rollback() throws -> InstallationReceipt {
        guard fm.fileExists(atPath: previousURL.path) else { throw QuotaWakeCLIError.invalidConfiguration("no previous binary is available") }
        let version = try verify(previousURL)
        return try install(from: previousURL, upgrading: true).withVersion(version)
    }

    public func uninstall() throws -> InstallationReceipt {
        let lock = ProcessFileLock(file: prefix.appendingPathComponent(".quotawake-install.lock"))
        guard try lock.acquire() else { throw QuotaWakeCLIError.invalidConfiguration("another install or update is running") }
        defer { lock.release() }
        _ = try manager(executableURL).uninstall()
        for file in [executableURL, previousURL] where fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
        var settings = try SettingsStore(paths: paths).load()
        settings.background.launchAtLoginEnabled = false
        try SettingsStore(paths: paths).save(settings)
        return receipt(version: QuotaWakeCore.currentVersion, state: "not_installed")
    }

    private func restorePrevious() throws {
        let staged = executableURL.deletingLastPathComponent().appendingPathComponent(".quotawake-rollback-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: previousURL, to: staged)
        try replace(staged, executableURL)
    }
    private func replace(_ source: URL, _ destination: URL) throws {
        #if os(Windows)
        if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: source) }
        else { try fm.moveItem(at: source, to: destination) }
        #else
        guard rename(source.path, destination.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        #endif
    }
    private func receipt(version: String, state: String) -> InstallationReceipt {
        InstallationReceipt(executablePath: executableURL.path, version: version,
            previousAvailable: fm.fileExists(atPath: previousURL.path), serviceState: state, dataPreserved: true,
            next: ["Use \(executableURL.path) setup", "Add \(executableURL.deletingLastPathComponent().path) to your shell PATH for future terminals", "service install registers login startup; daemon alone stays attached to its terminal"])
    }
    public static func verifyBinary(_ file: URL) throws -> String {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              FileManager.default.isExecutableFile(atPath: file.path) else { throw QuotaWakeCLIError.invalidConfiguration("candidate must be a local executable file") }
        let result = try PlatformServiceManager.execute(file.path, ["--version"])
        let value = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.exitCode == 0 else { throw QuotaWakeCLIError.invalidConfiguration("candidate --version failed") }
        _ = try SemVer(value)
        return value
    }
}

private extension InstallationReceipt {
    func withVersion(_ value: String) -> InstallationReceipt {
        InstallationReceipt(executablePath: executablePath, version: value, previousAvailable: previousAvailable,
                            serviceState: serviceState, dataPreserved: dataPreserved, next: next)
    }
}
