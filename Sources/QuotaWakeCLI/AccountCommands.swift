import ArgumentParser
import Foundation
import QuotaWakeCore

public struct Accounts: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "List all account sources, execution owners and observed windows.")
    @Argument(help: "Optional account ID for detail.") var id: String?
    @Flag var json = false
    public init() {}
    public func run() throws {
        var rows = try QuotaWakeCLIContext().accounts()
        if let id { rows = rows.filter { $0.id == id }; guard !rows.isEmpty else { throw ValidationError("unknown account ID; run accounts") } }
        if json { print(try CLIJSON.encode(rows)) } else { printAccounts(rows) }
    }
}
public struct Profile: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "Manage isolated official-CLI authentication contexts.", subcommands: [ProfileAdd.self, ProfileList.self, ProfileModeCommand.self, ProfileRemove.self, ProfileObserve.self, ProfileSend.self], defaultSubcommand: ProfileList.self)
    public init() {}
}
public struct ProfileAdd: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "add", abstract: "Register an already signed-in CLI directory. No tokens are copied.")
    @Argument var id: String
    @Option var tool: String
    @Option var configDir: String
    @Option var path: String?
    @Option(help: "observe-only or automatic; defaults to observation only.") var mode = "observe-only"
    public init() {}
    public func run() throws {
        guard let tool = ToolKind(rawValue: tool), let mode = ProfileMode(rawValue: mode) else { throw ValidationError("expected --tool claude|codex and --mode observe-only|automatic") }
        let context = QuotaWakeCLIContext()
        _ = try ProfileStore(paths: context.paths).add(CLIProfile(id: id, tool: tool, configDirectory: configDir, executablePath: path, mode: mode))
        print("Profile \(id) added (\(mode.rawValue)). Run profile observe \(id), then accounts \(id).")
    }
}
public struct ProfileList: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "list")
    @Flag var json = false
    public init() {}
    public func run() throws {
        let profiles = try ProfileStore(paths: QuotaWakePaths()).load()
        if json { print(try CLIJSON.encode(profiles)) }
        else if profiles.isEmpty { print("No named profiles. Default CLI accounts appear under accounts.") }
        else { for p in profiles { print("\(p.id)  \(p.tool.rawValue)  \(p.mode.rawValue)  \(terminalText(p.configDirectory))") } }
    }
}
public struct ProfileModeCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "mode", abstract: "Select observation only or automatic readiness for one profile.")
    @Argument var id: String
    @Argument var mode: String
    public init() {}
    public func run() throws {
        guard let mode = ProfileMode(rawValue: mode) else { throw ValidationError("mode must be observe-only or automatic") }
        _ = try ProfileStore(paths: QuotaWakePaths()).setMode(id, mode: mode)
        print("\(id): \(mode.rawValue). Global pause, activity and cooldown gates still apply.")
    }
}
public struct ProfileRemove: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "remove")
    @Argument var id: String
    public init() {}
    public func run() throws { try ProfileStore(paths: QuotaWakePaths()).remove(id); print("Profile removed. Its authentication directory, local state and logs are retained.") }
}
public struct ProfileObserve: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "observe", abstract: "Observe the selected CLI context without a readiness send.")
    @Argument var id: String
    @Flag var json = false
    public init() {}
    public func run() throws {
        let context = QuotaWakeCLIContext(); let store = ProfileStore(paths: context.paths)
        let result = try store.withOperation { let profile = try store.find(id); return try context.profileContext(profile).observe(provider: profile.tool) }
        if json { print(try CLIJSON.encode(result)) }
        else { printAccounts(try context.accounts().filter { $0.id == id }) }
    }
}
public struct ProfileSend: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "send", abstract: "Explicitly send in one profile; this can use provider quota.")
    @Argument var id: String
    @Flag(help: "Acknowledge that a readiness prompt uses provider quota.") var confirmUsage = false
    public init() {}
    public func run() throws {
        guard confirmUsage else { throw ValidationError("repeat with --confirm-usage to send a readiness prompt") }
        let context = QuotaWakeCLIContext(); let store = ProfileStore(paths: context.paths)
        let result = try store.withOperation { let profile = try store.find(id); return try context.profileContext(profile).send(provider: profile.tool) }
        print(try CLIJSON.encode(result))
        if result.contains(where: { $0.status != "sent" }) { throw ExitCode.failure }
    }
}
public struct Source: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "Connect local management APIs without importing provider credentials.", subcommands: [SourceAdd.self, SourceList.self, SourceRemove.self, SourceRefresh.self, SourceVerify.self], defaultSubcommand: SourceList.self)
    public init() {}
}
public struct SourceAdd: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "add", abstract: "Register a loopback management origin and a key reference. Does not connect yet.")
    @Argument var id: String
    @Option var kind: String
    @Option(help: "Management origin. Default: OpenCodex http://127.0.0.1:10100; CLIProxy http://127.0.0.1:8317.") var endpoint: String?
    @Option(help: "Name of an environment variable holding the management token; not the token itself.") var keyEnv: String?
    @Option(help: "Existing absolute private key file, usable by the service after terminal exit.") var keyFile: String?
    public init() {}
    public func run() throws {
        guard let kind = GatewayKind(rawValue: kind) else { throw ValidationError("kind must be opencodex or cliproxy") }
        let source = GatewaySource(id: id, kind: kind, endpoint: endpoint ?? kind.defaultEndpoint, keyEnvironment: keyEnv, keyFile: keyFile)
        try GatewaySourceStore(paths: QuotaWakePaths()).add(source)
        print("Source \(id) registered at \(source.endpoint). Run source refresh \(id). \(keyEnv != nil ? "Environment references may be unavailable to a login service; use an existing protected key file for background observation." : "")")
    }
}
public struct SourceList: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "list")
    @Flag var json = false
    public init() {}
    public func run() throws {
        let values = try GatewaySourceStore(paths: QuotaWakePaths()).load()
        if json { print(try CLIJSON.encode(values)) }
        else if values.isEmpty { print("No gateways connected.") }
        else { for v in values { print("\(v.id)  \(v.kind.rawValue)  \(v.endpoint)  credential=\(GatewayCredential.isConfigured(v) ? "available" : "unavailable")") } }
    }
}
public struct SourceRemove: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "remove")
    @Argument var id: String
    public init() {}
    public func run() throws { try GatewaySourceStore(paths: QuotaWakePaths()).remove(id); print("Source removed. Gateway accounts and credentials are unchanged; local history is retained.") }
}
public struct SourceRefresh: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "refresh", abstract: "Read passive management metadata; never runs account verification.")
    @Argument var id: String
    @Flag var json = false
    public init() {}
    public func run() throws {
        let context = QuotaWakeCLIContext(); let source = try GatewaySourceStore(paths: context.paths).find(id)
        let result = try GatewayClient(paths: context.paths).refresh(source)
        let rows = try context.accounts().filter { $0.source == id }
        if json { print(try CLIJSON.encode(rows)) } else { printAccounts(rows) }
        if result.state != "observed" { throw ExitCode.failure }
    }
}
public struct SourceVerify: ParsableCommand {
    public static let configuration = CommandConfiguration(commandName: "verify", abstract: "Explicit account-pinned CLIProxy inference verification. Uses quota.")
    @Argument var id: String
    @Argument(help: "Local a-… account ID from accounts, without the source/ prefix.") var accountID: String
    @Flag var confirmUsage = false
    public init() {}
    public func run() throws {
        let paths = QuotaWakePaths(); let source = try GatewaySourceStore(paths: paths).find(id)
        print(try CLIJSON.encode(GatewayClient(paths: paths).verify(source, accountID: accountID, confirmUsage: confirmUsage)))
    }
}
