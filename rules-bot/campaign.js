// What a file in the import folder can bring besides a scene (LLM.md, "Campaigns"): actors with
// their looks, items and journal entries, and what stands and lies in a scene from the start.
//
// Everything made here is marked, so that importing the same again adds only what is new and never
// changes or doubles what is there: actors, items and entries by the flag foundry3d.importKey
// ("<folder>/<key>"), creatures and items placed in a scene by names kept on its journal entry
// (flag foundry3d.imported, JSON), also after the GM has removed them from it.

const Behave = require("./behave.js");
const Looks = require("./looks.js");

const text = (v, most) => String(v ?? "").trim().slice(0, most);
const list = (v) => (Array.isArray(v) ? v.filter((e) => e && typeof e === "object") : []);
const num = (v) => (Number.isFinite(Number(v)) ? Math.round(Number(v) * 100) / 100 : 0);
const hasContent = (raw) => ["actors", "items", "journal"].some((k) => Array.isArray(raw?.[k]));

// The actors, items and entries of a file, checked. clean = bot.js { look, model }.
function content(raw, clean) {
  const keyed = (l) => list(l).map((e) => ({ ...e, key: text(e.key || e.name, 200), name: text(e.name, 200) })).filter((e) => e.key && e.name);
  return {
    system: text(raw.system, 100),
    folder: text(raw.folder, 100) || "3D Import",
    actors: keyed(raw.actors).map((a) => {
      const look = a.look ? clean.look({ ...a.look, height: a.height ?? a.look.height }) : null;
      const model = clean.model(a.model);
      const looks = look || model ? JSON.stringify(Looks.changed(Looks.parse(""), { op: "add", model, look })) : "";
      return { key: a.key, name: a.name, type: text(a.type, 100), hp: num(a.hp), system: a.system, description: text(a.description, 100000), looks,
        height: Math.max(0, Math.round(num(a.height))), attitude: ["enemy", "neutral", "friendly"].includes(a.attitude) ? a.attitude : "", known: !!a.known };
    }),
    items: keyed(raw.items).map((i) => ({ key: i.key, name: i.name, type: text(i.type, 100), system: i.system, description: text(i.description, 100000) })),
    journal: keyed(raw.journal).map((j) => ({ key: j.key, name: j.name, text: text(j.text, 1000000), img: text(j.img, 1000) })),
  };
}

// What a scene file places: { creatures, loot }, each with its mark. Scripts and the turn order
// know creatures by name: one that stands there once has its actor's name, others get numbers.
function placed(raw) {
  const nth = {}, count = {};
  const mark = (kind, key) => `${kind}:${key}:${(nth[kind + key] = (nth[kind + key] || 0) + 1)}`;
  const spot = (e) => ({ x: num(e.x), z: num(e.z), y: Math.max(0, num(e.y)) });
  const creatures = list(raw.creatures).filter((c) => c.actor);
  for (const c of creatures) count[c.actor] = (count[c.actor] || 0) + 1;
  return {
    creatures: creatures.map((c) => ({ mark: mark("creature", c.actor), actor: String(c.actor), name: text(c.name, 200), once: count[c.actor] === 1, ...spot(c), rot: num(c.rot),
      attitude: text(c.attitude, 20), known: c.known, look: c.look, behave: c.behave ? JSON.stringify(Behave.clean({ ...c.behave, centre: c.behave.centre || [num(c.x), num(c.z), Math.max(0, num(c.y))] })) : "" })),
    loot: list(raw.loot).filter((l) => l.item).map((l) => ({ mark: mark("item", l.item), item: String(l.item), count: Math.max(1, Math.round(num(l.count)) || 1), look: text(l.look, 300), ...spot(l) })),
  };
}

// ---------- In Foundry's page ----------

// Makes what isn't there yet. Returns { made: { actors, items, journal }, notes }.
async function make({ system, folder, actors, items, journal, rules }) {
  const r = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) };
  const own = !system || system === game.system.id; // else its numbers are those of another game system
  const made = { actors: 0, items: 0, journal: 0 };
  const mark = (key) => ({ foundry3d: { importKey: folder + "/" + key } });
  const has = (all, key) => all.find((d) => d.getFlag("foundry3d", "importKey") === folder + "/" + key);
  const folderOf = async (type) => (game.folders.find((f) => f.type === type && f.name === folder) || (await Folder.create({ name: folder, type }))).id;
  const html = (t) => t.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]).split(/\n\s*\n/).filter((p) => p.trim()).map((p) => `<p>${p.trim().replace(/\n/g, "<br>")}</p>`).join("");
  const typesOf = (cls, name) => (globalThis[cls]?.TYPES || Object.keys(game.documentTypes?.[name] || {})).filter((n) => n !== "base");
  const D = CONST.TOKEN_DISPOSITIONS;
  const create = async (cls, data) => {
    try {
      return await cls.create(data);
    } catch (e) {
      if (!data.system) throw e;
      const { system: _, ...plain } = data; // a description this system has no place for
      return cls.create(plain);
    }
  };
  for (const a of actors) {
    if (has(game.actors, a.key)) continue;
    const all = typesOf("Actor", "Actor");
    const type = [own && a.type, r.npcType, "monster", "creature", "npc"].find((n) => n && all.includes(n)) || all.find((n) => n !== (r.playerType || "character")) || all[0];
    const disposition = { enemy: D.HOSTILE, neutral: D.NEUTRAL, friendly: D.FRIENDLY }[a.attitude] ?? D.HOSTILE;
    const actor = await create(Actor, { name: a.name, type, folder: await folderOf("Actor"),
      system: own && a.system ? a.system : a.description ? { description: html(a.description) } : undefined,
      prototypeToken: { name: a.name, actorLink: false, disposition },
      flags: { foundry3d: { ...mark(a.key).foundry3d, ...(a.looks ? { looks: a.looks } : {}), ...(a.height ? { height: a.height } : {}), ...(a.known ? { known: true } : {}) } } });
    if (!(own && a.system) && foundry3dCore.hpPath(actor)) await actor.update(foundry3dCore.setHp(actor, a.hp || 5, a.hp || 5));
    made.actors++;
  }
  for (const i of items) {
    if (has(game.items, i.key)) continue;
    const all = typesOf("Item", "Item");
    const type = [own && i.type, foundry3dCore.system.plainItem, "item", "loot", "equipment", "gear"].find((n) => n && all.includes(n)) || all[0];
    await create(Item, { name: i.name, type, folder: await folderOf("Item"), flags: mark(i.key),
      system: own && i.system ? i.system : i.description ? { description: html(i.description) } : undefined });
    made.items++;
  }
  let sort = 0;
  for (const j of journal) {
    sort += 1000;
    if (has(game.journal, j.key)) continue;
    const pages = [];
    if (j.img) pages.push({ name: j.name, type: "image", title: { show: false, level: 1 }, src: j.img, sort: 1 });
    if (j.text || !j.img) pages.push({ name: j.name, type: "text", title: { show: false, level: 1 }, text: { content: html(j.text), format: 1 }, sort: 2 });
    const entry = await JournalEntry.create({ name: j.name, folder: await folderOf("JournalEntry"), sort, ownership: { default: 0 }, flags: mark(j.key) });
    await entry.createEmbeddedDocuments("JournalEntryPage", pages);
    made.journal++;
  }
  return made;
}

// The actors and items with these keys: { key: { id, name, looks, known, attitude } }, of that folder
// if it has them, else of any import; and what was already placed in that scene.
async function find({ folder, actors, items, fileName }) {
  const by = (all, key) => {
    const mark = (d) => String(d.getFlag("foundry3d", "importKey") || "");
    return all.find((d) => mark(d) === folder + "/" + key) || all.filter((d) => mark(d).endsWith("/" + key)).at(-1); // (a folder's name may have a slash, too)
  };
  const out = { actors: {}, items: {}, done: [] };
  for (const k of actors) {
    const a = by(game.actors, k);
    if (a) out.actors[k] = { id: a.id, name: a.name, known: !!a.getFlag("foundry3d", "known") };
  }
  for (const k of items) {
    const i = by(game.items, k);
    if (i) out.items[k] = { id: i.id, name: i.name };
  }
  const entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
  try {
    out.done = JSON.parse(entry?.getFlag("foundry3d", "imported") || "[]");
  } catch { /* damaged: as if none */ }
  return out;
}

async function remember({ fileName, done }) {
  const entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
  await entry?.update({ "flags.foundry3d.imported": JSON.stringify(done) });
}

module.exports = { hasContent, content, placed, make, find, remember };
