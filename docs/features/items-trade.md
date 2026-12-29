# Items, loot, trading, weight

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Eighteenth slice: Foundry content browser (owner ask, built 2026-12-13, awaiting the owner's test)

- DM panel "Foundry content" (`client/dm_content.gd`, Run mode, right dock): Items / Creatures tabs, name search, source (All, World, Compendiums), up to 150 results (trimmed to stay under 50 KB).
- **Creatures:** pick one plus a 3D model (`avatar.gd MODEL_CHOICES`: 4 skeletons, 5 adventurers), press Place, click the map (Esc stops). Compendium creatures are imported once into the world folder "3D Enemies" (`flags.foundry3d.sourceId`, via `fromCompendium`); tokens get type `"actor:<id>"` and `flags.foundry3d.model`; positions carry `model`. Only actors with numeric `system.hp.max` (Mörk Borg: creature, follower) can be enemies. Duplicate keeps kind and model.
- **Items:** Give (count, to a joined player), "Lay in the scene" (looks like a small chest, crate, barrel...; players press E within 2 squares to take it; stored as `flags.foundry3d.loot` on the scene's GM-only trigger journal; max 200, names 40), "Pick up a laid item" (DM removes one), "New item" (world Item in folder "3D Items", type from the system's `Item.TYPES`).
- Messages: `content-list`, `item-create` → `content-created`, `item-give` → `content-result`, `loot-place`, `loot-remove`, `loot-take`, broadcast `loot` {items}; `enemy-place` entries may carry `ref` {src: "world" | compendium collection, id} and `model`. All DM-only except `loot-take` (turn rules apply; a reset turn puts picked-up loot back).
- **Swappable backend:** the bot touches Foundry content only through `foundry.js` listContent, contentEnemy, createItem, giveItem, saveLoot/loadLoot (plus enemyPlace); a no-Foundry mode replaces these.
- The DM sees laid items only while editing the shown scene; script objects and laid items are never saved into scene files nor picked by the builder.
- Fresh review found 11 problems (loot duplication on slow Foundry, malformed loot crashing the hint, reset-turn losing loot, DM view showing loot in the wrong scene, HP-less actors as enemies, message size, import races, stale player list, panel status on errors); fixed. Known gap (as before): the bot trusts the message's `from`, and replies to the DM are readable by a modified client.

### Items lying in the scene (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** placed items "cannot be selected, deleted, moved, or interacted with by the players". Two causes: the Item tool put them on the build level's flat plane, not on the hill or floor that was clicked, so they lay at a height no player reached; and Select left them out.
- `client/dm_laid.gd` (`dm.laid`): picking, dragging, removing in both modes. They stay out of the scene file and of `builder.sel`; undo steps are messages (`"char": "laid"` on the undo stack), also with Ctrl+Z in Play mode. The bot keeps what was removed in `lootGone` until it stops.
- `scene_view.gd laid_y` = the height an item really lies at. Everything that asks how far away one is has to use it, not the saved `y`: older ones have a wrong one. `LAID_MODELS` = what they look like; the Library has no coffin and no altar, so those two are still made in code.
- Messages: GM `loot-move {scene, items:[{id,x,y,z}]}`, `loot-remove {scene, ids}`, `loot-back {scene, ids}`; bot `loot-laid {scene, id}` to the GM who laid it; `loot-take` carries `y`.
- Check: `xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_laid.js`.

### NPCs own money and trade when asked (owner reports, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "Why can't an NPC be given or own silver?"; "Players cannot initiate trades with NPCs."
- Money: Mörk Borg's `creature` has no silver, and Foundry drops numbers a type doesn't know. Whoever has no such place keeps it in the flag `foundry3d.purse` (`core.js` `moneyAt`, `moneyOf`, `loot`). Read and write money only through these; `path` ("system.silver") stays its name in messages. The GM sees and changes it in Stats and items; Fill the scene gives it to the creature instead of laying it at its feet.
- Trade: E at a neutral or friendly creature (`tr` in positions); the GM answers for it, as for characters nobody plays; its owner needs no asking. Enemies aren't offered; Selection > Attitude changes that.
- Check: `node tools/check_trade.js`.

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

### Lootable bodies (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "Never despawn bodies! Let them be reminded of the corpses they leave behind!" Nothing but the GM's Delete (and Reset triggers, for creatures a script made) removes one. Never add a clean-up.
- E at a body = `client/loot_window.gd`: Take, Take all. Items really move between the Foundry actors (`rules-bot/bodies.js body`), one take at a time (`bot.js openBody`), so nothing is ever handed out twice. In a fight only on one's own turn; looking is always allowed. A reset turn puts things back (`turn.player.bodyTaken`).
- What can be taken is the module's rule `loot` (`systems/README.md`, "Bodies"): items, and money kept as a number on the actor.
- A creature's token is its body. A player's dead character is one while it stands in the scene; when it leaves (new character, next scene) `leaveBodies` puts a linked token there, flags `foundry3d {enemy, body, scene, look}`. The same actor, so the same items. Anything that lists a player's characters by token has to leave out `flags.foundry3d.body`.
- **Those who are down** (rule `fallen`, any state) can be searched like the dead (owner ask, built 2026-12-29); creatures at 0 HP count as dead anyway.
- Alive again: it gets up where the body lies (`raiseBodies`). Removed by the GM: actor flag `foundry3d.bodyGone` until it lives again.
- The dead are not in `positions` but in `bodies {scene, list, gone, all, first}`: everything when somebody comes to a scene, then only changes, always before `positions`. Bodies at rest are skipped in `main.gd`'s frame loop.
- E with a door, a laid item or a USES trigger at hand: that wins unless the body is looked at (`_body_near`), or a body in a doorway would block the door for good.
- Messages: client `body-look {who}`, `body-take {who, all | items, money}`, `body-close`, who = {userId} or {id}; bot `body {who, name, items, money, note}` (again when somebody else changes it), `body-closed {text}`.
- Check: `godot --headless --path client res://tests/body_check.tscn`.
- Known: each body on screen costs as much to draw as a living character.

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
- **In a fight (owner, 2026-12-29):** getting on costs the action (`bot.js` `ride-on`, `pay`); it comes back if getting on fails. Getting off is free.
- **Weight:** a warning only, it never refuses anything ("the entire party mount an ultra-strong baby monkey"). `bot.js weigh` asks the module's rule `load` (riders' bodies, all they have, the cargo); the GM's "Carries up to" (`ride.c`) goes first. Positions `ld` [weight, most, unit]. Mörk Borg has no weights for bodies: those in `data/load.json` are ours.
- **Either hand (owner, 2026-12-25: "They should be mirrored and allowed in any hand"):** nothing may tie an item to one hand. Item flag `foundry3d.hand`, else the usual one; two one-handed weapons are fine. `character_parts.gd in_hand` mirrors the mesh itself (Godot doesn't light a mirrored transform); `mirror_clip.gd` makes the left-handed attack from the usual one, on any skeleton. Check: `tests/either_hand_check.tscn`.
- `itemChanged` and Equip share `takes` and `makesRoom` in Mörk Borg's `rules.js`; a torch takes a hand for attacks per turn too.
- Checks: `node tools/check_hauling.js` (two players), `node tools/check_vehicles.js`. `check_followers.js` failed on one step before this already.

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

### Players place items (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** players "don't currently have a way to place torches in the world to help sight and navigation"; "The players should be able to place those items in the world, pick them up, move them, etc. using the same gizmo"; reach "should be somewhat generous".
- What a player puts down is an entry of the same list as the GM's laid items (`bot.js lootOf`), with `k, doc, by, who, lit` (`rules-bot/placing.js` explains them). `doc` = the whole Foundry item: it is either on the character or in the scene, through `trade.js safely`, whatever stops halfway. Never send `doc` to clients.
- Reach is a true distance from the body; the client only shows it, the bot decides. Not for the GM.
- **Every player within reach may move, put out or take whatever lies there, the GM's items too** (owner, 2026-12-26: a rule that only its owner may "breaks a core tenant"). Never build in a restriction for players that the owner didn't ask for.
- Whoever is played as a creature picks up items too (owner, 2026-12-27, about "Enemies don't pick up items.": "an infuriatingly pointless limitation"); they go into that creature's own copy of the actor (`bot.js giveTo`).
- **Moving one's own thing (owner ask, built 2026-12-29):** P takes a laid item in hand as the same ghost as a new one (`placing.gd carry`, `again` = its id, its picture hides in `view.flying`); a click puts it there (`item-move`, `live: false`), P again opens the gizmo, a right click leaves it where it was.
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
- **"Ask me" and no button (owner asks, built 2026-12-29):** the size `ask` makes `throwing.js look` call `askGm`; `bot.js askThrow` puts the question to the GM (`permits.js`, one open question per item name) and keeps the answer as that name's size ("" or `none`). `no-throw {names}` tells every client which names can't be thrown (when somebody joins, and with each change); `item_list.gd` then leaves the Throw button out. The bot still refuses by itself.
- A burning thing gives light while it flies: `throwing.gd on_thrown` registers it with `view.fx.set_carried("thrown:...")`, as carried torches do.
- The d4 for improvised weapons is not in the Foundry system; it is from Alchemy RPG's help page for Mörk Borg, in `data/throw.json`.
- A question a game asks itself, without the bot: `roll_prompt.gd ask_here`.
- Check: `xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_throw.js`.

### Weights and carrying too much (owner report, built 2026-12-27, awaiting the owner's test)

- **Owner's words:** "I don't see anywhere to set the weight of items, or determine how or why they are overweight." Every warning about a rule needs its numbers and the way to change them beside it, in the game.
- All of it is in the rules module: `rules.js` `loadOf`, `weightText`, `weigh`; the Foundry system does the counting (`carryingWeight`, `totalCarryWeight`), never our own sum. The switch is Foundry's own `morkborg.trackCarryingCapacity`, through the rule `switches`.
- Sheet blocks can have a `number` to type (`sheet.gd _number`); a fresh sheet never sends or loses what is half typed (`item_list.gd _typing`). `anytimeKinds` in `data/system.json` = sheet buttons that aren't bound to turns.
- "Thrown as" (`item_weight_box.gd`) is only how far something flies, not this weight.
- Check: `node tools/check_weight.js` (`MB=<source of the Foundry system>` = with its real code).
