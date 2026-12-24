// The looks of a kind of creature: a list the GM makes, from which every new one of that
// kind draws its own at random. Kept on the kind's actor, flag foundry3d.looks (JSON):
//   { draw: "3d" | "2d" | "both", list: [{ id, w: how often, model, look, name? }] }
// model = a figure of the game (client/avatar.gd MODEL_CHOICES, "" = the usual one), look =
// a whole look instead (null = none). What a creature drew is stored on its token like a
// look the GM gave it (flags model and look), with the flag "drawn"; "from" = which entry it
// came from, also after the GM changed it. An entry's look has the whole height in it; on a
// token the height is in its actor's flag (bot.js bodyLook).

const DRAW = ["3d", "2d", "both"];

const isFlat = (e) => (e.look ? !!e.look.flat : e.model === "flat");
const fits = (o, e) => e.w > 0 && (o.draw === "both" || isFlat(e) === (o.draw === "2d"));

// Whether a token looks like that entry (but for its height, which it keeps elsewhere).
const plain = (look) => JSON.stringify({ ...look, height: 50 });
const unpack = (text) => { try { return JSON.parse(text); } catch { return null; } }; // (null: damaged)
const isLike = (e, now) => (e.look ? !!now.look && plain(e.look) === plain(unpack(now.look)) : !now.look && (e.model || "") === (now.model || ""));

// One of the list by chance, or null when none fits. now = the look it has ({ model, look }),
// to get another one if there is another.
function pick(o, now) {
  let pool = (o?.list || []).filter((e) => fits(o, e));
  if (now && pool.length > 1) {
    const same = (e) => (now.from && now.drawn ? e.id === now.from : isLike(e, now));
    const others = pool.filter((e) => !same(e));
    if (others.length) pool = others;
  }
  let at = Math.random() * pool.reduce((sum, e) => sum + e.w, 0);
  for (const e of pool) if ((at -= e.w) < 0) return e;
  return pool.at(-1) || null;
}

// The list after a change by the GM: { op: "add", model, look, name } | { op: "often", id, w } |
// { op: "remove", id } | { op: "draw", draw } | { op: "look", id, look }. model and look are
// checked already.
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
  } else if (c.op === "look") {
    const e = out.list.find((x) => x.id === c.id);
    if (!e || !c.look) throw new Error("That look is no longer in the list.");
    e.look = c.look;
  } else if (c.op === "remove") {
    out.list = out.list.filter((e) => e.id !== c.id);
  } else if (c.op === "draw" && DRAW.includes(c.draw)) {
    out.draw = c.draw;
  } else throw new Error("That change isn't known.");
  return out;
}

// "Save as default for this kind", for one creature: { o: the list after it, id: its entry }.
// now = how the token looks and which entry it had, c = { model, look, name } its new look,
// done = the entries this save already changed (several creatures picked: the first one counts).
function asDefault(o, now, c, done) {
  const out = { draw: o.draw, list: o.list.map((e) => ({ ...e })) };
  let e = out.list.find((x) => x.id === now.from) || out.list.find((x) => isLike(x, now));
  if (!e && out.list.length === 1 && !done.has(out.list[0].id)) e = out.list[0]; // the kind's one look so far
  if (e && done.has(e.id)) return { o, id: e.id };
  e ||= out.list.find((x) => done.has(x.id) && isLike(x, { model: c.model, look: JSON.stringify(c.look) }) && x.look?.height === c.look.height);
  if (!e) out.list.push((e = { id: Math.random().toString(36).slice(2, 10), w: 1 }));
  Object.assign(e, { model: c.model || "", look: c.look });
  if (c.name) e.name = c.name;
  if (!(e.w > 0)) e.w = 1; // (it is to come up)
  if (!fits(out, e)) out.draw = out.list.length === 1 ? (isFlat(e) ? "2d" : "3d") : "both";
  return { o: out, id: e.id };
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

// What these tokens (or all of that actor's) look like now: { id, model, look, drawn, from }; and
// gives them another: set = [{ id, model, look, h, from }].
async function tokens({ sceneId, ids, actorId, set }) {
  const scene = game.scenes.get(sceneId);
  if (set) {
    await scene.updateEmbeddedDocuments("Token", set.filter((s) => scene.tokens.get(s.id)).map((s) => ({
      _id: s.id, "flags.foundry3d.model": s.model, "flags.foundry3d.look": s.look, "flags.foundry3d.drawn": true, "flags.foundry3d.from": s.from || "" })));
    for (const s of set) { // (a look without a height: the normal one, not that of the look before)
      const actor = scene.tokens.get(s.id)?.actor;
      if (actor && (Number(actor.getFlag("foundry3d", "height")) || 50) !== (s.h || 50)) await actor.update({ "flags.foundry3d.height": s.h || 50 });
    }
    return [];
  }
  return (ids ? ids.map((id) => scene?.tokens.get(id)) : scene.tokens.filter((t) => t.actorId === actorId)).filter((t) => t?.flags?.foundry3d?.enemy && !t.flags.foundry3d.body)
    .map((t) => ({ id: t.id, name: t.name, model: t.flags.foundry3d.model || "", look: t.flags.foundry3d.look || "",
      drawn: !!t.flags.foundry3d.drawn, from: t.flags.foundry3d.from || "" }));
}

module.exports = { pick, changed, asDefault, isLike, parse, read, write, tokens };
