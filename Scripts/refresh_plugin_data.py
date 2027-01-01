#!/usr/bin/env python3
"""Rebuild the reference files bundled with the Claude plugin from the live site data.

Raises the plugin's patch version when the data changed. --check only reports.
"""
import json
import re
import sys
import urllib.request
from datetime import date
from pathlib import Path

PLUGIN = Path(__file__).resolve().parent.parent / "plugins/quotawake"
DATA = PLUGIN / "skills/usage-limits/data"
RECENT = 12  # entries kept per tool
KINDS = {
    "automatic_reset": "automatic reset",
    "banked_reset": "banked reset (the account holder applies it)",
    "limit_change": "limit change (not a reset)",
}


def fetch(path):
    request = urllib.request.Request(
        "https://quotawake.com" + path, headers={"User-Agent": "quotawake-plugin-build"})
    with urllib.request.urlopen(request, timeout=20) as reply:
        return json.load(reply)


def cell(text):
    return re.sub(r"\s+", " ", str(text)).replace("|", "/").strip()


def limits_page(data):
    out = [f"# Published usage limits, updated {data['updated_on']}", "",
           "Source: https://quotawake.com/limits/ (CC BY 4.0). Each row links to the provider's own page.", ""]
    for tool, title in (("claude", "Claude"), ("codex", "Codex on ChatGPT plans")):
        plans = [p for p in data["plans"] if p["tool"] == tool]
        out += [f"## {title}", "", "| Plan | 5-hour limit | Weekly limit | Fable models | Official source | Checked |",
                "| --- | --- | --- | --- | --- | --- |"]
        for p in plans:
            name = p["name"] + (f" (formerly {p['former_name']})" if p.get("former_name") else "")
            name += f"; covers {p['covers']}" if p.get("covers") else ""
            fable = p["fable"]["text"] if p.get("fable") else "-"
            out.append("| " + " | ".join(cell(c) for c in (
                name, p["five_hour"]["text"], p["weekly"]["text"], fable, p["source"]["url"], p["checked_on"])) + " |")
        fable = next((p["fable"]["source"]["url"] for p in plans if p.get("fable")), None)
        if fable:
            out += ["", f"Fable rules: {fable}"]
        out.append("")
    estimates = data.get("model_estimates", [])
    if estimates:
        names = {p["id"]: p["name"] for p in data["plans"]}
        out += ["## OpenAI's own estimates of local messages per 5 hours", "",
                "| Model | Messages | Plans | Official source | Checked |", "| --- | --- | --- | --- | --- |"]
        for m in estimates:
            out.append("| " + " | ".join(cell(c) for c in (
                m["model"], f"{m['min']}-{m['max']}", ", ".join(names.get(i, i) for i in m["plans"]),
                m["source"]["url"], m["checked_on"])) + " |")
        out.append("")
    out += ["## Changes", ""]
    for c in sorted(data.get("changes", []), key=lambda c: c["date"], reverse=True):
        ends = f" Ends {c['ends_at']}." if c.get("ends_at") else ""
        out.append(f"- {c['date']}, {c['provider']}: {cell(c['title'])} {cell(c['summary'])}{ends} Source: {c['source']['url']}")
    return "\n".join(out) + "\n"


def resets_page(data):
    newest = max(r["date"] for r in data["records"])
    out = [f"# Announced usage resets, newest entry {newest}", "",
           "Source: https://quotawake.com/resets/ (CC BY 4.0). Dates are the UTC dates of the announcements, newest first.", ""]
    for tool in ("Claude", "Codex"):
        rows = sorted((r for r in data["records"] if r["tool"] == tool), key=lambda r: r["date"], reverse=True)
        last = next(r for r in rows if r["type"] == "automatic_reset")
        shown = rows[:RECENT] + ([last] if last not in rows[:RECENT] else [])
        out += [f"## {tool}", "", f"Latest automatic reset: {last['date']}", "",
                "| Date | What | Who | Completion | Source |", "| --- | --- | --- | --- | --- |"]
        for r in shown:
            date.fromisoformat(r["date"])
            done = "-"
            if r["type"] == "automatic_reset":
                done = "confirmed" if r.get("completion_confirmed") else "not confirmed"
            out.append("| " + " | ".join(cell(c) for c in (
                r["date"], KINDS.get(r["type"], r["type"]), r.get("target") or "not stated", done, r["source_url"])) + " |")
        out.append("")
    return "\n".join(out)


def main():
    pages = {"limits.md": limits_page(fetch("/limits/v1/limits.json")),
             "resets.md": resets_page(fetch("/resets/v1/resets.json"))}
    changed = [n for n, text in pages.items()
               if not (DATA / n).exists() or (DATA / n).read_text(encoding="utf-8") != text]
    if not changed:
        print("Bundled data is current.")
        return
    if "--check" in sys.argv:
        sys.exit("Out of date: " + ", ".join(changed))
    first = not (DATA / "limits.md").exists()
    for name in changed:
        (DATA / name).write_text(pages[name], encoding="utf-8")
    manifest = PLUGIN / ".claude-plugin/plugin.json"
    text = manifest.read_text(encoding="utf-8")
    old = json.loads(text)["version"]
    if first:
        print("Created bundled data for", old)
        return
    major, minor, patch = old.split(".")
    new = f"{major}.{minor}.{int(patch) + 1}"
    manifest.write_text(text.replace(f'"version": "{old}"', f'"version": "{new}"'), encoding="utf-8")
    print(f"Updated {', '.join(changed)}: {old} -> {new}")


if __name__ == "__main__":
    main()
