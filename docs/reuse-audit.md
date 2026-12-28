# Reuse audit: ready-made tools that could replace our own code

Date: 2026-12-21. Read-only audit; no code was changed.
Scope: the Godot client (`client/`, ~32 000 lines of GDScript), the rules bot (`rules-bot/`) and the bridge module.
Rule for candidates: open licence that fits an MIT, moddable project (MIT, Apache-2.0, BSD, CC0), works on Godot 4.8 with the Compatibility renderer, runs on Windows and Linux, and doesn't break the "no extra ports or settings" networking rule.

**How licences were checked:** from the Godot Asset Library listings and each project's README as found by web search. I did not open every LICENSE file; anything marked "verify" should be checked before code is added. "Built-in" means part of Godot 4.8 itself (MIT), so no licence question.

## Summary

| # | System | Our code | Best replacement | Recommendation |
|---|---|---|---|---|
| 1 | Enemy pathfinding | `pathfind.gd` (179) | Godot built-in **NavigationServer** (runtime-baked navmesh) | **Switch.** Likely fixes enemies stuck in houses; adds stairs/ramps |
| 2 | Animation on other skeletons | parts of `auto_rig.gd` (`dress_rig`), `modular_chars.gd` | Godot built-in **RetargetModifier3D** + SkeletonProfileHumanoid | **Switch (trial first).** Removes hand-made animation copying |
| 3 | Texture size for downloads | none (known 150 MB first visit) | **sharp** (Apache-2.0, Node) in the bot, or Godot's own `Image` WebP saving | **Add.** Fixes a known problem, small job |
| 4 | Sender check on socket messages | bot trusts `from` | Foundry's own socket relay / **socketlib** (verify) | **Test first** (an hour). May close the known "pose as DM" gap |
| 5 | Player wall collision | `scene_view.gd` `slide_move`, `_can_stand` | Godot built-in **CharacterBody3D** + Jolt physics | **Consider later**, only if players get stuck or pass walls |
| 6 | Docked panels | `ui_panels.gd` (1129) | **Dockable Container** (gilzoide, CC0) | **Not now.** Fits half of what we do; rework cost high |
| 7 | Move/rotate gizmo | none yet (J5b height handle) | **Gizmo3D** (chrisizeful, MIT) | **Use for J5b** if the owner wants it; D7 ruled out a full gizmo |
| 8 | Terrain | `terrain.gd` (349) | **Terrain3D** (TokisanGames, MIT, GDExtension) | **Not now.** Ours is small and works; revisit if terrain grows |
| 9 | Undo | `dm_mode.gd` snapshots | Godot built-in **UndoRedo** | **Small swap inside J6** (gives undo labels for free) |
| 10 | Everything else | see below | none worth it | Keep |

## 1. Enemy pathfinding

**Done (2026-12-23)** with `NavigationServer2D`; how it works is at the top of `client/pathfind.gd`.

- **Ours:** `client/pathfind.gd`. Hand-written A* on whole squares, 8 directions. A square is walkable only if its centre has a floor and is at least 0.3 from every wall (`wall_clearance`). "No climbing ramps yet."
- **Candidate:** Godot's built-in navigation. Two ways:
  - `NavigationServer2D` per level: walls are already 2D segments, so they go in as obstruction outlines (`NavigationMeshSourceGeometryData2D.add_obstruction_outline`) and the floor outlines as traversable area, then `NavigationServer2D.bake_from_source_geometry_data` at runtime, and `NavigationServer2D.map_get_path` for routes. Agent radius is set on the navmesh, not per square.
  - `NavigationServer3D` baked from the scene's floor, wall and ramp meshes: handles stairs and levels too. Heavier to bake, but it runs only on the GM's computer.
  - Godot's `AStarGrid2D` (already used in `dungeon_gen.gd`) is a smaller step: same square grid, so it would not fix doorway problems.
- **Fit:** good. Built-in, works in exported builds, Windows and Linux. Paths come back as free points instead of squares, so the bot's check "path is neighbouring squares" and the turn-allowance cut would change to "measure the path length".
- **What it fixes:** enemies getting stuck in or around houses (doorways about 1 m wide leave no square centre 0.3 clear of both jambs, and kit walls are not on square edges), enemies can't use stairs or ramps, enemies line up on square centres.
- **Cost/risk:** medium. `pathfind.gd`, the order code in `dm_mode.gd`, and the path check in `bot.js enemy-orders`. Rebake when the scene changes (a few hundred ms on a town). Navmesh bakes can leave thin gaps closed if agent radius is too large; needs tuning in game.
- **Recommendation:** switch. Best value of this list.

## 2. Animations on other skeletons (auto-rig, modular characters)

- **Ours:** `client/auto_rig.gd` (1476 lines) does two jobs: (a) puts a skeleton and weights into an unrigged model, (b) makes the KayKit animations play on it (copies the animation library, drops position keys except root and hips, scales hips). `modular_chars.gd` (940) does the same kind of (b) for the Universal Animation Library on other bases, and `role_of` maps Mixamo / Unreal / Blender / VRM bone names.
- **Candidate:** Godot built-in `RetargetModifier3D` (exists in 4.5+, we're on 4.8) with `SkeletonProfileHumanoid`. It copies the pose of one skeleton onto another with different rests at runtime, with position, rotation and scale chosen separately. So: one hidden KayKit (or UAL) rig plays the animation, and every other humanoid skeleton follows through the modifier. Docs: <https://docs.godotengine.org/en/4.5/tutorials/assets_pipeline/retargeting_3d_skeletons.html>.
- **Not replaceable:** job (a), adding bones and weights to a model that has none. Open auto-riggers (UniRig, RigNet) are research tools that need Python and a GPU, and their licences were not confirmed; not fit for a game that runs on a potato. Avaturn models already come rigged, so most real imports skip (a) anyway.
- **What it fixes:** stretched or sliding limbs from copied animation keys, the per-ratio animation cache, the shared-skeleton limit (KayKit's 41 bones), and lets modular parts from different packs share one animation set. Our name mapping (`role_of`) still feeds the profile, so it stays.
- **Cost/risk:** medium. Needs a trial on 3 rigs (KayKit, Universal base, an Avaturn file) to check the feet and hands. If it holds, a large part of `dress_rig` and the animation-copy code in `modular_chars.gd` goes.
- **Recommendation:** switch after a short trial.

## 3. Texture sizes for downloads

- **Ours:** nothing. Known problem (`docs/features/scenes.md`, "Asset delivery"): library textures are 2-4K PNGs, a town's first visit is about 150 MB.
- **Candidates:**
  - **sharp** (Node, Apache-2.0, prebuilt for Windows and Linux x64, <https://github.com/lovell/sharp>): the bot shrinks each picture to 1024 px and saves WebP before uploading to `foundry3d-library/`. One dependency, about 10 lines in `library.js`.
  - Or no new dependency: the GM's Godot client already loads the images; `Image.resize` + `Image.save_webp_to_buffer` (built-in) could make the small copies.
- **What it fixes:** the 150 MB first visit (roughly 10x smaller), slow joins on weak connections, less disk use in `user://library`.
- **Cost/risk:** small. Downloaded file names change extension, so `asset_cache.gd` and the index need a mapping; keep the PNG for the GM's local copy.
- **Recommendation:** add. Prefer the Godot route if the owner wants no new bot dependency.

## 4. Who sent a socket message

- **Ours:** every message carries `from`, and the bot believes it (known gap: a modified client could pose as the DM). `docs/features/builder.md` says fixing it needs the bridge module to stamp the real sender.
- **Candidates:**
  - Foundry itself may already pass the sender's user id to `game.socket.on` handlers as a second argument (a community example declares handlers as `(message, userId)`). Not confirmed in Foundry's docs. Test: log the handler's second argument in the bot for one message. If it is there, the fix is a few lines in `bot.js` and no module script.
  - **socketlib** (Foundry module, widely used, <https://foundryvtt.com/packages/socketlib>) gives sender ids and "run as GM" calls. But our Godot client speaks raw Socket.IO, not socketlib's format, and it would make socketlib a required module. Licence: verify.
  - Not suitable: Foundry REST API modules that need a separate relay server (break the networking rule).
- **Recommendation:** run the one-message test. If Foundry passes the sender, use it.

## 5. Player wall collision

- **Ours:** `scene_view.gd` `slide_move` / `_can_stand` / `blocks_line`, plain code against wall segments in a spatial hash, plus ramps, doors and solid objects.
- **Candidate:** built-in `CharacterBody3D.move_and_slide` with Jolt physics (built into Godot since 4.4) and colliders made from the same wall segments.
- **Fit:** fine technically, but ours is tested, cheap, and shares its data with line of sight and the bot's ideas of position. Physics would need colliders for every wall piece, door leaf and object.
- **Recommendation:** keep unless players report getting stuck or walking through walls. Then this is the fix.

## 6. Docked panels

- **Ours:** `client/ui_panels.gd` (1129): docks on four sides, floating panels, four GM window slots, saved layout.
- **Candidate:** **Dockable Container** by gilzoide, CC0, Godot 4 on its main branch (<https://github.com/gilzoide/godot-dockable-container>, Asset Library 916). Used by Pixelorama. Tabs and resizable splits, layout saved as a Resource.
- **Fit:** partial. It does tabbed splits well, but not our floating panels, the hotbar row, or the "window 1 follows the tool" slot rule from `docs/ui-rules.md`. J7 is about to redo the panel layout anyway.
- **Recommendation:** not now. Worth a look when J7 is planned: if the J7 layout turns into "tabs in splits", this replaces most of `ui_panels.gd`.

## 7. Move/rotate gizmo

- **Ours:** none. Decision D7: ground drag plus a height handle, no full gizmo (job J5b).
- **Candidate:** **Gizmo3D** by chrisizeful, MIT, a port of the Godot editor's own move/rotate/scale gizmo as a runtime node; listings for Godot 4.3 to 4.6 (<https://github.com/chrisizeful/Gizmo3D>, Asset Library 3392). Can show only some handles. Compatibility renderer: verify.
- **Recommendation:** use it for J5b with only the up-arrow showing, instead of hand-drawing a handle. A full gizmo would need the owner to revisit D7.

## 8. Terrain

- **Ours:** `client/terrain.gd` (349), a small heightmap (≤512 samples a side) carried in the scene JSON.
- **Candidate:** **Terrain3D** (TokisanGames, MIT, <https://github.com/TokisanGames/Terrain3D>), GDExtension with Windows/Linux binaries, Godot 4.5+ for 1.1; Compatibility renderer supported since 1.0 with fixes in 1.0.2. Texture painting, holes, LOD, foliage.
- **Fit:** heavy for what we use. Its data lives in its own region files, so it would need converting to and from our JSON for players and the bot. Adds native binaries to every build.
- **Recommendation:** not now. Revisit if big outdoor maps or terrain painting become a goal.
- **Soft edges between textures (2026-12-23):** no addon fits, because Terrain3D and others blend by a weight per point of a height map, and our ground is areas with outlines (and walls have none at all). Taken over from them: blend by a noise pattern with a softness width instead of plain fading (<https://blog.innogames.com/?p=338>), and masks as in Unreal's landscape paint mode, target or protect (<https://dev.epicgames.com/documentation/en-us/unreal-engine/landscape-paint-mode-in-unreal-engine>).

## 9. Undo

- **Ours:** `dm_mode.gd` `_snapshot` / `undo_step`: whole-scene snapshots, 40 steps.
- **Candidate:** built-in `UndoRedo` (works at runtime). The snapshot approach can stay; UndoRedo adds named steps, history and merge modes.
- **Recommendation:** use it inside J6, which already asks for undo labels. Not a separate job.

## 10. Checked and kept

| System | Ours | Looked at | Why keep |
|---|---|---|---|
| Key rebinding | `input_actions.gd`, `settings.gd` (J1/J2, done) | Input Helper (Nathan Hoad; listed MIT, verify) | Already on Godot's InputMap; nothing to gain now |
| Socket.IO client | `foundry_link.gd` (291) | godot-socketio (msabaeian, MIT, "work in progress"), teamclouday/GodotSocketIO | Ours is small, works, and Foundry's login step is custom anyway |
| Asset download/cache | `asset_cache.gd` (557) | Godot `HTTPRequest` (already used) | The logic is project-specific (indexes, bot uploads) |
| Scene files | JSON | Godot `PackedScene` / `ResourceSaver` | The bot (Node) must read scenes; JSON is right |
| Dungeon/town generator | `dungeon_gen.gd` (1195) | Gaea (MIT; 2.0 "early development"), WFC solver | They make tile grids; ours writes our polygon rooms and doors |
| Polygon rooms, areas | `rooms.gd`, `areas.gd` | Godot `Geometry2D` (already used) | Already built on the built-in |
| Character customisation | `character_parts.gd`, `look_editor.gd`, `face_builder.gd` | No open Godot equivalent found | Project-specific; assets are already CC0 packs |
| VRM import | `auto_rig.gd` via GLTFDocument | godot-vrm (V-Sekai; MIT per listings, verify; maintained fork by AzPepoze) | Only needed for VRM materials and spring bones; low demand |
| UI theming | Godot `Theme` | none needed | Built-in |
| Tags for textures and objects | `asset_tags.gd`, `asset_browser.gd`, `tag_editor.gd` | Global Asset Manager (sn1ks0h, MIT) | Flat tags, no nesting or keywords, tied to its own editor scene |
| PDF reading | `sheet_import.js` | pdf.js (`pdfjs-dist`, Apache-2.0) | Already a library |
| Headless Foundry session | `bot.js` + Playwright (Apache-2.0) | Foundry REST/relay modules | Relay servers break the networking rule |

## Suggested order

1. Socket sender test (#4): tiny, closes a known gap if it works.
2. Texture shrinking (#3): small, fixes a known problem players feel.
3. Navigation pathfinding (#1): medium, fixes stuck enemies, adds stairs.
4. Retarget trial (#2): medium, could remove a lot of hand-made animation code.
5. Gizmo3D for J5b and UndoRedo for J6 (#7, #9): fold into those jobs.

Sources: Godot docs (retargeting, NavigationServer, UndoRedo); Godot Asset Library pages for Gizmo3D (3392), Dockable Container (916), Terrain3D (5572), Gaea (3272), godot-vrm (2031, 5222), Socket.IO (3398); GitHub: chrisizeful/Gizmo3D, gilzoide/godot-dockable-container, TokisanGames/Terrain3D, msabaeian/godot-socketio, lovell/sharp, V-Sekai/godot-vrm; foundryvtt.com/packages/socketlib; foundryvtt.wiki sockets page.

## Implementation briefs (owner approved picks 1-3, 2026-12-21)

For the implementing instance. These briefs only find and check; no code was changed. Verified on this machine: the Godot 4.8 binary in `Godot/` has every class and method named below (ClassDB check), and npm reports sharp's version and licence. Order: pick 3, then pick 2, then pick 1. Pick 1 shares `dm_mode.gd` and `bot.js` with the Gizmo3D work, so start it only after that work is committed.

### Pick 1: enemy pathfinding on Godot's navigation

- **Tool:** built-in `NavigationServer2D`, one navigation map per level (Godot 4.8, MIT, nothing to install). Checked in 4.8: `NavigationPolygon`, `NavigationMeshSourceGeometryData2D.add_traversable_outline` / `add_obstruction_outline`, `NavigationServer2D.bake_from_source_geometry_data`, `region_set_navigation_polygon`, `map_get_path`.
- **Files:** `client/pathfind.gd` (replace its insides, keep `find_path` / `free_near` names), `client/dm_mode.gd` `_order_move` and the attack order near line 2835, `rules-bot/bot.js` `cleanPath` and `runEnemyOrder` (from line 2015).
- **Steps:**
  1. Build the source geometry for one level from scene_view's data: room shapes and grounds (`shapes`, grid `floors`) as traversable outlines; room wall segments, line walls, grid walls and solid objects' boxes (`solid_of`) as obstruction outlines. Leave out door gaps and open doors. Treat closed doors as walls: the bot already refuses enemies through closed doors, and this keeps paths in step with that.
  2. `NavigationPolygon.agent_radius = 0.3` (the old `BODY`). Bake once per level when the scene or a door state changes, and cache by a scene version. Map `cell_size` 0.05.
  3. `map_get_path(map, start, goal, true)` returns free points. Keep a group's formation as today: offset the goal per enemy, then snap to the closest reachable point (`map_get_closest_point`).
  4. Players' squares: add each joined player as a small obstruction (circle of 8 points, r 0.4) before baking the order's copy, or skip them and let the bot stop short (simpler; today's code avoids them).
  5. Send the path as points with two decimals. In `bot.js`, replace the "neighbouring squares" check: each step at most 1.5 long, total length cut at the allowance (`moveSquares`; diagonal 1.41 rule becomes true length), and keep `MAX_ORDER_STEPS`. Turn the end point into the token position as today. `enemy-path` clients already walk point lists.
  6. Stairs/ramps (later): link levels with `NavigationServer2D.link_create` at each ramp's ends, or move to `NavigationServer3D` with meshes. Not needed for the first version.
- **Fixes:** enemies stuck in and around houses (no square centre fits through a 1 m doorway with 0.3 clearance from both jambs; kit walls aren't on square edges), and square-centre zig-zags.
- **Risks:** baking a large town takes a few hundred ms, so do it once and not per click. A too-large agent radius closes narrow doorways (test a generated house). Bot trigger zones run "per square": walk the free path and fire `zoneUpdate` for every square it enters. Old clients sending squares still pass the new check, since squares are points 1 apart.
- **Test:** a generated town, an enemy inside a house ordered outside and back; a cave; turn-based allowance cut; an attack order at a doorway.

### Pick 2: animations through RetargetModifier3D

- **Tool:** built-in `RetargetModifier3D` + `SkeletonProfileHumanoid` (Godot 4.8, MIT). Checked in 4.8: properties `profile`, `use_global_pose`, `enable` (position / rotation / scale flags), `copy_bone_skin_scale`. Docs: <https://docs.godotengine.org/en/4.5/tutorials/assets_pipeline/retargeting_3d_skeletons.html>.
- **Files:** `client/auto_rig.gd` (`dress_rig` line 236, `_retarget_animations` line ~1450 and its `_anim_libs` cache), `client/modular_chars.gd` (`_use_animations` line 836), `client/avatar.gd` (where the AnimationPlayer is driven), `AutoRig.role_of` (kept: it feeds the bone map).
- **Steps:**
  1. Make a `SkeletonProfileHumanoid` and a name map from each skeleton's bones to its profile bone names, from `role_of` (KayKit, Mixamo, Unreal, Blender, VRM names are already mapped there). Rename nothing in the files; map by a `BoneMap`, or build a per-skeleton `SkeletonProfile` copy whose bone names are that skeleton's own names.
  2. Per character: a hidden source skeleton (the KayKit Knight rig, or the pack's animation file's rig for modular bodies) carries the AnimationPlayer; add `RetargetModifier3D` as its child with the character's visible skeleton as the modifier's child. Enable rotation for all bones and position only for root and hips (today's rule).
  3. Remove the animation-library copy per hip ratio (`_retarget_animations`, `_anim_libs`) and the position-key dropping in `modular_chars._use_animations`; the modifier handles different rests.
  4. Keep `apply_shape`'s bone scales working: the docs say target poses after retargeting need a `SkeletonModifier3D` child on the target skeleton; move the shape scales there (or test that `copy_bone_skin_scale` off keeps them).
  5. Hand items (`_hold`) stay on the visible skeleton's hand bone.
- **Fixes:** stretched or sliding limbs from copied keys, the per-ratio cache, and lets any humanoid rig use either animation set.
- **Risks:** feet sliding or floating with very different leg lengths (try `use_global_pose` both ways); one extra hidden skeleton per character (cheap, but measure with 10 characters on a low-end PC); `leg_lift` may become unneeded. Auto-rigging unrigged meshes (weights) is not replaced: no fitting open tool.
- **Test:** KayKit classic, a Universal base with an outfit, an imported Avaturn GLB, an auto-rigged STL; Idle, walk, attack, death; body sliders.

### Pick 3: smaller textures for players' downloads

- **Tool:** **sharp 0.35.6** (Node, Apache-2.0, needs Node ≥ 20.9; prebuilt binaries for win32-x64 and linux-x64, which `npm ci --os=win32|linux --cpu=x64` in build.sh picks up). <https://github.com/lovell/sharp>. Add to `rules-bot/package.json` dependencies.
- **What the library holds:** 156 PNG (485 MB) and 10 JPG in `client/assets`; 529 .gltf (135 MB) referring to them by file name; 2 .glb (15 MB, pictures inside; leave them).
- **Files:** `rules-bot/library.js` only (`bytesFor`, and the stamp in `_ensure`), plus `package.json` / lock file.
- **Steps:**
  1. In `bytesFor(key)`: for .png / .jpg / .jpeg, `sharp(buf).resize({ width: 1024, height: 1024, fit: "inside", withoutEnlargement: true })` then the same format (`.png({ compressionLevel: 9, palette: false })` or `.jpeg({ quality: 85 })`). Keep the file name and format, so every .gltf and the clients' `textures.gd` read it unchanged. (WebP would be smaller still, but the .gltf files name `.png` files; switching means rewriting each .gltf's image `uri` and `mimeType`, which isn't worth it now.)
  2. `bytesFor` becomes async (sharp is async); `_ensure` already awaits around it.
  3. Add a version to the upload stamp for pictures (e.g. `stamp(file) + "|s1024"`), so files already uploaded at full size are sent again once, shrunk.
  4. Keep the GM's own library untouched (the GM client reads full-size files locally).
  5. Optional later: a "Texture size for players" setting (512 / 1024 / 2048) in config, passed in by `bot_runner.gd`.
- **Fixes:** the ~150 MB first visit to a town (known, `docs/features/scenes.md` "Asset delivery"); normal maps and 4K pictures shrink 4-16x.
- **Risks:** sharp's native binary must match the build's OS: check that a Windows build's `node_modules/@img/sharp-win32-x64` exists after `npm ci --os=win32`. If sharp fails to load, upload the original file and log once (never block a scene). Players see the GM's look at lower detail; 1024 suits the potato target.
- **Test:** generate a town, show it to a player client without the library, compare download size before and after; confirm textures and normal maps still look right; a second show re-uploads nothing.

## Stickers (checked 2026-12-22)

- **Godot's Decal node:** works in Compatibility since 4.8, but at most 8 decals per mesh surface and 64 per frame by default, and it projects along one axis, so a picture smears round a corner instead of wrapping. <https://godotengine.org/article/dev-snapshot-godot-4-8-dev-4/>, <https://github.com/godotengine/godot/pull/118070>
- **Godot-Compatibility-Decal-Node** (antzGames, MIT): projects through the depth picture, unshaded, no wrapping.
- **GodotProjectedDecals** (Miziziziz, MIT): unfinished. **KiriSplat** (MIT): Godot 3.2. **godot-scattershot:** doesn't cut to the surface.
- None fits, so `client/stickers.gd` cuts the picture out of the surface's own triangles.

## Several characters per player (checked 2026-12-23)

- One web search found portrait and dialogue plugins for Godot, none for switching between the members of a party. Foundry's own ownership and assigned character do the bookkeeping; switching reuses our Play as. `client/party_bar.gd` is only the portraits.

## Stalagmites and stalactites (checked 2026-12-23)

- **3TD Cave Pack** (OpenGameArt, CC0 by its listing): .dae models with their own textures, so they would not match the cave they stand in. The others found were paid or without a clear licence. <https://opengameart.org/content/3td-cave-pack-pro-v10>
- So `client/bumpy.gd stone()` grows them from the same noise as the cave walls (`FastNoiseLite`), skinned with the wall's texture.

## Darkness sources (checked 2026-12-23)

- **Convention:** Foundry's darkness sources block light and vision, their edge works like a wall, and tokens in them see nothing. <https://foundryvtt.com/article/lighting/>
- **Godot's FogVolume and volumetric fog:** Forward+ only, still so in 4.8; this game uses Compatibility. <https://docs.godotengine.org/en/4.8/tutorials/3d/volumetric_fog.html>
- A search found no openly licensed fog volume for Compatibility, and one would not know our walls or rules. So `client/dark_volume.gd` draws it with its own shader, reusing the mist's CC0 noise picture and Godot's shadows for the light.

## Looks of models whose files name no texture (checked 2026-12-23)

- **tinyblend** (MIT): reads the data blocks of a .blend, last tested with Blender 2.77. **Blender Asset Tracer** (its licence was not confirmed) does the same and lists linked files. Neither says what a material looks like, so following its nodes would be ours to write anyway, and the importer would need something installed. <https://libraries.io/pypi/tinyblend> <https://pypi.org/project/blender-asset-tracer>
- So `tools/blend_materials.py` reads only what the importer needs, with Python alone.

## Rain and snow (checked 2026-12-23)

- **Foundry** draws weather as a flat layer and leaves it out where the GM marks a region with "Suppress Weather"; FXMaster works alike. Here the roofs are known, so nothing has to be marked. <https://foundryvtt.com/api/v13/classes/foundry.data.regionBehaviors.SuppressWeatherRegionBehaviorType.html>
- **NIMBLUX Lite rain** (MIT, by gennai): works in Compatibility, without particle nodes. Its shaders for drops and splashes are reused in `client/scene_weather.gd` (licence text there). It knows no roofs and has no snow, so both are added. <https://github.com/kai777123/godot-4-free-rain-vfx>
- Sound: "Rain (loopable)" by Ylmir (CC0). Snowflake: Kenney's Particle Pack (CC0). <https://opengameart.org/content/rain-loopable> <https://opengameart.org/content/particle-pack-80-sprites>

## Player death screen (checked 2026-12-23)

- **Moving when unseen:** no ready openly licensed Godot piece was found. Godot's own `VisibleOnScreenNotifier3D` works from a box, sees through walls and answers a frame late, so `client/death_scene.gd` asks the camera's frustum and our own line of sight instead.
- **Reaper models:** ready-made ones exist ("Free Grimm Reaper" on 413games.itch.io, CC BY 4.0; others on Sketchfab behind a sign-in). Not downloaded. The game's CC0 KayKit skeletons with Quaternius' CC0 scythe match the other characters and bring the animations.

## Player HUD (checked 2026-12-23)

- **GoHUD** (Godot Asset Store): a kit of finished HUD parts; its licence and whether a player can move the parts were not confirmed. <https://store.godotengine.org/asset/withcenter/gohud/>
- **Comedot** (a whole game framework), **GodotX HealthBarX** (MIT, one bar), **Extra GUI Controls** (MIT, has a draggable node): none has pieces that a player moves, resizes and hides with the layout saved, nor content and look from outside. <https://github.com/InvadingOctopus/comedot> <https://godotengine.org/asset-library/asset/4809> <https://godotengine.org/asset-library/asset/1922>
- So `client/hud.gd` is ours, made of Godot's own controls. Pictures: the Horror Texture Pack (CC0) already in the library, tinted. Fonts: MathJax Fraktur and Typewriter (OFL).

## Dice log (checked 2026-12-23)

- **dice-roller** (bryanspms, MIT) and **Dice 3D** (CC0): physics dice in 3D. Neither lists a way to land on a result that is already known, and ours comes from Foundry; Dice 3D has only d6 and d20.
- **DiceEngine** and **Dice Syntax** (MIT): roll or read dice notation, no pictures. Foundry does the rolling.
- So `client/roll_log.gd` draws plain shapes with numbers, one shape per kind of die, which costs weak PCs nothing. The log itself is Foundry's chat.

## Chat, dice and roll tables (checked 2026-12-24)

- Used: Foundry's own chat messages, `Roll` and `RollTable.draw`, so everything also shows in Foundry's chat and its permissions count.
- Foundry modules **Dice Tray** and **Dice Calculator** add buttons to Foundry's own page only; their habits are kept (click rolls or adds, right click the other).
- Chat windows for Godot (several, MIT) are a text box and a line, without dice, whispers or Foundry; the log we have already does more.

## Trading (checked 2026-12-24)

- Item Piles (MIT) and Let's Trade 5e (licence not stated) are Foundry modules with windows in Foundry's browser, which players of this game never see. Their way of trading is used, not their code.
- Used: the parts of our own window for bodies and the module's rule `loot`.

## Handouts (checked 2026-12-24)

- Used: Foundry's journal, its permissions and its own reader of links and secrets (`TextEditor.enrichHTML`); Godot's `RichTextLabel` for the words.
- Browsers inside Godot (CEF and WebView add-ons) could show the pages as they are, but bring a whole browser to every player's PC. So `rules-bot/journal.js` turns the HTML into Godot's own markup.

## Flat pictures as characters (checked 2026-12-23)

- **3D Canvas** (Foundry module, by theripper93): shows tokens as 2D standups, with an option to always face the camera. Same idea as here; it draws inside Foundry's browser, so nothing to reuse. <https://github.com/theripper93/canvas3dcompendium/wiki/Tokens>
- **Godot's Sprite3D and billboard modes:** face the viewer, but don't lean back for the bird's eye or fall over. So `client/flat_figure.gd` turns one ordinary picture surface itself. <https://docs.godotengine.org/en/4.4/classes/class_spritebase3d.html>

## Grid at the build height (checked 2026-12-23)

- **Infinite Grid** (Hardpixel, MIT) and the grid shaders on godotshaders.com: an endless grid that follows the camera, with one line distance. Ours has to lie at the build height, show the floor squares' edges and the Segment size, and end softly, so `client/build_grid.gd` is one small shader of its own. <https://store.godotengine.org/asset/hardpixel/infinite-grid/>

## Moves without a skeleton (checked 2026-12-23)

- **TweenFX** (MIT) and **Anima**: ready-made tweens for a node's own position, turn and scale. Ours have to blend with walking, turn into a lean or a squeeze on flat pictures, never go below the ground, and be the same data for objects and pictures; so `client/whole_moves.gd` is a table of curves. <https://godotengine.org/asset-library/asset/1842>
- **FLX Tools**: squash and stretch for 2D nodes only. **JiggleBones**: needs bones.

## Skies and landscape on the horizon (checked 2026-12-23)

- Used: Godot's sky shaders and depth fog; ten "pure sky" panoramas by Poly Haven (CC0, <https://polyhaven.com/hdris>); "Seamless HD landscape in parts" by PWL (CC0, <https://opengameart.org/content/seamless-hd-landscape-in-parts>).
- Godot's **ParallaxBackground / Parallax2D** are for 2D scenes only.

## Creatures that wander, patrol and flee (checked 2026-12-23)

- Foundry modules **Patrol** (TheRipper93) and **mookAI**: move tokens on Foundry's own map with its walls, which our blank grid doesn't have. Their habits are kept: random or along a route, stopping in fights and when the GM takes hold of them.
- **Godot Steering AI Framework** (GDQuest, MIT): wander and flee as steering forces for bodies with physics; it knows no walls or navigation map, and every screen would have to agree on the result. So `rules-bot/behave.js` decides once for everybody, and `client/roam.gd` picks places with Godot's own `NavigationServer2D`. <https://github.com/GDQuest/godot-steering-ai-framework>

## Travel scenes (checked 2026-12-24)

- Godot endless-runner demos and chunk loaders (MIT, several): they move pieces of world past a standing player, for one player on one computer. Here everybody has to see the same, also who joins on the way, and camps, bodies and creatures have to stay in their places. So the party really walks (the ground has no end anyway) and `client/road.gd` makes the scenery from a seed.
- Foundry modules **Tile Scroll** and **Parallaxia**: flat pictures on Foundry's own map only.

## Pings and measuring (checked 2026-12-24)

- Convention: Foundry and Roll20 ping by holding the left button still and draw it in the user's colour, with an arrow at the edge of the screen; the ruler goes from click to click or by dragging. Copied, except that a player's left button picks targets here, so they middle click.
- Foundry modules **Pointer** and the like draw on Foundry's own map only. A line, a number and rings on the screen need no library in Godot.

## World clock (checked 2026-12-24)

- **SmallTime** (MIT, Foundry module): shows and steps Foundry's world time on Foundry's own screen, which our GM doesn't look at. Followed as convention: buttons to step the time, linking the light per scene, rise and set the GM can change. It works beside ours, as both use `game.time`.
- **Sky3D**, **Day & Night Cycle** (listed as MIT, Godot): their own skies made in shaders; ours are the scenes' pictures, which only have to fade.
- Curve editors: Godot's is part of its editor and can't be used in a game; Easing Curve and Cubic Bezier Controls are for the editor or for one easing. So `client/day_curve.gd` is our own.

## Groups for triggers (checked 2026-12-26)

- **Tagger** (Foundry module) puts names on tokens, tiles and walls, and **Monk's Active Tile Triggers** can filter by them. Both are set in Foundry's own windows, which our GM never opens, and they don't know our triggers. Only the idea is taken over: names, as many as you like. <https://github.com/Haxxer/FoundryVTT-Tagger>
- Godot's node groups live on one computer only. Doors that some can't open are Godot's own navigation layers (`pathfind.gd CLEAR`).

## 3D models as whole scenes (checked 2026-12-27)

- Convention: **Tabletop Simulator** gives an imported model a box unless a second collision mesh comes with it; **FRAME** and **Tabletop Club** take .glb with 1 unit = 1 m. Godot's importer has the name endings `-col`, `-colonly`, `-navmesh`, Unreal `UCX_`. Copied: .glb, metres, the names; the real shape counts without a second mesh.
- Reading files: Godot's GLTFDocument and FBXDocument, already used for characters. Rays: Godot's TriangleMesh. Bodies: Godot's physics server. Creatures' ways: Recast, which is in Godot (`NavigationMesh`), in tiles.
- Uploads: Foundry has no upload in parts, and tunnels such as Cloudflare's stop a request over 100 MB. So the bot stores parts of 16 MB (`rules-bot/models.js`).
