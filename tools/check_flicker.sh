#!/bin/bash
# Clicks through the windows and compares every picture drawn after a click: nothing may show
# something else for a moment before it settles (client/tests/flicker_check.gd). Needs xvfb-run,
# no server, and leaves your own game settings alone. SHOTS=<folder> saves the pictures of a flicker.
#   tools/check_flicker.sh                 tools, windows, modes and picking things on the map (1 minute)
#   tools/check_flicker.sh _play _dialogs  other parts, all at once: _scene_tools _scene_selections
#                                          _play _windows _dialogs _player (up to an hour)
# Not every report is a fault: pictures that load one by one (Browse...) are reported too.
cd "$(dirname "$0")/.." || exit 1
godot="${GODOT:-$(ls Godot/Godot_v*linux.x86_64 | tail -1)}"
homes="$(mktemp -d)" || exit 1  # the game's own settings go here for the check
unset DISPLAY WAYLAND_DISPLAY
export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent
[ $# = 0 ] && set -- _map
for part in "$@"; do (
	home="$homes/$part"; mkdir -p "$home"
	export XDG_DATA_HOME="$home" XDG_CONFIG_HOME="$home/c" XDG_CACHE_HOME="$home/k"
	[ -n "$SHOTS" ] && export SHOTS="$SHOTS/$part" && mkdir -p "$SHOTS"
	timeout 3600 xvfb-run -a -s "-screen 0 1920x1200x24" "$godot" --audio-driver Dummy --rendering-method gl_compatibility \
		--path client res://tests/flicker_check.tscn -- --only="$part" > "$home/log" 2>&1 || touch "$homes/bad"
	echo "== $part"
	grep -aE "^(PROBLEM|FLICKER CHECK)" "$home/log" || { echo "The check did not finish:"; tail -20 "$home/log"; touch "$homes/bad"; }
	grep -a -A3 "SCRIPT ERROR" "$home/log" && touch "$homes/bad"
) & sleep 1; done
wait
[ ! -e "$homes/bad" ]
