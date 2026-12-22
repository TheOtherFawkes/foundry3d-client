#!/bin/bash
# Checks the GM's menus (client/tests/menu_check.gd says what for). Needs no server and
# leaves your own game settings alone.
#   tools/check_menus.sh            check, at 1280x720 and 1920x1080
#   tools/check_menus.sh --write    write the list of controls anew, after a wanted change
cd "$(dirname "$0")/.." || exit 1
godot="${GODOT:-$(ls Godot/Godot_v*linux.x86_64 | tail -1)}"
home="$(mktemp -d)" || exit 1  # the game's own settings go here for the check
export XDG_DATA_HOME="$home" XDG_CONFIG_HOME="$home/c" XDG_CACHE_HOME="$home/k"
bad=0
for size in 1280x720 1920x1080; do
	echo "== $size"
	timeout 600 "$godot" --headless --path client res://tests/menu_check.tscn -- --size=$size "$@" > "$home/log" 2>&1 || bad=1
	grep -E "^(PROBLEM|MENU CHECK|Written)" "$home/log" || { echo "The check did not finish:"; tail -20 "$home/log"; bad=1; }
	grep -A3 "SCRIPT ERROR" "$home/log" && bad=1
done
exit $bad
