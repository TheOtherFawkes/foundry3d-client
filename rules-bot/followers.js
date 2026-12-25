// Whose creatures belong to whom: a creature given to a player belongs to the CHARACTER they were in,
// not to the player. When that character dies or is deleted, the creature is nobody's again and stays
// where it stands. The same for the animals and vehicles a character started with (companions.js).
//
// That a player may play it is still Foundry's ownership. Which character it belongs to is kept beside it,
// on the token: flags.foundry3d.of = JSON { user id: actor id ("" = the next one they play) }, and
// flags.foundry3d.lost = the same for what a death took away, so that it comes back when the death is undone.
// foundry.js charOwners writes both.

// (runs in the bot's Foundry page) Notes the character for what was given in Foundry itself, and returns what has to change:
// { free: [{ tokenId, userId, name, whose, actorId }], back: [the same] }.
// now: user id -> the character (actor id) each player is in; rules: characters.json, as in foundry.js parties.
async function sweep({ sceneId, now, rules }) {
  const r = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) };
  const types = [r.playerType || "character", ...(r.playerTypes || [])];
  const own = (doc, u) => Number(doc?.ownership?.[u.id] ?? -1);
  const read = (t, key) => { try { return JSON.parse(t.flags.foundry3d[key] || "{}") || {}; } catch { return {}; } };
  const gone = (id) => { const a = game.actors.get(id); return !a || foundry3dCore.isDead(a); };
  const players = game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER);
  // What was given before this was kept: whose player has a dead character may well have had it from that one.
  const first = !game.user.getFlag("foundry3d", "followersKept");
  const buried = first ? players.filter((u) => game.actors.some((a) => types.includes(a.type) && own(a, u) >= 3 && !["npc", "enemyType", "sourceId", "draft"].some((k) => a.getFlag("foundry3d", k)) && foundry3dCore.isDead(a))).map((u) => u.id) : [];
  const free = [], back = [];
  for (const t of [...(game.scenes.get(sceneId)?.tokens || [])]) {
    const f = t.flags?.foundry3d;
    if (!f?.enemy || f.body || !t.actor) continue;
    const owners = players.filter((u) => own(t.actor, u) === 3);
    if (!owners.length && !f.lost) continue;
    const of = read(t, "of"), lost = read(t, "lost"), was = JSON.stringify(of);
    const entry = (u, actorId) => ({ tokenId: t.id, userId: u.id, name: t.name, whose: game.actors.get(actorId)?.name || "", actorId });
    for (const u of owners) {
      if (of[u.id] === undefined) {
        const with_ = t.actor.getFlag("foundry3d", "companionOf"), whose = with_ && game.actors.get(with_);
        if (with_ && (!whose || own(whose, u) >= 3)) of[u.id] = with_;
        else if (buried.includes(u.id)) {
          free.push(entry(u, ""));
          continue;
        } else of[u.id] = "";
      }
      if (!of[u.id] && now[u.id] && !gone(now[u.id])) of[u.id] = now[u.id];
      if (of[u.id] && gone(of[u.id])) free.push(entry(u, of[u.id]));
    }
    if (!owners.length) for (const u of players) if (lost[u.id] && !gone(lost[u.id])) { back.push(entry(u, lost[u.id])); break; }
    if (JSON.stringify(of) !== was) await t.update({ "flags.foundry3d.of": JSON.stringify(of) });
  }
  if (first) await game.user.setFlag("foundry3d", "followersKept", true);
  return { free, back };
}

module.exports = { sweep };
