# Rules modules

One folder per game system. The folder's name is the Foundry system id
(`morkborg`, `dnd5e`, `pf2e` ...). The rules bot picks the folder that matches
the Foundry world. With no match the game still runs: scenes and movement work,
attacks are off.

A module only runs dice and rules, and uses the Foundry system's own code
wherever it can. Everything players see is the 3D client's job.

## Files

- `manifest.json`: `id` (same as the folder), `title`, `interface` (now 1).
- `rules.js`: the rules. It runs inside the bot's Foundry page, so it can use
  Foundry's globals (`game`, `CONFIG`, `Roll`, `ChatMessage` ...), but not
  Node's `require`.
- `data/*.json`: numbers and lists. `data/rules.json` arrives as `data.rules`.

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
      async attack({ actor, itemId, target, targetName, light }) { ... },
      async defend({ actor, attacker, attackerName, light }) { ... },
      testPenalty({ actor, ability }) { ... },
      async rest({ actor, length, food, infected }) { ... },
      async omens({ actor }) { ... },
      async broken({ actor }) { ... },
      async getBetter({ actor }) { ... },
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

**light(light, kind)** is called before `attack` (kind `"attack"`) and `defend`
(kind `"enemyAttack"`). `light` holds `attacker` and `target`, each
`{ light: "dark" | "dim" | "bright", sees: true | false }`, and `distance` in
squares. Set `light.drMod` (what it does to the difficulty of the roll) and
`light.note` (a line for the chat). Foundry's `foundry3d.lightCheck` hook runs
after it and may change both.

**attack** is a player character attacking a creature with the weapon `itemId`
("" = bare hands). Returns:

    weapon (name), ranged, total, dr, hit, crit, fumble, damage, outcome,
    hpBefore, hp, maxHp, dead

**defend** is a creature attacking a player character. Returns:

    attack (text), defend (the roll's total), dr, hit, crit, fumble, damage, outcome,
    hpBefore, hp, maxHp, dead

`hit` means the creature hit. `crit` and `fumble` are the defender's. `outcome` is
the result in the system's own words, for the player's screen.

**testPenalty** returns what is added to the difficulty of an ability test in a
trigger or a macro (0 = nothing).

**rest** (`length` "short" or "long"; `food` "eat", "donteat" or "starve"),
**omens**, **broken** and **getBetter** are buttons on the character sheet.
**morale**, **reaction** and **misery** are the GM's. All of them return `{ text }`:
what the screen shows. A button is hidden when the module doesn't have its rule.
`globalThis.foundry3dCards(actor, run)` runs a function of the Foundry system
and returns the text it posted in chat.

The GM picks how a fight decides who goes when. **partyInitiative** rolls for which
side starts a round, puts that side first in `combat` (Foundry's Combat) and
returns `{ text }`: it runs when the fight starts and after every round.
**individualInitiative** returns the dice formula each combatant rolls once instead
(for Mörk Borg `individualInitiative` in `data/rules.json`). Without
partyInitiative there is no such choice: Foundry's own initiative is used.

## A module for another system

Copy a folder, rename it to the system's id, change `manifest.json`, and write
`rules.js` and `data/` for it.
