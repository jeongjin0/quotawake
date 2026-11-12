# Install and operate QuotaWake with a coding agent

This is an end-user setup guide for an agent such as Claude Code or Codex.
Repository contributor rules are in `../AGENTS.md`. Use this guide with the
CLI-only source preview; the historical 0.0.1 Mac app is a different product.

## 1. Establish the target

- Identify the execution host and logged-in OS user. Install as that user.
- Inspect any existing checkout, installed `quotawake --help`, service and state.
  Reuse the selected checkout/revision; preserve existing settings and profiles.
- Ask only for a missing source/account choice or an unavailable management
  credential reference. Never ask for a provider token or print management keys.
- Use an existing Swift 5.9+ toolchain. Report missing prerequisites rather than
  silently changing OS permissions, installing Xcode or running provider work as root.

The README describes an unmerged preview. Until it reaches the default branch,
check out `codex/quotawake-account-sources` when the owner selects this preview.
A plain clone of an older default branch will not have these commands.

## 2. Build and install the selected source

From the selected repository revision:

```sh
swift --version
swift build -c release --product quotawake
.build/release/quotawake install --json
"$HOME/.local/bin/quotawake" --help
```

If already installed, use the documented `upgrade --from` path with the newly
built local binary. Do not register `.build` or a temporary extraction binary as
a login service. The installer does not edit the shell startup PATH. Use the
installed absolute path until PATH is deliberately configured for future shells.
No binary is downloaded or executed from an unreviewed URL.

## 3A. OpenCodex-only setup (noninteractive)

Prerequisites: OpenCodex is already running locally and the owner has identified
its existing private management-key file. Do not create/import provider tokens.
Replace the key-file example with that existing absolute path; never put a token
literal in a command. File mode must be 0600 or stricter and owned by this user.

```sh
# OpenCodex's default origin is http://127.0.0.1:10100.
"$HOME/.local/bin/quotawake" source add pool --kind opencodex \
  --key-file /absolute/path/to/existing-private-management-key
"$HOME/.local/bin/quotawake" source refresh pool --json
"$HOME/.local/bin/quotawake" setup --sources-only --json
"$HOME/.local/bin/quotawake" service install --json
"$HOME/.local/bin/quotawake" service status --json
"$HOME/.local/bin/quotawake" doctor --json
"$HOME/.local/bin/quotawake" accounts --json
```

`--sources-only` disables default Claude/Codex accounts and uses registered
profiles/gateways. Existing profile modes stay unchanged: inspect them before
starting a service. For a new OpenCodex-only installation there are no profiles,
so QuotaWake only observes the gateway. It does not enable OpenCodex activation
or add another readiness loop. OpenCodex owns that setting.

If this source ID already exists, inspect `source list --json` and reuse it.
A refused duplicate add is not a reason to delete another user's configuration.
A non-default port needs `--endpoint http://127.0.0.1:ACTUAL_PORT` on `source add`.
Default origins are conveniences, not automatic service or credential discovery.

CLIProxy uses the same sequence with `--kind cliproxy` and defaults to
`http://127.0.0.1:8317`. Passive refresh is separate from explicit inference
verification, which is not part of installation or the completion check.

## 3B. Official CLI accounts (only when selected)

Use `setup --providers claude --json` or `setup --providers codex --json` for an
explicitly selected default account. They use `~/.claude` and `~/.codex`; executable
detection does not prove sign-in. For other already signed-in CLI homes use
`profile add <id> --tool <tool> --config-dir <directory>`; profiles start in
observation mode. Do not switch profiles to automatic as an installation side effect.
See [ACCOUNTS.md](ACCOUNTS.md) for named profiles and ownership.

## 4. Check completion and report

- Parse JSON and exit codes. Do not scrape the TUI or call interactive setup from
  unattended automation. Do not pipe guessed answers into its changing prompts.
- Confirm `service status --json` reports `running` with a live PID; registered
  configuration alone is not a successful background install.
- Confirm `doctor --json` and `accounts --json` show the configured sources and a
  recent successful observation. Missing or stale quota evidence is not zero.
- `doctor` can exit 1 for paused readiness, unavailable activity, or an unavailable
  source. Read `problems`; do not silently disable activity gates to force success.
- Never call `send`, `profile send`, `source verify`, token refresh, account
  activation, or cooldown reset as an installation test. Those require a separate
  explicit request and can use provider quota or change source behavior.
- Report host, installed version/path, source IDs/endpoints, service state and
  remaining problems without secrets. Explain that the terminal may close after
  service registration, but macOS needs a desktop login and awake machine.

## Maintenance

Use `upgrade --from <reviewed-local-binary>` and then repeat the status checks.
`rollback` restores the previous binary. `service stop` pauses the process;
`service uninstall` removes login startup; `uninstall` removes service/binaries
while retaining settings, logs and provider login directories. Do not delete
retained data as routine cleanup.
