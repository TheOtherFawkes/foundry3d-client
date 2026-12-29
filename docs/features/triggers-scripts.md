# Triggers, scripts, hotkeys

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

## 7. Triggers

A zone placed by the DM. When a specific entity, or one of a chosen selection of entities, enters, an automated event fires: play a sound, start turn-based mode, or another action. Triggers live in the 3D scene, not in Foundry.

**Step 6 spec (owner, 2026-12-12; built in the tenth slice):**
- First actions: start turn order, play a sound, play an animation/effect, force an ability check, and more later. Checkpoints (auto-teleport) are part of this step.
- Simple If/Then script builder from menus (if X enters / condition, then actions), plus an option to type scripts by hand.

## 9. Hotkeys and scripts

- Built in-game by picking steps from menus, with no coding needed.
- A code editor is available for those who want it.
- Saved and run on Foundry as macros, through the rules bot.

### Tenth slice: triggers, stacked effects, movable UI (roadmap step 6 + two owner asks, built, awaiting the owner's test)

- **Triggers:** DM edit mode Trigger tool paints a zone (squares) for the selected trigger; Checkpoint tool places named spots. Triggers panel: list/New/Delete, name, script TextEdit, "Add" template list + editable line + Add line (inserts after the cursor line, indents, IF gets its END), Check script (`logic-check` → `logic-checked {errors}`). Only the DM sees zones (orange/purple squares) and checkpoints (green discs).
- **Storage:** `scene-save` carries `logic {triggers:[{id,name,cells,script}], checkpoints:[{name,x,z}]}`; the bot keeps it in a JournalEntry flag `foundry3d.logic` (JSON text, ownership none, `flags.foundry3d.logicFor = scene`), not in the scene file players download. `scene` (load) returns it. Scripts with errors still save; the reply lists them and those triggers stay off. Not cheat-proof: module socket messages reach every client.
- **Script language:** `rules-bot/triggers.js` (header documents it): `WHEN player|enemy|anyone|"Name" ENTERS|LEAVES`, `ONCE`/`ONCE EACH`, `IF [NOT] passed|failed|turn-based|player|enemy|chance N|named "X"` / `ELSE` / `END`, actions `TURNS START|END`, `SOUND name|path.ogg`, `EFFECT kind [AT x z] [FOR s]` (fire smoke waterfall sparkles blood dust), `SHOOT arrow|bullet|stone FROM x z`, `TEST ability [DR n]`, `DAMAGE dice`, `HEAL dice`, `TELEPORT "checkpoint"`, `SAY "text"`, `WAIT s`, `STOP`.
- **Runtime (bot.js "Triggers"):** `setLogic` on scene-show/startup/re-save of the shown scene (re-save keeps sprung ONCE traps). `zoneUpdate` on every recorded step of a player's path, on DM enemy moves; joins, placements, teleports and turn resets update silently. Scripts run detached; one failing line is logged and skipped. TEST uses `F.triggerTest` (d20 + ability vs DR, own chat card); enemies can't TEST (neither IF passed nor failed). DAMAGE/HEAL via `F.triggerHp`. TELEPORT moves the token and sends `teleport` (client now handles its own); moves for 0.6 s after are ignored. Reset turn also undoes trap damage taken that turn (owner's reset spec), but a ONCE trap stays sprung.
- **Client messages:** `trigger-sound {sound}` (client/sounds.gd: built-in bell chime thud alarm whoosh click, plus loops fire wind drip water hum crowd; other names are files downloaded from Foundry). Built-ins are now recorded CC0 files in `client/sounds/` (`<name>.ogg`, `<name>_loop.ogg`; credits in `client/sounds/CREDITS.md`); no audio is made in code, `trigger-effect {kind,x,z,seconds}`, `trigger-shoot`, `trigger-hp {userId,id,x,z,amount,hp,maxHp}` (floating number), `trigger-say {text}` (big text, 5 s).
- **Stacked effects:** `scene_view.effects` keyed `x,z,kind`; same kind replaces, others stack. Effect tool right-drag removes the selected kind; Erase takes the last one placed.
- **Movable UI:** client/ui_panels.gd. Every panel has a ":: Title" grip (drag) and "–" (hide). F1 lists the current role's panels (tick to show), Show all / Hide all / Reset layout. Saved in `user://ui/layout.json`. Owners use `set_wanted` (e.g. DM enemy panel only in GM mode). Player HUD = Character, Messages, Keys panels + hotbar; DM = Scene, Turns, Keys, Enemies, Triggers.

### Groups for triggers, creatures that open no doors (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "create groups for triggers to apply black lists and white lists. For example, I would like to set the rats to run away from all entities not within the group "Rat.""; "enable or disable whether or not they go through doors".
- `rules-bot/groups.js`: groups = flag `foundry3d.groups` of the bot's user (id -> name); who is in them = the same flag on a creature's token or a character's actor. Everything that asks whether somebody is meant goes through `means` (kind, groups, not).
- By itself: `flee.from` "groups" with `groups` and `except`; `doors` 0 = opens none. Scripts: `player|enemy|anyone [NOT] IN "Rats" OR "Bats"`, `GROUP "Rats"` in place of a name, `SPAWN .. IN`. The settings of both are the GM's business: players never get groups.
- **Doors:** `pathfind.gd doors` = false searches only what is open now (layer CLEAR); whoever asks for a way has to set it (`nd` in positions and in `route-get`) and call `ready(tree, true)`. The bot stops them at doors shut meanwhile (`behave.shut`).
- Messages: GM `group-set {id?, name, who}`, `group-delete {id}`, `group-put {id, who, on}`; bot, only to GMs, `groups {scene, first, list, who}`.
- Check: `node tools/check_creature_groups.js` (`ONLY=select|flee|script|doors`).

### Reset triggers (owner ask, built 2026-12-23, awaiting the owner's test)

- `bot.js resetTriggers(sc)`: the scene as it was when first shown. Everything a script can change in a scene has to be put back there: a new script action that lasts needs its line in it. Not touched: players (place, HP, items), creatures the GM placed (only put back where a script moved them from, unless the GM has moved or played them since: `sc.movedFrom`), items lying about.
- Script-made creatures have the token flag `foundry3d.spawned`, so they are found after a restart too. A fight a trigger started has `turn.trigger` and ends (the client asks first); one the GM started goes on. Whoever stands in a zone has to come in anew. `sc.musicBefore` = what played before the first script changed it; the scene's own mix wins.
- `client/trigger_reset.gd`, twice: Trigger zone's Tool settings and World in Play mode.
- Messages: GM `triggers-reset {scene, id?}` -> `triggers-reset {scene, text}`; bot `trigger-state {scene, ran: {id: {n, spent, who}}}` to GMs who view the scene; `turn-state` has `trigger`.

### Set off gathers everybody (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "If players run off in totally random directions during a travel scene, they should all be coralled back to the road when the GM selects, "Head off"."
- `travel.js gather`: at Set off, whoever isn't with the group on the road is put beside it at once, connected or not, also creatures that follow a player or that one plays. The group is where those on the road are, else where most are. Other creatures stay (friendly ones within 12 squares come along, as before).
- Check: `node tools/check_travel.js`.

### Players can set off (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "There should also be a player option to "Head off." that the GM can enable or disable." Tick "Players can set off too" under Set off in World (Play mode); off at first; for the whole world (flag `foundry3d.playersSetOff` of the bot's user).
- Players press O while the party stands (`main.gd _may_set_off`); the hint on their screen says so. They can't stop it or change the speed.
- Messages: GM `travel-players {on}`; `travel` carries `p`; `travel-set {on: true}` also from players.

### A bottom and a top for zones (owner ask, built 2026-12-29, awaiting the owner's test)

- Trigger keys `lo` and `hi` (Selection: From height, To height) count when `hi` > `lo` (`dm_mode.gd zone_span`, `bot.js inSpan`), else the zone counts at every height. A square painted on the build level keeps that height as its third number, as in carved caves (`ZONE_NEAR`).
