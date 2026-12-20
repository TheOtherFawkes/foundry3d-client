#!/usr/bin/env bash
# Builds the Linux version of the game (see build.sh for the details).
#
#   ./build-linux.sh            GM build into "Test Builds/Foundry3D-linux/" (game, asset library, rules bot)
#   ./build-linux.sh --player   player build into "Test Builds/Foundry3D-linux-player/" (game only)
#   ./build-linux.sh --pack     either of the above, plus a .tar.xz for sharing
#   ./build-linux.sh --run      just start the game from the source files (no export, fast testing)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for arg in "$@"; do
	if [ "$arg" = --run ]; then
		GODOT="${GODOT:-$(ls "$ROOT"/Godot/Godot_v4*_linux.x86_64 2>/dev/null | sort | tail -n 1)}"
		exec "$GODOT" --path "$ROOT/client"
	fi
done
exec "$ROOT/build.sh" linux "$@"
