#!/usr/bin/env python3
"""Look up published Claude and Codex usage limits, announced resets and window times.

Reads two public JSON files from quotawake.com and falls back to the copies in
../data when they can't be fetched. Sends nothing except the two GET requests.
"""
import argparse
import json
import re
import sys
import urllib.request
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

VERSION = "1.0.0"
DATA = Path(__file__).resolve().parent.parent / "data"
URLS = {
    "limits": "https://quotawake.com/limits/v1/limits.json",
    "resets": "https://quotawake.com/resets/v1/resets.json",
}
TIMER = {
    "claude": "/usage in Claude Code, or Settings > Usage on claude.ai",
    "codex": "/status in Codex, or the Usage page in ChatGPT settings",
}
RULES = {
    "claude": "https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work",
    "codex": "https://help.openai.com/en/articles/20001516-managing-usage-with-gpt-6-astra-in-chatgpt-and-codex",
}
KINDS = {
    "automatic_reset": "automatic reset",
    "banked_reset": "banked reset (the account holder applies it)",
    "limit_change": "limit change (not a reset)",
}


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def usable(name, data):
    """True when the file has the fields this script prints."""
    try:
        if name == "limits":
            date.fromisoformat(data["updated_on"])
            return bool(data["plans"]) and all(
                p["id"] and p["name"] and p["tool"] and p["five_hour"]["text"]
                and p["weekly"]["text"] and p["source"]["url"] and p["checked_on"]
                for p in data["plans"])
        return bool(data["records"]) and all(
            date.fromisoformat(r["date"]) and r["tool"] and r["type"] and r["source_url"]
            for r in data["records"])
    except (KeyError, TypeError, ValueError):
        return False


def load(name, offline):
    """Return (data, where it came from)."""
    if not offline:
        request = urllib.request.Request(
            URLS[name], headers={"User-Agent": f"quotawake-plugin/{VERSION}"})
        try:
            with urllib.request.build_opener(NoRedirect).open(request, timeout=8) as reply:
                data = json.loads(reply.read(2_000_000))
            if usable(name, data):
                return data, "live data from quotawake.com"
        except (OSError, ValueError):
            pass
    data = json.loads((DATA / f"{name}.json").read_text(encoding="utf-8"))
    day = data["updated_on"] if name == "limits" else max(r["date"] for r in data["records"])
    return data, f"BUNDLED COPY dated {day}; the live data couldn't be read, so newer changes may be missing"


def clean(text):
    """One printable line, so fetched text can't reshape the output."""
    return re.sub(r"\s+", " ", "".join(c if c.isprintable() else " " for c in str(text))).strip()[:600]


def words(text):
    text = text.lower().replace("×", "x")
    return [w for w in re.findall(r"[a-z]+|\d+x?", text)
            if w not in ("claude", "chatgpt", "codex", "openai", "anthropic", "plan", "gpt")]


def find_plans(plans, query):
    """Exact name first, then former names, then every plan that contains all the words."""
    want = words(query)
    for key in ("name", "former_name"):
        exact = [p for p in plans if p.get(key) and words(p[key]) == want]
        if exact:
            return exact
    return [p for p in plans if want and all(w in words(p["name"]) for w in want)]


def show_plan(args):
    data, origin = load("limits", args.offline)
    plans = [p for p in data["plans"] if p["tool"] == args.tool]
    chosen = find_plans(plans, args.plan) if args.plan else plans
    if not chosen:
        names = ", ".join(clean(p["name"]) for p in plans)
        sys.exit(f'No {args.tool} plan called "{clean(args.plan)}". Known plans: {names}.')
    print(f"Data: {origin}. List updated {data['updated_on']}.")
    for p in chosen:
        former = f" (formerly {clean(p['former_name'])})" if p.get("former_name") else ""
        print(f"\n{clean(p['provider'])} {clean(p['name'])}{former}")
        if p.get("covers"):
            print(f"  Covers: {clean(p['covers'])}")
        print(f"  5-hour limit: {clean(p['five_hour']['text'])}")
        print(f"  Weekly limit: {clean(p['weekly']['text'])}")
        if p.get("fable"):
            print(f"  Fable models: {clean(p['fable']['text'])}")
            print(f"  Fable source: {clean(p['fable']['source']['url'])}")
        print(f"  Official source: {clean(p['source']['url'])} (checked {clean(p['checked_on'])})")
    ids = {p["id"] for p in chosen}
    estimates = [m for m in data.get("model_estimates", []) if ids & set(m["plans"])]
    if estimates:
        print("\nOpenAI's own estimate of local messages per 5 hours (Plus and Business Standard):")
        for m in estimates:
            print(f"  {clean(m['model'])}: {m['min']}-{m['max']}")
        print(f"  Official source: {clean(estimates[0]['source']['url'])} (checked {clean(estimates[0]['checked_on'])})")
    provider = plans[0]["provider"]
    now = datetime.now(timezone.utc)
    recent = []
    for c in data.get("changes", []):
        ends = datetime.fromisoformat(c["ends_at"]) if c.get("ends_at") else None
        age = (now.date() - date.fromisoformat(c["date"])).days
        if c["provider"] == provider and (ends > now if ends else 0 <= age <= 60):
            recent.append(c)
    if recent:
        print("\nIn effect now or changed in the last 60 days:")
        for c in recent:
            print(f"  {c['date']}: {clean(c['title'])} {clean(c['summary'])}")
            print(f"    Official source: {clean(c['source']['url'])}")
    print(f"\nFor how much an account has left: {TIMER[args.tool]}.")


def show_resets(args):
    data, origin = load("resets", args.offline)
    tools = [args.tool] if args.tool else ["claude", "codex"]
    print(f"Data: {origin}. Dates are the UTC dates of the announcements.")
    for tool in tools:
        rows = sorted((r for r in data["records"] if r["tool"].lower() == tool),
                      key=lambda r: r["date"], reverse=True)
        last = next((r for r in rows if r["type"] == "automatic_reset"), None)
        print(f"\n{tool.capitalize()}")
        if last:
            days = (datetime.now(timezone.utc).date() - date.fromisoformat(last["date"])).days
            print(f"  Latest automatic reset: {last['date']} ({days} days ago)")
        print("  Most recent entries:")
        shown = rows[:args.count]
        if last and last not in shown:
            shown.append(last)
        for r in shown:
            kind = KINDS.get(r["type"], clean(r["type"]))
            scope = clean(r["target"]) if r.get("target") else "scope not stated in the log"
            state = ""
            if r["type"] == "automatic_reset":
                state = "; completion confirmed" if r.get("completion_confirmed") else "; completion not confirmed"
            print(f"  {r['date']}: {kind}; {scope}{state}")
            print(f"    Source: {clean(r['source_url'])}")
    print("\nAn announcement doesn't guarantee that a particular account was reset. Check "
          + " and ".join(TIMER[t] for t in tools) + ".")


def parse_time(text, tz):
    try:
        moment = datetime.fromisoformat(text.strip().replace("Z", "+00:00"))
    except ValueError:
        sys.exit(f'Can\'t read the time "{clean(text)}". Use YYYY-MM-DD HH:MM.')
    if len(text.strip()) <= 10:
        sys.exit("Include the time of day, as in 2027-01-02 09:10.")
    if moment.tzinfo:
        return moment.astimezone(tz or moment.tzinfo)
    if not tz:
        sys.exit("Which time zone? Pass --tz, as in --tz America/New_York, or add an offset to the time.")
    early, late = moment.replace(tzinfo=tz, fold=0), moment.replace(tzinfo=tz, fold=1)
    if early.utcoffset() != late.utcoffset():
        sys.exit("The clocks change at that local time, so it is skipped or happens twice. Add a UTC offset to the time.")
    return early


def later(moment, hours):
    """Add real elapsed hours, so a clock change in between doesn't shift the answer."""
    return (moment.astimezone(timezone.utc) + timedelta(hours=hours)).astimezone(moment.tzinfo)


def show_window(args):
    try:
        tz = ZoneInfo(args.tz) if args.tz else None
    except (OSError, ValueError, KeyError):  # ZoneInfoNotFoundError is a KeyError
        sys.exit(f'Unknown time zone "{clean(args.tz)}". Use a name such as Asia/Seoul, or add a UTC offset to the time.')
    if not (args.first or args.weekly_shown or args.paid_reset_first):
        sys.exit("Pass --first, --weekly-shown or --paid-reset-first.")
    if args.paid_reset_first and args.tool != "codex":
        sys.exit("--paid-reset-first is for Codex only.")
    now = datetime.now(timezone.utc)

    if tz:
        print(f"Now: {now.astimezone(tz).strftime('%a %Y-%m-%d %H:%M %Z')}")

    def line(label, moment):
        left = int((moment - now).total_seconds() // 60)
        if left > 0:
            days, rest = divmod(left, 1440)
            when = "in " + (f"{days}d " if days else "") + f"{rest // 60}h {rest % 60}m"
        else:
            when = "already passed"
        print(f"{label}: {moment.strftime('%a %Y-%m-%d %H:%M')} {moment.tzname()} ({when})")
        return left > 0

    def started(text):
        moment = parse_time(text, tz)
        if moment > now + timedelta(minutes=1):
            print("Note: that first message is in the future, so this is what would happen if it is sent then.")
        return moment

    if args.first:
        if not line("5-hour window refreshes", later(started(args.first), 5)):
            print("  The next 5-hour window starts with the next message.")
        print("  This doesn't refill the weekly limit. "
              + ("Verified Ultra accounts have no 5-hour limit." if args.tool == "claude"
                 else "Codex Pro and Business Premium have no 5-hour limit."))
    if args.weekly_shown:
        if not line("Weekly reset shown in the account", parse_time(args.weekly_shown, tz)):
            print("  Look up the new weekly reset in the account; it isn't worked out from the old one.")
    if args.paid_reset_first:
        line("Weekly window after the paid reset refreshes", later(started(args.paid_reset_first), 168))
    print(f"Official window rules: {RULES[args.tool]}")
    print(f"These are estimates. The account's own timer takes priority: {TIMER[args.tool]}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    plan = commands.add_parser("plan", help="published limits for a plan")
    plan.add_argument("--tool", choices=TIMER, required=True)
    plan.add_argument("--plan")
    plan.set_defaults(run=show_plan)
    resets = commands.add_parser("resets", help="latest announced resets")
    resets.add_argument("--tool", choices=TIMER)
    resets.add_argument("--count", type=int, choices=range(1, 21), default=3, metavar="1-20")
    resets.set_defaults(run=show_resets)
    for command in (plan, resets):
        command.add_argument("--offline", action="store_true", help="use the bundled copy")
    window = commands.add_parser("window", help="when a usage window refreshes")
    window.add_argument("--tool", choices=TIMER, required=True)
    window.add_argument("--first", help="first message in the current 5-hour window")
    window.add_argument("--weekly-shown", help="weekly reset time shown in the account")
    window.add_argument("--paid-reset-first", help="first Codex request after a paid reset")
    window.add_argument("--tz", help="time zone, such as America/New_York")
    window.set_defaults(run=show_window)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
