// What the game has to know of any game system: where its hit points and ability scores are, and which
// abilities there are. The rules module says it in data/system.json (systems/README.md); without a
// module, or for what it leaves out, this looks at the world's own actors.
//
// install runs in the bot's Foundry page (systems.js start) and makes globalThis.foundry3dCore.
// system = the module's data/system.json, or {}.

function install(system) {
  const at = (o, p) => String(p).split(".").reduce((x, k) => x?.[k], o);
  const isNumber = (v) => v !== null && v !== "" && Number.isFinite(Number(v));
  const HEALTH = ["system.hp", "system.attributes.hp", "system.health", "system.attributes.health", "system.status.wounds", "system.wounds"];
  const SCORES = [["system.abilities"], ["system.attributes"], ["system.stats"], ["system.characteristics"]].flat();
  const score = (s) => [s?.mod, s?.value, s].find(isNumber);
  const scoresAt = (doc) => SCORES.find((p) => { const o = at(doc, p); return o && typeof o === "object" && Object.entries(o).some(([k, v]) => k !== "hp" && isNumber(v?.mod ?? v?.value)); });

  // Where an actor's hit points are ("system.hp": { value, max }), or "".
  const hpPath = (actor) => system.health || HEALTH.find((p) => isNumber(at(actor, p + ".value"))) || "";
  const hp = (actor) => {
    const o = actor && at(actor, hpPath(actor) || "none");
    return { value: Number(o?.value ?? 0) || 0, max: Number(o?.max ?? 0) || 0 };
  };
  // The changes for actor.update.
  const setHp = (actor, value, max) => {
    const p = hpPath(actor);
    if (!p) throw new Error(`${actor?.name || "It"} has no hit points in this game system.`);
    return { [p + ".value"]: value, ...(max === undefined ? {} : { [p + ".max"]: max }) };
  };

  // [{ id, name }]: the abilities of the game system.
  const abilityList = () => {
    if (system.abilities) return system.abilities;
    const names = (globalThis.CONFIG || {})[String(game.system?.id || "").toUpperCase()]?.abilities || {};
    // The players' characters, else what the game system says an empty one looks like. Other actors only
    // where they have ability scores by that name: a hazard's or vehicle's numbers aren't abilities.
    const mine = (a) => a.hasPlayerOwner || /^(pc|player|character|hero|adventurer|investigator)/i.test(a.type);
    const blank = Object.entries(game.model?.Actor || {}).map(([type, o]) => ({ type, system: o }));
    const all = [...(game.actors || [])], played = [...(game.users || [])].map((u) => u.character).filter(Boolean);
    for (const a of [...played, ...all.filter(mine), ...blank.filter(mine), ...[...all, ...blank].filter((a) => scoresAt(a) === "system.abilities")]) {
      const p = scoresAt(a);
      if (!p) continue;
      return Object.entries(at(a, p)).filter(([k, v]) => k !== "hp" && /^[a-z_]\w*$/i.test(k) && isNumber(v?.mod ?? v?.value)).map(([id]) => {
        const label = names[id]?.label || names[id];
        return { id: id.toLowerCase(), key: id, name: typeof label === "string" ? game.i18n.localize(label) : id[0].toUpperCase() + id.slice(1) };
      });
    }
    return [];
  };
  // One score of an actor: what is added to its rolls.
  const abilityOf = (actor, id) => {
    const p = system.abilities ? system.abilityScores || "system.abilities" : scoresAt(actor);
    const all = p ? at(actor, p) : null;
    const key = all && Object.keys(all).find((k) => k.toLowerCase() === String(id).toLowerCase());
    return Number(score(key ? all[key] : null) ?? 0) || 0;
  };
  // Can one of these be used up? Only what is made for it: a sword or a backpack has a number too.
  const usable = (item) => typeof item?.system?.quantity === "number" && /consum|potion|ammo|ammunition|misc|food|drug/i.test(item.type) && !(Number(item.system.uses?.max) > 1);
  const noHp = (actor) => {
    const h = hp(actor);
    return h.max > 0 && h.value <= 0; // (without hit points in this system, or none set: never)
  };
  const isDead = (actor) => {
    const rule = globalThis.foundry3dRules?.fallen;
    return rule ? rule({ actor })?.state === "dead" : noHp(actor);
  };

  // Money: the module's rule "loot" says where a character keeps it (path). Somebody whose type has no such
  // place, as creatures often don't, keeps it in a flag. path stays its name everywhere; moneyAt is where it really is.
  const moneyAt = (actor, path) => (at(actor, path) !== undefined ? path : "flags.foundry3d.purse." + String(path).replace(/\./g, "_"));
  const moneyOf = (actor, path) => Number(at(actor, moneyAt(actor, path))) || 0;
  // What somebody has that can change hands: { items: [{ id, stack, changes }], money: [{ path, label, n }] }, money also at 0.
  // Without the rule: every item that has a number, a weight or a price.
  const loot = (actor) => {
    const r = globalThis.foundry3dRules?.loot?.({ actor }) || {
      items: actor.items.contents.filter((i) => ["quantity", "weight", "price"].some((k) => i.system?.[k] !== undefined)).map((i) => ({ id: i.id, stack: true })),
    };
    return { items: (r.items || []).filter((e) => actor.items.get(e.id)), money: (r.money || []).map((m) => ({ ...m, n: moneyOf(actor, m.path) })) };
  };
  // Whether a creature (its token) breathes and walks as a whole, where its model has no animations for that
  // (client/whole_moves.gd). Flag foundry3d.lively of its kind's actor, else all do but vehicles that are things:
  // pulled ones, and those that look like an object. The token's own flag goes before it.
  const livelyByKind = (t) => {
    const f = t.flags?.foundry3d || {}, kind = game.actors.get(t.actorId)?.getFlag("foundry3d", "lively");
    if (typeof kind === "boolean") return kind;
    if (!f.ride) return true;
    let look = null;
    try { look = JSON.parse(f.look || "null"); } catch { /* damaged: none */ }
    // (without a look it is the model it was placed with: a figure of the game, client/avatar.gd MODEL_CHOICES, or an object)
    const thing = look ? !!look.obj : !!f.model && !/^(skeleton-.+|knight|barbarian|mage|rogue|rogue-hooded|flat)$/.test(f.model);
    return f.ride.m !== "haul" && !thing;
  };
  const lively = (t) => (typeof t.flags?.foundry3d?.lively === "boolean" ? t.flags.foundry3d.lively : livelyByKind(t));
  // Only what differs from its kind is kept with a token.
  const setLively = (t, on) => t.update({ "flags.foundry3d.lively": on === livelyByKind(t) ? null : on });
  globalThis.foundry3dCore = { lively, setLively, system, hpPath, hp, setHp, abilityList, abilityOf, usable, noHp, isDead, moneyAt, moneyOf, loot };
}

module.exports = { install };
