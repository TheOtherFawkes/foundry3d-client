# Character sheets and creation

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

## 8. Character sheets

- Every sheet is shown in one standard layout inside the game, opened with a hotkey.
- **Sheet translator:** imports Foundry character data or PDFs, including PDFs from online character generators, into the standard layout. Scanned sheets are not supported.
- Fields (HP and so on) are guessed automatically; the user can reassign any field by hand.
- Each finished mapping is saved as a template. A new PDF whose structure exactly matches a saved template reuses its mapping; otherwise the closest template is the starting guess.
- Fillable PDFs have named form fields; generator PDFs have real text with positions. Both can be matched.

### Ninth slice: character sheet and hotbar (roadmap step 5, built, awaiting the owner's test)

- **Sheet:** `client/sheet.gd` (CanvasLayer). **C** opens/closes it (and asks the bot for a fresh copy), **Esc** closes. Standard Mörk Borg layout: left = name, class, HP (−1/+1), Omens (Spend), Powers (Wield), Silver (New day), abilities (Test), class text; right = weapons (Equip/Put away), armor (Wear/Take off), scrolls (Read = wield a power), feats (their roll label), equipment (Use; not containers).
- **Hotbar:** 10 slots at the bottom; drag any sheet button onto a slot (Godot `set_drag_forwarding`), drag between slots to swap, right-click clears; keys 1–0 press them. Saved per server and character at `user://hotbar/<server>/<name>.json`.
- **Bot:** `sheet-get` → `sheet {data}`; `sheet-action {action}` → runs `sheetAction` in Foundry, then sends the fresh `sheet` and `sheet-result {text}` (or `error`). Tests still go through the normal roll path. Off-turn in turn mode every sheet action is refused (client and bot).
- **Foundry side (`foundry.js`):** `sheetData` reads the actor; `sheetAction` kinds equip (one per type), use (misc/ammo only: quantity −1, delete at 1; containers refused because deleting one deletes its contents), power (system `wieldPower`), omen, new-day (system `rollOmens` + `rollPowersPerDay`), feat (system `useFeat` when it has a formula or macro, else a chat note), hp ±1. System functions come by dynamic `import()` of `systems/morkborg/module/...`. Dice So Nice is switched off during the call so its animation can't stall the headless page.
- The attack weapon is the equipped weapon, else the first one.

### Fourteenth slice: macros and sheet import (roadmap steps 10 + 11, built 2026-12-13, awaiting the owner's test)

- **Macros (M):** `client/macro_editor.gd` edits them; `rules-bot/macros.js` parses and runs them; stored on the actor as JSON in flag `foundry3d.macros` (max 40, 24 000 characters together, 4000 each). Language, one statement per line: `ROLL name dice` (`d6`, `{count}d6+2`, `d20+presence`), `TEST name ability [DR n]` (gives passed/failed, plus `name_roll`), `PICK name from 1-3 "a" 4-6 "b"`, `SET name "text {var}"`, `IF a <= 3 AND b passed` / `ELSE` / `END` (NOT, OR too), `SAY "text {var}"`, `#` notes. Only the SAY lines show (chat card, rolls folded under "Rolls", and the player's roll text). Owner's spec example (summon spell) is the built-in Example. Drag "Drag to hotbar" onto a slot (action kind `macro`). Bot: `macro-list`, `macro-check`, `macro-save` (1/s), `macro-run` (1/s, turn-locked). Limits: 60 rolls, 50 dice per term, 300 characters per value, 2000 characters of SAY.
- **Sheet import:** "Import sheet..." on the character sheet (C). `client/sheet_import.gd` sends the file in 40 KB base64 pieces (Godot clients read at most 64 KB per message, and every client sees each piece), paced by `foundry_link.outbound_buffered()`. `rules-bot/sheet_import.js` reads: fillable PDFs by form field meaning (official MB sheet: name, class, hp_current/max, weapon_1/2, armor_name, armor_d2/4/6, equipment_1..15, powers_1..4, omens, silver, abilities, misery_1..6); flat PDFs from their text, column-aware, English + Swedish labels (Scvmbirther, the owner's samples); Foundry actor JSON exports; Alchemy RPG JSON exports. PDFs are read in a worker thread with a 15 s limit (pdfjs-dist, installed by `npm install`). The player reviews every field (guessed ones marked ?) and presses Apply. Bot: `import-chunk` → `import-preview`; `import-apply` (snapshot, then `importApply` in foundry.js: compendium items by name when they exist, new items made before old ones are removed, name never changed); `import-undo` works for 2 minutes and not across turn-based mode. Foundry-file items keep only checked fields (count, equipped, dice, tier), never the file's HTML or picture URLs. D&D-looking sheets get a warning (only Mörk Borg is mapped).
- **Fixes from review:** macro values capped (exponential SET), notes `#` allowed inside quotes, dice for attacks limited to plain dice, typing in a text box no longer piles up movement points.
- **Open for the owner:** import lets players set their own stats outside turn-based mode (no DM approval step).

### Players without a character, "You are" (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** a player without an assigned character launches on the character creation screen, "not be given a default empty character that they then have to replace"; and a persistent "You are" at the top of the screen.
- No code may make a character unasked. `foundry.js ownCharacter` decides whom a player joins with: assigned in Foundry, else named like the user, else (at a restart or rejoin) the one they had in the scene. An empty one that an older version made and nobody touched counts as none; it stays in Foundry, its token is hidden.
- `bot.js making` = players on the creation screen; they have no entry in `sessions`. They come in through `enterWorld` (new, rolled, or one they own, which becomes their assigned one), at the spawn point like any join.
- Client: `char_creator.gd first`, `main.gd making`. Only the messages in MAKING_ONLY count there; the scene's files download meanwhile (`_fetch_ahead`). A new message that is needed there has to be in that list.
- Messages: `making` to the player; `making-list {names}` to the GMs (line at the top, `roll_prompt.gd`); `char-owned {owned, ready}` when the GM gives or takes one meanwhile.
- "You are": HUD piece `you`, top right; goes below the turn order or the downloads if they need its place, unless the player moved it.
- Check: `node tools/check_creation.js`: the whole bot with a stand-in for Foundry, and the real game with mouse clicks (`SHOTS=<folder>` for pictures).

### Character window (owner-approved menu proposal, built 2026-12-26, awaiting the owner's test)

- **This replaces the character sheet's and the player's character editor's window of earlier slices.** Of that proposal the owner approved only this and a way to hide creatures; nothing else in it.
- One window with tabs: C opens it, V goes straight to Look. Character, Items and Abilities come from the module's rule `sheet` (`summary`, `tabs`, lists of `items`; `rules-bot/systems/README.md`), Story and Look are the game's own. A new kind of thing on a sheet belongs in the module, not in `sheet.gd`.
- Look is still `look_editor.gd` in a panel of its own (`own`), at the right side of the window's place. For creatures it is as before, without the tabs.
- **Leaving Look (owner, 2026-12-26):** whatever leads away from a look that isn't saved asks first: Save, Don't save or Keep editing (`look_editor.gd ask`). Only when something else closes it (the player is put into another character) does it wait in `main.gd look_drafts`, one per character.
- `sheet.actions` = every button of all tabs, for hotkeys; only the open tab is built.
- **Story:** `rules-bot/story.js`. Who I am = the system's own field (`story` in `data/system.json`), My notes = actor flag `foundry3d.notes`. Texts carry whose they are (`of`), so they reach the right character also after a switch; what is being typed is never replaced. `base` = the texts the writer knew: if Foundry has another by now, the bot writes nothing (`clash`) and the player picks Keep mine or Take the other. Reset turn leaves the story alone. A player never overwrites a text with secret blocks, and what its links point to is only worked out if that player may see it.
- Messages: `item-read {itemId}` -> `item-text {itemId, list, first, last}`; `story-get` -> `story {of, who, notes, rich, fixed, list, first, last}`; `story-set {of, field, n, text, base, flat}` -> `story-saved {of, field, n, clash?, error?}`.
- Check: `node tools/check_character.js` (`SHOTS=<folder>` under `xvfb-run`).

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

### New characters, re-rolls, whose the creatures are (owner asks, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "When the CHARACTER an NPC is assigned to dies or is deleted, that NPC must become unassigned"; "I shouldn't be allowed to create a new character while playing an existing character"; "Old characters should be automatically killed with their equipment being deleted by default. Unless the GM explicitly allows otherwise"; "Players shouldn't be rerolling characters in MorkBorg"; gravestones are "a MorkBorg function, not a built-in function".
- **Creatures** belong to a character: token flag `foundry3d.of` (JSON user id -> actor id) beside Foundry's ownership; `rules-bot/followers.js sweep` runs every second and frees those of the dead, `lost` brings them back when the death is undone. Whoever calls `charOwners` with `on: true` has to pass `character`.
- **New character** (`rules-bot/new_characters.js`): settings in the bot user's flag `foundry3d.gameplay` {newCharacter: ask|allow|keep|forbid, rerolls}. The bot enforces it (`need` in char-roll, char-new, char-keep). The old one is ended only in `enterNew`, once the new one exists. A new way to make a character has to go through `enterNew`.
- **No re-rolls:** the first roll is kept in Foundry (flags `draft`, `draftChoice`) until it is played. The usual setting is the module's (`rerolls` in `data/characters.json`), the core's is allowed.
- **Gravestones:** the module's rule `graves`; without it there are none and no tick.
- Messages: player `char-ask`; bot `char-rules {rules: {state, name, keep, rerolls, again}, text}`, also in `char-options`; the GM's question is an ordinary `prompt` with an id below -1e8; GM `gameplay-get`, `gameplay-set {set, player, on}` -> `gameplay`.
- Check: `node tools/check_new_character.js`.

### Getting Better is given by the GM (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Get Better's should work similarly to Omens. Characters or entire parties can be given them by the GM, and the GM can set how many any given, or all character start with." The rolls are the Foundry system's own script (`actor/get-better.js`), never rules of our own.
- All of it is in the rules module (`getBetter`, `giveBetter`, words in `data/better.json`). Count: actor flag `foundry3d.counts.better`; missing = the number at the start (flag `foundry3d.betterAtStart` of the bot's user), so changing that also counts for characters nobody has touched.
- A scroll the script draws is only shown in chat by the system; `getBetter` listens to the table's `draw` meanwhile and gives it to the character.
- GM: Selection > Gets better (all picked), Combat > Party gets better, the exact number in Stats and items, the start in Settings > Gameplay.
- For any rules module: `gmRolls` with `party`, `creatureRolls` with `many`, numbers in `switches`, and `foundry3d.counts` = numbers that Reset turn puts back.
- Check: `node tools/check_better.js` (`MB=<source of the Foundry system>` = with its real script).
