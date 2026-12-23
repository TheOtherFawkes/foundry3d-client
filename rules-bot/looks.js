// The looks of a kind of creature: a list the GM makes, from which every new one of that
// kind draws its own at random. Kept on the kind's actor, flag foundry3d.looks (JSON):
//   { draw: "3d" | "2d" | "both", list: [{ id, w: how often, model, look, name? }] }
// model = a figure of the game (client/avatar.gd MODEL_CHOICES, "" = the usual one), look =
// a whole look instead (null = none). What a creature drew is stored on its token like a
// look the GM gave it (flags model and look), with the flag "drawn".

const DRAW = ["3d", "2d", "both"];

const isFlat = (e) => (e.look ? !!e.look.flat : e.model === "flat");
const fits = (o, e) => e.w > 0 && (o.draw === "both" || isFlat(e) === (o.draw === "2d"));

// One of the list by chance, or null when none fits. now = the look it has ({ model, look }),
// to get another one if there is another.
function pick(o, now) {
  let pool = (o?.list || []).filter((e) => fits(o, e));
  if (now && pool.length > 1) {
    const same = (e) => (e.look ? JSON.stringify(e.look) : "") === (now.look || "") && (e.look || (e.model || "") === (now.model || ""));
    const others = pool.filter((e) => !same(e));
    if (others.length) pool = others;
  }
  let at = Math.random() * pool.reduce((sum, e) => sum + e.w, 0);
  for (const e of pool) if ((at -= e.w) < 0) return e;
  return pool.at(-1) || null;
}

// The list after a change by the GM: { op: "add", model, look, name } | { op: "often", id, w } |
// { op: "remove", id } | { op: "draw", draw }. model and look are checked already.
function changed(o, c) {
  const out = { draw: o.draw, list: o.list.map((e) => ({ ...e })) };
  if (c.op === "add") {
    const e = { id: Math.random().toString(36).slice(2, 10), w: 1, model: c.model || "", look: c.look || null };
    if (c.name) e.name = c.name; // whose look it was
    if (!out.list.length) out.draw = isFlat(e) ? "2d" : "3d"; // the first one says what kind they are
    out.list.push(e);
  } else if (c.op === "often") {
    const w = Number(c.w);
    if (!Number.isFinite(w) || w < 0) throw new Error("How often: a number, 0 or more.");
    out.list.forEach((e) => { if (e.id === c.id) e.w = w; });
  } else if (c.op === "remove") {
    out.list = out.list.filter((e) => e.id !== c.id);
  } else if (c.op === "draw" && DRAW.includes(c.draw)) {
    out.draw = c.draw;
  } else throw new Error("That change isn't known.");
  return out;
}

function parse(text) {
  try {
    const o = JSON.parse(text);
    if (o && Array.isArray(o.list)) return { draw: DRAW.includes(o.draw) ? o.draw : "3d", list: o.list.filter((e) => e && typeof e === "object") };
  } catch { /* none, or damaged */ }
  return { draw: "3d", list: [] };
}

// ---------- In Foundry's page ----------

// The actors of these kinds, by kind: { actorId, name, looks: JSON text }, or null when there is
// none yet. A kind: a type ("skeleton-minion", "actor:<id>"), or { src, id } of the content
// list, or { token } on the scene.
async function read({ sceneId, kinds }) {
  return kinds.map((k) => {
    const world = (id) => game.actors.get(id);
    const actor = typeof k === "string"
      ? k.startsWith("actor:") ? world(k.slice(6)) : game.actors.find((a) => a.getFlag("foundry3d", "enemyType") === k)
      : k.token ? world(game.scenes.get(sceneId)?.tokens.get(k.token)?.actorId)
      : k.src === "world" ? world(k.id) : game.actors.find((a) => a.getFlag("foundry3d", "sourceId") === `Compendium.${k.src}.Actor.${k.id}`);
    return actor ? { actorId: actor.id, name: actor.name, looks: actor.getFlag("foundry3d", "looks") || "" } : null;
  });
}

async function write({ actorId, looks }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("That creature is no longer in Foundry.");
  await actor.update({ "flags.foundry3d.looks": looks });
}

// What these tokens look like now: { id, model, look }; and gives them another: set = [{ id, model, look }].
async function tokens({ sceneId, ids, set }) {
  const scene = game.scenes.get(sceneId);
  if (set) {
    await scene.updateEmbeddedDocuments("Token", set.filter((s) => scene.tokens.get(s.id)).map((s) => ({
      _id: s.id, "flags.foundry3d.model": s.model, "flags.foundry3d.look": s.look, "flags.foundry3d.drawn": true })));
    return [];
  }
  return ids.map((id) => scene?.tokens.get(id)).filter((t) => t?.flags?.foundry3d?.enemy && !t.flags.foundry3d.body)
    .map((t) => ({ id: t.id, name: t.name, model: t.flags.foundry3d.model || "", look: t.flags.foundry3d.look || "" }));
}

module.exports = { pick, changed, parse, read, write, tokens };
