# Rules modules

One folder per game system. The folder's name is the Foundry system id
(`morkborg`, `dnd5e`, `pf2e` ...). The rules bot picks the folder that matches
the Foundry world. With no match the game still runs, plainly (`rules-bot/core.js`): scenes, movement,
hit points, ability tests, macros, triggers, creatures and a simple character sheet work, read off the
world's own actors; attacks are off. Nothing outside this folder knows a game system.

A module only runs dice and rules, and uses the Foundry system's own code
wherever it can. Everything players see is the 3D client's job.

## Files

- `manifest.json`: `id` (same as the folder), `title`, `interface` (now 2).
- `rules.js`: the rules. It runs inside the bot's Foundry page, so it can use
  Foundry's globals (`game`, `CONFIG`, `Roll`, `ChatMessage` ...), but not
  Node's `require`.
- `import.js` (optional): reads character sheets ("Importing sheets"). It runs in the bot, not in Foundry's page.
- `data/*.json`: numbers and lists. `data/rules.json` arrives as `data.rules`.
  `data.metresPerSquare` comes from the game: distances are decided in squares, and people read metres.

## The GM's own numbers

Put them in `rules-bot/systems-local/<system id>/`, in a file with the same name
as the one in `data/`, holding only what differs. For Mörk Borg attacks against
DR 10, `systems-local/morkborg/rules.json` is:

    { "attackDR": 10 }

Updates never touch that folder. Changes count from the next start of the bot.
`lightRules` in the bot's `config.json` still works too.

## rules.js

    module.exports = (data) => ({
      light(light, kind) { ... },
      lightKinds({ attacker, target }) { ... },
      attack({ attacker, target, itemId, light, sight, place, area, lights }) { ... },
      async flow({ state, choice, attacker, target, targets, names }) { ... },
      range({ actor, itemId }) { ... },
      abilities({ actor }) { ... },
      hud({ actor }) { ... },
      sheet({ actor }) { ... },
      async act({ actor, item, action, say }) { ... },
      async test({ actor, ability, light }) { ... },
      about({ actor }) { ... },
      async importSheet({ actor, data, items, fromPack }) { ... },
      use({ attacker, itemId, sight, place, area, lights }) { ... },
      area({ actor, itemId, ability }) { ... },
      hurt({ actor, before, hp }) { ... },
      lowestHp({ actor }) { ... },
      fallen({ actor }) { ... },
      loot({ actor }) { ... },
      async hands({ actor, free, itemId }) { ... },
      load({ actor, riders }) { ... },
      async switches({ set }) { ... },
      itemLight({ item }) { ... },
      lights({ actor }) { ... },
      async hold({ actor, item, hand, ifRoom }) { ... },
      testPenalty({ actor, ability, place }) { ... },
      effects({ actor }) { ... },
      turn({ actor, kind, used, place }) { ... },
      cost({ actor, what, itemId, action, used, counts, place }) { ... },
      distance({ actor, kind, points, speed }) { ... },
      async rest({ actor, length, food, infected }) { ... },
      async omens({ actor }) { ... },
      async broken({ actor }) { ... },
      async getBetter({ actor }) { ... },
      async giveBetter({ actors }) { ... },
      async morale({ actor }) { ... },
      async reaction({ actor }) { ... },
      async partyInitiative({ combat }) { ... },
      individualInitiative() { ... },
      async misery() { ... },
    });

Leave out what the system doesn't have. Throw an `Error` with a readable text
when something can't be done: the player sees that text.

`actor`, `target` and `attacker` are Foundry Actor documents. The module writes
the lost hit points to them itself.

**light(light, kind)** is called before an attack, once for every kind that
`lightKinds` returns: `"attack"` (the attacker rolls to hit) and `"enemyAttack"` (the
target rolls to defend). The results reach `attack` as `light[kind]`. `light` holds `attacker` and `target`, each
`{ light: "dark" | "dim" | "bright", sees: true | false }`, and `distance` in
squares. Set `light.drMod` (what it does to the difficulty of the roll) and
`light.note` (a line for the chat). Foundry's `foundry3d.lightCheck` hook runs
after it and may change both.

### Flows: rolls that somebody is asked for

An attack, and whatever follows from it, runs in steps. The module says what to ask
whom; the bot (`flows.js`) puts the question to the right player, waits as long as it
takes, and comes back with the answer. The player's screen is the same for every system.

**attack** starts one. Any character or creature can attack any other. It returns the
flow's `state`: plain data (it is kept as JSON between the steps) with `kind: "attack"`
and whatever the module wants to remember. `itemId` is the weapon ("" = bare hands or a
creature's own attack).

**flow** goes on from `state` (with `choice`, the id of the answer, unless it just
started) until the next question or the end. It returns:

    state     the changed state
    shows     [{ who: "attacker" | "target", text, good }], what everyone in the scene sees
              (start: true = only says that it begins: called off after that, the attack isn't used up)
    prompt    the next question, or null when it is over:
              { who: "attacker" | "target", title, text, note, choices: [{ id, label, hint }], basic }
    worked    true once an ability took effect ("Turns")
    result    once the attack is decided, else null: { weapon, ranged, total, dr, hit, crit,
              fumble, damage, outcome, hpBefore, hp, maxHp, dead }
    changes   hit points an ability changed: [{ target, amount, hp, maxHp, dead }]
    next      flows that follow, such as a Broken roll: [{ state, target, attacker }]

`basic` is the id of the choice that is the plain roll: the GM's "Roll for them" button takes it
without asking anybody. Left out, it is the first choice; `""` = somebody has to decide.

`target` in `changes` and `next` is an index in `targets`, or -1 for whoever acted. Left
out of `next` it means the attack's target.

`outcome` is the result in the system's own words. Post each roll in Foundry's chat
yourself. `names.attacker` and `names.target` are the names to show. Write a creature's real
name: whoever isn't to know it gets "Unknown creature 2" from the core (`names.js`). Never write a
creature's hit points in a text ("-3 HP" is fine, "1 HP left" is not).

**abilities** lists everything a character or creature can do to somebody:
`[{ id, name, hint, group, many }]`. `id` is the flow it starts, a colon and which one:
`"attack:<itemId>"` or `"use:<itemId>"`. `many` = it may have several targets, or none.
`"test:<ability>"` is an ability test; `alone` = it has no target and is rolled at once.

**use** starts the flow of anything that isn't an attack (a scroll, a feat, an item). It
returns the state like `attack`. `flow` gets the targets as `targets`:
`[{ index, name, actor }]`.

### The dice log

Every roll in Foundry's chat goes to everyone's dice log with its dice, whoever made it
(`foundry.js installRolls`). The core knows the dice and totals; the words come from the module:

- A card the module posts itself: give the message its `rolls` and the flag `foundry3d.roll`
  `{ what, vs, dr, good, result, notes: [], rolls: [{ label }] }`, all optional. `good` colours the
  result (true, false or null). Rolls made without a card's `rolls` are added by the core.
- `rollCard({ message, toText })`: the same object read from a card of the system's own, or null.
- `foundry3dRolls.say(text, good)`: a line without dice, such as an Omen that is spent. A `shows`
  entry that is in the log already has `logged: true`.
- Hidden rolls: the core whispers the cards to the GMs. `flow` gets `hidden`: then leave numbers of
  the hidden rolls out of what the next question says.

### Distances

The game only measures: how far apart two characters are in a straight line, from middle to
middle, in squares and to a tenth (height counts), and
whether a wall, a shut door or a storey's floor stands between them. The module decides
what that means.

**range** says how far a weapon reaches (`itemId` "" = bare hands or a creature's own
attack); each entry of `abilities` carries the same as `range`. null = no limit.

    { sight: true, bands: [{ to: 1, label: "In reach" }], tooFar: "Too far", blocked: "Blocked" }

The first band whose `to` (squares) is not less than the distance counts. `"ok": false`
in a band means it can't be used there, `"dr"` changes the DR there. `sight` = needs a
clear line. The players' screens draw the ring and show the words from this. The ring is
there for what reaches up to 8 squares, as a bow's would be a line on the horizon; `"ring": true`
or `false` beside `bands` decides it for a single kind of weapon.

**attack** and **use** get what was measured as `sight`: `{ dist, los }` (for `use` a list,
one per target). They throw an Error with the reason to refuse; nothing is used up then.

Mörk Borg's distances are in `data/ranges.json`: `melee`, `ranged`, `ability` (scrolls,
feats, items: no limit), and `byName` for single weapons: `"Longspear": 3` (squares) or
bands of its own. A flag `foundry3d.range` on the Foundry item goes before all of them.
`rangedCreatureWords` are the words in a creature's attack that make it a ranged one.

### Areas

Something can work on everybody in a circle, a cone or a line. The game lets people aim it, stops it at walls, and
finds out who is in it. The module says what has an area, and what happens to those in it.

**area({ actor, itemId, ability })** returns the area of something (`ability` is its id from `abilities`), or null. A
module without this function has no areas, and the GM isn't offered any.

    { shape: "circle", size: 4 }                          a circle where one aims; size = its radius
    { shape: "circle", size: 4, self: true }              around whoever does it, who isn't hit
    { shape: "cone", size: 6, angle: 53 }                 from whoever does it, angle in degrees
    { shape: "line", size: 20, width: 1 }                 the same, width from side to side

in squares. `walls: false` = walls don't stop it. The data of Foundry's own templates can be returned as it is, which
is what many systems keep on their items: `{ t: "circle" | "cone" | "ray", distance, angle, width, units: "ft" | "m" }`
(no units = squares). What the GM sets goes before all this; it is kept in the same shape in the flag
`foundry3d.area` of the item.

**attack** and **use** then get `area` (the shape, and `dist` and `los` from whoever does it to the spot it is aimed at),
`sight` and `lights` as lists, one per target, and no `target`. `flow` gets the `targets`. What `range` says counts for
the spot. To let each of them defend, end the flow with one `next` for each: `{ state, target: index, attacker: true }`,
where `attacker: true` = whoever did this is the attacker there. `result` may have `area: true`: then nothing flies from
the attacker to each of them.

Mörk Borg's are in `data/areas.json`: `byName`, and `damage`: `"once"` (one roll for all of them, made for
the first who is hit) or `"each"`.

### Throwing

Any item can be thrown, if the module has these three (`rules-bot/throwing.js` does the rest: the line, where it comes down, who
catches it). Without them there is no Throw button.

- `throwable({actor, item})` -> `{size: "light"|"medium"|"heavy"|"none" ("" = it has no weight), load, strong}`. `load` = its weight
  compared to a medium item, `strong` = how far this character throws compared to an average one; both count only when the GM
  lets Strength and weight decide. `actor` may be missing.
- `throwing({attacker, target, itemId, light, on})` starts a flow that rolls how well it was aimed and ends with
  `thrown: {ok, crit, fumble, hit, w}`. `target` = only somebody it is to hurt, `on` = whose name to write. `w` = it as a weapon, any
  plain data with `die` ("" = it does no damage).
- `struck({attacker, target, w, hit, crit, light})` starts the flow for whoever stands where it came down, from after the roll to
  hit on. `hit` and `crit` are only there if it was aimed at them. The item is no longer the attacker's.

Mörk Borg: `data/throw.json` (Presence against DR 12, improvised weapons d4, the weights, words).

### The player's screen

The screen is made of pieces that the game itself has, the same for every system; each player can
move, resize and hide them. The module says what is in them, where they are at first, and what they
look like.

**hud** must answer at once (no `await`). It comes with every sheet. Leave out what the system doesn't have:

    { health: { value, max },
      resources: [{ name, value, max }],          rows of dots over the health
      held: { left: [{ text, lit }], right: [{ text }] },   in the two bottom corners
      hotkeys: [{ label, action }],               what the hotkey slots hold until the player changes them
      tests: [{ label, action }] }                buttons of the piece "Ability tests"

An attack's result may say `act: "bite"`: the attacker does that move (`client/whole_moves.gd` MOVES) in place of the usual swing.
An attack's result may say `hand: "left"`: with a weapon in both hands, that one strikes. `lit: true` = that line shows only while the character carries a light, `false` = only while not. `action` is what a button of the
character sheet does: `{ kind: "attack", itemId }`, `{ kind: "test", ability }`, `{ kind: "torch" }`,
`{ kind: "use" | "feat" | "power" | "equip", itemId }`.

`data/hud.json` has the rest:

- `skin`: the look, a folder in the game's `client/skins/`: colours, fonts, frames and pictures, named
  in its `skin.json` (what goes in there: top of `client/hud_skin.gd`). It is part of every build, so
  players have it. No skin = a plain look.
- `layout`: only what differs from the game's own: `{ "<piece>": { ax, ay, px, py, x, y, scale, hidden } }`.
  `ax`, `ay` = the point of the screen (0-1), `px`, `py` = the point of the piece that sits there, `x`,
  `y` = pixels from it. The pieces and their usual places are in `client/hud.gd` (LAYOUT). Hotkey bars
  (`hotbar_left`, `hotbar_right`, and any `hotbar_<more>`) also have `slots` and `vertical`.
- `words`: Mörk Borg's own texts for its `hud`.

### The game system itself

`data/system.json`; whatever is left out, the game finds out by itself or does without:

- `health`: where the hit points are (`"system.hp"`: `value` and `max` in there).
- `abilities`: `[{ "id": "strength", "name": "Strength" }]`, `abilityScores`: where they are (`"system.abilities"`,
  each a number or `{ mod }` or `{ value }`). Macros and triggers use the ids. `testDR`: for a TEST that names none.
- `creatureTypes`: the actor types in the GM's Library; `plainItem`: the item type for a thing nobody knows.
- `story`: the actor's field for who the character is, shown and written on the tab Story ("system.description"). Without it
  the usual names are tried; a system that has none keeps it in the flag `foundry3d.story`.
- `useKinds`: sheet buttons that start the flow `use` (their action's `kind`).
- `anytimeKinds`: sheet buttons that also work in a fight while it is somebody else's turn (Mörk Borg: what an item weighs).
- `gmRolls`, `creatureRolls`: `[{ rule, name, hint }]`, buttons in Combat and Selection that run a rule of this module.
  With `"party": true` (Combat) or `"many": true` (Selection) the rule gets `actors`: the players' characters, or everybody picked.
- `initiative`: `{ party, individual, hint }`, the words of that button. `macroExample`: lines of a macro.

`data/creatures.json`: what the game's own creatures are when they are first placed, by their id
(`skeleton-minion`, `skeleton-warrior`, `skeleton-rogue`, `skeleton-mage`): `{ "type", "system", "name", "items" }`. Actors that
exist already stay as they are; `items` (Foundry items: name, type, system) are also given once to those that carry nothing.
`data/characters.json`: which actor types are players' characters, and the system's own generator, as `rules-bot/characters.json`.
`"rerolls": false` in it = players' first random character stands, unless the GM allows re-rolls (Settings > Gameplay).

**switches** returns the settings this system adds to Settings > Gameplay: `[{ id, label, hint, on }]` for a tick,
`{ id, label, hint, number }` for a number. `set` = what the GM changed, `{ id: on or number }`, or null for back to the usual.
Mörk Borg has "Track ammo", which is Foundry's own setting `morkborg.trackAmmo` (`data/ammo.json` says which weapon takes
which ammo by words of their names, and the texts), "Penalty for carrying too much", which is Foundry's own
`morkborg.trackCarryingCapacity` (the texts are in `data/load.json`), and "Getting Better at the start" (`data/better.json`).

Numbers a module keeps on a character itself go into the flag `foundry3d.counts` (`{ better: 1 }`): Reset turn puts them back.
In **fields** they are a field with that path; `value` = what it shows while the flag isn't there yet.

**test** rolls an ability test the system's own way and returns `{ ability, total, text }`; null = d20 and the score.
`passed` (true / false) may say how it went, for macros that press the test's button; without it, passed = `total` is at least `testDR`.
**about** returns lines about a creature for the GM's Selection.

### The character sheet

**sheet** returns `{ summary, tabs, weapons, unarmed }`: what the Character window shows. `summary` = the texts under the
figure (name, class, the most important numbers), as in blocks below. `tabs` = `[{ id, name, left, right, items, search }]`,
as many as the system needs; the first also shows the character's animals and vehicles. The game adds the tabs Story and Look itself.

`items` is a list one can click, one line each: `{ id, name, note, on, groups, row, more }`. `id` is the Foundry item: a click
shows its description from Foundry and all its buttons. `note` stands beside the name ("d8, right hand"), `on: true` marks what
is equipped, `groups: ["Weapons"]` are the filters above the list (shown with `search: true`, together with a search field),
`row` the buttons on its line and `more` the rarer ones that only show once it is clicked (both as in a `row` below).

A tab may have `top`, a row above its list made of the parts below. An item in the list may have `color` ("rrggbb"): a
dot in the colour of the light it gives.

`left` and `right` are columns, lists of blocks (`{ left, right }` without `tabs` is a sheet with one tab):

- `{ line: true }`, `{ section: "WEAPONS" }`, `{ text, size, tone: "head" | "warn" | "soft", wrap, tip }`
- `{ row: [...] }` of texts (also `width`, or `grow: true`) and
  - `{ button: "Wear", action: { kind: "equip", itemId }, key: "Wear Leather" }`; `key` = its name on a hotkey. `ask: { title, text }` asks first.
  - `{ choice: [[value, text], ...], value, action, field }`: runs `action` with `field` set to what is picked. `key`: its name for
    `PRESS "Ammo of Bow" WITH "Arrows"` in macros. Buttons are pressed by their `key` too (else their `button`), so give each its own.
  - `{ number: "0.5", label: "Weight", tip, action, field }`: a number to type; runs `action` with `field` set to the text, when the field is left or with Enter.
  - with `form: "rest"` a choice or `{ tick: "Infected" }` only sets `field` in the action of the button with the same `form`.

`weapons: [{ id, name, equipped, range }]` and `unarmed: { name, range }` say what they attack with and how far it reaches.

**act** does what a button says and returns `{ text }` (with `rolled: true` if dice decided it, so that it can be
hidden from players), or null for what the game does itself: `hp` (`delta`), `use` (one of `quantity` less). The kinds
`test`, `attack`, `macro`, `torch`, `torch-item` (`itemId`), `torch-hand` (`hand`) and those in `useKinds` never come here. Players keep buttons on hotkeys: don't rename kinds.

### Importing sheets

`import.js` is `module.exports = (data, tools) => ({ readPdf({ fields, lines, columns }), readJson(object), clean(answer) })`.
The first two return the values found by id, `guessed` (ids to check), `name`, `source` and perhaps `warning` and `items`
(exact items of a file). The player reviews them in the fields of `data/import.json` `form`: `{ id, label, kind: "text" | "number"
(min, max) | "choice" (choices) | "list" (rows) | "long" }`. `clean` makes the answer safe (it comes from a player), and the rule **importSheet** in
`rules.js` turns it into `{ made: [items], changes: { "system...": value } }`. Without `import.js` the button isn't there.

### The log-in picture

`splash.jpg` (or `.png`, `.webp`) in the module's folder shows behind the log-in screens of worlds with
this system, unless the GM has set another. 1920 x 1080 is enough. The bot puts it into Foundry. Only
pictures that may be passed on, with their credits in `CREDITS.md` beside it.

### Weather, inside and outside

The game itself gives weather and roofs no effect on the rules; a module may. **attack**
and **use** get

    place: { weather: { kind: "rain" | "snow" | "clear", strength, wind, direction },
             attacker: { inside: true | false | null }, target: { inside } }

(`use`: `targets: [{ inside }]`, in the order of the targets.) `strength` is in percent (100 =
steady, 0 when it is clear), `wind` in metres a second, `direction` where it blows to in
degrees (0 = up on the map, 90 = right). `inside` = under a ceiling, a roof or a higher floor;
null = no screen could say. **testPenalty** gets `place: { weather, inside }`. For ability tests the
Foundry system rolls itself, the same is in `light.place` of the `foundry3d.lightCheck` hook
(kind `"abilityTest"`). Keep what a flow needs later in its `state`.

The same is kept, up to a second old, on every token in a scene, for anything else that runs in Foundry
(macros, other modules): the flag `foundry3d.place` =
`{ inside: true | false, weather: "rain" | "snow" | "clear", strength, wind, direction }`.
**turn** and **cost** get it as `place` (null = not known yet), so snow outside can slow walking.

**hurt** is told when a player's character lost hit points in another way (a trap, the
sheet). It returns null, `{ flow: state }` for a flow to start or `{ shows }`.
**lowestHp** is how far hit points may go down (0 when left out).

### Editing characters and creatures

The GM's window Stats and items (`rules-bot/stats.js`) shows every field an actor or item has in
Foundry by itself. Two rules make it nicer; both are optional.

- `fields({ doc })`: the fields to show first, for an actor or an item (`doc.documentName`), in
  order: `[{ path, label, group, kind, choices, quick, hint }]`. `path` is the place in the
  document, such as `system.hp.value`. `kind` is `text`, `number`, `bool` or `html` (else worked out from the
  value), `choices` is `[[value, name], ...]`, `quick` shows an item's field in the list of items as well.
  Everything not named here still shows, under "More fields".
- `itemChanged({ actor, item, path, value })`: what else changes with it, as
  `[{ id, changes }]` for other items, such as putting the other weapon away.

What a value does in a fight is up to `attack`, `flow` and the others. Mörk Borg: `creatureAbilities`
in `data/rules.json` (true): a creature's Strength or Presence is added to the DR to dodge it and its
Agility to the DR to hit it.

### Down and dead

**fallen** says whether somebody is down now. It is asked once a second, for whoever is in the
scene, and must answer at once (no `await`). It returns null (up), or

    { state: "out" | "dead", title, text, after, who, flow }

Everyone sees the body on the ground. The player who is in it looks down on it from above, and a
reaper watches. `"out"` = unconscious or dying: the reaper waits. `"dead"` after that: it comes for
them the next time they look at it. `"dead"` straight away: it comes at once. Then the screen goes
black with `title`. `text` is the line under it, and at the bottom of the view from above. `after` is
what happens then: `"new"` opens the window for a new character, `""` only offers it. Back to null
(healed) puts the player back on their feet at any moment. A dead character's turns in a fight are
passed over. Without this rule nobody falls.
`flow` (optional) is the state of a flow for a roll this fall still waits for (Mörk Borg: Broken). It is
asked on the player's screen, however they fell, once for each fall. Leave it out as soon as the roll is
made; a question nobody answered yet is then taken back.

`who` (optional) is what the character was, such as its class: a gravestone can say it.

**die** says how a character dies at once, when a new one takes its place: `die({ actor })` returns the
changes for `actor.update`. Without it: 0 hit points. (Its equipment is what `loot` names.)

**graves** gives the dead of the players gravestones, near the spawn point of every scene. Without it
this game system has none, and no "Gravestones" tick. It is asked when something about them may have
changed, and keeps what it needs in Foundry itself:

    graves({ actors: [{ actor, state, who, busy, how: { how, by } }], set: { on, gone } })
      -> { on, list: [{ id, n, name, what, how, by }] }

`state` and `who` are from `fallen`; `busy`: its player still sees it dying, so its stone comes later;
`how`: what killed it, in words, and `by` which creature. `set.on` = the GM's tick, `set.gone` = actor ids whose
stones the GM took away. Stone number `n` always stands at the same place. Mörk Borg's can be copied.

For Mörk Borg `data/death.json` holds the texts, `after`, and what each number of the Broken table
means (`"out"`, `"dead"`, anything else = gets up at 0 HP, such as a haemorrhage). Below 0 HP is dead.

Mörk Borg's Omens are in `data/omens.json`: what each use is called, when it is offered
(`"before"` and/or `"after"` the roll), its numbers, and `"on": false` to leave one out.

### Bodies

The dead stay where they fell, and players take what they carry. **loot** (optional) says what that is:

    { items: [{ id, stack, changes }], money: [{ path, label, n }] }

`items` are ids of the actor's items: leave out what isn't a thing, such as a class or a spell. `stack` (true):
it is added to the same item the taker has. `changes` are made to the item before it goes over, such as
`{ "system.equipped": false }`. `money` is a number on the actor (`path`) that goes to the same place on the
taker. List it at 0 too, and for creatures as well: where a type of actor has no such number, the game keeps
the money in a flag of its own (`core.js`, `moneyAt`). Players can trade the same things. Without this rule: every item with a quantity, a weight or a price.

### Fights, treasure and shops

For the GM's window "Fill the scene", and for shops. All of it is optional.

- **strength**`({ actor })`: how strong somebody is, as a number: a level, a challenge rating, or worked out. It is
  only compared with others'. Without it: the most hit points they can have.
- **price**`({ item })`: what one of it usually costs, `null` = nobody has said. Without it: `system.price` (or its `value`).
- **budget**`({ actors, level, what })`: how strong a fight (`what` "fight") or how valuable a treasure ("treasure") of
  that level is right for these characters. Without it: their strengths together, times the level's own factor.
- `data/encounters.json`, `levels`: `[{ id, name, fight, treasure }]`, the difficulties the GM can choose, with those factors.
- `data/system.json`, `itemTypes`: the types that are things (for the lists of items to draw from).

Shops take the first `money` of the rule `loot` (Bodies); without it nobody can buy.

### Status effects

The GM puts Foundry's own status effects (`CONFIG.statusEffects` of the game system) on characters and
creatures, in the game or in Foundry. The game shows them above everyone who has them, and to a player
their own with a line of text. By themselves they do nothing. **effects** (optional) is asked once a
second for whoever has any, and must answer at once (no `await`):

    { move: 0.5, notes: { prone: "Half as fast, worse in a fight" } }

`move`: how much of their usual way they can walk (1 = all, 0 = can't walk); it counts for players' walking, for
the distance in a turn, and for creatures that move by themselves; the GM's orders outside a fight go on as usual. `notes`: status id: the line the player reads.
Everything else is up to `attack`, `flow`, `use` and `testPenalty`, which find them in
`actor.statuses` (a Set of ids): refuse an attack by throwing an Error, or change a difficulty.

For Mörk Borg `data/effects.json` says it, by status id; all of it is optional, and an effect that isn't
there only shows: `act: false` = can't attack or use anything, `powers: false` = no powers, `move` as
above, `attack` and `defend` = by how much DR they are worse at hitting and at being missed (less than 0 =
better), `text` = the player's line. Mörk Borg's rules know no such effects: the numbers are the game's own
suggestion. With a file of the GM's own, `{ "prone": { "move": 1 } }` changes just that.

### Turns

In turn-based mode the game counts how far somebody walks and how often they do things (`rules-bot/turns.js`).
**turn** (optional) gives the usual numbers; it must answer at once:

    { move: 9, counts: [{ id: "attacks", name: "Attacks", n: 2, text, hint }], changes: [{ attacks: "+1" }] }

`move` is in metres. `n` = how many a turn; null = no limit (the same for `move`): then players don't see it. `actor` null = the
usual for any `kind` ("character" or "creature"), shown in the GM's window; `text` is shown there in place of a
number that depends on the character. `changes` = what this one has on it, such as a feat. Without this rule: 9 m, one attack, any
number of actions. Another system can count whatever it knows ("Bonus actions").

Instead of `move` it may return several ways to move, the usual one first; the player (Y) or the GM picks the one in use,
and what was walked already counts for all of them:

    speeds: [{ id: "walk", name: "Walk", move: 9 }, { id: "fly", name: "Fly", move: 18 }]

A change `move: "+3"`, `"-3"`, `"x2"`, `"0"` or `"no limit"` is for all of them, a plain number for the first; `move_fly` is
for that one alone.

**cost** (optional) says what something takes of that: `what` is `"attack"` or `"use"`. A module that also has
the rule **buttons** (`buttons: () => true`) is asked about every other button of the sheet (an ability test, one of the module's
own) as well, with `"button"`; without it they cost nothing. `action` is the button: `{ kind, itemId, id, ability }`, also when
there is no item. `used` is what they did this turn (`[{ what, itemId, action, cost }]`), `counts` by id `{ n, base, left }` (`base` = without the GM's and items' changes).
It returns `{ attacks: 1 }`, or throws an Error when it isn't possible. Without it an attack costs one of `attacks`,
a use one of `actions`; ids that aren't counted don't matter, and `turn` gets `used` too: so a module can note
something there for later in the same turn (Mörk Borg: how many hands there were).

So a module can offer Dash or Stride: **buttons**, and a button `{ kind: "basic", id: "dash" }` on its **sheet** or in the `hotkeys` of its
**hud**, which its **act** carries out (a line in the chat); **cost** returns `{ actions: 1 }` for it, and **turn** a change
`{ move: "+9" }` for every `used` entry with that `action`. The longer way counts at once. Listed in **abilities** as
`"basic:dash"` with `alone: true`, the GM can press it for a creature. `tools/example_rules.js` does just that, for the tests.

**distance** (optional) counts a way instead of its true length, such as on a grid: `points` = `[[x, z, y], ...]` in metres,
where they were ten times a second since they set off this turn, `speed` = the id of the way to move in use. It returns metres and
must answer at once. While somebody walks, their screen counts the true length and is put right five times a second, and
the ring on the ground is always drawn with true distances. What difficult ground adds comes on top.

The GM changes all that in the game: Combat > Turn rules... (everywhere, one scene, one fight), Combat > Movement left (the turn that is on) and Stats and
items... (one character or creature, all of a kind, an item: while it is held, or when it is used on somebody). A change is
`"12"`, `"+3"`, `"-3"`, `"x2"` or `"no limit"`, kept in the flag `foundry3d.turn` of the actor, item or active effect. `effects`
may return them too (`turn: [{ attacks: "-1" }]`). For `use` a flow says `worked: true` in the step in which it
took effect: then what the item changes when it is used starts.

For Mörk Borg `data/turn.json`: `move`; one attack for each of its `hands` (a shield takes one, a two-handed weapon both, the
same weapon strikes once), or a fixed number with `"attacks": { "character": 1, "creature": 1 }`; `actions`; and
`byName`: `{ "<item or feat>": { "move": "+3" } }`. In `data/effects.json` an effect can have `"turn": { "attacks": "-1" }`.

**testPenalty** returns what is added to the difficulty of an ability test in a
trigger or a macro (0 = nothing).

**rest** (`length` "short" or "long"; `food` "eat", "donteat" or "starve"),
**omens**, **broken** and **getBetter** are buttons on the character sheet. **getBetter** runs the system's own script for one
of the Getting Betters the GM gave (**giveBetter**) and puts a scroll it finds among the character's things.
**morale**, **reaction** and **misery** are the GM's. All of them return `{ text }`:
what the screen shows. A button is hidden when the module doesn't have its rule.
`globalThis.foundry3dCards(actor, run)` runs a function of the Foundry system
and returns the text it posted in chat.

The GM picks how a fight decides who goes when. **partyInitiative** rolls for which
side starts a round, puts that side first in `combat` (Foundry's Combat) and
returns `{ text }`: it runs when the fight starts and after every round, once a player (or
the GM) pressed the button.
**individualInitiative** returns the dice formula each combatant rolls once instead: players for
themselves, creatures by themselves
(for Mörk Borg `individualInitiative` in `data/rules.json`). Without
partyInitiative there is no such choice: Foundry's own initiative is used.

### Vehicles and animals

What new characters start with can come into the scene beside them. In `data/characters.json`:

    "companions": {
      "items": ["container"],        item types that can be one ("a donkey", "a small wagon")
      "inside": "system.items",      where such an item keeps the ids of what is in it (optional)
      "vehicleType": "container",     the actor type an object becomes that the GM makes a vehicle; none = npcType
      "list": [{ "names": ["wagon", "cart"], whole words in the name of the item or actor
                 "type": "container",         the actor type made for an item
                 "vehicle": { "m": "haul", "r": 1, "n": 1 },   none = an animal that follows
                 "look": { "obj": "asset:..." } }] }           none = its picture in Foundry

`vehicle`: `m` "haul" (it has to be pulled) or "self", `r` 1 = rideable, `n` seats, `s` speed in squares a second,
`f` 1 = whoever pulls it needs both hands (usual for "haul"). The GM and its player can change all of it later.
Actors that the system's own generator makes along with a character come too: as a vehicle if the list says so, else as a follower.
Items that aren't in the list stay items. Characters that exist already are left as they are.

**hands** returns the names of what a character holds, or null for somebody who needs no hands to pull (creatures).
`free`: they put it away. `itemId`: they attack with this one; only what it leaves no hand for counts.
Without it nothing is ever put away.

**load** (at once) returns `{ weight, most, unit }`: what an animal or vehicle has on it, with the actors in `riders`
(their bodies and all they have), and how much it can carry (0 = nobody knows). More than that is only shown as a
warning. The GM's own "Carries up to" goes before `most`. Without this rule the weights of the items count
(`system.weight` times the quantity). Mörk Borg's numbers are in `data/load.json`: `body` = what a rider weighs
(`usual`, or `byName` with a word of the name), `most` by such a word, else the container's own capacity or
Strength + `strengthPlus`. It counts in the system's own item spaces.

For Mörk Borg `data/hands.json`: `byName` = `{ "<item>": hands }` where it isn't what the item says (weapons have their own "Hands" in Foundry; all else takes one). How many hands there are is
`hands` in `data/turn.json`.

### Light

What somebody has in their hands or wears lights up the place while it is there: the core puts the light on the token
and takes it off again (`core.js`). What counts for an item: its own flag `foundry3d.light` `{ on, bright, dim, color }`
(metres; `dim` = how far it reaches at all), else what the GM set for all items of that name, else the rule below,
else the plain torch. A light that was set on the token in Foundry by hand stays until L is pressed.

**itemLight** (at once) returns `{ on, bright, dim, color }` for an item, as far as it knows (`{}` = it gives none, but
could be set to), or null when it can't be held or worn. Mörk Borg: `data/lights.json`, `kinds` by words of the name.
**lights** (at once) returns what this actor has that gives light, `[{ item, on, hand }]`: `on` = it is held or worn,
`hand` = it can be their torch. The first one is the torch until the player picks another. null = nobody asks (creatures).
**hold** takes such an item in `hand` ("left" or "right"), putting away what is in its way, and returns the ids of
that; `hand` "" puts it away; `ifRoom` = only if nothing has to go for it. The key L uses it: it takes the torch and
puts it away, and takes up again what had to go.
Without `lights` and `hold`, L gives the token a plain torch and takes it off.

## A module for another system

Copy a folder, rename it to the system's id, change `manifest.json`, and write
`rules.js` and `data/` for it.
