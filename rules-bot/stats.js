// The GM's editor for the data of characters and creatures (client/sheet_edit.gd): shows and
// changes Foundry's own actors and items. Which fields matter, their names and choices come from
// the rules module's `fields` (systems/README.md, "Editing"); every other field the document has
// is shown after those. Nothing in this file knows a game system.

// Runs inside the bot's Foundry page. who: [{ actorId } or { sceneId, tokenId }]; all: true = their
// base actors ("all of its kind") instead of themselves. item: which item's fields are wanted.
// change: null, or { op: "set", item?, p, v, raw } | { op: "add", src, id } | { op: "new", name, type }
// | { op: "delete", item } | { op: "give", item, to }. Several in `who`: the change is made on each.
async function stats({ who, all, item: wanted, change, METRES = 1.5 }) {
  const TURN = "flags.foundry3d.turn.";
  const rules = globalThis.foundry3dRules || {};
  const get = foundry.utils.getProperty;
  const localize = (k) => { const t = k ? game.i18n.localize(k) : ""; return t && !/^[A-Z]\w*\.\S+$/.test(t) ? t : ""; };
  const typeLabel = (kind, type) => localize(CONFIG[kind]?.typeLabels?.[type]) || type;
  const itemTypes = () => (globalThis.Item?.TYPES || Object.keys(game.documentTypes?.Item || {})).filter((t) => t !== "base");
  const find = (r) => {
    const token = r.tokenId ? game.scenes.get(r.sceneId)?.tokens.get(r.tokenId) : null;
    const actor = r.tokenId ? token?.actor : game.actors.get(r.actorId);
    return actor ? { token, actor } : null;
  };
  const copies = (base) => game.scenes.contents.flatMap((s) => s.tokens.contents).filter((t) => t.actorId === base.id && !t.actorLink);

  const picked = who.map(find).filter(Boolean);
  if (!picked.length) throw new Error("That character is no longer in Foundry.");
  const bases = new Map(); // of the creatures: base actor id -> actor
  for (const { token } of picked) {
    const base = token && !token.actorLink ? game.actors.get(token.actorId) : null;
    if (base) bases.set(base.id, base);
  }
  if (all && !bases.size) throw new Error("There is no kind to change: its actor is gone from Foundry, or it is the only one.");
  const docs = all ? [...bases.values()].map((actor) => ({ token: null, actor })) : picked;

  // ---- Fields ----
  // Text with nothing but paragraphs is shown as plain text; anything else as the HTML it is.
  const plain = (html) => {
    const t = String(html).replace(/\r?\n/g, " ").replace(/<\/p>\s*<p[^>]*>/gi, "\n\n").replace(/<br\s*\/?>/gi, "\n").replace(/<\/?(p|div)[^>]*>/gi, "");
    if (/<[a-z!/]/i.test(t)) return null;
    const out = t.replace(/&nbsp;/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)));
    return /&(?!amp;)#?\w+;/.test(out) ? null : out.replace(/&amp;/g, "&").trim();
  };
  const esc = (t) => t.replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c]);
  const words = (p) => {
    const t = p.replace(/^system\./, "").replace(/([a-z])([A-Z])/g, "$1 $2").replace(/[._-]+/g, " ").toLowerCase();
    return t[0].toUpperCase() + t.slice(1);
  };
  const schemaOf = (doc) => { try { return doc.system?.schema?.getField ? (p) => doc.system.schema.getField(p.slice(7)) : null; } catch { return null; } };
  function fieldsOf(doc, source) {
    const out = [], known = new Set();
    const schema = schemaOf(doc);
    const add = (f) => {
      if (known.has(f.p)) return;
      known.add(f.p);
      const now = get(source, f.p) ?? get(doc.documentName ? game.model?.[doc.documentName]?.[doc.type] || {} : {}, f.p.replace(/^system\./, ""));
      let s = null;
      try { s = f.p.startsWith("system.") ? schema?.(f.p) : null; } catch { s = null; }
      const choices = f.c || (s?.choices && typeof s.choices === "object" ? Object.entries(s.choices).map(([k, v]) => [Array.isArray(s.choices) ? v : k, localize(v?.label ?? v) || String(v?.label ?? v)]) : null);
      const kind = f.k || (choices ? "choice" : typeof now === "number" || s instanceof (foundry.data?.fields?.NumberField || Array) ? "number" : typeof now === "boolean" ? "bool"
        : now && typeof now === "object" ? "json" : /<\w/.test(String(now ?? "")) || s instanceof (foundry.data?.fields?.HTMLField || Array) ? "html" : "text");
      const e = { p: f.p, l: f.l || localize(s?.label) || words(f.p), g: f.g || "", k: kind, h: f.h || localize(s?.hint) || "", v: now ?? null };
      if (f.quick) e.q = 1;
      if (choices && !choices.some(([v]) => String(v) === String(now ?? ""))) choices.unshift([now ?? "", String(now ?? "")]); // as it is
      if (choices) e.c = choices;
      if (kind === "json") e.v = JSON.stringify(now ?? null, null, 1);
      if (kind === "html") {
        const t = plain(now ?? "");
        e.v = t ?? String(now);
        if (t === null) { e.raw = 1; e.h = [e.h, "This text has formatting: you see its HTML."].filter(Boolean).join("\n"); }
      }
      out.push(e);
    };
    for (const f of rules.fields?.({ doc }) || []) {
      if (f.value !== undefined && get(source, f.path) === undefined) foundry.utils.setProperty(source, f.path, f.value);
      add({ p: f.path, l: f.label, g: f.group, k: f.kind, c: f.choices, h: f.hint, quick: f.quick });
    }
    // Money of somebody whose type has no place for it (core.js moneyAt).
    if (doc.documentName === "Actor") for (const m of foundry3dCore.loot(doc).money) {
      const p = foundry3dCore.moneyAt(doc, m.path);
      if (p !== m.path) add({ p, l: m.label, k: "number", h: "What it carries: it can be traded, and taken from its body." });
    }
    // The light it gives while it is held or worn (core.js lightSettings): what counts now, wherever that was set.
    const light = doc.documentName === "Item" ? foundry3dCore.lightSettings(doc) : null;
    if (light) {
      const at = (k) => "flags.foundry3d.light." + k;
      for (const k in light) foundry.utils.setProperty(source, at(k), light[k]);
      add({ p: at("on"), l: "Gives light", g: "Light", k: "bool", h: "Whoever holds or wears it lights up the place." });
      if (light.on) {
        add({ p: at("bright"), l: "Bright (m)", g: "Light", k: "number", h: "Bright light up to this far from whoever holds it." });
        add({ p: at("dim"), l: "Dim (m)", g: "Light", k: "number", h: "From there the light is dim, and gone this far from whoever holds it." });
        add({ p: at("color"), l: "Colour", g: "Light", k: "color", h: "The light's colour." });
      }
    }
    // What they have in a turn of a fight (turns.js), as text: "12", "+3", "x2".
    const T = globalThis.foundry3dTurns;
    if (T) {
      const item = doc.documentName === "Item";
      const how = "Such as 12, +3, -3, x2 or no limit. " + (item ? "" : "Empty = the usual.");
      if (!item && Number(source.flags?.foundry3d?.moveSquares) > 0 && !get(source, TURN + "move")) {
        foundry.utils.setProperty(source, TURN + "move", String(Math.round(source.flags.foundry3d.moveSquares * METRES * 100) / 100)); // from before
      }
      add({ p: TURN + "move", l: "Distance (m)", g: "Turn", k: "text", h: (item ? "What it changes about how far they walk in a turn of a fight. " : "How far they walk in a turn of a fight. ") + how });
      for (const s of new Map(["character", "creature"].flatMap((k) => T.usual(item ? null : doc, k).speeds.slice(1)).map((s) => [s.key, s])).values()) {
        add({ p: TURN + s.key, l: `${s.name || s.id} (m)`, g: "Turn", k: "text", h: `How far they get this way in a turn of a fight. ${how}` });
      }
      for (const c of T.usual(null, "character").counts) {
        add({ p: TURN + c.id, l: c.name, g: "Turn", k: "text", h: `${item ? "What it changes about how many they have" : "How many they have"} in a turn of a fight. ${c.hint || ""} ${how}` });
      }
      if (item) {
        add({ p: TURN + "on", l: "Changes a turn", g: "Turn", c: [["", "While they have it, or hold or wear it"], ["use", "When it is used, for whoever it is used on"]], h: "When the changes above count." });
        add({ p: TURN + "turns", l: "For how many turns", g: "Turn", k: "number", h: "Only for what works when it is used. Empty = one." });
      }
    }
    // Whatever else the game system keeps.
    const walk = (o, at) => {
      for (const [k, v] of Object.entries(o || {})) {
        if (v && typeof v === "object" && !Array.isArray(v) && Object.keys(v).length) walk(v, at + "." + k);
        else if (!known.has(at + "." + k) && ![...known].some((p) => p.startsWith(at + "." + k + "."))) add({ p: at + "." + k, g: "More" });
      }
    };
    walk(source.system, "system");
    walk(game.model?.[doc.documentName]?.[doc.type], "system");
    add({ p: "img", l: "Picture (path or address)", g: "More" });
    return out;
  }
  // The same field of several: `m` = not the same on all of them.
  function merged(lists) {
    const out = new Map();
    for (const list of lists) {
      for (const f of list) {
        const had = out.get(f.p);
        if (!had) out.set(f.p, f);
        else if (JSON.stringify(had.v) !== JSON.stringify(f.v)) had.m = 1;
      }
    }
    return [...out.values()];
  }

  // ---- Items: key -> item, for one actor ----
  // One actor: its item's id. Several: type, name and which one of that name.
  function itemsOf(actor) {
    const out = new Map();
    for (const i of actor.items.contents) {
      if (docs.length === 1) { out.set(i.id, i); continue; }
      const k = `${i.type}|${i.name.toLowerCase()}|`;
      let n = 1;
      while (out.has(k + n)) n++;
      out.set(k + n, i);
    }
    return out;
  }
  const keyOf = (actor, id) => [...itemsOf(actor)].find(([, i]) => i.id === id)?.[0] || "";

  // ---- Changes ----
  const asStored = (doc, p, v, raw) => {
    if (p === "name") return String(v).trim();
    const f = fieldsOf(doc, doc.toObject()).find((e) => e.p === p);
    if (!f) return undefined; // (this one has no such field)
    if (f.k === "number") {
      if (v === null || String(v).trim() === "") return null;
      const n = Number(v);
      if (!Number.isFinite(n)) throw new Error(`${f.l} is a number.`);
      return n;
    }
    if (f.k === "bool") return !!v;
    if (f.k === "color" && !/^[0-9a-f]{6}$/i.test(v)) throw new Error(`${f.l} is six digits or letters, such as ffa04a.`);
    if (f.k === "json") {
      try { return JSON.parse(v); } catch { throw new Error(`${f.l}: that isn't valid JSON.`); }
    }
    if (f.k === "choice") return (f.c.find(([c]) => String(c) === String(v)) || [v])[0];
    if (f.k === "html" && !raw) {
      const t = String(v).trim();
      return t ? t.split(/\n\s*\n/).map((s) => `<p>${esc(s).replace(/\n/g, "<br>")}</p>`).join("") : "";
    }
    return String(v);
  };
  // What the rules want changed along with it, such as only one weapon in the hand.
  async function along(actor, id, p, v) {
    const item = actor.items.get(id);
    for (const c of (item && rules.itemChanged?.({ actor, item, path: p, value: v })) || []) await actor.items.get(c.id)?.update(c.changes);
  }
  // A creature that was changed by hand keeps its own copy of that value: "all of its kind" changes that too.
  const ownItem = (t, id) => (t.delta?._source?.items || []).some((i) => i._id === id && !i._tombstone);
  async function setOn({ token, actor }, key, p, v, raw) {
    if (!key) {
      const to = asStored(actor, p, v, raw);
      if (to === undefined) return false;
      if (p === "name") {
        if (!to) throw new Error("Give a name.");
        if (token && !token.actorLink) { await token.update({ name: to }); return true; }
        const was = actor.name;
        await actor.update({ name: to });
        if (!all) for (const s of game.scenes) for (const t of s.tokens.contents) if (t.actorId === actor.id && t.actorLink && t.name === was) await t.update({ name: to });
        return true;
      }
      if (p.startsWith(TURN) && to && !globalThis.foundry3dTurns.parse(to)) throw new Error(`"${to}" can't be read. Write a number, +2, -2, x2 or: no limit.`);
      await actor.update({ [p]: to, ...(p === TURN + "move" ? { "flags.foundry3d.moveSquares": null } : {}) });
      if (all) for (const t of copies(actor)) if (get(t.delta?._source || {}, p) != null) await t.actor.update({ [p]: to });
      return true;
    }
    const item = itemsOf(actor).get(key);
    if (!item) return false;
    const to = asStored(item, p, v, raw);
    if (to === undefined) return false;
    if (p === "name" && !to) throw new Error("Give a name.");
    if (p.startsWith(TURN) && !/(on|turns)$/.test(p) && to && !globalThis.foundry3dTurns.parse(to)) throw new Error(`"${to}" can't be read. Write a number, +2, -2, x2 or: no limit.`);
    await item.update({ [p]: to });
    await along(actor, item.id, p, to);
    if (all) {
      for (const t of copies(actor)) {
        if (ownItem(t, item.id)) await t.actor.items.get(item.id)?.update({ [p]: to });
        await along(t.actor, item.id, p, to);
      }
    }
    return item.id;
  }
  async function make(actor, data) {
    const o = foundry.utils.deepClone(data);
    delete o._id;
    const [made] = await actor.createEmbeddedDocuments("Item", [o]);
    return made;
  }

  let open = wanted || "", note = "";
  if (change) {
    const { op } = change;
    if (op === "set") {
      if (!/^(name|img|system\..+|flags\.foundry3d\..+)$/.test(change.p)) throw new Error("There is no such field.");
      let first = null;
      for (const d of docs) {
        const r = await setOn(d, change.item, change.p, change.v, change.raw);
        if (r && first === null) first = [d.actor, r];
      }
      if (!first) throw new Error(change.item ? "That item is no longer there." : "There is no such field.");
      if (change.item && open === change.item) open = keyOf(first[0], first[1]); // renamed: it stays open
    } else if (op === "add" || op === "new") {
      let data;
      if (op === "add") {
        const doc = change.src === "world" ? game.items.get(change.id) : await game.packs.get(change.src)?.getDocument(change.id);
        if (!doc || doc.documentName !== "Item") throw new Error("That item is no longer in Foundry.");
        data = doc.toObject();
      } else {
        if (!itemTypes().includes(change.type)) throw new Error("Pick a type for the item.");
        if (!change.name) throw new Error("Give the item a name.");
        data = { name: change.name, type: change.type };
      }
      open = "";
      for (const { actor } of docs) {
        const made = await make(actor, data);
        open ||= (made && keyOf(actor, made.id)) || "";
      }
      note = `Added ${data.name}.`;
    } else if (op === "delete" || op === "give") {
      const had = docs.map(({ actor }) => ({ actor, item: itemsOf(actor).get(change.item) })).filter((h) => h.item);
      if (!had.length) throw new Error("That item is no longer there.");
      const name = had[0].item.name;
      const to = op === "give" ? find(change.to || {}) : null;
      if (op === "give" && !to) throw new Error("Whoever gets it is no longer in Foundry.");
      for (const { actor, item } of had) {
        const id = item.id;
        if (to) {
          if (to.actor === actor || to.actor.uuid === actor.uuid && actor.uuid) throw new Error(`${name} is theirs already.`);
          const o = item.toObject();
          // In nobody's hand yet: what can be ticked in the list (equipped) starts unticked.
          for (const f of fieldsOf(item, item.toObject())) if (f.q && f.k === "bool") foundry.utils.setProperty(o, f.p, false);
          await make(to.actor, o);
        }
        await item.delete();
        if (all) for (const t of copies(actor)) if (t.actor.items.has(id)) await t.actor.items.get(id).delete();
      }
      open = "";
      note = to ? `${to.token?.name || to.actor.name} now has ${name}.` : `Removed ${name}.`;
    } else throw new Error("Unknown change.");
  }

  // ---- What the editor shows ----
  const rows = new Map();
  for (const { actor } of docs) {
    for (const [key, i] of itemsOf(actor)) {
      const all = fieldsOf(i, i.toObject());
      const quick = all.filter((f) => f.q);
      const row = rows.get(key);
      if (!row) rows.set(key, { key, name: i.name, type: typeLabel("Item", i.type), n: 1, quick: [quick], full: key === open ? [all] : null });
      else {
        row.n++;
        row.quick.push(quick);
        row.full?.push(all);
      }
    }
  }
  const nameField = ({ token, actor }) => ({ p: "name", l: "Name", g: "", k: "text", h: "", v: token && !token.actorLink ? token.name : actor.name });
  const itemName = (row) => ({ p: "name", l: "Name", g: "", k: "text", h: "", v: row.name });
  const openRow = rows.get(open);
  return {
    all: !!all, count: docs.length,
    names: docs.slice(0, 4).map((d) => nameField(d).v),
    types: [...new Set(docs.map(({ actor }) => typeLabel("Actor", actor.type)))],
    picked: picked.slice(0, 4).map((d) => nameField(d).v), pickedCount: picked.length,
    kinds: [...bases.values()].map((b) => ({ name: b.name, placed: copies(b).length })),
    fields: merged(docs.map((d) => [nameField(d), ...fieldsOf(d.actor, d.actor.toObject())])),
    items: [...rows.values()].map((r) => ({ key: r.key, name: r.name, type: r.type, n: r.n, quick: merged(r.quick) }))
      .sort((a, b) => a.type.localeCompare(b.type) || a.name.localeCompare(b.name)),
    item: openRow ? { key: open, fields: [itemName(openRow), ...merged(openRow.full)] } : null,
    itemTypes: itemTypes().map((id) => ({ id, label: typeLabel("Item", id) })),
    note,
  };
}

// Godot reads at most 64 KB per message: texts too long for that are left out, the longest first.
// `cut` tells the screen, so nobody saves an empty text over one of them.
function fit(msg, max) {
  const size = () => Buffer.byteLength(JSON.stringify(msg));
  const texts = [...msg.fields, ...(msg.item?.fields || [])].filter((f) => typeof f.v === "string").sort((a, b) => b.v.length - a.v.length);
  for (const f of texts) {
    if (size() <= max) break;
    f.v = "";
    f.cut = 1;
  }
  return msg;
}

module.exports = { stats, fit };
