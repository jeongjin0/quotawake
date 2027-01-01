#!/usr/bin/env bash
# Refresh the limits and reset data bundled with the Claude plugin, and raise its patch version if the data changed.
set -euo pipefail
cd "$(dirname "$0")/../plugins/quotawake"
data=skills/usage-limits/data
tmp=$(mktemp -d); trap 'rm -f "$tmp"/*.json; rmdir "$tmp"' EXIT
curl -fsS https://quotawake.com/limits/v1/limits.json -o "$tmp/limits.json"
curl -fsS https://quotawake.com/resets/v1/resets.json -o "$tmp/resets.json"
python3 -m json.tool "$tmp/limits.json" >/dev/null
python3 -m json.tool "$tmp/resets.json" >/dev/null
if cmp -s "$tmp/limits.json" $data/limits.json && cmp -s "$tmp/resets.json" $data/resets.json; then
  echo "Bundled data is current."; exit 0
fi
cp "$tmp"/*.json $data/
python3 - <<'PY'
import json, re
manifest = open(".claude-plugin/plugin.json", encoding="utf-8").read()
old = json.loads(manifest)["version"]
major, minor, patch = old.split(".")
new = f"{major}.{minor}.{int(patch) + 1}"
for path in (".claude-plugin/plugin.json", "skills/usage-limits/scripts/limits.py", "README.md"):
    text = open(path, encoding="utf-8").read()
    if old not in text:
        raise SystemExit(f"{old} not found in {path}")
    open(path, "w", encoding="utf-8").write(text.replace(old, new))
print(f"Updated bundled data: {old} -> {new}")
PY
