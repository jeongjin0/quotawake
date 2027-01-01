# QuotaWake Usage Limits & Resets

Ask Claude what your plan's usage limits are, whether Anthropic or OpenAI has reset everyone's usage lately, and when your own window refreshes. Answers link to the provider's page or the team post they come from.

It covers Claude plans (Free, Pro, Max, Ultra, Team) and Codex on ChatGPT plans (Free, Go, Plus, Pro, Business). No account, key or other app is needed.

## Try asking

- "What are the 5-hour and weekly limits on Claude Max compared with Pro?"
- "When did OpenAI last reset Codex usage for everyone?"
- "I sent my first Claude Code message at 9:10 this morning in New York. When does my 5-hour window refresh?"
- "My Codex weekly limit ran out and I bought a reset. I sent my first request Tuesday at 2 p.m. Pacific. When does that week end?"

## What it can't tell you

- **How much you have left.** The plugin can't see your account. Use `/usage` in Claude Code, `/status` in Codex, or the Usage page in your settings. If those disagree with a calculated time, trust them.
- **Amounts nobody has published.** Anthropic gives most limits as multiples of Pro, and OpenAI gives estimates for some models. The plugin says "not published" instead of guessing.
- **Whether your account was reset.** The log records announcements. Some have no post confirming that the reset finished, and the answer says so.

## What it runs and sends

The plugin is one skill with one readable Python script (`skills/usage-limits/scripts/limits.py`, Python 3.9 or later, no packages). Claude runs it when your question is about usage limits.

- **Fetches:** `https://quotawake.com/limits/v1/limits.json` for plan limits and `https://quotawake.com/resets/v1/resets.json` for resets. Each is a plain GET request with the user agent `quotawake-plugin/1.0.0`. Window times are calculated on the machine running the script, with no request.
- **Sends:** nothing from your conversation, files, account or credentials. Like any web request, it shows your IP address to the site's host, Cloudflare. See the [privacy notice](https://quotawake.com/privacy/).
- **Stores:** nothing.
- **Without a connection:** it uses the copy bundled with the plugin and tells you that copy's date. Some Claude environments block code from reaching other sites, so you may see this in chat.

There are no hooks, MCP servers, background processes or settings changes.

## If something looks wrong

- **The answer says it used a bundled copy:** the site couldn't be reached. Check the [limits](https://quotawake.com/limits/) or [resets](https://quotawake.com/resets/) page for the current data.
- **It asks for your time zone:** times are worked out in the zone you give, because the script may run on a machine in another one.
- **A limit or reset is out of date:** [open an issue](https://github.com/jeongjin0/quotawake/issues) with a link to the official post, or write to hello@quotawake.com.

## License

The code is MIT. The limits and reset data are [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), credit QuotaWake. This is an independent project, not affiliated with Anthropic or OpenAI.
