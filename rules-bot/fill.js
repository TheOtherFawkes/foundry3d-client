// Fights, treasure and shops drawn from what the world has: its creatures and items, its compendiums and
// its roll tables (the GM's window "Fill the scene", client/dm_fill.gd). Nothing is placed here: a
// suggestion is a list the GM changes as they like, and bot.js puts up what is left of it.
//
// How strong somebody is, what a thing costs and what counts as a hard fight comes from the rules
// module (`strength`, `price`, `budget`, data/encounters.json; systems/README.md, "Fights, treasure and shops").
// Without them: hit points, the item's own price, and LEVELS. Nothing in this file knows a game system.
//
// The budget and its difficulties are how the encounter builders of Foundry do it (Encounter Builder,
// Encounter Builder 2024: both MIT); a shop with prices as a share of the item's own, and stock that never
// runs out, is Item Piles' (MIT); tables that fill them are Better Rolltables' (MIT). No code was taken: they
// are windows of Foundry for one game system, or need Item Piles in the world.

// fight, treasure: times the strength of the party.
const LEVELS = [
  { id: "easy", name: "Easy", fight: 0.5, treasure: 1 }, { id: "normal", name: "Normal", fight: 0.75, treasure: 2 },
  { id: "hard", name: "Hard", fight: 1, treasure: 3 }, { id: "deadly", name: "Deadly", fight: 1.5, treasure: 5 },
];

// ---------- In Foundry's page ----------

function install(levels) {
  const get = foundry.utils.getProperty;
  const rulesOf = () => globalThis.foundry3dRules || {};
  const round = (n) => Math.round(n * 100) / 100;
  const strengthOf = (actor) => {
    let n;
    try {
      n = rulesOf().strength?.({ actor });
    } catch (e) {
      console.warn(`foundry3d: how strong ${actor.name} is could not be worked out: ${e.message}`);
    }
    n = Number(n ?? foundry3dCore.hp(actor).max);
    return n > 0 ? round(n) : 0;
  };
  const priceOf = (item) => {
    const own = item.system?.price;
    const n = Number(rulesOf().price ? rulesOf().price({ item }) ?? NaN : typeof own === "object" ? own?.value ?? NaN : own ?? NaN);
    return n >= 0 ? round(n) : null; // null: nobody has said
  };
  // Where the players' characters keep their money: { path, label }, or null (the module's rule "loot").
  const moneyOf = () => {
    for (const a of game.actors) {
      if (!a.hasPlayerOwner && !game.users.some((u) => u.character?.id === a.id)) continue;
      const m = rulesOf().loot?.({ actor: a })?.money?.[0];
      if (m && get(a, m.path) !== undefined) return { path: m.path, label: m.label };
    }
    return null;
  };
  const isDraft = (d) => d.getFlag?.("foundry3d", "draft");
  const creatures = foundry3dCore.system.creatureTypes;
  const fights = (a) => (creatures ? creatures.includes(a.type) : !a.hasPlayerOwner) && foundry3dCore.hp(a).max > 0 && !isDraft(a);
  const isThing = (i) => {
    // (as on a body: what isn't a thing, such as a class or a spell, has no quantity, weight or price)
    const types = foundry3dCore.system.itemTypes;
    return types ? types.includes(i.type) : ["quantity", "weight", "price"].some((k) => i.system?.[k] !== undefined);
  };
  // Shopkeepers and other friendly or neutral people made in the game: only from a folder the GM ticks, not from "all".
  const isFolk = (a) => a.documentName === "Actor" && !!a.getFlag("foundry3d", "npc") && a.prototypeToken?.disposition !== CONST.TOKEN_DISPOSITIONS.HOSTILE;
  const entry = (src, d) => (d.documentName === "Actor" ? { ref: { src, id: d.id }, name: d.name, type: d.type, strength: strengthOf(d), ...(src === "world" && d.getFlag("foundry3d", "enemyType") ? { kind: d.getFlag("foundry3d", "enemyType") } : {}) }
    : { ref: { src, id: d.id }, name: d.name, type: d.type, price: priceOf(d) });

  // Everything there is to draw from: [{ id, of: "Actor" | "Item" | "", kind, name }]; of "" = a table that can hold both.
  const sources = async () => {
    const out = [];
    for (const of of ["Actor", "Item"]) {
      const all = [...(of === "Actor" ? game.actors : game.items)].filter((d) => (of === "Actor" ? fights(d) : isThing(d) && !isDraft(d)));
      if (all.length) out.push({ id: "world:" + of, of, kind: "world", name: of === "Actor" ? "All creatures of this world (no friendly NPCs)" : "All items of this world" });
      for (const f of game.folders.filter((x) => x.type === of)) if (all.some((d) => within(d.folder, f))) out.push({ id: "folder:" + f.id, of, kind: "folder", name: f.name });
    }
    for (const p of game.packs) {
      const name = String(p.title || p.metadata?.label || p.collection);
      if (p.documentName === "Actor" || p.documentName === "Item") out.push({ id: "pack:" + p.collection, of: p.documentName, kind: "compendium", name });
      if (p.documentName === "RollTable") for (const e of await p.getIndex()) out.push({ id: `table:Compendium.${p.collection}.RollTable.${e._id}`, of: "", kind: "table", name: `${e.name} (${name})` });
    }
    for (const t of game.tables || []) {
      const kinds = new Set([...(t.results || [])].map((r) => /\bActor\b/.test(linkOf(r)) ? "Actor" : /\bItem\b/.test(linkOf(r)) ? "Item" : ""));
      out.push({ id: "table:" + t.uuid, of: kinds.size === 1 ? [...kinds][0] : "", kind: "table", name: t.name });
    }
    return out;
  };
  const within = (folder, f) => {
    for (let x = folder; x; x = x.folder) if (x.id === f.id) return true;
    return false;
  };
  // What a result of a table points at (Foundry 13 and later, and 12), else "".
  const linkOf = (r) => String(r.documentUuid || (r.documentCollection && r.documentId ? (r.documentCollection.includes(".") ? `Compendium.${r.documentCollection}.${r.documentId}` : `${r.documentCollection}.${r.documentId}`) : "")
    || /@UUID\[([^\]]+)\]/.exec(textOf(r))?.[1] || "");
  const textOf = (r) => String(r.description || r.text || r.name || "");

  // A compendium's documents are read once: they hardly ever change, and a big one takes a while.
  const packs = new Map();
  const poolOf = async (id, of) => {
    const at = id.indexOf(":"), kind = id.slice(0, at), key = id.slice(at + 1);
    const good = (d) => (of === "Actor" ? fights(d) : isThing(d) && !isDraft(d));
    if (kind === "world" || kind === "folder") {
      const f = kind === "folder" ? game.folders.get(key) : null;
      return [...(of === "Actor" ? game.actors : game.items)].filter((d) => good(d) && (f ? within(d.folder, f) : !isFolk(d))).map((d) => entry("world", d));
    }
    if (kind !== "pack") return [];
    const p = game.packs.get(key);
    if (!p) throw new Error("One of the compendiums is gone.");
    const size = [...(await p.getIndex())].length;
    if (packs.get(key)?.size !== size) packs.set(key, { size, list: (await p.getDocuments()).filter(good).map((d) => entry(key, d)) });
    return packs.get(key).list;
  };

  const fromLink = async (link, of) => {
    const d = link ? await fromUuid(link).catch(() => null) : null;
    return d?.documentName === of ? entry(d.pack || "world", d) : null;
  };
  // One roll on a table, without a chat line and without marking anything as drawn: [entry with n], or a sum of money.
  const rollTable = async (id, of) => {
    const table = await fromUuid(id);
    if (table?.documentName !== "RollTable") throw new Error("One of the roll tables is gone.");
    const out = [];
    for (const r of (await table.roll()).results || []) {
      const plain = textOf(r).replace(/@UUID\[[^\]]*\]\{([^}]*)\}/g, "$1").replace(/\[\[\/?\w*\s*([^\]]*?)\]\](\{[^}]*\})?/g, "$1").replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").trim();
      // "2d4 wolves", "3 x Torch", "d6 x 10 silver"
      // but not "10-foot pole", "50 feet of rope", or what is called like that.
      const own = /^\d/.test(plain) ? await byName(plain.toLowerCase(), of) : null;
      const m = own ? null : /^(\d*d\d+(?:\s*[+-]\s*\d+)?|\d+)(?![\d_a-wyz-]|x[a-z]|\s*(?:feet|foot|ft|met(?:er|re)s?|yards?|miles?|pounds?|lbs?|kg|days?|hours?|minutes?)\b)(?:\s*[x×*]\s*(\d+))?\s*(?:x\s+)?(.*)$/i.exec(plain);
      const many = async () => {
        if (!m) return 1;
        const dice = new Roll(/^\d+$/.test(m[1]) ? m[1] : m[1].replace(/\s/g, ""));
        await dice.evaluate({ allowInteractive: false });
        return Math.max(1, Math.round(dice.total * (Number(m[2]) || 1)));
      };
      const name = (m ? m[3] : plain).trim();
      const linked = await fromLink(linkOf(r), of);
      if (linked) {
        out.push({ ...linked, n: m ? await many() : 1 });
        continue;
      }
      if (!name) continue;
      const low = name.toLowerCase().replace(/[.,;:]+$/, "");
      const money = of === "Item" ? moneyOf() : null;
      if (money && m && (low.startsWith(money.label.toLowerCase()) || low === "coins" || low === money.path.split(".").pop().toLowerCase())) {
        out.push({ money: true, name: money.label, n: await many() });
        continue;
      }
      const hit = own || await byName(low, of);
      if (hit) out.push({ ...hit, n: await many() });
      else if (of === "Item" && !linkOf(r)) out.push({ name: (m ? m[3] : plain).slice(0, 200), type: "", price: null, n: await many() }); // only words: made when it is placed
    }
    return out;
  };
  // By its name, also in the plural: the world's own first, then the compendiums'.
  const byName = async (low, of) => {
    const names = [low, low.replace(/ves$/, "f"), low.replace(/s$/, ""), low.replace(/es$/, "")];
    const is = (d) => names.includes(String(d.name).toLowerCase());
    const own = [...(of === "Actor" ? game.actors : game.items)].find((d) => is(d) && (of === "Item" || fights(d)));
    if (own) return entry("world", own);
    for (const p of game.packs) {
      if (p.documentName !== of) continue;
      const e = [...(await p.getIndex())].find(is);
      const d = e && (await p.getDocument(e._id));
      if (d && (of === "Item" || fights(d))) return entry(p.collection, d);
    }
    return null;
  };

  // ids: the sources; what is drawn from: { pool: [entry], rolls: [[entry, ..] for each roll of a table] }.
  const draw = async ({ ids, of, rolls }) => {
    const out = { pool: [], rolls: [] };
    const seen = new Set(), tables = ids.filter((i) => i.startsWith("table:")).map((i) => i.slice(6));
    for (const id of ids) {
      if (id.startsWith("table:")) continue;
      for (const e of await poolOf(id, of)) {
        const key = e.ref.src + " " + e.ref.id;
        if (!seen.has(key)) out.pool.push(e);
        seen.add(key);
      }
    }
    for (let i = 0; tables.length && i < rolls; i++) out.rolls.push(await rollTable(tables[Math.floor(Math.random() * tables.length)], of));
    return out;
  };

  // The party and what it can take on: actors = the characters in the scene.
  const info = async ({ actorIds }) => {
    const actors = actorIds.map((id) => game.actors.get(id)).filter(Boolean);
    const party = actors.map((a) => ({ name: a.name, strength: strengthOf(a) }));
    const all = party.reduce((n, p) => n + p.strength, 0);
    return {
      party, strength: round(all), money: moneyOf(), sources: await sources(),
      levels: levels.map((l) => ({ id: l.id, name: l.name, ...Object.fromEntries(["fight", "treasure"].map((what) => [what, Math.round(rulesOf().budget?.({ actors, level: l.id, what }) ?? all * l[what])])) })),
    };
  };
  // One thing or creature the GM picked by hand.
  const one = async ({ ref, of }) => {
    const d = ref.src === "world" ? (of === "Actor" ? game.actors : game.items).get(ref.id) : await game.packs.get(ref.src)?.getDocument(ref.id);
    if (!d) throw new Error("That is no longer in Foundry.");
    return { ...entry(ref.src, d), n: 1 };
  };

  // ---------- Shops ----------
  // A creature with the token flag foundry3d.shop = { open, sell, buy, endless } sells what it carries. sell: what it
  // asks, times the usual price; buy: what it pays. An item of its own may have a price of its own (flag foundry3d.price).
  const shopOf = (tk) => {
    try {
      return JSON.parse(tk.flags?.foundry3d?.shop || "null");
    } catch {
      return null;
    }
  };
  const goods = (actor) => {
    const r = rulesOf().loot?.({ actor });
    return r ? (r.items || []).map((e) => ({ ...e, item: actor.items.get(e.id) })).filter((e) => e.item)
      : [...actor.items].filter(isThing).map((i) => ({ id: i.id, stack: true, item: i }));
  };
  // Without what only the GM is to read (Foundry's secret blocks).
  const strip = (html) => String(html || "").replace(/<section\b[^>]*\bclass="(?![^"]*\brevealed\b)[^"]*\bsecret\b[^"]*"[^>]*>[\s\S]*?<\/section>/gi, " ").replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").trim();
  const label = (type) => {
    const t = game.i18n.localize(CONFIG.Item?.typeLabels?.[type] || "");
    return t && !/^[A-Z]\w*\.\S+$/.test(t) ? t : String(type).replace(/^./, (c) => c.toUpperCase());
  };
  const line = (e, price) => ({ id: e.item.id, name: e.item.name, type: label(e.item.type), price, stack: !!e.stack,
    n: typeof e.item.system?.quantity === "number" ? e.item.system.quantity : 1, text: strip(e.item.system?.description?.value ?? e.item.system?.description) });
  const token = (sceneId, id) => {
    const tk = game.scenes.get(sceneId)?.tokens.get(id);
    if (!tk?.actor || !tk.flags?.foundry3d?.enemy) throw new Error("They are gone.");
    return tk;
  };
  const actorOf = (ref) => (ref.tokenId ? game.scenes.get(ref.sceneId)?.tokens.get(ref.tokenId)?.actor : game.actors.get(ref.actorId));
  const asked = (shop, item) => {
    const own = item.flags?.foundry3d?.price, p = own ?? priceOf(item);
    return p === null || p === undefined ? null : own !== undefined && own !== null ? Number(own) : Math.ceil(p * shop.sell);
  };
  // What a customer sees. customer: as in trade.js, { actorId } or { sceneId, tokenId }.
  const shop = async ({ sceneId, id, customer }) => {
    const tk = token(sceneId, id), s = shopOf(tk);
    if (!s?.open || foundry3dCore.isDead(tk.actor)) throw new Error(`${tk.name} isn't selling anything.`);
    const me = actorOf(customer), money = moneyOf();
    if (!me) throw new Error("Character not found in Foundry.");
    if (!money || get(me, money.path) === undefined) throw new Error("This game system's rules module doesn't say where characters keep their money, so nothing can be bought.");
    const sort = (a, b) => a.type.localeCompare(b.type) || a.name.localeCompare(b.name);
    return {
      name: tk.name, endless: !!s.endless, money: { ...money, n: Number(get(me, money.path)) || 0 },
      wares: goods(tk.actor).map((e) => line(e, asked(s, e.item))).filter((l) => l.price !== null).sort(sort),
      mine: s.buy > 0 ? goods(me).map((e) => line(e, priceOf(e.item) === null ? null : Math.floor(priceOf(e.item) * s.buy))).filter((l) => l.price !== null).sort(sort) : [],
    };
  };
  // Buys (or, with sell, sells) n of an item, for the price they were shown. Moves it as a trade does (trade.js), all or nothing.
  const deal = async ({ sceneId, id, customer, item, n, price, sell }) => {
    const now = await shop({ sceneId, id, customer });
    const l = (sell ? now.mine : now.wares).find((e) => e.id === item);
    const more = !sell && now.endless && l?.stack;
    if (!l || !(n > 0) || (n > l.n && !more) || (n !== l.n && !((l.stack || (n === 1 && Number.isInteger(l.n))) && Number.isInteger(n)))) throw new Error(sell ? "You no longer have that." : "That is sold out.");
    if (l.price !== price) throw new Error("The price has changed: look again.");
    const cost = l.price * n;
    if (!sell && cost > now.money.n) throw new Error(`You need ${cost} ${now.money.label}, and have ${now.money.n}.`);
    const purse = { items: [], money: cost > 0 ? [[now.money.path, cost]] : [] }, thing = { items: [[item, n]], money: [] };
    const sides = [{ ref: customer, name: actorOf(customer).name, gives: sell ? thing : purse },
      { ref: { sceneId, tokenId: id }, name: now.name, bank: true, endless: now.endless, gives: sell ? purse : thing }];
    const result = await globalThis.f3dTrade.move({ sides, quiet: true });
    const text = `${sell ? "Sold" : "Bought"} ${n !== 1 ? n + " x " : ""}${l.name} for ${cost} ${now.money.label}.`;
    const esc = (t) => String(t).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
    await ChatMessage.create({ speaker: ChatMessage.getSpeaker({ actor: actorOf(customer) }), content: `<p>${esc(text)}</p>` }).catch(() => {}); // (it is theirs all the same)
    return { sides, result, text };
  };
  // For the GM: the shop as it is, with everything it carries, also what has no price.
  const seen = new Map();  // token id -> Map(item id -> the item), as the GM's window last got it: to bring back what sold out
  const saves = new Map(); // token id -> { save, rows: Map(row -> { id, n, made: ids }) }: what the GM's last save did
  const shopFor = async ({ sceneId, id }) => {
    const tk = token(sceneId, id);
    seen.set(id, new Map(goods(tk.actor).map((e) => [e.item.id, e.item.toObject()])));
    return { name: tk.name, shop: shopOf(tk) || { open: true, sell: 1, buy: 0.5, endless: false },
      stock: goods(tk.actor).map((e) => ({ ...line(e, e.item.flags?.foundry3d?.price ?? null), id: e.item.id, usual: priceOf(e.item), text: "" })) };
  };

  // An item as it goes to somebody: { ref } or only a name.
  const itemData = async ({ ref, name }) => {
    const d = !ref ? null : ref.src === "world" ? game.items.get(ref.id) : await game.packs.get(ref.src)?.getDocument(ref.id);
    if (ref && !d) throw new Error(`${name || "An item"} is no longer in Foundry.`);
    if (d) {
      const o = d.toObject();
      delete o._id;
      delete o.folder;
      return o;
    }
    const types = (globalThis.Item?.TYPES || Object.keys(game.documentTypes?.Item || {})).filter((t) => t !== "base");
    const plain = [foundry3dCore.system.plainItem, "item", "loot", "equipment", "gear"].find((t) => types.includes(t)) || types[0];
    return { name, type: plain, system: {} };
  };
  // What a creature carries: items [{ id (one it has) or ref or name, n, price, was }], money [[path, n]]. gone: ids of what
  // the GM took out. was = how many the GM saw: only what they changed counts, so what customers bought and sold meanwhile
  // stays bought and sold. save = the same for every try of one save (its answer may be late or lost), k = the row in it:
  // what an earlier try did isn't done again. Returns the money it has no place for.
  const stock = async ({ sceneId, id, items = [], money = [], shop: s, gone: out = [], save }) => {
    const tk = token(sceneId, id), actor = tk.actor;
    const have = goods(actor).map((e) => e.item);
    const make = [], change = [], did = [];
    let past = save ? saves.get(id) : null;
    if (save && past?.save !== save) saves.set(id, past = { save, rows: new Map() });
    // (a row an earlier try made, and the GM took out since)
    const undone = past ? [...past.rows].filter(([k, r]) => r.made && !items.some((l) => l.k === k)).flatMap(([, r]) => r.made) : [];
    for (const row of items) {
      const before = row.k ? past?.rows.get(row.k) : null;
      const l = before ? { ...row, id: before.id, was: before.n } : row;
      const old = l.id && have.find((i) => i.id === l.id);
      const set = { ...(l.price !== undefined ? { "flags.foundry3d.price": l.price } : {}) };
      if (old) {
        const now = old.system?.quantity, was = l.was ?? l.n;
        const n = l.n > was ? now + l.n - was : l.n < was ? Math.min(now, l.n) : now;
        change.push({ _id: old.id, ...set, ...(typeof now === "number" ? { "system.quantity": n } : {}) });
        did.push([l.k, { id: old.id, n: l.n, made: before?.made }]);
        continue;
      }
      // Sold out meanwhile: only what the GM put there on top comes.
      const more = l.id ? l.n - (l.was ?? l.n) : l.n;
      if (more <= 0) continue;
      const last = l.id && seen.get(id)?.get(l.id);
      const o = last ? foundry.utils.deepClone(last) : await itemData(l);
      const counts = typeof o.system?.quantity === "number";
      if (counts) o.system.quantity = more;
      if (l.price !== undefined && (l.price !== null || last)) o.flags = { ...o.flags, foundry3d: { ...o.flags?.foundry3d, price: l.price } };
      for (let i = 0; i < (counts ? 1 : more); i++) make.push({ ...foundry.utils.deepClone(o), _id: foundry.utils.randomID() });
      const made = make.slice(counts ? -1 : -more).map((i) => i._id);
      did.push([l.k, { id: made[0], n: l.n, made }]);
    }
    const gone = have.filter((i) => out.includes(i.id) || undone.includes(i.id)).map((i) => i.id);
    if (make.length) await actor.createEmbeddedDocuments("Item", make, { keepId: true });
    if (past) for (const [k, r] of did) if (r.made) past.rows.set(k, r);
    if (change.length) await actor.updateEmbeddedDocuments("Item", change);
    if (past) for (const [k, r] of did) past.rows.set(k, r);
    if (gone.length) await actor.deleteEmbeddedDocuments("Item", gone);
    const left = [];
    for (const [path, n] of money) {
      if (get(actor, path) === undefined) left.push([path, n]);
      else await actor.update({ [path]: (Number(get(actor, path)) || 0) + n });
    }
    if (s) await tk.update({ "flags.foundry3d.shop": JSON.stringify(s) });
    return left;
  };
  // Only words from a table: a plain item of that name in the world (folder "3D Items"), once.
  const named = async ({ name }) => {
    const own = game.items.find((i) => i.name.toLowerCase() === name.toLowerCase());
    if (own) return { src: "world", id: own.id };
    let folder = game.folders.find((f) => f.type === "Item" && f.name === "3D Items");
    if (!folder) folder = await Folder.create({ name: "3D Items", type: "Item" });
    const item = await Item.create({ ...(await itemData({ name })), folder: folder.id });
    return { src: "world", id: item.id };
  };
  const pay = async ({ actorId, path, n }) => {
    const actor = game.actors.get(actorId);
    if (!actor || get(actor, path) === undefined) throw new Error("This character has no place for money.");
    await actor.update({ [path]: (Number(get(actor, path)) || 0) + n });
    return true;
  };
  globalThis.f3dFill = { info, draw, one, shop, deal, shopFor, stock, named, pay };
}

const run = ({ what, arg }) => globalThis.f3dFill[what](arg);

// ---------- In the bot ----------

const pick = (list) => list[Math.floor(Math.random() * list.length)];
// The same thing twice is one line with a higher count.
function together(list) {
  const out = [];
  for (const e of list) {
    const same = out.find((o) => (e.money ? o.money : e.ref ? o.ref && o.ref.src === e.ref.src && o.ref.id === e.ref.id : !o.ref && !o.money && o.name === e.name));
    if (same) same.n += e.n || 1;
    else out.push({ ...e, n: e.n || 1 });
  }
  return out;
}

// Creatures worth about budget together. count 0 = as many as fit, usually no more than two for each of the
// party (size). A few kinds rather than one of each, as groups are. rolls: what the ticked tables gave.
function fight({ pool, rolls, budget, count, size }) {
  const list = [];
  let left = budget;
  let known = pool.filter((e) => e.strength > 0);
  const able = known.filter((e) => e.strength <= budget * 1.05); // (never only a few that are far too strong)
  if (able.length) known = able;
  if (rolls.length) {
    // A table says how many come. Each further roll only while there is room.
    for (const roll of rolls) {
      for (const e of roll) {
        const fit = e.strength > 0 ? Math.max(list.length ? 0 : 1, Math.floor((left * 1.1) / e.strength)) : e.n;
        const n = count ? Math.min(e.n, count - list.length) : Math.min(e.n, fit);
        for (let i = 0; i < n; i++) list.push(e);
        left -= n * e.strength;
      }
      if (count ? list.length >= count : left < budget * 0.15) break;
    }
  }
  if (known.length && (count ? list.length < count : left >= budget * 0.15)) {
    const want = count ? count - list.length : 1 + Math.floor(Math.random() * Math.max(1, size * 1.5));
    const each = left / want;
    const near = [...known].sort((a, b) => Math.abs(Math.log(a.strength / each)) - Math.abs(Math.log(b.strength / each)));
    const some = near.slice(0, Math.max(4, Math.ceil(near.length / 5)));
    const kinds = new Set();
    while (kinds.size < Math.min(some.length, want, 1 + Math.floor(Math.random() * 3))) kinds.add(pick(some));
    for (let i = 0; i < (count ? want : Math.max(want, size * 2)); i++) {
      const fits = [...kinds].filter((e) => e.strength <= left * 1.05);
      if (!fits.length && !count && list.length && (left < budget * 0.25 || !near.some((e) => e.strength <= left * 1.05))) break;
      const e = fits.length ? pick(fits) : near.filter((x) => x.strength <= left * 1.05).sort((a, b) => b.strength - a.strength)[0] || [...known].sort((a, b) => a.strength - b.strength)[0];
      list.push(e);
      left -= e.strength;
    }
  }
  return together(list.map((e) => ({ ...e, n: 1 })));
}

// Things worth about budget together; what is left of it is money. count = how many things, 0 = up to 6.
function treasure({ pool, rolls, budget, count, money }) {
  const list = [];
  let left = budget;
  for (const e of rolls.flat()) {
    if (count && list.length >= count) break;
    if (e.price > left && list.length) continue;
    list.push(e);
    left -= (e.price || (e.money ? 1 : 0)) * e.n;
  }
  const want = (count || 2 + Math.floor(Math.random() * 5)) - list.length;
  for (let i = 0; i < want; i++) {
    const fits = pool.filter((e) => (e.price || 0) <= left && !list.includes(e));
    if (!fits.length) break;
    const e = pick(fits);
    list.push(e);
    left -= e.price || 0;
  }
  if (money && left >= 1) list.push({ money: true, name: money.label, n: Math.round(left) });
  return together(list);
}

// What a shop has: count different things, a few of what is cheap.
function wares({ pool, rolls, count }) {
  const list = together(rolls.flat().filter((e) => !e.money));
  const rest = pool.filter((e) => e.price !== null);
  while (list.length < count && rest.length) {
    const e = rest.splice(Math.floor(Math.random() * rest.length), 1)[0];
    if (!list.some((o) => o.ref?.id === e.ref.id && o.ref.src === e.ref.src)) list.push({ ...e, n: 1 });
  }
  return list.slice(0, Math.max(count, 1));
}

module.exports = { LEVELS, install, run, fight, treasure, wares };
