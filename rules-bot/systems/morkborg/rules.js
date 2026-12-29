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

  // A rollMacro may only run when no player can change it: its author must be
  // a GM, its default ownership must be below 3, and nobody with a lower
  // role may hold ownership 3 on it. A name that names no macro runs nothing.
  const macroSafe = (name) => {
    if (name.includes(",")) return true;
    let macro = game.macros.find((m) => m.name === name);
    if (!macro) return true;
    const GM = CONST.USER_ROLES.GAMEMASTER;
    let user = null;
    if (typeof macro.author === "string") user = game.users?.get?.(macro.author) ?? null;
    else if (macro.author && typeof macro.author === "object") user = game.users?.get?.(macro.author.id) ?? macro.author;
    if (!user || user.role < GM) return false;
    if (!(macro.ownership?.default < 3)) return false;
    for (const u of game.users ?? []) {
      if (u.role < GM && macro.ownership?.[u.id] === 3) return false;
    }
    return true;
  };

  // Does the text say that this die heals? Only the clause the die stands in counts ("Heals d6 HP. d4 doses").
  const healingDie = (text, die) => {
    if (!text) return false;
    const dieRe = new RegExp("\\b" + String(die).replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\b", "i");
    for (const clause of String(text).split(/[.;:!?\n]|, /)) {
      if (!dieRe.test(clause)) continue;
      if (/\b(heal|regain|recover|restore)/i.test(clause) && !/\b(damage|lose|loses|hurt|instead of)/i.test(clause)) return true;
    }
    return false;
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
  // The system's card names neither the target nor what it lost: a line of our own does.
  const tell = (text, light, actor) => ChatMessage.create({
    content: `<p>${text}</p>` + (light?.note ? `<p><i>${esc(light.note)}</i></p>` : ""),
    speaker: ChatMessage.getSpeaker({ actor }),
    flags: light ? { foundry3d: { light } } : {},
  });


  // ---------- Attacks, step by step ----------

  const isCharacter = (actor) => actor?.type === "character";
  // How often a character may get better: the GM gives these. Nobody has touched theirs yet = the GM's number to start with.
  const BETTER = "flags.foundry3d.counts.better";
  const betterAtStart = () => Number(game.user.getFlag("foundry3d", "betterAtStart")) || 0;
  const betterLeft = (actor) => Math.max(0, Math.floor(Number(actor.flags?.foundry3d?.counts?.better ?? betterAtStart()) || 0));
  const t = (key) => game.i18n.localize(key);
  // Whoever attacks a character doesn't roll for it, not even another character: the one attacked rolls to
  // dodge. (The owner's word: "all attacks on players automatically hit, and players must roll Dodge".)
  const hasHitRoll = (target) => !isCharacter(target);
  const signedHp = (n) => (n > 0 ? "+" : "") + n;
  const signed = (n) => (n < 0 ? ` - ${-n}` : n > 0 ? ` + ${n}` : "");
  const evaluate = (formula, from = {}) => new Roll(formula, from).evaluate();

  // A name as its words, for looking one up: " oil lamp ".
  const wordsOf = (name) => ` ${String(name || "").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim()} `;

  const DICE = /\d*d\d+(?:\s*[+-]\s*\d+)?/i;
  const plainText = (html) => String(html || "").replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").trim();
  // The same for players, without what only the GM may read.
  const openText = (html) => plainText(String(html || "").replace(/<section[^>]*class="(?![^"]*\brevealed\b)[^"]*\bsecret\b[^"]*"[^>]*>[\s\S]*?<\/section>/gi, " "));
  // A creature's own armor and attack: the system keeps each as { name: "Bite d6" }; older actors have the text alone.
  const ownText = (actor, key) => { const v = actor.system?.[key]; return plainText(v && typeof v === "object" ? v.name : v); };
  // A creature's attack is free text such as "Bite d6 or claws d4": each part with its own die is an attack.
  function creatureAttacks(actor) {
    const text = ownText(actor, "attack");
    const parts = text.split(/\s+or\s+|[,;/]/i).map((p) => p.trim()).filter((p) => DICE.test(p));
    return parts.length > 1 ? parts : [text];
  }

  // [[id, name]]: its attacks from that text, which may be empty when it has a weapon.
  // A weapon item of the actor with the same name offers the attack, so the text's copy is left out.
  // The name an attack text carries without its dice: "Rusty sword d6" -> "rusty sword".
  const attackName = (text) => String(text || "").split(DICE).join("").trim().toLowerCase();
  const ownAttacks = (actor) => creatureAttacks(actor).map((text, i) => ["#" + i, text || t("MB.Attack")])
    .filter(([, name], i) => i || ownText(actor, "attack") || !actor.items.contents.some((o) => o.type === "weapon"))
    .filter(([, name]) => !actor.items.contents.some((o) => o.type === "weapon" && attackName(name) === String(o.name || "").toLowerCase()));
  // (Of two weapons the one in the right hand.)
  const heldBy = (actor, type) => {
    const all = actor.items.contents.filter((i) => i.type === type && i.system?.equipped);
    return all.find((i) => handOf(i) === "right") || all[0];
  };
  // What they attack with, as plain data. itemId "" = bare hands; for a creature the weapon it holds, else its own
  // attack ("#0", "#1" its second one).
  function weaponOf(actor, itemId) {
    if (!itemId && !isCharacter(actor)) itemId = heldBy(actor, "weapon")?.id || "";
    const own = !itemId || itemId[0] === "#";
    if (own && !isCharacter(actor)) {
      const text = creatureAttacks(actor)[Number(String(itemId || "#0").slice(1))] ?? "";
      const has = (words) => text.toLowerCase().split(/[^\p{L}]+/u).some((w) => (words || []).includes(w));
      return { id: "", name: text, ranged: has(data.ranges?.rangedCreatureWords), ...(has(data.rules.biteWords) ? { act: "bite" } : {}), critOn: 20, fumbleOn: 1,
        die: DICE.exec(text)?.[0].replace(/\s/g, "") || data.rules.creatureAttackDie };
    }
    const item = own ? null : actor.items.get(itemId);
    if (!own && item?.type !== "weapon") throw new Error("That weapon is no longer on the sheet.");
    if (!item) return { id: "", name: "Fists", ranged: false, die: data.rules.unarmedDie, critOn: 20, fumbleOn: 1 };
    const sys = item.getRollData();
    return { id: item.id, name: item.name, ranged: sys.weaponType === "ranged", die: String(sys.damageDie || data.rules.unarmedDie),
      critOn: Number(sys.critOn ?? 20), fumbleOn: Number(sys.fumbleOn ?? 1), hand: handOf(item) };
  }

  // Something thrown as a weapon (data/throw.json): a real weapon does its own damage, all else (and what only shoots)
  // that of an improvised one. thrown: it is aimed as throw.json says.
  function thrownOf(actor, item) {
    const d = data.throw || {}, own = item?.type === "weapon" && !item.system?.usesAmmo ? weaponOf(actor, item.id) : null;
    return { id: "", critOn: Number(d.critOn ?? 20), fumbleOn: Number(d.fumbleOn ?? 1), ...(own ? { critOn: own.critOn, fumbleOn: own.fumbleOn } : {}),
      name: item?.name || "", ranged: true, thrown: true, die: own?.die || d.improvised || "" };
  }

  // The system's own chat card for one roll, with its dice. log: what the dice log says
  // besides them (README.md, "The dice log").
  async function post(actor, cardTitle, rollTitle, roll, lines, { log = {}, ...more } = {}) {
    const outcomeLines = lines.filter(Boolean);
    const content = await foundry.applications.handlebars.renderTemplate("systems/morkborg/templates/chat/roll-result-card.hbs",
      { cardTitle, rollResults: [{ rollTitle, roll, outcomeLines }], ...more });
    await ChatMessage.create({
      content, rolls: [roll], sound: CONFIG.sounds.dice, speaker: ChatMessage.getSpeaker({ actor }),
      flags: { foundry3d: { roll: { what: cardTitle, notes: more.drModifiers || [], result: outcomeLines.join(" "), ...log, rolls: [{ label: rollTitle }] } } },
    });
  }

  // What is held: weapons, shields and things that give light. How many hands: byName (data/hands.json), else the weapon's own number.
  const isTorch = (item) => item?.type === "misc" && !!globalThis.foundry3dCore?.lightOf(item);
  const handsFor = (item) => {
    const own = Object.entries(data.hands?.byName || {}).find(([n]) => n.toLowerCase() === String(item.name).toLowerCase());
    return own ? Number(own[1]) || 0 : item.type === "weapon" && Number(item.system?.handed) === 2 ? 2 : 1;
  };
  const isHeld = (i) => !!i.system?.equipped && (i.type === "weapon" || i.type === "shield" || isTorch(i));
  const torchOf = (actor) => actor.items.contents.find((i) => i.system?.equipped && isTorch(i));
  // Anything goes in either hand: item flag foundry3d.hand, else weapons right, shields and torches left.
  const usualHand = (i) => (i.type === "weapon" ? "right" : "left");
  const otherHand = (hand) => (hand === "left" ? "right" : "left");
  const handOf = (i) => (["left", "right"].includes(i.flags?.foundry3d?.hand) ? i.flags.foundry3d.hand : usualHand(i));
  // Which hand takes it when nobody has said: the one it was in last, or the free one if something of another sort is in that.
  function handFor(actor, item) {
    const sort = (i) => (isTorch(i) ? "torch" : i.type);
    const inHand = (hand) => actor.items.contents.filter((i) => i.id !== item.id && isHeld(i) && handOf(i) === hand);
    const usual = handOf(item);
    return inHand(usual).some((i) => sort(i) !== sort(item)) && !inHand(otherHand(usual)).length ? otherHand(usual) : usual;
  }
  // What has to go when this one is taken in that hand (or worn): another armor, or what is in the hand. Something
  // two-handed and a shield go together, as in the system itself; with a torch or a weapon it doesn't.
  function makesRoom(actor, item, hand = handFor(actor, item)) {
    const others = actor.items.contents.filter((i) => i.id !== item.id && i.system?.equipped);
    if (item.type === "armor") return others.filter((i) => i.type === "armor");
    const both = (a, b) => handsFor(a) > 1 && b.type !== "shield";
    return others.filter((i) => isHeld(i) && handsFor(i) && handsFor(item) && (both(item, i) || both(i, item) || (handsFor(i) < 2 && handsFor(item) < 2 && handOf(i) === hand)));
  }
  // Taken in the hand (or worn): what changes, for itself and what makes room.
  function takes(actor, item, hand = handFor(actor, item)) {
    return [...makesRoom(actor, item, hand).map((i) => ({ _id: i.id, "system.equipped": false })),
      { _id: item.id, "system.equipped": true, ...(item.type === "armor" ? {} : { "flags.foundry3d.hand": hand }) }];
  }
  // Held in the other hand from now on; what is there changes places with it.
  function swaps(actor, item, hand = otherHand(handOf(item))) {
    return [...actor.items.contents.filter((i) => i.id !== item.id && isHeld(i) && isHeld(item) && handsFor(i) < 2 && handOf(i) === hand), item]
      .map((i) => ({ _id: i.id, "flags.foundry3d.hand": i === item ? hand : otherHand(hand) }));
  }

  // The hands a character can strike with.
  const isTwoHanded = (weapon) => handsFor(weapon) === 2;
  function handsOf(actor) {
    const all = data.turn?.hands ?? 2;
    if (!actor) return all;
    const held = heldBy(actor, "weapon");
    return held && isTwoHanded(held) ? 1 : Math.max(1, all - (heldBy(actor, "shield") ? 1 : 0) - (torchOf(actor) ? 1 : 0));
  }

  const omensOf = (actor) => (isCharacter(actor) ? Number(actor.system?.omens?.value ?? 0) : 0);
  // How far a weapon ("melee" / "ranged") or an ability ("ability") reaches, from data/ranges.json:
  // the item's own flag foundry3d.range, else its name under byName, else its kind. null = no limit.
  function rangeOf(item, kind) {
    const all = data.ranges || {};
    const base = all[kind] || {};
    const own = item?.getFlag?.("foundry3d", "range")
      ?? Object.entries(all.byName || {}).find(([name]) => name.toLowerCase() === String(item?.name || "").toLowerCase())?.[1];
    const squares = Number(typeof own === "object" ? NaN : own ?? NaN);
    const label = base.bands?.[0]?.label || all.ranged?.bands?.[0]?.label || "";
    const r = Number.isFinite(squares) ? { sight: true, ...base, bands: [{ to: squares, label }] } : own && typeof own === "object" ? { ...base, ...own } : base;
    return r.bands?.length || r.sight ? { ...(all.words || {}), ...r } : null;
  }
  // Is a target there? sight = { dist (squares), los (no wall or shut door between) }, as the client measured it.
  // To a tenth of a square, as the screens show it (client/reach.gd does the same).
  const tenths = (dist) => Math.round(dist * 10) / 10;
  const metresOf = (m) => String(Number(m.toFixed(m < 9.995 ? 2 : 1)));
  const metres = (squares) => metresOf(squares * (data.metresPerSquare || 1));
  function reach(range, sight) {
    if (!range || !sight) return { ok: true };
    if (range.sight && sight.los === false) return { ok: false, text: range.blocked };
    if (!range.bands?.length || !Number.isFinite(sight.dist)) return { ok: true };
    const band = range.bands.find((b) => tenths(sight.dist) <= b.to);
    return band ? { ok: band.ok !== false, text: band.label, dr: Number(band.dr) || 0 } : { ok: false, text: range.tooFar };
  }
  function mustReach(name, range, sight, who = "") {
    const r = reach(range, sight);
    if (r.ok) return r;
    const far = Number.isFinite(sight.dist) ? ` (${metres(tenths(sight.dist))} m)` : "";
    throw new Error(`${name}${who ? " on " + who : ""}: ${r.text}${far}.`);
  }
  // Something that works on an area (a blast, a breath) needs its spot in reach. Each of those in it
  // has their own way to it: the area's walls decide that on the map, not how far whoever does it reaches.
  function mustReachAll(name, range, sight, area) {
    if (area) mustReach(name, range, area);
    else for (const one of sight || []) mustReach(name, range, one, one.name);
  }
  // Who it is on, for everyone to read. In an area only those that whoever does it can see.
  const namesOf = (x, none) => x.targets.filter((o) => Object.values(x.s.lights?.[o.index] || {})[0]?.attacker?.sees !== false).map((o) => o.name).join(", ") || none;
  // One roll of damage for everybody a blast hits (data/areas.json "damage"), made for the first of them:
  // whether somebody is hit always comes before the damage. id -> what was rolled.
  const blasts = new Map();
  let lastBlast = 0;
  // Everybody in the area defends against this, each for themselves.
  // sure = there is no roll to hit (a power): creatures only have their armor.
  function strikeAll(x, w, sure) {
    const blast = data.areas?.damage === "each" ? 0 : ++lastBlast;
    if (blast) blasts.delete(blast - 100);
    for (const o of x.targets) {
      const at = isCharacter(o.actor) ? "dodgeAsk" : sure ? "damageAsk" : "hitAsk";
      x.out.next.push({ target: o.index, attacker: true, state: { kind: "attack", at, w, light: x.s.lights?.[o.index] || {}, easier: {}, soak: 0,
        shot: true, area: true, blast } });
    }
    if (!x.targets.length) x.say("attacker", `${w.name || x.names.attacker}: nobody is hit`, null);
  }
  const weaponRange = (actor, w) => rangeOf(w.id ? actor.items.get(w.id) : { name: w.name }, w.ranged ? "ranged" : "melee");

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
    const text = `${x.names[who]} spends an Omen: ${(uses[id]?.label || id).replace(/^Omen: /, "")}.`;
    await tell(esc(text), null, actor);
    x.say(who, text, true);
  }
  const ask = (x, who, title, text, choices) => ({
    who, title, text, choices,
    note: isCharacter(x[who]) ? `${t("MB.Omens")}: ${omensOf(x[who])}` : "",
  });

  // A creature doesn't roll against a character, so its abilities change the DR of the character's roll:
  // a strong one is harder to dodge, a quick one harder to hit (data/rules.json "creatureAbilities").
  function byAbility(mods, actor, ability, name) {
    const n = isCharacter(actor) || !data.rules.creatureAbilities ? 0 : Number(actor.system?.abilities?.[ability]?.value) || 0;
    if (n) mods.push([`${name}, ${t("MB.Ability" + ability[0].toUpperCase() + ability.slice(1))}`, n]);
  }
  // ---- Status effects (data/effects.json) ----
  const statusName = (id) => {
    const all = CONFIG.statusEffects || {};
    const s = Object.values(all).find((e) => e?.id === id) || all[id];
    return s ? t(s.name || s.label || id) : id;
  };
  const statusesOf = (actor) => [...(actor?.statuses || [])].filter((id) => data.effects?.[id]).map((id) => ({ id, ...data.effects[id] }));
  // what: "attack" (how they strike) or "defend" (how they get out of the way). 2 = worse by 2, which
  // makes the roll of whoever has the effect harder, and the other one's roll easier (sign -1).
  function byStatus(mods, actor, what, sign, name = "") {
    for (const e of statusesOf(actor)) if (Number(e[what])) mods.push([(name ? name + ", " : "") + statusName(e.id), sign * Number(e[what])]);
  }
  function mustBeAble(actor, power) {
    const e = statusesOf(actor).find((o) => o.act === false || (power && o.powers === false));
    if (e) throw new Error(`${actor.token?.name || actor.name} can't do that: ${statusName(e.id)}.`);
  }

  // A d20 test: what is added, the DR and where it comes from.
  function hitTest(x) {
    const { s, attacker } = x;
    const mods = [];
    const ability = s.w.thrown ? data.throw.ability : s.w.ranged ? "presence" : "strength";
    if (!s.w.ranged && attacker.isEncumbered?.()) mods.push([t("MB.Encumbered"), 2]);
    if (x.target) byAbility(mods, x.target, "agility", x.names.target); // (none: thrown at a spot)
    byStatus(mods, attacker, "attack", 1);
    if (x.target && !isCharacter(x.target)) byStatus(mods, x.target, "defend", -1, x.names.target); // (a character dodges for itself)
    return test(x, attacker, "hit", ability, s.w.thrown ? data.throw.dr : data.rules.attackDR, mods, s.light.attack);
  }
  function dodgeTest(x) {
    const { target } = x;
    const mods = [];
    const armor = target.equippedArmor?.();
    const n = Number(CONFIG.MB.armorTiers[parseInt(armor?.system?.tier?.max)]?.defenseModifier) || 0;
    if (n) mods.push([armor.name, n]);
    if (target.isEncumbered?.()) mods.push([t("MB.Encumbered"), 2]);
    byAbility(mods, x.attacker, x.s.w.ranged ? "presence" : "strength", x.names.attacker);
    byStatus(mods, target, "defend", 1);
    byStatus(mods, x.attacker, "attack", -1, x.names.attacker);
    return test(x, target, "dodge", "agility", data.rules.defendDR, mods, x.s.light.enemyAttack);
  }
  function test({ s }, actor, name, ability, base, mods, light) {
    if (drMod(light)) mods.push([light.note || "Light", drMod(light)]);
    const less = (s.easier[name] || 0) * Number(uses.easier?.dr ?? 4);
    if (s.far?.dr && name !== "power") mods.push([s.far.text, s.far.dr]);
    if (less) mods.push([t("MB.Omens"), -less]);
    const dr = Math.max(1, mods.reduce((sum, m) => sum + m[1], Number(base)));
    const value = Number(actor.system?.abilities?.[ability]?.value ?? 0);
    const plain = !isCharacter(actor) && !value; // most creatures have no abilities
    const abbrev = t("MB.Ability" + ability[0].toUpperCase() + ability.slice(1) + "Abbrev");
    return {
      dr, formula: plain ? "d20" : `d20+@abilities.${ability}.value`,
      title: plain ? "1d20" : `1d20 + ${abbrev}`,
      text: `d20${plain ? "" : `${signed(value) || " + 0"} (${abbrev})`} against DR ${dr}`,
      cards: (() => {
        if (!mods.length) return [];
        let sum = Number(base);
        const parts = [`${t("MB.DR")} ${dr} = ${sum}`];
        for (const [what, n] of mods) {
          sum += n;
          parts.push(`${n > 0 ? "+" : "-"} ${Math.abs(n)} ${what}`);
        }
        return [parts.join(" ") + (sum < 1 ? " (1 at least)" : "")];
      })(),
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
    // An attack on everybody in an area.
    async areaStart(x) {
      const { s, attacker } = x;
      const at = namesOf(x, "");
      const text = `${x.names.attacker}: ${s.w.name || t("MB.Attack")}${at ? " on " + at : ""}`;
      await tell(esc(text), null, attacker);
      x.say("attacker", text, true);
      x.out.shows.at(-1).start = true; // nothing is rolled yet
      return "areaGo";
    },
    async areaGo(x) {
      if (!x.s.shot) await useAmmo(x.attacker, x.s.w.id);
      strikeAll(x, x.s.w);
      return "end";
    },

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
      const { s, attacker } = x;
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
        { items: s.w.id ? [attacker.items.get(s.w.id)].filter(Boolean) : [], drModifiers: h.cards,
          log: { what: `${t("MB.Attack")}: ${s.w.name}`, vs: x.names.target, dr: h.dr, good: ok } });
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
      return ask(x, "attacker", t(s.missFumble ? "MB.AttackFumbleText" : "MB.Miss"), x.hidden ? "" : `You rolled ${s.hit.total} against DR ${dr}.`,
        [{ id: "keep", label: "Leave it" }, ...omens]);
    },
    async missed(x) {
      const { s } = x;
      return finish(x, { hit: false, damage: 0, crit: false, fumble: !!s.missFumble, total: s.hit.total, dr: hitTest(x).dr,
        outcome: t(s.missFumble ? "MB.AttackFumbleText" : "MB.Miss") });
    },

    async dodgeAsk(x, c) {
      const { s, target } = x;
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
      if (!s.shot) await useAmmo(x.attacker, s.w.id);
      s.shot = true;
      const roll = await evaluate(d.formula, target.getRollData());
      const die = roll.terms[0].results[0].result;
      s.dodge = { total: roll.total, die };
      s.rolled = true;
      const ok = die === 20 || roll.total >= d.dr;
      s.fumble = !ok && die === 1;
      const word = t(die === 20 ? "MB.DefendCritText" : ok ? "MB.Dodge" : s.fumble ? "MB.DefendFumbleText" : "MB.YouAreHit");
      await post(target, t("MB.Defend"), `${d.title} ${t("MB.Vs")} ${t("MB.DR")} ${d.dr}`, roll, [word],
        { drModifiers: d.cards, log: { what: t("MB.Dodge"), vs: x.names.attacker, dr: d.dr, good: ok } });
      if (ok) return "dodged";
      return s.base === undefined ? "damageAsk" : "armorAsk"; // a rerolled dodge: that damage is rolled already
    },
    async dodged(x) {
      const { s } = x;
      return finish(x, { hit: false, damage: 0, crit: s.dodge.die === 20, fumble: false, total: s.dodge.total, dr: dodgeTest(x).dr,
        outcome: t(s.dodge.die === 20 ? "MB.DefendCritText" : "MB.Dodge") });
    },

    // Throwing something: this only says how well it was aimed ("thrown"). Where it comes down, and whom it hits there,
    // is the game's; "struck" goes on from there.
    async throwAsk(x, c) {
      const { s } = x;
      if (c === "omen:easier") {
        await spend(x, "attacker", "easier");
        s.easier.hit = (s.easier.hit || 0) + 1;
      } else if (c === "roll") return "throwRoll";
      const omens = uses.easier?.when?.includes("after") ? [] : omenChoices(x.attacker, "before", [["easier", ""]]);
      if (!omens.length) return "throwRoll";
      return ask(x, "attacker", data.throw.words.title, `${s.w.name}${s.on ? ` to ${s.on}` : ""}: ${hitTest(x).text}.`, [{ id: "roll", label: "Roll" }, ...omens]);
    },
    async throwRoll(x) {
      const { s, attacker } = x, words = data.throw.words, h = hitTest(x);
      const roll = await evaluate(h.formula, attacker.getRollData());
      const die = roll.terms[0].results[0].result;
      s.hit = { total: roll.total, die };
      s.crit = die >= s.w.critOn;
      s.missFumble = die <= s.w.fumbleOn;
      s.rolled = true;
      const ok = s.hitOk = !s.missFumble && (s.crit || roll.total >= h.dr);
      await post(attacker, `${words.title}: ${s.w.name}`, `${h.title} ${t("MB.Vs")} ${t("MB.DR")} ${h.dr}`, roll, [ok ? words.hit : s.missFumble ? words.fumble : words.miss],
        { drModifiers: h.cards, log: { what: `${words.title}: ${s.w.name}`, ...(s.on ? { vs: s.on } : {}), dr: h.dr, good: ok } });
      return ok ? "thrown" : "throwMissAsk";
    },
    async throwMissAsk(x, c) {
      const { s, attacker } = x, words = data.throw.words;
      if (c === "omen:reroll") {
        await spend(x, "attacker", "reroll");
        return "throwRoll";
      }
      if (c === "omen:easier") {
        await spend(x, "attacker", "easier");
        s.easier.hit = (s.easier.hit || 0) + 1;
        if (!s.missFumble && s.hit.total >= hitTest(x).dr) {
          s.hitOk = true;
          x.say("attacker", `${s.hit.total} against DR ${hitTest(x).dr}. ${words.hit}`, true);
          return "thrown";
        }
      } else if (c === "omen:calm") {
        await spend(x, "attacker", "calm");
        s.missFumble = false;
      } else if (c === "keep") return "thrown";
      const dr = hitTest(x).dr;
      const omens = omenChoices(attacker, "after", [
        ["reroll", "Throw again"],
        ...(s.missFumble ? [["calm", "An ordinary miss instead of a fumble"]] : [["easier", drHint(s.hit.total, dr, "on the spot")]]),
      ]);
      if (!omens.length) return "thrown";
      return ask(x, "attacker", s.missFumble ? words.fumble : words.miss, x.hidden ? "" : `You rolled ${s.hit.total} against DR ${dr}.`, [{ id: "keep", label: "Leave it" }, ...omens]);
    },
    async thrown(x) {
      const { s } = x;
      x.out.thrown = { ok: !!s.hitOk, crit: !!s.hitOk && !!s.crit, fumble: !!s.missFumble, hit: s.hit, w: s.w };
      return "end";
    },

    // The damage is the attacker's roll. It is only asked for when they could spend an Omen on it.
    async damageAsk(x, c) {
      const { s, attacker } = x;
      if (blasts.has(s.blast)) return "damageRoll";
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
      const { s, attacker } = x;
      if (blasts.has(s.blast) && !s.again) {
        s.base = blasts.get(s.blast);
        x.say("attacker", `${x.names.target}: ${damageNow(s)} ${t("MB.Damage")}`, true);
        return "armorAsk";
      }
      const roll = s.max ? await new Roll(s.w.die).evaluate({ maximize: true }) : await evaluate(s.w.die);
      s.base = Math.max(roll.total, 0);
      if (s.blast) blasts.set(s.blast, s.base);
      s.most = !!s.max;
      s.rolled = true;
      s.max = false;
      const n = damageNow(s);
      await post(attacker, `${t("MB.Damage")}: ${x.names.target}`, s.w.die + (n !== s.base ? ` x${n / s.base}` : ""), roll,
        [`${t("MB.Inflict")} ${n} ${t("MB.Damage")}`], { log: { what: `${t("MB.Damage")}: ${s.w.name}`, vs: x.names.target } });
      return "damageAfter";
    },
    async damageAfter(x, c) {
      const { s, attacker } = x;
      if (c === "omen:reroll" || c === "omen:max") {
        await spend(x, "attacker", c.slice(5));
        s.max = c === "omen:max";
        s.again = true;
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
        // The armor it wears, else its own: free text such as "-d2", only its die. A shield counts with both.
        const worn = armorOf(target), own = /\d*d\d+/i.exec(ownText(target, "armor"))?.[0] || "";
        const die = target.equippedArmor?.() ? worn.die : target.equippedShield?.() ? (own || "0") + "+1" : own;
        if (die) {
          const roll = await evaluate(die);
          s.armor = roll.total;
          await post(target, t("MB.Armor"), die, roll, [`${t("MB.Take")} ${leftNow(s)} ${t("MB.Damage")}`]);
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
      const test = s.dodge ? { total: s.dodge.total, dr: dodgeTest(x).dr } : s.hit ? { total: s.hit.total, dr: hitTest(x).dr } : {}; // (none: a power on an area)
      return finish(x, { hit: true, damage: leftNow(s), crit: !!s.crit, fumble: !!s.fumble, ...test,
        outcome: t(s.fumble ? "MB.DefendFumbleText" : s.crit ? "MB.AttackCritText" : s.dodge ? "MB.YouAreHit" : "MB.Hit") });
    },

    // A power (scroll), a feat or a creature's special, on any number of targets or none.
    async use(x) {
      const { s, attacker } = x;
      const item = s.itemId ? attacker.items.get(s.itemId) : null;
      const at = namesOf(x, "") ? " on " + namesOf(x, "") : "";
      if (s.power && Number(attacker.system?.powerUses?.value ?? 0) < 1) throw new Error("No powers left today.");
      await tell(`<b>${esc(x.names.attacker)}</b>: ${esc(s.name)}${esc(at)}`, null, attacker);
      x.say("attacker", `${x.names.attacker}: ${s.name}${at}`, true);
      if (s.uses) {
        // One is used up; the last one leaves the sheet.
        const left = Number(item?.system?.quantity ?? 1) - 1;
        if (item && left > 0) await item.update({ "system.quantity": left });
        else if (item) await item.delete();
        x.say("attacker", left > 0 ? `${left} left` : "None left", true);
        x.out.worked = true;
        return s.dice.length ? "effectAsk" : "end";
      }
      if (s.power) {
        await attacker.update({ "system.powerUses.value": Number(attacker.system.powerUses.value) - 1 });
        return "powerRoll";
      }
      x.out.worked = true;
      if (item?.system?.rollMacro) {
        if (!macroSafe(item.system.rollMacro)) {
          x.say("attacker", `The macro "${item.system.rollMacro}" was not run: a player can change it. The GM can make it their own in Foundry.`, true);
          return "end";
        }
        const m = await load("actor/feats.js");
        const r = await alone(() => card(attacker, () => m.useFeat(attacker, item.id), ""));
        if (r.text) x.say("attacker", r.text, true);
        return "end";
      }
      if (item?.system?.rollFormula) {
        s.die = String(item.system.rollFormula);
        return s.area ? "effectKind" : "effectRoll";
      }
      return "effectAsk";
    },

    async powerRoll(x) {
      const { s, attacker } = x;
      const p = powerTest(x);
      const roll = await evaluate(p.formula, attacker.getRollData());
      const die = roll.terms[0].results[0].result;
      s.powerTotal = roll.total;
      const crit = die >= CONFIG.MB.wieldPowerCritOn;
      const ok = crit || roll.total >= p.dr;
      s.powerFumble = !ok && die <= CONFIG.MB.wieldPowerFumbleOn;
      const word = t(crit ? "MB.CriticalSuccess" : ok ? "MB.Success" : s.powerFumble ? "MB.WieldAPowerFumble" : "MB.Failure");
      await post(attacker, `${t("MB.WieldAPower")}: ${s.name}`, `${p.title} ${t("MB.Vs")} ${t("MB.DR")} ${p.dr}`, roll, [word],
        { drModifiers: p.cards, log: { dr: p.dr, good: ok } });
      if (crit) await drawPower(x, "Crit");
      x.out.worked = ok;
      return ok ? "effectAsk" : "powerFailed";
    },
    async powerFailed(x, c) {
      const { s, attacker } = x;
      if (c === "omen:reroll") {
        await spend(x, "attacker", "reroll");
        return "powerRoll";
      }
      if (c === "omen:easier") {
        await spend(x, "attacker", "easier");
        s.easier.power = (s.easier.power || 0) + 1;
        if (s.powerTotal >= powerTest(x).dr) {
          x.say("attacker", `${s.powerTotal} against DR ${powerTest(x).dr}. ${t("MB.Success")}`, true);
          x.out.worked = true;
          return "effectAsk";
        }
      } else if (c === "omen:calm") {
        await spend(x, "attacker", "calm");
        s.powerFumble = false;
      }
      const omens = c === "keep" ? [] : omenChoices(attacker, "after", [
        ["reroll", "Roll again"], ["easier", drHint(s.powerTotal, powerTest(x).dr, "a success")],
        ...(s.powerFumble ? [["calm", "An ordinary failure instead of a fumble"]] : []),
      ]);
      if (omens.length) {
        return ask(x, "attacker", t(s.powerFumble ? "MB.WieldAPowerFumble" : "MB.Failure"), x.hidden ? s.name : `${s.name}: ${s.powerTotal} against DR ${powerTest(x).dr}.`,
          [{ id: "keep", label: "Leave it" }, ...omens]);
      }
      const roll = await evaluate(data.rules.powerFailDie);
      const line = `${t("MB.Take")} ${roll.total} ${t("MB.Damage")}, ${t("MB.WieldAPowerDizzy")}`;
      await post(attacker, t("MB.WieldAPower"), `${t("MB.Damage")}: ${data.rules.powerFailDie}`, roll, [line], { log: { good: false } });
      if (s.powerFumble) await drawPower(x, "Fumble");
      await change(x, -1, -roll.total);
      return "end";
    },

    // Its text, and the dice in it to roll.
    async effectAsk(x, c) {
      const { s } = x;
      if (c === "keep") return "end";
      if (c?.startsWith("roll:")) {
        s.die = s.dice[Number(c.slice(5))];
        return s.area ? "effectKind" : "effectRoll";
      }
      if (!s.dice.length) {
        if (s.text) x.say("attacker", s.text, true);
        return "end";
      }
      if (!c && !s.area && !s.said) {
        const cures = s.dice.filter((d) => healingDie(s.text, d));
        if (cures.length === 1) {
          s.said = true;
          s.heals = true;
          if (s.text) x.say("attacker", s.text, true);
          s.die = cures[0];
          s.dice = [];
          return "effectRoll";
        }
      }
      return { ...ask(x, "attacker", s.name, s.text, [...s.dice.map((d, i) => ({ id: "roll:" + i, label: `Roll ${d}` })), { id: "keep", label: "Done" }]), basic: "" };
    },
    // On an area they are asked first: if it hurts, whoever is in it gets out of the way, or takes it on
    // their armor, as with any attack, and the damage is only rolled after that.
    async effectKind(x, c) {
      const { s } = x;
      if (c === "damage") {
        strikeAll(x, { id: "", name: s.name, ranged: true, die: s.die, critOn: 20, fumbleOn: 1 }, true);
        s.dice = s.dice.filter((d) => d !== s.die);
        return s.dice.length ? "effectAsk" : "end"; // (they are asked when this is over)
      }
      if (c) {
        s.heals = c === "heal";
        return "effectRoll";
      }
      const whom = namesOf(x, "nobody you can see");
      return { ...ask(x, "attacker", `${s.name}: ${s.die}`, s.text, [
        { id: "damage", label: `${s.die} ${t("MB.Damage")} to ${whom}` },
        { id: "heal", label: `Heal ${whom} by ${s.die}` },
        { id: "keep", label: "Neither: it is only a number" },
      ]), basic: "" };
    },
    async effectRoll(x) {
      const { s, attacker } = x;
      const roll = await evaluate(s.die, attacker.getRollData());
      s.amount = Math.max(roll.total, 0);
      await post(attacker, s.name, roll.formula, roll, []);
      return "effectApply";
    },
    // The rules can't know from the text whether that number hurts or heals: they are asked.
    async effectApply(x, c) {
      const { s, attacker } = x;
      if (c === "omen:reroll") {
        await spend(x, "attacker", "reroll");
        return "effectRoll";
      }
      const omens = omenChoices(attacker, "after", [["reroll", "Roll it again"]]);
      if ((s.area || s.said) && !c && !omens.length) c = s.heals ? "heal" : "keep"; // (they said what it is for before it was rolled)
      if (c === "damage" || c === "heal") {
        if (!x.targets.length && !s.area) await change(x, -1, c === "heal" ? s.amount : -s.amount);
        for (const o of x.targets) await change(x, o.index, c === "heal" ? s.amount : -s.amount);
      }
      if (c) return s.dice.length ? "effectAsk" : "end";
      const whom = namesOf(x, s.area ? "nobody you can see" : "yourself");
      return { ...ask(x, "attacker", `${s.name}: ${s.amount}`, "", [
        ...(s.area || s.said ? [] : [{ id: "damage", label: `${s.amount} ${t("MB.Damage")} to ${whom}` }]),
        ...(!s.area || s.heals ? [{ id: "heal", label: `Heal ${whom} by ${s.amount}` }] : []),
        { id: "keep", label: s.heals ? "Leave it" : "Neither: it is only a number" },
        ...omens,
      ]), basic: "" };
    },

    // Exactly 0 HP. The table and its text are the Foundry system's.
    async brokenAsk(x, c) {
      if (c === "roll") return "brokenRoll";
      await setFate(x.target, null); // what an earlier roll said no longer counts
      return ask(x, "target", `${t("MB.Broken")}!`, "You are at 0 HP.", [{ id: "roll", label: `Roll: ${t("MB.Broken")}` }]);
    },
    async brokenRoll(x) {
      const { s, target } = x;
      const r = await rollBroken(target);
      s.rolled = true;
      s.text = r.text;
      s.fate = r.fate;
      return "brokenAfter";
    },
    async brokenAfter(x, c) {
      if (c === "omen:reroll") {
        await spend(x, "target", "reroll");
        return "brokenRoll";
      }
      const omens = c === "keep" ? [] : omenChoices(x.target, "after", [["reroll", "Roll on the table again"]]);
      if (!omens.length) {
        await setFate(x.target, x.s.fate);
        return "end";
      }
      return ask(x, "target", t("MB.Broken"), x.s.text, [{ id: "keep", label: "Accept" }, ...omens]);
    },
  };

  // ---- Down and dead (data/death.json) ----
  // The system's Broken table, and what the number means for the character: "out", "dead" or "" (gets up).
  async function rollBroken(actor) {
    const m = await load("actor/broken.js");
    const r = await alone(() => globalThis.foundry3dCards(actor, () => m.rollBroken()));
    const total = r.messages.flatMap((c) => c.rolls || [])[0]?.total;
    return { text: r.text || "Foundry's Broken table wasn't found.", fate: String(data.death.broken?.[total] ?? "out") };
  }
  // Kept on the character: what its Broken roll said, for as long as it is at 0 HP. null = not rolled yet.
  async function setFate(actor, fate) {
    if (fate !== null) await actor.setFlag("foundry3d", "broken", fate);
    else if (actor.getFlag("foundry3d", "broken") !== undefined) await actor.unsetFlag("foundry3d", "broken");
  }

  function powerTest(x) {
    return test(x, x.attacker, "power", "presence", data.rules.powerDR, [], null);
  }
  // The system's own tables for a power's fumble or crit, where it has them.
  async function drawPower(x, what) {
    const pack = CONFIG.MB[`wieldPower${what}Pack`], table = CONFIG.MB[`wieldPower${what}Table`];
    if (!pack || !table) return;
    const m = await load("packutils.js");
    await alone(() => card(x.attacker, () => m.drawFromTable(pack, table, null, true), ""));
  }
  // Hit points by an ability: index of the target, -1 = whoever used it.
  async function change(x, index, amount) {
    const o = index < 0 ? { actor: x.attacker, name: x.names.attacker } : x.targets.find((i) => i.index === index);
    const before = hpOf(o.actor);
    const low = isCharacter(o.actor) ? -Infinity : 0;
    const hp = amount < 0 ? Math.max(before.value + amount, Math.min(low, before.value)) : Math.max(before.value, Math.min(before.value + amount, before.max));
    if (hp !== before.value) await o.actor.update({ "system.hp.value": hp });
    x.out.changes.push({ target: index, amount: hp - before.value, hp, maxHp: before.max, dead: isCharacter(o.actor) ? hp < 0 : hp <= 0 });
    // (how many a creature has left is only for the GM, in Selection)
    x.say("attacker", isCharacter(o.actor) ? `${o.name}: ${hp} HP` : `${o.name}: ${signedHp(hp - before.value)} HP${hp <= 0 ? " (dead)" : ""}`, amount > 0);
    if (isCharacter(o.actor) && before.value > 0 && hp === 0) x.out.next.push({ target: index, state: { kind: "broken", at: "brokenAsk", easier: {} } });
  }

  const hitGoes = (x) => (x.s.base === undefined ? "damageAsk" : "armorAsk"); // (rolled again: that damage is known already)
  const drHint = (total, dr, what) => (total >= dr - Number(uses.easier?.dr ?? 4) ? `Turns this into ${what}` : "Not enough on its own");

  async function soak(x) {
    await spend(x, "target", "soak");
    const roll = await evaluate(uses.soak.die);
    x.s.soak += roll.total;
    await post(x.target, t("MB.Omens"), uses.soak.die, roll, [`${t("MB.Take")} ${leftNow(x.s)} ${t("MB.Damage")}`]);
  }

  // ---- What somebody carries, as the Foundry system counts it ----
  // Whether too much makes tests harder is the Foundry system's own setting.
  const countsLoad = () => game.settings.settings.has("morkborg.trackCarryingCapacity") && !!game.settings.get("morkborg", "trackCarryingCapacity");
  const tidy = (n) => Math.round((Number(n) || 0) * 100) / 100;
  // { has, most, over: how much too much }; null = this system version doesn't count it.
  function loadOf(actor) {
    if (typeof actor.carryingWeight !== "function" || typeof actor.normalCarryingCapacity !== "function") return null;
    const has = tidy(actor.carryingWeight()), most = tidy(actor.normalCarryingCapacity());
    return { has, most, over: Math.max(0, tidy(has - most)) };
  }
  const hasWeight = (i) => CONFIG.MB.itemEquipmentTypes.includes(i.type);
  const oneWeighs = (i) => Number(i.system?.carryWeight) || 0;
  // How an item counts, in words: "weight 10 (20 x 0.5)". What is in a bag counts with the bag, and a bag that weighs 0
  // counts as not carried, with all that is in it.
  function weightText(i) {
    if (!hasWeight(i)) return "";
    if (i.system?.carried === false) return "not carried, doesn't count";
    const n = Number(i.system?.quantity) || 1, all = tidy(i.totalCarryWeight ?? Math.ceil(oneWeighs(i) * n));
    if (i.type === "container") return oneWeighs(i) ? `weight ${all}` + (i.system?.items?.length ? " with what is in it" : "") : "weight 0 with all in it";
    if (i.container?.carried === false) return `weight 0, in ${i.container.name}`;
    return `weight ${all}` + (n !== 1 ? ` (${n} x ${tidy(oneWeighs(i))})` : "") + (i.container ? `, in ${i.container.name}` : "");
  }

  // ---- Ammo (data/ammo.json) ----
  // Whether it is counted is the Foundry system's own setting.
  const tracksAmmo = () => game.settings.settings.has("morkborg.trackAmmo") && !!game.settings.get("morkborg", "trackAmmo");
  const isLeft = (i) => i?.type === "ammo" && Number(i.system?.quantity ?? 1) > 0;
  const ammoKind = (weapon) => (data.ammo.kinds || []).find((k) => k.weapons.some((w) => wordsOf(weapon.name).includes(` ${w} `)));
  // What this weapon shoots next: what was picked for it, as long as there is some; for a character else what fits it by
  // name, or the only ammo they carry when nothing is known about the weapon.
  function ammoOf(actor, weapon) {
    const picked = actor.items.get(weapon.system?.ammoId);
    if (isLeft(picked) || !isCharacter(actor)) return isLeft(picked) ? picked : null;
    const all = actor.items.contents.filter(isLeft), kind = ammoKind(weapon);
    return (kind ? all.find((i) => kind.ammo.some((w) => wordsOf(i.name).includes(` ${w} `))) : all.length === 1 ? all[0] : null) || null;
  }
  const needsAmmo = (weapon) => weapon?.type === "weapon" && !!weapon.system?.usesAmmo && tracksAmmo();
  // A character without ammo can't shoot. (Nobody counts what a creature has.)
  function mustHaveAmmo(actor, weaponId) {
    const w = weaponId ? actor.items.get(weaponId) : null;
    if (!isCharacter(actor) || !needsAmmo(w) || ammoOf(actor, w)) return;
    const kind = ammoKind(w), text = !kind && actor.items.contents.some(isLeft) ? data.ammo.pick : data.ammo.none;
    throw new Error(text.replace("{weapon}", w.name).replace("{ammo}", kind?.name || "ammo"));
  }
  // As the system does it: one shot used, the last one leaves the sheet.
  async function useAmmo(actor, weaponId) {
    const w = weaponId ? actor.items.get(weaponId) : null;
    const ammo = needsAmmo(w) ? ammoOf(actor, w) : null;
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
      (isCharacter(target) ? `${esc(x.names.target)}: ${hp} HP left${dead ? " (dead)" : ""}.` : `${esc(x.names.target)}: ${r.damage > 0 ? `-${r.damage} HP` : "unhurt"}${dead ? " (dead)" : ""}.`), light, attacker);
    out.result = { weapon: s.w.name, ranged: s.w.ranged, ...(s.w.act ? { act: s.w.act } : {}), hand: s.w.hand || "", ...(s.area ? { area: true } : {}), ...r, hpBefore: before.value, hp, maxHp: before.max, dead };
    if (r.damage > 0 && isCharacter(target) && before.value > 0 && hp === 0) out.next.push({ state: { kind: "broken", at: "brokenAsk", easier: {} } });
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
    lightKinds: ({ target }) => [
      hasHitRoll(target) ? "attack" : "enemyAttack",
    ],

    // Somebody attacks somebody: the start of the flow "attack".
    attack({ attacker, target, itemId, light, sight, area, lights }) {
      mustBeAble(attacker);
      const w = weaponOf(attacker, itemId);
      mustHaveAmmo(attacker, w.id);
      if (area) {
        mustReachAll(w.name, weaponRange(attacker, w), null, area);
        return { kind: "attack", at: "areaStart", w, lights, easier: {}, soak: 0 };
      }
      const far = mustReach(w.name, weaponRange(attacker, w), sight);
      return { kind: "attack", at: hasHitRoll(target) ? "hitAsk" : "dodgeAsk", w, light: light || {}, far, easier: {}, soak: 0 };
    },

    // ---------- Throwing (README, "Throwing"): data/throw.json ----------
    throwable({ actor, item }) {
      const d = data.throw, raw = item.system?.carryWeight, w = raw === null || raw === undefined || raw === "" ? NaN : Number(raw);
      const score = Number(actor?.system?.abilities?.strength?.value) || 0;
      return { size: Number.isFinite(w) ? ["light", "medium", "heavy"].find((k) => w <= d.weights[k]) || "none" : "", load: Number.isFinite(w) ? Math.max(w, d.weights.light) / d.weights.medium : 0,
        strong: Math.max(0, (d.strengthPlus + score) / d.strengthPlus) };
    },
    // on: whom it is meant for, in words; target: a creature it is to hurt.
    throwing({ attacker, itemId, light, on }) {
      mustBeAble(attacker);
      const item = attacker.items.get(itemId);
      if (!item) throw new Error("You no longer have that.");
      return { kind: "throwing", at: "throwAsk", w: thrownOf(attacker, item), on: on || "", light: light || {}, easier: {} };
    },
    // It came down on somebody. hit, crit: the throw that was aimed at this creature. The item is no longer the attacker's.
    struck({ target, w, hit, crit, light }) {
      if (!w.die) throw new Error(data.throw.words.noDamage);
      return { kind: "attack", at: hasHitRoll(target) ? "damageAsk" : "dodgeAsk", w, ...(hit ? { hit } : {}), crit: !!crit, light: light || {}, easier: {}, soak: 0, shot: true, area: true };
    },

    // What Foundry's status effects do (README, "Status effects"): data/effects.json.
    effects({ actor }) {
      const list = statusesOf(actor);
      return { move: list.reduce((n, e) => Math.min(n, Number(e.move ?? 1)), 1), turn: list.filter((e) => e.turn).map((e) => e.turn), notes: Object.fromEntries(list.filter((e) => e.text).map((e) => [e.id, e.text])) };
    },

    // What they have in a turn (README, "Turns"): data/turn.json. A character attacks once with each hand:
    // a shield or a torch takes one, a two-handed weapon both.
    turn({ actor, kind, used = [] }) {
      const d = data.turn || {};
      const mine = actor ? isCharacter(actor) : kind === "character";
      const hands = d.attacks?.character === undefined && mine;
      // (hands that struck stay used when something is put away or taken up after that)
      const free = hands ? Math.min(handsOf(actor), ...used.map((u) => u.cost?.hands ?? Infinity)) : 0;
      const changes = Object.entries(d.byName || {}).filter(([n]) => actor?.items.contents.some((i) => i.system?.equipped !== false && i.name.toLowerCase() === n.toLowerCase())).map(([, c]) => c);
      return { move: d.move, changes, counts: [
        { id: "attacks", name: "Attacks", n: hands ? free : d.attacks?.[mine ? "character" : "creature"], ...(hands ? { text: d.handsText } : {}), hint: "With weapons, bare hands or a creature's own attacks." },
        { id: "actions", name: "Actions", n: d.actions?.[mine ? "character" : "creature"] ?? null, hint: "Using powers, feats, items and specials." },
      ] };
    },
    // What it takes of that. Each hand strikes once; more attacks than hands can be made with any of them.
    cost({ actor, what, itemId, used, counts }) {
      if (what !== "attack") return { actions: 1 };
      const { n, base } = counts.attacks;
      if (!isCharacter(actor) || n === null || data.turn?.attacks?.character !== undefined) return { attacks: 1 };
      const w = itemId ? actor.items.get(itemId) : null;
      const times = used.filter((u) => u.what === "attack" && u.itemId === (itemId || "")).length;
      if (w && counts.attacks.left > 0 && times > Math.max(0, n - base)) throw new Error(`${w.name} has struck already this turn. Your other hand can still attack.`);
      return { attacks: w && isTwoHanded(w) ? Math.max(1, Math.min(base, n)) : 1, hands: base };
    },

    // How far a weapon reaches ("" = bare hands or a creature's own attack).
    range: ({ actor, itemId }) => weaponRange(actor, weaponOf(actor, itemId)),

    // What the player's screen shows of this character (README "hud"). Words and first layout: data/hud.json.
    hud({ actor }) {
      const words = data.hud?.words || {};
      const say = (key, more = {}) => String(words[key] || "").replace(/\{(\w+)\}/g, (_, k) => more[k] ?? "");
      const mine = (type) => actor.items.contents.filter((i) => i.type === type);
      const weapon = heldBy(actor, "weapon");
      const w = weaponOf(actor, weapon?.id || "");
      const far = Math.max(0, ...(weaponRange(actor, w)?.bands || []).filter((b) => b.ok !== false).map((b) => Number(b.to) || 0));
      const name = weapon ? weapon.name : isCharacter(actor) ? say("fists") : w.name || t("MB.Attack");
      const out = {
        health: hpOf(actor), resources: [], tests: [], hotkeys: [],
        held: { left: [], right: [] },
      };
      const torch = torchOf(actor);
      out.held[weapon ? handOf(weapon) : "right"].push({ text: far ? say(w.ranged ? "range" : "reach", { name, metres: metres(far), squares: far, unit: say(far === 1 ? "square" : "squares") }) : name });
      for (const i of actor.items.contents) if (i !== weapon && isHeld(i) && !isTorch(i)) out.held[handOf(i)].push({ text: i.name });
      if (torch) out.held[handOf(torch)].push({ text: say("lit", { name: torch.name }), lit: true }, { text: torch.name, lit: false });
      else out.held.left.push({ text: say("torch"), lit: true }); // (a light set on the token in Foundry)
      const attack = (id, label) => out.hotkeys.push({ label, action: { kind: "attack", itemId: id } });
      if (!isCharacter(actor)) {
        for (const i of mine("weapon")) if (i === weapon) attack(i.id, i.name);
        ownAttacks(actor).forEach(([id, text]) => attack(id, text));
        for (const i of mine("weapon")) if (i !== weapon) attack(i.id, i.name);
        return out;
      }
      attack(weapon?.id || "", name);
      const omens = actor.system?.omens || {};
      out.resources.push({ name: say("omens"), value: Number(omens.value) || 0, max: Number(omens.max) || 0 });
      out.hotkeys.push({ label: say("torchKey"), action: { kind: "torch" } });
      for (const k of CONFIG.MB.abilitySheetOrder) {
        const label = t("MB.Ability" + k[0].toUpperCase() + k.slice(1));
        const v = Number(actor.system?.abilities?.[k]?.value) || 0;
        const action = { kind: "test", ability: k };
        out.tests.push({ label: `${label} ${v < 0 ? "" : "+"}${v}`, action });
        out.hotkeys.push({ label, action });
      }
      for (const i of mine("weapon")) if (i !== weapon) attack(i.id, i.name);
      return out;
    },

    // ---------- The character sheet and its buttons (README, "The character sheet") ----------

    sheet({ actor }) {
      const sys = actor.system || {};
      const num = (v) => Number(v ?? 0) || 0;
      const mine = (...types) => actor.items.contents.filter((i) => types.includes(i.type));
      const setting = (key) => (game.settings.settings.has("morkborg." + key) ? game.settings.get("morkborg", key) : null);
      const range = (itemId) => weaponRange(actor, weaponOf(actor, itemId)) || null;
      const cls = mine("class")[0];
      const label = (text) => ({ text, size: 16, width: 150 });
      const button = (text, action, key) => ({ button: text, action, key });
      // For what is held in one hand: the other one, please.
      const hand = (i) => (isHeld(i) && handsFor(i) === 1 ? [button(`To ${otherHand(handOf(i))} hand`, { kind: "hand", itemId: i.id }, "Other hand " + i.name)] : []);
      const held = (i) => (isHeld(i) ? (handsFor(i) === 1 ? handOf(i) + " hand" : "both hands") : "");
      // What it weighs, to change.
      const weigh = (i) => (hasWeight(i) ? [{ number: String(oneWeighs(i)), label: Number(i.system?.quantity) > 1 ? "Weight of one" : "Weight", action: { kind: "weight", itemId: i.id }, field: "value",
        tip: i.type === "container" ? "What it weighs empty. 0 = neither it nor what is in it counts." : "It counts this much for what you carry, times its quantity, rounded up. 0 = nothing." }] : []);
      const load = loadOf(actor);
      const carrying = load && `Carrying ${load.has} of ${load.most}`;
      const penalty = !load?.over ? "" : `${load.over} too much: ` + (countsLoad() ? "Strength and Agility tests DR +2" : "no penalty, the GM switched it off");
      // One thing in a list: "note" beside its name, "row" its buttons there, "more" those that only show once it is clicked.
      // What gives light always says how much, held or not.
      const shines = (i) => { const l = foundry3dCore.lightOf(i); return l ? `light ${metresOf(l.bright)} m, dim ${metresOf(l.dim)} m` : ""; };
      const thing = (i, note, groups, row, more = []) => ({ id: i.id, name: i.name, note: [...note, weightText(i), shines(i)].filter(Boolean).join(", "), color: foundry3dCore.lightOf(i)?.color || "", on: !!i.system?.equipped, groups, row, more: [...more, ...weigh(i)] });

      // ---- Under the figure ----
      const omens = `${num(sys.omens?.value)} / ${num(sys.omens?.max)}`, hp = `${num(sys.hp?.value)} / ${num(sys.hp?.max)}`;
      const summary = [{ text: actor.name, size: 24, tone: "head" }, ...(cls ? [{ text: cls.name, size: 16 }] : []),
        { text: `HP ${hp}   Omens ${omens}   Silver ${num(sys.silver)}`, size: 14, tone: "soft" }];

      // ---- Character ----
      const left = [{ row: [{ text: `HP  ${hp}`, size: 18, width: 150 },
        button("-1", { kind: "hp", delta: -1 }, "HP -1"), button("+1", { kind: "hp", delta: 1 }, "HP +1"), button("Broken", { kind: "broken" }, "Broken")] }];
      left.push({ row: [label(`Omens  ${omens}`), button("Spend", { kind: "omen" }, "Spend Omen"), button("Roll", { kind: "omens" }, "Roll Omens")] });
      left.push({ row: [label(`Silver  ${num(sys.silver)}`)] });
      if (isCharacter(actor)) {
        const { words } = data.better, n = betterLeft(actor);
        left.push({ row: [{ ...label(`${words.name}  ${n}`), tip: words.tip }, ...(n ? [{ button: words.button, action: { kind: "getBetter" }, ask: { title: words.name, text: words.ask } }] : [])] });
      }
      left.push({ section: "REST" });
      left.push({ row: [{ choice: [["short", "Short rest"], ["long", "Long rest"]], form: "rest", field: "length" },
        { choice: [["eat", "Eat and drink"], ["donteat", "No food or drink"], ["starve", "Starving"]], form: "rest", field: "food" }] });
      left.push({ row: [{ tick: "Infected", form: "rest", field: "infected" }, { ...button("Rest", { kind: "rest", length: "short", food: "eat", infected: false }, "Rest"), form: "rest" }] });
      if (load) left.push({ line: true }, { text: carrying, size: 16, tip: "What each thing weighs, and changing it: tab Items." }, ...(penalty ? [{ text: penalty, size: 14, tone: countsLoad() ? "warn" : "soft", wrap: true }] : []));
      const right = cls && openText(cls.system?.description) ? [{ section: cls.name.toUpperCase() }, { text: openText(cls.system.description), size: 15, wrap: true }] : [];

      // ---- Items ----
      const items = [];
      const equip = (i, on, off) => button(i.system?.equipped ? off : on, { kind: "equip", itemId: i.id }, `${on} ${i.name}`);
      const W = "Weapons", A = "Armor", U = "Usable";
      for (const i of mine("weapon")) {
        const next = needsAmmo(i) ? ammoOf(actor, i) : null;
        const ammo = needsAmmo(i) ? [{ choice: [...(next ? [] : [["", "No ammo"]]), ...mine("ammo").map((a) => [a.id, `${a.name} x${num(a.system?.quantity ?? 1)}`])], value: next?.id || "",
          action: { kind: "ammo", itemId: i.id }, field: "ammoId", key: "Ammo of " + i.name }] : [];
        items.push(thing(i, [i.system?.damageDie, i.system?.weaponType === "ranged" ? "ranged" : "", held(i)], [W], [...ammo, button("Attack", { kind: "attack", itemId: i.id }, i.name), equip(i, "Equip", "Put away")], hand(i)));
      }
      items.push({ name: "Fists", groups: [W], row: [button("Attack", { kind: "attack", itemId: "" }, "Fists")] });
      for (const i of mine("armor", "shield")) {
        const tier = i.type === "armor";
        items.push(thing(i, [tier ? `tier ${num(i.system?.tier?.value)}/${num(i.system?.tier?.max)}` : "", isHeld(i) ? held(i) : i.system?.equipped ? "worn" : ""], [A], [equip(i, "Wear", "Take off")],
          [...hand(i), ...(tier ? [button("Tier -", { kind: "tier", itemId: i.id, delta: -1 }, "Tier - " + i.name), button("Tier +", { kind: "tier", itemId: i.id, delta: 1 }, "Tier + " + i.name)] : [])]));
      }
      // Their torch: what L takes in the hand and puts away.
      const torch = foundry3dCore.torchOf(actor);
      const top = !torch ? [] : !torch.item ? [{ text: "Torch: you carry nothing that gives light.", size: 14, tone: "soft" }] : [{ row: [
        { text: "Torch", size: 16, tip: "What the Torch key takes in your hand and puts away. Held, it is lit." },
        { choice: torch.all.map((i) => [i.id, i.name]), value: torch.item.id, action: { kind: "torch-item" }, field: "itemId" },
        { choice: [["left", "Left hand"], ["right", "Right hand"]], value: torch.hand, action: { kind: "torch-hand" }, field: "hand" },
        button(torch.on ? "Put away" : "Take in hand", { kind: "torch" }, "Torch")] }];
      if (load) top.unshift({ row: [{ text: carrying, size: 18, width: 180, tone: penalty && countsLoad() ? "warn" : "" }, ...(penalty ? [{ text: penalty, size: 15, tone: countsLoad() ? "warn" : "soft" }] : [])] },
        { text: "You can carry Strength + 8. Each thing counts its weight times its quantity. Click one to change its weight.", size: 13, tone: "soft", wrap: true });
      const scrolls = mine("scroll").map((i) => thing(i, [i.system?.scrollType ? i.system.scrollType + " scroll" : "scroll"], [U], [button("Read", { kind: "power", itemId: i.id }, i.name)]));
      items.push(...scrolls);
      for (const i of mine("misc", "ammo", "container")) {
        const box = i.type === "container";
        items.push(thing(i, [`x${num(i.system?.quantity ?? 1)}`, held(i)], box ? [] : [U], [...(isTorch(i) ? [equip(i, "Equip", "Put away")] : []), ...(box ? [] : [button("Use", { kind: "use", itemId: i.id }, "Use " + i.name)])], isTorch(i) ? hand(i) : []));
      }

      // ---- Abilities ----
      const scores = [{ section: "ABILITIES" }];
      const score = (name, id, key) => {
        const v = num(sys.abilities?.[id]?.value);
        scores.push({ row: [label(`${name}  ${v < 0 ? "" : "+"}${v}`), button("Test", { kind: "test", ability: id }, "Test " + key)] });
      };
      for (const { id, name } of data.system.abilities) score(name, id, id.slice(0, 3).toUpperCase());
      // Abilities the GM added in the system's settings.
      for (const name of String(setting("additionalAbilities") || "").split(",").map((n) => n.trim()).filter(Boolean)) score(name, name.toLowerCase(), name);
      scores.push({ section: "POWERS" }, { row: [label(`Powers  ${num(sys.powerUses?.value)} / ${num(sys.powerUses?.max)}`), button("Wield", { kind: "power" }, "Wield power")] });
      const can = [...mine("feat").map((i) => thing(i, ["class ability"], [], i.system?.rollLabel ? [button(String(i.system.rollLabel), { kind: "feat", itemId: i.id }, i.name)] : [])), ...scrolls];

      const tabs = [{ id: "character", name: "Character", left, right }, { id: "items", name: "Items", top, items, search: true }, { id: "abilities", name: "Abilities", left: scores, items: can }];
      return { summary, tabs, unarmed: { name: isCharacter(actor) ? "Fists" : "", range: range("") }, // bare hands, or a creature's own attack
        weapons: mine("weapon").map((i) => ({ id: i.id, name: i.name, equipped: !!i.system?.equipped, range: range(i.id) })) };
    },

    // One of its buttons. Uses the Mörk Borg system's own code where it has it. null = the game does it ("hp", "use").
    async act({ actor, item, action, say }) {
      switch (action.kind) {
        case "equip": {
          if (!["weapon", "armor", "shield"].includes(item?.type) && !isTorch(item)) throw new Error("That can't be equipped.");
          const on = !item.system?.equipped;
          await actor.updateEmbeddedDocuments("Item", on ? takes(actor, item) : [{ _id: item.id, "system.equipped": false }]);
          return { text: (on ? "Equipped " : "Put away ") + item.name + "." };
        }
        case "hand": {
          if (!item || !isHeld(item)) throw new Error("You don't hold that.");
          await actor.updateEmbeddedDocuments("Item", swaps(actor, item));
          if (foundry3dCore.torchOf(actor)?.item === item) await actor.update({ "flags.foundry3d.torch.hand": handOf(item) }); // (their torch goes there from now on)
          return { text: `${item.name}: ${handOf(item)} hand.` };
        }
        case "omen": {
          const v = Number(actor.system?.omens?.value ?? 0);
          if (v < 1) throw new Error("No Omens left.");
          await actor.update({ "system.omens.value": v - 1 });
          await say(`${actor.name} spends an Omen.`);
          return { text: "Spent an Omen." };
        }
        case "new-day": // an older hotbar's button: a long rest with food
          return { ...(await this.rest({ actor, length: "long", food: "eat", infected: false })), rolled: true };
        case "rest":
          return { ...(await this.rest({ actor, length: action.length, food: action.food, infected: !!action.infected })), rolled: true };
        case "omens":
        case "broken":
        case "getBetter":
          return { ...(await this[action.kind]({ actor })), rolled: true };
        case "tier": {
          if (item?.type !== "armor") throw new Error("Pick an armor.");
          const max = Number(item.system?.tier?.max ?? 0);
          const v = Math.max(0, Math.min(Number(item.system?.tier?.value ?? 0) + Math.sign(Number(action.delta) || 0), max));
          await item.update({ "system.tier.value": v });
          return { text: `${item.name}: tier ${v}/${max}.` };
        }
        case "weight": {
          if (!item || !hasWeight(item)) throw new Error("That has no weight.");
          const typed = String(action.value ?? "").trim().replace(",", "."), n = Number(typed);
          if (!typed || !Number.isFinite(n)) throw new Error("Write the weight as a number, such as 1 or 0.5.");
          await item.update({ "system.carryWeight": n });
          return { text: `${item.name}: weight ${n}.` };
        }
        case "ammo": {
          if (item?.type !== "weapon") throw new Error("Pick a weapon.");
          const ammo = action.ammoId ? actor.items.get(String(action.ammoId)) : null;
          if (action.ammoId && ammo?.type !== "ammo") throw new Error("That ammo is no longer on your sheet.");
          await item.update({ "system.ammoId": ammo ? ammo.id : "" });
          return { text: `${item.name}: ${ammo ? "loaded with " + ammo.name : "no ammo picked"}.` };
        }
        default:
          return null;
      }
    },

    // An ability test, rolled by the system itself. null = the game rolls d20 and the score.
    async test({ actor, ability, light }) {
      // Abilities the GM added in the system's settings are tested the system's way too.
      const custom = game.settings.settings.has("morkborg.additionalAbilities") &&
        String(game.settings.get("morkborg", "additionalAbilities") || "").split(",").map((n) => n.trim().toLowerCase()).filter(Boolean).includes(ability);
      if (!custom && !data.system.abilities.some((a) => a.id === ability)) return null;
      const run = game.exporter?.[custom ? "testCustomAbility" : "test" + ability[0].toUpperCase() + ability.slice(1)];
      if (typeof run !== "function") return null;
      const { text, messages } = await globalThis.foundry3dCards(actor, () => run.call(game.exporter, actor, ability));
      if (messages[0] && light) await messages[0].setFlag("foundry3d", "light", light).catch(() => {});
      return { ability, total: messages[0]?.rolls?.[0]?.total ?? null, formula: "1d20 + " + ability, text };
    },

    // What the GM reads about a creature in Selection.
    about({ actor }) {
      const sys = actor.system || {};
      const held = actor.items.contents.filter((i) => i.system?.equipped).map((i) => i.name).join(", ");
      const load = loadOf(actor);
      return [["Armour", ownText(actor, "armor")], ["Attack", ownText(actor, "attack")], ["Holds and wears", held], ["Carrying", load ? `${load.has} of ${load.most}` : ""], ["Morale", sys.morale ?? "?"], ["Special", plainText(sys.special).slice(0, 400)]]
        .filter(([, v]) => String(v || "") !== "" || v === 0).map(([k, v]) => `${k}: ${v}`);
    },

    // An imported sheet (import.js) as the items to make and the changes to the character.
    // Items named like ones in the Mörk Borg compendiums are copied from there; others are made plain.
    async importSheet({ data: sheet, items, fromPack }) {
      const dieOf = (t) => {
        const m = /(\d{0,2})d(2|3|4|6|8|10|12|20)\s*$/i.exec(t);
        return m ? [t.slice(0, m.index).trim() || t, `${m[1] || "1"}d${m[2]}`] : [t, ""];
      };
      const qtyOf = (t) => { const m = /^(.*?)\s*x(\d{1,3})$/i.exec(t); return m ? [m[1], +m[2]] : [t, 1]; };

      let made = [];
      if (items) {
        // Items from a Foundry file (already cut down to safe fields by the bot):
        // the compendium's own item when one has that name, keeping the file's
        // count and equipped state.
        for (const i of items) {
          const o = (await fromPack(i.type, i.name)) || { name: i.name, type: i.type, system: {} };
          o.system = { ...(o.system || {}), ...i.system };
          if (i.img) o.img = i.img;
          made.push(o);
        }
      } else if (sheet.replaceItems) {
        if (sheet.class) made.push((await fromPack("class", sheet.class)) || { name: sheet.class, type: "class" });
        for (const w of sheet.weapons) {
          const [name, d] = dieOf(w);
          const o = (await fromPack("weapon", name)) || { name, type: "weapon", system: { damageDie: d || "1d4", usesAmmo: !!ammoKind({ name }), weaponType: /bow|sling|crossbow|gun|musket|slunga/i.test(name) ? "ranged" : "melee" } };
          if (d) o.system = { ...(o.system || {}), damageDie: d };
          o.system = { ...(o.system || {}), equipped: true };
          made.push(o);
        }
        if (sheet.armor) {
          const dr = { 1: "d2", 2: "d4", 3: "d6" }[sheet.armorTier] || "d2";
          const o = (await fromPack("armor", sheet.armor)) || { name: sheet.armor, type: "armor", system: {} };
          const tier = sheet.armorTier || Number(o.system?.tier?.max) || 1;
          o.system = { ...(o.system || {}), equipped: true, damageReductionDie: o.system?.damageReductionDie || dr, tier: { min: 0, max: tier, value: tier } };
          made.push(o);
        }
        for (const sc of sheet.scrolls) {
          const name = sc.replace(/^(unclean|sacred)\s+scroll\s*:\s*/i, "");
          made.push((await fromPack("scroll", name)) || { name, type: "scroll", system: { scrollType: /sacred/i.test(sc) ? "sacred" : "unclean" } });
        }
        for (const e of sheet.equipment) {
          if (/^\(feat\)\s*/i.test(e)) {
            const name = e.replace(/^\(feat\)\s*/i, "");
            made.push((await fromPack("feat", name)) || { name, type: "feat" });
            continue;
          }
          const [name, q] = qtyOf(e);
          const o = (await fromPack("misc", name)) || (await fromPack("container", name)) || { name, type: "misc", system: {} };
          o.system = { ...(o.system || {}), quantity: q };
          made.push(o);
        }
      }
      const sys = {};
      for (const k of CONFIG.MB.abilitySheetOrder) {
        if (sheet.abilities[k] !== null) sys[`system.abilities.${k}.value`] = sheet.abilities[k];
      }
      if (sheet.hpMax !== null) sys["system.hp.max"] = sheet.hpMax;
      if (sheet.hp !== null) sys["system.hp.value"] = sheet.hp;
      if (sheet.omens !== null) { sys["system.omens.value"] = sheet.omens; sys["system.omens.max"] = sheet.omens; }
      if (sheet.powers !== null) { sys["system.powerUses.value"] = sheet.powers; sys["system.powerUses.max"] = sheet.powers; }
      if (sheet.silver !== null) sys["system.silver"] = sheet.silver;
      if (sheet.miseries !== null) sys["system.miseries.value"] = sheet.miseries;
      if (sheet.description) {
        sys["system.description"] = sheet.description.split(/\n\s*\n/).map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("");
      }
      return { made, changes: sys };
    },

    // Everything this character or creature can do to somebody: id = the flow it starts ("attack" or "use") : which one.
    abilities({ actor }) {
      const list = [];
      const items = (type) => actor.items.contents.filter((i) => i.type === type);
      if (!isCharacter(actor)) ownAttacks(actor).forEach(([id, name]) => list.push({ id: "attack:" + id, name, group: "Attacks" }));
      for (const i of items("weapon")) list.push({ id: "attack:" + i.id, name: i.name, hint: String(i.system?.damageDie || ""), group: "Attacks" });
      if (isCharacter(actor)) list.push({ id: "attack:", name: "Fists", hint: data.rules.unarmedDie, group: "Attacks" });
      for (const i of items("feat")) list.push({ id: "use:" + i.id, name: i.name, hint: openText(i.system?.description), group: "Abilities", many: true });
      for (const i of items("scroll")) list.push({ id: "use:" + i.id, name: i.name, hint: openText(i.system?.description), group: "Powers", many: true });
      for (const i of items("misc")) list.push({ id: "use:" + i.id, name: i.name, hint: openText(i.system?.description), group: "Items (uses one up)", many: true });
      for (const k of CONFIG.MB.abilitySheetOrder) list.push({ id: "test:" + k, name: `${t("MB.Test")}: ${t("MB.Ability" + k[0].toUpperCase() + k.slice(1))}`, group: "Tests", alone: true });
      const special = plainText(actor.system?.special);
      if (special) list.push({ id: "use:special", name: "Special", hint: special, group: "Abilities", many: true });
      for (const a of list) {
        const [kind, id] = a.id.split(/:(.*)/);
        if (kind !== "test") a.range = kind === "attack" ? weaponRange(actor, weaponOf(actor, id)) : rangeOf(actor.items.get(id), "ability");
      }
      return list;
    },

    // The area something works on by itself (README, "Areas"), or null. The GM can give anything another one.
    area({ actor, itemId }) {
      const name = String(actor.items.get(itemId)?.name || "").toLowerCase();
      return Object.entries(data.areas?.byName || {}).find(([n]) => name && n.toLowerCase() === name)?.[1] || null;
    },

    // What the GM's editor shows of an actor or item, in this order (README, "Editing"). Everything else
    // the document holds follows by itself.
    fields({ doc }) {
      const out = [];
      const add = (path, label, more = {}) => out.push({ path: "system." + path, label, ...more });
      const of = (list) => Object.entries(list).map(([k, v]) => [k, t(v?.key || v)]);
      if (doc.documentName === "Item") {
        const { type } = doc;
        const range = () => out.push({ path: "flags.foundry3d.range", label: "Reach (squares)", kind: "number", hint: "How far it reaches in the game. Empty = the usual distance." });
        if (["weapon", "armor", "shield"].includes(type)) {
          add("equipped", type === "weapon" ? "Held" : "Worn", { kind: "bool", quick: true, hint: "Only what is held or worn counts in a fight." });
        }
        if (isTorch(doc)) add("equipped", "Held", { kind: "bool", quick: true, hint: "It gives its light while it is held." });
        if (["weapon", "shield"].includes(type) || isTorch(doc)) out.push({ path: "flags.foundry3d.hand", label: "In hand", choices: [["", "Usual"], ["right", "Right"], ["left", "Left"]] });
        if (type === "weapon") {
          add("damageDie", "Damage die", { hint: "Such as d6 or 2d4+1." });
          add("weaponType", "Melee or ranged", { choices: of(CONFIG.MB.weaponTypes) });
          range();
          add("critOn", "Crit on", { kind: "number", hint: "This number or higher on the d20 is a crit." });
          add("fumbleOn", "Fumble on", { kind: "number", hint: "This number or lower on the d20 is a fumble." });
          add("handed", "Hands", { choices: of(CONFIG.MB.handed).map(([k, name]) => [Number(k), name]) });
          add("usesAmmo", "Uses ammo", { kind: "bool" });
          const ammo = doc.parent?.items?.contents.filter((i) => i.type === "ammo") || [];
          add("ammoId", "Ammo", { choices: [["", "None"], ...ammo.map((i) => [i.id, i.name])] });
        }
        if (type === "armor") {
          const tiers = of(CONFIG.MB.armorTiers).map(([k, name]) => [Number(k), `${name} (-${CONFIG.MB.armorTiers[k].damageReductionDie})`]);
          add("tier.value", "Armor now", { choices: tiers, hint: "What it takes off the damage." });
          add("tier.max", "Armor at its best", { choices: tiers, hint: "Heavier armor also makes dodging harder." });
        }
        if (type === "feat") {
          add("rollLabel", "Button text");
          add("rollFormula", "Roll", { hint: "Dice it rolls when used, such as d6 or d4+@abilities.presence.value." });
          add("rollMacro", "Macro", { hint: "Name of a Foundry macro it runs instead." });
        }
        if (type === "scroll") add("scrollType", "Kind of scroll", { choices: of(CONFIG.MB.scrollTypes) });
        if (type === "feat" || type === "scroll" || type === "misc") range();
        if (type !== "feat" && type !== "class") add("quantity", "Quantity", { kind: "number", quick: ["ammo", "misc"].includes(type) });
        if (hasWeight(doc)) add("carryWeight", "Weight of one", { kind: "number", hint: "It counts this much for what somebody carries, times its quantity. They can carry Strength + 8." });
        add("description", t("MB.Description"), { kind: "html", hint: ["feat", "scroll", "misc"].includes(type) ? "Dice in this text can be rolled when it is used." : "" });
        return out;
      }
      add("hp.value", "Hit points", { kind: "number" });
      add("hp.max", "Most hit points", { kind: "number" });
      if (doc.type === "creature") {
        // Where the system keeps them: older actors have the text alone (ownText).
        const at = (key) => (typeof doc.system?.[key] === "string" && doc.system[key] ? key : key + ".name");
        add(at("armor"), "Own armor", { hint: "The die it takes off the damage, such as -d2. Armor from its items that it wears counts instead of this." });
        add(at("attack"), "Own attack", { hint: "Name and die, such as: Bite d6 or claws d4 (two attacks). A weapon from its items that it holds goes first." });
        add("special", t("MB.CreatureSpecial"), { kind: "html", hint: "What else it can do. Dice in this text can be rolled when it is used." });
      }
      if (["creature", "follower"].includes(doc.type)) add("morale", t("MB.Morale"), { kind: "number", hint: "A morale check over this number on 2d6 and it flees or gives up. 0 = never." });
      if (isCharacter(doc)) {
        add("omens.value", t("MB.Omens"), { kind: "number" });
        add("omens.max", "Most Omens", { kind: "number" });
        out.push({ path: BETTER, label: data.better.words.name, kind: "number", value: betterLeft(doc), hint: data.better.words.field });
        add("powerUses.value", "Powers left today", { kind: "number" });
        add("powerUses.max", "Powers a day", { kind: "number" });
      }
      if (isCharacter(doc) || doc.type === "follower") add("silver", t("MB.Silver"), { kind: "number" });
      const why = isCharacter(doc) || !data.rules.creatureAbilities ? {} : {
        strength: "Added to the DR to dodge its melee attacks.", presence: "Added to the DR to dodge its ranged attacks.", agility: "Added to the DR to hit it.",
      };
      for (const k of CONFIG.MB.abilitySheetOrder) add(`abilities.${k}.value`, t("MB.Ability" + k[0].toUpperCase() + k.slice(1)), { kind: "number", group: t("MB.Abilities"), hint: why[k] });
      const more = game.settings.settings.has("morkborg.additionalAbilities") ? String(game.settings.get("morkborg", "additionalAbilities") || "") : "";
      for (const name of more.split(",").map((n) => n.trim()).filter(Boolean)) add(`abilities.${name.toLowerCase()}.value`, name, { kind: "number", group: t("MB.Abilities") });
      add("description", t("MB.Description"), { kind: "html", group: t("MB.Description") });
      return out;
    },

    // One weapon in the hand, one armor and one shield on the body, one torch: the others are put away.
    itemChanged: ({ actor, item, path, value }) => {
      const list = path === "system.equipped" && value ? takes(actor, item) : path === "flags.foundry3d.hand" && isHeld(item) ? swaps(actor, item, handOf(item)) : [];
      return list.filter((c) => c._id !== item.id || path === "system.equipped").map(({ _id, ...changes }) => ({ id: _id, changes }));
    },

    // The light an item gives by itself (README, "Light"): data/lights.json. null: it can't be held or worn.
    itemLight({ item }) {
      if (!["misc", "weapon", "armor", "shield"].includes(item.type)) return null;
      const name = wordsOf(item.name);
      const kind = item.type === "misc" && (data.lights?.kinds || []).find((k) => k.words.some((w) => name.includes(` ${w} `)));
      return kind && !(data.lights.not || []).some((w) => name.includes(` ${w} `)) ? { on: true, bright: kind.bright, dim: kind.dim, color: kind.color } : {};
    },
    // What this character has that gives light, plain things first; hand: it can be their torch. Creatures: null.
    lights({ actor }) {
      if (!isCharacter(actor)) return null;
      const all = actor.items.contents.filter((i) => foundry3dCore.lightOf(i)).map((item) => ({ item, on: !!item.system?.equipped, hand: item.type !== "armor" }));
      return [...all.filter((e) => isTorch(e.item)), ...all.filter((e) => !isTorch(e.item))];
    },
    // Takes an item in that hand; hand "": puts it away; ifRoom: only if nothing has to go for it, in the hand it was in.
    // Returns the ids of what was put away for it.
    async hold({ actor, item, hand, ifRoom }) {
      if (hand === "" && !item.system?.equipped) return [];
      const gone = ifRoom || hand ? makesRoom(actor, item, hand || handOf(item)).map((i) => i.id) : [];
      if (ifRoom && gone.length) return [];
      await actor.updateEmbeddedDocuments("Item", hand === "" ? [{ _id: item.id, "system.equipped": false }] : takes(actor, item, hand || handOf(item)));
      return gone;
    },

    // Somebody uses an ability: the start of the flow "use". itemId "" = a power that is on no scroll.
    // sight: one per target, in the same order.
    use({ attacker, itemId, sight, area, lights }) {
      const item = itemId && itemId !== "special" ? attacker.items.get(itemId) : null;
      if (itemId && itemId !== "special" && !["feat", "scroll", "misc", "ammo"].includes(item?.type)) throw new Error("That is no longer on the sheet.");
      mustReachAll(item?.name || "This", rangeOf(item, "ability"), sight, area);
      mustBeAble(attacker, !itemId || item?.type === "scroll");
      const text = plainText(itemId === "special" ? attacker.system?.special : item?.system?.description);
      return {
        kind: "use", at: "use", itemId: item ? itemId : "", power: !itemId || item?.type === "scroll", uses: ["misc", "ammo"].includes(item?.type),
        name: item?.name || (itemId === "special" ? "Special" : t("MB.WieldAPower")), text, easier: {}, ...(area ? { area: true, lights } : {}),
        dice: [...new Set((text.match(new RegExp(DICE, "gi")) || []).map((d) => d.replace(/\s/g, "").toLowerCase()))],
      };
    },

    // Hit points went down some other way (a trap, the sheet). Returns what follows, or null.
    hurt({ actor, before, hp }) {
      if (!isCharacter(actor) || before <= 0 || hp > 0) return null;
      if (hp === 0) return { flow: { kind: "broken", at: "brokenAsk", easier: {} } };
      return { shows: [{ who: "target", text: `${actor.name} is dead (${hp} HP).`, good: false }] };
    },

    // What a roll card of the system says, for the dice log (README, "The dice log"): also those of
    // people who roll in Foundry itself. `shown` = the dice as the card writes them ("13 + 2 = 15").
    rollCard({ message, toText }) {
      const el = new DOMParser().parseFromString(message.content || "", "text/html").querySelector(".roll-card");
      if (!el) return null;
      const all = (from, what) => [...from.querySelectorAll(what)].map((e) => toText(e.innerHTML)).filter(Boolean);
      return {
        what: all(el, ".card-title")[0] || "", notes: all(el, ".dr-modifier"), result: all(el, ".outcome-row").join(". "),
        rolls: [...el.querySelectorAll(".roll-result")].filter((r) => r.querySelector(".roll-row"))
          .map((r) => ({ label: all(r, ".roll-title")[0] || "", shown: all(r, ".roll-row")[0] || "" })),
      };
    },

    // Whether somebody is down (README, "Down and dead"). Below 0 HP a character is dead; at exactly 0 the
    // Broken roll decides, and until it is made they are out.
    fallen({ actor }) {
      const { value, max } = hpOf(actor);
      if (!(max > 0)) return null; // a sheet that isn't filled in yet
      const fate = isCharacter(actor) ? actor.getFlag("foundry3d", "broken") : undefined;
      if (value > 0) {
        if (fate !== undefined) setFate(actor, null).catch(() => {});
        return null;
      }
      const state = !isCharacter(actor) || value < 0 ? "dead" : String(fate ?? "out");
      if (state !== "out" && state !== "dead") return null;
      return { state, title: data.death.title, text: data.death[state], after: data.death.after,
        who: actor.items.contents.find((i) => i.type === "class")?.name || "",
        ...(isCharacter(actor) && value === 0 && fate === undefined ? { flow: { kind: "broken", at: "brokenAsk", easier: {} } } : {}) };
    },

    // A character is killed for good (README, "Down and dead"): below 0, so no Broken roll.
    die: ({ actor }) => ({ "system.hp.value": -1, "system.hp.max": hpOf(actor).max || 1 }),

    // Gravestones for the players' dead characters (README, "Gravestones").
    // Flag foundry3d.grave = { n: its place, how, by, gone }; it goes when the character lives again.
    async graves({ actors, set }) {
      const flag = (doc, k) => doc.getFlag("foundry3d", k);
      if (typeof set.on === "boolean") await game.user.setFlag("foundry3d", "graves", set.on);
      const used = new Set(actors.map((a) => flag(a.actor, "grave")).filter((g) => g && !g.gone).map((g) => g.n));
      const list = [];
      for (const { actor, state, who, busy, how } of actors) {
        let g = flag(actor, "grave");
        if (state !== "dead") {
          if (g) await actor.unsetFlag("foundry3d", "grave");
          continue;
        }
        if (busy) continue;
        if (!g) {
          let n = 0;
          while (used.has(n)) n++;
          used.add(n);
          g = { n, how: how?.how || "", by: how?.by || "" }; // by: a creature
          await actor.setFlag("foundry3d", "grave", g);
        }
        if (set.gone?.includes(actor.id)) {
          await actor.setFlag("foundry3d", "grave", { gone: true });
          continue;
        }
        if (!g.gone) list.push({ id: actor.id, n: g.n, name: actor.name, what: who, how: g.how || "", ...(g.by ? { by: g.by } : {}) });
      }
      return { on: flag(game.user, "graves") !== false, list: list.sort((a, b) => a.n - b.n) };
    },

    // What can be taken from a body (README, "Bodies"): everything but the class and the feats, and the silver.
    // Out of the hand first, and out of its bag: the system deletes what is in a container along with it.
    loot: ({ actor }) => ({
      items: actor.items.contents.filter((i) => CONFIG.MB.itemEquipmentTypes.includes(i.type)).map((i) => ({
        id: i.id, stack: ["ammo", "misc"].includes(i.type),
        changes: {
          ...(["weapon", "armor", "shield"].includes(i.type) || i.system?.equipped ? { "system.equipped": false } : {}),
          ...(i.type === "weapon" && i.system?.ammoId ? { "system.ammoId": "" } : {}),
          ...(i.type === "container" ? { "system.items": [] } : {}),
        },
      })),
      money: [{ path: "system.silver", label: t("MB.Silver"), n: Number(actor.system?.silver) || 0 }],
    }),

    // How full a cart or an animal is, only to read: nothing is refused.
    load({ actor, riders }) {
      const d = data.load || {};
      const named = (list, a) => Object.entries(list || {}).find(([n]) => ` ${a.name.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ")} `.includes(` ${n.toLowerCase()} `))?.[1];
      const has = (a) => (a.type === "container" ? a.containerSpace?.() : a.carryingWeight?.()) ?? a.items.contents.reduce((n, i) => n + Number(i.system?.quantity ?? 1), 0);
      const strength = Number(actor.system?.abilities?.strength?.value) || 0;
      return {
        weight: has(actor) + riders.reduce((n, a) => n + Number(named(d.body?.byName, a) ?? d.body?.usual ?? 0) + has(a), 0),
        most: named(d.most, actor) ?? (actor.type === "container" ? Number(actor.system?.capacity?.max) || 0 : strength + (d.strengthPlus ?? 8)),
        unit: d.unit,
      };
    },

    // What a character holds (README, "Vehicles and animals"); free: they put it away;
    // itemId: they attack with this one, a torch it leaves no hand for is put away. Creatures pull with their bodies.
    async hands({ actor, free, itemId }) {
      if (!isCharacter(actor)) return null;
      const weapon = itemId && actor.items.get(itemId);
      if (itemId && !weapon) return [];
      const held = weapon ? makesRoom(actor, weapon).filter(isTorch) : actor.items.contents.filter(isHeld);
      if (free && held.length) await actor.updateEmbeddedDocuments("Item", held.map((i) => ({ _id: i.id, "system.equipped": false })));
      return held.map((i) => i.name);
    },

    // How strong somebody is, for the GM's window "Fill the scene" (data/encounters.json): how long they last and how
    // hard they hit. Mork Borg has no levels.
    strength({ actor }) {
      const how = data.encounters.strength;
      const mean = (die) => {
        const m = /(\d*)d(\d+)(?:\s*([+-])\s*(\d+))?/i.exec(String(die || ""));
        return m ? ((Number(m[1]) || 1) * (Number(m[2]) + 1)) / 2 + (m[3] === "-" ? -1 : 1) * (Number(m[4]) || 0) : 0;
      };
      const w = weaponOf(actor, (isCharacter(actor) && heldBy(actor, "weapon")?.id) || "");
      const armor = armorOf(actor).die || (isCharacter(actor) ? "" : ownText(actor, "armor"));
      return hpOf(actor).max * how.hp + mean(w.die) * how.damage + mean(armor) * how.armor;
    },
    // What the GM can switch in Settings > Gameplay (README, "Settings of the game system"). set: { id: on }, null = as usual.
    async switches({ set }) {
      const out = [];
      const own = game.settings.settings.get("morkborg.trackAmmo");
      if (own) {
        const to = set === null ? own.default !== false : set?.ammo;
        if (typeof to === "boolean" && to !== tracksAmmo()) await game.settings.set("morkborg", "trackAmmo", to);
        out.push({ id: "ammo", ...data.ammo.setting, on: tracksAmmo() });
      }
      const load = game.settings.settings.get("morkborg.trackCarryingCapacity");
      if (load) {
        const to = set === null ? load.default !== false : set?.load;
        if (typeof to === "boolean" && to !== countsLoad()) await game.settings.set("morkborg", "trackCarryingCapacity", to);
        out.push({ id: "load", ...data.load.setting, on: countsLoad() });
      }
      const n = set === null ? 0 : Math.floor(Number(set?.better));
      if (n >= 0 && n !== betterAtStart()) await game.user.setFlag("foundry3d", "betterAtStart", n);
      out.push({ id: "better", ...data.better.setting, number: betterAtStart() });
      return out;
    },

    // What an item costs, in silver. null = nobody has said.
    price: ({ item }) => (Number.isFinite(parseFloat(item.system?.price)) ? parseFloat(item.system.price) : null),

    // Characters can go below 0 HP: that is death, exactly 0 is Broken.
    lowestHp: ({ actor }) => (isCharacter(actor) ? -Infinity : 0),

    // One step of a flow: on from the answer until the next question or the end.
    async flow({ state, choice, attacker, target, targets, names, hidden }) {
      const out = { state, shows: [], prompt: null, result: null, changes: [], next: [] };
      if (state.all) names = { ...names, target: namesOf({ s: state, targets: targets || [] }, "nobody in sight") };
      const x = { s: state, attacker, target, targets: targets || [], names, out, hidden, say: (who, text, good) => {
        globalThis.foundry3dRolls.say(text, good); // in the log at once, between the rolls
        out.shows.push({ who, text, good, logged: true });
      } };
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
      const r = await rollBroken(actor);
      if (isCharacter(actor) && hpOf(actor).value === 0) await setFate(actor, r.fate);
      return { text: r.text };
    },

    // The system's own Getting Better, for one of those the GM gave. It only shows a scroll it finds in chat: here they get it.
    async getBetter({ actor }) {
      const { words } = data.better, n = betterLeft(actor);
      if (!isCharacter(actor) || !n) throw new Error(words.none);
      const m = await load("actor/get-better.js");
      const table = CONFIG.RollTable.documentClass.prototype, own = Object.getOwnPropertyDescriptor(table, "draw"), draw = table.draw;
      const draws = [];
      await actor.update({ [BETTER]: n - 1 });
      table.draw = async function (...args) {
        const d = await draw.apply(this, args);
        draws.push(d);
        return d;
      };
      let r;
      try {
        r = await card(actor, () => m.getBetter(actor), "Done: see your sheet.");
      } catch (e) {
        await actor.update({ [BETTER]: n }); // nothing came of it
        throw e;
      } finally {
        if (own) Object.defineProperty(table, "draw", own); else delete table.draw;
      }
      const found = (await Promise.all(draws.flatMap((d) => d?.results || []).map((e) => fromUuid(e.documentUuid)))).filter((i) => i?.documentName === "Item");
      if (!found.length) return r;
      await actor.createEmbeddedDocuments("Item", found.map((i) => { const { name, type, img, system } = i.toObject(); return { name, type, img, system }; }));
      const text = found.map((i) => words.found.replace("{name}", actor.name).replace("{item}", i.name)).join("\n");
      await tell(esc(text), null, actor);
      return { text: r.text + "\n" + text };
    },
    // The GM gives one to each of them.
    async giveBetter({ actors }) {
      const { words } = data.better;
      const list = actors.filter((a) => isCharacter(a) && this.fallen({ actor: a })?.state !== "dead");
      if (!list.length) throw new Error(words.nobody);
      for (const actor of list) {
        await actor.update({ [BETTER]: betterLeft(actor) + 1 });
        await tell(esc(words.given.replace("{name}", actor.name)), null, actor);
      }
      return { text: words.gave.replace("{names}", list.map((a) => `${a.name} (${betterLeft(a)})`).join(", ")) };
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
