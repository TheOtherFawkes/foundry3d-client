#!/usr/bin/env bash
# Builds the game for Linux or Windows into "Test Builds/".
#
#   ./build.sh linux             GM build: the game, the asset library, the rules bot and Node
#   ./build.sh windows           the same for Windows
#   ./build.sh linux --player    player build: the game only (players get every asset from Foundry)
#   ./build.sh windows --pack    any of the above, plus a file to share (.tar.xz on Linux, .zip on Windows)
#
# Folders: Foundry3D-<platform> (GM) and Foundry3D-<platform>-player. The previous
# build moves to "Test Builds/old-<date>/" (never deleted).
#
# With Godot's debug templates installed (linux_debug.x86_64, windows_debug_x86_64.exe) the game is
# made with them: only then does its log say when a script failed. The release ones keep silent.
# RELEASE=1 ./build.sh ... uses the release ones all the same.
#
# Needs: the Godot 4.8 editor in Godot/ (or GODOT=/path/to/godot) with its export
# templates. Node and the bot's packages come from the previous build of the same
# platform; if there is none: Linux uses this computer's node and npm, Windows
# needs a portable Node (node.exe) in "Test Builds/node-windows/" or the old
# Foundry3D-windows.zip.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="$ROOT/Test Builds"
TIMEOUT=900   # seconds Godot may take for one step

fail() { echo; echo "ERROR: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

PLATFORM=""; PACK=0; PLAYER=0
for arg in "$@"; do
	case "$arg" in
		linux|windows) PLATFORM="$arg" ;;
		--pack) PACK=1 ;;
		--player) PLAYER=1 ;;
		-h|--help) sed -n '2,16p' "$0"; exit 0 ;;
		*) fail "Unknown option '$arg'. Use linux or windows, --player, --pack or --help." ;;
	esac
done
[ -n "$PLATFORM" ] || fail "Say which platform: ./build.sh linux or ./build.sh windows"

if [ "$PLATFORM" = linux ]; then
	PRESET="Linux"; EXE="Foundry3D.x86_64"; NODE_BIN="node/bin/node"; NPM_OS="linux"
else
	PRESET="Windows"; EXE="Foundry3D.exe"; NODE_BIN="node/node.exe"; NPM_OS="win32"
fi
NAME="Foundry3D-$PLATFORM"
[ "$PLAYER" = 1 ] && NAME="$NAME-player"

# The player's screen gets its look (skin) from the rules bot: checked before every build.
if command -v node > /dev/null; then
	node "$ROOT/tools/check_join.js" || fail "Players would get a plain screen without the game system's look (see above)."
fi
# A click on anything has to show the Selection window (a player's: what it is): checked before every build.
"$ROOT/tools/check_clicks.sh" || fail "A click on something doesn't show its window (see above)."
BUILD="$OUT_DIR/$NAME"
if [ "$PLATFORM" = linux ]; then ARCHIVE="$OUT_DIR/$NAME.tar.xz"; else ARCHIVE="$OUT_DIR/$NAME.zip"; fi

# Find Godot.
if [ -z "${GODOT:-}" ]; then
	GODOT="$(ls "$ROOT"/Godot/Godot_v4*_linux.x86_64 2>/dev/null | sort | tail -n 1 || true)"
fi
[ -n "$GODOT" ] && [ -x "$GODOT" ] || fail "Godot not found. Put the Godot 4.8 Linux editor in $ROOT/Godot/ or run with GODOT=/path/to/godot."
TEMPLATES="$HOME/.local/share/godot/export_templates"
ls "$TEMPLATES" 2>/dev/null | grep -q . || fail "No Godot export templates in $TEMPLATES. Install them from the Godot editor: Editor > Manage Export Templates > Download and Install."

if [ "$PLATFORM" = linux ]; then DEBUG_TEMPLATE="linux_debug.x86_64"; else DEBUG_TEMPLATE="windows_debug_x86_64.exe"; fi
EXPORT="--export-release"
if [ -z "${RELEASE:-}" ] && ls "$TEMPLATES"/*/"$DEBUG_TEMPLATE" > /dev/null 2>&1; then
	EXPORT="--export-debug"
elif [ -z "${RELEASE:-}" ]; then
	echo "Note: no $DEBUG_TEMPLATE in $TEMPLATES: this build's logs won't say when a script failed."
fi

mkdir -p "$OUT_DIR"

# Move the previous build aside (never deleted).
OLD=""
PREV=""
if [ -d "$BUILD" ]; then
	when="$(date -r "$BUILD/$EXE" +%F 2>/dev/null || date -r "$BUILD" +%F)"
	OLD="$OUT_DIR/old-$when"
	[ -e "$OLD/$NAME" ] && OLD="$OUT_DIR/old-$when-$(date +%H%M%S)"
	step "Moving the previous build to ${OLD#$ROOT/}"
	mkdir -p "$OLD"
	mv "$BUILD" "$OLD/"
	PREV="$OLD/$NAME"
fi
if [ -f "$ARCHIVE" ]; then
	mkdir -p "${OLD:=$OUT_DIR/old-$(date +%F-%H%M%S)}"
	mv "$ARCHIVE" "$OLD/"
fi
mkdir -p "$BUILD"

step "Importing the project (Godot)"
( cd "$ROOT/client" && timeout "$TIMEOUT" "$GODOT" --headless --import ) > "$OUT_DIR/godot-import.log" 2>&1 \
	|| fail "Godot import failed or timed out. Details: $OUT_DIR/godot-import.log"

step "Exporting the game for $PRESET (Godot)"
( cd "$ROOT/client" && timeout "$TIMEOUT" "$GODOT" --headless "$EXPORT" "$PRESET" "$BUILD/$EXE" ) > "$OUT_DIR/godot-export.log" 2>&1 \
	|| fail "Godot export failed or timed out. Details: $OUT_DIR/godot-export.log"
[ -s "$BUILD/$EXE" ] || fail "Godot finished but made no game file. Details: $OUT_DIR/godot-export.log"
if grep -qiE "SCRIPT ERROR|Parse Error" "$OUT_DIR/godot-export.log"; then
	grep -iE -A2 "SCRIPT ERROR|Parse Error" "$OUT_DIR/godot-export.log" | head -n 20
	fail "A script of the game has an error. Details: $OUT_DIR/godot-export.log"
fi
if grep -qiE "^ERROR" "$OUT_DIR/godot-export.log"; then
	echo "Warning: Godot reported errors during export (the build may still work):"
	grep -iE "^ERROR" "$OUT_DIR/godot-export.log" | head -n 10
fi
rm -f "$OUT_DIR/godot-import.log" "$OUT_DIR/godot-export.log"

step "Copying the guides and credits"
cp "$ROOT/client/sounds/CREDITS.md" "$ROOT/client/sounds/LICENSE-Kenney-InterfaceSounds.txt" "$ROOT/PLAYER-HOWTO.md" "$BUILD/"
cp "$ROOT/LICENSE" "$BUILD/LICENSE.txt"
cp "$ROOT/client/models/CREDITS.md" "$BUILD/CREDITS-models.md"
cp "$ROOT/client/addons/gizmo3d/LICENSE" "$BUILD/LICENSE-gizmo3d.txt"
cp "$ROOT/client/addons/object-inspector/LICENSE.md" "$BUILD/LICENSE-object-inspector.txt"
cp "$ROOT/client/splash/CREDITS.md" "$BUILD/CREDITS-opening-screen.md"
cp "$ROOT/client/splash/OFL.txt" "$BUILD/LICENSE-fonts-opening-screen.txt"
for d in "$ROOT"/client/skins/*/; do  # the looks of the player's screen: pictures and fonts
	cp "$d/CREDITS.md" "$BUILD/CREDITS-skin-$(basename "$d").md"
	if [ -f "$d/OFL.txt" ]; then cp "$d/OFL.txt" "$BUILD/LICENSE-fonts-$(basename "$d").txt"; fi
done

if [ "$PLAYER" = 0 ]; then
	cp "$ROOT/LLM.md" "$ROOT/scene-guide.md" "$BUILD/"

	step "Copying the asset library (the rules bot shares it with players through Foundry)"
	# client/assets-external is never copied into a build. A GM build used from
	# "Test Builds/" finds it in the project folder (textures.gd, library.js).
	# (Git has only the library's list: without the files it stays out, so this build can be unpacked over an older one)
	if [ -n "$(find "$ROOT/client/assets" -mindepth 2 -type f -print -quit 2>/dev/null)" ]; then
		cp -a "$ROOT/client/assets" "$BUILD/" || fail "Copying client/assets failed."
	else
		echo "WARNING: client/assets holds only its list, no files: this GM build has no asset library."
		echo "         Run tools/import_assets.py first, or copy the assets folder of an older build into it."
	fi

	step "Copying the rules bot"
	mkdir -p "$BUILD/rules-bot"
	cp "$ROOT"/rules-bot/*.js "$ROOT/rules-bot/package.json" "$ROOT/rules-bot/package-lock.json" \
		"$ROOT/rules-bot/config.example.json" "$BUILD/rules-bot/"
	[ -f "$ROOT/rules-bot/characters.json" ] && cp "$ROOT/rules-bot/characters.json" "$BUILD/rules-bot/"
	cp -a "$ROOT/rules-bot/systems" "$BUILD/rules-bot/"
	[ -f "$ROOT/rules-bot/.gitignore" ] && cp "$ROOT/rules-bot/.gitignore" "$BUILD/rules-bot/"

	# Where an older build of this platform keeps Node and the bot's packages.
	SRC=""
	if [ -n "$PREV" ] && [ -e "$PREV/$NODE_BIN" ]; then
		SRC="$PREV"
	else
		for d in "$OUT_DIR"/old-*/"Foundry3D-$PLATFORM"; do   # (oldest first: the last match is the newest)
			if [ -e "$d/$NODE_BIN" ]; then SRC="$d"; fi
		done
	fi
	if [ -z "$SRC" ] && [ "$PLATFORM" = windows ] && [ -f "$OUT_DIR/old-windows-zip/Foundry3D-windows/node/node.exe" ]; then
		SRC="$OUT_DIR/old-windows-zip/Foundry3D-windows"
	fi
	if [ -n "$SRC" ]; then
		cp -a "$SRC/node" "$BUILD/"
	elif [ "$PLATFORM" = linux ] && command -v node >/dev/null; then
		echo "No Node in an older build; using this computer's node ($(node --version))."
		mkdir -p "$BUILD/node/bin"; cp "$(command -v node)" "$BUILD/node/bin/node"
	elif [ "$PLATFORM" = windows ] && [ -f "$OUT_DIR/node-windows/node.exe" ]; then
		mkdir -p "$BUILD/node"; cp "$OUT_DIR/node-windows/node.exe" "$BUILD/node/"
	else
		fail "No Node for $PLATFORM found. Put a portable Node in $BUILD/node/ (see the top of this script)."
	fi
	if [ -n "$SRC" ] && [ -d "$SRC/rules-bot/node_modules" ] \
		&& cmp -s "$SRC/rules-bot/package-lock.json" "$ROOT/rules-bot/package-lock.json"; then
		cp -a "$SRC/rules-bot/node_modules" "$BUILD/rules-bot/"
	else
		echo "Installing the bot's packages for $PLATFORM (the package list changed or there was no older build)..."
		NPM_CLI="$(dirname "$(readlink -f "$(command -v npm)")")/npm-cli.js"
		( cd "$BUILD/rules-bot" && node "$NPM_CLI" ci --omit=dev --os="$NPM_OS" --cpu=x64 ) \
			|| fail "npm ci failed. Is npm installed and is the internet reachable?"
	fi

	# Keep the host's own bot data (scenes, settings) from the previous build.
	if [ -n "$PREV" ]; then
		for f in scenes import config.json current-scene.json fights.json music.json library-uploaded.json library-catalog-cache.json systems-local; do
			[ -e "$PREV/rules-bot/$f" ] && cp -a "$PREV/rules-bot/$f" "$BUILD/rules-bot/"
		done
		if [ -d "$PREV/logs" ]; then cp -a "$PREV/logs" "$BUILD/"; fi  # the game's own logs, and those players sent
		# Rules modules that were dropped into the previous build.
		for d in "$PREV"/rules-bot/systems/*/; do
			if [ -d "$d" ] && [ ! -e "$BUILD/rules-bot/systems/$(basename "$d")" ]; then cp -a "$d" "$BUILD/rules-bot/systems/"; fi
		done
	fi
	mkdir -p "$BUILD/rules-bot/scenes" "$BUILD/rules-bot/import"

	step "Checking the bot files"
	for f in "$BUILD"/rules-bot/*.js "$BUILD"/rules-bot/systems/*/*.js; do
		node --check "$f" || fail "Bot file has an error: $f"
	done
fi

if [ "$PACK" = 1 ]; then
	step "Packing $(basename "$ARCHIVE") (takes a few minutes)"
	# Never shared: the host's own bot data (and an external library put there by hand).
	EXCLUDES=("$NAME/logs/*" "$NAME/rules-bot/scenes/*" "$NAME/rules-bot/import/*" "$NAME/rules-bot/config.json"
		"$NAME/rules-bot/current-scene.json*" "$NAME/rules-bot/fights.json*" "$NAME/rules-bot/music.json*" "$NAME/rules-bot/library-uploaded.json"
		"$NAME/rules-bot/library-catalog-cache.json" "$NAME/rules-bot/systems-local/*" "$NAME/rules-bot/.browser-profile/*" "$NAME/assets-external/*")
	if [ "$PLATFORM" = linux ]; then
		args=(); for e in "${EXCLUDES[@]}"; do args+=("--exclude=$e"); done
		( cd "$OUT_DIR" && XZ_OPT="-T0 -6" tar cJf "$ARCHIVE" "${args[@]}" "$NAME" ) || fail "Packing failed."
	else
		args=(); for e in "${EXCLUDES[@]}"; do args+=(-x "$e"); done
		( cd "$OUT_DIR" && zip -qr -9 "$ARCHIVE" "$NAME" "${args[@]}" ) || fail "Packing failed."
	fi
fi

echo
echo "Done: $BUILD"
[ "$PACK" = 1 ] && echo "Shareable file: $ARCHIVE"
[ -n "$OLD" ] && echo "Previous build: $OLD"
exit 0
