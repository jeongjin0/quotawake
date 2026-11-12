# QuotaWake CLI architecture

- `QuotaWakeCore`: settings, paths, CLI discovery/execution, quota observation,
  decision engine, persistence, process-tree cleanup and kernel file locks.
- `QuotaWakeCLI`: command/JSON presentation, setup, service manager and local
  executable installation/update/rollback/uninstall.
- No native app target. The historical v0.0.1 UI is available in Git history.

The user service starts `quotawake daemon`. A 60-second loop evaluates reset
candidates and activity/idempotence/cooldown/retry gates, then refreshes stale
metadata. A daemon lease prevents two daemon owners for the same state root.
An operation file lock serializes provider work across independent processes.
The kernel releases ownership after a process crash; stale PID text is not a lock.

launchd definitions contain the exact durable executable and QUOTAWAKE_HOME.
Custom state roots get distinct job identifiers. Status requires a live PID and
running state; a loaded definition is not sufficient. Service-command execution
has bounded time and output. `doctor` reports setup, service and activity
separately and makes no login verification claim.

Installation stages and checks a local executable. Update keeps a prior binary
and the prior running/stopped intent. A failed restart restores the old binary.
Uninstall stops/removes only this service and installed binaries; data remains.

macOS data stays in `~/Library/Application Support/QuotaWake/`; Linux uses its
XDG state root. QUOTAWAKE_HOME overrides it and is propagated into the service.
Old settings schema/paused state is preserved. No provider token belongs here.

See [product scope](MVP-SPEC.md), [migration](MIGRATION.md), [development](../DEVELOPMENT.md)
and [release gates](../RELEASE.md). Profiles/connectors add account namespaces
and source-owned execution as described in the task's integration documentation.

## Account sources and terminal flows

See [ACCOUNTS.md](ACCOUNTS.md) for the implemented profile, local gateway, ownership,
interactive setup and terminal dashboard contracts. Profiles and gateway sources
are separate namespaces; only official CLI contexts participate in QuotaWake
automatic readiness. Gateway adapters perform passive management reads and an
explicit, usage-acknowledged CLIProxy verification.
