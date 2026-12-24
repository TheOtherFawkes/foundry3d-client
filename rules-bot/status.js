// Foundry's status effects, put on and taken off by the GM. Both functions run in the bot's
// Foundry page. Foundry is the only place they are kept: active effects on the actor (for a creature
// its token's own actor). Who has which is read with the positions (foundry.js getPositions);
// what they do is up to the rules module (systems/README.md, "Status effects").

// The effects this world's game system has, as Foundry's token menu offers them for these
// characters: [{ id, name, img }]. who: [{ actorId } or { sceneId, tokenId }].
function list({ who }) {
  const types = new Set(who.map((o) => (o.tokenId ? game.scenes.get(o.sceneId)?.tokens.get(o.tokenId)?.actor : game.actors.get(o.actorId))?.type).filter(Boolean));
  return Object.entries(CONFIG.statusEffects || {}) // (a list, or by id)
    .map(([key, s]) => ({ id: String(s?.id || key), name: game.i18n.localize(s?.name || s?.label || s?.id || key), img: String(s?.img || s?.icon || ""), hud: s?.hud, order: Number(s?.order) || 0 }))
    .filter((s) => s.hud !== false && (!Array.isArray(s.hud?.actorTypes) || !types.size || s.hud.actorTypes.some((t) => types.has(t))))
    .sort((a, b) => a.order - b.order || a.name.localeCompare(b.name))
    .map(({ id, name, img }) => ({ id, name, img }));
}

// Puts one on or takes it off. id: one of the list above; or name: any other effect they have (only
// to take it off). Returns for whom it didn't work: ["name"] or ["name (it is part of ...)"].
async function set({ who, id, name, on }) {
  const failed = [];
  const done = new Set();
  for (const o of who) {
    const actor = o.tokenId ? game.scenes.get(o.sceneId)?.tokens.get(o.tokenId)?.actor : game.actors.get(o.actorId);
    if (!actor || done.has(actor)) continue;
    done.add(actor);
    const all = () => [...(actor.allApplicableEffects?.() ?? actor.effects)];
    const only = (e) => e.statuses?.size === 1 && e.statuses.has(id);
    const holding = () => all().filter((e) => !e.disabled && e.statuses?.has(id));
    const label = o.tokenId ? actor.token?.name || actor.name : actor.name;
    try {
      if (on) {
        if (actor.statuses?.has(id)) continue;
        const off = all().find((e) => e.parent === actor && e.disabled && only(e)); // there, but switched off in Foundry
        if (off) await off.update({ disabled: false });
        else await actor.toggleStatusEffect(id, { active: true });
        if (!actor.statuses?.has(id)) failed.push(label);
        continue;
      }
      if (id && actor.statuses?.has(id)) await actor.toggleStatusEffect(id, { active: false });
      // What Foundry leaves on: those an item gives (they stay on the item, switched off). One that holds
      // several statuses isn't taken off for the sake of one of them: it has a button of its own.
      const own = Object.entries(CONFIG.statusEffects || {}).map(([k, s]) => ({ id: String(s?.id || k), name: game.i18n.localize(s?.name || s?.label || "") })).find((s) => s.id === id)?.name;
      for (const e of all().filter((e) => !e.disabled && (id ? only(e) || (e.statuses?.has(id) && e.name === own) : e.name === name))) await (e.parent === actor ? e.delete() : e.update({ disabled: true }));
      if (id && actor.statuses?.has(id)) failed.push(label + (holding().length ? ` (it is part of ${holding().map((e) => e.name).join(", ")})` : ""));
    } catch (e) {
      console.error(e);
      failed.push(label);
    }
  }
  return failed;
}

module.exports = { list, set };
