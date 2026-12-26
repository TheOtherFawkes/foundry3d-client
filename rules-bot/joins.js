// Creatures and laid items of a scene that was laid into another one (client/scene_join.gd). The
// triggers of the open scene carry one entry per added scene (cleanJoins); whenever that list changes,
// this makes the scene's creatures and items agree with it: a new entry brings copies, an entry that
// is gone (undo, deleted) takes them away, one that moved moves them along. The saved scene they come
// from is only read.
//
// on = what this needs from bot.js: tokens(scene name), whole(ids) and apply(changes) = the functions below, run
//   in Foundry's page; lootOf(name), lootChanged(name), nextId(), moved(scene name, [{ id, x, z, y }]),
//   calm(scene name) (creatures wait a moment before they go on by themselves), removed(ids) (takes creatures away), positions() (tells everybody)

const num = (v) => typeof v === "number" && Number.isFinite(v);
const r2 = (v) => Math.round(v * 100) / 100;

function cleanJoins(raw) {
  const out = [];
  const seen = new Set();
  for (const j of Array.isArray(raw) ? raw : []) {
    if (!j || typeof j !== "object" || !["x", "z", "t", "y", "px", "pz"].every((k) => num(j[k]))) continue;
    const id = String(j.id || "").replace(/[^A-Za-z0-9_-]/g, "").slice(0, 40);
    if (!id || seen.has(id)) continue;
    seen.add(id);
    const names = {};
    for (const [k, v] of Object.entries(j.names && typeof j.names === "object" ? j.names : {})) if (typeof v === "string") names[k.toLowerCase()] = v;
    out.push({ id, from: String(j.from || ""), x: r2(j.x), z: r2(j.z), t: Math.round(j.t * 1e5) / 1e5, y: r2(j.y), px: j.px, pz: j.pz, names,
      g: (Array.isArray(j.g) ? j.g : []).filter((g) => num(g) && g > 0).map(Math.round), l: num(j.l) ? Math.max(0, Math.round(j.l)) : 0 });
  }
  return out;
}

// How places of the saved scene come to where its entry says: { at([x, z, y]), turn }.
function way(j) {
  const c = Math.cos(j.t), s = Math.sin(j.t);
  return { turn: j.t, at: ([x, z, y]) => [r2((x - j.px) * c - (z - j.pz) * s + j.x), r2((x - j.px) * s + (z - j.pz) * c + j.z), r2(Math.max(0, (y || 0) + j.y))] };
}

// From where entry a says to where entry b says.
function between(a, b) {
  const c = Math.cos(b.t - a.t), s = Math.sin(b.t - a.t);
  return { turn: b.t - a.t, at: ([x, z, y]) => [r2((x - a.x) * c - (z - a.z) * s + b.x), r2((x - a.x) * s + (z - a.z) * c + b.z), r2(Math.max(0, (y || 0) + b.y - a.y))] };
}

function behaviour(text, to, names) {
  let b;
  try { b = JSON.parse(text); } catch { return text; }
  if (!b || typeof b !== "object") return text;
  if (Array.isArray(b.centre)) b.centre = to.at(b.centre);
  if (Array.isArray(b.points)) b.points = b.points.map((p) => to.at(p));
  const from = b.flee && typeof b.flee.from === "string" ? names[b.flee.from.toLowerCase()] : "";
  if (from) b.flee.from = from;
  return JSON.stringify(b);
}

// A creature of an added scene that goes along with it.
function carried(t, to) {
  const [x, z, y] = to.at([t.x, t.z, t.y]);
  return { id: t.id, x, z, y, flags: { rot: (Number(t.flags.rot) || 0) - to.turn, ...(t.flags.behave ? { behave: behaviour(t.flags.behave, to, {}) } : {}) } };
}

class Joins {
  constructor(on) {
    this.on = on;
    this.line = Promise.resolve();
    this.gone = new Map(); // what was taken away, as it was: an undo brings it back so. "<scene>/<entry id>" -> { j, tokens, items }
  }

  // The entries of a scene were `was` and are `now`. One change after the other.
  sync(scene, was, now) {
    if (JSON.stringify(was) === JSON.stringify(now)) return this.line;
    const next = this.line.then(() => this._sync(scene, was, now)).catch((e) => console.error("Creatures of an added scene: " + e.message));
    this.line = next;
    return next;
  }

  async _sync(scene, was, now) {
    const old = new Map(was.map((j) => [j.id, j]));
    const here = new Set(now.map((j) => j.id));
    let changed = false;
    this.on.calm(scene);
    for (const j of was) if (!here.has(j.id)) changed = (await this._remove(scene, j)) || changed;
    for (const j of now) {
      const o = old.get(j.id);
      if (!o) changed = (await this._add(scene, j)) || changed;
      else if (["x", "z", "t", "y"].some((k) => o[k] !== j[k])) changed = (await this._move(scene, o, j)) || changed;
    }
    if (changed) await this.on.positions();
    this.on.calm(scene);
  }

  async _remove(scene, j) {
    const mine = (await this.on.tokens(scene)).filter((t) => t.flags.join === j.id);
    const ids = mine.map((t) => t.id);
    const whole = ids.length ? await this.on.whole(ids) : {};
    const list = await this.on.lootOf(scene);
    this.gone.set(scene + "/" + j.id, { j, tokens: mine.filter((t) => whole[t.id]).map((t) => ({ ...t, whole: whole[t.id] })), items: list.filter((l) => l.join === j.id).map((l) => ({ ...l })) });
    if (ids.length) await this.on.removed(ids);
    const left = list.filter((l) => l.join !== j.id);
    if (left.length !== list.length) {
      list.splice(0, list.length, ...left);
      await this.on.lootChanged(scene);
    }
    return ids.length > 0;
  }

  async _add(scene, j) {
    const was = this.gone.get(scene + "/" + j.id);
    if (was) {
      this.gone.delete(scene + "/" + j.id);
      return this._back(scene, was, j);
    }
    const to = way(j);
    const there = await this.on.tokens(scene);
    let any = false;
    if (!there.some((t) => t.flags.join === j.id)) {
      const copies = (await this.on.tokens(j.from)).filter((t) => !t.flags.body && !t.flags.spawned); // (not what a script made)
      let last = Math.max(0, ...there.map((t) => Number(t.flags.unknown) || 0));
      const changes = copies.map((t) => {
        const [x, z, y] = to.at([t.x, t.z, t.y]);
        return { id: t.id, copy: true, x, z, y, name: j.names[t.name.toLowerCase()] || t.name,
          flags: { scene, join: j.id, rot: (Number(t.flags.rot) || 0) - to.turn, unknown: ++last, ...(t.flags.behave ? { behave: behaviour(t.flags.behave, to, j.names) } : {}) } };
      });
      if (changes.length) await this.on.apply(changes);
      any = changes.length > 0;
    }
    const list = await this.on.lootOf(scene);
    if (!list.some((l) => l.join === j.id)) {
      const items = (await this.on.lootOf(j.from)).filter((l) => !l.doc).map((l) => { // (not what players put down there)
        const [x, z, y] = to.at([l.x, l.z, l.y]);
        return { ...l, id: this.on.nextId(), x, z, y, join: j.id };
      });
      if (items.length) {
        list.push(...items);
        await this.on.lootChanged(scene);
      }
    }
    return any;
  }

  // An undo of taking it away: everything as it was then, only where its entry says now.
  async _back(scene, was, j) {
    const to = between(was.j, j);
    const changes = was.tokens.map((t) => ({ ...carried(t, to), copy: true, whole: t.whole, name: t.name }));
    if (changes.length) await this.on.apply(changes);
    if (was.items.length) {
      (await this.on.lootOf(scene)).push(...was.items.map((l) => {
        const [x, z, y] = to.at([l.x, l.z, l.y]);
        return { ...l, x, z, y };
      }));
      await this.on.lootChanged(scene);
    }
    return changes.length > 0;
  }

  async _move(scene, o, j) {
    const to = between(o, j);
    const changes = (await this.on.tokens(scene)).filter((t) => t.flags.join === j.id && !t.flags.body).map((t) => carried(t, to));
    if (changes.length) {
      await this.on.apply(changes);
      this.on.moved(scene, changes);
    }
    const list = await this.on.lootOf(scene);
    const mine = list.filter((l) => l.join === j.id);
    for (const l of mine) [l.x, l.z, l.y] = to.at([l.x, l.z, l.y]);
    if (mine.length) await this.on.lootChanged(scene);
    return changes.length > 0;
  }
}

// ---------- In Foundry's page ----------

// The creatures of a 3D scene: [{ id, name, x, z, y, flags }], in squares from the middle.
function tokens({ sceneId, name }) {
  const scene = game.scenes.get(sceneId);
  const d = scene.dimensions, size = scene.grid.size;
  return scene.tokens.filter((t) => t.flags?.foundry3d?.enemy && (t.flags.foundry3d.scene || "") === name).map((t) => ({
    id: t.id, name: t.name || "", y: (Number(t.elevation) || 0) / (scene.grid.distance || 1), flags: { ...t.flags.foundry3d },
    x: (t.x + ((t.width || 1) * size) / 2 - d.sceneX - d.sceneWidth / 2) / size, z: (t.y + ((t.height || 1) * size) / 2 - d.sceneY - d.sceneHeight / 2) / size,
  }));
}

// All of these creatures' tokens, to make them again: { id: data }.
function whole({ sceneId, ids }) {
  const scene = game.scenes.get(sceneId);
  return Object.fromEntries(ids.map((id) => [id, scene.tokens.get(id)?.toObject()]).filter(([, o]) => o));
}

// Changes these creatures, or (copy) makes others like them; whole = the token's data if it is gone.
async function apply({ sceneId, list }) {
  const scene = game.scenes.get(sceneId);
  const d = scene.dimensions, size = scene.grid.size;
  const make = [], change = [];
  for (const c of list) {
    const t = c.whole || scene.tokens.get(c.id);
    if (!t) continue;
    const place = {
      x: Math.round(d.sceneX + d.sceneWidth / 2 + c.x * size - ((t.width || 1) * size) / 2),
      y: Math.round(d.sceneY + d.sceneHeight / 2 + c.z * size - ((t.height || 1) * size) / 2),
      elevation: Math.round(c.y * (scene.grid.distance || 1) * 100) / 100,
    };
    if (c.copy) {
      const o = c.whole || t.toObject();
      delete o._id;
      delete o.id;
      Object.assign(o, place, { name: c.name });
      Object.assign(o.flags.foundry3d, c.flags);
      make.push(o);
    } else change.push({ _id: c.id, ...place, ...Object.fromEntries(Object.entries(c.flags).map(([k, v]) => ["flags.foundry3d." + k, v])) });
  }
  if (change.length) await scene.updateEmbeddedDocuments("Token", change, { animate: false });
  if (make.length) await scene.createEmbeddedDocuments("Token", make);
}

module.exports = { Joins, cleanJoins, tokens, whole, apply };
