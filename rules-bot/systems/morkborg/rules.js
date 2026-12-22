// Mörk Borg: runs the Foundry system's own attack and defence.
//
// The system asks for the numbers in a dialog, then rolls and posts its own chat
// card. Here that dialog is caught before it opens, filled in and "pressed", and
// the dice the system rolled are read. The system adds armor, shield,
// encumbrance and ammo by itself. It only announces the damage; the HP is
// written here.

module.exports = (data) => {
  const SYSTEM = "systems/morkborg/module/actor/";
  const FISTS = "foundry3d-fists";
  const esc = (t) => String(t ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const hpOf = (actor) => ({ value: Number(actor?.system?.hp?.value ?? 0), max: Number(actor?.system?.hp?.max ?? 0) });

  // One roll at a time: catching the dialog and the dice changes things for the whole page.
  let last = Promise.resolve();
  const alone = (fn) => {
    const run = last.then(fn);
    last = run.catch(() => {});
    return run;
  };

  // Runs attack.js or defend.js of the system. fill: dialog field -> value;
  // drField: the field with the final DR. Returns { dr, rolls } in the order rolled.
  async function runBuiltIn({ file, title, call, fill, drField, drMod }) {
    if (!game.settings.get("morkborg", "hitAutomation")) {
      throw new Error("Turn on hit automation in Foundry's Mörk Borg settings.");
    }
    const mod = await import(foundry.utils.getRoute(SYSTEM + file));
    const RealDialog = globalThis.Dialog;
    const realEvaluate = Roll.prototype.evaluate;
    const dice3d = game.dice3d; // Dice So Nice can stall the bot's page: off for this roll
    const rolls = [];
    try {
      if (dice3d) game.dice3d = undefined;
      let caught;
      const opened = new Promise((resolve) => { caught = resolve; });
      globalThis.Dialog = new Proxy(RealDialog, {
        construct(target, args, newTarget) {
          if (args[0]?.title !== game.i18n.localize(title)) return Reflect.construct(target, args, newTarget);
          return { render() { caught(args[0]); return this; } };
        },
      });
      const dialog = await Promise.race([opened, call(mod).then(() => null)]);
      globalThis.Dialog = RealDialog;
      if (!dialog) throw new Error("The Mörk Borg system didn't ask for its roll.");

      const html = $(`<div>${dialog.content}</div>`);
      const fields = html[0].querySelector("form").elements;
      for (const [name, value] of Object.entries(fill)) fields.namedItem(name).value = String(value);
      dialog.render(html); // the system works out its own DR changes
      const dr = Math.max(1, Number(fields.namedItem(drField).value) + drMod); // it won't roll against 0
      fields.namedItem(drField).value = String(dr);

      // Only dice that the system's file itself rolls count, not other rolls going on in the page.
      Roll.prototype.evaluate = function (...args) {
        if ((new Error().stack || "").split("\n")[2]?.includes("/actor/" + file)) rolls.push(this);
        return realEvaluate.apply(this, args);
      };
      await dialog.buttons.roll.callback(html);
      dialog.close?.();
      if (!rolls.length) throw new Error("The Mörk Borg system made no roll.");
      return { dr, rolls };
    } finally {
      globalThis.Dialog = RealDialog;
      Roll.prototype.evaluate = realEvaluate;
      if (dice3d) game.dice3d = dice3d;
    }
  }

  // The rest of the system's sheet buttons: its own function, and what it posts in chat.
  const load = (file) => import(foundry.utils.getRoute("systems/morkborg/module/" + file));
  const card = async (actor, run, nothing) => ({ text: (await globalThis.foundry3dCards(actor, run)).text || nothing });

  // The system orders combatants by game.combat, the fight open in this page's own
  // tracker. Runs fn with game.combat being this fight (or null).
  const withCombat = (combat, fn) => {
    const was = Object.getOwnPropertyDescriptor(game, "combat");
    const back = () => { if (was) Object.defineProperty(game, "combat", was); else delete game.combat; };
    Object.defineProperty(game, "combat", { configurable: true, get: () => combat });
    let r;
    try {
      r = fn();
    } catch (e) {
      back();
      throw e;
    }
    if (typeof r?.then === "function") return r.finally(back);
    back();
    return r;
  };

  const drMod = (light) => Math.max(-10, Math.min(10, Math.round(Number(light?.drMod) || 0)));
  const d20 = (roll) => roll.terms[0].results[0].result;
  const damageOf = (rolls) => (rolls[1] ? Math.max(rolls[1].total - (rolls[2]?.total || 0), 0) : 0);

  // The system's card names neither the target nor the HP left: a line of our own does.
  const tell = (text, light, actor) => ChatMessage.create({
    content: `<p>${text}</p>` + (light?.note ? `<p><i>${esc(light.note)}</i></p>` : ""),
    speaker: ChatMessage.getSpeaker({ actor }),
    flags: light ? { foundry3d: { light } } : {},
  });

  return {
    // Who sees whom changes the DR. The defender rolls against an enemy's attack, so there it is turned round.
    light(light, kind) {
      const sign = kind === "enemyAttack" ? -1 : 1;
      const notes = [];
      let sum = 0;
      const add = (key, text) => {
        const n = sign * (Number(data.rules.light?.[key]) || 0);
        if (n) { sum += n; notes.push(`${text} (DR ${n > 0 ? "+" : ""}${n})`); }
      };
      if (!light.attacker.sees) add("targetUnseen", "can't see the target");
      if (!light.target.sees) add("attackerUnseen", "unseen by the target");
      if (light.attacker.light === "dark") add("attackerInDark", "attacker in darkness");
      if (light.target.light === "dark") add("targetInDark", "target in darkness");
      light.drMod = sum;
      light.note = notes.length ? "Light: " + notes.join(", ") : "";
    },

    attack: ({ actor, itemId, target, targetName, light }) => alone(async () => {
      const before = hpOf(target);
      if (before.value <= 0) throw new Error(targetName + " is already dead.");
      // The weapon they picked, or bare hands (an item that exists only here).
      const picked = itemId ? actor.items.get(itemId) : null;
      if (itemId && picked?.type !== "weapon") throw new Error("That weapon is no longer on your sheet.");
      const weapon = picked || {
        id: FISTS, name: "Fists", img: actor.img, type: "weapon",
        system: { weaponType: "melee", damageDie: data.rules.unarmedDie, critOn: 20, fumbleOn: 1, usesAmmo: false },
        getRollData() { return { ...this.system }; },
      };
      // Creature armor is free text such as "-d2": only its die, as the system subtracts it itself.
      const armor = /\d*d\d+/i.exec(String(target.system?.armor || ""))?.[0] || "";
      const items = actor.items;
      if (weapon.id === FISTS) items.get = (id, ...rest) => (id === FISTS ? weapon : Object.getPrototypeOf(items).get.call(items, id, ...rest));
      let r;
      try {
        r = await runBuiltIn({
          file: "attack.js", title: "MB.Attack", call: (m) => m.attack(actor, weapon.id),
          fill: { attackbasedr: data.rules.attackDR, targetarmor: armor }, drField: "attackmodifieddr", drMod: drMod(light),
        });
      } finally {
        if (weapon.id === FISTS) delete items.get;
      }
      const hit = r.rolls.length > 1;
      const die = d20(r.rolls[0]);
      const damage = damageOf(r.rolls);
      const hp = Math.max(before.value - damage, 0);
      if (damage > 0) await target.update({ "system.hp.value": hp });
      await tell(`<b>${esc(actor.name)}</b> attacks <b>${esc(targetName)}</b> with ${esc(weapon.name)}. ` +
        `${esc(targetName)}: ${hp} HP left${hp <= 0 ? " (dead)" : ""}.`, light, actor);
      const crit = hit && die >= Number(weapon.system?.critOn ?? 20);
      const fumble = !hit && die <= Number(weapon.system?.fumbleOn ?? 1);
      return {
        weapon: weapon.name, ranged: weapon.system?.weaponType === "ranged",
        total: r.rolls[0].total, dr: r.dr, hit, damage, crit, fumble,
        outcome: game.i18n.localize(crit ? "MB.AttackCritText" : hit ? "MB.Hit" : fumble ? "MB.AttackFumbleText" : "MB.Miss"),
        hpBefore: before.value, hp, maxHp: before.max, dead: hp <= 0,
      };
    }),

    defend: ({ actor, attacker, attackerName, light }) => alone(async () => {
      const before = hpOf(actor);
      // The creature's attack is free text such as "Claws d6". Brackets, so that a fumble doubles all of "d6+1".
      const text = String(attacker?.system?.attack || "");
      const found = /\d*d\d+(?:\s*[+-]\s*\d+)?/i.exec(text)?.[0].replace(/\s/g, "") || data.rules.creatureAttackDie;
      const r = await runBuiltIn({
        file: "defend.js", title: "MB.Defend", call: (m) => m.defend(actor),
        fill: { defensebasedr: data.rules.defendDR, incomingattack: /[+-]/.test(found) ? `(${found})` : found },
        drField: "defensemodifieddr", drMod: drMod(light),
      });
      const die = d20(r.rolls[0]);
      const damage = damageOf(r.rolls);
      const hp = before.value - damage; // below 0 is allowed
      if (damage > 0) await actor.update({ "system.hp.value": hp });
      await tell(`<b>${esc(attackerName)}</b> attacks <b>${esc(actor.name)}</b>${text ? ` (${esc(text)})` : ""}. ` +
        `${esc(actor.name)}: ${hp} HP left.`, light, actor);
      return {
        attack: text, defend: r.rolls[0].total, dr: r.dr, hit: r.rolls.length > 1, damage,
        crit: die === 20, fumble: die === 1,
        outcome: game.i18n.localize(die === 20 ? "MB.DefendCritText" : r.rolls.length < 2 ? "MB.Dodge" : die === 1 ? "MB.DefendFumbleText" : "MB.YouAreHit"),
        hpBefore: before.value, hp, maxHp: before.max, dead: hp <= 0,
      };
    }),

    // What armor and a heavy load add to the DR of an ability test. The system only
    // writes it on its card.
    testPenalty({ actor, ability }) {
      let n = 0;
      if (["strength", "agility"].includes(ability) && actor.isEncumbered?.()) n += 2;
      if (ability === "agility") n += Number(CONFIG.MB.armorTiers[actor.equippedArmor?.()?.system?.tier?.max]?.agilityModifier) || 0;
      return n;
    },

    async rest({ actor, length, food, infected }) {
      if (!["short", "long"].includes(length) || !["eat", "donteat", "starve"].includes(food)) throw new Error("Pick how you rest.");
      const m = await load("actor/rest.js");
      return card(actor, () => m.rest(actor, length, food, infected), "Nothing happens.");
    },

    async omens({ actor }) {
      const m = await load("actor/omens.js");
      return card(actor, () => m.rollOmens(actor), "Foundry rolls Omens only for a character with a class.");
    },

    async broken({ actor }) {
      const m = await load("actor/broken.js");
      return card(actor, () => m.rollBroken(), "Foundry's Broken table wasn't found.");
    },

    async getBetter({ actor }) {
      const m = await load("actor/get-better.js");
      return card(actor, () => m.getBetter(actor), "Done: see your sheet.");
    },

    async morale({ actor }) {
      const m = await load("actor/morale.js");
      return card(actor, () => m.checkMorale(actor), "See Foundry's chat.");
    },

    async reaction({ actor }) {
      const m = await load("actor/reaction.js");
      return card(actor, () => m.checkReaction(actor), "See Foundry's chat.");
    },

    // Everyone for themselves, instead of the d6 for the whole side: the dice for one combatant.
    individualInitiative: () => data.rules.individualInitiative,

    // The d6 for which side starts a round. Puts that side first and starts from the top.
    async partyInitiative({ combat }) {
      const m = await load("actor/initiative.js");
      if (!Object.hasOwn(combat, "_sortCombatants")) {
        const sort = combat._sortCombatants;
        combat._sortCombatants = (a, b) => withCombat(combat, () => sort.call(combat, a, b));
        // The system goes by the token's disposition. A player's character is never on the enemies' side.
        const friendly = combat.isFriendlyCombatant;
        combat.isFriendlyCombatant = (c) => !c.token?.flags?.foundry3d?.enemy || friendly.call(combat, c);
      }
      const r = await card(null, () => withCombat(combat, () => m.rollPartyInitiative(null)), "See Foundry's chat.");
      await combat.update({ turn: 0 });
      return r;
    },

    // Kept on the world's misery tracker, as in Foundry. No tracker yet: one is made.
    async misery() {
      const m = await load("miseries.js");
      const tracker = game.actors.find((a) => a.type === "misery-tracker") ||
        (await Actor.create({ name: "Misery tracker", type: "misery-tracker" }));
      // The system saves under "data.", a name Foundry has since changed to "system.".
      const update = (changes) => tracker.update(
        Object.fromEntries(Object.entries(changes).map(([k, v]) => [k.replace(/^data\./, "system."), v])));
      return card(null, () => m.rollMisery({ system: foundry.utils.deepClone(tracker.system), update }), "See Foundry's chat.");
    },
  };
};
