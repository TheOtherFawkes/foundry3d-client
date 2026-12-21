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

- **Ours:** nothing. Known problem (CLAUDE.md, asset delivery): library textures are 2-4K PNGs, a town's first visit is about 150 MB.
- **Candidates:**
  - **sharp** (Node, Apache-2.0, prebuilt for Windows and Linux x64, <https://github.com/lovell/sharp>): the bot shrinks each picture to 1024 px and saves WebP before uploading to `foundry3d-library/`. One dependency, about 10 lines in `library.js`.
  - Or no new dependency: the GM's Godot client already loads the images; `Image.resize` + `Image.save_webp_to_buffer` (built-in) could make the small copies.
- **What it fixes:** the 150 MB first visit (roughly 10x smaller), slow joins on weak connections, less disk use in `user://library`.
- **Cost/risk:** small. Downloaded file names change extension, so `asset_cache.gd` and the index need a mapping; keep the PNG for the GM's local copy.
- **Recommendation:** add. Prefer the Godot route if the owner wants no new bot dependency.

## 4. Who sent a socket message

- **Ours:** every message carries `from`, and the bot believes it (known gap: a modified client could pose as the DM). CLAUDE.md says fixing it needs the bridge module to stamp the real sender.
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
| PDF reading | `sheet_import.js` | pdf.js (`pdfjs-dist`, Apache-2.0) | Already a library |
| Headless Foundry session | `bot.js` + Playwright (Apache-2.0) | Foundry REST/relay modules | Relay servers break the networking rule |

## Suggested order

1. Socket sender test (#4): tiny, closes a known gap if it works.
2. Texture shrinking (#3): small, fixes a known problem players feel.
3. Navigation pathfinding (#1): medium, fixes stuck enemies, adds stairs.
4. Retarget trial (#2): medium, could remove a lot of hand-made animation code.
5. Gizmo3D for J5b and UndoRedo for J6 (#7, #9): fold into those jobs.

Sources: Godot docs (retargeting, NavigationServer, UndoRedo); Godot Asset Library pages for Gizmo3D (3392), Dockable Container (916), Terrain3D (5572), Gaea (3272), godot-vrm (2031, 5222), Socket.IO (3398); GitHub: chrisizeful/Gizmo3D, gilzoide/godot-dockable-container, TokisanGames/Terrain3D, msabaeian/godot-socketio, lovell/sharp, V-Sekai/godot-vrm; foundryvtt.com/packages/socketlib; foundryvtt.wiki sockets page.
