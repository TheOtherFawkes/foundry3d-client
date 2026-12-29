# Creatures, followers, GM control

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Thirteenth slice: RTS-style enemy control (built 2026-12-13, awaiting the owner's test)

- Owner's report: "the enemy controller disappeared". It only showed in GM mode (Tab), which wasn't obvious. Now the Scene panel has **Build scene** / **Run game (enemies)** buttons and the Keys panel changes with the mode.
- Owner's ask: mimic a standard RTS: select, send somewhere, pick targets and commands from its sheet, primitive pathfinding that stops at the turn distance.
- **DM (Run game mode):** click selects (Shift adds), drag on the ground draws a selection box, right click the ground = move order (group keeps its formation, up to 3 squares spread), right click a player = go next to them and, if all picked ones are hostile, attack (creatures as targets: Attack...), Esc deselects, Delete removes the selection, dragging an enemy still just puts it somewhere (DM override, ignores turn distance). Enemy panel shows the selected creature's Mörk Borg stats (armour, attack, morale, special) and Attack... / Morale check / Deselect.
- **Bug found (owner, 2026-12-13):** the enemy panel sometimes "didn't appear" until a restart. Cause: with a text box or spin box focused, Godot used Tab to move keyboard focus, so the mode never switched. Fixed: dm_mode `_input` takes Tab before the UI (except in the trigger script editor). Reproduced and fix checked in a test. Second likely path: the F1 menu listed Enemies in Build mode, where ticking it can't show it (the panel is mode-bound); the menu now says where such panels show (`ui_panels.set_hint`).
- **Pathfinding:** `client/pathfind.gd`, A* on squares, 8 directions, no wall crossing (walls sit on edges), no corner cutting, solid objects block squares, players' squares avoided, unreachable goal = closest reachable square. Runs on the DM's client.
- **Bot:** `enemy-orders {orders:[{id, path:[[x,z]...], attack?: userId}]}` checks the path is neighbouring squares, in turn-based mode only the current enemy acts and its path is cut at its allowance (actor flag foundry3d.moveSquares or turnMoveSquares; diagonal = 1.41), broadcasts `enemy-path` (clients walk it), moves the token, runs triggers per square, then attacks if the player's square touches its own. `enemy-sheet`, `enemy-morale` (2d6 vs morale, whispered to GMs). Replies `orders-done {notes}`.
- **Enemy attack (Mörk Borg):** the player defends d20+Agility vs DR 12 (+ armour tier's defence modifier); fail = creature attack die from its "attack" text (default d4) minus the armour die; 1 doubles damage, 20 always defends. `enemy-attack-result` to all; the DM's attack list can undo it (HP back, sheet refreshed).

### Creatures find their way (owner ask, built 2026-12-23, awaiting the owner's test)

- This replaces the pathfinding of the thirteenth slice (squares, one level, 50 orders, 300 steps). `client/pathfind.gd` uses Godot's `NavigationServer2D`: all levels in one map, doors and stairs as links, locked doors on a layer of their own. Baked again only when floors, walls, stairs or objects change (40-350 ms); a way takes about 1 ms.
- `BODY` 0.22: a little under a player's 0.25, or caves fall apart at narrow places. No caps: `path_search_max_polygons` 0.
- Ways are points `[x, z, height]`. `enemy-orders {orders:[{id, from, path, attack?, light?}]}`; the bot (`runEnemyOrders`) cuts them at the exact turn distance, opens shut doors as a creature gets to them (`walkEnemy`), stops at locked ones, and moves all tokens in one write (`F.enemiesMove`). `enemy-path {id, points, speed}`.
- No way: the creature goes as far as it can, a red ring says why (`_mark_stop`).
- MOVE and PATROL: see "Creatures that move by themselves". `STRAIGHT` = through everything.
- `door-states` has `locks` (what scripts changed); `scene_view.door_locks`.
- Also fixed: walls around a stair well no longer block the top of the stairs (`_open_at_stairs`), for players too.
- Known: a big tree's blocking box is as wide as its crown and can block a house door.

### Creatures that move by themselves, distances in triggers (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "add distance trackers in to the triggers logic, and wander would be very helpful"; also fleeing, and patrol routes clicked on the map. Distances are straight lines, never counted along squares.
- `rules-bot/behave.js` decides everything, one tick 5 times a second per scene (`tick`): what each creature does (`think`), and `WHEN .. WITHIN / BEYOND` (`watch`). Own behaviour = JSON in the token flag `foundry3d.behave` (`clean`); a script's order (`command`) goes before it and is gone with Reset triggers or the scene shown anew.
- Whatever puts a creature elsewhere has to call `behave.put` (`creatureJumped` does), whatever takes it over `stayHere`. The GM's drag, turn or order = it is held until Go on, except in a fight.
- Only clients know the walls: `route-get {req, list:[{id, to | wander.. | flee..}]}` -> `route {req, list:[{id, start, points, dead?, unseen?}]}`, up to 10 creatures per question, answered by `client/roam.gd`. All tokens are written together (`writeTokens`). Foundry has the place a creature walks to; where it is seen now is `behave.where`.
- They set off painted zones too (`WHEN enemy ENTERS`); script patrols didn't before.
- Client: `dm_behave.gd` (Selection, Play mode). Messages: GM `behave-set {ids, change, starts?, scene}`, `behave-go {ids, on, scene}`; bot, only to GMs, `behaviours {scene, first, list:[{id, own, doing, script}]}`.
- Check: `node tools/check_behave.js`; 150 wandering ones: +1 ms a picture, 5 writes a second.

### Creatures on the floor, not under it (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** creatures from Fill the scene "are often placed under the world". Houses on a hill stand at heights of their own; `ground_at(p, 0)` finds nothing below their floor and answers 0.
- `dm_mode.gd floor_for(p, level)` is the height for whatever is put down without having been seen there; `_creature_spot` = the floor seen under the mouse. New ways to place creatures use one of them, never `view.edit_level`.
- Random places are clear of walls outdoors too (`free_cells`).
- Check: `godot --headless --path client res://tests/stand_check.tscn` (`-- --file=<scene.json>` for a scene of one's own).

### Editing creatures: stats and items (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** ability scores, items, armor and so on of enemies must be editable, not only looks and health.
- Selection > Stats and items... (Play mode) opens the sheet window as an editor (`client/sheet_edit.gd`), for the picked ones or all of their kind, players' characters too. It follows the selection.
- `rules-bot/stats.js` runs in the Foundry page: lists every field and item, merges several actors, writes Foundry's own data. "One" = the token's own actor (delta); "kind" = the base actor plus every placed token that had its own value. Names of placed ones stay.
- What a field is called, and which come first, is the module's (`fields`, `itemChanged`, `systems/README.md`); unknown fields still show under More fields.
- Mörk Borg fights use it: held weapon before own attack, worn armor and shield before the armor text, `creatureAbilities` (abilities change the DR of the character's roll).
- Messages: GM `stats-get {who:[{userId} or {id}], all, item}`, `stats-set {.., change:{op: set|add|new|delete|give, ..}}`, `stats-close`; bot `stats {who, all, names, kinds, fields, items, item, itemTypes, note, error, changed}`, sent again when Foundry changes. `content-list` echoes `for`.

### Clean up (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "How do I get rid of old tomb stones and characters? They're quickly building up." World in Play mode > Clean up...: `client/clean_up.gd` lists all characters of the player types (nobody's too), gravestones, and bodies of all scenes. Nothing is ticked at first; the living are never part of "Remove everything dead".
- Removing a character deletes its Foundry actor for good, with its gravestone, body and any copies placed as creatures. Only ever on the GM's yes; nothing may clean up by itself.
- `rules-bot/cleanup.js` lists and deletes; `bot.js cleanUp` first takes a character out of its scene, its fight and whoever plays it. Its connected player goes on with their assigned character or one named like them, else has to join again and gets the creation screen (`goOn`, also when the GM takes a character back). What died or came to life since the list was made is left alone.
- Messages: GM `cleanup-get`, `cleanup-do {dead, living, graves, bodies}` (ids; a dead character that still stands in its scene is the body "p:<actorId>"); bot `cleanup {list, first, last, text}`.
- Check: `node tools/check_cleanup.js`. Never try it on a real world.

### The GM moves players' characters (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "I need to be able to manually move player characters around as the GM." Play mode, Select: like creatures. Drag = put there at once (through walls, onto the floor the mouse is on); right click the ground = walk there. Also several, mixed with creatures, on anybody's turn, whether the player is connected or not.
- `dm_mode.gd`: `picked_players` beside `selection` (creatures); `selected_player` is only set while no creature is picked too. Shift + click and the box pick both. Creatures land on squares, players exactly where they are dropped.
- Messages: GM `player-move {userId, x, z, y, scene}`; `enemy-orders` may hold `{userId, from, path}`.
- **Walking:** `bot.js leadPlayer` takes the steps in the player's place, ten a second, as `path` with `led` (1, or 2 = the last): doors, triggers and checkpoints work as when they walk. It costs no movement and counts as the new place for Reset turn. Meanwhile the bot ignores what their client says about its place, and their client (`main.gd me_led`) follows the same steps; they can look around, not walk. `jumped()` ends a walk: every way of putting a character elsewhere has to call it.
- Check: `node tools/check_moves.js` (`SCREEN=1` with a screen: also looking around while down).

### Names and hit points of creatures (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** enemy HP being displayed "was explicitly requested against"; a toggle to show or hide names, and names of enemies hidden by default until the GM reveals them. Never put a creature's HP above it, for the GM neither, or in a text players get; the GM has them in Selection.
- All creatures start hidden, friendly and neutral ones too; players' characters and their bodies keep their names. Shown = Foundry's own token setting `displayName` (hovered by anyone, always for everyone). Token flag `foundry3d.unknown` = it was decided on; a token without it was never decided on in the game and gets hidden (`foundry.js startNames`).
- **No number, nothing above the dead (owner, 2026-12-26):** a hidden name is "Unknown Creature", always without a number. Nothing stands above dead creatures or characters; the one a player aims at shows its name, if it was ever shown.
- **Close by (2026-12-29):** a name grows no bigger on the screen nearer than 6 squares and fades out right in front of the eye, with the status effects on it (`avatar.gd _fit_label`).
- `rules-bot/names.js` is the one place: `bot.js send()` passes everything through it, so each player gets their own version, without hidden names and HP. A new message that carries a name, a text or HP of a creature has to be in its TYPES. Whoever plays or owns a creature knows both.
- Each version names who it is for (`to`, or `not` on one for all others), and the client ignores the rest. Whether Foundry really keeps the others' copies from a modified client is not checked.
- Messages: GM `enemy-names {ids or none = the whole scene, scene, on}`; `positions` creatures carry `u` (unknown) for players, `ns` (shown) for GMs. After a change everybody gets positions, turn order, log and questions anew.
- GM: Selection > Name shown to players, World in Play mode > Show / Hide all names; the bottom line's Names (`show_gm_names`) is only the GM's own view and doesn't count in Play as.
- Check: `node tools/check_names.js`.

### Orders for followers by mouse (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "Click to select your follower, then right click to move/attack. Advanced controls will still require direct control." So no more orders than these two.
- `client/follower_orders.gd` (`main.followers`): a follower picked is simply a target that is one's own. Message `party-order {do: "go" | "attack" | "ranges", who: [{tokenId or actorId, path, reached, light}], target}`; answer `party-ranges`. In a fight only creatures on their own turn; what they do by themselves afterwards isn't changed then.
- Check: `tools/check_followers.js`.
