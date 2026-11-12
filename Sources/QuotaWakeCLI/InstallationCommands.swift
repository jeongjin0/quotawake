import ArgumentParser
import Foundation

private let defaultPrefix = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local").path
private func destination(_ prefix: String) -> CLIInstallation {
    CLIInstallation(prefix: URL(fileURLWithPath: (prefix as NSString).expandingTildeInPath))
}
private func showReceipt(_ result: InstallationReceipt, json: Bool) throws {
    if json { print(try CLIJSON.encode(result)); return }
    print("CLI: \(result.executablePath) (\(result.version))")
    print("Service: \(result.serviceState). Settings and logs preserved.")
    for step in result.next { print("  \(step)") }
}

public struct Install: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "Install this CLI into a durable user-owned path; does not start a service.")
    @Option(help: "Installation prefix; the executable goes in its bin directory.") var prefix = defaultPrefix
    @Option(name: .customLong("from"), help: "Explicit local binary to install; defaults to this executable.") var source: String?
    @Flag(help: "Print a JSON receipt.") var json = false
    public init() {}
    public func run() throws {
        guard let binary = source.map({ URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }) ?? Bundle.main.executableURL else { throw ValidationError("cannot resolve this executable") }
        try showReceipt(destination(prefix).install(from: binary), json: json)
    }
}

public struct Upgrade: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "Replace an installed CLI from an explicit local build; preserve a rollback binary and service state.")
    @Option(name: .customLong("from"), help: "Local CLI binary, built or verified by you. No remote code is fetched.") var source: String
    @Option(help: "The original installation prefix.") var prefix = defaultPrefix
    @Flag(help: "Print a JSON receipt.") var json = false
    public init() {}
    public func run() throws { try showReceipt(destination(prefix).install(from: URL(fileURLWithPath: (source as NSString).expandingTildeInPath), upgrading: true), json: json) }
}

public struct Rollback: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "Restore the previous local CLI binary while preserving settings and service state.")
    @Option(help: "The original installation prefix.") var prefix = defaultPrefix
    @Flag(help: "Print a JSON receipt.") var json = false
    public init() {}
    public func run() throws { try showReceipt(destination(prefix).rollback(), json: json) }
}

public struct Uninstall: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "Stop/remove this service and installed CLI. Settings, profiles and logs are kept.")
    @Option(help: "The original installation prefix.") var prefix = defaultPrefix
    @Flag(help: "Print a JSON receipt.") var json = false
    public init() {}
    public func run() throws { try showReceipt(destination(prefix).uninstall(), json: json) }
}
