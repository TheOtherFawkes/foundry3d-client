# Combat, dice prompts, turns, death

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### One attack

1. Player clicks a target in 3D.
2. Rules bot calls the game system's attack roll.
3. Foundry rolls by the system's rules.
4. DM sees it and can override.
5. 3D client animates the result.

## 5. Player modes

- **Free explore:** players move as they wish; triggers are active.
- **Turn-based:** movement and actions are locked until it is that character's turn. A trigger can start turn-based mode.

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

### What the game's own creatures carry (owner ask, built 2026-12-29)

- `items` in the rules module's `data/creatures.json` (Foundry items: name, type, system). `foundry.js kindActors` gives them once to that kind's actor in "3D Enemies", also to one from an earlier version that carries nothing; flag `foundry3d.startItems` = done, so what the GM changes stays. Creatures that stand in a scene already are copies of that actor and get them too.
- A weapon with the same name as an attack in the creature's text is offered once (`rules.js ownAttacks`).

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

### Player death screen (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/death_scene.gd` (`main.death`) takes over the camera while the player's own character is down; stages "out", "dead", "rush", "black", "after" (dead, looking on). `client/reaper_model.gd` puts the reaper together from KayKit pieces and `client/models/reaper/Scythe.obj`. The GM in Play as doesn't get it.
- The reaper stands still while any of it could be on screen (`_on_screen`, on the safe side) unless walls hide all of it (`_hidden`). It comes when looked at anew after death, when stared at for 5 s, or after 25 s unseen; 4 s after being killed outright.
- The module's rule `fallen` (`systems/README.md`, "Down and dead") says who is down; it is asked once a second and has to answer at once. Mörk Borg: `data/death.json`; below 0 HP is dead, at exactly 0 the Broken roll decides (actor flag `foundry3d.broken`), until then unconscious.
- Messages: `fallen {as, down: null or {state, title, text, after, seen}}` only to the player in that character; `positions` players carry `down`; client `death-seen` (actor flag `foundry3d.deathSeen`, so a rejoin goes straight to the black screen).
- Dead characters' turns in a fight are passed over.
- **Broken is always asked (owner ask, 2026-12-23):** `fallen` may carry `flow`, a roll this fall still waits for. `bot.js askFallen` (every second) asks it however the character fell (Foundry, the GM, joining at 0 HP), once per fall, and takes the question back when it is out of date; "Call off" holds until they are up again. While down, the question stands where every roll question does (owner, 2026-12-23). The mouse goes on looking around: R answers, Tab frees it for the buttons.

### No extra initiative rolls (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "there is immediately a chat input of the group rolling for initiative, but it doesn't count towards the real" one. With "party d6" only that d6 is a roll people see. The order within a side still comes from the system's own formula, worked out without a chat line (`acts.js quiet`), at the start and for whoever joins later. With individual initiative every roll counts and is shown.
- Check: `node tools/check_turns.js`.

### Attacks on characters, order of rolls (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "In Morkborg, all attacks on players automatically hit, and players must roll Dodge to prevent taking damage entirely. Then their armor"; "Hit always rolls before damage."
- `rules.js hasHitRoll`: only attacks on creatures have a roll to hit. Whoever attacks a character (also an NPC that is a character in Foundry, and other players) rolls nothing before the dodge.
- Areas: everybody dodges or is rolled for first; the damage is rolled for the first one hit and counts for all (`blasts`). A bomb or power used on an area asks what its die is for (damage, heal) before it is rolled.
- Check: `tools/check_area.js` (needs a screen).

### Fights go on after the bot is started anew (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "A fight restarting on a lost connection is a BIG problem". Two causes: the bot had fights only in its memory, so every new start of it lost them; and a player who dropped on their own turn got their squares back (`main.gd`, `turn_walker` at joining).
- `rules-bot/keep.js` writes them to `fights.json` (per world) after every change and once a second (`bot.js keepFights`); `takeUpFights` brings them back once the characters are in: whose turn, what is used up, what Reset turn puts back, waiting turns, initiative still to be rolled, open questions (`flows.js save` / `restore`), attacks the GM can undo, and of the scene what scripts and players changed (`KEPT_OF_SCENE`: doors, sprung traps ...). So a fight also waits when the game is closed in the middle of it.
- Everything put on a `turn` is kept as it is, Maps and Sets too: keep it plain data. Promises and the like go into `PASSING`; a flow's own functions have to be made anew in `takeUpFights`.
- A fight ended in Foundry's tracker meanwhile doesn't come back.
- Known: a roll that was being carried out in the very moment the bot was killed is lost.
- Check: `node tools/check_fight_restart.js`.

### Gravestones for the dead (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/graves.gd` (child of the SceneView): a stone with the name near the scene's spawn point for every dead character of a player. Nothing is saved in scenes and nothing blocks walking. Every client works out the places itself; grave number n always gets place n, so they must follow from the scene alone (no random numbers, no player positions).
- Places: rows facing the spawn point with an aisle straight ahead, on ground one can walk to, away from doors, stairs and narrow ways; in winding places any free spot nearby; then the rooms behind doors that are not hidden or locked. Full = the rest is left out.
- Dead = the module's `fallen` says "dead"; its optional `who` (the class) is on the stone. A stone comes when the player has left the death screen or the character; hit points again take it away.
- Kept in Foundry: actor flag `foundry3d.grave` {n, how, gone}, bot user flag `foundry3d.graves` (off = false). `bot.js noteBlow` remembers who struck the last blow; deaths by hand in Foundry have no "Killed by".
- Messages: `graves {on, first, last, list:[{id, n, name, what, how}]}` in parts under 60 KB; GM `graves-set {on}`. Taking stones away: "Clean up".
- The stone is the game's own object "gravestone": the bundled library has none.
- The portraits (`party`) leave out the dead, except the one the player is in; the Characters window lists them under "Dead".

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
- Creatures attack creatures too: "Attack..." takes a character or any other creature (`dm_mode.gd _order_attack`, message `enemy-orders` with `attack: {id}` for a creature, the user id for a player; bot `enemyAttack`). A right click on a player attacks only when all picked creatures are hostile, else they walk there. Nobody attacks itself.
- Creatures outside the turn order wait while a fight is on in their scene (`waitsOutside` in `bot.js`): they don't attack or use anything, also when somebody plays them; the GM can still move them, "Act now" or adding them to the fight lets them act. Players' characters are not affected.
- Mörk Borg: a life elixir and other things whose text says that the die heals (`healingDie` in `rules.js`, per clause) heal at once, without asking what the die is for. The roll card adds up the difficulty in one line: "DR 14 = 12 + 2 Encumbered".
- A feat with a macro name runs that world macro only when a GM wrote it and no player can change it (`macroSafe` in `systems/morkborg/rules.js`); otherwise the roll log says why. Compendium macros always run.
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
