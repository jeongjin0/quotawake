# CLI development

The active product is the `quotawake` SwiftPM executable and `QuotaWakeCore`.
Native menu-bar sources and DMG scripts remain in the history of v0.0.1; they
are not current build or release targets.

```sh
swift build --product quotawake
swift test
swift run quotawake --help
QUOTAWAKE_HOME="$(mktemp -d)" swift run quotawake status --json
```

Use isolated state roots and fake Claude/Codex executables. Tests must never
register the owner's real service, access provider tokens or send a live prompt.
Service tests inject a home directory, process liveness and command runner.
Cross-process locks are verified against an independent process.

For a native lifecycle check, install the tested binary into a stable QA-owned
prefix, configure only fake CLIs, set a separate `QUOTAWAKE_HOME`, and verify
install/start/status/stop/start/upgrade/rollback/uninstall. A custom data root
has an isolated service identifier. Keep reports and sanitized command receipts.
Do not use `.build` or a temporary extraction folder as a service executable.

Native macOS build and QA stay on the designated native host. Source and Git
work can run separately. macOS/Linux test gates are required; Windows remains
an honest preview and cannot install an unverified automatic service.

No manual changes to `version.env` or public release assets are needed to review
a feature branch. Packaging is `./Scripts/package_cli.sh release` (or the
Windows preview script). Publishing and signing are separate release operations.

## Account sources and terminal flows

See [ACCOUNTS.md](docs/ACCOUNTS.md) for the implemented profile, local gateway, ownership,
interactive setup and terminal dashboard contracts. Profiles and gateway sources
are separate namespaces; only official CLI contexts participate in QuotaWake
automatic readiness. Gateway adapters perform passive management reads and an
explicit, usage-acknowledged CLIProxy verification.
