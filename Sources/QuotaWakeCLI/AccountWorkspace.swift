import Foundation
import QuotaWakeCore

public struct AccountRow: Codable {
    public let id: String
    public let provider: String
    public let source: String
    public let executionOwner: String
    public let mode: String
    public let state: String
    public let observedAt: Date?
    public let stale: Bool
    public let reason: String
    public let windows: [AccountQuotaWindow]
}

extension QuotaWakeCLIContext {
    public func profileContext(_ profile: CLIProfile) -> QuotaWakeCLIContext {
        QuotaWakeCLIContext(paths: ProfileStore(paths: paths).paths(for: profile), detector: detector, now: now,
            serviceStatus: serviceStatus, activityStatus: activityStatus, executionEnvironment: profile.executionEnvironment)
    }
    public func accounts() throws -> [AccountRow] {
        let settings = try settingsStore.load()
        var rows: [AccountRow] = []
        for provider in try status().providers where provider.enabled {
            rows.append(localRow(id: "default-\(provider.provider)", provider: provider, context: self,
                mode: "automatic", parent: settings))
        }
        let profiles = try ProfileStore(paths: paths).load()
        for profile in profiles {
            let context = profileContext(profile)
            let provider = try context.status().providers.first { $0.provider == profile.tool.rawValue }!
            rows.append(localRow(id: profile.id, provider: provider, context: context, mode: profile.mode.rawValue, parent: settings))
        }
        for source in try GatewaySourceStore(paths: paths).load() {
            let cached = try? GatewayCache(paths: paths).load(source.id)
            guard let cached, cached.instanceID == source.instanceID else {
                rows.append(AccountRow(id: "\(source.id)/pending", provider: "unknown", source: source.id, executionOwner: source.kind.rawValue,
                    mode: "observe-only", state: "unknown", observedAt: nil, stale: true, reason: "Not observed. Run source refresh \(source.id).", windows: []))
                continue
            }
            let connectionStale = cached.state != "observed" || cached.observedAt.map { now().timeIntervalSince($0) > 600 } ?? true
            for account in cached.accounts {
                let view = account.view
                let quotaStale = view.windows.contains { window in window.observedAt.map { now().timeIntervalSince($0) > 600 } ?? true }
                let stale = connectionStale || quotaStale
                rows.append(AccountRow(id: "\(source.id)/\(view.id)", provider: view.provider, source: source.id, executionOwner: view.executionOwner,
                    mode: view.automationStatus, state: stale ? "stale" : view.state, observedAt: cached.observedAt, stale: stale,
                    reason: connectionStale ? "Last observation retained; source unavailable or older than 10 minutes." : quotaStale ? "Source responded, but some quota evidence has no observation time or is older than 10 minutes. Last values retained." : (source.kind == .opencodex ? "OpenCodex owns activation. Its automation setting is not reported by this endpoint." : "Observe only. Explicit verification uses quota; a successful request does not confirm a new window."), windows: view.windows))
            }
            if cached.accounts.isEmpty {
                rows.append(AccountRow(id: "\(source.id)/empty", provider: "unknown", source: source.id, executionOwner: source.kind.rawValue, mode: "observe-only",
                    state: connectionStale ? "unavailable" : "empty", observedAt: cached.observedAt, stale: connectionStale, reason: cached.error ?? "Source reports no accounts.", windows: []))
            }
        }
        return rows
    }
    private func localRow(id: String, provider: ProviderSnapshot, context: QuotaWakeCLIContext, mode: String, parent: AppSettings) -> AccountRow {
        let tool = ToolKind(rawValue: provider.provider)!
        let quota = (try? context.quotaStateStore.load(tool: tool)) ?? nil
        let stale = quota.map { now().timeIntervalSince($0.observedAt) > 600 } ?? true
        var windows: [AccountQuotaWindow] = []
        if let quota {
            windows.append(AccountQuotaWindow(kind: quota.windowLabel ?? "primary", usedPercent: quota.usedPercent, resetAt: quota.resetAt,
                observedAt: quota.observedAt, source: quota.confidence.rawValue))
            if quota.weeklyUsedPercent != nil || quota.weeklyResetAt != nil {
                windows.append(AccountQuotaWindow(kind: quota.weeklyWindowLabel ?? "weekly", usedPercent: quota.weeklyUsedPercent,
                    resetAt: quota.weeklyResetAt, observedAt: quota.observedAt, source: quota.confidence.rawValue))
            }
        }
        let reason: String
        if provider.cliStatus != "found" { reason = "CLI unavailable; run doctor or correct its executable path." }
        else if mode == "observe-only" { reason = "Observation only. Enable automatic mode explicitly for this profile." }
        else if parent.readiness.paused { reason = "Automatic readiness is paused globally." }
        else if !parent.background.launchAtLoginEnabled { reason = "Background readiness is off; install the per-user service." }
        else if stale { reason = "No fresh quota observation. Unknown quota never triggers automatic readiness." }
        else { reason = "Waiting for a confirmed reset window, activity gate and cooldown. See logs for the last decision." }
        return AccountRow(id: id, provider: provider.provider, source: "official-cli", executionOwner: "quotawake", mode: mode,
            state: provider.cliStatus != "found" ? "unavailable" : (stale ? "unknown" : provider.classification ?? "unknown"),
            observedAt: quota?.observedAt, stale: stale, reason: reason, windows: windows)
    }
    public func daemonPass() throws {
        let settings = try settingsStore.load()
        let profiles = ProfileStore(paths: paths)
        try profiles.validateOwnership(settings: settings)
        let root = makePoller()
        try root.tick()
        try root.observeIfStale(maxAgeSeconds: 55)
        try profiles.withOperation {
        for profile in try profiles.load() {
            do {
                let context = profileContext(profile)
                var child = try context.settingsStore.load()
                child.readiness = settings.readiness
                child.prompt = settings.prompt
                child.background.launchAtLoginEnabled = profile.mode == .automatic && settings.background.launchAtLoginEnabled
                try context.settingsStore.save(child)
                let poller = context.makePoller()
                try poller.tick()
                try poller.observeIfStale(maxAgeSeconds: 55)
            } catch {
                FileHandle.standardError.write(Data("profile \(profile.id): observation unavailable; check doctor\n".utf8))
            }
        }
        }
        for source in try GatewaySourceStore(paths: paths).load() {
            _ = try? GatewayClient(paths: paths).refresh(source, minimumAge: 300)
        }
    }
}

func terminalText(_ value: String) -> String {
    String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
}
func printAccounts(_ rows: [AccountRow]) {
    if rows.isEmpty { print("No accounts. Run setup, profile add, or source add."); return }
    for row in rows {
        print("\(terminalText(row.id))  \(row.provider)  \(row.state)  owner=\(row.executionOwner)  \(row.mode)")
        print("  \(row.reason)")
        if let observed = row.observedAt { print("  Observed: \(ISO8601DateFormatter().string(from: observed))\(row.stale ? " (stale)" : "")") }
        for window in row.windows {
            let percent = window.usedPercent.map { String(format: "%.1f%%", $0) } ?? "unknown"
            let reset = window.resetAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown"
            print("  \(terminalText(window.kind)): used \(percent), reset \(reset), \(window.source)")
            print("    Evidence observed: \(window.observedAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown")")
        }
    }
    print("Identity across separate tools is unknown. Keep one automatic owner per physical account.")
}
