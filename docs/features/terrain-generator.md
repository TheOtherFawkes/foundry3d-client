# Terrain, caves, generator

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Procedural generation

Pick the allowed textures and items, click the button, and the scene builds itself: interiors (buildings, caves) and exteriors (open areas with trees). Build it into Godot with standard techniques: room splitting and connection for buildings, noise-carved shapes for caves, even scatter for exteriors. donjon has no API; its CC0 rebuild, donjuan, can serve as reference.

### Twenty-first slice: dungeon generator, spawn point, exact rejoin (owner ask, built 2026-12-14, awaiting the owner's test)

- `client/dungeon_gen.gd` (static, seeded): rectangles grown from a start room; hallway rect + room per step, or rooms side by side when hallway length is 0. Touching rects merge (rooms.gd), so every shared edge gets a line wall: linked pairs get a door/doorway in it (hallway mouths stay open unless the door roll hits), unlinked contacts a solid wall; corner-only contacts are refused. Round rooms: circles, hallways reach into them, no doors. Levels: gap = height + 0.5; stairs in each lower level's first room (no roof) climb to the edge of the next level's first room, which gets a doorway there; the stair well is blocked for the upper level. Clutter by theme from props.gd kinds. Writes `spawn`. PARAMS/PRESETS/THEMES at the top.
- `client/dm_generator.gd`: panel "Dungeon generator" (id dm.gen, opened by "Generate dungeon..." in Build mode), sliders, textures (built-in + host files), clutter style, roofs, layout number (seed), Generate replaces the edited scene (keeps sky and triggers), Undo. Own presets in `user://generator_presets.json`.
- Spawn point: scene JSON `spawn` [x, z, level] (bot `cleanScene` keeps it); DM tool "Spawn point" (blue mark). Showing a different scene teleports all joined players to its spawn.
- Rejoin: bot `moveToken` with `scene` also writes token flag `foundry3d.spot` {x, z, y, scene} = the client's exact last position (client checks walls every step). Join start = spot (same shown scene) > actor flag `foundry3d.checkpoint` (last checkpoint reached: walked within 1 square or TELEPORTed) > scene spawn > token position. The bot sends `fallbacks`; the client (`main.gd _check_start`, `scene_view.can_stand`) uses the first that is on a floor and clear of walls once the scene has loaded.

### Groups in the Generator (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "Nor can I select groups of textures as part of the generation. It's all or nothing." No switches for mixing and no rules about what goes with what: one thing picked = that one everywhere, several = mixed, any texture on any wall style.
- `dungeon_gen.gd GROUPS`: floor, wall, face, base (kit walls: `kf`, `kb`) and style are one id, or `[[id, how often], ...]`. `group()` checks them; one entry becomes its id again, so old presets, requests and scenes are what they were. "" in face and base = the kit's own look.
- `_draw` gives each house its own from random numbers made of the layout number, the setting and the house's number. It never touches the layout's random numbers: with other groups the same layout number keeps its streets and rooms. `_style_of` asks the theme for every house as soon as it is one of the styles, for the same reason.
- Dungeons and caves: each room draws its floor; walls are drawn once for the map, because touching rooms merge and take the walls of their first room (`rooms.gd merge`).
- **Owner's words:** "There should only be two styles, the modular builds, and the procedural builds", and only the textures of what is built. So the window has Construction (Modular = kit walls, Procedural = `STYLES`), offers the styles of that one, and shows `face` as Walls, `base` as Wall base and `wall` as Roofs for modular ones, just `wall` as Walls for procedural ones (`_show_made`). The settings underneath are the same as ever.
- Window: `dm_generator.gd _group` (a button and +), `group_list.gd` (the Clutter window's list with "How often"). A clutter style can keep groups too ("Use the Generator's textures for this style").
- `dm_mode.gd _place_stamp` carries `kf` and `kb` over when a building is placed.
- Check: `godot --headless --path client res://tests/generator_check.tscn`. It also makes the maps of fd8a6c4 with that commit's own generator and compares.
- Checked for reuse: Lootie and Weighted Choice (both MIT) only pick, or are made for loot; the picking of `asset_roles.gd` stays, or old layout numbers would change.

### Free ways, trees on narrow feet (owner ask, built 2026-12-24, awaiting the owner's test)

- **What blocks walking** is `models.gd foot(kind)`: for a model higher than 1.3 squares whose foot covers under a fifth of its ground (a tree), only that foot, with its middle (`solid_of` may give 4 numbers; use `solid_middle`). `footprint` is still the whole model. The GM's own blocking setting goes first.
- **Generator:** after a level, house or town is filled, `dungeon_gen.gd _open_ways` (rooms, houses) and `_clear_lines` (cave lanes, paths, doors) take out the clutter that shuts a way. They draw no random numbers, so the layout stays the same. A new way of placing clutter has to go before them.
- Godot sometimes can't bake a cave level's walkable floor and makes nothing: `pathfind.gd TRIES` bakes again with a body a hair narrower.
- Check: `godot --headless --path client res://tests/ways_check.tscn -- [--kind=rooms]` walks generated maps as a creature and as a player. Known: a few winding cave tunnels are pinched too narrow to pass, also without clutter.

### Stalagmites, stalactites, cave columns (owner ask, built 2026-12-23, awaiting the owner's test)

- Kinds `stalagmite_gen`, `stalactite_gen` (mount "top"), `column_gen`: `bumpy.gd stone(kind, seed)` makes the mesh, its walking box and its radius along the height, cached per seed. The generator uses 40 seeds, so meshes are shared.
- No own texture = `scene_view.stone_spec`: the nearest wall's paint, else the room's wall texture, in the wall's own world-placed material. They follow a repaint and a move.
- Any object can be stretched in height: `v` (`stretch_prop`), scene JSON prop index 17, Selection > Height in metres.
- Standing ones block walking from `STEP_UP` high; sight and light where they are at least 0.4 wide at the height of the line (`_stone_between`).
- Generator: `dungeon_gen.gd _drip`, clutter place `drip`, numbers `drip_density`, `drip_size`, `drip_height`, own random numbers (the rest of a layout number's map stays the same). Ways between chambers (`lanes`), slopes, spawn and stair wells stay free.
- Check that faces and light point outwards: `godot --headless --path client res://tests/stone_check.tscn`.
- Also fixed: bumpy ceilings and floors of big caves had flat patches (`_split` gave up early) and ceilings were lit wrongly (both sides shared normals).
- `_wall_gap` looks at nearby objects only (`_props_near`), so hundreds of objects don't slow walking.

### Smooth terrain editing (owner ask, built 2026-12-23, awaiting the owner's test)

- Was: every 0.15 s of a stroke the whole terrain, all grounds on it, foundations and objects were made anew (0.2 s in a small town, 4.4 s in one with 60 houses). Now an edit costs as much as the brush is big, not the scene: 2-5 ms, every frame, also on 512x512 samples.
- `client/terrain_sheet.gd`: one sheet per surface lying on the terrain (the terrain itself, each storey-0 ground area), in chunks of 32x32 cells. Where the triangles are on the map is worked out once per rebuild (`_plan`: whole cells, and cells an outline cuts); shaping only moves points (`refresh`).
- Whatever changes heights calls `terrain.gd _changed(box of samples)`; `scene_view.gd rebuild_terrain()` takes that box and redraws just what is in it. A new thing that follows the ground needs its line there and in `_lay_ground` (terrain came, went or got another size).
- `set_terrain(data)` is the way to put other heights in: undo and players (both `apply_data`).
- Scene patches send only the changed box: `terrain: {part: [i, j, w, h], heights}` (`terrain.gd difference` / `patched`, the same in `bot.js`).
- Nothing in the game uses physics, so the terrain has no collision body any more.
- Timings, and a check that shaping gives exactly what building anew gives: `godot --headless --path client res://tests/terrain_bench.tscn -- --scene=small|large|huge`.

### One ground layer (owner ask, built 2026-12-23, awaiting the owner's test)

- This replaces the floor squares, "Fill empty ground" and the terrain's fixed area of earlier slices. **Owner's words:** the world is by default filled with editable ground, no blank horizon; ground placed on ground replaces it; a house on ground shows its own floor.
- Every spot of the ground storey shows one texture: the topmost area of `view.grounds` there, else the world's own `base`. All tools lay and erase through `client/ground.gd` (`lay`, `erase`); never add to `view.grounds` directly. Areas are added and cut with `client/regions.gd`.
- `u` true = ground outside: it goes on under rooms and is hidden there, so taking the room away brings it back. `u` false = painted on a room's floor; `Ground.follow_rooms` (at the undo step) takes it along or away when rooms change.
- `client/terrain_sheet.gd` draws all of it in one skin, so nothing lies on the same height twice. `ground_material` has a tiny `z_clip_scale` for the edges. It counts in steps of the depth picture, not metres: 0.9996 drew ground over house walls.
- Terrain has no size: blocks of 32x32 samples are added where it is shaped, and only those that aren't flat are saved (scene JSON `terrain` {at, cell, blocks}, `base`; patches `{blocks: {"i,j": data or null}}`). Old scenes (`floors`, terrain in one sheet) are converted when loaded.
- Tools: `client/dm_ground.gd` (`dm.ground_tools`). The brush settings are shared by Floor and Surfaces. Terrain: Raise / lower, Level, Equalize, Lower to level, Raise to level, with a brush or a box.
- Creatures walk on the baked map around everything built, and straight across the open land beyond it (`pathfind.gd _beyond`). Stretching the map instead makes ways inexact (0.9 m off at 300 squares).
- Check: `godot --headless --path client res://tests/ground_check.tscn`.

### Soft edges and masks (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** smoothing only when switched on: while building, or by click; walls too, nothing is restricted that needn't be; masks target or protect any number of textures, by eyedropper or list.
- Scene JSON `soft` [{p, h, y, w, mask, k}] (areas where edges are soft, `view.soft`; k = of which edges, see below), `s` and `e` on wall pieces, and `mask` {m, t} (the GM's mask, `view.gm_mask`). Missing = as before. Undo and patches need nothing extra for it; bot.js `cleanScene` has to know every key, or players don't get it.
- `client/soft_edges.gd` lays thin bands over the hard ground, floors and walls, only along edges; the ground itself stays one skin. After a change, tiles are made anew a few milliseconds per frame (`work`), so anything that checks right after an edit has to wait a frame or two.
- Its shader must use the same light code as the ground (`scene_fx.gd` LIGHT_CODE, no specular), or bands look paler than what is beside them.
- `client/paint_mask.gd` (`dm.smoother.mask`) is asked through `view.paint_ok`, which `dm_smooth.gd rules()` sets only while a tool acts. A new way to paint has to ask it too (`view.may_paint`).
- **Owner's decision:** beside a protected texture the blend lies only on the other side, the protected one stays untouched. That is what the `mask` of a soft area and `e` of a wall piece keep: the fade is moved by half its width (`soft_edges.gd _band`, `_lay_joint`). A village wall's own look can't be laid over another texture, so where that is the protected side the edge stays hard (owner agreed).
- The mask belongs to the scene: `paint_mask.gd` writes it to `view.gm_mask`, every change is one undo step, and `view.gm_mask_loaded` brings it back into the panel. A scene without one opens with the mask off; Generate keeps it.
- Not under the mask: placing objects (owner: "placing" means laying ground), Paint it and the side buttons in Selection, World > Ground.
- **Where different surfaces meet** (built 2026-12-24, awaiting the owner's test): `client/soft_joins.gd` (`soft_fx.joins`). `k` "floor" = room floor against outside ground, "foot" = wall against floor, "corner" = two walls, "roof" = wall against ceiling, missing = two textures side by side; an object's own width is `se` (props index 20). A new kind needs its place in KINDS, in `dm_smooth.gd EDGES` and in bot.js `cleanScene`. It cuts the triangles that are really there and lays the other texture on them, on other threads; what those threads read must not change meanwhile.
- Smooth edges > "Which edges" picks the kind, "All edges" at first.
- `client/soft_moves.gd` takes soft edges along when rooms, their sides or walls move, by hand or by typed numbers. A new way to move built things has to use it too.
- Not covered: the outside edge of roofs, stairs, door leaves, objects standing on other objects; "Soft edges" while building in Room, Walls and Roof. Moving a ground area by itself, copying or deleting a room leaves the soft areas as they are.
- Checks: `godot --headless --path client res://tests/soft_check.tscn`, also `join_check` and `move_soft_check`; `node tools/check_soft.js` = through the whole bot to Foundry and a player. A big town with every edge soft loads about 3 s longer (`load_bench.tscn -- --soft`).

### Generated carved caves slope (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "Rather than having proper stairs, can we build the cave itself as slanting, sloping, and looping? No stairs, just inclining terrain? Still conveniently smooth floors for play."
- `client/carved_gen.gd` plans the cave itself (it no longer copies the built cave's rooms): chambers at any height, tunnels as lines with a height for every point, then the rock's field from that. No slope steeper than GRADE, `CRUST` of rock between passages above each other. Of several candidates for each chamber the one with most crossings is taken. Built caves (`caves: built`) keep levels and stairs.
- Settings `climb` (squares) and `loops`; `levels` doesn't count for carved ones, old settings with several levels get a `climb` of the same height. The same layout number now gives another carved cave than before; saved scenes hold the rock itself and stay as they are.
- Where floors slope there are no storeys: `carved.gd levels()` starts a build level every `STOREY` (1.5 squares) of height. Whatever asks for a cave's floor or ceiling at the build level has to look up to that much higher (`stand`, `ceiling`, `scatter.gd _floor_y`).
- **Carve tool, "Where you point" (2026-12-29):** with nothing dug yet it digs into the hill the mouse is on, not at the flat build level behind it (`dm_carve.gd _ground`); with a build level above 0, whichever of the two is nearer.
- **Heights and widths (owner ask, 2026-12-25):** "a height variable the same way assembled villages have the size variable. So you can generate vaulted ceiling and narrow corridors on the same map." `height` and `hall_w` are averages, `h_vary` and `w_vary` how far they go up and down; lower limits only what walking needs (LEAST, half width 0.75).
- **Placing by clicking in caves (owner report, 2026-12-25):** everything goes to the cave floor seen under the mouse (`dm_mode.gd _place_point`, `_on_cave_level`), never to the build level's flat plane. Effects and the squares of zones and difficult ground keep a height there (`[x,z,h]`); the bot's `zoneUpdate` needs the height of whoever moves. Check: `tests/cave_place_check.tscn`.
- Too narrow or too tightly curved tunnels come apart in the walkable map: least half width 0.75, bends limited in `_fits`. `carved_ways.gd KNEE` stays.
- Where two parts of a cave's floor meet, `pathfind.gd` lays links every half square and leaves out those that lead through an object (`_stands_in`); an object there blocks both parts.
- Checks: `tests/carved_check.tscn` (slopes, both ways through every tunnel, rock between passages; `SHOTS=<folder>` with `xvfb-run` for pictures), `tests/ways_check.tscn -- --kind=carved`.
