# QuotaWake

**Session readiness for the accounts and tools you already use.**

QuotaWake is a local CLI and per-user background service for Claude Code and Codex.
It observes local usage-window signals and sends a small readiness prompt only
when a reset candidate is due and the configured activity/cooldown gates allow it.

The next product is CLI-only. There is no new macOS app or DMG download step.
The signed 0.0.1 Mac app remains in GitHub release history for existing users.

> Source preview. macOS arm64 is locally tested; Linux has compiler/test evidence.
> Public signed CLI packages and Windows automatic service support are not ready.
> Build the source below. No install command silently downloads or executes remote code.

[Install](#install-once) · [OpenCodex-only setup](#opencodex-only-setup) · [For agents](#for-agents)

> This guide describes the CLI-only review branch. Until it is merged, use
> `git clone --branch codex/quotawake-account-sources https://github.com/jeongjin0/quotawake.git`
> to try this preview. The default branch and historical app release do not yet
> contain all of these commands.

## Install once

Requires Swift 5.9+ and a supported macOS or Linux environment. For local provider
work, install and log into the official `claude` and/or `codex` CLI first.

```sh
git clone https://github.com/jeongjin0/quotawake.git
cd quotawake
swift build -c release --product quotawake
.build/release/quotawake install

# Use the durable installed path, including in a fresh terminal.
"$HOME/.local/bin/quotawake" setup
"$HOME/.local/bin/quotawake" service install
"$HOME/.local/bin/quotawake" doctor
```

Add `$HOME/.local/bin` to your shell's PATH **in its startup file** if you prefer
the short `quotawake` command in future terminals. The install receipt prints
the full path; it does not edit your shell files.

### Close the terminal

- `quotawake daemon`: foreground execution, tied to the terminal session.
- `quotawake service install`: register and start a user background service.
  **You can close the terminal afterward.**
- macOS uses launchd after desktop login; Linux uses `systemd --user`.
- A sleeping, powered-off or logged-out computer cannot send a prompt.
- Default activity policy requires recent user input. SSH/agent work alone may
  not count as activity. `doctor` reports unavailable activity instead of claiming ready.

## Operate

```sh
quotawake status --json
quotawake doctor --json
quotawake logs --limit 20
quotawake service status
quotawake service stop
quotawake service start
quotawake config set readiness.paused true
quotawake config set readiness.paused false
```

`doctor` separates configuration, live service state and activity availability.
Provider-path detection does not verify a provider login; authentication is
reported as `not_checked`. Idle is a normal waiting state. A failed service is
not labelled running merely because its job is registered.

Pausing readiness stops automatic sends; a running daemon can still observe
quota metadata. `service stop` stops the process and its observations. It can
start again at the next login; `service uninstall` removes login startup.

Manual actions can consume a provider request:

```sh
quotawake observe claude
quotawake send codex
```

The readiness prompt defaults to `hi`. No provider token is stored by QuotaWake.
Provider processes run as your user, in an owned working directory; Codex uses
its read-only sandbox. API-billing/gateway environment variables are scrubbed
for official-CLI execution. Provider CLIs can make network requests.

## Accounts and connected tools

```sh
quotawake setup --interactive
quotawake profile add work --tool claude --config-dir "$HOME/.claude-work"
quotawake profile observe work
quotawake accounts
quotawake tui
```

Profiles default to observation only and isolate usage state, logs and CLI homes.
OpenCodex connections observe the existing pool and delegate activation to it.
CLIProxy connections observe metadata; inference verification requires an explicit
usage acknowledgement. Unknown quotas stay unknown. See [account/source guide](docs/ACCOUNTS.md)
for management-key references, ownership, save/cancel and recovery flows.

## OpenCodex-only setup

After installing the CLI, keep OpenCodex running and register its existing
management-key file. The default origin is **http://127.0.0.1:10100**, so its
address can be omitted:

```sh
"$HOME/.local/bin/quotawake" source add pool --kind opencodex \
  --key-file /absolute/path/to/existing-private-management-key
"$HOME/.local/bin/quotawake" source refresh pool --json
"$HOME/.local/bin/quotawake" setup --sources-only --json
"$HOME/.local/bin/quotawake" service install --json
"$HOME/.local/bin/quotawake" accounts
"$HOME/.local/bin/quotawake" tui
```

The key-file path is an example: use the existing private file that belongs to
your OS user, with mode 0600 or stricter. It is a management credential, not a
provider API key. For a custom listener, pass `--endpoint` explicitly. CLIProxy's
default is **http://127.0.0.1:8317** with `--kind cliproxy`.

`setup --sources-only` uses registered profiles/gateways and disables the two
default official-CLI accounts. Existing profile modes stay unchanged. Once the
service is running, it passively rereads gateway accounts about every five
minutes. OpenCodex still owns activation; QuotaWake does not turn it on or
schedule another activation loop. The current preview does not automatically
discover a gateway, its custom port or management credentials.

## For agents

Ask a coding agent to follow [the agent installation guide](docs/AGENT-SETUP.md)
for your selected source and host. It covers a noninteractive installation,
OpenCodex-only setup, JSON/exit-code completion checks, service verification,
maintenance and credential references. It does not use a provider request as an
installation test. Contributor instructions in `AGENTS.md` serve a different purpose.

## Update and recover

Build the reviewed new revision, then explicitly replace your installed CLI:

```sh
swift build -c release --product quotawake
"$HOME/.local/bin/quotawake" upgrade --from "$PWD/.build/release/quotawake"
"$HOME/.local/bin/quotawake" doctor

# Restore the previous installed binary if needed.
"$HOME/.local/bin/quotawake" rollback
```

Upgrade verifies the local candidate's version, stages it, preserves the prior
binary, and preserves whether your service was running or stopped. If restarting
a previously running service fails, it restores the previous binary. Settings
and logs remain in place. This is an explicit local update, not a background updater.

```sh
quotawake service uninstall  # remove background registration, keep the CLI
quotawake uninstall        # remove service and installed binaries, keep user data
```

## Existing 0.0.1 Mac app users

Before registering the new service, quit the old menu-bar app and turn off its
**Launch at Login** switch (or remove its login item in macOS System Settings).
Keep the old app until you have reviewed your configuration and verified the new
service. Do not run both schedulers together. Your existing
`~/Library/Application Support/QuotaWake/` settings and logs remain compatible.
See [migration](docs/MIGRATION.md) for the complete transition.

## Data and behavior

- macOS: `~/Library/Application Support/QuotaWake/`
- Linux: `$XDG_STATE_HOME/quotawake/` or `~/.local/state/quotawake/`
- Override: `QUOTAWAKE_HOME` (also passed to the installed service).

State contains settings, per-tool quota observations, an owned `Run/` directory
and sanitized daily JSONL logs (30-day default retention). Kernel file locks
coordinate daemon ownership and provider operations across processes.

Unknown quota is not zero usage. Observed quota and reset timestamps are used
before optional estimates. A successful send is not itself a claim that a
provider's next window was verified. The tool does not bypass usage limits.

## Development

```sh
swift build --product quotawake
swift test
./Scripts/package_cli.sh release
```

Automated QA uses fake providers. Live provider calls are opt-in.
[Architecture](docs/ARCHITECTURE.md) · [CLI flow](DESIGN.md) ·
[Development](DEVELOPMENT.md) · [Release gates](RELEASE.md) ·
[Readiness](docs/RELEASE-READINESS.md) · [MIT license](LICENSE)
