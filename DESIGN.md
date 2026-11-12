# QuotaWake CLI interaction

The job is to install once, connect an existing source, choose the account and
execution policy, then understand why it is running or waiting.

- Foreground `daemon` and background `service install` must be explicitly different.
- Configuration success, provider detection, authentication, quota observations
  and a live background process are separate states.
- Overview leads to account detail, policy edit, Save/Cancel, then returns to
  the same selection. Unknown quota and stale observations remain visible.
- Setup does not silently register a service, change login state or send a prompt.
- Terminal/TUI exit does not terminate a separately installed daemon.
- Update/rollback preserve settings, logs and prior running/stopped intent.
- Uninstall retains user data and clearly reports what was removed.
- The native macOS app and DMG are historical, not part of new acquisition.

The website keeps the warm nocturne brand and explains CLI installation. Review
HTML compares baseline and implemented flows with clearly labelled fixture data.

## Account sources and terminal flows

See [ACCOUNTS.md](docs/ACCOUNTS.md) for the implemented profile, local gateway, ownership,
interactive setup and terminal dashboard contracts. Profiles and gateway sources
are separate namespaces; only official CLI contexts participate in QuotaWake
automatic readiness. Gateway adapters perform passive management reads and an
explicit, usage-acknowledged CLIProxy verification.
