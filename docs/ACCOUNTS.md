# Accounts, sources and terminal dashboard

## Default accounts and named profiles

Default Claude/Codex accounts use `~/.claude` and `~/.codex` explicitly, including
when the login service starts without your terminal environment. Register other
CLI homes as profiles; terminal-only `CLAUDE_CONFIG_DIR` / `CODEX_HOME` changes
do not silently redirect the service. Sign in using the official CLI first.
QuotaWake registers directories and never copies provider tokens.

```sh
# Existing, already signed-in directories; names below are examples.
quotawake profile add work --tool claude --config-dir "$HOME/.claude-work"
quotawake profile add personal --tool codex --config-dir "$HOME/.codex-personal"
quotawake profile observe work
quotawake accounts
quotawake accounts work
quotawake profile mode work automatic
quotawake profile mode work observe-only
quotawake profile list --json
quotawake profile send work --confirm-usage  # explicit inference; uses quota
quotawake profile remove work              # state, logs and login remain
```

Profiles default to **observe-only**. Automatic mode also needs the root service,
global readiness enabled, an unpaused policy, confirmed reset evidence, activity
and cooldown gates. Global prompt/activity/cooldown/pause settings apply on the
next daemon pass. Each profile has an independent `Accounts/<id>/` namespace for
state, logs, working directory and process locks. A removed name can be reattached to the same CLI context; a different context
must use a new name so old observations cannot trigger work for another account.
The default context cannot also
be registered as an enabled profile. At most 32 profiles are supported.

Separate login directories can still contain the same physical account. Identity
across CLI homes and gateways is **unknown**, so keep one automatic execution
owner per account. QuotaWake does not infer identity from emails or merge pools.

## Local gateway sources

Initial connectors accept explicit loopback origins only. Management credentials
are separate from provider tokens and data-plane API keys. Use your gateway's
existing management credential as a reference; never pass a token literal in a
command or URL. QuotaWake does not create, export or import provider credentials.

```sh
quotawake source add pool --kind opencodex \
  --key-file /absolute/path/to/existing-private-management-key
quotawake source add proxy --kind cliproxy \
  --key-env CLIPROXY_MANAGEMENT_KEY
quotawake source list
quotawake source refresh pool
quotawake accounts --json
```

Omitting `--endpoint` uses `http://127.0.0.1:10100` for OpenCodex and
`http://127.0.0.1:8317` for CLIProxy. Set it explicitly for a custom listener.
Defaults follow the upstream [OpenCodex server configuration](https://github.com/lidge-jun/opencodex/blob/v2.100.2/docs-site/src/content/docs/reference/configuration/server.md)
and [CLIProxy example configuration](https://github.com/router-for-me/CLIProxyAPI/blob/v8.0.67/config.example.yaml).
These are defaults, not automatic gateway or key discovery. A key file
must already exist, belong to your OS user, be a regular file with mode 0600 (or
stricter), and contain one management token. Use a protected key file for login
service access: terminal environment references are intentionally not copied
into a service definition. `source add` saves metadata without connecting.
`source remove <id>` disconnects observation while preserving gateway accounts,
credentials and local history. At most 32 sources are supported.

### OpenCodex: observe and delegate

Reads `GET /api/quota-pool`, schema `ocx.quota-pool/1`, without requesting an
upstream quota refresh or activation. OpenCodex owns its pool automation.
QuotaWake shows the source ownership; this endpoint does **not** report whether
that automation is enabled. Missing percentages/windows remain unknown. Source
`measured`, `header` and `estimated` evidence and observation timestamps stay
visible. No QuotaWake readiness send is scheduled for gateway accounts.

### CLIProxy: observe; verify only on request

Reads `GET /v8/management/credentials`. This preview displays account availability
and sign-in/quota-blocked states. Its provider-specific quota signals are not
converted into a universal percentage/window; they remain unknown. Metadata
refreshes never call inference verification, token refresh or cooldown reset.

```sh
quotawake source refresh proxy
# Select a current local a-… ID from accounts (omit its proxy/ prefix):
quotawake source verify proxy a-example --confirm-usage
```

Explicit verification is supported for Claude/Codex entries with an opaque
`auth_index`. It sends an account-pinned minimal inference request through
`POST /v8/management/credentials/verify`; it **uses quota**. A fresh observation
(under five minutes) and `--confirm-usage` are required. Success reports
`inferenceVerified: true`, **`windowConfirmed: false`**. Clearing local cooldown or
completing inference does not prove a new provider quota window. Older proxy
versions without v8 fail with an unavailable state; there is no unsafe fallback.

### Failures and privacy

Requests have bounded time/body size, reject redirects and use no ambient
cookies or credential store. A failure retains the last successful observation,
marks it stale/unavailable, and records a fixed error without upstream text.
The daemon passively refreshes at most every five minutes; account data older
than ten minutes is stale in the overview. Manual `source refresh` retries now.

Public account output uses local opaque IDs, not source emails or auth filenames.
Private mode-0600 caches retain only opaque selectors and typed status fields for
pinning an explicit operation. Removing/re-adding a source creates a new instance
identity; an old selector cache cannot be reused for the replacement.

## Guided setup and dashboard

```sh
quotawake setup --interactive  # review default account selection; save/cancel
quotawake setup --sources-only --json  # registered profiles/gateways; default accounts off
quotawake tui                  # overview → account detail → back
quotawake tui --once            # one printable overview, no input required
```

Setup checks executable availability, not provider sign-in. Add a profile or
source before setup when you only want those sources. Saving does not install a
service or send inference. In the dashboard: `open <id>`, `settings`, `pause`,
`resume`, `refresh`, `quit`. Settings stage idle/cooldown edits, then save together
or discard. Named-profile detail can change its mode with a save confirmation.
CLIProxy detail requires typing `VERIFY` before inference. EOF closes the dashboard.
Closing the dashboard does not stop a separately installed service.

For noninteractive installation and completion checks, see [AGENT-SETUP.md](AGENT-SETUP.md).
