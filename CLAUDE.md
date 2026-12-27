# 3D Foundry Module: developer brief

This brief is for building the module. It assumes no other context: read it in full before writing any code. Anything marked **proposed** or listed under "Open questions" is not decided yet. Ask, don't assume.

The project lives in the owner's local folder, and Claude works on the files there.

A separate file, `scene-guide.md`, ships with the module so end users' Claude can build and debug scenes. When a decision here changes something users see, update that guide too, and keep this brief's personal working notes out of it.

## 1. What this is

A turn-based 3D game with a live human DM: the missing link between tabletop RPGs and modern videogames. Players see only a 3D game. Most rolls are automated through clicks; anything beyond that goes through a character sheet on a hotkey.

Foundry VTT runs in the background for rules, character data, macros and position sync. All maps, gameplay, triggers and scene building happen in the 3D game.

The module is shared with others. Foundry and the engine are not distributed with it. Only the person hosting Foundry needs a Foundry license.

## 2. Decisions

| Topic | Decision |
|---|---|
| Engine | Godot 4 (currently 4.8 stable; the Linux build is in `Godot/`), Compatibility renderer (OpenGL), for low-end PCs |
| First test system | Mörk Borg |
| Hardware target | Must run on a "potato". Players run only the 3D client, never Foundry. |
| Platforms | Everything (clients and rules bot) must work on both Windows and Linux. |
| Scene scale | Simple scenes; no sprawling multi-level complexes |
| Shared game state | Foundry, through the rules bot |
| Networking | No special setup: once a Foundry server works normally, the module connects to it with no extra ports, firewall rules or Foundry settings. Player traffic goes through Foundry's own address and port (its built-in socket messaging, relayed by a module), never a separate bot port. Installing the module is fine. |
| Player accounts | One Foundry user per player, pre-created by the DM in Foundry the normal way (Foundry allows one connection per user). Players pick theirs when joining. The login only identifies the player and their character and token; the rules bot does everything else. |
| Client connection | Godot logs into Foundry without a browser and talks over Foundry's own socket connection (Socket.IO), exchanging module messages with the rules bot. Accepted risk: Foundry's login step and message format can change between versions. |

## 3. Architecture

| Part | Where it runs | Role |
|---|---|---|
| Player client | Each player's PC (Godot) | The only thing players run. 3D view, movement, clicks, character sheet on a hotkey. |
| DM client | DM's PC (Godot) | Bird's-eye view for scene control, first person on demand; the inactive view shows in a resizable side window. GM mode, scene edit mode, scene builder, triggers, scripts. |
| Foundry server | Host | Rules (the game system's own automation), character data, macros, tokens on a blank grid for position sync, saved scene files. |
| Rules bot | Host, beside Foundry | A separate GM user logged into Foundry by a headless browser. Does everything for the players: places their tokens, moves them, makes every roll, runs macros, relays positions, tells clients which scene to load. |

The rules bot is a headless browser on the host, logged into Foundry as its GM user, with the module running inside that session. Clients and the bot exchange messages through Foundry's module socket channel. The bot has no server or port of its own.

### Why the rules bot carries everything

Game-system rolls and macros are JavaScript that only runs inside a full Foundry session, and that needs a browser, which is too heavy for low-end PCs. Players' clients only log in and exchange messages; the bot's session does the actual work.

## 4. Core flows

### Joining a game

1. Player pastes the Foundry server URL into the client.
2. The client shows Foundry's user list (the same list its login page shows). The player picks their pre-created user and enters its password, if it has one; the client logs into Foundry as that user without a browser.
3. The rules bot links that user to the character assigned to them in Foundry, else the one with the same name, and places a token with exactly that name in the sync scene, or reuses the existing one. Who has none makes one first (see "Players without a character"). All scripts and movement for that player go through that character and token only.

- Name matching ignores capitals, so "Mike" and "mike" are the same character.
- Disconnected characters stay where they stand in the 3D scene, marked "(disconnected)"; the GM can play them (Play as) or remove them (Delete), and they survive a restart of the GM's game. Reconnecting shows the user list again.

### One attack

1. Player clicks a target in 3D.
2. Rules bot calls the game system's attack roll.
3. Foundry rolls by the system's rules.
4. DM sees it and can override.
5. 3D client animates the result.

### Position sync

- Foundry holds a token for each character on a large blank grid: no art, walls, lights or textures.
- Each client records its own character's position and facing 10 times a second and sends that path to the rules bot 5 times a second (every 0.2 s). The bot passes the path straight on to all clients and writes the latest point to the matching token at most once a second.
- Once a second, the bot also sends every token's position to the clients; this adds and removes characters and corrects anyone who moved without a path.
- Other characters replay the recorded path (0.1 s per sample, after a 0.25 s buffer, sped up 1.5x if more than 6 samples are queued), so they move exactly as the player did, roughly 0.3–0.5 s behind.
- A player's own character moves instantly on their screen.
- Foundry stores 2D grid coordinates plus elevation; convert to and from Godot's 3D coordinates.
- Don't write per-frame movement into Foundry: each update is a database write.

### Scene delivery

- Scenes are saved on the host's PC and in Foundry's data folder, which the Foundry server serves for download at its URL.
- The rules bot tells every client which scene to load. Each client downloads the scene file and its textures and keeps a local copy.

## 5. Player modes

- **Free explore:** players move as they wish; triggers are active.
- **Turn-based:** movement and actions are locked until it is that character's turn. A trigger can start turn-based mode.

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

### Procedural generation

Pick the allowed textures and items, click the button, and the scene builds itself: interiors (buildings, caves) and exteriors (open areas with trees). Build it into Godot with standard techniques: room splitting and connection for buildings, noise-carved shapes for caves, even scatter for exteriors. donjon has no API; its CC0 rebuild, donjuan, can serve as reference.

## 7. Triggers

A zone placed by the DM. When a specific entity, or one of a chosen selection of entities, enters, an automated event fires: play a sound, start turn-based mode, or another action. Triggers live in the 3D scene, not in Foundry.

**Step 6 spec (owner, 2026-12-12; built in the tenth slice):**
- First actions: start turn order, play a sound, play an animation/effect, force an ability check, and more later. Checkpoints (auto-teleport) are part of this step.
- Simple If/Then script builder from menus (if X enters / condition, then actions), plus an option to type scripts by hand.

## 8. Character sheets

- Every sheet is shown in one standard layout inside the game, opened with a hotkey.
- **Sheet translator:** imports Foundry character data or PDFs, including PDFs from online character generators, into the standard layout. Scanned sheets are not supported.
- Fields (HP and so on) are guessed automatically; the user can reassign any field by hand.
- Each finished mapping is saved as a template. A new PDF whose structure exactly matches a saved template reuses its mapping; otherwise the closest template is the starting guess.
- Fillable PDFs have named form fields; generator PDFs have real text with positions. Both can be matched.

## 9. Hotkeys and scripts

- Built in-game by picking steps from menus, with no coding needed.
- A code editor is available for those who want it.
- Saved and run on Foundry as macros, through the rules bot.

## 10. Art and objects

- **Starter textures:** from free packs, credited. Bundled assets must allow redistribution; CC0 sources such as Poly Haven and ambientCG are preferred.
- **Getting more:** links only to sites with a public API, so the client downloads and imports directly with HTTP requests and Godot's runtime image loading. Otherwise, simple instructions for where to drop texture files by hand.
- **Texture tools:** apply by drag and drop or pick from a list; adjust orientation, scale, hue and more.
- **Object style:** furniture is low-poly shapes textured on each face (a table is about five boxes); Godot's built-in box and cylinder shapes work. Foliage and small clutter use crossed flat images. No single-face sprites for furniture: they break in the bird's-eye view.

## 11. Tooling

- Godot project files (scripts and scenes) are plain text and can be edited directly.
- A community Godot MCP server lets Claude run the project and read its errors: `claude mcp add godot -- npx @coding-solo/godot-mcp`.
- **The rules bot is not started by hand.** The GM game client starts it automatically on join (`client/bot_runner.gd`) and stops it when the game closes, so any code change (client or bot) takes effect on the next game start. Never tell the owner to restart the bot or the game, and don't add "restart the bot after updating" notes to docs. Running `node bot.js` / `npm start` with a `config.json` is for development only.

## 12. Working with the owner

- He is not a programmer and can't verify code himself. One agent writes and self-checks; a fresh, zero-context agent reviews for bugs.
- Keep builds minimal and step by step, against observed behaviour. Don't solve problems before they exist.
- An instance given a job number (J# from `docs/standards-audit.md`) builds that job only and never goes beyond it: no later job, not even part of one. Ideas for later jobs go in its report.
- Feedback and change requests are queued for the next build. Don't produce a new build until told to go, and never a whole build for one minor fix.
- **Always check for prebuilt tools first** (owner, 2026-12-21): before building any system from scratch, check Godot's built-in classes, the Godot Asset Library, npm and GitHub for an openly licensed tool that does it (MIT, Apache-2.0, BSD or CC0; Godot 4.8, Compatibility renderer, Windows + Linux, no extra ports). Propose it with its licence and link; build our own only when nothing fits, and say why. `docs/reuse-audit.md` lists what was already checked.

## 13. Suggested first build (proposed)

The smallest end-to-end slice:

1. One Godot client logs into Foundry by server URL and pre-created user.
2. Imports one Mörk Borg character.
3. Shows its token on a grid.
4. Moves it.
5. Makes one roll through Foundry.

Everything else comes after this works.

### Current build: second slice (built and working)

Folders: `client/` (Godot project), `rules-bot/` (Node + Playwright), `foundry-module/foundry3d/` (bridge module), `Godot/` (engine binary). The game works; don't change code without being asked.

- **Bridge module** (`foundry3d` v0.2.0, Foundry v13 minimum, v14 verified): only `module.json` with `"socket": true`, so Foundry relays the `module.foundry3d` socket event. No scripts. Published from github.com/TheOtherFawkes/foundry3d; `release.yml` (local copy) builds `module.zip` on each GitHub release.
- **Client** (`client/main.gd`, `client/foundry_link.gd`, built entirely in code; `main.tscn` is just a root node): URL screen, then Foundry's user list via the `getJoinData` socket call (Gamemaster users hidden, logged-in users marked). If no list arrives within 8 s, the player types their user name. Login is POST `/join`, then a logged-in Socket.IO socket. Protocol-sensitive spots are marked "FOUNDRY PROTOCOL". Waits 15 s for the bot's `joined` reply. HUD shows name, HP and the four abilities, with Test buttons for Strength, Agility, Presence and Toughness. WASD or arrows move at 4 squares/s; own position recorded 10 times a second and sent as a path (now every 0.2 s, see sixth slice), only if it changed.
- **Rules bot** (`bot.js`, `foundry.js`): Playwright Chromium with a persistent profile in `.browser-profile/`; handles both join-form styles (text box or dropdown). Requires a GM user, the module enabled, and warns if the system isn't `morkborg`. Turns on Foundry's `noCanvas` setting for its own browser to save CPU. Joins run one at a time; each player's messages are queued in order. Ability tests use the Mörk Borg system's own `game.exporter.test<Ability>` and read the total back from chat, falling back to `1d20+ability`. Relays each `move` path to all clients at once, writes only the final point to Foundry, and every second broadcasts joined players' token positions. A disconnect leaves the character in the scene (session flag `away`; its player is kept in the token flag `foundry3d.player`, so `restorePlayers` brings it back when the bot starts).
- **Messages** (all on `module.foundry3d`, tagged `to`/`from` with Foundry user ids or `"bot"`/`"all"`): client sends `join`, `move {x,z,path:[[x,z],...]}`, `roll {ability}`; bot sends `joined {character, position}`, `positions {players}`, `path {userId, points}`, `roll {ability,total,formula}`, `error {message}`.
- **Coordinates:** 1 Godot unit = 1 grid square; Godot (0,0) = centre of the sync scene (10000x10000, grid 100); Godot X/Z = Foundry x/y, using the token's centre. Elevation isn't used yet.
- **Config** (`rules-bot/config.json`, gitignored): `foundryUrl`, `botUser`, `botPassword`, plus optional `syncSceneName` (default "3D Sync Grid") and `showBrowser` (default false).

### Third slice: GM layer (built and working, but needs rework)

- **DM login:** the same client. Users with Foundry's Gamemaster role (role 4; Assistant GMs still play) show as "(DM)" in the user list. The bot answers their `join` with `joined {role:"dm", name}` and gives no character or token. The DM needs their own Gamemaster user besides the bot (one connection per user), so not the one they use in Foundry's browser at the same time.
- **Owner's verdict (2026-12-12):** the basic building works but is "janky and unusable". Keep it for now; improving the builder is queued as future work (ask the owner what feels worst before reworking it).
- **DM layer** (`client/dm_mode.gd`, created by `main.gd`; the floors and walls themselves are in `client/scene_view.gd`, shared with players): bird's-eye camera (WASD/arrows pan, wheel zoom), Tab toggles GM mode and scene edit mode. GM mode only views (players' tokens show as for players). Scene edit mode: tools Floor, Wall, Erase; left drag paints, right drag erases; a see-through preview shows where a piece goes. Floors fill grid squares (centred on whole Godot units); walls sit on grid edges, 2 squares high, so they snap by construction. No free transforms, ceilings, textures or items yet.
- **Scene files:** JSON `{"format":1,"floors":[[x,z],...],"walls":[[x,z,"x"|"z"],...]}`; axis "x" = wall runs along X. Saved by the bot with Foundry's FilePicker into `Data/worlds/<world>/foundry3d-scenes/<name>.json` (Foundry serves it at `<url>/worlds/<world>/foundry3d-scenes/<name>.json`, ready for scene delivery) and copied to `rules-bot/scenes/`. Names: letters, numbers, `-`, `_`; spaces become `-`.
- **New messages:** DM sends `scene-list`, `scene-save {name, scene}`, `scene-load {name}`; bot sends `scene-list {scenes}`, `scene-saved {name}`, `scene {name, scene}`. Bot rejects these from non-DMs.
- **Known gap (accepted for now):** the bot trusts the `from` id in messages, so a modified client could pose as the DM. Fixing it needs the bridge module to stamp the real sender.

### Fourth slice: scene delivery (built and working)

- DM picks a saved scene and presses "Show selected scene to players": `scene-show {name}`. The bot checks the file exists in Foundry, remembers it as the current scene in `rules-bot/current-scene.json` (`{name, path, version}`, survives restarts), sends `load-scene {name, path, version}` to all, and `scene-shown {name}` to the DM. Players who join later get `load-scene` right after `joined`.
- Players download `<foundry url>/<path>?v=<version>` with plain HTTP (Foundry serves its data folder; session cookie sent anyway) and keep a copy in Godot's `user://scenes/<server>/<name>.json`. The same version loads from the copy without downloading; if a download fails, the last copy of that scene is used. The DM ignores `load-scene` so it never overwrites their editing. Re-saving a scene doesn't update players until the DM presses Show again.
- **First person for players** (owner's request): players join straight into first person at eye height 0.85; A/D (or left/right) turn, W/S (or up/down) walk forward/back at 4 squares/s. Own body is hidden. Facing isn't synced to others yet. Basic on purpose; to be enhanced later.
- Not yet: walls don't block movement, no textures (so nothing besides the JSON to download).

### Fifth slice: walls, models, animations (roadmap step 1, built and working)

- **Wall collision** (`client/scene_view.gd` `slide_move`): the player's own movement stops at walls and slides along them. Body radius 0.25 squares; motion is split into steps of at most 0.1 so a slow frame can't pass through a wall; a body already inside a wall can move out but not deeper. Done in plain code against the wall list, no physics engine. Only players' own movement checks it; others replay already-checked paths. The DM camera ignores walls.
- **Models** (`client/models/`, credits in `client/models/CREDITS.md`): KayKit Adventurers (Knight, Barbarian, Mage, Rogue, Rogue_Hooded) in `characters/`, KayKit Skeletons (Minion, Warrior, Mage, Rogue) in `enemies/` for step 2. All CC0, low-poly, one small texture each, 75–95 built-in animations (attacks, hits, death too). Loaded with `load()` after the Godot editor imports them; if not imported, a plain cylinder shows instead.
- **Avatars** (`client/avatar.gd`): other players get a model picked by a hash of the lower-case character name (same on every client), scaled 0.45 (about 1 square tall), extra weapons hidden (one loadout per model). `set_motion(speed, backwards, delta)` blends Idle / Walking_A / Walking_Backwards; walk speed scales with how fast the replay moves them. Own body is still hidden (first person).
- **Facing sync:** path samples are now `[x, z, facing]` (radians, 0 = towards -Z); the bot passes the optional third number on. Turning on the spot also sends a path. If samples lack facing (older bot), avatars face the way they walk.

### Sixth slice: enemies, attacks, less lag (roadmap step 2, built and working)

- **Less lag:** clients send their path every 0.2 s; others replay it after a 0.25 s buffer (about 0.3–0.5 s behind). The bot relays paths at once but writes each player's token to Foundry at most once a second (`pendingMoves`, flushed by the 1 s tick; after a disconnect the last one is still written).
- **Enemy kinds** (`ENEMY_TYPES` in `rules-bot/bot.js`): skeleton-minion, -warrior, -rogue, -mage. Each becomes one Mörk Borg `creature` actor (folder "3D Enemies", flag `foundry3d.enemyType`), created with default stats the first time it's used; the DM changes stats by editing that actor in Foundry (affects enemies placed afterwards). The client maps kind id to model in `avatar.gd` `ENEMY_MODELS`.
- **Enemies** are unlinked tokens of those actors on the sync scene (own HP each), flags `foundry3d.{enemy, type, scene, rot}`. `scene` = the shown 3D scene's name when placed; only the shown scene's enemies are broadcast, and the bot refuses placing before a scene is shown. `positions` now also carries `enemies [{id,name,type,x,z,rot,hp,maxHp,dead}]` and `scene` (shown name); the bot also broadcasts right after any enemy change.
- **DM (GM mode, right panel, `dm_mode.gd`):** Select/drag (moves to the square under the mouse), Place (kind list), R turns 90°, Delete key, Duplicate (nearest free floor square), Generate N (random free floor squares, or around the view centre without floors; kind or random), Remove all (click twice), Set HP, attack log with Undo. Editing is allowed only while the DM's loaded scene is the shown one. Selected enemy has a ring. (What stands above creatures: see "Names and hit points of creatures".)
- **Attacks:** player left-clicks an enemy (screen-space box from feet to head). Client checks: alive, reach (melee 1.6 squares centre to centre, ranged 30), no wall on the line (`scene_view.gd` `blocks_line`), 1 s cooldown. Sends `attack {targetId, facing}`. The bot (`foundry.js` `attack`) follows the Mörk Borg system's automated attack: d20 + STR (melee) or PRE (ranged) vs DR 12; weapon's `fumbleOn`/`critOn` (default 1/20), crit doubles damage; weapon = equipped, else first weapon, else fists d2; damage minus the creature's armor die (parsed from its free-text `armor`, e.g. "-d2"). Applies damage, turns the enemy to face the attacker, posts the system's own attack card to chat (plain text if the template fails) with "X attacks Y" and HP left.
- **Results:** `attack-result {attackId, attackerId, attackerName, targetId, targetName, weapon, ranged, total, dr, hit, crit, fumble, damage, hpBefore, hp, maxHp, dead}` to all. Clients: attacker plays 1H_Melee_Attack_Chop / 1H_Ranged_Shoot, enemy plays Hit_A, Block (miss) or Death_A (stays down), floating "-N"/"CRIT -N"/"Miss". The attacker's HUD shows roll vs DR and outcome.
- **DM override:** `attack-undo {attackId}` gives back the HP that attack took (capped at max; later hits stay), notes it in chat, sends `attack-undone`. `enemy-hp {id,hp}` sets HP directly. Bot keeps the last 50 attacks.
- **Other new messages:** DM sends `enemy-types`, `enemy-place {enemies:[{type,x,z,rot}]}` (≤50), `enemy-move {id,x,z,rot}`, `enemy-delete {ids}` (no ids = all of the shown scene); bot answers `enemy-types {types:[{id,name}]}`. Player `joined.character.weapon {name, ranged}`.
- Not yet: enemies don't move or attack on their own, no player damage, enemies don't block movement.

### Seventh slice: effect animations (roadmap step 3, built and working)

- **`client/effects.gd`** (static helpers, everything procedural, no image files; light for potato PCs: CPUParticles3D with 10–28 particles, unshaded, no lights). On the Compatibility renderer, billboard particles not yet born draw as a dark disc, so looping effects use `preprocess = lifetime` and bursts `explosiveness = 1.0`.
- **Projectiles:** ranged attacks fly an arrow (default), bullet (weapon name has gun/pistol/musket/arquebus/handgonne/firearm/blunderbuss/rifle) or sling stone (name has "sling") at 18 squares/s with a slight arc (bullets straight). A miss flies past to one side. Own attacks launch from just below the camera; other players' after their 0.3 s shoot animation.
- **Timing:** `_on_attack_result` is a coroutine: the enemy's reaction (Hit_A / Block / Death_A, blood or dust burst, floating number) waits for the windup (0.3 s others, 0.05 s own) and, for ranged, the projectile's arrival. HP, facing and labels update at once. `en["pending"]` counts reactions in flight so a `positions` message can't start the death before the killing blow lands.
- **Scene effects** (`effects.gd` `SCENE_EFFECTS`: fire, smoke, waterfall, sparkles): scene files gain `"effects":[[x,z,kind,facing],...]`, one per square (placing replaces). Waterfall = 0.9×2 sheet with a scrolling water shader on the square's back edge (-Z before turning), pool and spray. Bot `cleanScene` keeps known kinds only (`SCENE_EFFECTS` in bot.js; keep both lists in step). Old scenes load unchanged.
- **DM edit mode:** Effect tool + kind list; one effect per click (no trail when dragging); R turns new effects 90° (and the one under the mouse, from its own facing); the preview shows a bar on the back edge. Right-drag with the Effect tool erases effects; the Erase tool takes an effect first, then a wall, then the floor.

### Eighth slice: turn-based mode (roadmap step 4, built and working)

- **Start/end:** the DM presses **T** (or the button under the scene list) to start or end it, **N** for next turn (also ends enemies' turns). Bot entry point `startTurnMode(scene, reason, tokenIds)` in `bot.js`, for triggers later (step 6). Ending = DM's T (the owner hasn't said otherwise).
- **Order:** a Foundry Combat on the sync scene with the characters the GM chose (see "Who is in the fight"). `combat.delete()` ends it (`endCombat()` would ask in a dialog). Players joining mid-fight are added to the order, enemies placed mid-fight are not. `beginTurn` skips dead enemies and characters the GM removed. A disconnected player's turn waits: the GM is told, and plays it (Play as) or presses Next turn. The bot counts the squares walked per turn (`countSteps`), so a rejoin or Play as goes on with what is left.
- **A player's turn:** the bot snapshots their actor (`toObject()` system + items), their token position (after writing pending moves) and the shown enemies' HP. Allowance = actor flag `foundry3d.moveSquares` if set, else `turnMoveSquares` in config.json (default 6; Mörk Borg has no speed stat). One attack per turn (bot-enforced). Moves, rolls and attacks from anyone else are refused (moves from the player whose turn just ended still count for 1.5 s, so their last steps aren't lost).
- **Client:** off-turn no walking (turning to look is fine), no attacks or Test rolls. On-turn a flat ring of radius = squares left follows the player and shrinks as they walk; at 0 it disappears and walking stops. Enter = end turn, Backspace = reset turn; both send the buffered path first and freeze movement until the bot answers.
- **Reset turn:** bot restores the actor snapshot (deletes items gained, recreates items used up, puts back names/data of the rest, then system data such as HP), restores HP of enemies changed during the turn, moves the token back, drops that turn's attacks from the DM's undo list, notes it in chat; sends `teleport {userId,x,z}` to all and `turn-reset {x,z}` to the player.
- **Messages:** DM `turn-start`, `turn-stop`, `turn-next`; player `turn-end`, `turn-reset`; bot `turn-state {active, turnId, round, current{kind:"player"|"enemy", userId|id, name}, order[names], allowance, attacked}` (to all on every change, and to each client on join).
- Not yet: enemies don't act on their own (the DM drags them on their turn), no player damage from enemies yet, so nothing for reset to restore there except HP changed by other means.

### Ninth slice: character sheet and hotbar (roadmap step 5, built, awaiting the owner's test)

- **Sheet:** `client/sheet.gd` (CanvasLayer). **C** opens/closes it (and asks the bot for a fresh copy), **Esc** closes. Standard Mörk Borg layout: left = name, class, HP (−1/+1), Omens (Spend), Powers (Wield), Silver (New day), abilities (Test), class text; right = weapons (Equip/Put away), armor (Wear/Take off), scrolls (Read = wield a power), feats (their roll label), equipment (Use; not containers).
- **Hotbar:** 10 slots at the bottom; drag any sheet button onto a slot (Godot `set_drag_forwarding`), drag between slots to swap, right-click clears; keys 1–0 press them. Saved per server and character at `user://hotbar/<server>/<name>.json`.
- **Bot:** `sheet-get` → `sheet {data}`; `sheet-action {action}` → runs `sheetAction` in Foundry, then sends the fresh `sheet` and `sheet-result {text}` (or `error`). Tests still go through the normal roll path. Off-turn in turn mode every sheet action is refused (client and bot).
- **Foundry side (`foundry.js`):** `sheetData` reads the actor; `sheetAction` kinds equip (one per type), use (misc/ammo only: quantity −1, delete at 1; containers refused because deleting one deletes its contents), power (system `wieldPower`), omen, new-day (system `rollOmens` + `rollPowersPerDay`), feat (system `useFeat` when it has a formula or macro, else a chat note), hp ±1. System functions come by dynamic `import()` of `systems/morkborg/module/...`. Dice So Nice is switched off during the call so its animation can't stall the headless page.
- The attack weapon is the equipped weapon, else the first one.

### Tenth slice: triggers, stacked effects, movable UI (roadmap step 6 + two owner asks, built, awaiting the owner's test)

- **Triggers:** DM edit mode Trigger tool paints a zone (squares) for the selected trigger; Checkpoint tool places named spots. Triggers panel: list/New/Delete, name, script TextEdit, "Add" template list + editable line + Add line (inserts after the cursor line, indents, IF gets its END), Check script (`logic-check` → `logic-checked {errors}`). Only the DM sees zones (orange/purple squares) and checkpoints (green discs).
- **Storage:** `scene-save` carries `logic {triggers:[{id,name,cells,script}], checkpoints:[{name,x,z}]}`; the bot keeps it in a JournalEntry flag `foundry3d.logic` (JSON text, ownership none, `flags.foundry3d.logicFor = scene`), not in the scene file players download. `scene` (load) returns it. Scripts with errors still save; the reply lists them and those triggers stay off. Not cheat-proof: module socket messages reach every client.
- **Script language:** `rules-bot/triggers.js` (header documents it): `WHEN player|enemy|anyone|"Name" ENTERS|LEAVES`, `ONCE`/`ONCE EACH`, `IF [NOT] passed|failed|turn-based|player|enemy|chance N|named "X"` / `ELSE` / `END`, actions `TURNS START|END`, `SOUND name|path.ogg`, `EFFECT kind [AT x z] [FOR s]` (fire smoke waterfall sparkles blood dust), `SHOOT arrow|bullet|stone FROM x z`, `TEST ability [DR n]`, `DAMAGE dice`, `HEAL dice`, `TELEPORT "checkpoint"`, `SAY "text"`, `WAIT s`, `STOP`.
- **Runtime (bot.js "Triggers"):** `setLogic` on scene-show/startup/re-save of the shown scene (re-save keeps sprung ONCE traps). `zoneUpdate` on every recorded step of a player's path, on DM enemy moves; joins, placements, teleports and turn resets update silently. Scripts run detached; one failing line is logged and skipped. TEST uses `F.triggerTest` (d20 + ability vs DR, own chat card); enemies can't TEST (neither IF passed nor failed). DAMAGE/HEAL via `F.triggerHp`. TELEPORT moves the token and sends `teleport` (client now handles its own); moves for 0.6 s after are ignored. Reset turn also undoes trap damage taken that turn (owner's reset spec), but a ONCE trap stays sprung.
- **Client messages:** `trigger-sound {sound}` (client/sounds.gd: built-in bell chime thud alarm whoosh click, plus loops fire wind drip water hum crowd; other names are files downloaded from Foundry). Built-ins are now recorded CC0 files in `client/sounds/` (`<name>.ogg`, `<name>_loop.ogg`; credits in `client/sounds/CREDITS.md`); no audio is made in code, `trigger-effect {kind,x,z,seconds}`, `trigger-shoot`, `trigger-hp {userId,id,x,z,amount,hp,maxHp}` (floating number), `trigger-say {text}` (big text, 5 s).
- **Stacked effects:** `scene_view.effects` keyed `x,z,kind`; same kind replaces, others stack. Effect tool right-drag removes the selected kind; Erase takes the last one placed.
- **Movable UI:** client/ui_panels.gd. Every panel has a ":: Title" grip (drag) and "–" (hide). F1 lists the current role's panels (tick to show), Show all / Hide all / Reset layout. Saved in `user://ui/layout.json`. Owners use `set_wanted` (e.g. DM enemy panel only in GM mode). Player HUD = Character, Messages, Keys panels + hotbar; DM = Scene, Turns, Keys, Enemies, Triggers.

### Eleventh slice: character editor (roadmap step 8, built, awaiting the owner's test)

- **Owner's goal (2026-12-12):** in the end every part of a character is editable by the player (features, clothes, weapons, everything), because the module will later serve D&D and Pf2e too. The look format and part library are built to grow to that; this slice is the first, small version.
- **Parts:** `client/character_parts.gd`. All KayKit models share one 41-bone skeleton (same order), so parts mix freely. Every .glb in `models/characters` and `models/enemies` is read at first use (`ResourceLoader.list_directory`, works in exports): skinned slots head/body/arms/legs found by mesh name endings, attached slots hat/back/right/left by the bone they hang on. Part id = `<model>/<slot or mesh>`; a part shared by two models gets both ids (the second is an alias, listed once). A new model on the same skeleton dropped in those folders adds its parts with no code. Build = Knight.glb (rig + animations) with its meshes removed and the chosen ones added (skin + `skeleton = ".."`, or under a BoneAttachment3D). Missing head/body falls back to the Knight's, so nobody is invisible.
- **Look format:** `{"v":1, "parts":{slot:id}, "tint":{slot:"rrggbb"}, "size":0.75–1.3, "width":0.8–1.25}`. Unknown ids are skipped. Add slots/keys later without breaking old looks. Stored as JSON text in actor flag `foundry3d.look`.
- **Editor:** `client/look_editor.gd`, **V** opens/closes (Esc too). Presets (the 9 models), per slot a part list + colour picker + reset, Size, Build, Random, Save, Cancel. While open: HUD hidden, no walking, camera in front of a preview of the player's character (drag to turn), preview refreshed ≤ 8×/s. Hands are looks only; attacks still use the sheet's weapon.
- **Bot:** `cleanLook`; on join it reads the look, sends `look {userId, look}` to all and `looks {list}` to the newcomer (and to DMs). `look-set {look}` saves (once per 2 s per player) and broadcasts. Players without a look get a preset picked from their name, as before.
- Known: the Build slider scales the whole model, so held items and hats stretch with it.
- **Feature editor (added same day, owner asked for real face/body editing, chose to keep the chunky low-poly style):** editor has tabs Parts, Face, Body.
  - Body: `SHAPES` in character_parts.gd (head, chest, hips, arms, hands, legs, feet). `apply_shape` sets bone pose scales with inverse scale on the child bone (hips/spine, chest/head, upperarm/hand, upperleg/foot); KayKit animations have no scale tracks, so the scales survive playback (checked). `leg_lift` raises the model for longer legs.
  - Face: `client/face_builder.gd` builds a head in code (deformed sphere skull, eyes, brows, nose, mouth, ears, hair, beard, horns, tusks), hung on the head bone when head part = `custom/head`. 18 sliders, 5 colours, style lists (`STYLES`). Choosing the custom face removes Helmet hats.
  - Look format adds `"shape":{key:number}` (only non-1 values) and `"face":{...}` (`FaceBuilder.clean` clamps everything). Bot `cleanLook` keeps short keys with numbers ±5 or short strings.

### Twelfth slice: textures and low-poly objects (roadmap step 9, built 2026-12-13, awaiting the owner's test)

- **Textures:** `client/textures.gd`. 21 built-in textures made in code at 256 px (FastNoiseLite seamless images; stone, bricks, flagstones, cobble, tiles, marble, plaster, rock, moss, planks, wood, bark, dirt, mud, grass, sand, leaves, straw, cloth, metal, water) plus 3 see-through plant pictures (`_grass`, `_flowers`, `_fern`). Same on every computer, nothing to download, ~40 ms each, made on first use. Custom textures: .png/.jpg/.webp in Foundry's data folder `foundry3d-textures/` (host drops them there or uses Foundry's file browser Upload); id `file:<name>`, downloaded over HTTP with the session cookie, shrunk to ≤1024 px. Bot `texture-list` (DM only) lists them (`listTextures` in foundry.js).
- **Spec:** `{"t": id, "s": squares per picture copy, "r": quarter turns, "c": tint rrggbb}`. Materials use triplanar UVs: world-space for floors and walls (neighbours join up), local for objects. A file texture fills in its materials when it arrives.
- **Objects:** `client/props.gd`, 31 kinds (table, chair, stool, bench, bed, chest, barrel, crate, bookshelf, cupboard, door, doorway, pillar, statue, altar, coffin, gravestone, well, fence, brazier, rug, rock, boulder, tree, pine, dead tree, bush, mushrooms, grass, flowers, fern) from boxes, 8-sided cylinders and few-faced spheres; plants are three crossed pictures. Each has a paintable look "a" and a fixed look "b". `solid` = half extents of the box that blocks walking (turned and scaled with the object; in `scene_view._wall_gap`).
- **Scene format (still format 1, old files load):** `"textures"` palette (≤64 looks), floor `[x,z,i]`, wall `[x,z,axis,i]`, `"props": [[kind,x,z,facing,size,i]]` (≤3000, free positions, i = -1 for the object's own look). Bot `cleanScene` keeps and checks them.
- **DM tools:** Paint (left drag paints the object, else the wall the mouse ray meets, else the floor; right click copies a look) and Object (click places, snapped to ¼ square; drag moves; right click removes; R turns 45°; Shift+wheel resizes 0.25–4). Erase takes an object before walls and floors. "Textures & objects" panel: texture list with pictures, size, turn, tint, "use it for new floors and walls", object list and size. The Triggers panel now shows only with the Trigger/Checkpoint tools, the Textures panel with Floor/Wall/Paint/Object (same corner).
- Not yet: hue shift (tint only), Poly Haven/ambientCG download browser, drag and drop from the list, ceilings, lights.

### Thirteenth slice: RTS-style enemy control (built 2026-12-13, awaiting the owner's test)

- Owner's report: "the enemy controller disappeared". It only showed in GM mode (Tab), which wasn't obvious. Now the Scene panel has **Build scene** / **Run game (enemies)** buttons and the Keys panel changes with the mode.
- Owner's ask: mimic a standard RTS: select, send somewhere, pick targets and commands from its sheet, primitive pathfinding that stops at the turn distance.
- **DM (Run game mode):** click selects (Shift adds), drag on the ground draws a selection box, right click the ground = move order (group keeps its formation, up to 3 squares spread), right click a player = go next to them and attack, Esc deselects, Delete removes the selection, dragging an enemy still just puts it somewhere (DM override, ignores turn distance). Enemy panel shows the selected creature's Mörk Borg stats (armour, attack, morale, special) and Attack... / Morale check / Deselect.
- **Bug found (owner, 2026-12-13):** the enemy panel sometimes "didn't appear" until a restart. Cause: with a text box or spin box focused, Godot used Tab to move keyboard focus, so the mode never switched. Fixed: dm_mode `_input` takes Tab before the UI (except in the trigger script editor). Reproduced and fix checked in a test. Second likely path: the F1 menu listed Enemies in Build mode, where ticking it can't show it (the panel is mode-bound); the menu now says where such panels show (`ui_panels.set_hint`).
- **Pathfinding:** `client/pathfind.gd`, A* on squares, 8 directions, no wall crossing (walls sit on edges), no corner cutting, solid objects block squares, players' squares avoided, unreachable goal = closest reachable square. Runs on the DM's client.
- **Bot:** `enemy-orders {orders:[{id, path:[[x,z]...], attack?: userId}]}` checks the path is neighbouring squares, in turn-based mode only the current enemy acts and its path is cut at its allowance (actor flag foundry3d.moveSquares or turnMoveSquares; diagonal = 1.41), broadcasts `enemy-path` (clients walk it), moves the token, runs triggers per square, then attacks if the player's square touches its own. `enemy-sheet`, `enemy-morale` (2d6 vs morale, whispered to GMs). Replies `orders-done {notes}`.
- **Enemy attack (Mörk Borg):** the player defends d20+Agility vs DR 12 (+ armour tier's defence modifier); fail = creature attack die from its "attack" text (default d4) minus the armour die; 1 doubles damage, 20 always defends. `enemy-attack-result` to all; the DM's attack list can undo it (HP back, sheet refreshed).

### Fourteenth slice: macros and sheet import (roadmap steps 10 + 11, built 2026-12-13, awaiting the owner's test)

- **Macros (M):** `client/macro_editor.gd` edits them; `rules-bot/macros.js` parses and runs them; stored on the actor as JSON in flag `foundry3d.macros` (max 40, 24 000 characters together, 4000 each). Language, one statement per line: `ROLL name dice` (`d6`, `{count}d6+2`, `d20+presence`), `TEST name ability [DR n]` (gives passed/failed, plus `name_roll`), `PICK name from 1-3 "a" 4-6 "b"`, `SET name "text {var}"`, `IF a <= 3 AND b passed` / `ELSE` / `END` (NOT, OR too), `SAY "text {var}"`, `#` notes. Only the SAY lines show (chat card, rolls folded under "Rolls", and the player's roll text). Owner's spec example (summon spell) is the built-in Example. Drag "Drag to hotbar" onto a slot (action kind `macro`). Bot: `macro-list`, `macro-check`, `macro-save` (1/s), `macro-run` (1/s, turn-locked). Limits: 60 rolls, 50 dice per term, 300 characters per value, 2000 characters of SAY.
- **Sheet import:** "Import sheet..." on the character sheet (C). `client/sheet_import.gd` sends the file in 40 KB base64 pieces (Godot clients read at most 64 KB per message, and every client sees each piece), paced by `foundry_link.outbound_buffered()`. `rules-bot/sheet_import.js` reads: fillable PDFs by form field meaning (official MB sheet: name, class, hp_current/max, weapon_1/2, armor_name, armor_d2/4/6, equipment_1..15, powers_1..4, omens, silver, abilities, misery_1..6); flat PDFs from their text, column-aware, English + Swedish labels (Scvmbirther, the owner's samples); Foundry actor JSON exports; Alchemy RPG JSON exports. PDFs are read in a worker thread with a 15 s limit (pdfjs-dist, installed by `npm install`). The player reviews every field (guessed ones marked ?) and presses Apply. Bot: `import-chunk` → `import-preview`; `import-apply` (snapshot, then `importApply` in foundry.js: compendium items by name when they exist, new items made before old ones are removed, name never changed); `import-undo` works for 2 minutes and not across turn-based mode. Foundry-file items keep only checked fields (count, equipped, dice, tier), never the file's HTML or picture URLs. D&D-looking sheets get a warning (only Mörk Borg is mapped).
- **Fixes from review:** macro values capped (exponential SET), notes `#` allowed inside quotes, dice for attacks limited to plain dice, typing in a text box no longer piles up movement points.
- **Open for the owner:** import lets players set their own stats outside turn-based mode (no DM approval step).

### Fifteenth slice: scene builder rework (roadmap step 7, built 2026-12-13, awaiting the owner's test)

- **Shape rooms:** `client/rooms.gd` (static geometry). Rooms are polygons (rectangle, circle of 28 sides, free polygon up to 64 points, snapped to 0.01) drawn in order; "Cut" rooms subtract. `Rooms.merge` unions overlapping or touching rooms with `Geometry2D` into shapes `{outer, holes}`; walls run only along the merged outline (`wall_segments`), so internal walls vanish. Islands inside holes survive; self-intersecting or tiny shapes are refused. `triangulate` bridges holes, checks the area, and falls back to a grid-cell method.
- **Other builder parts** (`client/dm_builder.gd`, tools row 3: Room, Line wall, Door, Roof, Select; panel "Rooms & sky"): straight line walls (snap; Shift free), doorways cut into room or line walls (1 m, follow moved walls, pruned when their wall goes), roofs (per room, or grid squares with the brush; hidden for the DM in edit mode), skies (dark/day/dusk/night/overcast `ProceduralSkyMaterial`, or a Foundry texture picture as panorama; also sets ambient and sun). Select: rooms, single edges of a room, line walls, wall ends, objects; Shift adds, box select, drag moves, R turns, Delete, Ctrl+G locks into a group (picking one picks all), Ctrl+Shift+G unlocks. Height (0.5–8) and bump (amount, size) apply to new walls and to the selection.
- **Bumpy surfaces:** `client/bumpy.gd`. `FastNoiseLite` seeded from scene data, so every client builds identical bumps. Walls bulge only away from the floor (free-standing line walls thicken both ways); corner normals are blended to avoid seams; floors get a flat under-floor so cracks never show. Mesh sizes are capped (wall grid 160×32, surface 30 000 points). The same code makes generated plants: objects `tree_gen` and `bush_gen` (seeded per object). Object tool "Scatter" places random objects of the chosen kind, avoiding walls.
- **Brush size** (1–9 squares) for floor, erase, trigger and roof painting.
- **Collision and paths:** room wall segments sit in a spatial hash (2 m cells) used by `slide_move`, `blocks_line`, `wall_clearance`; `pathfind.gd` treats room floors as walkable. Outdoors (no grid floors) is open land except cut rooms and holes.
- **Scene JSON keys added:** `rooms` [{p, cut, roof, f, w, r, h, b:[amt,size], g}], `lines` [{a, b, h, w, bump, g}], `doors`, `roofs` (grid), `sky` {k, file?}; props gain group and seed ([kind,x,z,rot,size,tex,g,seed]; seed -1 = from position). Bot `cleanScene` whitelists all of it.
- **Fixed from review:** stale selection after delete/load, islands in holes, hole bridging, adjacent rooms merging, rebuild once per frame, mesh caps, bump direction, snapping, open land outdoors, doors following walls, spatial hash, self-intersection, sky reset on New.
- **Builder update 2:** see the seventeenth slice.

### Sixteenth slice: docked UI (owner ask, built 2026-12-13, awaiting the owner's test)

- `client/ui_panels.gd` now docks panels: opaque docks left and right (always), top and bottom (F1 switches; off by default). Registered panels are reparented into a dock's VBox/HBox (in a CanvasLayer at layer 0, under the game's windows) or float in their owner's parent. Defaults: player Character + Keys left, Messages right; DM Scene, Turns, Keys left, Enemies, Rooms & sky, Textures & objects, Triggers right; hotbar floats. Row panels (hotbar) go only top, bottom or floating; the sheet and character editor never dock.
- Drag: the panel lifts only after the mouse moves 5 px (a click changes nothing); drop on a dock or within 60 px of an edge docks it at the drop spot (order saved per dock), elsewhere it floats. Docked panels still follow their owner's visibility (`_shown` of the original parent: the HUD, the DM's CanvasLayer).
- A window Theme makes every PanelContainer opaque. Layout file `user://ui/layout.json` is now `{v:2, panels:{id:{dock,x,y,hidden}}, order:{dock:[ids]}, top, bottom}`; v1 files keep only "hidden"; bad values are ignored.
- Fresh review found 6 problems (click undocked a lone panel, same-frame click, panel left invisible after undocking, hotbar in a side dock, bad layout values, drag stuck after releasing outside the window); all fixed.

### Seventeenth slice: builder update 2 (owner asks, built 2026-12-13, awaiting the owner's test)

- **Wall pieces** (DM tool "Wall piece"): click edges of rooms or line walls (Shift adds) to set a type: wall, none (removed), window (sill 0–0.9, lintel 1.9+, sees through), glass and force (transparent, block), phantom (seen, walk-through), invisible (blocks, no mesh); and a texture per face (Front, Back, Top, Bottom, Start, End; Paint tool paints the clicked face, Ctrl paints the whole room/line). Scene JSON `pieces` [{a, b, t, f:[6 palette indices], y}]; a piece covers a whole edge. Pieces whose wall moved away are pruned with doors.
- **Doors:** `doors` entries `[x, z]` (doorway) or `[x, z, kind 0 gap|1 door|2 hidden, locked 0/1, "name", level]`. Real doors sit fully on one edge, moved clear of corners (`_door_spot`). Leaf on a hinge (tween), collision while shut; hidden doors use the wall's material and show no "E" hint. Door key everywhere = `"x,z,level"` (two decimals). Bot holds open state (`door-use`, `door-state`, `door-states`); players must stand within 2.5 of the door on its level; locked refuses players ("door-locked"), not the DM.
- **Levels and height:** rooms, lines, doors, pieces, props (index 8), checkpoints carry `y` (0–40, step 0.05). DM "Level (height)" + "Hide higher". `ramps` [{a, b, w, y0, y1, k: ramp|stairs, s}] (tool "Ramp/stairs"; the upper room needs an opening at the top). `ground_at`, collision, sight, pathfinding and props are level-aware; step up 0.45, fall 7/s. Player path points are [x, z, yaw, y]; Foundry token elevation = y × grid distance. Enemies keep the level the DM put them on (a level change snaps them there).
- **World-changing scripts** (`rules-bot/triggers.js`, runtime in bot.js): `WHEN player USES` (E inside the zone; the trigger's name is the hint; bot message `use-spots` {names, spots:[[x,z,nameIndex]]}, max 2000 spots; per-player 0.7 s cooldown, one run at a time per trigger). Actions OPEN/CLOSE/TOGGLE/LOCK/UNLOCK "Door" (by door name; script lock changes last until the scene is re-shown or re-saved), SPAWN type [COUNT n] [AT x z] [LEVEL y] (short names like `warrior`; max 200 per shown scene), PLACE object [AT x z] [LEVEL y] [SIZE s] (runtime objects, messages `world-props`/`world-prop`, max 300, not saved, players only), GIVE "Item" [COUNT n] (`foundry.js giveItem`: world item, then any Item compendium, else a plain item; stacks quantities). Conditions IF open/locked "Door". Checkpoints keep the level they were placed on.
- `bot.js PROP_KINDS` mirrors `client/props.gd` KINDS: keep them in step when adding objects.
- Fresh review found 15 problems (USES fired on leaving, stacked doors shared keys, use-spots over 64 KB, no server throttle, corner doors not blocking, hidden-door hint, door-use from afar, enemy levels, falling not sent, teleport levels, lintel on old doorways, lock re-save, orphan pieces, marks/picks on hidden levels, small robustness items); all fixed.
- Limits: world objects are not shown to the DM (the DM edits their own copy); USES zones are 2D (usable from any level above them).

### Eighteenth slice: Foundry content browser (owner ask, built 2026-12-13, awaiting the owner's test)

- DM panel "Foundry content" (`client/dm_content.gd`, Run mode, right dock): Items / Creatures tabs, name search, source (All, World, Compendiums), up to 150 results (trimmed to stay under 50 KB).
- **Creatures:** pick one plus a 3D model (`avatar.gd MODEL_CHOICES`: 4 skeletons, 5 adventurers), press Place, click the map (Esc stops). Compendium creatures are imported once into the world folder "3D Enemies" (`flags.foundry3d.sourceId`, via `fromCompendium`); tokens get type `"actor:<id>"` and `flags.foundry3d.model`; positions carry `model`. Only actors with numeric `system.hp.max` (Mörk Borg: creature, follower) can be enemies. Duplicate keeps kind and model.
- **Items:** Give (count, to a joined player), "Lay in the scene" (looks like a small chest, crate, barrel...; players press E within 2 squares to take it; stored as `flags.foundry3d.loot` on the scene's GM-only trigger journal; max 200, names 40), "Pick up a laid item" (DM removes one), "New item" (world Item in folder "3D Items", type from the system's `Item.TYPES`).
- Messages: `content-list`, `item-create` → `content-created`, `item-give` → `content-result`, `loot-place`, `loot-remove`, `loot-take`, broadcast `loot` {items}; `enemy-place` entries may carry `ref` {src: "world" | compendium collection, id} and `model`. All DM-only except `loot-take` (turn rules apply; a reset turn puts picked-up loot back).
- **Swappable backend:** the bot touches Foundry content only through `foundry.js` listContent, contentEnemy, createItem, giveItem, saveLoot/loadLoot (plus enemyPlace); a no-Foundry mode replaces these.
- The DM sees laid items only while editing the shown scene; script objects and laid items are never saved into scene files nor picked by the builder.
- Fresh review found 11 problems (loot duplication on slow Foundry, malformed loot crashing the hint, reset-turn losing loot, DM view showing loot in the wrong scene, HP-less actors as enemies, message size, import races, stale player list, panel status on errors); fixed. Known gap (as before): the bot trusts the message's `from`, and replies to the DM are readable by a modified client.

### Exports (2026-12-13)

- `client/export_presets.cfg`: presets "Windows" and "Linux", x86_64, pck embedded, `modify_resources=false` (no rcedit needed). Export from the command line: `godot --headless --export-release "Windows" ../build/windows/Foundry3D.exe` (needs 4.8 export templates). Exported pack tested: part library (`list_directory`) and custom heads work. The Windows exe is not tested on Windows yet. `PLAYER-HOWTO.md` is the friend's guide.

### Launch screen (owner ask, built 2026-12-13, awaiting the owner's test)

- First screen: Join as GM / Join as Player, then the URL. Players see only non-Gamemaster users. GM: `main.gd` `_show_gm_login` picks the bot user (remembered, else name containing "bot") and the owner's GM user from Foundry's Gamemaster users; names + passwords per server in `user://launch.cfg`. Nothing joins before the button (see "Bot and GM join apart").
- `client/bot_runner.gd` starts the bot: finds `rules-bot/` (next to the exe, one up, or beside `client/` in the editor) and Node (`node/` folder next to the exe or in rules-bot, else PATH); first run does `npm install` + `playwright install chromium`; runs `node bot.js` via `OS.execute_with_pipe` (non-blocking), logs to `user://rules-bot.log`, treats "Logged into world" as ready, then logs the GM in. Bot user already active = skip the launch.
- `bot.js`: `FOUNDRY3D_URL/BOT_USER/BOT_PASSWORD` env vars override config.json (now optional); `FOUNDRY3D_CHILD` makes it exit when its stdin pipe closes (game closed or crashed).
- Builds ship `rules-bot/` with platform `node_modules` (`npm ci --os=win32|linux --cpu=x64`) and portable Node 26 LTS in `node/` (`node/node.exe` on Windows, `node/bin/node` on Linux) next to the exe, so the GM installs nothing. Chromium: `playwright install chromium` runs (non-fatal) before every bot start; downloads once per computer.

### Nineteenth slice: auto-rigging imported models (owner ask, built 2026-12-13, awaiting the owner's test)

- **Goal (owner):** players bring their own humanoid models (owner sources .glb from Avaturn; HeroForge has no usable export) and they use the KayKit animations. Predictable poses (T/A) are an accepted requirement.
- `client/auto_rig.gd` (plain GDScript, runs in a Thread): load GLB/GLTF/VRM (GLTFDocument, from a buffer), FBX (FBXDocument), OBJ+MTL and STL (own parsers); skinned meshes are CPU-skinned into their rest pose. Prepare: up axis (auto = Z if clearly taller), scale to KayKit height (Knight body top, 2.31), base cut (`_guess_base`: bottom layers much deeper than knee level), vertex-clustering simplification over 40k triangles (UV seams kept), facing (feet stick out ahead of the shins), textures to 512 px.
- **Landmarks** from a 256-row front silhouette: crotch (centre column), leg x (runs at knee height), arms traced from the hand tips in until the run gets body-tall (`ROWS*0.17`, so sleeves don't stop it), arm line fitted through the thin part. The same code runs once on the KayKit Knight (`kaykit()`), and every KayKit joint is moved to the matching place: vertical piecewise map through ground/crotch/shoulder/top, legs scaled by leg spacing, arm chain rotated onto the model's arm line with elbow/wrist fractions blended from KayKit's chibi values to human ones by arm length. Bone orientations stay KayKit's (only the arm chain turns), so the animations' rotations fit.
- **Weights:** nearest bone segment divided by that bone's thickness, side-restricted, blended with neighbouring bones (`BLEND`); arms own everything past the armpit plane near the arm line (wider at the shoulder for sleeves, wide at the hand for fingers), with a blend band at the armpit; big heads never go to the arms.
- **Output:** a GLB (skeleton with KayKit bone names + one skinned mesh). glTF renames `upperarm.l` to `upperarm_l` and turns unweighted bones into nodes; `load_rigged` maps both back. A hand-rigged GLB with KayKit bone names also loads. `dress_rig` puts it on a Knight rig instance: rests from the file, mesh + named-bind skin, and a copy of the animation library without position keys except root and hips (hips scaled to the new hip height), cached per ratio.
- `client/custom_models.gd`: id = first 16 hex of the GLB's SHA-256; cache `user://models/<id>.glb`; download from `<foundry>/foundry3d-models/<id>.glb` (checked against the id); `model-chunk` upload (30 KB pieces, paced) before `look-set`; avatars in group `avatars` rebuild when a model arrives (`refresh_model`).
- Look format adds `"model": "<id>"` (character_parts `clean`, bot `cleanLook`); with it, head/body/arms/legs parts are skipped, hat/back/hand items stay, tint.body tints the model. Character editor: Import 3D model..., Redo with Up/Turn/Base choices, Use parts; files can be dropped on the window.
- Bot: `model-chunk` → hash check → `foundry.js saveModel` (FilePicker upload to `foundry3d-models/`, shared by all worlds; glb is an allowed Foundry upload type) → `model-saved {id}`. (No size limit any more, see "3D models as whole scenes".)
- Tested in the cloud: KayKit Knight re-rigged (near identical to the original), Z-up STL with a base, a 1.1M-triangle STL (6 s), OBJ, VRM 1.0 sample (realistic proportions), all in the exported Linux build too. Not tested: real Avaturn and FBX files, Windows, the live upload through Foundry.
- Gotcha: keeping the built scene alive after export crashed exported (release) builds on the next import; `rig_file` frees it.

Not built yet: first-person DM view and side window, more clothes and weapons beyond the KayKit sets.

### Twentieth slice: clearer builder UI and orbit camera (owner ask, built 2026-12-14, awaiting the owner's test)

- `dm_mode.gd` Scene panel: modes renamed **Build mode / Play mode** (was Build scene / Run game (enemies)); tools in grouped rows from `TOOL_GROUPS` (Draw the map: Room, Wall (= old Line wall), Door, Stairs, Roof, Floor squares; Decorate: Paint, Object, Effect; Change: Select & move, Wall style (= Wall piece), Eraser; Game logic: Trigger zone, Checkpoint), each with a tooltip. Tool rows hide in Play mode; the effect list and Brush size show only with their tools. Default tool is Room. Internal tool ids unchanged.
- Removed: the grid **Wall** tool (Line wall replaces it; old grid walls still load and the Eraser removes them), the mode heading label (duplicated the mode buttons), both **Refresh** buttons (scene and texture lists now reload on entering Build mode; the picked scene stays picked).
- `dm_builder.gd` panel "Rooms & sky" renamed **Tool options**, in sections LEVEL / NEW ROOM (Room tool only) / WALLS (Room, Wall, Select) / Group-Ungroup-Delete (Select only) / VIEW; labels renamed (Build at height, Hide what's above, Add room / Cut a hole, Roughness, Lumps, Door type, Rises by, wall type "Removed" -> "Opening (no wall)"), tooltips on all.
- Camera orbits the focus: `cam_yaw`, `cam_pitch` (0.15-1.55 rad, default 1.28 = old view). Middle drag in any mode, right drag in Play mode (`_orbit_input`; a right click under 5 px still orders, now on release via `_gm_right_click`). WASD moves relative to the camera's facing; Shift = 3x speed.

### Twenty-first slice: dungeon generator, spawn point, exact rejoin (owner ask, built 2026-12-14, awaiting the owner's test)

- `client/dungeon_gen.gd` (static, seeded): rectangles grown from a start room; hallway rect + room per step, or rooms side by side when hallway length is 0. Touching rects merge (rooms.gd), so every shared edge gets a line wall: linked pairs get a door/doorway in it (hallway mouths stay open unless the door roll hits), unlinked contacts a solid wall; corner-only contacts are refused. Round rooms: circles, hallways reach into them, no doors. Levels: gap = height + 0.5; stairs in each lower level's first room (no roof) climb to the edge of the next level's first room, which gets a doorway there; the stair well is blocked for the upper level. Clutter by theme from props.gd kinds. Writes `spawn`. PARAMS/PRESETS/THEMES at the top.
- `client/dm_generator.gd`: panel "Dungeon generator" (id dm.gen, opened by "Generate dungeon..." in Build mode), sliders, textures (built-in + host files), clutter style, roofs, layout number (seed), Generate replaces the edited scene (keeps sky and triggers), Undo. Own presets in `user://generator_presets.json`.
- Spawn point: scene JSON `spawn` [x, z, level] (bot `cleanScene` keeps it); DM tool "Spawn point" (blue mark). Showing a different scene teleports all joined players to its spawn.
- Rejoin: bot `moveToken` with `scene` also writes token flag `foundry3d.spot` {x, z, y, scene} = the client's exact last position (client checks walls every step). Join start = spot (same shown scene) > actor flag `foundry3d.checkpoint` (last checkpoint reached: walked within 1 square or TELEPORTed) > scene spawn > token position. The bot sends `fallbacks`; the client (`main.gd _check_start`, `scene_view.can_stand`) uses the first that is on a floor and clear of walls once the scene has loaded.

### Twenty-second slice: light, vision, sound, scripted movement, LLM.md (owner ask, built 2026-12-14, awaiting the owner's test)

- Scene JSON adds `lighting` {on, amb}, `lights` [{x,z,y,b,d,c,neg,on}], `sounds` [{x,z,y,s,r,v,on}], prop name at index 9, piece `lb`/`sb` (light/sound blocked). Full format in `LLM.md` (kept for AIs; update it with any format change).
- `client/scene_fx.gd` (child of SceneView): OmniLights (negative = darkness), AudioStreamPlayer3D loops (`sounds.gd` LOOPS/fetch_loop), DM marks, grey post shader for darkvision/amp, ambient by `amb`; `light_at(p)` 0-2 uses `scene_view.light_blocked` (LIGHT_PASS/SOUND_PASS by wall type, piece overrides). Quality 0-2 caps lights on/shadows (`user://launch.cfg` [graphics], F2). Carried lights from token `light` (`lt` in positions).
- Vision: foundry.js `visionOf`/`lightOf`/`tokenVision` read token sight + detection modes (system-agnostic; Mörk Borg sets only sight on/off). Clients send `light` {a, b, los, dist} with attacks/rolls/enemy orders; bot `lightInfo` + `LIGHT_RULES` (config `lightRules`) -> drMod; Foundry hook `foundry3d.lightCheck(kind, info)` may change it; stored as chat flag `foundry3d.light`.
- DM: Light/Sound tools + `client/dm_fx.gd` panel (dm.fx), object Name field, Wall style Light/Sound dropdowns.
- Scripts: `WHEN scene STARTS`, `MOVE/PATROL/HALT` (bot movers; props glide via `prop-move`, late joiners get `prop-moves`; enemies via enemyMove + `enemy-path`). Movers stop on setLogic/new scene.
- Import folder `rules-bot/import/*.json` (runImports on scene-list): full scenes saved; `{name, generate}` sent to the DM client as `generate-request`, which generates and saves without touching the edited scene. done/ and failed/ subfolders.

### Twenty-third slice: builder bundle and player mouse-look (owner asks, built 2026-12-14, awaiting the owner's test)

- Joins: bot `gotoWithRetry` (4 tries, 60 s), startup retried 3 times, repeat joins ignored while one runs; client waits 60 s and re-sends join every 6 s.
- `client/areas.gd`: floor areas on a 0.25 grid: `shape_mask`, `flood` (walls/door gaps/grid walls as barriers), `trace` (cells -> {outer, holes}), `partition` (later layers win). Used by scene_view grounds, fills and paint scopes.
- Scene JSON `grounds` [{p, h, f, y, u}] (u 1 = under room floors) and room/line `st` wall style (`SceneView.WALL_STYLES`). Room floors reach under bumpy walls (no gaps). Line walls skip spans that lie on room edges or earlier lines (no double walls/flicker); box walls extend only into real corners. Door lintels/arches are wall_parts (clickable).
- `dungeon_gen.gd` kinds: rooms, cave (noise blobs + winding tunnels, ramps between levels), town (houses, AStarGrid2D paths branching to the square, grass/path grounds), building (one house via `_add_house`, placed by the DM: `dm_mode.start_stamp`, R turns, each click places a copy as its own lock group). Stair halls are double height with walls up to the next floor, which has the well cut.
- DM: Floor tool modes (squares / fill a walled area / fill empty ground box: `empty_area`, u=1); Paint reach (one square = 1 m of wall or a square of floor, merged into one ground per drag; whole wall; whole room = `fill_area`/`paint_walls_around`, falling back to the drawn room or ground area when not walled in; whole scene; Ctrl = room). Ctrl+Z / Ctrl+Y (or Ctrl+Shift+Z): whole-scene+logic snapshots (40) taken at map mouse presses, builder keys, Generate, stamps; unrecorded panel changes become their own step.
- `ui_panels.gd`: the DM has exactly four side windows (slots; window 1 automatic = most recently wanted/`context()` panel not in another window; 2-4 picked from their title menus; saved as `slots` in layout.json). Select-tool clicks point window 1 at triggers, Light & sound, Tool options or Textures & objects.
- Player mouse-look (`main.gd`): captured mouse turns/tilts (pitch is camera-only), A/D strafe, arrows still turn, Tab (in `_input`) or Esc frees the mouse; freed automatically while the sheet, macro editor, import, look editor or F1 menu is open or a text box has focus. Clicks aim with the screen centre.
- Local files: `client/asset_upload.gd` (FileDialog, 30 KB `asset-chunk` messages) -> bot (`ASSET_TYPES` magic-byte checks, 10 MB) -> foundry.js `saveAsset` into `foundry3d-textures/` or `foundry3d-sounds/`; reply `asset-saved`. Fixed: main.gd never routed `texture-list` to the DM layer, so host texture files never listed.

### Character height (owner ask, built 2026-12-17, awaiting the owner's test)

- Every character has a height 1-100 (50 = normal, 1 = half, 100 = double; scale = 2^((h-50)/50), `Avatar.height_scale`), stored system-agnostically in actor flag `foundry3d.height` (default 50). Players: look key `height` (character editor slider; bot `setLook` writes the flag, `getLook` reads it). Enemies: `positions` entries carry `h`; DM enemy panel "Set height" sends `enemy-height {id, h}` (unlinked tokens, so per placed enemy). Multiplies the look's own Size.

### Builder menu overhaul (owner spec, built 2026-12-17, awaiting the owner's test)

- **Rules (owner):** build layer and play layer strictly apart; no menu locked behind another menu unless truly needed; no unrelated submenus; Select is the default tool and picks everything of its layer.
- **Build mode panels** (all available in Build mode, none tied to a tool; window 1 follows the tool or Main button): **Main** (dm.builder: Select, Eraser, Group/Ungroup/Delete, Activate current scene = save + show, name, New/Save/Load scene, buttons that open the panels below), **Build** (dm.rooms: Room, Walls, Doors, Stairs, Roof, Floor tools; Texture, Style, Segment size = snap grid, Height, Roughness, Autoroof; room shape, stairs Straight/Spiral/Ramp, roof Fill/Tile, floor Tile/Fill, brush, build height, door options), **Textures** (dm.art: Wall texture = Paint tool, Wall style = piece tool and its controls, Apply to Select's pick), **Clutter** (dm.clutter: Objects, Effects), **Light & Sound** (dm.fx, with its two tools), **Generator** (dm.gen), **Skybox** (dm.sky), **Time** (dm.time).
- **Play mode:** Main shows Select (enemies), buttons for Enemies, Foundry content, Triggers, Turns, and Show picked scene. Trigger zone, Checkpoint and Spawn point tools live in the Triggers panel (with a Save button); `dm_mode._play_marking()` routes the map to them.
- **Select** (`dm_builder._pick`): line ends, lights, sounds, doors, then the wall segment under the mouse ray (`seg` = a `wall_parts` edge, works on generated buildings), lines, room edges, objects, effects, stairs, room floors. A dragged `seg` moves its line wall or the room edge it lies on (`_mover`); Delete makes a room's segment an opening.
- **New:** spiral stairs (ramp `k: "spiral"`, a = centre); new building takes the Build panel's own texture (`dm.build_tex`, old "use for new" tick removed); scene `sky.h` = time of day (sun, sky colours, ambient; bot keeps it).
- Untested in a real window: layout and look of the panels; spiral stairs and time of day visually. Smoke test (headless) passed.

### GM menu rulebook (owner spec, built 2026-12-19, awaiting the owner's test)

- The GM UI follows `docs/ui-rules.md`; `docs/map.md` lists the UI files and what each builds. This replaces the panel list in "Builder menu overhaul" above.
- **Names:** modes Scene / Play (mode ids "scene"/"play", slot keys dm.scene/dm.play); cursors Select / Place / Paint. Panel ids match titles: dm.main, dm.structure, dm.paint, dm.objects, dm.light_sound, dm.generator, dm.world (Skybox + Time merged), dm.enemies, dm.content, dm.triggers, dm.turns, dm.keys. Tool ids: walls, stairs, doors_windows, objects; scene data keeps "line", "ramp", "door" and the "object" texture slot. Old layout.json ids aren't translated: F1 > Reset layout once.
- **Top bar** (`dm_mode._build_top_bar`): Scene/Play, the cursors (Scene only), File menu (New, Save, Load, Delete, Show to players), scene name, saved scene list. The only Save and Show; Enter in the name box only leaves it. Show to players = save the edited scene and show it.
- **Delete scene:** `scene-delete {name}`; the bot's `F.deleteScene` sets `flags.foundry3d.deleted` on the scene's triggers journal entry (Foundry's FilePicker can't delete files), `listScenes` hides it, the local copy in rules-bot/scenes is removed, saving that name again clears the mark. The shown scene can't be deleted. Reply `scene-deleted {name}`.
- **Settings built in their own panel:** floor mode (Structure), effect list (Objects), Brush size in Structure, Objects and Triggers (`_brush_row`, one shared value), wall type (Structure), wall faces (Paint). Nothing is reparented at runtime.
- **Removed:** the piece (Wall piece), erase and grid wall tools; "Activate current scene", the second Save, "Save scene with its triggers", "Show picked scene to players".
- **Window slots:** the x in a window's title closes it (window 1 reopens on the next tool or click); F1 lists the four windows with a picker for 2-4 (`ui_panels._set_slot`).
- **Hotkeys:** `_typing_in_field()` (dm_mode, main) blocks every hotkey while a LineEdit, TextEdit or SpinBox has focus, Tab included; T/N in Play only; R turns the selection (Select) or the next object/effect (Place); Delete and Backspace delete in both modes; Esc goes one step at a time: cancel, back to Select, deselect, close F1 (Play: attack target, armed content, Place tool, selection, F1). Player Esc closes sheet import, macro editor, sheet, F1, then frees the mouse.
- **Undo:** `dm_mode.undo_step(redo)` is the one undo stack; Ctrl+Z / Ctrl+Y and the Generator's Undo button call it.

### Modular characters (owner ask, built 2026-12-19, awaiting the owner's test)

- `client/modular_chars.gd` reads the asset libraries' `characters/*/` and `animations/*/` folders at run time (only each glTF's JSON header; cached in `user://modular_headers.json`). Files are grouped by skin bone names; humanoid groups only (`AutoRig.role_of`). No file names in code: any pack laid out the same way adds options, missing packs just mean fewer.
- **Bases:** a file with a mesh named "...Eyes" (Universal Base Characters Superhero Male/Female; Fantasy Races Elf/Orc from assets-external, local only) gives the skeleton rests; animations come from the group's file with most animations (Universal Animation Library), with position keys dropped except root and scaled hips. Groups without such a file (Ultimate Modular Men/Women) get one base per pack using the pack's own animations; their parts mix only within the pack.
- **Parts:** every other skinned mesh; slot from name words (head, body, arms, legs, feet, headwear, hair, beard, brows); a slot word followed by more words or no slot word = an extra (bracers, belts, pauldrons, backpack). Male/Female in names (men/women in pack names) keeps clothes on the matching body. Files with several parts = outfits ("Start from").
- Outfits are made on a slimmer body than Superhero: `_fitted` pushes base-body points that have clothing above them in by 2 cm (per base mesh + clothing set, ~130 ms, cached).
- Game animation names map to the packs' (`ANIMS`: Idle -> Idle_Loop, Walking_A -> Jog_Fwd_Loop, attacks -> Sword_Attack / Pistol_Shoot ...). Bodies are real size (1.8 m = 1.2 squares).
- **Look format:** `"base": "<pack>/<file>"` (or `"<pack>/all"`), parts use `Modular.SLOTS`, `"extras": [ids]` (max 12), tints per slot plus `skin`/`extras`. No base = classic KayKit as before; a base this computer lacks shows a classic preset. Bot `cleanLook` keeps both forms. Default look for players without one = a modular base + outfit picked from their name (classic if no library).
- **Hands:** KayKit hand items go on the role-mapped hand bone (`hand_r`, `Wrist.R`, ...) at the KayKit hand slot's offset, turned by the forearm direction (`_hold`). Classic and auto-rigged characters keep `handslot.*` (checked: at the hands in rest and Idle; the shoulder report was not reproduced).
- **Auto-rig:** `role_of` maps Unreal, Mixamo, Blender `.L/.R`, VRM and KayKit bone names to KayKit roles; an imported model with its own skeleton gets its joints placed from it (`_use_named_joints`), the silhouette guess stays the fallback. `apply_shape`/`leg_lift` use roles, so body sliders work on every rig.
- Known: first build of a base loads its files (~2 s once per session); the Face tab is only for classic characters.
- **NPC looks (owner ask, 2026-12-19):** creatures keep the model they were placed with by default. Selection > Change look... opens the same character editor on the selected creature (changes show on it live; Esc/Cancel puts it back), Save sends `enemy-look {id, look}`; "Back to model" sends look null. The bot keeps it as JSON in token flag `foundry3d.look` (per placed token); `positions` enemies carry `lk` (a short key of it); clients send `enemy-looks-get {ids}` for keys they lack and get `enemy-looks {list:[{id, lk, look}]}`. Duplicate copies the look (`enemy-place` entries may carry `look`).

### Asset delivery (critical fix, built 2026-12-20, awaiting the owner's test)

- **Rule:** player builds are bare (no asset library); every library file comes from the Foundry server. Only the GM build carries `assets/`, and the rules bot next to it shares it. **`assets-external/` (paid or test-only packs) is never in any build and never in git** (`.gitignore`, `build.sh`, `.gdignore`); a GM build used from the project's "Test Builds/" folder reads it from the project, and players get what a shown scene uses from Foundry as usual.
- **Server folder:** `foundry3d-library/<lib>/<path as in that library's index.json>` in Foundry's data folder, one for all worlds, plus `<lib>/index.json` and `modular.json` (character file headers built by the bot, same reading as `modular_chars.gd _header`). Foundry won't take `.bin`, so `rules-bot/library.js` writes a .gltf's buffers into it as data URIs before upload; pictures, .obj/.mtl, .glb go as they are.
- **Bot** (`library.js`, `foundry.js uploadLibraryFile`, `bot.js asset-need`): finds the library beside it (`../assets`, `../client/assets`, or `FOUNDRY3D_LIBRARY`, set by `bot_runner.gd`); uploads only files its index lists; skips files the server already has (HEAD check + `rules-bot/library-uploaded.json`, per server); jobs run one at a time, detached from the player's message queue; 5-minute limit per upload. At start it shares the indexes and catalog before "Logged into world".
- **Messages:** any joined client sends `asset-need {req, files:["<lib>/<path>",...]}` (≤250 per message); bot answers `asset-ready {req, ok, missing, missingCount, note?}` to that client. The GM's client pushes the scene's files on every save (`dm_mode._push_assets`, req "push") and every look it sees.
- **Client** (`client/asset_cache.gd`, child of main): `textures.gd library_roots()` returns the real folder when it has index.json, else the cache `user://library/<server>/<lib>/` (same layout), so models.gd / modular_chars.gd / textures.gd read cached files unchanged. At login it re-downloads the indexes and catalog; `modular_chars.scan` reads the catalog for cache libraries. Players' `_show_scene` waits for `scene_files(data)` (every "asset:", "kit:" and library "file:" string in the scene; kit = every piece any kit style can use, `Models.kit_kinds()`; deps from index "files"). Modular looks: `character_parts.build` shows a classic stand-in while `look_files` download, then `refresh_avatars`. Library textures fetch through the cache (`Textures._fetch_library`), never the old foundry3d-textures/ path. Missing after asking the bot = purple box (objects), plain wall (kits), stand-in (characters), plus a log line.
- Builds: `build.sh <linux|windows> [--player] [--pack]` (build-linux.sh / build-windows.sh call it). GM build = game + library + rules bot + Node; player build = game only.
- Tested (local HTTP server standing in for Foundry, no live Foundry): a generated town (174 files, ~150 MB incl. textures) and a modular body download into a library-less client and build; a left-out file gave 4 purple boxes and a log line. Not tested: real Foundry uploads (size limits, HEAD), Windows.
- Known: library textures are big (2-4K PNG maps): a town's first visit is ~150 MB. Shrinking them is future work.

### New GM menus (owner-approved picture `docs/menu-redesign.png`, built 2026-12-22, awaiting the owner's test)

- **This replaces every earlier description of the GM's panels in this brief** (Main, Structure, Paint, Objects, Light & Sound, Triggers, Enemies, Content, Turns, Scene Mix, Music & Ambience, "window 1"). Rules: `docs/ui-rules.md`; which file builds what: `docs/map.md`; why each control moved: `docs/menu-redesign.md`.
- Frame: top bar (`dm_mode._build_top_bar`), tool strip and bottom line (`dm_frame.gd`, tables TOOLS and WINDOWS). Windows: Tool settings, Library, Selection, World, Generator, Music, Combat, Keys. The GM alone fills the four places; nothing the GM clicks replaces a window; a fifth floats, as does one pulled out by its title.
- Where a control goes: next thing = Tool settings, existing thing = Selection, choice of what to place = Library, own view = bottom line, whole scene = World.
- Triggers, checkpoints and spawn points are Scene mode tools (D2). Play mode's tools: Select, Creature, Item (`gm_tool` "select" / "place" / "item").
- Old layout files are carried over (`ui_panels.gd` OLD_PANELS, `_new_slots`).
- **`tools/check_menus.sh` before every commit that touches the GM's menus.** It fails on a control that is not in `client/tests/menu_list.txt`, shows twice or has no tooltip, on windows that cover the bars or are too wide, and on script errors. After a wanted change run it with `--write` and read the difference.

### Creatures find their way (owner ask, built 2026-12-23, awaiting the owner's test)

- This replaces the pathfinding of the thirteenth slice (squares, one level, 50 orders, 300 steps). `client/pathfind.gd` uses Godot's `NavigationServer2D`: all levels in one map, doors and stairs as links, locked doors on a layer of their own. Baked again only when floors, walls, stairs or objects change (40-350 ms); a way takes about 1 ms.
- `BODY` 0.22: a little under a player's 0.25, or caves fall apart at narrow places. No caps: `path_search_max_polygons` 0.
- Ways are points `[x, z, height]`. `enemy-orders {orders:[{id, from, path, attack?, light?}]}`; the bot (`runEnemyOrders`) cuts them at the exact turn distance, opens shut doors as a creature gets to them (`walkEnemy`), stops at locked ones, and moves all tokens in one write (`F.enemiesMove`). `enemy-path {id, points, speed}`.
- No way: the creature goes as far as it can, a red ring says why (`_mark_stop`).
- MOVE and PATROL: see "Creatures that move by themselves". `STRAIGHT` = through everything.
- `door-states` has `locks` (what scripts changed); `scene_view.door_locks`.
- Also fixed: walls around a stair well no longer block the top of the stairs (`_open_at_stairs`), for players too.
- Known: a big tree's blocking box is as wide as its crown and can block a house door.

### Darkness sources (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/dark_volume.gd`, one per light with `neg` 1 and per token with a darkness light: a black cloud (dome, down to the floor) drawn by its own shader, because Godot's fog volumes need Forward+. It replaces the negative light.
- Light: an unseen mesh of the same shape on visual layer 3 casts the shadows. Walls, shut doors, floors and roofs cut the shape.
- Rules use the same shape and numbers as the shader: `scene_fx.gd light_at` and `dark_between`. Clients send `dark` beside `los`; `los` stays walls only, so darkness makes a target unseen but never refuses an attack.
- Foundry decides which senses work in it: `pierce` in `foundry.js visionOf` = detection modes that aren't sight or ignore walls. Darkvision doesn't, as in Foundry.
- See-through things are sorted against it by `sorting_offset`; mist is drawn first while a scene has darkness.

### Rain and snow (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/scene_weather.gd` (child of `scene_fx.gd`): the shader works out every drop from its number and the time; no particle nodes, no physics. Shaders adapted from NIMBLUX Lite (MIT, notice in the file).
- **Cover map:** the height of the highest thing (roof, upper floor, terrain, object) for every quarter square around the camera, a texture made in tiles, at most ~2 ms a frame. Drops below it aren't drawn, splashes lie on it. A new kind of thing that keeps rain off has to be added in `_structure`.
- `inside(p)` is the one answer to "inside or outside": under a ceiling, roof square, higher floor, or an object with roof, overhang, canopy, awning or tent in its name. Only clients know it.
- Scene JSON `weather` {k, a, w, dir} = the scene's own. What scripts or the GM in Play mode make of it is runtime state in the bot (`sc.weather`, gone when the scene is shown anew or the GM changes the scene's own): GM `weather-set {scene, weather|null, fade}`; bot `weather {scene, weather|null, fade}`.
- The bot asks a client `place-get {req, userId or id}` -> `place {req, inside}` (`askClient`, also used for routes). `light` in attacks, abilities and rolls carries `in: [attacker, target]`.
- Rules modules get `place` in `attack`, `use` and `testPenalty` (`systems/README.md`); the core gives weather no effect.
- Sound: bus Weather (low-pass) into Ambient. The setting `show_gm_fog` is now `show_gm_weather`.

### Mist without stacked shadows (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** the layers of fog make it look authentic, but a new shadow on each layer is ugly. So shadows of objects and characters lie on the ground only; the mist (`client/scene_fog.gd`) keeps its sheets and its look.
- `client/mist_light.gd`: lamps leave the mist out (visual layer 4); a second pass of its shader adds all lamps at once, which is also cheaper than Godot's pass per lamp. A new kind of lamp has to be in `scene_fx.gd shining()` and leave out that layer.
- Walls, shut doors, floors, roofs and darkness still stop the light: for each lamp and storey, a row of a picture says from where to where light gets in 256 directions, worked out anew when the lamp, a door or the walls move (under 1 ms). Edges fade on the lit side only.
- That pass is drawn after all the mist (`render_priority`), and what it gives goes to the screen without Godot's sRGB step; the shader does it.
- Check: `godot --headless --path client res://tests/mist_check.tscn`.

### Player death screen (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/death_scene.gd` (`main.death`) takes over the camera while the player's own character is down; stages "out", "dead", "rush", "black", "after" (dead, looking on). `client/reaper_model.gd` puts the reaper together from KayKit pieces and `client/models/reaper/Scythe.obj`. The GM in Play as doesn't get it.
- The reaper stands still while any of it could be on screen (`_on_screen`, on the safe side) unless walls hide all of it (`_hidden`). It comes when looked at anew after death, when stared at for 5 s, or after 25 s unseen; 4 s after being killed outright.
- The module's rule `fallen` (`systems/README.md`, "Down and dead") says who is down; it is asked once a second and has to answer at once. Mörk Borg: `data/death.json`; below 0 HP is dead, at exactly 0 the Broken roll decides (actor flag `foundry3d.broken`), until then unconscious.
- Messages: `fallen {as, down: null or {state, title, text, after, seen}}` only to the player in that character; `positions` players carry `down`; client `death-seen` (actor flag `foundry3d.deathSeen`, so a rejoin goes straight to the black screen).
- Dead characters' turns in a fight are passed over.
- **Broken is always asked (owner ask, 2026-12-23):** `fallen` may carry `flow`, a roll this fall still waits for. `bot.js askFallen` (every second) asks it however the character fell (Foundry, the GM, joining at 0 HP), once per fall, and takes the question back when it is out of date; "Call off" holds until they are up again. While down, the question stands where every roll question does (owner, 2026-12-23). The mouse goes on looking around: R answers, Tab frees it for the buttons.

### Player HUD (owner ask, built 2026-12-23, awaiting the owner's test)

- Replaces the player's docked panels, the hotbar and the Panels button of earlier slices. The GM's menus are unchanged; in Play as the GM gets the player's HUD.
- **Owner's words:** most of the screen empty, no map, no health bars except one's own, the look styled after the game system (Mörk Borg: ugly yellow and black, grimy, rusty), built into the core and easy to mould.
- `client/hud.gd` = pieces with a place (screen point, own point, pixels), scale, hidden. Player's changes (`user://hud/<system id>.json`) win over the module's `layout`, which wins over LAYOUT. A new thing that always shows is a new piece (`add_piece`), never a panel.
- `client/hotbar.gd`: any number of slots and bars. The slots hold the module's suggestions until the player changes one; then `user://hotbar/...` as before.
- **From the rules module:** rule `hud({actor})` (health, resources, held, hotkeys, tests), sent as `sheet.hud`; `data/hud.json` (skin, layout, words), sent in the message `system`. See `systems/README.md`, "The player's screen". Without them: a plain look with the hit points.
- **Skins:** `client/skins/<name>/skin.json` + pictures + fonts (`client/hud_skin.gd`), in every build. A theme doesn't pass a CanvasLayer: `main.gd _dress_ui` gives it to every player window, so add new ones there.
- The bot sends a fresh sheet within a second when a played character changes in Foundry (`changedActors`, `refreshSheets`).
- The skin comes only with the message `system`. Whoever gets `joined` must get it before that: the bot also answers players itself while it starts (`restorePlayers`), and once left it out, which gave a plain HUD. `node tools/check_join.js` checks it, and `restorePlayers` and the case `join` share `greet` and `settle`.
- **The owner likes this look: features added later must not change it or its layout unasked.**

### Flat pictures as characters (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** flat images in place of 3D models, no 8-direction sprites. One picture = the actor's avatar in Foundry (not the token art), always facing the viewer.
- `client/flat_figure.gd` stands in for the model in `avatar.gd`; `character_parts.gd build` makes it. 1.2 squares tall before size and height. From above it leans back to the view; dead = tipped over; attack = a lunge, hit = a red flash. A picture that can't be used = the 3D look.
- Look key `flat: 1`; the other keys stay for switching back. The bot sends the avatar's address as `art` beside a look; it is never saved, so a new avatar in Foundry shows by itself (`refreshSheets`; for creatures the key `lk` changes). GIF, AVIF and moving WebP are copied as PNG into `foundry3d-art/` (`foundry.js artPaths`), as Godot can't read them.
- Chosen at the top of the character editor and when placing creatures (see "Any look for any creature"). Change look... works on several picked creatures at once (`main.gd npc_edit`).
- Held items aren't drawn on a picture; carried light works.

### Textures on Village kit walls (owner ask, built 2026-12-23, awaiting the owner's test)

- Face and base of kit walls take any Library texture; the timber stays the kit's (owner's choice). Scene JSON: rooms and lines `kf` (face, both sides), `kb` (base); pieces `k` [inside, outside, base], -1 = as the wall, -2 = the kit's own (`SceneView.KIT_OWN`). The style string `kit:...` is unchanged, and `w` still doesn't show on kit walls.
- `models.gd kit_piece(..., paint)` puts the textures on; `_split` parts a piece's plaster into inside and outside. They lie in the world like on plain walls (`scene_view.gd _kit_mat`), so there are no seams between sections. A `_BaseColor` picture brings its `_Normal` along (`textures.gd normal_map`, `asset_cache.gd`).
- Clicks: `kit_part_at` says which part, `kit_section` which stretch. The base is only on the outside; brick faces have none.
- The slats (`KIT_SLATS`) come without a base strip: `_add_base_strip` lays the one of the pieces beside them.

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

### Filled and floating stairs (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/stairs.gd` makes the meshes of stairs, spirals and ramps, each filled or floating (scene JSON ramps `fill` 1/0; missing = spirals float, the others are filled). Its faces carry their own texture places in squares, laid along the stairs, and vertex shades; `scene_view.gd _stair_mat` therefore isn't triplanar.
- Steps are at most 0.14 high (0.25 where the run is short): `Stairs.steps`. Drawing, walking and creatures use the same number.
- Under floating ones bodies walk from `HEAD_ROOM` (1.3) up (`_ramp_depth`, `_ramp_under`); `pathfind.gd` blocks only the low part.
- Drawn stairs know their index (node meta `ramp`), so the floor under floating ones can be clicked.
- Generator: with 3 or more levels the flights change sides from level to level, and no way out of the stair room starts beside the well.
- Checked for reuse: Stairs3D (MIT) has only straight, solid ones; the Village kit has stairs of fixed sizes and no spirals (they stay in the Library as objects).

### Running game on the loading screen (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/grave_runner.gd`, one Control on main.gd's loading screen, for players and the GM. Our own runner (graveyard, stones, cats, ghosts), not a copy of Chrome's; pictures CC0 (`client/runner/CREDITS.md`), sounds the built-in ones.
- Loading never waits for it: `_load_cancel` ends a run at once (see "Smooth loading"). It shows after 0.7 s and does nothing before Space.
- Long frames count as 0.05 s at most, and after one it speeds up again gently. The Game menu pauses it.
- `GraveRunner.keys_taken` stays true until its keys are let go after loading; walking and the GM's camera check it.
- Best score: `user://runner.cfg`.

### Smooth loading (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** the loading screen's game was "VERY stuttery": remove it or make it smooth. The cause: models, pictures and characters were read in the middle of a frame (stops of up to 10 s), and the unfinished scene was drawn behind the black screen.
- `client/scene_warm.gd` reads what a scene (`run`) and its characters (`characters`) need on the WorkerThreadPool and works out big meshes there (`off`, `many`); the main thread only takes over what is done, 4 ms a frame. The results land in the usual caches, so whatever it leaves out is still read when it is needed, only with a stop. A new kind of thing that has to be read for a scene or a look needs its line there.
- Work in the background may only read what it is given: no nodes in the tree, no caches without a lock (`models.gd _shared_lock`).
- `rebuild_rooms(true)` = the sliced way of a load; edits still build at once. Every `await` in it is followed by a look at `_build_gen`. Soft edges wait in `soft_edges.gd _todo`, as after a brush stroke.
- Characters are placed one after the other (`main.gd _place_by_and_by`), looks that come meanwhile too (`load_looks`).
- 3D is off while the loading screen shows (`disable_3d`); the first picture of the finished scene comes just before it goes and is the one stop that is left.
- Check: `godot --headless --path client res://tests/load_bench.tscn -- --scene=town --soft --people=30`: longest frames, and a fingerprint of all that was built, to compare with another version.

### Character editor camera (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/look_camera.gd`: circles whoever is being dressed, for players, Play as and the GM's Change look. Drag = turn and tilt, right drag or Shift = move, wheel = zoom. It is a Control over the free part of the screen, so windows and sliders never move it; the picture is shifted into that part with an off-centre projection.
- Walls, ceilings, doors, terrain and big objects bring it closer (rays against the drawn meshes), the ground stops the tilt. Closer than the whole body needs, it keeps its distance and hides what is between, told to the renderer only (`_hide`; shadows stay). The player's own preview turns to where there is room; creatures stay as they stand.

### Players without a character, "You are" (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** a player without an assigned character launches on the character creation screen, "not be given a default empty character that they then have to replace"; and a persistent "You are" at the top of the screen.
- No code may make a character unasked. `foundry.js ownCharacter` decides whom a player joins with: assigned in Foundry, else named like the user, else (at a restart or rejoin) the one they had in the scene. An empty one that an older version made and nobody touched counts as none; it stays in Foundry, its token is hidden.
- `bot.js making` = players on the creation screen; they have no entry in `sessions`. They come in through `enterWorld` (new, rolled, or one they own, which becomes their assigned one), at the spawn point like any join.
- Client: `char_creator.gd first`, `main.gd making`. Only the messages in MAKING_ONLY count there; the scene's files download meanwhile (`_fetch_ahead`). A new message that is needed there has to be in that list.
- Messages: `making` to the player; `making-list {names}` to the GMs (line at the top, `roll_prompt.gd`); `char-owned {owned, ready}` when the GM gives or takes one meanwhile.
- "You are": HUD piece `you`, top right; goes below the turn order or the downloads if they need its place, unless the player moved it.
- Check: `node tools/check_creation.js`: the whole bot with a stand-in for Foundry, and the real game with mouse clicks (`SHOTS=<folder>` for pictures).

### Alt and Ctrl+wheel while placing (owner report, built 2026-12-23, awaiting the owner's test)

- **Alt + click** never reached the game: Cinnamon (the owner's desktop), like other Linux desktops, keeps it for moving windows. While Alt is held in Scene mode on X11 the mouse mode is CONFINED (`dm_mode.gd holds_mouse`, set in `main.gd _update_mouse_capture`), and the desktop leaves the clicks to the game. It starts after 0.2 s, so that Alt+Tab goes on working. On Wayland desktops a program can't do this; there the key has to be changed in Settings.
- **R, Ctrl + wheel, Shift + wheel with something in hand** (object, effect, sticker, building) change only that, never what is under the mouse or picked. Placed things are turned with Select. A new placing tool has to do the same.
- Alt also works for buildings from the Generator (off the half-square grid), and Alt + click in Surfaces paints the whole wall, as its help always said.
- Check: `tests/place_check.tscn`; `--real` under a window manager sends the clicks through the X server (see its header).

### Creatures that move by themselves, distances in triggers (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "add distance trackers in to the triggers logic, and wander would be very helpful"; also fleeing, and patrol routes clicked on the map. Distances are straight lines, never counted along squares.
- `rules-bot/behave.js` decides everything, one tick 5 times a second per scene (`tick`): what each creature does (`think`), and `WHEN .. WITHIN / BEYOND` (`watch`). Own behaviour = JSON in the token flag `foundry3d.behave` (`clean`); a script's order (`command`) goes before it and is gone with Reset triggers or the scene shown anew.
- Whatever puts a creature elsewhere has to call `behave.put` (`creatureJumped` does), whatever takes it over `stayHere`. The GM's drag, turn or order = it is held until Go on, except in a fight.
- Only clients know the walls: `route-get {req, list:[{id, to | wander.. | flee..}]}` -> `route {req, list:[{id, start, points, dead?, unseen?}]}`, up to 10 creatures per question, answered by `client/roam.gd`. All tokens are written together (`writeTokens`). Foundry has the place a creature walks to; where it is seen now is `behave.where`.
- They set off painted zones too (`WHEN enemy ENTERS`); script patrols didn't before.
- Client: `dm_behave.gd` (Selection, Play mode). Messages: GM `behave-set {ids, change, starts?, scene}`, `behave-go {ids, on, scene}`; bot, only to GMs, `behaviours {scene, first, list:[{id, own, doing, script}]}`.
- Check: `node tools/check_behave.js`; 150 wandering ones: +1 ms a picture, 5 writes a second.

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

### Fog that starts at a distance, fog on always visible objects (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** distance fog is "only supposed to populate at distance"; objects that "always appear regardless of draw distance, with a pre determined fog value".
- Scene JSON `fog.st` = where the distance fog starts (m). Missing = 30, in older scenes too: that they fogged up right at the player was the complaint. `scene_fog.gd _set_haze` puts it and the draw distance into the one fog Godot has: clear up to where the first of them starts. `haze()` stays the one answer for shaders.
- `cover` (how much fog hides sky and horizon) gets less the further away the fog starts, so the landscape shows with ordinary fog.
- Object key `fa` (0-1, props index 19, only with `far`): `scene_view.gd _fog_on` mixes it into the object's own material (less albedo, the fog's colour as emission). A second see-through layer over the object flickered. `tint_far` follows the fog's colour and the light.
- Selection of several objects has "All picked objects" (`dm_builder.gd _build_picked_objects`): the place for more settings several objects share.

### Free ways, trees on narrow feet (owner ask, built 2026-12-24, awaiting the owner's test)

- **What blocks walking** is `models.gd foot(kind)`: for a model higher than 1.3 squares whose foot covers under a fifth of its ground (a tree), only that foot, with its middle (`solid_of` may give 4 numbers; use `solid_middle`). `footprint` is still the whole model. The GM's own blocking setting goes first.
- **Generator:** after a level, house or town is filled, `dungeon_gen.gd _open_ways` (rooms, houses) and `_clear_lines` (cave lanes, paths, doors) take out the clutter that shuts a way. They draw no random numbers, so the layout stays the same. A new way of placing clutter has to go before them.
- Godot sometimes can't bake a cave level's walkable floor and makes nothing: `pathfind.gd TRIES` bakes again with a body a hair narrower.
- Check: `godot --headless --path client res://tests/ways_check.tscn -- [--kind=rooms]` walks generated maps as a creature and as a player. Known: a few winding cave tunnels are pinched too narrow to pass, also without clutter.

### Browse window with large pictures (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "a much larger texture viewer. The small examples are okay for selecting, but there needs to be a way to properly browse them without building anything."
- "Browse..." is part of `client/asset_browser.gd`, so every small list has it, new ones too. `client/asset_viewer.gd` uses a second one of the same class at its side (`groups_only`) for search, tags and packs; "Use this" = `use()`, the same as a click in the small list.
- `client/asset_pictures.gd` is told what is in view (`want`), reads that in the background and drops the rest; objects are photographed one per frame. The grid is one control that draws only what is in view. No limit on how many items there are.
- While it is open `InputActions.modal_open` is on, or the arrow keys would move the map.
- Checked for reuse: Godot addons with picture grids are editor panels or need C#.
- Check: `tests/viewer_check.tscn` (`xvfb-run`, `SHOTS=<folder>` for pictures).

### Every window can be sized and moved (owner ask, built 2026-12-24, awaiting the owner's test)

- Rules: `docs/ui-rules.md` 4, "Size and place". `client/window_edges.gd` = the edges that can be dragged; `client/ui_panels.gd` = the GM's windows (`floats`, `places`, `widths`, `shares` in `user://ui/layout.json`); `client/game_window.gd` = all others (`user://ui/windows.json`).
- `GameWindow.keep(panel, id, title, lists)` puts the contents in a scroll box and sets size and place every frame: never set them elsewhere. `lists` = what gives way when the window is small; texts that wrap are added by themselves.
- Check: `godot --headless --path client res://tests/windows_check.tscn -- --size=1920x1080` with an own `XDG_DATA_HOME`, or it changes your layout (`SHOTS=<folder>` with `xvfb-run` for pictures). Lists get checked for height only on a screen over 1000 high. Headless, Godot's `popup()` ignores the size it is given.

### Scatter as a brush (owner report, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "With Scatter ticked in the Objects tool, literally nothing appears." The cause: objects kept 0.9 squares times the Size setting apart, whatever their real width; from Size 5 on nearly every click placed nothing, in furnished scenes none did, and nothing said so.
- `client/scatter.gd` (`dm.scatter`): a round brush that fills up to a density (objects per 10 x 10 m), as in Unreal's foliage tool. Objects keep apart by their own width (a tree: its trunk) and only from what stands at the same height; walls count on the build level. When a click places nothing, the bottom line says why.
- What it strews: the Library's pick, or a mix of clutter lists and objects with "How often" (`group_list.gd`). The mix is the GM's setting for the session, not part of the scene. Its models are read in the background (`_read`); until then those already read are used.
- Brush size is the real width of the circle; ticking Scatter raises it to 4 if it is smaller.
- Check: `tests/scatter_check.tscn` (`xvfb-run`).

### Pings and measuring (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Anyone can ping a spot that everybody in the scene sees. A measuring tool for GM and players shows true straight-line distance in metres, never squares."
- `client/pointer.gd` (`main.pointer`, also `dm.pointer`): both, for the GM and players, drawn on a layer over the world and under every window.
- **Ping:** the GM holds the left button still (Play mode, Select or Measure), players middle click, B for both and in Scene mode. The name (the character's, or "GM") in the user's colour from Foundry, 5 s, through walls, with an arrow at the edge while it is out of view. Message `ping {scene, x, y, z}` -> `ping {scene, x, y, z, name, color}` to all; screens showing another scene leave it out.
- **Measure:** a tool in both modes of the GM (`measure`), U for everybody. Click and click, or drag; only on one's own screen. Distances are 3D, `Models.SQUARE` metres a square; a character counts from where it stands, as for attacks. A player reads the distance from themselves before the first click.
- A new state in which a held left button means something else in Play mode has to be in `_may_hold`.
- Weapon ranges are decided in squares by the rules module; people read them in metres (`reach.gd metres`, `data.metresPerSquare` for the module). Only what the GM types into fields is in squares.
- Check: `SHOTS=<folder> node tools/check_pointer.js` (needs a screen).

### Items lying in the scene (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** placed items "cannot be selected, deleted, moved, or interacted with by the players". Two causes: the Item tool put them on the build level's flat plane, not on the hill or floor that was clicked, so they lay at a height no player reached; and Select left them out.
- `client/dm_laid.gd` (`dm.laid`): picking, dragging, removing in both modes. They stay out of the scene file and of `builder.sel`; undo steps are messages (`"char": "laid"` on the undo stack), also with Ctrl+Z in Play mode. The bot keeps what was removed in `lootGone` until it stops.
- `scene_view.gd laid_y` = the height an item really lies at. Everything that asks how far away one is has to use it, not the saved `y`: older ones have a wrong one. `LAID_MODELS` = what they look like; the Library has no coffin and no altar, so those two are still made in code.
- Messages: GM `loot-move {scene, items:[{id,x,y,z}]}`, `loot-remove {scene, ids}`, `loot-back {scene, ids}`; bot `loot-laid {scene, id}` to the GM who laid it; `loot-take` carries `y`.
- Check: `xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_laid.js`.

### No extra initiative rolls (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "there is immediately a chat input of the group rolling for initiative, but it doesn't count towards the real" one. With "party d6" only that d6 is a roll people see. The order within a side still comes from the system's own formula, worked out without a chat line (`acts.js quiet`), at the start and for whoever joins later. With individual initiative every roll counts and is shown.
- Check: `node tools/check_turns.js`.

### Delete in both modes, no T-pose while dressing (owner reports, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "the delete keyboard key no longer removes them"; "the model constantly snaps between T-pose and the adjustment".
- **Delete:** Select picks creatures in Scene mode too, but there the key only knew built things. `dm_mode.gd` asks `selection` / `picked_players` first when nothing built is picked, also for Edit > Delete.
- Foundry throws after deleting a token when no map is drawn (`canvas` is null), which is always so in the bot's page. Every `deleteEmbeddedDocuments("Token", ..)` has to swallow that when the tokens are gone, or what follows never runs. `tools/stand_in.js` throws the same.
- **T-pose:** a changed look is a new model, and a new skeleton is drawn once in its rest pose before its animation starts. `avatar.gd _use_model` puts it into the pose of the one before at once. Anything else that swaps a model has to do the same.
- Checks: `tools/check_laid.js` (Delete), `tests/moves_check.tscn` (look changes).

### Attacks on characters, order of rolls (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "In Morkborg, all attacks on players automatically hit, and players must roll Dodge to prevent taking damage entirely. Then their armor"; "Hit always rolls before damage."
- `rules.js hasHitRoll`: only attacks on creatures have a roll to hit. Whoever attacks a character (also an NPC that is a character in Foundry, and other players) rolls nothing before the dodge.
- Areas: everybody dodges or is rolled for first; the damage is rolled for the first one hit and counts for all (`blasts`). A bomb or power used on an area asks what its die is for (damage, heal) before it is rolled.
- Check: `tools/check_area.js` (needs a screen).

### The rules bot comes back by itself (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "I get the banner, but the rules bot never restarts automatically. There's also no escape - relog option for the DM"; "The GM client is constantly losing Foundry connection ... Meanwhile, the Player client runs happily on."
- **The false alarm:** a GM in a scene without a name gets no positions, so nothing was heard for 8 s. The bot now answers every `here` at once (`onMessage`, outside the queues). Silence alone must never be taken for a lost bot without having asked.
- `bot_runner.gd` keeps the bot running once it was in Foundry (`starting_again`, 2 to 30 s between tries; not after exit code 3 = another world). After 90 s without an answer, while Foundry itself is heard, `main.gd` restarts it.
- Every start of the bot has an id (`BOOT`, in the message `system`). `started {boot}` goes to all when it is ready, and to whoever says `here` without having joined; clients that joined an older one join again (`_join_anew`) and stay in their scene.
- `comeBack`: what was asked of Foundry's page just before a drop is never answered, so `install` can be cut short.
- Fights go on too, see "Fights go on after the bot is started anew".
- GM: File > Leave game...
- Check: `node tools/check_reconnect.js` (`ONLY=quiet` = only the false alarm).

### Bot and GM join apart (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** joining "should not automatically begin ... until the GM clicks the button"; "a 3-way toggle to only have the bot join, join without the bot, or do both. It should default to both."
- `main.gd gm_who` ("both", "bot", "gm"), always "both" when the window opens. The button asks Foundry anew who is logged in (`_gm_join`), as the window may have been open for long.
- The GM without a rules bot (`_enter_alone`) is in the GM view as after a lost one: `join` is asked again and again, and what was made is stored once one is there. `dm_mode.gd names_known`: until the list of scenes has come, a save waits, or it could replace a scene of the same name unasked.
- File > Launch bot starts it from inside the game. A bot started here ends with the game.
- Check: `node tools/check_gm_join.js`.

### Creatures on the floor, not under it (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** creatures from Fill the scene "are often placed under the world". Houses on a hill stand at heights of their own; `ground_at(p, 0)` finds nothing below their floor and answers 0.
- `dm_mode.gd floor_for(p, level)` is the height for whatever is put down without having been seen there; `_creature_spot` = the floor seen under the mouse. New ways to place creatures use one of them, never `view.edit_level`.
- Random places are clear of walls outdoors too (`free_cells`).
- Check: `godot --headless --path client res://tests/stand_check.tscn` (`-- --file=<scene.json>` for a scene of one's own).

### NPCs own money and trade when asked (owner reports, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "Why can't an NPC be given or own silver?"; "Players cannot initiate trades with NPCs."
- Money: Mörk Borg's `creature` has no silver, and Foundry drops numbers a type doesn't know. Whoever has no such place keeps it in the flag `foundry3d.purse` (`core.js` `moneyAt`, `moneyOf`, `loot`). Read and write money only through these; `path` ("system.silver") stays its name in messages. The GM sees and changes it in Stats and items; Fill the scene gives it to the creature instead of laying it at its feet.
- Trade: E at a neutral or friendly creature (`tr` in positions); the GM answers for it, as for characters nobody plays; its owner needs no asking. Enemies aren't offered; Selection > Attitude changes that.
- Check: `node tools/check_trade.js`.

### Ten hotkey slots (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "hotkeys should go up to 0. No reason for them to stop at 6." Five on each side of the hit points, in `hud.gd` LAYOUT and Mörk Borg's `hud.json`. On a narrow screen the weapon, messages and roll question move above them (`UPWARDS`), unless the player placed those.

### Players choose animations (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "There should also be an animation selection, so players can manually choose an animation for their character to do." Q opens the list (`main.gd _open_acts`), and every entry can go on a hotkey (action kind `animate`). The list is `whole_moves.gd` MOVES, so new ones come by themselves.
- Only for show: also off-turn, never an attack. Those that go on (sit, dance ...) end when the character walks away, or the same one is chosen again.
- Message: client `my-act {act}` ("" = stop), for whoever they play; the rest is the GM's `animate`.
- Check: `node tools/check_animate.js`.

### Fights go on after the bot is started anew (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "A fight restarting on a lost connection is a BIG problem". Two causes: the bot had fights only in its memory, so every new start of it lost them; and a player who dropped on their own turn got their squares back (`main.gd`, `turn_walker` at joining).
- `rules-bot/keep.js` writes them to `fights.json` (per world) after every change and once a second (`bot.js keepFights`); `takeUpFights` brings them back once the characters are in: whose turn, what is used up, what Reset turn puts back, waiting turns, initiative still to be rolled, open questions (`flows.js save` / `restore`), attacks the GM can undo, and of the scene what scripts and players changed (`KEPT_OF_SCENE`: doors, sprung traps ...). So a fight also waits when the game is closed in the middle of it.
- Everything put on a `turn` is kept as it is, Maps and Sets too: keep it plain data. Promises and the like go into `PASSING`; a flow's own functions have to be made anew in `takeUpFights`.
- A fight ended in Foundry's tracker meanwhile doesn't come back.
- Known: a roll that was being carried out in the very moment the bot was killed is lost.
- Check: `node tools/check_fight_restart.js`.

### Character window (owner-approved menu proposal, built 2026-12-26, awaiting the owner's test)

- **This replaces the character sheet's and the player's character editor's window of earlier slices.** Of that proposal the owner approved only this and a way to hide creatures; nothing else in it.
- One window with tabs: C opens it, V goes straight to Look. Character, Items and Abilities come from the module's rule `sheet` (`summary`, `tabs`, lists of `items`; `rules-bot/systems/README.md`), Story and Look are the game's own. A new kind of thing on a sheet belongs in the module, not in `sheet.gd`.
- Look is still `look_editor.gd` in a panel of its own (`own`), at the right side of the window's place. For creatures it is as before, without the tabs.
- **Leaving Look (owner, 2026-12-26):** whatever leads away from a look that isn't saved asks first: Save, Don't save or Keep editing (`look_editor.gd ask`). Only when something else closes it (the player is put into another character) does it wait in `main.gd look_drafts`, one per character.
- `sheet.actions` = every button of all tabs, for hotkeys; only the open tab is built.
- **Story:** `rules-bot/story.js`. Who I am = the system's own field (`story` in `data/system.json`), My notes = actor flag `foundry3d.notes`. Texts carry whose they are (`of`), so they reach the right character also after a switch; what is being typed is never replaced. `base` = the texts the writer knew: if Foundry has another by now, the bot writes nothing (`clash`) and the player picks Keep mine or Take the other. Reset turn leaves the story alone. A player never overwrites a text with secret blocks, and what its links point to is only worked out if that player may see it.
- Messages: `item-read {itemId}` -> `item-text {itemId, list, first, last}`; `story-get` -> `story {of, who, notes, rich, fixed, list, first, last}`; `story-set {of, field, n, text, base, flat}` -> `story-saved {of, field, n, clash?, error?}`.
- Check: `node tools/check_character.js` (`SHOTS=<folder>` under `xvfb-run`).

### Windows settle before they are drawn (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The windows stutter and glitch every single time anything is clicked." The cause: windows took their size in `_process` from the picture before, so one or two wrong pictures were drawn after a click; lists were emptied with `queue_free` alone, which leaves the old rows in for one more picture; and Selection was emptied and filled again when the bot answered.
- `client/settle.gd`: whoever sizes or places windows gives that to `Settle.add()` instead of `_process`. It runs after everything else of the frame, and again until nothing changes. `Settle.after()` = once, for a window that has just been opened (`game_window.gd popup_kept`).
- Emptying a box: `remove_child` before `queue_free`.
- What waits for the bot keeps showing what was there before (or room for it) until the answer; "Loading ..." only after a second or so (`dm_mode.gd ability_cache`, `_show_sheet`, `dm_content.gd _had`).
- The tool strip is as wide as the wider mode needs, so Scene / Play doesn't move the windows; the side windows keep room for their scrollbar.
- Check: `tools/check_flicker.sh` compares every picture after a click.

### Groups for triggers, creatures that open no doors (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "create groups for triggers to apply black lists and white lists. For example, I would like to set the rats to run away from all entities not within the group "Rat.""; "enable or disable whether or not they go through doors".
- `rules-bot/groups.js`: groups = flag `foundry3d.groups` of the bot's user (id -> name); who is in them = the same flag on a creature's token or a character's actor. Everything that asks whether somebody is meant goes through `means` (kind, groups, not).
- By itself: `flee.from` "groups" with `groups` and `except`; `doors` 0 = opens none. Scripts: `player|enemy|anyone [NOT] IN "Rats" OR "Bats"`, `GROUP "Rats"` in place of a name, `SPAWN .. IN`. The settings of both are the GM's business: players never get groups.
- **Doors:** `pathfind.gd doors` = false searches only what is open now (layer CLEAR); whoever asks for a way has to set it (`nd` in positions and in `route-get`) and call `ready(tree, true)`. The bot stops them at doors shut meanwhile (`behave.shut`).
- Messages: GM `group-set {id?, name, who}`, `group-delete {id}`, `group-put {id, who, on}`; bot, only to GMs, `groups {scene, first, list, who}`.
- Check: `node tools/check_creature_groups.js` (`ONLY=select|flee|script|doors`).

### Every click shows its window (owner reports, built 2026-12-27, awaiting the owner's test)

- **Owner's words:** the context menu "is the single most important tool in the entire game and it keeps breaking"; it "should give FULL context of ANYTHING you ... click!"
- `picker.gd` alone decides what is under the mouse: enum SCENE, PLAY, CHARS, PLAYER. Never write another click test. Characters and bodies go before things; a cave's rock never hides them from the GM.
- `dm_mode.gd _watch_pick` shows Selection whenever something was clicked, however it was picked (`ui_panels.gd show_window`). A new kind of thing needs: `picker.gd`, `thing_card.gd` (`facts_of`, `kind_label`), and its line in `tests/click_check.gd`. For players also a button in `thing_window.gd` for each thing they can do with it.
- Built things in Play mode are `play_pick`, not `builder.sel`: looking at them changes nothing.
- Players never read hidden names, creatures' hit points, a script name or that a door is hidden there: `for_player` in `picker.gd`, `for_players` in `thing_card.gd`, `about-get` in `bot.js`.
- Marks, rings, labels and gizmo are on visual layer `ThingCard.MARKS`, one's own body on `SELF`; the picture leaves both out.
- The bar's menu Everyone lists all characters and creatures of the scene; a click picks one and goes there.
- Check: `tools/check_clicks.sh`, run by `build.sh` before every build. It needs `xvfb-run`.

## 14. Roadmap

Build order (set 2026-12-12; one step per build):

1. Walls block movement; small 3D model library (characters, enemies); movement animations. *(fifth slice)*
2. Enemy placement + duplication/generation; click-to-attack. *(sixth slice, plus less movement lag)*
3. Effect animations (arrows, bullets, waterfalls). *(seventh slice)*
4. Turn-based mode. *(eighth slice)*
5. Character sheet on hotkey. *(ninth slice, with a drag-and-drop hotbar)*
6. Triggers + checkpoints (auto-teleport). *(tenth slice)*
7. Scene builder usability *(fifteenth slice: shape rooms, line walls, doorways, roofs, skies, select/lock, bumpy caves, generated plants)*
8. Simple character editor (faces, clothes, weapons). *(eleventh slice; long-term: everything editable, for D&D/Pf2e too)*
9. Textures and low-poly objects. *(twelfth slice)*
10. Hotkeys/scripts as macros *(fourteenth slice)*
11. Sheet translator (PDF import) *(fourteenth slice; also Foundry and Alchemy JSON)*
12. Procedural generation

**Turn-based spec (owner, 2026-12-12):** started by triggers or a DM hotkey. Movement per turn = the character's speed, shown as a radius ring that shrinks as they move; when spent it disappears and movement halts. A player hotkey resets the whole turn: back to the start position, and undoes every action that turn (damage dealt and received, items or potions taken, and so on). Ending is not stated yet; assume a DM hotkey ends it unless the owner says otherwise.

**Fixed in the tenth slice:** effects now stack on a square; UI panels can be moved and hidden (owner asks, 2026-12-12).

**No fog of war** (owner decided: first person makes it pointless).

## 15. Open questions

- What ends turn-based mode? (Built: the DM's T key. Triggers could end it too, later.)
- Where the manual texture folder lives (the user guide refers to it).

### Doors / Windows tool (owner ask, built 2026-12-19, awaiting the owner's test)

- Build panel tool "Doors / Windows" (`dm_builder.gd`, tool id still `door`): Place = Door or Window. Door shape, frame and leaf, window shape and shutters now live in this tool (`dw_opts`, `Models.DOOR_KEYS`/`WINDOW_KEYS`), not in the wall kit options; wall restyles keep a wall's own door/window values (`_style(old)`).
- Style changes only affect what is placed next. A placed door isn't auto-picked; clicking a door with this tool picks it for type/lock/name only. Select + a picked door restyles it.
- Window: click a kit wall = a window in that kit section (scene `windows` [[x, z, level, "window.shutters"]], snapped to the section middle by `scene_view.add_window`; `_kit_run` swaps that section's lower piece for the window style's piece). Right click removes. Bot `cleanScene` keeps `windows`. Pieces may also carry `ws` (whole-edge window style via Wall style).
- Kit brick faces get the sill beam (`Models.lumber("sill")`, cut from Wall_Plaster_Straight_Base) when Support lumber isn't None.

### Character creation in the client (owner ask, built 2026-12-19, awaiting the owner's test)

- **Rules data:** `rules-bot/characters.json` (read on each use): per game system id (`default` for all) `playerType`, `npcType` and an optional `builder` = the system's own generator loaded from its files (`module`, `choices` = exported function returning a Map of groups or an array of documents, `apply(actor, doc)`). Mörk Borg's entry uses `scvm/scvmfactory.js` `findAllowedClasses` / `scvmifyActor`. No system names in code.
- **Players:** Character panel "Characters..." (`client/char_creator.gd`, Esc closes, frees the mouse): your characters (owned actors of the player type, plus the one named like your user) with "Play this character", and New character (name, any actor type of the system, "Start blank" or the system generator's choices). New = `Actor.create` from the system template, owner = the player, then `user.character` is set. Join now prefers Foundry's assigned character (if the user owns it), else the old name match; the token is found by linked actor id, then by actor name.
- **Switching:** see "Several characters per player". One new character per 10 s.
- **GM NPCs** (redone after the owner found it unintuitive; follows the usual VTT/editor pattern: Foundry's Create Actor dialog, TaleSpire's pick-then-click placing, then an inspector): **New NPC...** button in Main (Play) and at the top of the Enemies panel opens one dialog (`client/dm_npc.gd`): name, type (default `npcType`), attitude Friendly/Neutral (= token disposition), model, "Open the character editor after placing". Create and place makes the actor (folder "3D NPCs", flag `foundry3d.npc`), the next map click places it (Esc cancels), the bot answers `enemy-placed {ids}` and the character editor opens on it. If the edited scene isn't the shown one, the button reads "Show scene, create and place" and saves + shows it first (NPCs still belong to the shown scene). Placing still needs numeric `system.hp.max` (existing enemy rule).
- **Messages:** `char-options {npc?}` -> `char-options {npc, system, systemTitle, types:[{id,label}], defaultType, builder:{label, choices:[{id,name,group}]}|null, owned: the `party` list}`; player `char-new {name, actorType, choice?}` -> `char-result {text}` + `character-changed` or `playing`; DM `npc-new {name, actorType, attitude}` -> `npc-created {item}`; `enemy-place` -> `enemy-placed {ids}` to the DM.

### Random starting characters (owner ask, built 2026-12-23, awaiting the owner's test)

- (Re-rolls and replacing a living character: see "New characters, re-rolls, whose the creatures are".)
- Characters window, New character: the list starts on Random (drawn from the ticked choices of the system's generator, all at first), then every single choice, then Start blank. Mörk Borg's classless Adventurer is one of the choices, as in its own scvm dialog.
- A roll is a real actor (the system's generator needs one) with the flag `foundry3d.draft` = "<user id> <roll id>", also on companions the generator makes (hook `preCreateActor`). It belongs to nobody until the player takes it. The next roll, the player leaving, and the bot's start delete it.
- Players only get the actor types in `playerTypes` (characters.json; else `playerType`), no type choice when there is one; the bot refuses others. `notCreatures` = types left out of the GM's New creature.
- Messages: `char-roll {actorType, pool:[choice ids]}` ([] = all; the bot draws) -> `char-rolled {id, name, choice, health, tests, resources, items, companions, text}` (from the rules module's `hud` and the actor); `char-keep {id, name}` -> as `char-new`. `char-options` has `rolled` = the roll still open. Never name a message field `from`: it is the sender.

### Several characters per player (owner ask, built 2026-12-23, awaiting the owner's test)

- Whose a character is = Foundry's ownership of the actor (a creature: of its own token's actor), read once a second (`foundry.js parties`), so sharing in Foundry works too. GM: Selection > Give to player (`char-owners {userId or id, player?, on?}` -> `char-owners {list:[{id, name, active, on}]}`).
- **Bot:** `sessions` is keyed by user id for the character a player joined with, and by actor id for every further one (`extra`); clients see that key as `userId`. A player who is in another of their characters is an entry in `possessed`, the same as the GM's Play as. Use `isHere`, `playersOf(key)`, `isAway`, `playerIn`, `sendTo` instead of comparing user ids.
- **Client:** `possessing` is true for a player in another of their characters, with `is_dm` false: anything only for the GM's Play as must ask for `is_dm` too. `_send` adds `as` (token id of the one played, "" = the one joined with) to everything in `FOR_BODY`; the bot drops what was meant for the one just left.
- Messages: `party {list:[{actorId, tokenId, userId, name, type, dead, here, current, by}]}`; `char-play {actorId, tokenId, near?}` -> `playing {main, tokenId, enemy, ownerId, character, position, rot, vision, light, hotbar, reason}` and a `turn-state`.
- One player at a time per character; whoever joined with it gets it back. The last one played is kept in the user flag `foundry3d.playing` for the next join.
- Characters nobody is in stand still; following is for later.

### Editing creatures: stats and items (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** ability scores, items, armor and so on of enemies must be editable, not only looks and health.
- Selection > Stats and items... (Play mode) opens the sheet window as an editor (`client/sheet_edit.gd`), for the picked ones or all of their kind, players' characters too. It follows the selection.
- `rules-bot/stats.js` runs in the Foundry page: lists every field and item, merges several actors, writes Foundry's own data. "One" = the token's own actor (delta); "kind" = the base actor plus every placed token that had its own value. Names of placed ones stay.
- What a field is called, and which come first, is the module's (`fields`, `itemChanged`, `systems/README.md`); unknown fields still show under More fields.
- Mörk Borg fights use it: held weapon before own attack, worn armor and shield before the armor text, `creatureAbilities` (abilities change the DR of the character's roll).
- Messages: GM `stats-get {who:[{userId} or {id}], all, item}`, `stats-set {.., change:{op: set|add|new|delete|give, ..}}`, `stats-close`; bot `stats {who, all, names, kinds, fields, items, item, itemTypes, note, error, changed}`, sent again when Foundry changes. `content-list` echoes `for`.

### Gravestones for the dead (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/graves.gd` (child of the SceneView): a stone with the name near the scene's spawn point for every dead character of a player. Nothing is saved in scenes and nothing blocks walking. Every client works out the places itself; grave number n always gets place n, so they must follow from the scene alone (no random numbers, no player positions).
- Places: rows facing the spawn point with an aisle straight ahead, on ground one can walk to, away from doors, stairs and narrow ways; in winding places any free spot nearby; then the rooms behind doors that are not hidden or locked. Full = the rest is left out.
- Dead = the module's `fallen` says "dead"; its optional `who` (the class) is on the stone. A stone comes when the player has left the death screen or the character; hit points again take it away.
- Kept in Foundry: actor flag `foundry3d.grave` {n, how, gone}, bot user flag `foundry3d.graves` (off = false). `bot.js noteBlow` remembers who struck the last blow; deaths by hand in Foundry have no "Killed by".
- Messages: `graves {on, first, last, list:[{id, n, name, what, how}]}` in parts under 60 KB; GM `graves-set {on}`. Taking stones away: "Clean up".
- The stone is the game's own object "gravestone": the bundled library has none.
- The portraits (`party`) leave out the dead, except the one the player is in; the Characters window lists them under "Dead".

### Clean up (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "How do I get rid of old tomb stones and characters? They're quickly building up." World in Play mode > Clean up...: `client/clean_up.gd` lists all characters of the player types (nobody's too), gravestones, and bodies of all scenes. Nothing is ticked at first; the living are never part of "Remove everything dead".
- Removing a character deletes its Foundry actor for good, with its gravestone, body and any copies placed as creatures. Only ever on the GM's yes; nothing may clean up by itself.
- `rules-bot/cleanup.js` lists and deletes; `bot.js cleanUp` first takes a character out of its scene, its fight and whoever plays it. Its connected player goes on with their assigned character or one named like them, else has to join again and gets the creation screen (`goOn`, also when the GM takes a character back). What died or came to life since the list was made is left alone.
- Messages: GM `cleanup-get`, `cleanup-do {dead, living, graves, bodies}` (ids; a dead character that still stands in its scene is the body "p:<actorId>"); bot `cleanup {list, first, last, text}`.
- Check: `node tools/check_cleanup.js`. Never try it on a real world.

### Combat rework, stage 1: roll prompts (owner ask, built 2026-12-22, awaiting the owner's test)

- Nothing is rolled for an attacked player any more: they are asked (dodge, then armor, Broken at exactly 0 HP), with Omens as further choices. No time limit. Several attacks queue, one question at a time per character.
- `rules-bot/flows.js` (core, knows no game system) runs a flow of steps; the module's `attack` / `flow` / `hurt` (`systems/morkborg/rules.js`, `data/omens.json`) say what to ask and roll. Interface 2, see `systems/README.md`. The old way (catching the system's attack and defence dialogs) is gone, and so is the need for its hit automation setting.
- Every attack is one path, whoever attacks whom: `startAttack` in bot.js. A character target dodges and rolls armor; a creature's armor is rolled for it. An attacking player's click is their attack roll; they are only asked when an Omen could change something.
- Questions go to the character's player and to a GM playing it (Play as). They come back after a rejoin, and wait if nobody is there.
- Characters can go below 0 HP (dead); exactly 0 is Broken. That counts for traps and the sheet too.
- Messages: `prompt {id, step, name, title, text, note, choices}`, `prompt-done`, `prompt-answer {id, step, choice}`, `waiting {scene, list}`, `rolls {scene, list}`, GM `flow-cancel {id}` ("Call off"; before any roll the attack isn't used up). `attack-result` now has `attacker` / `target` {userId, id, name} for every attack; `enemy-attack-result` is gone.
- Client: `client/roll_prompt.gd`; choices also on R F G H J K.

### Combat rework, stage 2: targeting (owner ask, built 2026-12-22, awaiting the owner's test)

- One way for everybody: any character or creature can be the target of any other, for attacks, scrolls, feats, items and a creature's special. Nothing is refused because of who it is.
- Player: click = target (`main.gd my_targets`, "p:<userId>" / "e:<enemyId>"), Shift + click = more targets, Esc or a click on nothing = none (`_clear_targets`); one that leaves the scene is dropped. A player as target has a blue name. The sheet's and hotbar's buttons use the targets; an attack takes the first.
- GM: select one character or creature in Play mode; the Enemies panel shows a button for everything it can do (`ability_box`); press one, click the target (Shift for several, "Use now" for nobody). "Attack..." and right click (go there and attack) stay.
- Scrolls, feats, items: the module's `use` flow. The module can't know whether dice in a text hurt or heal, so whoever uses it is asked: damage, heal or only a number. Powers roll Presence with Omens as choices.
- Messages: `sheet-action` and `act {by, ability, targets, light}` carry `targets [{userId} or {id}]`; `abilities-get {userId or id}` -> `abilities {userId, id, list}`; `hp-changed {attackId, attacker, names, list:[{userId, id, name, amount, hp, maxHp, dead}]}` to all, undone with `attack-undo`. A turn reset also gives other players' HP back.

### Combat rework, stage 3: distance, range, line of sight (owner ask, built 2026-12-22, awaiting the owner's test)

- The core only measures: 3D distance in squares and `scene_view.blocks_line` (walls, shut doors, and floors between storeys, on a line 0.9 above both feet; windows and lower walls don't block). It is sent as `light {a, b, los, dist}` with every attack and ability, one per target.
- The module decides (`range`, `attack`, `use` in `systems/morkborg/rules.js`; numbers and words in `data/ranges.json`: melee 1 square in a straight line, middle to middle, to a tenth; ranged 30, scrolls and feats no limit, `byName`, item flag `foundry3d.range`). A refused attack isn't used up. The client never refuses by itself.
- `client/reach.gd`: wording (in metres) and ring. Player: under the crosshair the distance to whoever is aimed at (else the target) and whether the weapon reaches; **no ring** (the owner took it for a world border, "extremely annoying"). GM: only while aiming an ability, its ring and the distance at the mouse.
- GM right-click attack: creatures that reach the player from where they stand attack from there, the others walk; one that shoots stops where it first can. One stopped on the way doesn't attack. Message `enemy-ranges {ids}` -> `enemy-ranges {list:[{id, range}]}`.

### Rolling for players, initiative prompts, who is in the fight (owner ask, built 2026-12-22, awaiting the owner's test)

- **Roll for them** (GM, on the "Waiting for ..." line; "Roll for everyone" when several wait): `flow-roll {id}` or `{scene}` -> `flows.push`: takes the plain roll of every question to the end, follow-ups such as Broken included, spends no Omens. A question that is no plain roll (`basic: ""` from the module, such as "does this hurt or heal") goes to that GM as well.
- **Tests for a player:** abilities `test:<ability>` with `alone` in the Enemies panel (character selected); everyone sees the result.
- **Initiative** is a flow too (`askInitiative` in bot.js, `own` steps, `keep` = no Call off). Party d6: one question to all players in the fight, each round, first answer rolls. Otherwise each player for their own character, once; creatures are rolled for by the bot. `turn.roll` = what is still to be rolled ("party" / "each"), `turn.asking` = the open questions; nobody has the turn meanwhile (`turn-state` with `rolling`). Next turn (N) rolls it for the players. No players in the fight: it is rolled at once.
- **Who is in the fight:** `turn-start {members:[{userId} or {id}]}`, `turn-members {add, remove}` (also while it runs or is paused; taking out whoever has the turn passes it on, taking out everybody ends the fight). Only the characters in the order are bound by turns (`turnFor`, `turnOf`; client: `turn_active` = a fight is on and we are in it). `turn-state` carries `order [{userId or id, name}]`. A player the GM took out stays out after a rejoin (`turn.out`).
- Triggers: `TURNS START` = the players and whoever set it off; `WITH ALL` or `WITH "Name" ...` adds creatures ("Skeleton Minion" = all of them, "Skeleton Minion 2" = that one), also to a fight that is on.
- Follows Foundry's tracker: characters enter and leave a combat one by one or by selection, players roll their own, the GM can roll for anyone.

### Tags for textures and objects (owner ask, built 2026-12-22, awaiting the owner's test)

- **Owner's rules:** tags like Dolibarr, not folders: an item shows under every tag it has, tags nest without limit, everything editable, no caps or fixed lists; files and pack folders never move; the same in all worlds.
- `client/asset_tags.gd` (`shared()`): a tag = {name, parent, color, words}. Items (`o:<object kind>`, `t:<texture id>`) get tags live from keywords (whole words in label + file name + pack; `dead tree` = adjacent words, `candle*` = prefix, `-stump` = never; every item also has the word `object` or `texture`) plus hand changes: `add` and `off` (`off` beats keywords for good). Saved in `user://asset_tags.json` on the GM's computer.
- `client/default_tags.gd` is the starting tree: general keyword rules only, nothing that names an external pack. Hand-given starting tags for a library go in `<library>/tags.json` ({item: [tag ids]}); the external one stays out of git like the rest of that folder. The bundled one holds the tags of the Horror Texture Pack (Screaming Brain Studios, CC0; moved from the external packs to `asset-zips/` on 2026-12-22 at the owner's word).
- `client/asset_browser.gd` is the list in the Paint and Objects panels; `client/tag_editor.gd` is the "Edit tags..." window. In a panel with the list, let rows wrap (HFlowContainer, autowrap): a wide row pushes the tick boxes out of the window.
- **Importer** (`tools/import_assets.py`) reads .zip, .rar and .7z and names what it can't read. If a pack can't be read, that library is left as it was.
- Rigged models from packs the character editor doesn't use (animals, monsters, a chest) are listed as objects and stand still.
- **Models that name no texture** (built 2026-12-23, awaiting the owner's test): 85 .obj models (trees, plants, rocks, the RPG pack) showed white because their .mtl names no picture and no colour. The importer now takes the look from the .blend of the same name in the pack (`tools/blend_materials.py`), else from a picture of the pack that carries the material's name (`pick_picture`), and writes `<model>.look.mtl` beside the model; `auto_rig.gd _load_mtl` reads that before the .mtl. What it can't tell for sure stays plain and is named in `import_report.txt`. Pictures with see-through parts are cut out and seen from both sides. The .look.mtl is a file of its own, so players who already had the white model get it too.
- Pictures with see-through parts paint as solid pictures; use them as stickers.

### Music and ambience (owner ask, built 2026-12-22, awaiting the owner's test)

- (What plays is no longer kept in Foundry: see "The game plays the music itself".) `rules-bot/music.js`: `install()` runs in the bot's Foundry tab, watches the playlists and reports changes; `Music.run(what, arg)` = play, stop, stopAll, set, add, mix. Layer = Foundry's audio channel (music, or anything else = ambience). Files the GM adds go in the playlists "3D Music" / "3D Ambience" (flag `foundry3d.layer`).
- The bot's tab makes no sound, so it also does the end of a sound that doesn't loop (Foundry's `_onSoundEnd`, 1.5 s late so an open GM browser comes first).
- Messages: `mix {list:[{id, path, name, layer, v, loop, k, at}]}` to all on every change and to each client on join (k changes when a sound begins anew, at = seconds since then); GM `music-list`, `music-do {what, ...}`, `music-scene`; bot `music-list`, `music-changed {list, gone}`, `music-added {entry}`.
- Client: `mix_player.gd` (one AudioStreamPlayer per sound, see Fades), `sound_mixer.gd` (the Music window, see below), `sounds.gd open_stream` (cached through asset_cache; web addresses from playlists too, without our login). Buses Music, Ambient, Effects.
- Scene JSON `mix` [{id, s, n, l, v, loop}]: missing = what plays goes on, [] = silence. Starts on every Show to players.
- Uploads of pictures and sounds: no size limit of ours.
- **Fades (built 2026-12-23, awaiting the owner's test):** time = the sound's `fade` in Foundry, else its playlist's, else the GM's usual one (2 s; user flag `foundry3d.fade` on the bot's user). The usual one doesn't fade in ambience that plays once, nor any sound's own ending. `mix` entries carry `in`, `out`, `end` and `g` (seconds this change takes), the message `out {id: s}` for sounds it stops. Music that is still being downloaded: the old track plays on until it is there. `f3dMusic` calls run one after another.
- **Scripts:** `music.js parseMusic` reads `MUSIC`, `AMBIENCE` and `MIX` lines for triggers.js and macros.js; `bot.js scriptMusic` runs them. The trigger editor lists the sounds (`dm_mode.gd _on_template`). A name Foundry doesn't have is reported by Check script and Save; the trigger still runs its other lines.
- **Combat music (owner ask, built 2026-12-23, awaiting the owner's test):** a list {on, mode: shuffle|loop|once|one, list: [{id, s, n, v}]}: the world's = flag `foundry3d.combat` of the playlist "3D Combat"; a scene's own = scene JSON `combat` (without `on`), used instead. `bot.js combatMusic` (called by `broadcastTurn`) says for which scene's fight; `music.js steer` / `next` play it, from copies of the tracks in "3D Combat" (`c` in entries; left out of the pick lists), because Foundry's own modes would go on with the wrong playlist and never play "once". The next track starts one fade before the end of the one playing.
  - The music from before is kept with its place (`pausedTime`) and its ids in the flag `foundry3d.fight`, so it also comes back when the bot was stopped in a fight.
  - `judge`: any other music that starts, or the track being stopped, by whoever = their choice until the fight ends (`st.gone`). Showing a scene in a fight (`shown`) doesn't count: its mix's music comes after the fight.
  - `mix` has `soon`, the files of the next tracks, which clients fetch ahead. GM: `music-do {what: "combat", on, mode, list}`; `music-list` / `music-changed` carry `combat`.
- Checked for reuse: Soundscape (MIT, a Foundry module, unmaintained), Audio Console (GPL-3.0), Godot Sound Manager (MIT; ambience can't start at a position, so late joiners would be out of step). None fits.

### Music window: playlists (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "There's a LOT of buttons, but no clear way to create an isolated playlist, set its order, play the current playlist"; more than one track of music and ambience at once; Stop all must stop everything on the players' side; volumes must reach them; batch upload.
- One window for both modes; how it looks now: see "Simple Music window". A playlist's layer = the channel of all its tracks. Ways = Foundry's own modes: `hand` -1, `order` 0, `shuffle` 1, `all` 2.
- Playing from the window only adds. Only a script's `MUSIC`, a scene's mix and combat music take the place of other music. `music.js begin` = what changes for a playlist to play.
- **Stop all** = the bot's `hushed`, message `hush {on, cut}`: clients silence placed sounds, rain and trigger sounds (`scene_fx.gd hushed`, `sounds.gd hushed`, `stop_all`), and until it ends no trigger, macro or fight starts anything (`scriptMusic`, `combatMusic`). Ends with the GM's button, a shown scene or its mix. A new kind of sound in the game has to obey it.
- **Volumes** go out every 0.1 s while a slider is dragged (`music-level`, see below); for placed sounds `sound-level {scene, i, s, v}`, as the scene itself is only saved on release. Placed sounds play on when the scene's sounds are made anew.
- **Uploads** (`asset_upload.gd`, a queue): `asset-saved` / `asset-failed` carry `uploadId`; one bad file never stops the rest. `target` says where a file goes (`on_file`). Another sound of the same name gets a number, the identical one isn't stored twice (`foundry.js saveAsset`).
- GM messages: `music-do {what: list-play {id, with}, list-stop, list-new, list-set, list-delete, list-order, list-copy, remove, hush}`; bot `music-made {id, ask}`; `music-list` / `music-changed` carry `lists`, `music-list` also `files`. Scene `mix` entries may be `{p, n, l}` = a whole playlist.
- Reset triggers brings combat music back if a script had replaced it (`st.gone` = "script"), not if somebody else had.
- Godot's Tree doesn't always name the row under the mouse at a drop: work it out from `get_item_area_rect` (`_drop_on_tracks`).
- A game that stands still while joining hears `mix` and `clock` late: it then asks again (`time-get`), and of two starts the earlier one counts (`mix_player.gd`).
- Check: `node tools/check_music.js` (`SHOTS=<folder>` in a window: with real dragging). `tools/stand_in.js` = the stand-in for Foundry, the whole bot and the real game, shared with `check_creation.js`.

### Simple Music window, volumes for everyone (owner ask, built 2026-12-24, awaiting the owner's test)

- The everyday view shows only what is needed 90 % of the time: playlists left, the picked one's tracks right, on top the volumes for everyone, Stop all and, in Scene mode, one playlist each for music and ambience (scene `mix`). The rest is under a "More". The window is wide and opens floating (`ui_panels.gd` WIDE).
- `client/sound_picker.gd` ("Add sounds..."): every sound file in Foundry's data folder, in a playlist or not (GM `sound-files` -> bot `sound-files {list, first, last}` bit by bit; `music-do {what: "list-add"}`).
- **Volumes:** a track's own x its playlist's (playlist flag `foundry3d.level`) x the GM's for everyone (flag `foundry3d.levels` on the bot's user, message `levels {music, ambience, effects}`) x each player's own settings. GM `music-level {track | list | all, v}` goes straight to the players, outside the queue; Foundry gets it once the slider rests (`music.js level`, `keep`).
- **Volumes the owner asked for (built 2026-12-25, awaiting the owner's test):** what is heard = global x scene x playlist x track x the player's own settings. All of them stand in sight in the Music window, in both modes. Scene: JSON `vol` (missing = 1), message `scene-level {scene, kind, v}`, heard at once and saved with the scene. A track's slider is drawn in the list's last column (`sound_mixer.gd _draw_track_level`, `_slide_tracks`): real sliders for hundreds of tracks would be slow.
- **Rain and wind of the weather** play beside all playlists, so turning a rain playlist down leaves them as loud as before (the owner took that for a fault). Their volume (weather key `v`) is therefore set in the Music window under AMBIENCE and no longer in World (above 100 % can be typed, as everywhere it could before); `scene-level` kind `weather` = the scene's own, `weather-now` = what the GM or a script made of it. A new kind of sound without a playlist needs its volume there too.
- **Foundry's audio lock:** nobody ever clicks in the bot's page, so Foundry's `_createSound` threw "You may not call ... until after game audio is unlocked" in the middle of updates. `install()` replaces `sync`, `_createSound` and `load` of PlaylistSound there: that page makes no sound anyway.
- **At volume 0 nothing plays** (`sounds.gd silent(bus)`): music and ambience come in where the others are when the volume is up again (`mix_player.gd _quiet`), placed sounds and rain begin again, a trigger's sound is left out. New kinds of sound have to ask it too.
- A player whose own volume is at 0 is told once (`main.gd _tell_muted`); the GM sees it in the window with "Turn it on".
- In the check, songs end when they really do: compare what is heard with what plays now, not with the song from before.

### The game plays the music itself (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The audio should be a client playlist, not a direct stream from Foundry. It'll be smoother and more reliable that way."; "Why would I ever want to control from Foundry? That has NEVER been the case for anything." This replaces "Foundry's own playlists are the only state" and the end of sounds of the sections above.
- Foundry keeps the files, the playlists and their settings. **What plays is never written there**: it is the Map `on` in `music.js install()` (id -> {t0, w, v, loop}), kept in `rules-bot/music.json` per world. `still()` switches off whatever somebody starts in Foundry. Never set `playing` on a PlaylistSound.
- A scene's mix, combat music and scripts have their own volume and loop in `on` while they play (`v`, `loop`); the track's own in Foundry stay as they are.
- `mix` entries carry `v` (track), `lv` (playlist) and `next` (up to 5 tracks to come). Clients read the next track 15 s ahead and go on to it by themselves, exactly at the end; the bot does the same at that moment. So music goes on without the bot.
- The same file goes on when the scene changes, whatever playlist it is in there: `does.mix` in music.js keeps the place, `mix_player.gd _settle` keeps the player.
- **Volumes:** track x playlist x scene x everyone's (Master, and one per kind) x this computer's own, all worked out in `client/volumes.gd`. A new volume goes there. `levels` has `master` too.
- Checks: `node tools/check_playlist.js` (a muted GM and a player at full volume), `check_music.js`, `check_reconnect.js`. The first two use `tools/stand_in_music.js` = Foundry's playlists.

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

### Reset triggers (owner ask, built 2026-12-23, awaiting the owner's test)

- `bot.js resetTriggers(sc)`: the scene as it was when first shown. Everything a script can change in a scene has to be put back there: a new script action that lasts needs its line in it. Not touched: players (place, HP, items), creatures the GM placed (only put back where a script moved them from, unless the GM has moved or played them since: `sc.movedFrom`), items lying about.
- Script-made creatures have the token flag `foundry3d.spawned`, so they are found after a restart too. A fight a trigger started has `turn.trigger` and ends (the client asks first); one the GM started goes on. Whoever stands in a zone has to come in anew. `sc.musicBefore` = what played before the first script changed it; the scene's own mix wins.
- `client/trigger_reset.gd`, twice: Trigger zone's Tool settings and World in Play mode.
- Messages: GM `triggers-reset {scene, id?}` -> `triggers-reset {scene, text}`; bot `trigger-state {scene, ran: {id: {n, spent, who}}}` to GMs who view the scene; `turn-state` has `trigger`.

### Clutter lists and styles (owner ask, built 2026-12-22, awaiting the owner's test)

- **Owner's rule:** nothing the generators place is fixed in code. `asset_roles.gd` ROLES and THEMES are only starting data; the GM edits everything in the Clutter window (`client/clutter_editor.gd`, "Edit..." beside Clutter style in the Generator). On screen a role is a "clutter list", a theme a "clutter style".
- Saved at once in `user://generator_themes.json` (all worlds, on the GM's computer), laid over the shipped ones by id; ids never change, names are labels. `gone` = shipped ones the GM deleted (can be restored). The first change to a shipped one copies it whole, so updates to it no longer reach that GM until Reset.
- A list = tags (live, `asset_tags.gd`) + name parts + objects by hand, minus `off` (taken out by hand, stays out); `w` = how often per object. A shipped list's `fallback` (used without the library) becomes an ordinary object at the first edit.
- Places (SLOTS) now include `house` and `cave`, the same as `inside` until a style has its own. Entries: list id, or `kind:<kind>` for one object; `walls` holds wall styles (`pick_wall`).
- Nothing edited = the same map for the same layout number as before; keep the order of random draws in `pick` / `pick_wall`.
- Shipped generator presets can be deleted and restored too.
- **Lights:** "Objects that give light" in the same window, set under the picture; saved as `glow` in the same file. `scene_view.light_of(kind)`: the GM's own setting, else the scene's `propLights`, else `shipped_light`. Only what differs from the shipped lights goes into the scene (`propLights`), which is how players get it. No limit on lights or sounds per scene; how many shine at once is each player's graphics quality (`scene_fx.gd` MAX_ON).

### Structure panel tidied (owner ask, built 2026-12-22, awaiting the owner's test)

- One wall type choice: Plain, Rough (cave), Village kit (`dm_builder.gd wall_type`). It starts on Plain; the last choice for new walls is kept in `user://new_walls.json`. The kit used to be ticked by default and silently switched Roughness off.
- `_show_parts` (every frame, only when something changed) shows the settings of the tool in use and nothing else. A new setting goes in the part (`parts[id]`) of the tool that needs it.
- With walls picked by Select the same controls show and change those walls (`_sync_controls`, `_apply_look`): only the setting that was touched, on every picked wall. What new walls get is kept aside (`new_look`) and comes back when nothing is picked.
- Hide above is only in the top bar. "Wall type" of a section (opening, window, glass...) is now "Section type", as in the Selection window.
- Number fields: the arrows step inside a usual range, any number above it can be typed; the lowest is 0.01 where 0 can't work.

### Stalagmites, stalactites, cave columns (owner ask, built 2026-12-23, awaiting the owner's test)

- Kinds `stalagmite_gen`, `stalactite_gen` (mount "top"), `column_gen`: `bumpy.gd stone(kind, seed)` makes the mesh, its walking box and its radius along the height, cached per seed. The generator uses 40 seeds, so meshes are shared.
- No own texture = `scene_view.stone_spec`: the nearest wall's paint, else the room's wall texture, in the wall's own world-placed material. They follow a repaint and a move.
- Any object can be stretched in height: `v` (`stretch_prop`), scene JSON prop index 17, Selection > Height in metres.
- Standing ones block walking from `STEP_UP` high; sight and light where they are at least 0.4 wide at the height of the line (`_stone_between`).
- Generator: `dungeon_gen.gd _drip`, clutter place `drip`, numbers `drip_density`, `drip_size`, `drip_height`, own random numbers (the rest of a layout number's map stays the same). Ways between chambers (`lanes`), slopes, spawn and stair wells stay free.
- Check that faces and light point outwards: `godot --headless --path client res://tests/stone_check.tscn`.
- Also fixed: bumpy ceilings and floors of big caves had flat patches (`_split` gave up early) and ceilings were lit wrongly (both sides shared normals).
- `_wall_gap` looks at nearby objects only (`_props_near`), so hundreds of objects don't slow walking.

### Dice log (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** the dice were never displayed; a proper log of tests given and their results for everyone, and the GM can disable public display of any roll.
- The log is Foundry's chat. `foundry.js installRolls` (hooks in the bot's tab) sends every message with dice to `bot.js onRoll`; `foundry3dRolls.job` runs whatever rolls, one at a time, puts the dice on cards that lack them, and whispers hidden ones to the GMs. **Everything in bot.js that rolls goes through `withDice(F.x, arg, {hidden, name})`**, never plain `foundry()`: otherwise it can't be hidden.
- Messages: `roll-log {list, fresh, start}` (public to all; hidden only to the GMs or whoever Foundry's whisper names, with `recipients`), `roll-gone {id}`, `rolls-hidden {on}` and `system.hideRolls`; GM `rolls-hide {on}` (default, kept as a flag on the bot's Foundry user), `flow-hide {id, on}`, `roll-hide {id, on}`. The old `rolls` and `macro-result` are gone. Joining sends the last 300.
- Hidden = no dice, total, target number or outcome for players (`whatIsSeen`, `sendWaiting`); hit, damage and HP still show. The one who rolls reads "Only the GM sees this roll."
- Client: `client/roll_log.gd` (see `docs/map.md`); new rolls stand top centre for a moment; on the player's screen without a box, so the HUD keeps its look (owner, 2026-12-23). Words for the log come from the rules module (`systems/README.md`, "The dice log").
- Morale rolls used to be whispered; now they follow the switch like all others.

### Chat and dice (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "A dice window for everyone: buttons d4 to d100 or a typed formula, with secret rolls to the GM. Text chat, whispers, and roll tables. All through Foundry's own rolls, chat messages and roll tables."
- `client/chat.gd` is in the player's window (T, `roll_log.gd`) and in the GM's window `dm.chat` (both modes). What people write comes through the dice log's own hooks (`foundry.js installRolls`, entries with `chat: 1`), so what is written in Foundry's browser shows too.
- `rules-bot/chat.js`: commands (Foundry's), and what runs in Foundry's page. Messages are made in the player's name: `withDice(.., {as: {author, speaker, whisper, blind}})`.
- Whispers only go to those Foundry names; a GM who isn't named doesn't get them. Texts people wrote aren't searched for hidden creature names, only the speaker's name is.
- Messages: `chat-say {text, whom}`, `dice-roll {formula, show: all|gm|blind}`, `table-list` -> `table-list {list, first, last}`, `table-roll {id, show}`; bot `chat-people {list}`.
- A text field anywhere stops all hotkeys (`InputActions.is_typing`), F1, F2, F4 and Ctrl+N/O/S too (owner, 2026-12-24). `node tools/check_keys.js` presses every key in every field and looks for keys used twice.
- Check: `node tools/check_chat.js` (`SHOTS=<folder>` under `xvfb-run`). Not tested on a real Foundry: messages in another user's name, real tables' cards.

### Handouts (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "The GM shows a picture or text to all or chosen players, and players can reopen what they were shown. Uses Foundry's own journals and their permissions."
- No list of our own: showing gives Observer on the entry or page, taking back removes it, and a player's list (N) is what Foundry lets them read. Permissions changed in Foundry count at once.
- `rules-bot/journal.js` runs in Foundry's page. It turns Foundry's HTML into blocks (heading, BBCode, picture); secret blocks never leave the bot for players. A new kind of page or tag goes there.
- Edit works only for plain ones (one picture, words without formatting: `f3dPlainPage`), so nothing written in Foundry loses its formatting. Pictures from the GM's computer lie in `foundry3d-handouts/`.
- The module's own journal entries (flag `logicFor`) never show.
- Messages: `handouts-get` -> `handouts {list, first, last}` (again at every change), `handout-get {id}` -> `handout {id, name, list, first, last}`; GM `handout-show {id, who: "all" or [user ids], on}`, `handout-edit`, `handout-save`, `handout-delete`; bot `handout-shown {id, name}` to players, `handout-done`, `handout-saved` to the GM. id = "<entry>" or "<entry>.<page>".
- Check: `node tools/check_handouts.js`. Not tested on a real Foundry. PDF and video pages only say that they need Foundry; journals in compendiums aren't listed (import them first).

### Trading (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Players give or swap items with each other, reusing the window for looting bodies. Items really move between the Foundry characters, and never get lost or doubled if someone disconnects halfway."
- E in front of another player's character (`main.gd _trade_near`; doors, items, bodies and USES zones go first). The question is an ordinary `prompt` with an id below 0. `client/trade_window.gd` is made of the parts of `loot_window.gd`. A gift = the other one gives nothing. A character of one's own that nobody is in agrees to everything.
- `rules-bot/trade.js`: open trades live only in the bot, nothing moves before both have agreed to the same state (`v`). Then `move` works everything out, writes down how it was (flag `foundry3d.trade` of the bot's user), and moves it. Any failure, or the bot being stopped, puts all of it back from there (`repair`, also at the bot's start). Anything new that moves things between characters should go through `move`.
- While it moves, the other player's messages wait (`alone`). Items and money are those of the module's rule `loot`.
- Reset turn: the same trade the other way round (`trades.back`); if that can't be done any more, the trade stays and the snapshot of the turn is changed to match (`keepIn`). After a trade an import can't be undone.
- In a fight: on the turn of one of the two.
- Messages: `trade-ask {who}` -> `prompt`, `trade-asked {text}`; bot `trade {id, v, seq, ok, with, mine, theirs, note}`, `trade-closed {text}`; client `trade-offer {id, seq, items: {id: n}, money: {path: n}}`, `trade-agree {id, v, on}`, `trade-close`.
- Players can ask neutral and friendly creatures too: see "NPCs own money and trade when asked".
- Reset turn: a trade that can't go back stays, and what it gave away of things looted that turn stays away from the body and the floor too (`trade.js stayGone`).
- Check: `node tools/check_trade.js`. Not tested on a real Foundry. `node tools/check_together.js` checks trading with looting, a fight with chat, the clock with soft edges, and late joiners with music.

### Log-in picture (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "A default picture on the log-in screen until the server is known. After the Foundry address is entered: the GM's own picture, else the system module's, else the default. The GM can replace it inside the game, and players get it from Foundry automatically."
- `client/splash.gd` (`main.splash`) shows it behind the log-in panels. The world's own log-in picture set in Foundry (`background`) counts as the GM's too, after the one set in the game.
- The bot keeps `foundry3d-splash/<world id>.json` {picture, system} in Foundry's data folder, because players read it before they have logged in; the rules module's picture is uploaded beside it at every start (`shareSplash`). The bot never started for a world = only Foundry's own or the default.
- A system module's picture is simply `splash.jpg` (.png, .webp) in its folder. Mörk Borg's is made by `tools/make_splash.py` from CC0 pictures. Our own (`client/splash/default.jpg`) is the owner's picture (2026-12-25): never make or change it.
- GM: File > Log-in picture... (`dm_splash.gd`). Messages: `splash-get`, `splash-set {picture}` -> `splash {picture, usual, saved}`; uploads have the kind "splash" and aren't shrunk.
- Check: `node tools/check_splash.js`.

### Sight per wall section (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Beside the existing Light and Sound settings, add Sight: whether targeting and attacks pass through. Invisible walls let them through by default. Walking stays blocked as it is."
- Piece key `vb` (as `lb`, `sb`); types in `scene_view.gd SIGHT_PASS`. This is new for existing scenes: attacks now go through invisible walls that have no setting of their own.
- `blocks_line` asks the walls themselves (`wall_parts`), so a setting counts at once; `segments` are only for walking now. It is the only line-of-sight check there is: the bot knows no walls, its answers come from the clients (`los`, `route`).
- Whoever has to walk there must not be judged by `blocks_line` (`main.gd _spot_beside` uses `slide_move`).
- Also fixed: Light and Sound set on a plain wall did nothing until something else was changed.
- Check: `godot --headless --path client res://tests/sight_check.tscn`.

### World clock (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Runs on Foundry's own world time, so other modules see it. The GM can set it, pause it, choose its speed, or let it follow real time. Sky and overall light change smoothly between day and night, along curves the GM can edit. Off by default and switched on per scene."
- `rules-bot/clock.js`: the time is Foundry's `game.time`, always written with `advance` (never `set`), so what others add is kept: once a minute of the world, at most once a second, and at once when the GM changes it. How it runs and the curves = flag `foundry3d.clock` of the bot's Foundry user.
- A scene follows it with `sky.c: 1` (World > Time of day); missing = as before. `sky.h` = a fixed hour, never both. Rules (who is seen in the dark) still go by the scene's Lighting, not by the clock.
- Client: `view.clock` (`world_clock.gd`) carries the time on between messages and glides 1.5 s when it is set; `scene_sky.gd _process` makes the sky anew only when a difference shows (0.4 ms). Its usual curves look like the fixed hours.
- GM: `dm_clock.gd` in World (always in Play mode, in Scene mode when the scene follows it), curves in `day_curve.gd`.
- Triggers: `WHEN time 18:30` (every scene players are in, whether its sky follows or not; also when the GM moves the time forward past it, once however far; never backwards), `IF time 18:00 TO 6:00`.
- Nothing here stops it in fights or while Foundry is paused. Another module that also makes time go by itself adds to it: use one of them.
- Messages: `clock {t, hours, mins, secs, run, speed, sky, light}` to all on changes and to whoever joins; GM `clock-set {run, speed, sec | add, sky, light}` (null = the usual curve).
- Checks: `node tools/check_clock.js`, `tests/clock_check.tscn`.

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
- Check: `tests/gizmo_check.tscn` (`xvfb-run`; `-- --axes` lists the Library's objects with turned axes).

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

### The GM moves players' characters (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "I need to be able to manually move player characters around as the GM." Play mode, Select: like creatures. Drag = put there at once (through walls, onto the floor the mouse is on); right click the ground = walk there. Also several, mixed with creatures, on anybody's turn, whether the player is connected or not.
- `dm_mode.gd`: `picked_players` beside `selection` (creatures); `selected_player` is only set while no creature is picked too. Shift + click and the box pick both. Creatures land on squares, players exactly where they are dropped.
- Messages: GM `player-move {userId, x, z, y, scene}`; `enemy-orders` may hold `{userId, from, path}`.
- **Walking:** `bot.js leadPlayer` takes the steps in the player's place, ten a second, as `path` with `led` (1, or 2 = the last): doors, triggers and checkpoints work as when they walk. It costs no movement and counts as the new place for Reset turn. Meanwhile the bot ignores what their client says about its place, and their client (`main.gd me_led`) follows the same steps; they can look around, not walk. `jumped()` ends a walk: every way of putting a character elsewhere has to call it.
- Check: `node tools/check_moves.js` (`SCREEN=1` with a screen: also looking around while down).

### Lootable bodies (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "Never despawn bodies! Let them be reminded of the corpses they leave behind!" Nothing but the GM's Delete (and Reset triggers, for creatures a script made) removes one. Never add a clean-up.
- E at a body = `client/loot_window.gd`: Take, Take all. Items really move between the Foundry actors (`rules-bot/bodies.js body`), one take at a time (`bot.js openBody`), so nothing is ever handed out twice. In a fight only on one's own turn; looking is always allowed. A reset turn puts things back (`turn.player.bodyTaken`).
- What can be taken is the module's rule `loot` (`systems/README.md`, "Bodies"): items, and money kept as a number on the actor.
- A creature's token is its body. A player's dead character is one while it stands in the scene; when it leaves (new character, next scene) `leaveBodies` puts a linked token there, flags `foundry3d {enemy, body, scene, look}`. The same actor, so the same items. Anything that lists a player's characters by token has to leave out `flags.foundry3d.body`.
- Alive again: it gets up where the body lies (`raiseBodies`). Removed by the GM: actor flag `foundry3d.bodyGone` until it lives again.
- The dead are not in `positions` but in `bodies {scene, list, gone, all, first}`: everything when somebody comes to a scene, then only changes, always before `positions`. Bodies at rest are skipped in `main.gd`'s frame loop.
- E with a door, a laid item or a USES trigger at hand: that wins unless the body is looked at (`_body_near`), or a body in a doorway would block the door for good.
- Messages: client `body-look {who}`, `body-take {who, all | items, money}`, `body-close`, who = {userId} or {id}; bot `body {who, name, items, money, note}` (again when somebody else changes it), `body-closed {text}`.
- Check: `godot --headless --path client res://tests/body_check.tscn`.
- Known: each body on screen costs as much to draw as a living character.

### Any look for any creature, moves without a skeleton (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** creatures must be able to be given object images rather than the strict creature models; universal animations that need no skeleton, so they also work on flat images. The flat picture's place in the old Body list was "god-awful placement": the kind of look is now the first choice, above the tabs, and only what belongs to it shows.
- `client/look_kind.gd` = 3D model / Flat picture / Object, one control for the character editor, the Creature tool and New creature. A new kind of look is an entry there. "Body" is only the name of a part now; the tab is Size & shape.
- Look key `obj`: `asset:...`, a built-in object's kind, or `model:<id>` (a 3D file used as it is). With `turn`, `tip`, `lift`, `walk` (GAITS), `whole` (never its own animations). `client/object_figure.gd` builds it; how a kind was made to fit is kept in `user://creature_fits.json` and used for the next one (`look_for`). It has a box (`avatar.gd body_box`) instead of a body: clicks, outlines and portraits use that.
- `client/whole_moves.gd`: a move is an entry in MOVES (curves over time) and its name in ACTS in `triggers.js`. `avatar.gd play_action(id)` plays the model's own animation if it has one (`clips`, `words`), else moves the whole body (`pivot`). `keep_action` = until told otherwise.
- Messages: GM `animate {scene, who:[{userId} or {id}], act, keep}` ("" = stop); bot `act {.., s}` to all, kept ones as `ac` in `positions`. Scripts `ACT` (`parseAct`), also in macros for one's own character.
- Imported models may be of any size.
- Never name a new message to the bot like an existing one: its switch quietly takes the first (Animate was `act` too, and every use ended in "That character isn't in this scene").
- Checks: `godot --headless --path client res://tests/moves_check.tscn`, and `node tools/check_animate.js` (every way to start a move, on the GM's and players' screens).

### Own pictures for flat characters (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** players need a way to upload and select their 2D images without the GM having to log in to Foundry. Nothing for the GM to approve; the avatar in Foundry is left alone.
- Look key `pic` = a path in Foundry's data folder; missing = the avatar. `character_parts.gd clean` turns it into `art`, which is all that `flat_figure.gd` reads. `foundry3d-library/...` = a picture of the Library, taken from this computer if it is there.
- `client/pictures.gd` (`Pictures.instance`) sends and lists, `picture_picker.gd` is the window, both reached through `look_kind.gd`, so the character editor, the Creature tool and New creature have the same. Pictures are trimmed, shrunk to 1024 and sent as PNG with the uploader of textures (`asset_upload.gd`, kind "picture").
- They lie in `foundry3d-pictures/<Foundry user id>/`; the folder is the list, no other record. Foundry can't delete files, so there is no Remove.
- Messages: `asset-chunk` with kind "picture" from anybody; `pictures-list {source: uploads|actors|folder, dir}` -> `pictures {source, dir, list:[{p, n, d}], first, last}`. Players only ever get their own uploads.
- The character editor is on a layer above the GM's bars and opens clear of them: the tool strip used to take the clicks on Save.

### Several looks per kind of creature, drawn at random (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** any enemy a variety of art assets, one drawn at random; a toggle of 2D or 3D so they are consistent, and an override for a mix.
- The list is on the kind's base actor, flag `foundry3d.looks` {draw: 3d|2d|both, list: [{id, w, model, look, name?}]} (`rules-bot/looks.js`). Its first look sets `draw` to its own kind. Nothing that fits = the usual look.
- The bot draws, in `placeEnemies`, for entries with `draw`: placing, Place at random, SPAWN, duplicates of ones that drew. A new way to make creatures has to set `draw`. The result is kept on the token like any look, with the flag `drawn` (`dr` in positions), which Change look... clears.
- Client: `looks_window.gd`, opened from the Creature tool (`dm_content.gd`: with a list, "Random look" is on and hides the choice of one look) and from Selection.
- Messages (GM): `looks-get {who}`, `looks-change {who, change: {op: add|often|remove|draw, ..}}` -> `looks {who, name, draw, list, first, last}`, who = {type}, {ref} or {id}; `enemy-draw {ids}`.
- The built-in kinds' actors are made by `foundry.js kindActors`, at the first placing or the first look.
- Check: `node tools/check_looks.js` (own pictures too).

### Default look of a kind, changing several at once (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Save as default for this kind" beside Save: new creatures of the kind get the same picture or model, size, height and shape; with several looks it updates the one this creature has; placed ones only if a box is ticked. With several creatures picked only the values that were changed are applied, so each keeps its own picture.
- The default is an entry of the kind's list of looks; a kind without a list gets one with that entry. Token flag `from` = the entry a creature drew or was saved as; it stays after Change look..., so Save as default finds the right one (`looks.js asDefault`).
- `look_editor.gd touched` = what was changed since it opened; `over(own)` puts only that on another creature's look. A new control there has to add itself to `touched`, or it does nothing for the others picked.
- A creature without a look of its own starts as the model it stands there as (`avatar.gd look_of_model`), no longer as a random outfit.
- **One height for creatures:** the actor flag `foundry3d.height` (Selection > Height). A look's height goes there whenever it reaches a token (`bot.js bodyLook`), and its own is 50 from then on; the entries of a list and the editor have the whole height (`main.gd _npc_look`). Bodies of players' characters keep it in the look, as their actor is the player's.
- Looks of its kind: size, height and "Edit..." per look (`main.gd _edit_entry_look`: a figure of its own on a free spot).
- Messages (GM): `looks-default {save, id, look, placed, last}`, one per creature; `looks-change` op `look {id, look}`; `enemy-place` entries may carry `h`; `looks` has `art`.
- Check: `node tools/check_looks.js`, `node tools/check_creature_looks.js`.

### GM zoom without limits (owner ask, built 2026-12-23, awaiting the owner's test)

- The wheel goes from right in front of a small object to far beyond any scene. `ZOOM_LEAST` and `ZOOM_MOST` in `dm_mode.gd` only keep the numbers sane; never add a limit or a setting for one.
- Zooming in goes for what is seen under the mouse, at its own height (`_zoom_at`, `_seen_point`), so the camera ends up before it and never inside; zooming out brings the focus back to the build level.
- `lens()` = the camera's near and far for that distance, set by `main.gd` for the GM's own view only. Close up near shrinks; far out it grows, or surfaces flicker. Nothing may count on fixed numbers (`picker.gd` uses `camera.far`, `surface_hit` grows its ray).
- Far out the mist's tiles get bigger, not more (`scene_fog.gd _update_tiles`); the old ones stay until the new ones are made.
- Godot's `--headless` gives meshes no size: nothing can be picked with the mouse there. Tests of picking need `xvfb-run` (without drawing: `RenderingServer.render_loop_enabled = false`).

### Names and hit points of creatures (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** enemy HP being displayed "was explicitly requested against"; a toggle to show or hide names, and names of enemies hidden by default until the GM reveals them. Never put a creature's HP above it, for the GM neither, or in a text players get; the GM has them in Selection.
- All creatures start hidden, friendly and neutral ones too; players' characters and their bodies keep their names. Shown = Foundry's own token setting `displayName` (hovered by anyone, always for everyone). Token flag `foundry3d.unknown` = it was decided on; a token without it was never decided on in the game and gets hidden (`foundry.js startNames`).
- **No number, nothing above the dead (owner, 2026-12-26):** a hidden name is "Unknown Creature", always without a number. Nothing stands above dead creatures or characters; the one a player aims at shows its name, if it was ever shown.
- `rules-bot/names.js` is the one place: `bot.js send()` passes everything through it, so each player gets their own version, without hidden names and HP. A new message that carries a name, a text or HP of a creature has to be in its TYPES. Whoever plays or owns a creature knows both.
- Each version names who it is for (`to`, or `not` on one for all others), and the client ignores the rest. Whether Foundry really keeps the others' copies from a modified client is not checked.
- Messages: GM `enemy-names {ids or none = the whole scene, scene, on}`; `positions` creatures carry `u` (unknown) for players, `ns` (shown) for GMs. After a change everybody gets positions, turn order, log and questions anew.
- GM: Selection > Name shown to players, World in Play mode > Show / Hide all names; the bottom line's Names (`show_gm_names`) is only the GM's own view and doesn't count in Play as.
- Check: `node tools/check_names.js`.

### Stickers no longer hold up the mouse (owner report, built 2026-12-23, awaiting the owner's test)

- The cause: the preview was cut to the surface on every mouse move, up to 14 s each under a 3 m picture at a house or a tree. Now `sticker_cut.gd` (`Cut`) does it on a WorkerThreadPool thread, for the preview, placed stickers and loading. It gets copies of all it needs and must never touch nodes or the scene.
- `stickers.gd`: `_begin` starts a cut, `_go_on` takes it one step further, `_show` puts the mesh in the scene; `_call_off` ends one that is out of date. A sticker keeps its old mesh until the new one is ready.
- For one the GM is moving (`now`), `_rush` waits 2 ms; if that isn't enough, the stand-in shows (`_stand`: the picture thrown onto what the depth picture shows, same size, place and light, without the folds). Clicking keeps the one under the mouse with its cut (`keep`).
- `built(sticker)` tells that a mesh is ready; nothing may count on `pieces` right after `add` or `redo`.
- The cutting rules are unchanged: 320 stickers in a town and a cave came out the same to the last number.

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

### Skies, draw distance, landscape on the horizon (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "now that we have an infinite plane we need to build in paralax distance images. Trees, mountains, clouds, etc. These should be as simple as possible and obscured by the draw distance". Players only: the GM's view never fades.
- `client/scene_sky.gd` (`view.fx.sky`): the sky, the veil (one sphere around the camera that lays sky and landscape over what is far, by the depth picture) and the landscape (four strips on rings around the spawn point, so near ones shift more). At low graphics quality things only fade into the colour of the horizon.
- Skies are pictures (Library category "sky", CC0 panoramas from Poly Haven, or the host's own). Ambient light, sun and fade colour are read from the picture: no numbers per sky. With an hour, night and dusk pictures fade in and out around it: that is where a world clock can go in.
- Draw distance = Godot's own fog in depth mode (`scene_fog.gd _set_haze`), together with the scene's fog if it has some; `haze()` is what other shaders ask. A new shader that draws far things without Godot's fog has to use it. The camera's far plane follows (`far_plane`).
- Scene JSON `distance` {on, d, trees, hills, mountains, clouds, size}; props index 18 = always visible (its materials are drawn after the veil). No `distance` = an older scene: `sky_of` gives it the open sky if it says dark but has open land and no lighting of its own.
- New scenes and towns start with the open sky, dungeons and caves from the Generator with none, unless the GM chose another sky.
- Its shaders count in screen colours: give them colours as `source_color`, never linear numbers.
- `rules-bot/library.js`: sky and landscape pictures aren't shrunk for players, and file names may have spaces (they were refused).
- World window: each change of sky, hour and distance is one undo step (`dm._inspect_edit`).
- Checks: `node tools/check_sky.js` (every control, on the GM's and on a bare player's screen: `startGame(.., true)` = a game without the asset library) and `godot --headless --path client res://tests/sky_check.tscn`; both take pictures with `SHOTS=<folder>`.

### Orders for followers by mouse (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "Click to select your follower, then right click to move/attack. Advanced controls will still require direct control." So no more orders than these two.
- `client/follower_orders.gd` (`main.followers`): a follower picked is simply a target that is one's own. Message `party-order {do: "go" | "attack" | "ranges", who: [{tokenId or actorId, path, reached, light}], target}`; answer `party-ranges`. In a fight only creatures on their own turn; what they do by themselves afterwards isn't changed then.
- Check: `tools/check_followers.js`.

### Hauling, starting animals and carts, torches (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "Each vehicle needs to have 1 state toggle, and one state check. Hauled/Self Propelled, Rideable. Then ANY creature can haul any vehicle with that state." No size or strength checks, ever. A torch is a held item: no light without one equipped, never together with a bow.
- `rules-bot/riders.js` (its header explains the flags `foundry3d.ride`, `riders`, `hauler`) and `client/riding.gd` work out the same path for a pulled vehicle: change both together. It follows in the puller's tracks.
- Letting go is free. `bot.js handsFull` (every second) and `dropsIt` (at an attack) let go when something is in the hands again; what is in the hands is the module's rule `hands`.
- `rules-bot/companions.js` + `data/characters.json` "companions" = which starting items become animals or vehicles. Only for characters made in the game from now on; existing and imported ones keep their items.
- Cargo = items of the vehicle's own actor, moved with `trade.js move`, so Reset turn and a crash put them back. Messages: `cargo-look`, `cargo-move {id, way, item | money, n}`, `cargo-close` -> `cargo`, `cargo-closed`.
- Messages: `ride-set {ids, change}` from the GM or its owner, `haul-set {scene, id, by, gap}` (by "" = let go); positions carry `hl`.
- **Objects from Scene mode (owner ask, 2026-12-25):** "Vehicle or mount" on picked objects (`client/dm_object_ride.gd`) makes a creature of each (GM `object-ride {scene, objects}` -> `object-rode {scene, ids, objects}`), because objects can't move or hold anything. Same place, size, turn and texture (look key `spec`); the object goes as one undo step (snapshot key `ride`), and Undo deletes the creature. Actor type: `companions.vehicleType`. The vehicle settings show in both modes. Check: `tools/check_object_ride.js`.
- `vehicle_box.gd` is one set of controls for Selection and the sheet: never make a second one.
- **Torches:** see "Every item its own light".
- **Own seats (owner ask, 2026-12-25):** V > Seat while riding (`look_editor.gd _build_seat`), `seat-set {at: [right, up, back, turn]}`, kept in the vehicle's token flag `foundry3d.seats` by who they are, so it is remembered for each animal or vehicle; positions `rv.p`. While the character editor is open the camera is its own: nothing else may call `main._update_camera()` then (riding.gd did, and the picture jumped).
- **Weight:** a warning only, it never refuses anything ("the entire party mount an ultra-strong baby monkey"). `bot.js weigh` asks the module's rule `load` (riders' bodies, all they have, the cargo); the GM's "Carries up to" (`ride.c`) goes first. Positions `ld` [weight, most, unit]. Mörk Borg has no weights for bodies: those in `data/load.json` are ours.
- **Either hand (owner, 2026-12-25: "They should be mirrored and allowed in any hand"):** nothing may tie an item to one hand. Item flag `foundry3d.hand`, else the usual one; two one-handed weapons are fine. `character_parts.gd in_hand` mirrors the mesh itself (Godot doesn't light a mirrored transform); `mirror_clip.gd` makes the left-handed attack from the usual one, on any skeleton. Check: `tests/either_hand_check.tscn`.
- `itemChanged` and Equip share `takes` and `makesRoom` in Mörk Borg's `rules.js`; a torch takes a hand for attacks per turn too.
- Checks: `node tools/check_hauling.js` (two players), `node tools/check_vehicles.js`. `check_followers.js` failed on one step before this already.

### Opening screens, Reload scene, one Music window (owner asks, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** the opening options should "match the style of that opening page"; before a player has made a character the picture "should remain ... until they properly join the game"; "The music menu should be identical on both"; reload "just refreshes it as though the GM and players left then came back"; "Buttons labeled the same should have all the same views regardless of mode."
- `client/opening_look.gd` = the look of everything before the game. `splash/boot.png` has to be made anew from `default.jpg` if the owner changes that picture.
- `splash.hold`: the picture stays while a player has no character or no scene. An own scene picture for loading comes after that.
- `scene-reload {name}` (GM) -> each player in that scene gets `load-scene` with `reload: true` and downloads it again, without the kept copy. Nothing about the scene's state is sent anew except what everybody gets on coming in.
- Naming rule: `docs/ui-rules.md` 1. The list of new names waits for the owner; rename nothing before.
- Checks: `node tools/check_splash.js`, `check_reload.js`, `check_music.js`.

### New characters, re-rolls, whose the creatures are (owner asks, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "When the CHARACTER an NPC is assigned to dies or is deleted, that NPC must become unassigned"; "I shouldn't be allowed to create a new character while playing an existing character"; "Old characters should be automatically killed with their equipment being deleted by default. Unless the GM explicitly allows otherwise"; "Players shouldn't be rerolling characters in MorkBorg"; gravestones are "a MorkBorg function, not a built-in function".
- **Creatures** belong to a character: token flag `foundry3d.of` (JSON user id -> actor id) beside Foundry's ownership; `rules-bot/followers.js sweep` runs every second and frees those of the dead, `lost` brings them back when the death is undone. Whoever calls `charOwners` with `on: true` has to pass `character`.
- **New character** (`rules-bot/new_characters.js`): settings in the bot user's flag `foundry3d.gameplay` {newCharacter: ask|allow|keep|forbid, rerolls}. The bot enforces it (`need` in char-roll, char-new, char-keep). The old one is ended only in `enterNew`, once the new one exists. A new way to make a character has to go through `enterNew`.
- **No re-rolls:** the first roll is kept in Foundry (flags `draft`, `draftChoice`) until it is played. The usual setting is the module's (`rerolls` in `data/characters.json`), the core's is allowed.
- **Gravestones:** the module's rule `graves`; without it there are none and no tick.
- Messages: player `char-ask`; bot `char-rules {rules: {state, name, keep, rerolls, again}, text}`, also in `char-options`; the GM's question is an ordinary `prompt` with an id below -1e8; GM `gameplay-get`, `gameplay-set {set, player, on}` -> `gameplay`.
- Check: `node tools/check_new_character.js`.

### Generated carved caves slope (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "Rather than having proper stairs, can we build the cave itself as slanting, sloping, and looping? No stairs, just inclining terrain? Still conveniently smooth floors for play."
- `client/carved_gen.gd` plans the cave itself (it no longer copies the built cave's rooms): chambers at any height, tunnels as lines with a height for every point, then the rock's field from that. No slope steeper than GRADE, `CRUST` of rock between passages above each other. Of several candidates for each chamber the one with most crossings is taken. Built caves (`caves: built`) keep levels and stairs.
- Settings `climb` (squares) and `loops`; `levels` doesn't count for carved ones, old settings with several levels get a `climb` of the same height. The same layout number now gives another carved cave than before; saved scenes hold the rock itself and stay as they are.
- Where floors slope there are no storeys: `carved.gd levels()` starts a build level every `STOREY` (1.5 squares) of height. Whatever asks for a cave's floor or ceiling at the build level has to look up to that much higher (`stand`, `ceiling`, `scatter.gd _floor_y`).
- **Heights and widths (owner ask, 2026-12-25):** "a height variable the same way assembled villages have the size variable. So you can generate vaulted ceiling and narrow corridors on the same map." `height` and `hall_w` are averages, `h_vary` and `w_vary` how far they go up and down; lower limits only what walking needs (LEAST, half width 0.75).
- **Placing by clicking in caves (owner report, 2026-12-25):** everything goes to the cave floor seen under the mouse (`dm_mode.gd _place_point`, `_on_cave_level`), never to the build level's flat plane. Effects and the squares of zones and difficult ground keep a height there (`[x,z,h]`); the bot's `zoneUpdate` needs the height of whoever moves. Check: `tests/cave_place_check.tscn`.
- Too narrow or too tightly curved tunnels come apart in the walkable map: least half width 0.75, bends limited in `_fits`. `carved_ways.gd KNEE` stays.
- Where two parts of a cave's floor meet, `pathfind.gd` lays links every half square and leaves out those that lead through an object (`_stands_in`); an object there blocks both parts.
- Checks: `tests/carved_check.tscn` (slopes, both ways through every tunnel, rock between passages; `SHOTS=<folder>` with `xvfb-run` for pictures), `tests/ways_check.tscn -- --kind=carved`.

### Lights don't add up, objects without shadows (owner asks, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Light stacks, and it shouldn't. Just because you have two campfires within 10 feet of each other, doesn't mean the point between them is as bright as day."; "I need to be able to select individual objects to NOT cast shadows."
- The brightest light counts, on screen as in the rules (`light_at` always did). Godot draws each lamp on its own and can only add them, so each gives just its share: `client/lamp_share.gd` explains how. Red, green and blue are compared on their own.
- `light_specular` is the number of a lamp now; its bright radius is `LampShare.bright_of(lamp)`. A shader of our own that lamps shine on is made with `scene_fx.gd with_light()`.
- Each lamp near another has a small picture of how far it sees, made on another thread. A new thing that stops light has to be added in `lamp_share.gd _look_around`, or lamps behind it take light away on this side.
- The scene's base light and the sun still add to a lamp's light.
- Object key `ns` (props index 23) = casts no shadow, for lamps, torches and the sun. Selection > Casts shadows, for one or several.
- Check: `tests/lamp_check.tscn` (`xvfb-run`; `-- --time` = frame times).

### Which floor something is on (owner reports, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** in carved caves creatures and items "are always on the bottom of the world. X and Y position are perfect. It's the Z position that constantly breaks"; "When GM moving an creature or vehicle using the left mouse button, it shouldn't walk there like with the right mouse button, it should teleport there."
- **One rule:** `scene_view.gd floor_under(p, y, far)` says how high somebody or something at p stands, y = about how high. Never use `ground_at` for that: inside rock it answers the bottom of the world (only `can_stand` needs that). `spot_towards(from, to)` = a place beside somebody, never through a cave's walls.
- The bot knows no floors: `freeSpots` asks a client (`place-get` with `spots`). Whatever puts a creature elsewhere calls `creatureJumped`, which also sends `teleport` with the height to everybody; never send that message yourself.
- A creature whose place changed without a way (`enemy-path`) is put there; clients never let it walk straight, as that leads through rock.
- Loose things dragged with Select follow the cave floor under the mouse (`dm_builder.gd _on_cave`), copies keep their height above it.
- Checks: `godot --headless --path client res://tests/cave_move_check.tscn`, `node tools/check_cave_moves.js` (a new way to move or make something needs its step there).

### Game menu with every window (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "so players don't have to memorize hotkeys." Esc lists every window a player can open with its key, as set in Settings; a click opens it.
- A new player window needs its row in `settings.gd WINDOWS` and its line in `main.gd _toggle_window` (its hotkey goes through there too) and, if it can't always open, in `_why_not_open`.
- Check: `node tools/check_game_menu.js`.

### Picture browser everywhere (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The texture picking on the Selection: Object still opens the old list, rather than our nice texture/object picker."
- `dm_mode.gd browse(what, title, now, done, none, several)` opens the Browse window to choose a texture, an object or a sky; every single choice goes through it. In Selection's fields: a property of type String with the hint `texture:<name of none>` (`texture_field.gd`). Never a drop-down list of names again.
- Kept as they were, with Browse... in them: New walls / floors / objects (scale, turn and tint are there too), and the object list for creatures (it shows each one on the creature while you look).
- A laid item can look like any object: `look` = a built-in kind (as before) or `asset:...`, that one in its own size (`scene_view.gd _laid_model`, `bot.js laidLook`).
- Check: `tests/viewer_check.tscn` (`-- --only=fields`).

### Breathing and walking can be switched off (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The dynamic "breathing" animation is terrific for the unanimated models, but there's no way to disable it. Now I have carts that walk and breathe too."
- Selection > Breathes and walks, only for those that move by `whole_moves.gd`; Set for its kind = all of the same actor, new ones too. `rules-bot/core.js lively` decides: token flag `foundry3d.lively`, else the kind's actor flag, else on, but off for vehicles that are pulled or look like an object. Only what differs from the kind is kept on the token.
- Off = no breathing, no steps or hops, whatever "Gets along" says; attacks, falling over and Animate still show. Positions carry `nb: 1`. Messages (GM): `lively-set {ids, on, kind?}`; `enemy-place` entries may carry `lively`.
- Check: `node tools/check_vehicles.js`.

### Every item its own light, L equips the torch (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The light players shed should be based on the item that sheds it"; "Pressing L should automatically equip/unequip the torch, not just turn it on and off. By default, it should replace the left-hand item, with the player able to change this on the equip screen"; "Items that shed light should always display their light settings on the item select menu."
- Held or worn = lit; there is no lighting apart from that. `core.js lightSettings` is the one answer to what light an item gives (item flag, the GM's setting for that name, the module's `itemLight`, the plain torch); `foundry.js tokenTorch` puts it on the token (flag `foundry3d.itemLight` = given by the game), `bot.js heldLights` whenever an actor changed.
- By name: flag `foundry3d.itemLights` of the bot's user. Which torch and which hand: actor flag `foundry3d.torch`.
- Metres in items and messages, squares in `positions` (`lt`).
- Objects of the scene: `clutter_editor.gd keep_lights`, for the Clutter window and Selection.
- Checks: `node tools/check_hauling.js`, `tools/check_laid.js`.

### Ammo tracking (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Players should be prevented from firing guns and arrows unless they have enough arrows to do so. This should be a toggleable setting by the GM to enable or disable ammo tracking."
- All of it is in the rules module: `rules.js` `ammoOf`, `mustHaveAmmo`, `useAmmo`, words in `data/ammo.json`. The switch is Foundry's own `morkborg.trackAmmo` (on unless the GM changed it), shown through the module's rule `switches`, which any system can use for ticks in Settings > Gameplay.
- A refused shot isn't used up. Shots at characters cost ammo too (they never did, as nothing is rolled to hit them).
- Only weapons with "Uses ammo" count, as in Foundry. Creatures aren't refused.
- Check: `node tools/check_ammo.js`.

### Rename scenes (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "I don't currently have a way to rename scenes." File > Rename..., and Rename... in the Open window.
- A scene's name is its key everywhere, so everything that keeps one has to follow, in the middle of a game too: in Foundry `rules-bot/rename.js`, in the bot `callIt` (bot.js), in the clients `scene_renamed` / `_scene_renamed`. **Whatever keeps a scene's name from now on needs its line there.**
- Foundry can't delete files: the old one stays, marked as deleted, and its name is free again. Messages that still say the old name count for the new one (`renamed`, until another scene gets that name).
- Messages: GM `scene-rename {name, to_name}`; bot `scene-renamed {was, name}` to all.
- Check: `node tools/check_rename.js`.

### Set off gathers everybody (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "If players run off in totally random directions during a travel scene, they should all be coralled back to the road when the GM selects, "Head off"."
- `travel.js gather`: at Set off, whoever isn't with the group on the road is put beside it at once, connected or not, also creatures that follow a player or that one plays. The group is where those on the road are, else where most are. Other creatures stay (friendly ones within 12 squares come along, as before).
- Check: `node tools/check_travel.js`.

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

### Players can set off (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "There should also be a player option to "Head off." that the GM can enable or disable." Tick "Players can set off too" under Set off in World (Play mode); off at first; for the whole world (flag `foundry3d.playersSetOff` of the bot's user).
- Players press O while the party stands (`main.gd _may_set_off`); the hint on their screen says so. They can't stop it or change the speed.
- Messages: GM `travel-players {on}`; `travel` carries `p`; `travel-set {on: true}` also from players.

### Skies for day, dusk and night (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "I need to be able to decide what the different skies are for the 3 times, night, dusk, and day." World > Sky (the day), Sky at dusk, Sky at night; the two show only with a fixed hour or the world clock.
- Per scene: scene JSON `sky.dusk`, `sky.night` = "file:..."; missing = the usual ones (`scene_sky.gd NAMED`, `at_time`). Whatever picture is used at night is evened out around the horizon (`_evened`).
- Check: `SHOTS=<folder> node tools/check_sky.js`.

### Getting Better is given by the GM (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Get Better's should work similarly to Omens. Characters or entire parties can be given them by the GM, and the GM can set how many any given, or all character start with." The rolls are the Foundry system's own script (`actor/get-better.js`), never rules of our own.
- All of it is in the rules module (`getBetter`, `giveBetter`, words in `data/better.json`). Count: actor flag `foundry3d.counts.better`; missing = the number at the start (flag `foundry3d.betterAtStart` of the bot's user), so changing that also counts for characters nobody has touched.
- A scroll the script draws is only shown in chat by the system; `getBetter` listens to the table's `draw` meanwhile and gives it to the character.
- GM: Selection > Gets better (all picked), Combat > Party gets better, the exact number in Stats and items, the start in Settings > Gameplay.
- For any rules module: `gmRolls` with `party`, `creatureRolls` with `many`, numbers in `switches`, and `foundry3d.counts` = numbers that Reset turn puts back.
- Check: `node tools/check_better.js` (`MB=<source of the Foundry system>` = with its real script).

### Walk and run (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The current speed is good for running, but it should be half as fast for walking. Standard, shift to run." Walking 2 squares a second, with Shift (action `run`, changeable) 4 (`main.gd` MOVE_SPEED, WALK).
- While somebody runs, Shift means only that: `_unhandled_input` takes it off every key and click (`InputActions.without`), so 1 is still 1. Standing or walking, Shift + key is what it always was. Only Shift + Backspace (Reset turn) works in both. A new key with Shift needs nothing for this.
- Below 3 squares a second models walk instead of jog (`avatar.gd STROLL_SPEED`).
- Not changed: distances in fights, animals and vehicles that are driven (their own speed), drifting within the group on travel scenes, and creatures.
- Check: `node tools/check_walk.js`.

### Opened scenes start over what is built (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Loading scenes regularly throws the camera in a completely random location." Nothing had ever moved it: it stayed where the last scene left it, and on travel scenes it goes along with the party, thousands of squares away.
- `dm_mode.gd look_at_built()` = the view of every scene that is opened or new (not Reload scene); the build level starts at 0 again. `_built_box` leaves out a few things far from all others. A new kind of thing one builds with needs its line there.
- Shift+Home, or F with nothing picked, goes there at any time.
- Check: `tests/view_check.tscn` (`xvfb-run`).

### Ceilings can be clicked (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Ceilings are not selectable to texture replacement, or object placement." Paint only knew walls, floors and objects; with Roofs off (usual) the ceiling was missing from inside too; and looking up, placing gave up because the mouse was over no ground.
- Roofs off = hidden from above only: `scene_view.gd sees_roof(y)`, with `eye_y` = the GM's camera height (`look_from`). Whatever belongs to a roof asks that, never `roofs_visible` alone.
- `ceiling_hit` = the roof or ceiling a ray meets; `_paint_target` kind "roof". One texture for both sides (`r` of all rooms under it, as merged rooms share a roof).
- The camera can look up at something above it (`_turn_around`), never from under the floor.
- Check: `tests/ceiling_check.tscn` (`xvfb-run`, `SHOTS=<folder>`).

### Players place items (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** players "don't currently have a way to place torches in the world to help sight and navigation"; "The players should be able to place those items in the world, pick them up, move them, etc. using the same gizmo"; reach "should be somewhat generous".
- What a player puts down is an entry of the same list as the GM's laid items (`bot.js lootOf`), with `k, doc, by, who, lit` (`rules-bot/placing.js` explains them). `doc` = the whole Foundry item: it is either on the character or in the scene, through `trade.js safely`, whatever stops halfway. Never send `doc` to clients.
- Reach is a true distance from the body; the client only shows it, the bot decides. Not for the GM.
- **Every player within reach may move, put out or take whatever lies there, the GM's items too** (owner, 2026-12-26: a rule that only its owner may "breaks a core tenant"). Never build in a restriction for players that the owner didn't ask for.
- Whoever is played as a creature picks up items too (owner, 2026-12-27, about "Enemies don't pick up items.": "an infuriatingly pointless limitation"); they go into that creature's own copy of the actor (`bot.js giveTo`).
- `client/placing.gd` is also the owner of a second `dm_gizmo.gd` (what the gizmo asks of dm_mode.gd is listed at its end). If the gizmo needs something new from `dm`, it has to be there too.
- Light of a laid item: props key `shine` (`scene_view.gd _set_shine`, `gives_light`), from `lt` and `lit`; without `lit` an item shines as what it looks like.
- While something is dragged everybody sees it (`loot-at`, about 5 a second, not stored); `view.held` = what is being dragged on this screen.
- **Look and animation:** the GM's default counts by name, as light does: flag `foundry3d.itemLooks` of the bot's user. What shows: this very one's own (`own`), else its name's (`as`, never stored with the item), else as it was put down (`placing.js shown`). Without a default `usualLook` goes by words in the name.
- Reach: `foundry3d.gameplay` {reach} in squares, usual one `REACH`; players' games learn it with every `loot`.
- Library models face +Z, our own objects -Z (`resting.gd upright_on`).
- Check: `xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_place.js`.

### Throwing items (owner ask, built 2026-12-27, awaiting the owner's test)

- **Owner's words:** "Success, right in the center. Fail, up to 1 space away. Crit fail, up to 2 spaces away."; "This should also enable using thrown items as improvised weapons"; "If another creature is inadvertently hit by an object, all the same rules will be applied to that new creature, regardless of intent."
- `rules-bot/throwing.js` (its header explains all of it) and `client/throwing.gd`; the rolls are the module's `throwing` and `struck`. It lands through `placing.js drop`, so everything about laid items counts for it.
- It hits only where it lands, not on its way there (not decided by the owner; `land` in throwing.gd is the place).
- Only clients know the walls: `place-get` with `land` asks one where it comes down and who stands there.
- How heavy: by name, flag `foundry3d.itemWeights` of the bot's user, else by its weight. Distances: `foundry3d.gameplay` {throwFar, throwStrong}. `throwStrong` is off at first.
- The d4 for improvised weapons is not in the Foundry system; it is from Alchemy RPG's help page for Mörk Borg, in `data/throw.json`.
- A question a game asks itself, without the bot: `roll_prompt.gd ask_here`.
- Check: `xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_throw.js`.

### Logs that send themselves to the GM (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "an off-by-default check button to automatically send the GM error logs and events through foundry. And the full log itself will be created inside the games own installation folder"; "it should only send logs when critical errors are encountered, and on window close. If it's a critical error, it only sends the most recent logs, then the final close sends the whole thing."
- `client/debug_log.gd` writes `logs/<date>_<time>.log` beside the game (else `user://game-logs/`, and the start screen says so). **Whatever is written goes through `clean()`**: server addresses, Foundry log-in names, passwords, the session and the home folder never reach the file. A new secret needs its `hide()`.
- Critical = `DebugLog.critical()`: a new kind of script or shader error, 60 s without Foundry or the rules bot, a scene that can't be loaded. At most one message a minute and 20 a session. A crashed or killed session is found at the next start and sent whole.
- `client/log_sender.gd` sends, never from the GM's own computer (`bot.running()`), and holds up closing for 6 s at most. Only to the world the session was played in. `rules-bot/player_logs.js` writes to `<GM's logs>/from players/<player>/`, 60 files each.
- Messages: `log-hello` -> `log-ready`; `log-part {id, i, of, kind, session, n, data}` -> `log-got` / `log-again`; only to the bot's user (`recipients`).
- **Builds use Godot's debug templates** (`build.sh`): release ones say nothing at all about script errors, so logs would miss them. About a tenth slower to work out a picture, drawing is the same. `RELEASE=1` = the old kind. Without the debug templates installed it builds the old kind and says so.
- Check: `node tools/check_player_logs.js` (`BUILT=<folder of a build>`).

### Editing the avatar while travelling (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "When a player enters the avatar editing menu while actively travelling, their character stops. They should continue to follow the group and they can edit while walking."
- While the party walks along a road (`main.gd _travels`), no window stops one's own character: only its own keys rest. A new window that ends `_process` early has to let the walk through, as `dressing` does.
- The figure in the editor walks too, facing as the others see it.
- Check: `node tools/check_travel.js` opens every player window on the way; add new ones there.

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

### Weights and carrying too much (owner report, built 2026-12-27, awaiting the owner's test)

- **Owner's words:** "I don't see anywhere to set the weight of items, or determine how or why they are overweight." Every warning about a rule needs its numbers and the way to change them beside it, in the game.
- All of it is in the rules module: `rules.js` `loadOf`, `weightText`, `weigh`; the Foundry system does the counting (`carryingWeight`, `totalCarryWeight`), never our own sum. The switch is Foundry's own `morkborg.trackCarryingCapacity`, through the rule `switches`.
- Sheet blocks can have a `number` to type (`sheet.gd _number`); a fresh sheet never sends or loses what is half typed (`item_list.gd _typing`). `anytimeKinds` in `data/system.json` = sheet buttons that aren't bound to turns.
- "Thrown as" (`item_weight_box.gd`) is only how far something flies, not this weight.
- Check: `node tools/check_weight.js` (`MB=<source of the Foundry system>` = with its real code).
