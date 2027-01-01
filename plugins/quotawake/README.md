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

## What it reads and sends

The plugin is one skill: written instructions and two reference files. It contains no scripts, hooks, MCP servers or background processes, and it changes no settings.

- **Reads:** the bundled limits and reset list. When Claude has a web fetch tool, the skill also asks it to open `https://quotawake.com/limits/` or `https://quotawake.com/resets/feed.xml` for newer entries. Claude may ask your permission first.
- **Sends:** the skill adds nothing from your conversation, files or account to those addresses. Like any web request, the fetch shows the IP address it comes from to the site's host, Cloudflare. See the [privacy notice](https://quotawake.com/privacy/).
- **Stores:** nothing.
- **Without web access:** answers come from the bundled copy, with its date.

## If something looks wrong

- **The answer says it used a bundled copy:** Claude couldn't open the site. Check the [limits](https://quotawake.com/limits/) or [resets](https://quotawake.com/resets/) page for the current data.
- **It asks for your time zone:** window times are worked out in the zone you give.
- **A limit or reset is out of date:** [open an issue](https://github.com/jeongjin0/quotawake/issues) with a link to the official post, or write to hello@quotawake.com.

## License

The code is MIT. The limits and reset data are [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), credit QuotaWake. This is an independent project, not affiliated with Anthropic or OpenAI.
