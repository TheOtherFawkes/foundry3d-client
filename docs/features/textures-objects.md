# Textures, objects, stickers, clutter

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

## 10. Art and objects

- **Starter textures:** from free packs, credited. Bundled assets must allow redistribution; CC0 sources such as Poly Haven and ambientCG are preferred.
- **Getting more:** links only to sites with a public API, so the client downloads and imports directly with HTTP requests and Godot's runtime image loading. Otherwise, simple instructions for where to drop texture files by hand.
- **Texture tools:** apply by drag and drop or pick from a list; adjust orientation, scale, hue and more.
- **Object style:** furniture is low-poly shapes textured on each face (a table is about five boxes); Godot's built-in box and cylinder shapes work. Foliage and small clutter use crossed flat images. No single-face sprites for furniture: they break in the bird's-eye view.

### Twelfth slice: textures and low-poly objects (roadmap step 9, built 2026-12-13, awaiting the owner's test)

- **Textures:** `client/textures.gd`. 21 built-in textures made in code at 256 px (FastNoiseLite seamless images; stone, bricks, flagstones, cobble, tiles, marble, plaster, rock, moss, planks, wood, bark, dirt, mud, grass, sand, leaves, straw, cloth, metal, water) plus 3 see-through plant pictures (`_grass`, `_flowers`, `_fern`). Same on every computer, nothing to download, ~40 ms each, made on first use. Custom textures: .png/.jpg/.webp in Foundry's data folder `foundry3d-textures/` (host drops them there or uses Foundry's file browser Upload); id `file:<name>`, downloaded over HTTP with the session cookie, shrunk to ≤1024 px. Bot `texture-list` (DM only) lists them (`listTextures` in foundry.js).
- **Spec:** `{"t": id, "s": squares per picture copy, "r": quarter turns, "c": tint rrggbb}`. Materials use triplanar UVs: world-space for floors and walls (neighbours join up), local for objects. A file texture fills in its materials when it arrives.
- **Objects:** `client/props.gd`, 31 kinds (table, chair, stool, bench, bed, chest, barrel, crate, bookshelf, cupboard, door, doorway, pillar, statue, altar, coffin, gravestone, well, fence, brazier, rug, rock, boulder, tree, pine, dead tree, bush, mushrooms, grass, flowers, fern) from boxes, 8-sided cylinders and few-faced spheres; plants are three crossed pictures. Each has a paintable look "a" and a fixed look "b". `solid` = half extents of the box that blocks walking (turned and scaled with the object; in `scene_view._wall_gap`).
- **Scene format (still format 1, old files load):** `"textures"` palette (≤64 looks), floor `[x,z,i]`, wall `[x,z,axis,i]`, `"props": [[kind,x,z,facing,size,i]]` (≤3000, free positions, i = -1 for the object's own look). Bot `cleanScene` keeps and checks them.
- **DM tools:** Paint (left drag paints the object, else the wall the mouse ray meets, else the floor; right click copies a look) and Object (click places, snapped to ¼ square; drag moves; right click removes; R turns 45°; Shift+wheel resizes 0.25–4). Erase takes an object before walls and floors. "Textures & objects" panel: texture list with pictures, size, turn, tint, "use it for new floors and walls", object list and size. The Triggers panel now shows only with the Trigger/Checkpoint tools, the Textures panel with Floor/Wall/Paint/Object (same corner).
- Not yet: hue shift (tint only), Poly Haven/ambientCG download browser, drag and drop from the list, ceilings, lights.

### Textures on Village kit walls (owner ask, built 2026-12-23, awaiting the owner's test)

- Face and base of kit walls take any Library texture; the timber stays the kit's (owner's choice). Scene JSON: rooms and lines `kf` (face, both sides), `kb` (base); pieces `k` [inside, outside, base], -1 = as the wall, -2 = the kit's own (`SceneView.KIT_OWN`). The style string `kit:...` is unchanged, and `w` still doesn't show on kit walls.
- `models.gd kit_piece(..., paint)` puts the textures on; `_split` parts a piece's plaster into inside and outside. They lie in the world like on plain walls (`scene_view.gd _kit_mat`), so there are no seams between sections. A `_BaseColor` picture brings its `_Normal` along (`textures.gd normal_map`, `asset_cache.gd`).
- Clicks: `kit_part_at` says which part, `kit_section` which stretch. The base is only on the outside; brick faces have none.
- The slats (`KIT_SLATS`) come without a base strip: `_add_base_strip` lays the one of the pieces beside them.

### Browse window with large pictures (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "a much larger texture viewer. The small examples are okay for selecting, but there needs to be a way to properly browse them without building anything."
- "Browse..." is part of `client/asset_browser.gd`, so every small list has it, new ones too. `client/asset_viewer.gd` uses a second one of the same class at its side (`groups_only`) for search, tags and packs; "Use this" = `use()`, the same as a click in the small list.
- `client/asset_pictures.gd` is told what is in view (`want`), reads that in the background and drops the rest; objects are photographed one per frame. The grid is one control that draws only what is in view. No limit on how many items there are.
- While it is open `InputActions.modal_open` is on, or the arrow keys would move the map.
- Checked for reuse: Godot addons with picture grids are editor panels or need C#.
- Check: `tests/viewer_check.tscn` (`xvfb-run`, `SHOTS=<folder>` for pictures).

### Tags for textures and objects (owner ask, built 2026-12-22, awaiting the owner's test)

- **Owner's rules:** tags like Dolibarr, not folders: an item shows under every tag it has, tags nest without limit, everything editable, no caps or fixed lists; files and pack folders never move; the same in all worlds.
- `client/asset_tags.gd` (`shared()`): a tag = {name, parent, color, words}. Items (`o:<object kind>`, `t:<texture id>`) get tags live from keywords (whole words in label + file name + pack; `dead tree` = adjacent words, `candle*` = prefix, `-stump` = never; every item also has the word `object` or `texture`) plus hand changes: `add` and `off` (`off` beats keywords for good). Saved in `user://asset_tags.json` on the GM's computer.
- `client/default_tags.gd` is the starting tree: general keyword rules only, nothing that names an external pack. Hand-given starting tags for a library go in `<library>/tags.json` ({item: [tag ids]}); the external one stays out of git like the rest of that folder. The bundled one holds the tags of the Horror Texture Pack (Screaming Brain Studios, CC0; moved from the external packs to `asset-zips/` on 2026-12-22 at the owner's word).
- `client/asset_browser.gd` is the list in the Paint and Objects panels; `client/tag_editor.gd` is the "Edit tags..." window. In a panel with the list, let rows wrap (HFlowContainer, autowrap): a wide row pushes the tick boxes out of the window.
- **Importer** (`tools/import_assets.py`) reads .zip, .rar and .7z and names what it can't read. If a pack can't be read, that library is left as it was.
- Rigged models from packs the character editor doesn't use (animals, monsters, a chest) are listed as objects and stand still.
- **Models that name no texture** (built 2026-12-23, awaiting the owner's test): 85 .obj models (trees, plants, rocks, the RPG pack) showed white because their .mtl names no picture and no colour. The importer now takes the look from the .blend of the same name in the pack (`tools/blend_materials.py`), else from a picture of the pack that carries the material's name (`pick_picture`), and writes `<model>.look.mtl` beside the model; `auto_rig.gd _load_mtl` reads that before the .mtl. What it can't tell for sure stays plain and is named in `import_report.txt`. Pictures with see-through parts are cut out and seen from both sides. The .look.mtl is a file of its own, so players who already had the white model get it too.
- Pictures with see-through parts paint as solid pictures; use them as stickers.

### Stickers (owner ask, built 2026-12-22, awaiting the owner's test)

- Pictures on top of any surface (floors, walls, roofs, terrain, placed objects), wrapping over its polygons. `client/stickers.gd` (`view.sticker_fx`, GM and players) cuts the triangles under the picture out of the scene's meshes and unfolds them from the sticker's middle: round corners, from floor to wall. On a wall, everything within `LEDGE` of its face (door leaves, frames, windows) counts as one flat side. Drawn a hair towards the camera, so no flicker. Godot's Decal node was checked and doesn't fit (`docs/reuse-audit.md`).
- Scene JSON `stickers` [{t, p, n, r, w, h, c, a, name, off, o, g, u}] (`LLM.md`); list order = drawing order. `u` = the object it is on: p, n, w, h are then in that object's space and it moves with it. Works through undo snapshots, `apply_data` and `scene-patch` like any other list.
- When surfaces change, the stickers on them are cut again, a few milliseconds per frame. On terrain a sticker follows the height; moving a room or wall takes its stickers along; a sticker whose surface is gone is removed at the next undo step (`prune`), with a status line, and undo brings it back.
- GM: `client/dm_stickers.gd` (Paint panel > Stickers; live preview; fields and order buttons in the Selection window). Selection entry `{"t": "sticker", "i": index}` in `dm_builder.gd`; clicks go through `picker.gd`; the gizmo keeps stickers on a surface.
- Scripts: `SHOW "Name"` / `HIDE "Name"`. The bot keeps `stickerShown` per scene until it is shown anew; messages `sticker-state {name, shown}`, `sticker-states {list}` (names in lower case). Changing "Shown at start" in the builder overrides what a script did.
- Tags: starting tag "Stickers". New starting tags now also reach a GM who already has an own tag file (`had` in `asset_tags.json`).
- Known: cutting over a bumpy wall or floor takes up to 0.2 s, so the preview there is less smooth.

### Paint panel tidied (owner ask, built 2026-12-22, awaiting the owner's test)

- One texture list and one brush (`dm.paint_look`, `client/texture_look.gd`): what is clicked decides what is painted. No separate wall, floor and object textures in Paint any more. Two tools at the top, Surfaces and Stickers; only the settings of the one in use show.
- What new things look like is `dm.looks` {wall, floor, object}, read with `_new_spec(slot)`. Set with the buttons New walls / New floors (Structure) and Texture (Objects), which open the same list in a window (`_look_button`, `_open_look`).
- Uploads: `_upload_for(slot)`, slot = "paint", "sticker" or a key of `looks`.

### Brush marker (owner ask, built 2026-12-22, awaiting the owner's test)

- `client/brush_marker.gd` (`dm.marker`): the blue marker shows exactly what a click or drag at the mouse changes, for Paint (every reach), Floor, Roof, Terrain (round, fading like the brush), Scatter, Trigger zone, Checkpoint and Spawn point. `area(screen)` works out what; it must follow the tools (`dm_mode._apply`, `_paint`; shared: `_wall_stretch`, `_wall_side`, `_scatter_reach`, `scene_view.walls_around`), so change both together.
- It is drawn by reading the depth picture: whatever the camera sees inside the area is tinted, so it lies on hills, lumps, beams and kit walls by itself. `_process` compares everything it depends on and redraws only when something changed.
- `room_wall_hit` now knows where bumpy walls really are (away from the floor, no top), so clicks and markers on cave walls land on what is seen.

### Clutter lists and styles (owner ask, built 2026-12-22, awaiting the owner's test)

- **Owner's rule:** nothing the generators place is fixed in code. `asset_roles.gd` ROLES and THEMES are only starting data; the GM edits everything in the Clutter window (`client/clutter_editor.gd`, "Edit..." beside Clutter style in the Generator). On screen a role is a "clutter list", a theme a "clutter style".
- Saved at once in `user://generator_themes.json` (all worlds, on the GM's computer), laid over the shipped ones by id; ids never change, names are labels. `gone` = shipped ones the GM deleted (can be restored). The first change to a shipped one copies it whole, so updates to it no longer reach that GM until Reset.
- A list = tags (live, `asset_tags.gd`) + name parts + objects by hand, minus `off` (taken out by hand, stays out); `w` = how often per object. A shipped list's `fallback` (used without the library) becomes an ordinary object at the first edit.
- Places (SLOTS) now include `house` and `cave`, the same as `inside` until a style has its own. Entries: list id, or `kind:<kind>` for one object; `walls` holds wall styles (`pick_wall`).
- Nothing edited = the same map for the same layout number as before; keep the order of random draws in `pick` / `pick_wall`.
- Shipped generator presets can be deleted and restored too.
- **Lights:** "Objects that give light" in the same window, set under the picture; saved as `glow` in the same file. `scene_view.light_of(kind)`: the GM's own setting, else the scene's `propLights`, else `shipped_light`. Only what differs from the shipped lights goes into the scene (`propLights`), which is how players get it. No limit on lights or sounds per scene; how many shine at once is each player's graphics quality (`scene_fx.gd` MAX_ON).

### Stickers no longer hold up the mouse (owner report, built 2026-12-23, awaiting the owner's test)

- The cause: the preview was cut to the surface on every mouse move, up to 14 s each under a 3 m picture at a house or a tree. Now `sticker_cut.gd` (`Cut`) does it on a WorkerThreadPool thread, for the preview, placed stickers and loading. It gets copies of all it needs and must never touch nodes or the scene.
- `stickers.gd`: `_begin` starts a cut, `_go_on` takes it one step further, `_show` puts the mesh in the scene; `_call_off` ends one that is out of date. A sticker keeps its old mesh until the new one is ready.
- For one the GM is moving (`now`), `_rush` waits 2 ms; if that isn't enough, the stand-in shows (`_stand`: the picture thrown onto what the depth picture shows, same size, place and light, without the folds). Clicking keeps the one under the mouse with its cut (`keep`).
- `built(sticker)` tells that a mesh is ready; nothing may count on `pieces` right after `add` or `redo`.
- The cutting rules are unchanged: 320 stickers in a town and a cave came out the same to the last number.

### Picture browser everywhere (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The texture picking on the Selection: Object still opens the old list, rather than our nice texture/object picker."
- `dm_mode.gd browse(what, title, now, done, none, several)` opens the Browse window to choose a texture, an object or a sky; every single choice goes through it. In Selection's fields: a property of type String with the hint `texture:<name of none>` (`texture_field.gd`). Never a drop-down list of names again.
- Kept as they were, with Browse... in them: New walls / floors / objects (scale, turn and tint are there too), and the object list for creatures (it shows each one on the creature while you look).
- A laid item can look like any object: `look` = a built-in kind (as before) or `asset:...`, that one in its own size (`scene_view.gd _laid_model`, `bot.js laidLook`).
- Check: `tests/viewer_check.tscn` (`-- --only=fields`).
