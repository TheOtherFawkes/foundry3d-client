# Scene files, delivery, loading, travel

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Scene delivery

- Scenes are saved on the host's PC and in Foundry's data folder, which the Foundry server serves for download at its URL.
- The rules bot tells every client which scene to load. Each client downloads the scene file and its textures and keeps a local copy.

### Fourth slice: scene delivery (built and working)

- DM picks a saved scene and presses "Show selected scene to players": `scene-show {name}`. The bot checks the file exists in Foundry, remembers it as the current scene in `rules-bot/current-scene.json` (`{name, path, version}`, survives restarts), sends `load-scene {name, path, version}` to all, and `scene-shown {name}` to the DM. Players who join later get `load-scene` right after `joined`.
- Players download `<foundry url>/<path>?v=<version>` with plain HTTP (Foundry serves its data folder; session cookie sent anyway) and keep a copy in Godot's `user://scenes/<server>/<name>.json`. The same version loads from the copy without downloading; if a download fails, the last copy of that scene is used. The DM ignores `load-scene` so it never overwrites their editing. Re-saving a scene doesn't update players until the DM presses Show again.
- **First person for players** (owner's request): players join straight into first person at eye height 0.85; A/D (or left/right) turn, W/S (or up/down) walk forward/back at 4 squares/s. Own body is hidden. Facing isn't synced to others yet. Basic on purpose; to be enhanced later.
- Not yet: walls don't block movement, no textures (so nothing besides the JSON to download).

### Asset delivery (critical fix, built 2026-12-20, awaiting the owner's test)

- **Rule:** player builds are bare (no asset library); every library file comes from the Foundry server. Only the GM build carries `assets/`, and the rules bot next to it shares it. **`assets-external/` (paid or test-only packs) is never in any build and never in git** (`.gitignore`, `build.sh`, `.gdignore`); a GM build used from the project's "Test Builds/" folder reads it from the project, and players get what a shown scene uses from Foundry as usual.
- **Server folder:** `foundry3d-library/<lib>/<path as in that library's index.json>` in Foundry's data folder, one for all worlds, plus `<lib>/index.json` and `modular.json` (character file headers built by the bot, same reading as `modular_chars.gd _header`). Foundry won't take `.bin`, so `rules-bot/library.js` writes a .gltf's buffers into it as data URIs before upload; pictures, .obj/.mtl, .glb go as they are.
- **Bot** (`library.js`, `foundry.js uploadLibraryFile`, `bot.js asset-need`): finds the library beside it (`../assets`, `../client/assets`, or `FOUNDRY3D_LIBRARY`, set by `bot_runner.gd`); uploads only files its index lists; skips files the server already has (HEAD check + `rules-bot/library-uploaded.json`, per server); jobs run one at a time, detached from the player's message queue; 5-minute limit per upload. At start it shares the indexes and catalog before "Logged into world".
- **Messages:** any joined client sends `asset-need {req, files:["<lib>/<path>",...]}` (≤250 per message); bot answers `asset-ready {req, ok, missing, missingCount, note?}` to that client. The GM's client pushes the scene's files on every save (`dm_mode._push_assets`, req "push") and every look it sees.
- **Client** (`client/asset_cache.gd`, child of main): `textures.gd library_roots()` returns the real folder when it has index.json, else the cache `user://library/<server>/<lib>/` (same layout), so models.gd / modular_chars.gd / textures.gd read cached files unchanged. At login it re-downloads the indexes and catalog; `modular_chars.scan` reads the catalog for cache libraries. Players' `_show_scene` waits for `scene_files(data)` (every "asset:", "kit:" and library "file:" string in the scene; kit = every piece any kit style can use, `Models.kit_kinds()`; deps from index "files"). Modular looks: `character_parts.build` shows a classic stand-in while `look_files` download, then `refresh_avatars`. Library textures fetch through the cache (`Textures._fetch_library`), never the old foundry3d-textures/ path. Missing after asking the bot = purple box (objects), plain wall (kits), stand-in (characters), plus a log line.
- Builds: `build.sh <linux|windows> [--player] [--pack]` (build-linux.sh / build-windows.sh call it). GM build = game + library + rules bot + Node; player build = game only.
- Tested (local HTTP server standing in for Foundry, no live Foundry): a generated town (174 files, ~150 MB incl. textures) and a modular body download into a library-less client and build; a left-out file gave 4 purple boxes and a log line. Not tested: real Foundry uploads (size limits, HEAD), Windows.
- Known: library textures are big (2-4K PNG maps): a town's first visit is ~150 MB. Shrinking them is future work.

### Smooth loading (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** the loading screen's game was "VERY stuttery": remove it or make it smooth. The cause: models, pictures and characters were read in the middle of a frame (stops of up to 10 s), and the unfinished scene was drawn behind the black screen.
- `client/scene_warm.gd` reads what a scene (`run`) and its characters (`characters`) need on the WorkerThreadPool and works out big meshes there (`off`, `many`); the main thread only takes over what is done, 4 ms a frame. The results land in the usual caches, so whatever it leaves out is still read when it is needed, only with a stop. A new kind of thing that has to be read for a scene or a look needs its line there.
- Work in the background may only read what it is given: no nodes in the tree, no caches without a lock (`models.gd _shared_lock`).
- The main thread waits for such work only with `scene_warm.gd wait_for`, or the game can stand still for ever (`builder-tools.md`, "A way out of large builds").
- `rebuild_rooms(true)` = the sliced way of a load; edits still build at once. Every `await` in it is followed by a look at `_build_gen`. Soft edges wait in `soft_edges.gd _todo`, as after a brush stroke.
- Characters are placed one after the other (`main.gd _place_by_and_by`), looks that come meanwhile too (`load_looks`).
- 3D is off while the loading screen shows (`disable_3d`); the first picture of the finished scene comes just before it goes and is the one stop that is left.
- Check: `godot --headless --path client res://tests/load_bench.tscn -- --scene=town --soft --people=30`: longest frames, and a fingerprint of all that was built, to compare with another version.

### Travel scenes (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "A slow steady move with the players given the ability to slowly move within the group by increasing or decreasing speed, and strafing. The GM should be able to select the path and shoulder textures, and what clutter populates the shoulder."
- The party really walks along an endless road (x = 0, towards -Z); nothing slides under its feet, so camps, bodies and creatures stay in their places. The middle of the group is at z = -s.
- `client/road.gd` (`view.road`): path drawn by the ground's shader, scenery in strips made from seed + strip number (the same for everybody; it doesn't block), and `walk()`, how a client moves its own character along. Scene JSON `travel` {on, path, w, v, spread, clutter, dens, reach, seed}; the shoulder is `base`.
- Clutter lists are the GM's own, so the scene carries the kinds they hold (`Road.kinds_of`); editing the lists renews them in the open scene.
- `rules-bot/travel.js`: `sc.trip` is runtime state (not kept over a restart of the bot, gone when another scene is shown). It walks the characters nobody is in and friendly creatures that were near at setting off. A fight stops it.
- Messages: GM `travel-set {scene, on, v}`; bot `travel {scene, on, s, v}` to all on changes, every 5 s, and to whoever comes.
- Foundry tokens get their real place, far outside the sync grid; whether Foundry minds isn't tested.
- Slow walking uses the models' real walk (`whole_moves.gd STROLL`) in place of the jog, below 2 squares a second, everywhere.
- Lamps don't light a mesh much more than 1000 squares wide (Compatibility renderer), so the open ground around the chunks is laid in tiles around the camera, small near and big far (`terrain_sheet.gd build_beyond`, `follow`). Never one huge plane again: at night it stays black.
- Checks: `tests/travel_check.tscn`, `node tools/check_travel.js`.

### Opening screens, Reload scene, one Music window (owner asks, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** the opening options should "match the style of that opening page"; before a player has made a character the picture "should remain ... until they properly join the game"; "The music menu should be identical on both"; reload "just refreshes it as though the GM and players left then came back"; "Buttons labeled the same should have all the same views regardless of mode."
- `client/opening_look.gd` = the look of everything before the game. `splash/boot.png` has to be made anew from `default.jpg` if the owner changes that picture.
- `splash.hold`: the picture stays while a player has no character or no scene. An own scene picture for loading comes after that.
- `scene-reload {name}` (GM) -> each player in that scene gets `load-scene` with `reload: true` and downloads it again, without the kept copy. Nothing about the scene's state is sent anew except what everybody gets on coming in.
- Naming rule: `docs/ui-rules.md` 1. The list of new names waits for the owner; rename nothing before.
- Checks: `node tools/check_splash.js`, `check_reload.js`, `check_music.js`.

### Rename scenes (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "I don't currently have a way to rename scenes." File > Rename..., and Rename... in the Open window.
- A scene's name is its key everywhere, so everything that keeps one has to follow, in the middle of a game too: in Foundry `rules-bot/rename.js`, in the bot `callIt` (bot.js), in the clients `scene_renamed` / `_scene_renamed`. **Whatever keeps a scene's name from now on needs its line there.**
- Foundry can't delete files: the old one stays, marked as deleted, and its name is free again. Messages that still say the old name count for the new one (`renamed`, until another scene gets that name).
- Messages: GM `scene-rename {name, to_name}`; bot `scene-renamed {was, name}` to all.
- Check: `node tools/check_rename.js`.

### Opened scenes start over what is built (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Loading scenes regularly throws the camera in a completely random location." Nothing had ever moved it: it stayed where the last scene left it, and on travel scenes it goes along with the party, thousands of squares away.
- `dm_mode.gd look_at_built()` = the view of every scene that is opened or new (not Reload scene); the build level starts at 0 again. `_built_box` leaves out a few things far from all others. A new kind of thing one builds with needs its line there.
- Shift+Home, or F with nothing picked, goes there at any time.
- Check: `tests/view_check.tscn` (`xvfb-run`).

### 3D models as whole scenes (owner ask, built 2026-12-27, awaiting the owner's test)

- **Owner's words:** "I want to be able to upload LARGE models, to use as entire scenes."; "The important thing is that the import preserves corners, so that porch should be walkable, and not just one giant block." So the triangles themselves count, never a box or a simplified shape, and there is no size limit.
- `client/scene_model.gd` (`view.hull`, scene JSON `model`) reads the file in the background and answers what is floor, wall, ceiling, sight and light; its header explains names in the file. **Whatever asks about caves asks `view.hollow` (`hollow.gd`)**, which knows both; use `view.rock` only for digging.
- Bodies are tested in a physics space of its own that never runs; main thread only. Everything else goes by TriangleMesh.
- Doors: `doors` entries with the part's name as 8th value; `add_hull_doors` finds them. Creatures: `model_ways.gd` (Recast tiles) gives `pathfind.gd` its floors.
- **Files:** `rules-bot/models.js`. Up to 16 MB one file, else parts and `<id>.json`, because tunnels stop requests over 100 MB. A bot started by the game reads the file itself (`FOUNDRY3D_MODELS`), another one gets it in pieces. The scene is only stored or shown once its model is in Foundry (`dm_mode.gd _model_first`).
- Messages: GM or player `model-save {id}`, `model-chunk`; bot `model-progress`, `model-want`, `model-saved`, `model-failed`.
- Players: load step "model" (`main.gd _model_here`), goes on where a broken download stopped.
- **Ladders:** parts named "ladder" stop nobody and get unseen steps for whatever looks for floors (`_find_ladders`, `_treads`); on one, a body is tested from higher up (`_on_ladder`), or the edge of the floor above would stop it.
- **.obj:** `custom_models.gd _obj_parts` keeps the names (o, g). Without its .mtl: the picture beside it, else `dm_model.gd` asks.
- `model_ways.gd _over_beside`: floors that touch on the map at different heights go on different sheets, or creatures walk from one to the other.
- Not there: cellars (the ground at 0 is solid), trapdoors, painting its surfaces, lamps and animations of the file, compressed .glb (Draco, meshopt).
- Checks: `tests/model_scene_check.tscn` (`-- --file=<glb>` for a model of one's own, with `--picture`, `--size`, `--walk`), `node tools/check_scene_model.js` (`MODEL=<glb> SHOTS=<folder>` with `xvfb-run` for pictures).
