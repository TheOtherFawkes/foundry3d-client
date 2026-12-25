#!/bin/bash
# Uses every control of the GM's and players' windows with mouse and keyboard and writes down what each
# changed (client/tests/controls_check.gd says how to read it). Needs xvfb-run, no server, and leaves
# your own game settings alone. The report is for reading: look at the lines with NOTHING and COVERED.
#   tools/check_controls.sh <report file> [--only=_scene_tools|_scene_selections|_play|_windows|_dialogs|_player]
cd "$(dirname "$0")/.." || exit 1
out="$(realpath "${1:?where to write the report}")"; shift
godot="${GODOT:-$(ls Godot/Godot_v*linux.x86_64 | tail -1)}"
home="$(mktemp -d)" || exit 1
export XDG_DATA_HOME="$home" XDG_CONFIG_HOME="$home/c" XDG_CACHE_HOME="$home/k"
timeout "${LIMIT:-3000}" xvfb-run -a -s "-screen 0 1920x1200x24" "$godot" --audio-driver Dummy --rendering-method gl_compatibility --path client res://tests/controls_check.tscn -- "--out=$out" "$@" > "$out.log" 2>&1
grep -E "^CONTROLS CHECK" "$out.log" || { echo "It did not finish:"; tail -20 "$out.log"; exit 1; }
grep -A3 "SCRIPT ERROR" "$out.log" | head -60
! grep -q "SCRIPT ERROR" "$out.log"
