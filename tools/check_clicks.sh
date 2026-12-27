#!/usr/bin/env bash
# Clicks on every kind of thing, as the GM and as a player: the Selection window has to show each time
# (client/tests/click_check.gd). build.sh runs it before every build, so nothing gets in that breaks it.
# On a screen nobody sees, with its own settings, so the layout of the windows here stays as it is.
#   SHOTS=<folder> tools/check_clicks.sh       with pictures

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-$(ls "$ROOT"/Godot/Godot_v4*_linux.x86_64 2>/dev/null | sort | tail -n 1)}"
[ -x "$GODOT" ] || { echo "Godot not found."; exit 1; }
command -v xvfb-run > /dev/null || { echo "This check needs xvfb-run (Debian, Ubuntu, Mint: sudo apt install xvfb)."; exit 1; }
OWN="$(mktemp -d)"
trap 'rm -rf "$OWN"' EXIT
[ -d "$ROOT/client/.godot" ] || timeout 900 "$GODOT" --headless --path "$ROOT/client" --import > /dev/null 2>&1
XDG_DATA_HOME="$OWN/data" XDG_CONFIG_HOME="$OWN/config" timeout 600 xvfb-run -a -s "-screen 0 1920x1200x24" \
	"$GODOT" --audio-driver Dummy --rendering-method gl_compatibility --path "$ROOT/client" res://tests/click_check.tscn > "$OWN/log" 2>&1
grep -E "^PROBLEM|SCRIPT ERROR|^CLICK CHECK" -A 1 "$OWN/log" | sort | uniq -c | sort -rn | head -60
[ -z "${ALL:-}" ] || cat "$OWN/log"
grep -q "^CLICK CHECK: .* 0 problems" "$OWN/log" && ! grep -q "SCRIPT ERROR" "$OWN/log"
