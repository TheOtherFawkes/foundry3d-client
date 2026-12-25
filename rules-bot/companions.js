// The animals, vehicles and people a new character starts with: they become creatures of the player,
// beside them in the scene. Animals follow like any creature of a player, vehicles (riders.js) stand there.
//
// What the system's generator makes besides the character has the flag foundry3d.companionOf (foundry.js
// charCreate). Which starting items turn into one too, and what each of them is, is the rules module's data
// (data/characters.json "companions", systems/README.md "Vehicles and animals"). Nothing here knows a game system.

// The entry for something of that name, or null: whole words, "Small Wagon" has "wagon".
function entryFor(companions, name) {
  const words = ` ${String(name).toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim()} `;
  return (companions?.list || []).find((e) => (e.names || []).some((n) => words.includes(` ${String(n).toLowerCase()} `))) || null;
}

// (runs in Foundry's page) Hands over all that belongs to a new character: [{ id: actor, kind, name }].
// items: which of its items become actors, [{ id, type: the actor type }] (see startingItems).
async function take({ actorId, userId, items, inside }) {
  const owner = game.actors.get(actorId);
  const at = (o, p) => String(p || "").split(".").reduce((x, k) => x?.[k], o);
  const made = [];
  for (const { id, type } of items) {
    const item = owner.items.get(id);
    if (!item) continue;
    // As the system has it: from a compendium if there is one of that name.
    let data = null;
    for (const pack of game.packs) {
      if (pack.documentName !== "Actor") continue;
      const found = [...(await pack.getIndex({ fields: ["type"] }))].find((e) => e.type === type && e.name.toLowerCase() === item.name.toLowerCase());
      if (found) { data = game.actors.fromCompendium(await pack.getDocument(found._id)); break; }
    }
    const things = [], ids = [];
    const collect = (i) => { for (const c of at(i, inside) || []) { const o = owner.items.get(c); if (o && !ids.includes(c)) { ids.push(c); things.push(o.toObject()); collect(o); } } };
    collect(item);
    data = { ...(data || { name: item.name, type, img: item.img }), name: item.name };
    data.items = [...(data.items || []), ...things];
    data.flags = { ...(data.flags || {}), foundry3d: { ...(data.flags?.foundry3d || {}), companionOf: actorId } };
    await Actor.create(data, { keepEmbeddedIds: true });
    await owner.deleteEmbeddedDocuments("Item", [id]); // (the system may delete what is in it along with it)
    const left = ids.filter((c) => owner.items.get(c));
    if (left.length) await owner.deleteEmbeddedDocuments("Item", left);
  }
  const first = owner.name.split(" ")[0];
  for (const a of game.actors.filter((x) => x.getFlag("foundry3d", "companionOf") === actorId)) {
    const kind = a.name, name = kind.startsWith(first + "'") ? kind : `${first}'s ${kind}`;
    await a.update({ name, "prototypeToken.name": name, ownership: { ...a.ownership, [userId]: CONST.DOCUMENT_OWNERSHIP_LEVELS.OWNER } });
    made.push({ id: a.id, kind, name, type: a.type });
  }
  return made;
}

// (runs in Foundry's page) What a character carries: [{ id, name, type }], and the actor types there are.
function startingItems({ actorId }) {
  return {
    items: (game.actors.get(actorId)?.items.contents || []).map((i) => ({ id: i.id, name: i.name, type: i.type })),
    types: globalThis.Actor?.TYPES || Object.keys(game.documentTypes?.Actor || {}),
  };
}

module.exports = { entryFor, take, startingItems };
