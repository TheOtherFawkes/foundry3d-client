#!/usr/bin/env bash
# Builds the Linux version of the game into "Test Builds/Foundry3D-linux/".
#
#   ./build-linux.sh          export a fresh build (the previous one moves to "Test Builds/old-<date>/")
#   ./build-linux.sh --pack   the same, plus Foundry3D-linux.tar.xz for sharing
#   ./build-linux.sh --run    just start the game from the source files (no export, fast testing)
#   ./build-linux.sh --player a player build: no asset library (players get what a scene uses from Foundry)
#
# Needs: the Godot 4.8 editor in Godot/ (or set GODOT=/path/to/godot) with its
# export templates installed. Node and the rules bot's packages are taken from the
# previous build; if there is none, from rules-bot/node_modules and the system's node.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="$ROOT/Test Builds"
BUILD="$OUT_DIR/Foundry3D-linux"
TIMEOUT=900   # seconds Godot may take for one step

fail() { echo; echo "ERROR: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

PACK=0; RUN=0; PLAYER=0
for arg in "$@"; do
	case "$arg" in
		--pack) PACK=1 ;;
		--run) RUN=1 ;;
		--player) PLAYER=1 ;;
		-h|--help) sed -n '2,11p' "$0"; exit 0 ;;
		*) fail "Unknown option '$arg'. Use --pack, --run, --player or --help." ;;
	esac
done

# Find Godot.
if [ -z "${GODOT:-}" ]; then
	GODOT="$(ls "$ROOT"/Godot/Godot_v4*_linux.x86_64 2>/dev/null | sort | tail -n 1 || true)"
fi
[ -n "$GODOT" ] && [ -x "$GODOT" ] || fail "Godot not found. Put the Godot 4.8 Linux editor in $ROOT/Godot/ or run with GODOT=/path/to/godot."

if [ "$RUN" = 1 ]; then
	step "Starting the game from source"
	exec "$GODOT" --path "$ROOT/client"
fi

TEMPLATES="$HOME/.local/share/godot/export_templates"
ls "$TEMPLATES" 2>/dev/null | grep -q . || fail "No Godot export templates in $TEMPLATES. Install them from the Godot editor: Editor > Manage Export Templates > Download and Install."

mkdir -p "$OUT_DIR"

# Move the previous build aside (never deleted).
OLD=""
if [ -d "$BUILD" ]; then
	when="$(date -r "$BUILD/Foundry3D.x86_64" +%F 2>/dev/null || date -r "$BUILD" +%F)"
	OLD="$OUT_DIR/old-$when"
	[ -e "$OLD/Foundry3D-linux" ] && OLD="$OUT_DIR/old-$when-$(date +%H%M%S)"
	step "Moving the previous build to ${OLD#$ROOT/}"
	mkdir -p "$OLD"
	mv "$BUILD" "$OLD/"
	[ -f "$OUT_DIR/Foundry3D-linux.tar.xz" ] && mv "$OUT_DIR/Foundry3D-linux.tar.xz" "$OLD/"
	PREV="$OLD/Foundry3D-linux"
else
	PREV=""
fi
mkdir -p "$BUILD/rules-bot"

step "Importing the project (Godot)"
( cd "$ROOT/client" && timeout "$TIMEOUT" "$GODOT" --headless --import ) > "$OUT_DIR/godot-import.log" 2>&1 \
	|| fail "Godot import failed or timed out. Details: $OUT_DIR/godot-import.log"

step "Exporting the game (Godot)"
( cd "$ROOT/client" && timeout "$TIMEOUT" "$GODOT" --headless --export-release "Linux" "$BUILD/Foundry3D.x86_64" ) > "$OUT_DIR/godot-export.log" 2>&1 \
	|| fail "Godot export failed or timed out. Details: $OUT_DIR/godot-export.log"
[ -s "$BUILD/Foundry3D.x86_64" ] || fail "Godot finished but made no game file. Details: $OUT_DIR/godot-export.log"
if grep -qiE "^ERROR|SCRIPT ERROR|Parse Error" "$OUT_DIR/godot-export.log"; then
	echo "Warning: Godot reported errors during export (the build may still work):"
	grep -iE "^ERROR|SCRIPT ERROR|Parse Error" "$OUT_DIR/godot-export.log" | head -n 10
fi
rm -f "$OUT_DIR/godot-import.log" "$OUT_DIR/godot-export.log"

step "Copying the guides and credits"
cp "$ROOT/client/sounds/CREDITS.md" "$ROOT/client/sounds/LICENSE-Kenney-InterfaceSounds.txt" \
	"$ROOT/LLM.md" "$ROOT/PLAYER-HOWTO.md" "$BUILD/"

if [ "$PLAYER" = 0 ]; then
	step "Copying the asset library (GM build)"
	for lib in assets assets-external; do
		if [ -f "$ROOT/client/$lib/index.json" ]; then
			cp -a "$ROOT/client/$lib" "$BUILD/" || fail "Copying client/$lib failed."
		fi
	done
fi

step "Copying the rules bot"
cp "$ROOT"/rules-bot/*.js "$ROOT/rules-bot/package.json" "$ROOT/rules-bot/package-lock.json" \
	"$ROOT/rules-bot/config.example.json" "$BUILD/rules-bot/"
[ -f "$ROOT/rules-bot/.gitignore" ] && cp "$ROOT/rules-bot/.gitignore" "$BUILD/rules-bot/"

# Node and the bot's packages.
if [ -n "$PREV" ] && [ -x "$PREV/node/bin/node" ]; then
	cp -a "$PREV/node" "$BUILD/"
elif command -v node >/dev/null; then
	echo "No Node in the previous build; using this computer's node ($(node --version))."
	mkdir -p "$BUILD/node/bin"; cp "$(command -v node)" "$BUILD/node/bin/node"
else
	fail "No Node found (none in the previous build, none installed). Install Node, or copy a portable Node into $BUILD/node/."
fi
if [ -n "$PREV" ] && [ -d "$PREV/rules-bot/node_modules" ] \
	&& cmp -s "$PREV/rules-bot/package-lock.json" "$ROOT/rules-bot/package-lock.json"; then
	cp -a "$PREV/rules-bot/node_modules" "$BUILD/rules-bot/"
else
	echo "Installing the bot's packages (the package list changed or there was no previous build)..."
	( cd "$BUILD/rules-bot" && "$BUILD/node/bin/node" "$(dirname "$(readlink -f "$(command -v npm)")")/npm-cli.js" ci --omit=dev --os=linux --cpu=x64 ) \
		|| fail "npm ci failed. Is npm installed and is the internet reachable?"
fi

# Keep the host's own bot data (scenes, settings) from the previous build.
if [ -n "$PREV" ]; then
	for f in scenes import config.json current-scene.json; do
		[ -e "$PREV/rules-bot/$f" ] && cp -a "$PREV/rules-bot/$f" "$BUILD/rules-bot/"
	done
fi
mkdir -p "$BUILD/rules-bot/scenes" "$BUILD/rules-bot/import"

step "Checking the bot files"
for f in "$BUILD"/rules-bot/*.js; do
	"$BUILD/node/bin/node" --check "$f" || fail "Bot file has an error: $f"
done

if [ "$PACK" = 1 ]; then
	step "Packing Foundry3D-linux.tar.xz (takes a few minutes)"
	( cd "$OUT_DIR" && tar cJf Foundry3D-linux.tar.xz \
		--exclude=Foundry3D-linux/rules-bot/scenes/* --exclude=Foundry3D-linux/rules-bot/import/* \
		--exclude=Foundry3D-linux/rules-bot/config.json --exclude=Foundry3D-linux/rules-bot/current-scene.json \
		--exclude=Foundry3D-linux/rules-bot/.browser-profile --exclude=Foundry3D-linux/assets-external \
		Foundry3D-linux ) || fail "Packing failed."
fi

echo
echo "Done. Start it with:"
echo "  cd \"$BUILD\" && ./Foundry3D.x86_64"
[ "$PACK" = 1 ] && echo "Shareable file: $OUT_DIR/Foundry3D-linux.tar.xz"
[ -n "$OLD" ] && echo "Previous build: $OLD"
exit 0
