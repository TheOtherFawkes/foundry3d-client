// Mörk Borg: attacks, defence and Broken, one roll at a time.
//
// An attack is a flow of steps: roll(s) until somebody has to decide something,
// then a question for that player, then on from their answer (README.md, "Flows").
// The numbers, dice and words come from the Foundry system (its armor tiers,
// equipped items, load, translations, Broken table) and from data/*.json, and
// every roll is posted with the system's own chat card.

module.exports = (data) => {
  const esc = (t) => String(t ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const hpOf = (actor) => ({ value: Number(actor?.system?.hp?.value ?? 0), max: Number(actor?.system?.hp?.max ?? 0) });

  // One at a time: what a table drawn from posts in chat names nobody, so two at once would mix.
  let last = Promise.resolve();
  const alone = (fn) => {
    const run = last.then(fn);
    last = run.catch(() => {});
    return run;
  };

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
  // The system's card names neither the target nor the HP left: a line of our own does.
  const tell = (text, light, actor) => ChatMessage.create({
    content: `<p>${text}</p>` + (light?.note ? `<p><i>${esc(light.note)}</i></p>` : ""),
    speaker: ChatMessage.getSpeaker({ actor }),
    flags: light ? { foundry3d: { light } } : {},
  });


  // ---------- Attacks, step by step ----------

  const isCharacter = (actor) => actor?.type === "character";
  const t = (key) => game.i18n.localize(key);
  const hasHitRoll = (attacker, target) => isCharacter(attacker) || !isCharacter(target);
  const signed = (n) => (n < 0 ? ` - ${-n}` : n > 0 ? ` + ${n}` : "");
  const evaluate = (formula, from = {}) => new Roll(formula, from).evaluate();

  // What they attack with, as plain data. itemId "" = bare hands; a creature has only its attack text.
  function weaponOf(actor, itemId) {
    if (!isCharacter(actor)) {
      const text = String(actor.system?.attack || "");
      return { id: "", name: text, ranged: false, critOn: 20, fumbleOn: 1,
        die: /\d*d\d+(?:\s*[+-]\s*\d+)?/i.exec(text)?.[0].replace(/\s/g, "") || data.rules.creatureAttackDie };
    }
    const item = itemId ? actor.items.get(itemId) : null;
    if (itemId && item?.type !== "weapon") throw new Error("That weapon is no longer on the sheet.");
    if (!item) return { id: "", name: "Fists", ranged: false, die: data.rules.unarmedDie, critOn: 20, fumbleOn: 1 };
    const sys = item.getRollData();
    return { id: item.id, name: item.name, ranged: sys.weaponType === "ranged", die: String(sys.damageDie || data.rules.unarmedDie),
      critOn: Number(sys.critOn ?? 20), fumbleOn: Number(sys.fumbleOn ?? 1) };
  }

  // The system's own chat card for one roll.
  async function post(actor, cardTitle, rollTitle, roll, lines, more = {}) {
    const m = await load("utils.js");
    await m.showRollResultCard(actor, { cardTitle, rollResults: [{ rollTitle, roll, outcomeLines: lines.filter(Boolean) }], ...more });
  }

  const omensOf = (actor) => (isCharacter(actor) ? Number(actor.system?.omens?.value ?? 0) : 0);
  const uses = data.omens?.uses || {};
  // The choices for spending an Omen on `list` ([use id, what it does here]); none left = no choices.
  const omenChoices = (actor, when, list) => (omensOf(actor) < 1 ? [] : list
    .filter(([id]) => uses[id] && uses[id].on !== false && (!uses[id].when || uses[id].when.includes(when)))
    .map(([id, hint, as]) => ({ id: "omen:" + (as || id), label: uses[id].label, hint, spends: true })));
  async function spend(x, who, id) {
    const actor = x[who];
    const left = omensOf(actor);
    if (left < 1) throw new Error("No Omens left.");
    await actor.update({ "system.omens.value": left - 1 });
    const text = `${x.names[who]} spends an Omen: ${uses[id]?.label || id}.`;
    await tell(esc(text), null, actor);
    x.say(who, text, true);
  }
  const ask = (x, who, title, text, choices) => ({
    who, title, text, choices,
    note: isCharacter(x[who]) ? `${t("MB.Omens")}: ${omensOf(x[who])}` : "",
  });

  // A d20 test: what is added, the DR and where it comes from.
  function hitTest(x) {
    const { s, attacker } = x;
    const mods = [];
    const ability = s.w.ranged ? "presence" : "strength";
    if (!s.w.ranged && attacker.isEncumbered?.()) mods.push([t("MB.Encumbered"), 2]);
    return test(x, attacker, "hit", ability, data.rules.attackDR, mods, s.light.attack);
  }
  function dodgeTest(x) {
    const { target } = x;
    const mods = [];
    const armor = target.equippedArmor?.();
    const n = Number(CONFIG.MB.armorTiers[parseInt(armor?.system?.tier?.max)]?.defenseModifier) || 0;
    if (n) mods.push([armor.name, n]);
    if (target.isEncumbered?.()) mods.push([t("MB.Encumbered"), 2]);
    return test(x, target, "dodge", "agility", data.rules.defendDR, mods, x.s.light.enemyAttack);
  }
  function test({ s }, actor, name, ability, base, mods, light) {
    if (drMod(light)) mods.push([light.note || "Light", drMod(light)]);
    const less = (s.easier[name] || 0) * Number(uses.easier?.dr ?? 4);
    if (less) mods.push([t("MB.Omens"), -less]);
    const dr = Math.max(1, mods.reduce((sum, m) => sum + m[1], Number(base)));
    const plain = !isCharacter(actor); // creatures have no abilities
    const value = plain ? 0 : Number(actor.system?.abilities?.[ability]?.value ?? 0);
    const abbrev = t("MB.Ability" + ability[0].toUpperCase() + ability.slice(1) + "Abbrev");
    return {
      dr, formula: plain ? "d20" : `d20+@abilities.${ability}.value`,
      title: plain ? "1d20" : `1d20 + ${abbrev}`,
      text: `d20${plain ? "" : `${signed(value) || " + 0"} (${abbrev})`} against DR ${dr}`,
      cards: mods.map(([what, n]) => `${what}: ${t("MB.DR")} ${n > 0 ? "+" : ""}${n}`),
    };
  }

  const damageNow = (s) => (s.crit ? 2 : 1) * (s.fumble ? 2 : 1) * s.base;
  const leftNow = (s) => Math.max(damageNow(s) - (s.armor || 0) - s.soak, 0);
  const canDodgeNow = (x) => x.s.dodge.total >= dodgeTest(x).dr;

  // What reduces the damage for a character: the system's die for the armor they wear, +1 for a shield.
  function armorOf(target) {
    const armor = target.equippedArmor?.(), shield = target.equippedShield?.();
    let die = armor ? String(CONFIG.MB.armorTiers[armor.system.tier.value]?.damageReductionDie || "0") : "";
    if (die === "0") die = "";
    return { die: shield ? (die || "0") + "+1" : die, rolls: !!die, items: [armor, shield].filter(Boolean) };
  }

  // Each step returns the name of the next one, a question, or "end".
  // The second argument is the answer to that step's own question.
  const nodes = {
    // Only when an Omen can't lower the DR after the roll any more (data/omens.json "when").
    async hitAsk(x, c) {
      if (c === "omen:easier") {
        await spend(x, "attacker", "easier");
        x.s.easier.hit = (x.s.easier.hit || 0) + 1;
      } else if (c === "roll") return "hitRoll";
      const omens = uses.easier?.when?.includes("after") ? [] : omenChoices(x.attacker, "before", [["easier", ""]]);
      if (!omens.length) return "hitRoll";
      return ask(x, "attacker", t("MB.Attack"), `${x.s.w.name} against ${x.names.target}: ${hitTest(x).text}.`,
        [{ id: "roll", label: "Roll" }, ...omens]);
    },

    async hitRoll(x) {
      const { s, attacker, target } = x;
      const h = hitTest(x);
      const roll = await evaluate(h.formula, attacker.getRollData());
      const die = roll.terms[0].results[0].result;
      s.hit = { total: roll.total, die };
      s.crit = die >= s.w.critOn;
      s.missFumble = die <= s.w.fumbleOn;
      s.rolled = true;
      if (!s.shot) await useAmmo(attacker, s.w.id);
      s.shot = true;
      const ok = s.hitOk = !s.missFumble && (s.crit || roll.total >= h.dr);
      const word = t(ok ? (s.crit ? "MB.AttackCritText" : "MB.Hit") : s.missFumble ? "MB.AttackFumbleText" : "MB.Miss");
      await post(attacker, `${t(s.w.ranged ? "MB.WeaponTypeRanged" : "MB.WeaponTypeMelee")} ${t("MB.Attack")}: ${x.names.target}`,
        `${h.title} ${t("MB.Vs")} ${t("MB.DR")} ${h.dr}`, roll, [word],
        { items: s.w.id ? [attacker.items.get(s.w.id)].filter(Boolean) : [], drModifiers: h.cards });
      x.say("attacker", `${x.names.attacker} attacks ${x.names.target}: ${roll.total} against DR ${h.dr}. ${word}`, ok);
      return ok ? hitGoes(x) : "missAsk";
    },

    // A miss: an Omen may still change it.
    async missAsk(x, c) {
      const { s, attacker } = x;
      if (c === "omen:reroll") {
        await spend(x, "attacker", "reroll");
        return "hitRoll";
      }
      if (c === "omen:easier") {
        await spend(x, "attacker", "easier");
        s.easier.hit = (s.easier.hit || 0) + 1;
        if (!s.missFumble && s.hit.total >= hitTest(x).dr) {
          s.hitOk = true;
          x.say("attacker", `${s.hit.total} against DR ${hitTest(x).dr}. ${t("MB.Hit")}`, true);
          return hitGoes(x);
        }
      } else if (c === "omen:calm") {
        await spend(x, "attacker", "calm");
        s.missFumble = false;
      } else if (c === "keep") return "missed";
      const dr = hitTest(x).dr;
      const omens = omenChoices(attacker, "after", [
        ["reroll", "Roll the attack again"],
        ...(s.missFumble ? [["calm", "An ordinary miss instead of a fumble"]] : [["easier", drHint(s.hit.total, dr, "a hit")]]),
      ]);
      if (!omens.length) return "missed";
      return ask(x, "attacker", t(s.missFumble ? "MB.AttackFumbleText" : "MB.Miss"), `You rolled ${s.hit.total} against DR ${dr}.`,
        [{ id: "keep", label: "Leave it" }, ...omens]);
    },
    async missed(x) {
      const { s } = x;
      return finish(x, { hit: false, damage: 0, crit: false, fumble: !!s.missFumble, total: s.hit.total, dr: hitTest(x).dr,
        outcome: t(s.missFumble ? "MB.AttackFumbleText" : "MB.Miss") });
    },

    async dodgeAsk(x, c) {
      const { s, attacker, target } = x;
      if (c === "roll") return "dodgeRoll";
      if (c === "omen:easier") {
        await spend(x, "target", "easier");
        s.easier.dodge = (s.easier.dodge || 0) + 1;
      } else if (c === "omen:calm") {
        await spend(x, "target", "calm");
        s.crit = false;
      }
      return ask(x, "target", `${x.names.attacker} attacks you!`,
        `${s.w.name ? `With: ${s.w.name}.\n` : ""}${s.crit ? t("MB.AttackCritText") + "\n" : ""}${t("MB.Dodge")}: ${dodgeTest(x).text}.`,
        [{ id: "roll", label: `Roll: ${t("MB.Dodge")}` }, ...omenChoices(target, "before", [
          ["easier", "Before you roll"],
          ...(s.crit ? [["calm", "Their crit becomes an ordinary hit"]] : []),
        ])]);
    },

    async dodgeRoll(x) {
      const { s, target } = x;
      const d = dodgeTest(x);
      const roll = await evaluate(d.formula, target.getRollData());
      const die = roll.terms[0].results[0].result;
      s.dodge = { total: roll.total, die };
      s.rolled = true;
      const ok = die === 20 || roll.total >= d.dr;
      s.fumble = !ok && die === 1;
      const word = t(die === 20 ? "MB.DefendCritText" : ok ? "MB.Dodge" : s.fumble ? "MB.DefendFumbleText" : "MB.YouAreHit");
      await post(target, t("MB.Defend"), `${d.title} ${t("MB.Vs")} ${t("MB.DR")} ${d.dr}`, roll, [word], { drModifiers: d.cards });
      x.say("target", `${x.names.target} dodges: ${roll.total} against DR ${d.dr}. ${ok || s.fumble ? word : t("MB.Hit")}`, ok);
      if (ok) return "dodged";
      return s.base === undefined ? "damageAsk" : "armorAsk"; // a rerolled dodge: that damage is rolled already
    },
    async dodged(x) {
      const { s } = x;
      return finish(x, { hit: false, damage: 0, crit: s.dodge.die === 20, fumble: false, total: s.dodge.total, dr: dodgeTest(x).dr,
        outcome: t(s.dodge.die === 20 ? "MB.DefendCritText" : "MB.Dodge") });
    },

    // The damage is the attacker's roll. It is only asked for when they could spend an Omen on it.
    async damageAsk(x, c) {
      const { s, attacker, target } = x;
      if (c === "omen:max") {
        await spend(x, "attacker", "max");
        s.max = true;
        return "damageRoll";
      }
      const omens = omenChoices(attacker, "before", [["max", `The most ${s.w.die} can do`]]);
      if (c === "roll" || !omens.length) return "damageRoll";
      return ask(x, "attacker", `You hit ${x.names.target}!`, `${s.crit ? t("MB.AttackCritText") + "\n" : ""}${s.w.name}: ${s.w.die} ${t("MB.Damage")}.`,
        [{ id: "roll", label: `Roll ${s.w.die}` }, ...omens]);
    },
    async damageRoll(x) {
      const { s, attacker, target } = x;
      const roll = s.max ? await new Roll(s.w.die).evaluate({ maximize: true }) : await evaluate(s.w.die);
      s.base = Math.max(roll.total, 0);
      s.most = !!s.max;
      s.max = false;
      const n = damageNow(s);
      await post(attacker, `${t("MB.Damage")}: ${x.names.target}`, s.w.die + (n !== s.base ? ` x${n / s.base}` : ""), roll,
        [`${t("MB.Inflict")} ${n} ${t("MB.Damage")}`]);
      x.say("attacker", `${x.names.attacker}: ${s.w.die} = ${roll.total}${n !== s.base ? `, doubled: ${n}` : ""} ${t("MB.Damage")}`, true);
      return "damageAfter";
    },
    async damageAfter(x, c) {
      const { s, attacker } = x;
      if (c === "omen:reroll" || c === "omen:max") {
        await spend(x, "attacker", c.slice(5));
        s.max = c === "omen:max";
        return "damageRoll";
      }
      if (c === "keep") return "armorAsk";
      const omens = s.most ? [] : omenChoices(attacker, "after", [["reroll", "Roll the damage again"], ["max", `The most ${s.w.die} can do`]]);
      if (!omens.length) return "armorAsk";
      return ask(x, "attacker", `${damageNow(s)} ${t("MB.Damage")}`, `${s.w.name} against ${x.names.target}.`, [{ id: "keep", label: "Keep it" }, ...omens]);
    },

    async armorAsk(x, c) {
      const { s, target } = x;
      if (!isCharacter(target)) {
        // Creature armor is free text such as "-d2": only its die.
        const die = /\d*d\d+/i.exec(String(target.system?.armor || ""))?.[0];
        if (die) {
          const roll = await evaluate(die);
          s.armor = roll.total;
          await post(target, t("MB.Armor"), die, roll, [`${t("MB.Take")} ${leftNow(s)} ${t("MB.Damage")}`]);
          x.say("target", `${x.names.target}'s armor: ${die} = ${roll.total}`, true);
        }
        return "apply";
      }
      const a = armorOf(target);
      if (c === "omen:reroll") {
        await spend(x, "target", "reroll");
        return "dodgeRoll";
      }
      if (c === "omen:easier") {
        await spend(x, "target", "easier");
        s.easier.dodge = (s.easier.dodge || 0) + 1;
        if (canDodgeNow(x)) {
          x.say("target", `${s.dodge.total} against DR ${dodgeTest(x).dr}. ${t("MB.Dodge")}`, true);
          return "dodged";
        }
      } else if (c === "omen:calm") {
        await spend(x, "target", "calm");
        s.fumble = s.crit = false;
      } else if (c === "omen:soak") await soak(x);
      else if (c === "roll") return "armorRoll";
      else if (c === "keep") return "apply";
      const omens = omenChoices(target, "after", [
        ["reroll", "Roll the dodge again"],
        ["easier", drHint(s.dodge.total, dodgeTest(x).dr, "a dodge")],
        ...(s.fumble || s.crit ? [["calm", "No double damage"]] : []),
        ...(leftNow(s) > 0 ? [["soak", `Take ${uses.soak?.die} less`]] : []),
      ]);
      const n = leftNow(s);
      if (a.rolls) return ask(x, "target", `${n} ${t("MB.Damage")}!`, `${a.items.map((i) => i.name).join(", ")}: ${a.die} less.`,
        [{ id: "roll", label: `Roll: ${t("MB.Armor")} ${a.die}` }, ...omens]);
      if (a.items.length && s.armor === undefined) return "armorRoll"; // only a shield: nothing to roll
      if (!omens.length) return "apply";
      return ask(x, "target", `${n} ${t("MB.Damage")}!`, a.items.length ? "" : "You wear no armor.", [{ id: "keep", label: `${t("MB.Take")} ${n}` }, ...omens]);
    },
    async armorRoll(x) {
      const { s, target } = x;
      const a = armorOf(target);
      const roll = await evaluate(a.die);
      s.armor = roll.total;
      await post(target, t("MB.Armor"), a.die, roll, [`${t("MB.Take")} ${leftNow(s)} ${t("MB.Damage")}`], { items: a.items });
      x.say("target", `${x.names.target}'s armor: ${a.die} = ${roll.total}. ${t("MB.Take")} ${leftNow(s)} ${t("MB.Damage")}`, leftNow(s) === 0);
      return a.rolls ? "armorAfter" : "armorAsk";
    },
    async armorAfter(x, c) {
      const { s, target } = x;
      if (c === "omen:reroll") {
        await spend(x, "target", "reroll");
        return "armorRoll";
      }
      if (c === "omen:soak") await soak(x);
      const n = leftNow(s);
      const omens = n > 0 ? omenChoices(target, "after", [["reroll", "Roll the armor again"], ["soak", `Take ${uses.soak?.die} less`]]) : [];
      if (c === "keep" || !omens.length) return "apply";
      return ask(x, "target", `${n} ${t("MB.Damage")} gets through`, "", [{ id: "keep", label: `${t("MB.Take")} ${n}` }, ...omens]);
    },

    async apply(x) {
      const { s } = x;
      const test = s.dodge ? { total: s.dodge.total, dr: dodgeTest(x).dr } : { total: s.hit.total, dr: hitTest(x).dr };
      return finish(x, { hit: true, damage: leftNow(s), crit: !!s.crit, fumble: !!s.fumble, ...test,
        outcome: t(s.fumble ? "MB.DefendFumbleText" : s.crit ? "MB.AttackCritText" : s.dodge ? "MB.YouAreHit" : "MB.Hit") });
    },

    // Exactly 0 HP. The table and its text are the Foundry system's.
    async brokenAsk(x, c) {
      if (c === "roll") return "brokenRoll";
      return ask(x, "target", `${t("MB.Broken")}!`, "You are at 0 HP.", [{ id: "roll", label: `Roll: ${t("MB.Broken")}` }]);
    },
    async brokenRoll(x) {
      const { s, target } = x;
      const m = await load("actor/broken.js");
      const r = await alone(() => card(target, () => m.rollBroken(), "Foundry's Broken table wasn't found."));
      s.rolled = true;
      s.text = r.text;
      x.say("target", `${x.names.target}: ${r.text}`, false);
      return "brokenAfter";
    },
    async brokenAfter(x, c) {
      if (c === "omen:reroll") {
        await spend(x, "target", "reroll");
        return "brokenRoll";
      }
      const omens = c === "keep" ? [] : omenChoices(x.target, "after", [["reroll", "Roll on the table again"]]);
      if (!omens.length) return "end";
      return ask(x, "target", t("MB.Broken"), x.s.text, [{ id: "keep", label: "Accept" }, ...omens]);
    },
  };

  const hitGoes = (x) => (isCharacter(x.target) ? "dodgeAsk" : "damageAsk");
  const drHint = (total, dr, what) => (total >= dr - Number(uses.easier?.dr ?? 4) ? `Turns this into ${what}` : "Not enough on its own");

  async function soak(x) {
    await spend(x, "target", "soak");
    const roll = await evaluate(uses.soak.die);
    x.s.soak += roll.total;
    await post(x.target, t("MB.Omens"), uses.soak.die, roll, [`${t("MB.Take")} ${leftNow(x.s)} ${t("MB.Damage")}`]);
    x.say("target", `${uses.soak.die} = ${roll.total} less: ${t("MB.Take")} ${leftNow(x.s)} ${t("MB.Damage")}`, true);
  }

  // As the system does it: one shot used, the last one leaves the sheet.
  async function useAmmo(actor, weaponId) {
    const w = weaponId ? actor.items.get(weaponId) : null;
    if (!w?.system?.usesAmmo || !w.system.ammoId || !game.settings.get("morkborg", "trackAmmo")) return;
    const ammo = actor.items.get(w.system.ammoId);
    if (!ammo) return;
    if (ammo.system.quantity > 1) await ammo.update({ "system.quantity": ammo.system.quantity - 1 });
    else await actor.deleteEmbeddedDocuments("Item", [ammo.id]);
  }

  // The attack is decided: the hit points change now.
  async function finish(x, r) {
    const { s, attacker, target, out } = x;
    const before = hpOf(target);
    const hp = isCharacter(target) ? before.value - r.damage : Math.max(before.value - r.damage, 0);
    if (r.damage > 0) await target.update({ "system.hp.value": hp });
    const dead = isCharacter(target) ? hp < 0 : hp <= 0;
    const light = s.light.attack || s.light.enemyAttack || null;
    await tell(`<b>${esc(x.names.attacker)}</b> attacks <b>${esc(x.names.target)}</b>${s.w.name ? ` (${esc(s.w.name)})` : ""}. ` +
      `${esc(x.names.target)}: ${hp} HP left${dead ? " (dead)" : ""}.`, light, attacker);
    out.result = { weapon: s.w.name, ranged: s.w.ranged, ...r, hpBefore: before.value, hp, maxHp: before.max, dead };
    if (r.damage > 0 && isCharacter(target) && before.value > 0 && hp === 0) out.next = { kind: "broken", at: "brokenAsk" };
    return "end";
  }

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

    // Which of the two rolls of an attack the light counts for.
    lightKinds: ({ attacker, target }) => [
      ...(isCharacter(attacker) || !isCharacter(target) ? ["attack"] : []),
      ...(isCharacter(target) ? ["enemyAttack"] : []),
    ],

    // Somebody attacks somebody: the start of the flow "attack".
    attack({ attacker, target, itemId, light }) {
      const w = weaponOf(attacker, itemId);
      return { kind: "attack", at: hasHitRoll(attacker, target) ? "hitAsk" : "dodgeAsk", w, light: light || {}, easier: {}, soak: 0 };
    },

    // Hit points went down some other way (a trap, the sheet). Returns what follows, or null.
    hurt({ actor, before, hp }) {
      if (!isCharacter(actor) || before <= 0 || hp > 0) return null;
      if (hp === 0) return { flow: { kind: "broken", at: "brokenAsk" } };
      return { shows: [{ who: "target", text: `${actor.name} is dead (${hp} HP).`, good: false }] };
    },

    // Characters can go below 0 HP: that is death, exactly 0 is Broken.
    lowestHp: ({ actor }) => (isCharacter(actor) ? -Infinity : 0),

    // One step of a flow: on from the answer until the next question or the end.
    async flow({ state, choice, attacker, target, names }) {
      const out = { state, shows: [], prompt: null, result: null, next: null };
      const x = { s: state, attacker, target, names, out, say: (who, text, good) => out.shows.push({ who, text, good }) };
      for (let guard = 0; guard < 50; guard++) {
        const r = await nodes[state.at](x, choice);
        choice = null;
        if (r === "end") return out;
        if (typeof r === "string") state.at = r;
        else {
          out.prompt = r;
          return out;
        }
      }
      throw new Error("The rules went round in circles.");
    },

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
