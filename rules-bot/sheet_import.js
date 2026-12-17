// Character sheet import from a PDF or a JSON file (roadmap step 11).
//
// A player picks a PDF in the client; it arrives here in pieces over the
// Foundry socket. We read it with PDF.js:
//   1. Fillable sheets: the form fields (name, hp_current, strength, ...).
//      Field names differ between sheets, so they are matched by meaning
//      (see FIELD_RULES), not by one exact layout.
//   2. Flat or scanned-then-typed sheets: the page text, searched for labels
//      such as "Strength +2" or "HP 6/8". Less reliable; marked as guessed.
// The result goes back to the player's review screen; nothing changes in
// Foundry until they press Apply (and Undo puts the character back).
//
// Only Mörk Borg is mapped for now. The extraction step is system-neutral, so
// D&D or Pathfinder mappings can be added beside mapMorkBorg later.

const path = require("path");

const MAX_PDF_BYTES = 4 * 1024 * 1024; // sent in 40 KB pieces, which every client sees
const ABILITIES = ["strength", "agility", "presence", "toughness"];

let pdfjs = null;
async function lib() {
  if (!pdfjs) pdfjs = await import("pdfjs-dist/legacy/build/pdf.mjs");
  return pdfjs;
}

// Reads every form field and the text of each page.
async function extract(buffer) {
  if (!buffer || buffer.length < 8 || buffer.subarray(0, 5).toString("latin1") !== "%PDF-") {
    throw new Error("That file isn't a PDF.");
  }
  if (buffer.length > MAX_PDF_BYTES) throw new Error("That PDF is too big (4 MB at most).");
  const pdf = await lib();
  let fontDir;
  try {
    fontDir = path.join(path.dirname(require.resolve("pdfjs-dist/package.json")), "standard_fonts") + path.sep;
  } catch {
    fontDir = undefined;
  }
  const task = pdf.getDocument({
    data: new Uint8Array(buffer),
    isEvalSupported: false,
    disableFontFace: true,
    standardFontDataUrl: fontDir,
    verbosity: 0,
  });
  const doc = await task.promise;
  const fields = {};
  const lines = [];
  const columns = [];
  try {
    for (let i = 1; i <= Math.min(doc.numPages, 10); i++) {
      const page = await doc.getPage(i);
      for (const a of await page.getAnnotations()) {
        if (a.subtype !== "Widget" || !a.fieldName) continue;
        let v;
        if (a.checkBox || a.radioButton) {
          v = a.fieldValue && a.fieldValue !== "Off" && (!a.exportValue || a.fieldValue === a.exportValue);
          if (a.radioButton && fields[a.fieldName]) continue; // keep the chosen one
        } else if (Array.isArray(a.fieldValue)) v = a.fieldValue.join(", ");
        else v = a.fieldValue == null ? "" : String(a.fieldValue);
        if (fields[a.fieldName] === undefined || (v && !fields[a.fieldName])) fields[a.fieldName] = v;
      }
      // Page text, grouped into rows by height. A wide gap splits a row into
      // cells, and cells are also sorted into the page's left and right column,
      // so two-column sheets read in order.
      const width = page.getViewport({ scale: 1 }).width || 600;
      const tc = await page.getTextContent();
      const rows = new Map();
      for (const it of tc.items) {
        if (!it.str || !it.str.trim()) continue;
        const y = Math.round(it.transform[5] / 3);
        if (!rows.has(y)) rows.set(y, []);
        rows.get(y).push({ x: it.transform[4], w: it.width || 0, s: it.str });
      }
      const left = [];
      const right = [];
      for (const y of [...rows.keys()].sort((a, b) => b - a)) {
        const items = rows.get(y).sort((a, b) => a.x - b.x);
        const cells = [];
        let cur = null;
        for (const it of items) {
          const gap = cur ? it.x - cur.end : 0;
          if (!cur || gap > 18) {
            cur = { x: it.x, end: it.x + it.w, s: it.s };
            cells.push(cur);
          } else {
            // Pieces of one word sit right against each other; words have a gap.
            cur.s += (gap > 1.2 && !/\s$/.test(cur.s) && !/^\s/.test(it.s) ? " " : "") + it.s;
            cur.end = it.x + it.w;
          }
        }
        const clean = (t) => t.replace(/\s+/g, " ").trim();
        lines.push(clean(cells.map((c) => c.s).join("  ")));
        const l = cells.filter((c) => c.x < width * 0.45).map((c) => c.s);
        const r = cells.filter((c) => c.x >= width * 0.45).map((c) => c.s);
        if (l.length) left.push(clean(l.join("  ")));
        if (r.length) right.push(clean(r.join("  ")));
      }
      columns.push(...left, "", ...right, "");
    }
  } finally {
    await task.destroy();
  }
  return { fields, lines: lines.slice(0, 2000), columns: columns.slice(0, 2000) };
}

// The same, in a worker thread with a time limit, so a slow or hostile PDF
// can't stall the bot for everyone.
function extractSafely(buffer, ms = 15000) {
  const { Worker } = require("worker_threads");
  return new Promise((resolve, reject) => {
    const code = `const { parentPort, workerData } = require("worker_threads");
require(${JSON.stringify(__filename)}).extract(Buffer.from(workerData))
  .then((r) => parentPort.postMessage({ r }), (e) => parentPort.postMessage({ e: String(e && e.message || e) }));`;
    const w = new Worker(code, { eval: true, workerData: buffer, resourceLimits: { maxOldGenerationSizeMb: 256 } });
    const timer = setTimeout(() => { w.terminate(); reject(new Error("Reading that PDF took too long.")); }, ms);
    w.once("message", (m) => { clearTimeout(timer); w.terminate(); m.e ? reject(new Error(m.e)) : resolve(m.r); });
    w.once("error", (e) => { clearTimeout(timer); reject(new Error("Could not read that PDF: " + e.message)); });
    w.once("exit", (c) => { clearTimeout(timer); if (c !== 0) reject(new Error("Could not read that PDF.")); });
  });
}

const norm = (s) => String(s || "").toLowerCase().replace(/[^a-z0-9]/g, "");
const toInt = (v) => {
  const m = /[+-]?\d+/.exec(String(v ?? "").replace(/[–−]/g, "-"));
  return m ? parseInt(m[0], 10) : null;
};

// Field name patterns (on lower-case letters and digits only), per sheet entry.
const FIELD_RULES = [
  ["name", /^(char(acter)?)?name\d?$|^charactername|^scvm$/],
  ["class", /^class(name)?\d?$/],
  ["hpMax", /(hp|hitpoints?|health)max|max(hp|hitpoints?)/],
  ["hp", /^(hp|hitpoints?|health)(current|now|cur)?\d?$|currenthp/],
  ["omens", /^omens?(current|now|cur)?\d?$/],
  ["powers", /^(powers?uses?|uses|powerusesperday)\d?$/],
  ["silver", /^(silver|money|coins|sp|wealth)\d?$/],
  ["strength", /^(str|strength)(score|mod|bonus)?\d?$/],
  ["agility", /^(agi|agl|agility)(score|mod|bonus)?\d?$/],
  ["presence", /^(pre|prs|presence)(score|mod|bonus)?\d?$/],
  ["toughness", /^(tou|tgh|toughness)(score|mod|bonus)?\d?$/],
  ["armor", /^armou?r(name)?\d?$/],
  ["description", /^(description|desc|background|notes?|traits?|bio)\d*$/],
];

// One equipment line of a flat sheet: silver, armour, a weapon, a scroll or
// plain gear. Swedish sheets write dice as "t6" and damage as "skada".
function sortEntry(text, out) {
  const t = text.trim();
  const silver = /^(\d{1,6})\s*(?:silver|silvermynt|s)\.?$/i.exec(t);
  if (silver) { if (out.silver === null) { out.silver = toInt(silver[1]); out.found.push("silver"); } return; }
  const armour = /^(.*?)\s*[-–−]\s*\d*[dt](\d+)\s*(?:damage|skada)?(?:\s*,?\s*(?:tier|nivå)\s*(\d))?/i.exec(t);
  if (armour && /armou?r|rustning|tier|nivå|mail|plate|leather|läder|brynja|harnesk/i.test(t)) {
    if (!out.armor) {
      out.armor = armour[1].trim().slice(0, 60) || t.slice(0, 60);
      out.armorTier = armour[3] ? Math.min(3, toInt(armour[3])) : ({ 2: 1, 4: 2, 6: 3 }[armour[2]] || 1);
    } else out.equipment.push(t.slice(0, 80));
    return;
  }
  const weapon = /^(.*?)\s*(\d*)[dt](\d+)\s*(?:damage|skada|dmg)\b/i.exec(t);
  if (weapon && weapon[1].trim()) { out.weapons.push(`${weapon[1].trim().slice(0, 50)} ${weapon[2] || "1"}d${weapon[3]}`); return; }
  if (/scroll|pergament/i.test(t)) { out.scrolls.push(t.slice(0, 80)); return; }
  out.equipment.push(t.slice(0, 80));
}

// Mörk Borg's sheet entries from the raw fields and text.
function mapMorkBorg({ fields, lines, columns }) {
  const out = {
    name: "", class: "", hp: null, hpMax: null, omens: null, powers: null, silver: null,
    abilities: { strength: null, agility: null, presence: null, toughness: null },
    armor: "", armorTier: 0, weapons: [], equipment: [], scrolls: [], miseries: 0, description: "",
    guessed: [], found: [], system: "morkborg", source: "",
  };
  const names = Object.keys(fields);
  let formHits = 0;
  const set = (key, value, guessed) => {
    if (value === null || value === undefined || value === "") return;
    if (ABILITIES.includes(key)) {
      if (out.abilities[key] !== null) return;
      out.abilities[key] = Math.max(-3, Math.min(6, value));
    } else {
      if (out[key] !== null && out[key] !== "" && out[key] !== 0) return;
      out[key] = value;
    }
    out.found.push(key);
    if (guessed) out.guessed.push(key);
  };

  // 1. Form fields.
  for (const n of names) {
    const v = fields[n];
    const k = norm(n);
    if (typeof v === "boolean") {
      if (!v) continue;
      if (/^misery\d*$/.test(k) || /^miseries\d*$/.test(k)) { out.miseries++; formHits++; }
      const t = /armou?r.*d([246])/.exec(k);
      if (t) { out.armorTier = Math.max(out.armorTier, { 2: 1, 4: 2, 6: 3 }[t[1]]); formHits++; }
      continue;
    }
    const text = String(v).trim();
    if (!text) continue;
    const short = text.replace(/\s+/g, " ").slice(0, 80);
    if (/^weapons?\d*$|^weapon(name)?\d*$/.test(k)) { out.weapons.push(short); formHits++; continue; }
    if (/^(equipment|item|items|gear|inventory|equip)\d*$/.test(k)) { (/scroll|pergament/i.test(short) ? out.scrolls : out.equipment).push(short); formHits++; continue; }
    if (/^(powers?|scrolls?|spells?)\d+$|^(unclean|sacred)scrolls?\d*$/.test(k)) { out.scrolls.push(short); formHits++; continue; }
    for (const [key, re] of FIELD_RULES) {
      if (!re.test(k)) continue;
      const numeric = !["name", "class", "armor", "description"].includes(key);
      set(key, numeric ? toInt(text) : text.slice(0, key === "description" ? 4000 : 80), false);
      formHits++;
      break;
    }
  }
  out.source = formHits ? "form" : "text";

  // 2. Page text for whatever the form didn't give. Labels are matched in
  // English and Swedish (Scvmbirther prints both).
  const all = lines.join("\n");
  const grab = (re) => re.exec(all);
  const L = "(?<![\\p{L}])";
  const R = "(?![\\p{L}])";
  const head = new RegExp(`${L}(?:name|namn)\\s+(.+?)\\s+(?:class|klass)\\s+(.+?)\\s+(?:hp|tp)\\s+(-?\\d{1,3})\\s*/\\s*(\\d{1,3})(?:\\s+(?:omens|järtecken)\\s+(\\d{1,2}))?`, "iu").exec(all);
  if (head) {
    set("name", head[1].trim().slice(0, 80), true);
    set("class", head[2].trim().slice(0, 80), true);
    set("hp", toInt(head[3]), true);
    set("hpMax", toInt(head[4]), true);
    if (head[5]) set("omens", toInt(head[5]), true);
  }
  const LABELS = {
    strength: "strength|styrka|str", agility: "agility|smidighet|agi", presence: "presence|närvaro|pre", toughness: "toughness|tålighet|tou",
  };
  for (const a of ABILITIES) {
    if (out.abilities[a] !== null) continue;
    const m = grab(new RegExp(`${L}(?:${LABELS[a]})${R}\\s*[:=]?\\s*([+\\-–−±]?\\s?\\d{1,2})(?!\\d)`, "iu"));
    if (m) set(a, toInt(m[1].replace(/\s/g, "")), true);
  }
  if (out.hp === null) {
    const m = grab(new RegExp(`${L}(?:hp|tp|hit\\s*points?)${R}\\s*[:=]?\\s*(\\d{1,3})\\s*(?:/|of|av)\\s*(\\d{1,3})`, "iu"));
    if (m) { set("hp", toInt(m[1]), true); set("hpMax", toInt(m[2]), true); }
    else { const n = grab(new RegExp(`${L}(?:hp|tp|hit\\s*points?)${R}\\s*[:=]?\\s*(\\d{1,3})(?!\\d)`, "iu")); if (n) set("hp", toInt(n[1]), true); }
  }
  if (out.omens === null) { const m = grab(new RegExp(`${L}(?:omens?|järtecken)${R}\\s*[:=]?\\s*(\\d{1,2})(?!\\d)`, "iu")); if (m) set("omens", toInt(m[1]), true); }
  if (!out.name) { const m = grab(/\b(?:name|namn)\b\s*[:=]\s*([^\n]{1,40})/i); if (m) set("name", m[1].trim(), true); }
  if (!out.class) { const m = grab(/\b(?:class|klass)\b\s*[:=]\s*([^\n]{1,40})/i); if (m) set("class", m[1].trim(), true); }

  // Sections of two-column sheets: equipment bullets, the description, and
  // the class's own rules.
  const cols = columns || [];
  const isHeader = (t) => /^(abilities|egenskaper|equipment|utrustning|gear|inventory|weapons?|vapen|armou?r|rustning|scrolls?|powers?)$/i.test(t);
  const eqAt = cols.findIndex((t) => /^(equipment|utrustning|gear|inventory)$/i.test(t));
  if (eqAt >= 0 && !formHits) {
    const entries = [];
    for (let i = eqAt + 1; i < cols.length; i++) {
      const t = cols[i];
      if (!t || isHeader(t)) break;
      if (/^[•·\-*]\s*/.test(t)) entries.push(t.replace(/^[•·\-*]\s*/, ""));
      else if (entries.length) entries[entries.length - 1] += " " + t;
      else entries.push(t);
    }
    for (const e of entries) sortEntry(e, out);
    if (entries.length) out.guessed.push("weapons", "equipment", "armor");
  }
  if (!out.description) {
    const youAt = cols.findIndex((t) => /^(you are|du är)\s+\S/i.test(t));
    if (youAt >= 0) {
      if (!out.name) set("name", cols[youAt].replace(/^(you are|du är)\s+/i, "").slice(0, 80), true);
      const text = [];
      for (let i = youAt + 1; i < cols.length && cols[i] && !isHeader(cols[i]); i++) text.push(cols[i]);
      // The other column's top: the class name, then its rules.
      const featAt = out.class ? cols.findIndex((t, i) => i > youAt && t.toLowerCase() === out.class.toLowerCase()) : -1;
      const feats = [];
      if (featAt >= 0) for (let i = featAt + 1; i < cols.length && cols[i] && !isHeader(cols[i]); i++) feats.push(cols[i]);
      let d = text.join(" ");
      if (feats.length) d += `\n\n${out.class}: ${feats.join(" ")}`;
      set("description", d.slice(0, 4000), true);
    }
  }
  if (out.silver === null) {
    const m = grab(/\bsilver\b\s*[:=]?\s*(\d{1,6})\b/i) || grab(/\b(\d{1,6})\s*(?:silver|silvermynt)\b/i);
    if (m) set("silver", toInt(m[1]), true);
  }

  // Armour tier from its name if no box was ticked.
  if (!out.armorTier && out.armor) {
    const a = out.armor.toLowerCase();
    out.armorTier = /heavy|plate|d6/.test(a) ? 3 : /medium|mail|scale|d4/.test(a) ? 2 : /light|leather|padded|d2|fur/.test(a) ? 1 : 1;
  }
  if (out.hpMax === null && out.hp !== null) out.hpMax = out.hp;
  out.weapons = out.weapons.slice(0, 10);
  out.equipment = out.equipment.slice(0, 40);
  out.scrolls = out.scrolls.slice(0, 10);
  out.miseries = Math.min(out.miseries, 7);
  // A hint for sheets of another game.
  const dnd = names.filter((n) => /^(dex|con|int|wis|cha)(mod)?\d*$/i.test(norm(n))).length;
  if (dnd >= 2 || /\b(dexterity|constitution|wisdom|charisma)\b/i.test(all)) out.system = "other";
  return out;
}

// ---------- Character files (JSON) ----------
// A Foundry actor export (right-click > Export Data) or an Alchemy RPG
// character export. Both become the same entries as a PDF; a Foundry export
// also keeps its exact items, which Apply copies over as they are.
const ITEM_TYPES = new Set(["weapon", "armor", "shield", "misc", "scroll", "class", "feat", "container", "ammo"]);
const MAX_JSON_BYTES = 2 * 1024 * 1024;

function blank(source) {
  return {
    name: "", class: "", hp: null, hpMax: null, omens: null, powers: null, silver: null,
    abilities: { strength: null, agility: null, presence: null, toughness: null },
    armor: "", armorTier: 0, weapons: [], equipment: [], scrolls: [], miseries: 0, description: "",
    guessed: [], found: [], system: "morkborg", source,
  };
}
const num = (v) => (Number.isFinite(Number(v)) && v !== null && v !== "" ? Math.round(Number(v)) : null);
const plain = (html) => String(html || "")
  .replace(/<\/(p|li|h\d|div)>|<br\s*\/?>/gi, "\n").replace(/<[^>]*>/g, "")
  .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&rsquo;|&lsquo;/g, "'").replace(/&quot;/g, '"')
  .replace(/[ \t]+/g, " ").replace(/\n\s*\n+/g, "\n\n").trim();
const DIE = /^\s*(\d{0,2})d(2|3|4|6|8|10|12|20)\s*$/i;
const die = (d) => { const m = DIE.exec(String(d || "")); return m ? `${m[1] || "1"}d${m[2]}` : ""; };
const clampNum = (v, lo, hi, dflt) => { const x = Number(v); return Number.isFinite(x) ? Math.max(lo, Math.min(hi, Math.round(x * 100) / 100)) : dflt; };

// Only these item fields are taken from a Foundry file, checked one by one;
// descriptions and pictures come from the compendium (or stay empty).
function safeItem(it) {
  const s = it.system && typeof it.system === "object" ? it.system : {};
  const sys = {
    quantity: clampNum(s.quantity, 0, 999, 1),
    equipped: !!s.equipped,
    carried: s.carried !== false,
    containerSpace: clampNum(s.containerSpace, 0, 100, 1),
    carryWeight: clampNum(s.carryWeight, 0, 100, 1),
  };
  if (it.type === "weapon") {
    sys.damageDie = die(s.damageDie) || "1d4";
    sys.weaponType = s.weaponType === "ranged" ? "ranged" : "melee";
    sys.critOn = clampNum(s.critOn, 1, 20, 20);
    sys.fumbleOn = clampNum(s.fumbleOn, 1, 20, 1);
    sys.usesAmmo = !!s.usesAmmo;
  } else if (it.type === "armor") {
    const max = clampNum(s.tier?.max, 0, 3, 1);
    sys.tier = { min: 0, max, value: clampNum(s.tier?.value, 0, max, max) };
    sys.damageReductionDie = ["d2", "d4", "d6"].includes(s.damageReductionDie) ? s.damageReductionDie : { 1: "d2", 2: "d4", 3: "d6" }[max] || "d2";
  } else if (it.type === "scroll") {
    sys.scrollType = s.scrollType === "sacred" ? "sacred" : "unclean";
  }
  const img = typeof it.img === "string" && /^(icons|systems\/morkborg)\/[\w\/.\- ]{1,200}\.(webp|png|jpg|svg)$/i.test(it.img) && !it.img.includes("..") ? it.img : undefined;
  return { name: String(it.name || "Item").replace(/[<>]/g, "").slice(0, 80), type: it.type, img, system: sys };
}

function mapJson(buffer) {
  if (!buffer || buffer.length > MAX_JSON_BYTES) throw new Error("That file is too big (2 MB at most).");
  let d;
  try {
    d = JSON.parse(buffer.toString("utf8").replace(/^﻿/, ""));
  } catch {
    throw new Error("That file isn't readable JSON.");
  }
  if (!d || typeof d !== "object") throw new Error("That file holds no character.");
  if (d.system && typeof d.system === "object" && Array.isArray(d.items)) return mapFoundry(d);
  if (Array.isArray(d.abilityScores) || Array.isArray(d.trackers)) return mapAlchemy(d);
  throw new Error("That JSON isn't a Foundry actor or Alchemy character export.");
}

function mapFoundry(d) {
  const out = blank("foundry");
  const s = d.system;
  out.name = String(d.name || "").slice(0, 80);
  for (const a of ABILITIES) out.abilities[a] = num(s.abilities?.[a]?.value);
  out.hp = num(s.hp?.value); out.hpMax = num(s.hp?.max);
  out.omens = num(s.omens?.value); out.powers = num(s.powerUses?.value);
  out.silver = num(s.silver); out.miseries = num(s.miseries?.value) || 0;
  out.description = plain(s.description).slice(0, 4000);
  const items = [];
  for (const it of d.items.slice(0, 120)) {
    if (!it || !ITEM_TYPES.has(it.type)) continue;
    const name = String(it.name || "").slice(0, 80);
    items.push(safeItem(it));
    const q = num(it.system?.quantity);
    const label = q > 1 ? `${name} x${q}` : name;
    if (it.type === "class") out.class = name;
    else if (it.type === "weapon") out.weapons.push(`${name} ${die(it.system?.damageDie) || "1d4"}`);
    else if (it.type === "armor" && !out.armor) { out.armor = name; out.armorTier = num(it.system?.tier?.value) ?? num(it.system?.tier?.max) ?? 1; }
    else if (it.type === "scroll") out.scrolls.push(name);
    else if (it.type === "feat") out.equipment.push(`(feat) ${name}`);
    else out.equipment.push(label);
  }
  if (d.type && d.type !== "character") out.system = "other";
  out.items = items;
  out.found = ["name", "class", "hp", "hpMax", "omens", "powers", "silver", ...ABILITIES, "description"];
  return out;
}

function mapAlchemy(d) {
  const out = blank("alchemy");
  out.name = String(d.name || "").slice(0, 80);
  for (const a of d.abilityScores || []) {
    const k = String(a?.name || "").toLowerCase();
    if (ABILITIES.includes(k)) out.abilities[k] = num(a.value);
  }
  for (const t of d.trackers || []) {
    const k = String(t?.name || "").toLowerCase();
    if (k === "hp" || t?.category === "health") { out.hp = num(t.value); out.hpMax = num(t.max); }
    else if (k.startsWith("omen")) out.omens = num(t.value);
    else if (k.startsWith("power")) out.powers = num(t.value);
  }
  out.silver = num(d.silver);
  out.class = String(d.classes?.[0]?.class || "").slice(0, 80);
  const text = [];
  for (const block of d.textBlocks || []) {
    for (const b of block?.textBlocks || []) {
      if (b?.body) text.push(b.title ? `${b.title}: ${plain(b.body)}` : plain(b.body));
    }
  }
  if (d.classes?.[0]?.description) text.push(`${out.class}: ${plain(d.classes[0].description)}`);
  out.description = text.join("\n\n").slice(0, 4000);
  // Equipped armour first, so the worn one wins.
  const list = (d.itemsWithActions || []).map((x) => x?.item ? x : null).filter(Boolean)
    .sort((a, b) => (b.item.isEquipped ? 1 : 0) - (a.item.isEquipped ? 1 : 0));
  for (const x of list.slice(0, 80)) {
    const it = x.item;
    const name = String(it.name || "").slice(0, 60);
    const type = String(it.type || "").toLowerCase();
    const dmg = die(x.actions?.[0]?.steps?.[0]?.attack?.damageRolls?.[0]?.dice);
    const q = num(it.quantity);
    if (/weapon/.test(type)) out.weapons.push(`${name} ${dmg || "1d4"}`);
    else if (/armou?r/.test(type) && !/shield/i.test(name)) {
      const tier = /tier\s*(\d)/i.exec(String(it.description || ""));
      if (!out.armor) { out.armor = name; out.armorTier = tier ? Math.min(3, +tier[1]) : ({ "1d2": 1, "1d4": 2, "1d6": 3 }[dmg] || 1); }
      else out.equipment.push(name);
    } else if (/scroll/i.test(type) || /scroll/i.test(name)) out.scrolls.push(name);
    else out.equipment.push(q > 1 ? `${name} x${q}` : name);
  }
  if (d.systemKey && d.systemKey !== "mb") out.system = "other";
  out.found = ["name", "class", "hp", "hpMax", "omens", "silver", ...ABILITIES, "description"];
  return out;
}

// What the player sends back from the review screen, made safe to write.
function cleanImport(d) {
  if (!d || typeof d !== "object") throw new Error("Nothing to import.");
  const n = (v, lo, hi) => { if (v === null || v === undefined || v === "") return null; const x = Math.round(Number(v)); return Number.isFinite(x) ? Math.max(lo, Math.min(hi, x)) : null; };
  const t = (v, max) => String(v ?? "").replace(/[\u0000-\u001f]/g, " ").trim().slice(0, max);
  const para = (v, max) => String(v ?? "").replace(/\r/g, "").replace(/[\u0000-\u0009\u000b-\u001f]/g, " ").trim().slice(0, max);
  const list = (v, max, len) => (Array.isArray(v) ? v : []).map((x) => t(x, len)).filter(Boolean).slice(0, max);
  const ab = d.abilities && typeof d.abilities === "object" ? d.abilities : {};
  return {
    class: t(d.class, 60),
    hp: n(d.hp, -99, 999), hpMax: n(d.hpMax, 1, 999),
    omens: n(d.omens, 0, 99), powers: n(d.powers, 0, 99), silver: n(d.silver, 0, 999999),
    abilities: Object.fromEntries(ABILITIES.map((a) => [a, n(ab[a], -3, 6)])),
    armor: t(d.armor, 60), armorTier: n(d.armorTier, 0, 3) ?? 0,
    weapons: list(d.weapons, 10, 60), equipment: list(d.equipment, 40, 80), scrolls: list(d.scrolls, 10, 80),
    miseries: n(d.miseries, 0, 7),
    description: para(d.description, 4000),
    replaceItems: d.replaceItems !== false,
  };
}

module.exports = { extract, extractSafely, mapMorkBorg, mapJson, cleanImport, MAX_PDF_BYTES, MAX_JSON_BYTES };
