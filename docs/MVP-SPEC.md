# QuotaWake CLI product scope

Owner-selected direction (2026-11-12): a local CLI, per-user daemon and on-demand
terminal UI. The native macOS app and DMG are excluded from the new product.
Historical signed releases and user data remain available for migration.

## Jobs

Install a fixed local executable, connect existing provider/authentication
contexts, select accounts and execution policy, keep a user service running
after the terminal closes, and explain its actual status and waiting reasons.

## Boundaries

- The daemon is the single scheduling owner for QuotaWake-managed accounts.
- Existing external automation is shown/delegated to its owner, never duplicated.
- Official CLI profiles retain their own credential management. Local gateway
  connectors use explicit management access and preserve upstream token ownership.
- No provider token extraction/storage or direct provider HTTP API integration.
- Default active-only behavior remains fail closed. Manual sends/verifications
  are explicit actions and may consume usage; observation is separately labelled.
- Do not infer window activation from an HTTP success or a local cooldown reset.
- No root execution, privileged wake helpers or unrelated job/settings changes.
- No public release, version bump or website publication is implied by a local review.

## Required surfaces

- install / setup / doctor / status / observe / send / daemon / service
- explicit local upgrade, rollback and uninstall preserving user data
- account/source identity, profiles, external observe/delegated modes, terminal UI
- JSON for machine consumers, truthful human status and actionable errors
- legacy app migration without two schedulers for the same accounts

## Native support

macOS uses a per-user LaunchAgent after GUI login, activity/power-state adapters,
and bounded descendant cleanup. Linux uses systemd user services and logind
activity; native lifecycle and clean-runtime QA are still required. Windows
manual CLI builds remain preview; automatic service installation is withheld
until native safety/lifecycle validation. A sleeping/off/logged-out machine
cannot run provider work. SSH/agent activity may not satisfy active-only.

## Data and verification

Keep existing macOS state root and settings migration compatibility. Account
namespaces must separate state, history, run directories and idempotence across
profiles. Kernel locks protect cross-process daemon and provider work.

The baseline engine continues to use observed local quota, explicit reset,
optional last-success five-hour estimate, then unknown. Cooldown and bounded
retry remain. Store sanitized 30-day logs; report observation source, freshness,
sent attempts and window confirmation separately.

## Distribution

Current source preview installs from a user-verified local build. CLI archives
remain gated by native build, clean-runtime, checksums and platform trust
verification. There is no new app/DMG acquisition flow or remote-code installer.
Packaging does not publish. Existing 0.0.1 DMG remains historical.

## Account sources and terminal flows

See [ACCOUNTS.md](ACCOUNTS.md) for the implemented profile, local gateway, ownership,
interactive setup and terminal dashboard contracts. Profiles and gateway sources
are separate namespaces; only official CLI contexts participate in QuotaWake
automatic readiness. Gateway adapters perform passive management reads and an
explicit, usage-acknowledged CLIProxy verification.
