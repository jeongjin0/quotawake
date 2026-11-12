import ArgumentParser
import Foundation
import QuotaWakeCore

public struct TUI: ParsableCommand {
    public static let configuration = CommandConfiguration(abstract: "Open the on-demand terminal dashboard. Closing it leaves the installed service running.")
    @Flag(help: "Print a single dashboard without reading input.") var once = false
    public init() {}
    public func run() throws {
        let context = QuotaWakeCLIContext()
        repeat {
            let status = try context.status()
            print("\nQUOTAWAKE · account overview")
            print("Service \(status.serviceState) · automatic \(status.paused ? "paused" : status.backgroundReadinessEnabled ? "enabled" : "off") · \(status.activityMode)")
            printAccounts(try context.accounts())
            if once { return }
            print("\nopen <account-id> · settings · pause · resume · refresh · quit")
            guard let input = readLine()?.trimmingCharacters(in: .whitespaces) else { return }
            if input == "quit" || input == "q" { return }
            do {
                switch input {
                case "pause", "resume":
                    _ = try context.updateConfiguration(key: "readiness.paused", value: input == "pause" ? "true" : "false")
                case "settings": try editSettings(context)
                case "refresh":
                    let settings = try context.settingsStore.load()
                    if ToolKind.allCases.contains(where: { settings.tools[$0].enabled }) { _ = try context.observe() }
                    for profile in try ProfileStore(paths: context.paths).load() { _ = try context.profileContext(profile).observe(provider: profile.tool) }
                    for source in try GatewaySourceStore(paths: context.paths).load() { _ = try GatewayClient(paths: context.paths).refresh(source) }
                default:
                    if input.hasPrefix("open ") { try detail(String(input.dropFirst(5)), context: context) }
                    else { print("Choose a listed command. EOF or quit closes only this dashboard.") }
                }
            } catch { print("Action failed: \(terminalText(String(describing: error)))\nReturn to the overview and inspect doctor/source configuration.") }
        } while true
    }
    private func detail(_ id: String, context: QuotaWakeCLIContext) throws {
        guard let row = try context.accounts().first(where: { $0.id == id }) else { throw ValidationError("unknown account ID") }
        print("\nACCOUNT DETAIL"); printAccounts([row])
        if row.source == "official-cli", !id.hasPrefix("default-") {
            print("Mode: [a] automatic · [o] observe-only · [b] back")
            let action = readLine()
            guard action == "a" || action == "o" else { return }
            print("Save this profile mode? [y/N]")
            guard readLine()?.lowercased() == "y" else { print("Cancelled."); return }
            _ = try ProfileStore(paths: context.paths).setMode(id, mode: action == "a" ? .automatic : .observeOnly)
        } else if row.executionOwner == "cliproxy", !row.stale, id.contains("/a-") {
            print("[v] Verify inference (uses quota) · [b] back")
            guard readLine() == "v" else { return }
            print("This sends an account-pinned inference request through CLIProxy. Type VERIFY to proceed; anything else cancels.")
            guard readLine() == "VERIFY" else { print("Cancelled."); return }
            let source = try GatewaySourceStore(paths: context.paths).find(row.source)
            let result = try GatewayClient(paths: context.paths).verify(source, accountID: String(id.split(separator: "/").last!), confirmUsage: true)
            print(result.message)
        } else {
            print("Press Return to go back. Execution owner: \(row.executionOwner).")
            _ = readLine()
        }
    }
    private func editSettings(_ context: QuotaWakeCLIContext) throws {
        var settings = try context.settingsStore.load()
        let original = settings
        print("\nSETTINGS · changes are saved together or discarded")
        print("Idle threshold seconds [\(settings.readiness.idleThresholdSeconds)] (0–86400):")
        if let input = readLine(), !input.isEmpty {
            guard let value = Int(input), (0...86400).contains(value) else { throw ValidationError("idle threshold is out of range; nothing saved") }
            settings.readiness.idleThresholdSeconds = value
        }
        print("Cooldown minutes [\(settings.readiness.minimumSendCooldownMinutes)] (0–10080):")
        if let input = readLine(), !input.isEmpty {
            guard let value = Int(input), (0...10080).contains(value) else { throw ValidationError("cooldown is out of range; nothing saved") }
            settings.readiness.minimumSendCooldownMinutes = value
        }
        print("Save idle=\(settings.readiness.idleThresholdSeconds), cooldown=\(settings.readiness.minimumSendCooldownMinutes)? [y/N]")
        guard readLine()?.lowercased() == "y" else { print("Cancelled. Settings unchanged."); return }
        try ProfileStore(paths: context.paths).withOperation {
            guard try context.settingsStore.load() == original else { throw ValidationError("settings changed elsewhere; reopen settings. Nothing saved.") }
            try context.settingsStore.save(settings)
        }
        print("Saved. Applies to default accounts and named profiles on the next service pass.")
    }
}

func interactiveSetup(_ context: QuotaWakeCLIContext, claudePath: String?, codexPath: String?) throws {
    print("QuotaWake setup · official CLI accounts or existing local gateways")
    print("Default accounts use ~/.claude and ~/.codex. Other login directories belong in named profiles.")
    print("This checks CLI availability; it does not validate sign-in or send a readiness prompt.")
    let current = try context.settingsStore.load()
    var selected = Set<ToolKind>()
    for tool in ToolKind.allCases {
        let path = tool == .claude ? claudePath : codexPath
        let result = context.detector.resolve(tool: tool, manualPath: path ?? current.tools[tool].manualPath)
        if result.status == .found {
            print("Enable default \(tool.rawValue) account? [y/N]")
            if readLine()?.lowercased() == "y" { selected.insert(tool) }
        } else { print("\(tool.rawValue): unavailable. Add its executable later or connect a gateway.") }
    }
    let profiles = try ProfileStore(paths: context.paths).load()
    let sources = try GatewaySourceStore(paths: context.paths).load()
    guard !selected.isEmpty || !profiles.isEmpty || !sources.isEmpty else { throw ValidationError("No source selected. Run profile add or source add, then setup --interactive. Nothing saved.") }
    print("Review: defaults=\(selected.map(\.rawValue).sorted().joined(separator: ",")), profiles=\(profiles.count), gateways=\(sources.count)")
    print("Automatic sends require a confirmed reset, active session and cooldown. Gateway automation stays with the source.")
    print("Save configuration? [y/N]")
    guard readLine()?.lowercased() == "y" else { print("Cancelled. Configuration unchanged."); return }
    _ = try context.setup(providers: selected, claudePath: claudePath, codexPath: codexPath)
    print("Saved. Run accounts, then service install using the installed binary to continue after terminal exit.")
}
