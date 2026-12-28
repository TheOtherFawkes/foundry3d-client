# Scene builder: rooms, walls, levels

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

## 6. DM modes

| Layer | GM mode | Scene edit mode |
|---|---|---|
| Characters | Selectable | Not selectable |
| Items | Selectable | Moves with locked element |
| Lights | Selectable | Moves with locked element |
| Walls | Locked | Movable |
| Floors | Locked | Movable |
| Ceilings | Locked | Movable |
| Background | Not selectable | Selectable |

- **Auto-lock:** a placed item or light locks to the scene element it is dropped on, unless the option is off. Moving the element moves everything locked to it.
- **Manual lock:** the DM can pick which scene element any placeable locks to.
- **Auto-orient:** a placeable rotates to fit its surface (a table placed on a ceiling stands with its feet on the ceiling).

### Scene builder (scene edit mode)

- Drag and drop walls, ceilings and floors. Edges snap.
- Click two edges, one after the other, to snap them together with no dragging. Drag-to-snap alone is considered too finicky.
- After placing: rotate, scale, offset position, mirror, and the other standard adjustments.
- Auto-scale button: fits a wall to one dimension of the floor it sits on.
- **Shape rooms (owner's vision, 2026-12-12):** click-drag to draw rooms of any shape (circles, not just grid squares). Overlapping rooms merge: inner walls vanish and only the combined outer outline keeps walls (e.g. two overlapping circles become one room). Needed so generated caves look good. Plan: add polygon rooms to the scene JSON (new format version, grid tiles still load), union them with Godot `Geometry2D.merge_polygons`, build floor meshes by triangulating and turn the outline into wall segments; collision (`slide_move`) and line of sight already work on wall segments.

### Third slice: GM layer (built and working, but needs rework)

- **DM login:** the same client. Users with Foundry's Gamemaster role (role 4; Assistant GMs still play) show as "(DM)" in the user list. The bot answers their `join` with `joined {role:"dm", name}` and gives no character or token. The DM needs their own Gamemaster user besides the bot (one connection per user), so not the one they use in Foundry's browser at the same time.
- **Owner's verdict (2026-12-12):** the basic building works but is "janky and unusable". Keep it for now; improving the builder is queued as future work (ask the owner what feels worst before reworking it).
- **DM layer** (`client/dm_mode.gd`, created by `main.gd`; the floors and walls themselves are in `client/scene_view.gd`, shared with players): bird's-eye camera (WASD/arrows pan, wheel zoom), Tab toggles GM mode and scene edit mode. GM mode only views (players' tokens show as for players). Scene edit mode: tools Floor, Wall, Erase; left drag paints, right drag erases; a see-through preview shows where a piece goes. Floors fill grid squares (centred on whole Godot units); walls sit on grid edges, 2 squares high, so they snap by construction. No free transforms, ceilings, textures or items yet.
- **Scene files:** JSON `{"format":1,"floors":[[x,z],...],"walls":[[x,z,"x"|"z"],...]}`; axis "x" = wall runs along X. Saved by the bot with Foundry's FilePicker into `Data/worlds/<world>/foundry3d-scenes/<name>.json` (Foundry serves it at `<url>/worlds/<world>/foundry3d-scenes/<name>.json`, ready for scene delivery) and copied to `rules-bot/scenes/`. Names: letters, numbers, `-`, `_`; spaces become `-`.
- **New messages:** DM sends `scene-list`, `scene-save {name, scene}`, `scene-load {name}`; bot sends `scene-list {scenes}`, `scene-saved {name}`, `scene {name, scene}`. Bot rejects these from non-DMs.
- **Known gap (accepted for now):** the bot trusts the `from` id in messages, so a modified client could pose as the DM. Fixing it needs the bridge module to stamp the real sender.

### Fifth slice: walls, models, animations (roadmap step 1, built and working)

- **Wall collision** (`client/scene_view.gd` `slide_move`): the player's own movement stops at walls and slides along them. Body radius 0.25 squares; motion is split into steps of at most 0.1 so a slow frame can't pass through a wall; a body already inside a wall can move out but not deeper. Done in plain code against the wall list, no physics engine. Only players' own movement checks it; others replay already-checked paths. The DM camera ignores walls.
- **Models** (`client/models/`, credits in `client/models/CREDITS.md`): KayKit Adventurers (Knight, Barbarian, Mage, Rogue, Rogue_Hooded) in `characters/`, KayKit Skeletons (Minion, Warrior, Mage, Rogue) in `enemies/` for step 2. All CC0, low-poly, one small texture each, 75–95 built-in animations (attacks, hits, death too). Loaded with `load()` after the Godot editor imports them; if not imported, a plain cylinder shows instead.
- **Avatars** (`client/avatar.gd`): other players get a model picked by a hash of the lower-case character name (same on every client), scaled 0.45 (about 1 square tall), extra weapons hidden (one loadout per model). `set_motion(speed, backwards, delta)` blends Idle / Walking_A / Walking_Backwards; walk speed scales with how fast the replay moves them. Own body is still hidden (first person).
- **Facing sync:** path samples are now `[x, z, facing]` (radians, 0 = towards -Z); the bot passes the optional third number on. Turning on the spot also sends a path. If samples lack facing (older bot), avatars face the way they walk.

### Fifteenth slice: scene builder rework (roadmap step 7, built 2026-12-13, awaiting the owner's test)

- **Shape rooms:** `client/rooms.gd` (static geometry). Rooms are polygons (rectangle, circle of 28 sides, free polygon up to 64 points, snapped to 0.01) drawn in order; "Cut" rooms subtract. `Rooms.merge` unions overlapping or touching rooms with `Geometry2D` into shapes `{outer, holes}`; walls run only along the merged outline (`wall_segments`), so internal walls vanish. Islands inside holes survive; self-intersecting or tiny shapes are refused. `triangulate` bridges holes, checks the area, and falls back to a grid-cell method.
- **Other builder parts** (`client/dm_builder.gd`, tools row 3: Room, Line wall, Door, Roof, Select; panel "Rooms & sky"): straight line walls (snap; Shift free), doorways cut into room or line walls (1 m, follow moved walls, pruned when their wall goes), roofs (per room, or grid squares with the brush; hidden for the DM in edit mode), skies (dark/day/dusk/night/overcast `ProceduralSkyMaterial`, or a Foundry texture picture as panorama; also sets ambient and sun). Select: rooms, single edges of a room, line walls, wall ends, objects; Shift adds, box select, drag moves, R turns, Delete, Ctrl+G locks into a group (picking one picks all), Ctrl+Shift+G unlocks. Height (0.5–8) and bump (amount, size) apply to new walls and to the selection.
- **Bumpy surfaces:** `client/bumpy.gd`. `FastNoiseLite` seeded from scene data, so every client builds identical bumps. Walls bulge only away from the floor (free-standing line walls thicken both ways); corner normals are blended to avoid seams; floors get a flat under-floor so cracks never show. Mesh sizes are capped (wall grid 160×32, surface 30 000 points). The same code makes generated plants: objects `tree_gen` and `bush_gen` (seeded per object). Object tool "Scatter" places random objects of the chosen kind, avoiding walls.
- **Brush size** (1–9 squares) for floor, erase, trigger and roof painting.
- **Collision and paths:** room wall segments sit in a spatial hash (2 m cells) used by `slide_move`, `blocks_line`, `wall_clearance`; `pathfind.gd` treats room floors as walkable. Outdoors (no grid floors) is open land except cut rooms and holes.
- **Scene JSON keys added:** `rooms` [{p, cut, roof, f, w, r, h, b:[amt,size], g}], `lines` [{a, b, h, w, bump, g}], `doors`, `roofs` (grid), `sky` {k, file?}; props gain group and seed ([kind,x,z,rot,size,tex,g,seed]; seed -1 = from position). Bot `cleanScene` whitelists all of it.
- **Fixed from review:** stale selection after delete/load, islands in holes, hole bridging, adjacent rooms merging, rebuild once per frame, mesh caps, bump direction, snapping, open land outdoors, doors following walls, spatial hash, self-intersection, sky reset on New.
- **Builder update 2:** see the seventeenth slice.

### Seventeenth slice: builder update 2 (owner asks, built 2026-12-13, awaiting the owner's test)

- **Wall pieces** (DM tool "Wall piece"): click edges of rooms or line walls (Shift adds) to set a type: wall, none (removed), window (sill 0–0.9, lintel 1.9+, sees through), glass and force (transparent, block), phantom (seen, walk-through), invisible (blocks, no mesh); and a texture per face (Front, Back, Top, Bottom, Start, End; Paint tool paints the clicked face, Ctrl paints the whole room/line). Scene JSON `pieces` [{a, b, t, f:[6 palette indices], y}]; a piece covers a whole edge. Pieces whose wall moved away are pruned with doors.
- **Doors:** `doors` entries `[x, z]` (doorway) or `[x, z, kind 0 gap|1 door|2 hidden, locked 0/1, "name", level]`. Real doors sit fully on one edge, moved clear of corners (`_door_spot`). Leaf on a hinge (tween), collision while shut; hidden doors use the wall's material and show no "E" hint. Door key everywhere = `"x,z,level"` (two decimals). Bot holds open state (`door-use`, `door-state`, `door-states`); players must stand within 2.5 of the door on its level; locked refuses players ("door-locked"), not the DM.
- **Levels and height:** rooms, lines, doors, pieces, props (index 8), checkpoints carry `y` (0–40, step 0.05). DM "Level (height)" + "Hide higher". `ramps` [{a, b, w, y0, y1, k: ramp|stairs, s}] (tool "Ramp/stairs"; the upper room needs an opening at the top). `ground_at`, collision, sight, pathfinding and props are level-aware; step up 0.45, fall 7/s. Player path points are [x, z, yaw, y]; Foundry token elevation = y × grid distance. Enemies keep the level the DM put them on (a level change snaps them there).
- **World-changing scripts** (`rules-bot/triggers.js`, runtime in bot.js): `WHEN player USES` (E inside the zone; the trigger's name is the hint; bot message `use-spots` {names, spots:[[x,z,nameIndex]]}, max 2000 spots; per-player 0.7 s cooldown, one run at a time per trigger). Actions OPEN/CLOSE/TOGGLE/LOCK/UNLOCK "Door" (by door name; script lock changes last until the scene is re-shown or re-saved), SPAWN type [COUNT n] [AT x z] [LEVEL y] (short names like `warrior`; max 200 per shown scene), PLACE object [AT x z] [LEVEL y] [SIZE s] (runtime objects, messages `world-props`/`world-prop`, max 300, not saved, players only), GIVE "Item" [COUNT n] (`foundry.js giveItem`: world item, then any Item compendium, else a plain item; stacks quantities). Conditions IF open/locked "Door". Checkpoints keep the level they were placed on.
- `bot.js PROP_KINDS` mirrors `client/props.gd` KINDS: keep them in step when adding objects.
- Fresh review found 15 problems (USES fired on leaving, stacked doors shared keys, use-spots over 64 KB, no server throttle, corner doors not blocking, hidden-door hint, door-use from afar, enemy levels, falling not sent, teleport levels, lintel on old doorways, lock re-save, orphan pieces, marks/picks on hidden levels, small robustness items); all fixed.
- Limits: world objects are not shown to the DM (the DM edits their own copy); USES zones are 2D (usable from any level above them).

### Twentieth slice: clearer builder UI and orbit camera (owner ask, built 2026-12-14, awaiting the owner's test)

- `dm_mode.gd` Scene panel: modes renamed **Build mode / Play mode** (was Build scene / Run game (enemies)); tools in grouped rows from `TOOL_GROUPS` (Draw the map: Room, Wall (= old Line wall), Door, Stairs, Roof, Floor squares; Decorate: Paint, Object, Effect; Change: Select & move, Wall style (= Wall piece), Eraser; Game logic: Trigger zone, Checkpoint), each with a tooltip. Tool rows hide in Play mode; the effect list and Brush size show only with their tools. Default tool is Room. Internal tool ids unchanged.
- Removed: the grid **Wall** tool (Line wall replaces it; old grid walls still load and the Eraser removes them), the mode heading label (duplicated the mode buttons), both **Refresh** buttons (scene and texture lists now reload on entering Build mode; the picked scene stays picked).
- `dm_builder.gd` panel "Rooms & sky" renamed **Tool options**, in sections LEVEL / NEW ROOM (Room tool only) / WALLS (Room, Wall, Select) / Group-Ungroup-Delete (Select only) / VIEW; labels renamed (Build at height, Hide what's above, Add room / Cut a hole, Roughness, Lumps, Door type, Rises by, wall type "Removed" -> "Opening (no wall)"), tooltips on all.
- Camera orbits the focus: `cam_yaw`, `cam_pitch` (0.15-1.55 rad, default 1.28 = old view). Middle drag in any mode, right drag in Play mode (`_orbit_input`; a right click under 5 px still orders, now on release via `_gm_right_click`). WASD moves relative to the camera's facing; Shift = 3x speed.

### Twenty-third slice: builder bundle and player mouse-look (owner asks, built 2026-12-14, awaiting the owner's test)

- Joins: bot `gotoWithRetry` (4 tries, 60 s), startup retried 3 times, repeat joins ignored while one runs; client waits 60 s and re-sends join every 6 s.
- `client/areas.gd`: floor areas on a 0.25 grid: `shape_mask`, `flood` (walls/door gaps/grid walls as barriers), `trace` (cells -> {outer, holes}), `partition` (later layers win). Used by scene_view grounds, fills and paint scopes.
- Scene JSON `grounds` [{p, h, f, y, u}] (u 1 = under room floors) and room/line `st` wall style (`SceneView.WALL_STYLES`). Room floors reach under bumpy walls (no gaps). Line walls skip spans that lie on room edges or earlier lines (no double walls/flicker); box walls extend only into real corners. Door lintels/arches are wall_parts (clickable).
- `dungeon_gen.gd` kinds: rooms, cave (noise blobs + winding tunnels, ramps between levels), town (houses, AStarGrid2D paths branching to the square, grass/path grounds), building (one house via `_add_house`, placed by the DM: `dm_mode.start_stamp`, R turns, each click places a copy as its own lock group). Stair halls are double height with walls up to the next floor, which has the well cut.
- DM: Floor tool modes (squares / fill a walled area / fill empty ground box: `empty_area`, u=1); Paint reach (one square = 1 m of wall or a square of floor, merged into one ground per drag; whole wall; whole room = `fill_area`/`paint_walls_around`, falling back to the drawn room or ground area when not walled in; whole scene; Ctrl = room). Ctrl+Z / Ctrl+Y (or Ctrl+Shift+Z): whole-scene+logic snapshots (40) taken at map mouse presses, builder keys, Generate, stamps; unrecorded panel changes become their own step.
- `ui_panels.gd`: the DM has exactly four side windows (slots; window 1 automatic = most recently wanted/`context()` panel not in another window; 2-4 picked from their title menus; saved as `slots` in layout.json). Select-tool clicks point window 1 at triggers, Light & sound, Tool options or Textures & objects.
- Player mouse-look (`main.gd`): captured mouse turns/tilts (pitch is camera-only), A/D strafe, arrows still turn, Tab (in `_input`) or Esc frees the mouse; freed automatically while the sheet, macro editor, import, look editor or F1 menu is open or a text box has focus. Clicks aim with the screen centre.
- Local files: `client/asset_upload.gd` (FileDialog, 30 KB `asset-chunk` messages) -> bot (`ASSET_TYPES` magic-byte checks, 10 MB) -> foundry.js `saveAsset` into `foundry3d-textures/` or `foundry3d-sounds/`; reply `asset-saved`. Fixed: main.gd never routed `texture-list` to the DM layer, so host texture files never listed.

### Builder menu overhaul (owner spec, built 2026-12-17, awaiting the owner's test)

- **Rules (owner):** build layer and play layer strictly apart; no menu locked behind another menu unless truly needed; no unrelated submenus; Select is the default tool and picks everything of its layer.
- **Build mode panels** (all available in Build mode, none tied to a tool; window 1 follows the tool or Main button): **Main** (dm.builder: Select, Eraser, Group/Ungroup/Delete, Activate current scene = save + show, name, New/Save/Load scene, buttons that open the panels below), **Build** (dm.rooms: Room, Walls, Doors, Stairs, Roof, Floor tools; Texture, Style, Segment size = snap grid, Height, Roughness, Autoroof; room shape, stairs Straight/Spiral/Ramp, roof Fill/Tile, floor Tile/Fill, brush, build height, door options), **Textures** (dm.art: Wall texture = Paint tool, Wall style = piece tool and its controls, Apply to Select's pick), **Clutter** (dm.clutter: Objects, Effects), **Light & Sound** (dm.fx, with its two tools), **Generator** (dm.gen), **Skybox** (dm.sky), **Time** (dm.time).
- **Play mode:** Main shows Select (enemies), buttons for Enemies, Foundry content, Triggers, Turns, and Show picked scene. Trigger zone, Checkpoint and Spawn point tools live in the Triggers panel (with a Save button); `dm_mode._play_marking()` routes the map to them.
- **Select** (`dm_builder._pick`): line ends, lights, sounds, doors, then the wall segment under the mouse ray (`seg` = a `wall_parts` edge, works on generated buildings), lines, room edges, objects, effects, stairs, room floors. A dragged `seg` moves its line wall or the room edge it lies on (`_mover`); Delete makes a room's segment an opening.
- **New:** spiral stairs (ramp `k: "spiral"`, a = centre); new building takes the Build panel's own texture (`dm.build_tex`, old "use for new" tick removed); scene `sky.h` = time of day (sun, sky colours, ambient; bot keeps it).
- Untested in a real window: layout and look of the panels; spiral stairs and time of day visually. Smoke test (headless) passed.

### Filled and floating stairs (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/stairs.gd` makes the meshes of stairs, spirals and ramps, each filled or floating (scene JSON ramps `fill` 1/0; missing = spirals float, the others are filled). Its faces carry their own texture places in squares, laid along the stairs, and vertex shades; `scene_view.gd _stair_mat` therefore isn't triplanar.
- Steps are at most 0.14 high (0.25 where the run is short): `Stairs.steps`. Drawing, walking and creatures use the same number.
- Under floating ones bodies walk from `HEAD_ROOM` (1.3) up (`_ramp_depth`, `_ramp_under`); `pathfind.gd` blocks only the low part.
- Drawn stairs know their index (node meta `ramp`), so the floor under floating ones can be clicked.
- Generator: with 3 or more levels the flights change sides from level to level, and no way out of the stair room starts beside the well.
- Checked for reuse: Stairs3D (MIT) has only straight, solid ones; the Village kit has stairs of fixed sizes and no spirals (they stay in the Library as objects).

### Doors / Windows tool (owner ask, built 2026-12-19, awaiting the owner's test)

- Build panel tool "Doors / Windows" (`dm_builder.gd`, tool id still `door`): Place = Door or Window. Door shape, frame and leaf, window shape and shutters now live in this tool (`dw_opts`, `Models.DOOR_KEYS`/`WINDOW_KEYS`), not in the wall kit options; wall restyles keep a wall's own door/window values (`_style(old)`).
- Style changes only affect what is placed next. A placed door isn't auto-picked; clicking a door with this tool picks it for type/lock/name only. Select + a picked door restyles it.
- Window: click a kit wall = a window in that kit section (scene `windows` [[x, z, level, "window.shutters"]], snapped to the section middle by `scene_view.add_window`; `_kit_run` swaps that section's lower piece for the window style's piece). Right click removes. Bot `cleanScene` keeps `windows`. Pieces may also carry `ws` (whole-edge window style via Wall style).
- Kit brick faces get the sill beam (`Models.lumber("sill")`, cut from Wall_Plaster_Straight_Base) when Support lumber isn't None.

### Structure panel tidied (owner ask, built 2026-12-22, awaiting the owner's test)

- One wall type choice: Plain, Rough (cave), Village kit (`dm_builder.gd wall_type`). It starts on Plain; the last choice for new walls is kept in `user://new_walls.json`. The kit used to be ticked by default and silently switched Roughness off.
- `_show_parts` (every frame, only when something changed) shows the settings of the tool in use and nothing else. A new setting goes in the part (`parts[id]`) of the tool that needs it.
- With walls picked by Select the same controls show and change those walls (`_sync_controls`, `_apply_look`): only the setting that was touched, on every picked wall. What new walls get is kept aside (`new_look`) and comes back when nothing is picked.
- Hide above is only in the top bar. "Wall type" of a section (opening, window, glass...) is now "Section type", as in the Selection window.
- Number fields: the arrows step inside a usual range, any number above it can be typed; the lowest is 0.01 where 0 can't work.
