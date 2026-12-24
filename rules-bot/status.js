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
// to take it off). Returns the names of those for whom it didn't work.
async function set({ who, id, name, on }) {
  const failed = [];
  const done = new Set();
  for (const o of who) {
    const actor = o.tokenId ? game.scenes.get(o.sceneId)?.tokens.get(o.tokenId)?.actor : game.actors.get(o.actorId);
    if (!actor || done.has(actor)) continue;
    done.add(actor);
    const theirs = () => [...(actor.allApplicableEffects?.() ?? actor.effects)].filter((e) => !e.disabled && (id ? e.statuses?.has(id) : e.name === name));
    const label = o.tokenId ? actor.token?.name || actor.name : actor.name;
    try {
      if (on) {
        if (!actor.statuses?.has(id)) await actor.toggleStatusEffect(id, { active: true });
        continue;
      }
      if (id && actor.statuses?.has(id)) await actor.toggleStatusEffect(id, { active: false });
      // What Foundry leaves on: effects that hold several, and those an item gives (they stay on the item, switched off).
      for (const e of theirs()) await (e.parent === actor ? e.delete() : e.update({ disabled: true }));
      if (id && actor.statuses?.has(id)) failed.push(label);
    } catch (e) {
      console.error(e);
      failed.push(label);
    }
  }
  return failed;
}

module.exports = { list, set };
