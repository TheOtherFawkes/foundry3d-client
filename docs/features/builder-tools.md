# Selecting, placing, moving, undo

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Alt and Ctrl+wheel while placing (owner report, built 2026-12-23, awaiting the owner's test)

- **Alt + click** never reached the game: Cinnamon (the owner's desktop), like other Linux desktops, keeps it for moving windows. While Alt is held in Scene mode on X11 the mouse mode is CONFINED (`dm_mode.gd holds_mouse`, set in `main.gd _update_mouse_capture`), and the desktop leaves the clicks to the game. It starts after 0.2 s, so that Alt+Tab goes on working. On Wayland desktops a program can't do this; there the key has to be changed in Settings.
- **R, Ctrl + wheel, Shift + wheel with something in hand** (object, effect, sticker, building) change only that, never what is under the mouse or picked. Placed things are turned with Select. A new placing tool has to do the same.
- Alt also works for buildings from the Generator (off the half-square grid), and Alt + click in Surfaces paints the whole wall, as its help always said.
- Check: `tests/place_check.tscn`; `--real` under a window manager sends the clicks through the X server (see its header).

### Scatter as a brush (owner report, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "With Scatter ticked in the Objects tool, literally nothing appears." The cause: objects kept 0.9 squares times the Size setting apart, whatever their real width; from Size 5 on nearly every click placed nothing, in furnished scenes none did, and nothing said so.
- `client/scatter.gd` (`dm.scatter`): a round brush that fills up to a density (objects per 10 x 10 m), as in Unreal's foliage tool. Objects keep apart by their own width (a tree: its trunk) and only from what stands at the same height; walls count on the build level. When a click places nothing, the bottom line says why.
- What it strews: the Library's pick, or a mix of clutter lists and objects with "How often" (`group_list.gd`). The mix is the GM's setting for the session, not part of the scene. Its models are read in the background (`_read`); until then those already read are used.
- Brush size is the real width of the circle; ticking Scatter raises it to 4 if it is smaller.
- Check: `tests/scatter_check.tscn` (`xvfb-run`).

### Delete in both modes, no T-pose while dressing (owner reports, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "the delete keyboard key no longer removes them"; "the model constantly snaps between T-pose and the adjustment".
- **Delete:** Select picks creatures in Scene mode too, but there the key only knew built things. `dm_mode.gd` asks `selection` / `picked_players` first when nothing built is picked, also for Edit > Delete.
- Foundry throws after deleting a token when no map is drawn (`canvas` is null), which is always so in the bot's page. Every `deleteEmbeddedDocuments("Token", ..)` has to swallow that when the tokens are gone, or what follows never runs. `tools/stand_in.js` throws the same.
- **T-pose:** a changed look is a new model, and a new skeleton is drawn once in its rest pose before its animation starts. `avatar.gd _use_model` puts it into the pose of the one before at once. Anything else that swaps a model has to do the same.
- Checks: `tools/check_laid.js` (Delete), `tests/moves_check.tscn` (look changes).

### Every click shows its window (owner reports, built 2026-12-27, awaiting the owner's test)

- **Owner's words:** the context menu "is the single most important tool in the entire game and it keeps breaking"; it "should give FULL context of ANYTHING you ... click!"
- `picker.gd` alone decides what is under the mouse: enum SCENE, PLAY, CHARS, PLAYER. Never write another click test. Characters and bodies go before things; a cave's rock never hides them from the GM.
- `dm_mode.gd _watch_pick` shows Selection whenever something was clicked, however it was picked (`ui_panels.gd show_window`). A new kind of thing needs: `picker.gd`, `thing_card.gd` (`facts_of`, `kind_label`), and its line in `tests/click_check.gd`. For players also a button in `thing_window.gd` for each thing they can do with it.
- Built things in Play mode are `play_pick`, not `builder.sel`: looking at them changes nothing.
- Players never read hidden names, creatures' hit points, a script name or that a door is hidden there: `for_player` in `picker.gd`, `for_players` in `thing_card.gd`, `about-get` in `bot.js`.
- Marks, rings, labels and gizmo are on visual layer `ThingCard.MARKS`, one's own body on `SELF`; the picture leaves both out.
- The bar's menu Everyone lists all characters and creatures of the scene; a click picks one and goes there.
- Check: `tools/check_clicks.sh`, run by `build.sh` before every build. It needs `xvfb-run`.

### Gizmo for everything, build grid, storeys that meet (owner ask, built 2026-12-23, awaiting the owner's test)

- **Gizmo:** on whatever Select picks. Objects, lights, sounds and stickers as before; the rest shares one stand-in (`dm_gizmo.gd`, "built"), written back through `dm_builder.gd _move_by`, which always starts from the snapshot (`_take_snapshot`). Doors and windows only slide along their wall; effects, floor squares and roofs move by whole squares and never overwrite one that doesn't move; what is built turns by 90°. Doors, windows and wall pieces go with their wall on its own level. A new thing Select can pick needs its lines in `_take_snapshot`, `_move_by` and `dm_gizmo.gd _allow`.
- `addons/gizmo3d/gizmo3D.gd` is changed for this (marked): a plane square shows only when both its axes are on, and see the next section.
- **View switches** are in the View menu too, Show roofs also in the Roof tool: the owner wants these twice.
- **Grid:** `client/build_grid.gd`, Scene mode, setting `show_gm_grid`.
- **Storeys:** one step up = the wall height, no 0.5 m between (`step_level`, `_storey`); an existing floor within 0.55 m is taken instead, for older scenes. The Generator still leaves 0.5 m.
- **Foundations** only under the lowest storey on terrain (`scene_view.gd _upstairs`); an upper one used to get one too, painted with the room's plain wall texture, which kit walls never show.

### Gizmo: no jumps, axes along the shape (owner asks, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** raising or lowering an item "jumps WILDLY far away some times"; "The axis should be oriented with any given objects largest spacial dimensions. So a flat piece of paper should be able to rotate properly".
- **The jump** had nothing to do with parents: the original asks where the mouse ray meets a plane through the axis, and looking down along an up-and-down arrow that is hundreds of metres away after a few pixels. `gizmo3D.gd _drag_along` stays exactly under the mouse until a pixel is worth twice what it is straight across the screen, then goes on evenly; `_drag_on` does the same for the squares. Never go back to a bare ray and plane.
- **Axes:** `client/shape_axes.gd` = the tightest box around the drawn shape and its middle, cached per kind. Things without flat sides that aren't thin or long (trees, creatures) keep the axes they stand by, because their tightest box leans anyhow. `dm_gizmo.gd _frame` lays them on the stand-in; the object's saved place and turn aren't touched by picking it. Several picked = the world's axes.
- Object axes are on at first (T switches). Both files know nothing of the builder, for the players' gizmo later.
- **Turning what lies on its side** (owner, 2026-12-29: stairs "won't turn on the green axis", built 2026-12-30): `_apply_prop` took over only the turn seen from above for whatever stands on the ground. For a tipped object that is another axis; it is written back as a whole now (`footing.gd tipped`).
- **Along the surface** (owner, 2026-12-29: "Gizmo arrows always ignore the surface", built 2026-12-30): a drag goes on a flat plane, and the surface was looked for only half a metre over and one and a half under that plane, so curves were lost. `_along` goes from where the thing is now in small steps and rises and falls with what it goes over; objects and stickers, arrows and squares. What stands on the ground follows the ground as before (`footing.put`), and passes through other things on it. Free place (G) or an arrow away from the surface leaves it.
- **The switch says which axes are in use** (built 2026-12-30): "Gizmo: own axes" / "Gizmo: world's axes" in the Select tool's settings, or T (first: own). The world's up and down arrow always lifts straight, however a thing is turned; it used to put slanting things back on the surface under them (`_lifts`).
- Check: `tests/gizmo_check.tscn` (`xvfb-run`; `-- --axes` lists the Library's objects with turned axes).

### GM zoom without limits (owner ask, built 2026-12-23, awaiting the owner's test)

- The wheel goes from right in front of a small object to far beyond any scene. `ZOOM_LEAST` and `ZOOM_MOST` in `dm_mode.gd` only keep the numbers sane; never add a limit or a setting for one.
- Zooming goes by what is seen under the mouse, at its own height (`_zoom_at`, `_seen_point`), so the camera ends up before it and never inside.
- `lens()` = the camera's near and far for that distance, set by `main.gd` for the GM's own view only. Close up near shrinks; far out it grows, or surfaces flicker. Nothing may count on fixed numbers (`picker.gd` uses `camera.far`, `surface_hit` grows its ray).
- **Out never goes in** (owner, 2026-12-29: the wheel "often zooms in when zooming out", built 2026-12-30): zooming out put the focus back towards the build level at once, and the camera went down with it: forward, whenever what one saw was high above that level. Now `_zoom_at` moves the camera only along the mouse's line of sight, in and out, and the focus slides along the camera's own line of sight, which moves nothing on the screen: in, to the depth of what is under the mouse; out, back to the build level. Never move the focus any other way here. Check: `tests/gizmo_check.tscn` (`_wheel`).
- Far out the mist's tiles get bigger, not more (`scene_fog.gd _update_tiles`); the old ones stay until the new ones are made.
- Godot's `--headless` gives meshes no size: nothing can be picked with the mouse there. Tests of picking need `xvfb-run` (without drawing: `RenderingServer.render_loop_enabled = false`).

### Smooth mouse while building (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "Moving items is VERY laggy", "just when I drag, before I release"; moving the mouse with a preview took 2-5 seconds. Rule: a mouse move costs a few ms, however big the scene. Never do anything on a mouse move that looks at the whole scene; no limits on size instead.
- **Rooms, walls, doors:** `client/room_build.gd` keeps what is built, by wall, floor and roof; `rebuild_rooms()` compares and builds only what changed and what is next to it. Bumpy floors and roofs are made in 8 m tiles. A load still builds everything, in slices. A new thing that is made in `rebuild_rooms` has to be kept there too, or edits leave the old one standing.
- **Previews** (`brush_marker.gd _once`): what is worked out for a whole room, wall or scene is kept until the scene, the terrain, the level or the mask changes, and isn't drawn again while it is the same object. `areas.gd flood` goes by rows; `Areas.Walls` is kept until a wall changes.
- **Lights:** `fx.moved` = lights, sounds or shining objects came, went or moved (nodes are kept); `fx.dirty` = also sky, ambient and mist anew. A drag sets only `moved`.
- **Objects:** `props_moved` counts every move; whoever follows objects can compare it. Attached ones and persistent ids are looked up in an index (`_know_links`); whatever writes `u` or `p` sets `_links_ok = false`. The marks of picked objects are one MultiMesh.
- Models from 20 000 triangles are made ready for ray tests in the background (`_tri_ahead`).
- Timings and picks: `tests/mouse_bench.tscn`; partial against full builds: `tests/build_check.tscn` (both with `xvfb-run`, see their headers).

### Undo changes only what the step changed (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "Why can't it just... Undo the last action..." Undo and redo used to load the whole scene again (1.8 s in a big town); now 20-60 ms for most steps, at most 0.3 s there, 0.5 s in a big cave.
- The undo stack still holds snapshots of the whole scene (`dm_mode.gd _snapshot`), as recording every edit by itself would need code in each tool and forget some. `undo_step` compares two of them and `scene_view.gd apply_data(old, data, true)` builds only what differs: the same way players get changes. Afterwards `to_data()` must give exactly the snapshot, the order of the lists too.
- A new kind of thing in a scene needs its lines in `to_data`, the loading functions **and** `apply_data`, or undo and players miss it. If it can be picked: `PICK_PARTS` in `dm_mode.gd`, so it stays picked.
- Things that only changed keep their number (`_change_prop`) and their entry in the list (`_apply_shapes`); never make them anew, or the pick, attached objects and the room builder lose them.
- Only a step that makes most of the scene anew (a generated map) loads it with the loading screen (`_mostly_new`).
- Snapshots are compared as they are (`_same_state`), no longer as text; that also halved the pause after every edit and once a second.
- Objects on the ground now get their height while loading, before what is attached to them is put in its place: attached things used to rise with every load where the ground isn't at 0.
- What is built must not depend on what was built before it, or an edit gives something else than loading the scene does: village walls make room only for their own doors (`_kit_door_end` with `_unit.ends`).
- Check: `tests/undo_check.tscn` (`xvfb-run`): every kind of edit, long mixed chains, and what players get.

### Undo while a scene is being built (owner report "Ctrl+Z deletes the world", built 2026-12-30, awaiting the owner's test)

- **What was wrong:** placing a building, Generate and big undo steps empty the view and build everything anew over many frames (`load_data`: rooms and ground first, objects last), while mouse and keys go on working. The undo history took that half-built view for the scene:
  - letting go of the mouse button after placing a building recorded the empty view as the last state, so the next Ctrl+Z emptied the world;
  - Ctrl+Z meanwhile took the walls and the ground away while the building went on putting up its objects;
  - a second building or map meanwhile was made from the half-built scene.
  The result was saved and sent to the players at once, as every change is.
- **Now:** `dm.standing()` waits until nothing is being built (`view.scene_loading`). Undo, redo, placing a building, Generate, adding a scene and "Vehicle or mount" call it before they read or change the scene. `undo_mark`, `undo_commit` and what records changes without a step of their own do nothing until then. Whatever reads or replaces the whole scene has to call it too.
- What the GM changes by hand while something is being built belongs to that step.
- Saving waits too. If another scene was opened meanwhile, nothing is saved and the status line says so (the counter `opened`); before, that scene was saved under the first one's name. A build the GM only stopped: the scene as it was before is saved.
- A new login begins with an empty history; a drag that is cut off by Play as is a step of its own.
- A scene without lighting of its own has the base light 0 from the start (it was the word "dark", which came back as 0, so Reload scene threw the undo steps away).
- Check: `tests/undo_load_check.tscn` (`--headless`): 32 situations; 15 of them fail without this.

### A way out of large builds (owner report: 500 m area, cancelled, then 100 m: "the client crashed"; built 2026-12-30, awaiting the owner's test)

- **What was wrong:** the game didn't crash, it stood still for ever. The game's own log of that evening simply ends in the middle of building, without an error. Two threads waited for each other: breaking off a load (another map, Ctrl+Z, opening a scene) made the main thread wait for the background tasks of that load, while one of those waited for an answer of the graphics card (`mesh.get_faces()` and the like), which only the main thread serves. It never shows with `--headless`, because nothing has to be asked of a graphics card there.
- **Now:** `scene_warm.gd wait_for(task, group)` waits and serves the graphics card meanwhile (`RenderingServer.force_sync`). Whatever stops the main thread for a background task that reads or makes models uses it, never `WorkerThreadPool.wait_for_...` directly.
- The second stop: Generate worked in the main thread (7 s for 500 m, 15 s for 400 m with trees close together, about a minute for 1000 m). It runs in the background now (`dm_generator.gd _generate`), so it must not fill shared lists such as `Models._cache`: what it measures is read beforehand (`KIT_PARTS`: the parts of village houses).
- **Stop button and Esc:** they stand in the middle, below "Making the map ..." or "Loading scene ...". They stop Generate, a building being put down, and a big undo, redo or added scene. The scene is then exactly what it was before, also in the undo history. What waited for that build is called off with it.
  - `dm_mode.gd build(data, back)` builds a scene as something that can be stopped, `stop_build()` stops it; `scene_view.gd load_stop` is what the button calls. Opening a scene has no Stop.
  - While a map is still being made, `Gen.stopped` ends the long loops of `land_gen.gd`. The other kinds of map finish their work first ("Stopping ...").
- Generate again while a map is still being made: only the last one is built. While one is being built: the next waits for it, as before.
- Another scene opened meanwhile: the map is left out. Play as meanwhile: it waits until the GM is back.
- Save as and Play as wait until the scene stands; they could take half of it.
- No size limit and no refusal.
- Checks: `tests/wait_check.tscn` (needs `xvfb-run`: without the change it freezes every time), `tests/undo_load_check.tscn` (`_stopped`), and to measure `tests/big_land_bench.tscn -- --land=500`, or `--soak=30` for many maps broken off at random moments.

### Which floor something is on (owner reports, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** in carved caves creatures and items "are always on the bottom of the world. X and Y position are perfect. It's the Z position that constantly breaks"; "When GM moving an creature or vehicle using the left mouse button, it shouldn't walk there like with the right mouse button, it should teleport there."
- **One rule:** `scene_view.gd floor_under(p, y, far)` says how high somebody or something at p stands, y = about how high. Never use `ground_at` for that: inside rock it answers the bottom of the world (only `can_stand` needs that). `spot_towards(from, to)` = a place beside somebody, never through a cave's walls.
- The bot knows no floors: `freeSpots` asks a client (`place-get` with `spots`). Whatever puts a creature elsewhere calls `creatureJumped`, which also sends `teleport` with the height to everybody; never send that message yourself.
- A creature whose place changed without a way (`enemy-path`) is put there; clients never let it walk straight, as that leads through rock.
- Loose things dragged with Select follow the cave floor under the mouse (`dm_builder.gd _on_cave`), copies keep their height above it.
- Checks: `godot --headless --path client res://tests/cave_move_check.tscn`, `node tools/check_cave_moves.js` (a new way to move or make something needs its step there).

### Bugs file, first round (owner reports, built 2026-12-26, awaiting the owner's test)

- **Creatures' own data:** a system may keep armor and attack as `{name}` or as text; the module's rules read both (`data/creatures.json`). A creature's armor counts and its attack has its own move, such as "bite".
- **Vehicles** let go of stand still at once, on every screen: the bot takes the place the clients see, never one from further along the way.
- **Dead flat pictures** lie on the ground and no longer turn to the viewer.
- **Tipped objects and creatures** (`footing.gd`): what lies on its side rests on the ground with its real lowest side and follows slopes; the gizmo's arrows turn with it.
- **Night horizon:** sky pictures are evened out around the horizon (`scene_sky.gd _evened`), so no glow of the photographed place is left. Check: `tests/night_check.tscn`.
- **Light levels** are the rules' own three (`scene_fx.gd light_at`: darkness, low light, fully lit), by each light's bright and dim range. Floors between storeys stop light too. The GM reads them in Selection > Light (Play mode). Check: `tests/light_check.tscn`.

### Place surface, gizmo for laid items (owner asks, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** the GM is to "determine precisely how an object lays in the world"; "If only one is selected, for example wall, it will use that positioning on any designated surface"; "Objects will adopt the status of their parent"; "If a player wants to use a cart as a wall to build a makeshift lean-to, let them."
- Set per kind of object for all scenes: flag `foundry3d.resting` of the bot's user, message `resting` to everybody (GM: `resting-set {kind, set}`). `client/resting.gd` is the one place that works out how something lies on a surface; it knows nothing of the builder, so that players' placing (not built yet) uses the same. Kinds without a setting lie as always.
- Props: `m` may be a direction ("x,y,z", away from the surface), `as` (index 22) = what it counts as for things on it.
- Laid items: `r` [tilt x, turn, tilt z], `h` (over the floor, only if not on it), `s`, `m`, each only if not as usual (`bot.js lies`). `loot-move` with `lies: true` replaces all of them. `set_loot` leaves unchanged items alone.
- The gizmo is there for laid items in both modes; their steps are messages (`dm_laid.gd put_objects`), and the middle of an item (18 pixels) stays for dragging it over the floor.
- Checks: `tests/resting_check.tscn` (`xvfb-run`), `tools/check_laid.js`.
- **Middle drag** (owner: "should rotate around the surface/object selected, not the true ground"): `dm_mode.gd _orbit_point`, `_turn_around`; that point stays where it is on the screen.

### The wheel goes through what is in reach (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "We need a mouse-wheel tool to cycle between the different things currently targetable."
- `client/in_reach.gd things()` is the one list of what E can use, for the key, the hint and the wheel, in the order E always had. Something new that E uses is an entry there, never an extra `if` elsewhere. The one meant shines, only while there are several.
- A shut hidden door is never in the list; E still opens it when nothing else is there.
- Check: `tests/in_reach_check.tscn` (`xvfb-run`), `tools/check_laid.js`.

### Ceilings can be clicked (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Ceilings are not selectable to texture replacement, or object placement." Paint only knew walls, floors and objects; with Roofs off (usual) the ceiling was missing from inside too; and looking up, placing gave up because the mouse was over no ground.
- Roofs off = hidden from above only: `scene_view.gd sees_roof(y)`, with `eye_y` = the GM's camera height (`look_from`). Whatever belongs to a roof asks that, never `roofs_visible` alone.
- `ceiling_hit` = the roof or ceiling a ray meets; `_paint_target` kind "roof". One texture for both sides (`r` of all rooms under it, as merged rooms share a roof).
- The camera goes anywhere (owner, 2026-12-29: nothing is restricted): `cam_pitch` runs from straight up to straight down, also under the ground or a floor.
- Check: `tests/ceiling_check.tscn` (`xvfb-run`, `SHOTS=<folder>`).

### Goes on: what one points at, or the build level (owner ask, built 2026-12-29, awaiting the owner's test)

- **Owner's words:** "Height is the biggest trouble maker at the moment"; the GM chooses for every placing tool.
- `dm_mode.gd on_level` (row `level_row`, `_build_level_row`): asked by `_place_point`, `_effect_point`, `_object_point`, `_on_cave_level`, `_placement`, `_creature_spot`, `_item_spot`, `_square_height`. A new placing tool goes through one of these. Difficult ground keeps its own storey.
- On the build level = `_surface_point`: the ground on the ground storey, the level's plane higher up; below 0 the plane when the ground is hidden or one looks from under it (see "Building below 0").
- Effects go on whatever faces up under the mouse (`_effect_point`, `surface_hit`) and keep that height; 0 = on the ground, which they follow. They still sit in the middle of their square.

### Building below 0 (owner ask, built 2026-12-29, awaiting the owner's test)

- Levels run from `-MAX_LEVEL` to `MAX_LEVEL` (`scene_view.gd`). "The ground storey" is only the level at 0: conditions ask `absf(y) < 0.01`, never `y < 0.01`.
- **An object's height in the scene data** (`props`, place 8): exactly -1 = sits on the ground. One that really is at -1 is written as -1.001 (`SceneView.saved_level`; the bot's `cleanScene` keeps it). In the game "no height given" is `-INF` (`add_prop`, `_placement`, `_send_move`).
- **Walking:** `ground_at` asks `_highest_at` twice, first for what lies below 0. The floors and stairs there count for a body whose feet are below the ground, and stairs that lead below 0 also for one at their upper end. Over a cellar one stays on the ground.
- **A cellar** (`_buried`: the ground around is nearer to its ceiling than to its floor) doesn't cut the ground above it. A floor less deep in dug-out ground does, as before.
- **Hide above** on a level lower than all the ground hides the ground too (`show_levels`), and the tools then work on the level's plane.
- `pathfind.gd`: a floor under the ground has its own key; the ground storey is the key 0.0, no longer the first of the list.
- Not below 0: carved caves and the Carve tool (`carved.gd` levels), floors of a 3D model as scene, the generator. The ground doesn't open by itself over stairs: one walks through it. Dig it out with Terrain to have a hole. From below the ground isn't drawn, so a cellar without a roof shows the sky.
- Checks: `client/tests/below_check.tscn`, `node tools/check_below.js`.
