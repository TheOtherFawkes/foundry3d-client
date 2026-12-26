// Groups the GM makes ("Rats", "Town guard"): whoever is in them is meant, or left out, by what
// creatures run away from (behave.js) and by trigger scripts (triggers.js: IN "Rats", NOT IN "Rats").
//
// The groups are { id: name }, for the whole world (flag foundry3d.groups of the bot's Foundry user).
// Who is in which: a list of ids in the flag foundry3d.groups of a creature's token, or of a player's
// character (its actor). A group is only a name: deleting one leaves its id behind, which then means nothing.
const lower = (s) => String(s ?? "").trim().toLowerCase();

// The ids of these groups, given by id or name; those that don't exist are left out.
function ids(all, list) {
  return (list || []).map((g) => (Object.hasOwn(all, g) ? g : Object.keys(all).find((id) => lower(all[id]) === lower(g)))).filter(Boolean);
}
const missing = (all, list) => (list || []).filter((g) => !ids(all, [g]).length);

// Is this one meant? sel = { kind: "player" | "enemy" | "anyone", groups: [names or ids], not } and
// who = { kind, groups: [ids] }. Several groups: in any of them; not: in none of them.
function means(all, sel, who) {
  if (["player", "enemy"].includes(sel.kind) && sel.kind !== who.kind) return false;
  return ids(all, sel.groups).some((id) => who.groups?.includes(id)) !== !!sel.not;
}

// ---------- In Foundry's page ----------

// With `list`: keeps it.
async function stored({ list = null } = {}) {
  if (list) await game.user.setFlag("foundry3d", "groups", JSON.stringify(list));
  try { return JSON.parse(game.user.flags?.foundry3d?.groups || "{}") || {}; } catch { return {}; }
}

// These creatures (token ids) and characters (actor ids) are in the group from now on, or no longer.
async function put({ sceneId, tokens, actors, group, on }) {
  const scene = game.scenes.get(sceneId);
  const after = (doc) => {
    const was = doc.flags?.foundry3d?.groups, list = Array.isArray(was) ? was : [];
    return list.includes(group) === on ? null : on ? [...list, group] : list.filter((g) => g !== group);
  };
  const updates = tokens.map((id) => scene.tokens.get(id)).filter((t) => t && after(t)).map((t) => ({ _id: t.id, "flags.foundry3d.groups": after(t) }));
  if (updates.length) await scene.updateEmbeddedDocuments("Token", updates);
  for (const a of actors.map((id) => game.actors.get(id))) if (a && after(a)) await a.update({ "flags.foundry3d.groups": after(a) });
}

module.exports = { ids, missing, means, stored, put };
