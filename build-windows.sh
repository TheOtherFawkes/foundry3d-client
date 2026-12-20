#!/usr/bin/env bash
# Builds the Windows version of the game on Linux (see build.sh for the details).
#
#   ./build-windows.sh            GM build into "Test Builds/Foundry3D-windows/" (game, asset library, rules bot)
#   ./build-windows.sh --player   player build into "Test Builds/Foundry3D-windows-player/" (game only)
#   ./build-windows.sh --pack     either of the above, plus a .zip for sharing
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$ROOT/build.sh" windows "$@"
