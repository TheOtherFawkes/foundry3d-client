// The GM's Clean up window (client/clean_up.gd): what there is to clean up, and deleting characters
// for good. These functions run INSIDE the bot's Foundry page (see foundry.js): each can only use
// Foundry's globals and its one argument. Nothing here is ever done by itself, only when the GM asks.

// Every character of the game: [{ id, name, dead, what: the dead one's class, players: names, placed:
// scenes where copies of it stand as creatures, changed: when Foundry last saved it (ms) }], and every
// body, of all scenes: [{ id: token, name, scene, actorId: whose, for a player's character }].
async function list({ sceneId, rules }) {
  const r = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) };
  const rule = globalThis.foundry3dRules?.fallen;
  const { noHp } = foundry3dCore;
  const fallen = (a) => (rule ? rule({ actor: a }) : noHp(a) ? { state: "dead" } : null);
  // (the same characters as in foundry.js parties, and those that are nobody's)
  const types = (globalThis.Actor?.TYPES || Object.keys(game.documentTypes?.Actor || {})).filter((t) => t !== "base");
  const named = [r.playerType || "character", ...(r.playerTypes || [])].filter((t) => types.includes(t));
  const playable = named.length ? named : types.slice(0, 1);
  const tokens = (game.scenes.get(sceneId)?.tokens || []).filter((t) => t.flags?.foundry3d?.enemy);
  const players = game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER);
  const characters = game.actors
    .filter((a) => playable.includes(a.type) && !["npc", "enemyType", "sourceId", "draft"].some((k) => a.getFlag("foundry3d", k)))
    .map((a) => {
      const f = fallen(a);
      return {
        id: a.id, name: a.name, dead: f?.state === "dead", what: String(f?.who || ""),
        players: players.filter((u) => Number(a.ownership?.[u.id] ?? a.ownership?.default ?? 0) >= 3).map((u) => u.name),
        placed: [...new Set(tokens.filter((t) => t.actorId === a.id && !t.flags.foundry3d.body).map((t) => t.flags.foundry3d.scene || ""))],
        changed: Number(a._stats?.modifiedTime ?? a._stats?.createdTime) || 0,
      };
    });
  // (dead as in foundry.js getPositions)
  const bodies = tokens
    .filter((t) => (t.flags.foundry3d.body ? !t.actor || fallen(t.actor)?.state === "dead" : noHp(t.actor)))
    .map((t) => ({ id: t.id, name: t.name, scene: t.flags.foundry3d.scene || "", actorId: t.flags.foundry3d.body ? t.actorId : "" }));
  return { characters, bodies };
}

// The tokens on the sync scene that belong to these characters: bodies, and copies placed as creatures.
async function tokensOf({ sceneId, ids }) {
  return game.scenes.get(sceneId).tokens.filter((t) => t.flags?.foundry3d?.enemy && ids.includes(t.actorId)).map((t) => t.id);
}

// Deletes one character from Foundry, for good, with what is left of its tokens on the sync scene.
async function deleteCharacter({ sceneId, id }) {
  const scene = game.scenes.get(sceneId);
  const left = scene.tokens.filter((t) => t.actorId === id).map((t) => t.id);
  if (left.length) await scene.deleteEmbeddedDocuments("Token", left).catch((e) => { if (left.some((i) => scene.tokens.get(i))) throw e; }); // (as in foundry.js enemyDelete)
  await game.actors.get(id)?.delete();
}

module.exports = { list, tokensOf, deleteCharacter };
