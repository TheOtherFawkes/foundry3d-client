// Checks the rules bot's side of looks: a player's own pictures (upload, list) and the lists of
// looks that creatures draw from (placing, duplicating, SPAWN's way, drawing again). Needs no
// Foundry, a small stand-in takes its place:  node tools/check_looks.js
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..", "rules-bot");
const source = fs.readFileSync(path.join(root, "bot.js"), "utf8").replace(/\r\n/g, "\n");
const F = require(path.join(root, "foundry.js"));
require(path.join(root, "core.js")).install({});
const Looks = require(path.join(root, "looks.js"));
const Bodies = { parts: require(path.join(root, "bodies.js")).parts };
let bad = 0;
const check = (ok, text) => { console.log((ok ? "ok       " : "PROBLEM  ") + text); if (!ok) bad++; };

// ---------- Foundry ----------
const get = (o, k) => k.split(".").reduce((x, p) => x?.[p], o);
const put = (o, changes) => { for (const [k, v] of Object.entries(changes)) { const ks = k.split("."), last = ks.pop(); ks.reduce((x, p) => (x[p] ??= {}), o)[last] = v; } };
let n = 0;
const newId = () => "x".repeat(12) + String(++n).padStart(4, "0");
class Doc { constructor(d) { Object.assign(this, { id: newId(), flags: {} }, structuredClone(d)); } getFlag(s, k) { return get(this.flags, s + "." + k); } async update(c) { put(this, c); } }
const list = () => { const a = []; a.get = (id) => a.find((d) => d.id === id); return a; };
const actors = list(), tokens = list();
class Actor extends Doc {
  static async create(d) { const a = new Actor(d); actors.push(a); return a; }
  async getTokenDocument(d) { const t = structuredClone({ ...d, actorId: this.id }); return { updateSource() {}, toObject: () => t }; }
}
const scene = { grid: { size: 100, distance: 1 }, dimensions: { sceneX: 0, sceneY: 0, sceneWidth: 10000, sceneHeight: 10000 }, tokens,
  async createEmbeddedDocuments(_t, docs) { return docs.map((d) => { const t = new Doc(d); t.actor = new Doc({ flags: structuredClone(actors.get(d.actorId).flags) }); tokens.push(t); return t; }); },
  async updateEmbeddedDocuments(_t, set) { for (const { _id, ...c } of set) put(tokens.get(_id), c); } };
const dirs = new Map([["", []]]);
const folders = list();
Object.assign(globalThis, {
  Actor, CONST: { TOKEN_DISPOSITIONS: {}, USER_ROLES: { PLAYER: 1, GAMEMASTER: 4 } }, foundry: {}, File: class { constructor(_b, name) { this.name = name; } },
  Folder: { create: async (d) => { const f = new Doc(d); folders.push(f); return f; } },
  game: { system: { id: "test" }, documentTypes: { Actor: { hero: {}, monster: {} } }, actors, folders, scenes: new Map([["s", scene]]), packs: new Map(), users: Object.assign(new Map([["p1", { name: "Mike", role: 1 }]]), { filter(f) { return [...this.values()].filter(f); } }) },
  FilePicker: {
    browse: async (_s, d) => { if (!dirs.has(d)) throw new Error("no folder"); return { files: dirs.get(d), dirs: [...dirs.keys()].filter((x) => x && path.posix.dirname(x) === (d || ".")) }; },
    createDirectory: async (_s, d) => { const up = path.posix.dirname(d); if (dirs.has(d) || !dirs.has(up === "." ? "" : up)) throw new Error("can't"); dirs.set(d, []); },
    upload: async (_s, d, f) => { if (!dirs.has(d)) throw new Error("no folder"); dirs.get(d).push(d + "/" + encodeURIComponent(f.name)); return { path: d }; },
  },
});

// ---------- The bot ----------
const cut = (name) => source.match(new RegExp(`^(async )?function ${name}\\(.*?^}$`, "ms"))[0];
const cases = (name) => source.match(new RegExp(`^      case "${name}": \\{.*?^      \\}$`, "ms"))[0];
const span = (name, end) => source.match(new RegExp(`^(const|let) ${name}\\b.*?${end}`, "ms"))[0];
const sent = [];
const run = async (f, a) => f(a);
const allowedPics = [];
const world = { F, Groups: require(path.join(root, "groups.js")), groups: {}, Files: require(path.join(root, "files.js")), Looks, Bodies, foundry: run, foundryLong: run, sessions: new Map([["p1", { character: { name: "Mike" } }]]), dms: new Map([["gm", {}]]), permits: require(path.join(root, "permits.js"))({ send: (m) => sent.push(m), gms: () => ["gm"] }), syncSceneId: "s",
  send: (m) => sent.push(m), requireDm: (id) => { if (id !== "gm") throw new Error("Only the GM."); }, pageError: (e) => e.message, sceneOf: () => "hall", stateNow: () => ({}), zoneUpdate() {}, enemyKey: (id) => id,
  broadcastPositions: async () => {}, console: { log() {}, warn: console.warn }, bigPictures: { limitBytes: () => 10 * 1048576, allow: async (p) => { allowedPics.push(p); } } };
const code = [span("ENEMY_TYPES", "^};$"), span("ASSET_TYPES", "^};$"), "const characterRules = () => ({});", span("MAX_MESSAGE", "$"), span("ACTOR_TYPE", "$"), span("LOOK_ID", "$"), span("LOOK_SLOTS", "$"),
  span("MODULAR_SLOTS", "$"), span("isPicture", "$"), span("contentLock", "$"), span("looksLock", "$"), span("defaultSaves", "$"), span("bodyLook", "$"), span("drawn", "$"), span("keepHeight", "$"),
  ...["contentLocked", "cleanRef", "cleanModel", "isObjectKind", "cleanText", "cleanLook", "lookFor", "placeFor", "placeEnemies", "sendLooks", "saveDefault"].map(cut),
  "return { ENEMY_TYPES, placeEnemies, handle: async (from, msg) => { switch (msg.type) {", ...["enemy-place", "enemy-draw", "enemy-look", "enemy-height", "looks-default", "looks-get", "looks-change", "asset-chunk", "pictures-list"].map(cases), "} } };"].join("\n");
const bot = new Function(...Object.keys(world), code)(...Object.values(world));
const ask = async (from, msg) => { sent.length = 0; await bot.handle(from, msg); if (msg.type === "asset-chunk") await new Promise((r) => setTimeout(r, 100)); return sent[0]; }; // (files are saved while the rest goes on)
const refused = async (from, msg) => { sent.length = 0; try { await bot.handle(from, msg); return sent.find((m) => m.type === "asset-failed")?.message || ""; } catch (e) { return e.message; } };

(async () => {
  // Pictures.
  const png = Buffer.concat([Buffer.from([0x89]), Buffer.from("PNG"), Buffer.alloc(40000)]);
  const pieces = [png.subarray(0, 30000), png.subarray(30000)].map((d, index) => ({ type: "asset-chunk", kind: "picture", uploadId: "1", name: "My Hero-0123abcd.png", index, total: 2, data: d.toString("base64") }));
  await ask("p1", pieces[0]);
  const saved = await ask("p1", pieces[1]);
  check(saved?.type === "asset-saved" && saved.kind === "picture" && saved.path === "foundry3d-pictures/p1/My Hero-0123abcd.png" && saved.to === "p1", "a player's picture is saved in their own folder");
  await ask("gm", { ...pieces[0], total: 1, name: "orc-0123abcd.png" });
  const mine = await ask("p1", { type: "pictures-list", source: "folder", dir: "" });
  check(mine.source === "uploads" && mine.list.length === 1 && mine.list[0].n === "My Hero", "players only get their own list");
  const all = await ask("gm", { type: "pictures-list", source: "uploads" });
  check(all.list.map((e) => e.n).join() === "orc,My Hero (Mike)", "the GM gets everybody's");
  const big = (name) => ({ type: "asset-chunk", kind: "picture", uploadId: "2", name, index: 0, total: 400, data: "AAAA" });
  const asked = () => sent.find((m) => m.type === "prompt");
  check(/asked first/.test(await refused("p1", big("Big-0123abcd.png"))), "a big picture is asked first");
  const q = asked();
  check(q?.to === "gm" && /11 MB/.test(q?.text || ""), "the GM is asked about the 11 MB picture");
  const bigId = q?.id;
  check(/asked first/.test(await refused("p1", big("Big-0123abcd.png"))), "the same big picture is asked first");
  check(asked() === undefined, "the same big picture has no new question");
  check(/already asked/.test(await refused("p1", big("Other-0123abcd.png"))), "another big picture is already asked");
  check(asked() === undefined, "the other big picture has no question");
  world.permits.answer(bigId, "yes");
  check((await refused("p1", big("Big-0123abcd.png"))) === "", "an allowed big picture goes through");
  check(/asked first/.test(await refused("p1", big("Other-0123abcd.png"))), "the other big picture is asked first");
  const o = asked();
  check(o?.to === "gm", "the GM is asked about the other big picture");
  world.permits.answer(o.id, "no");
  check(/didn't allow/.test(await refused("p1", big("Other-0123abcd.png"))), "a refused big picture is not allowed");
  check((await refused("gm", big("Gm-0123abcd.png"))) === "", "the GM's big picture goes through");
  check((await ask("gm", { type: "pictures-list", source: "folder", dir: "" })).list[0]?.d === 1, "... and Foundry's folders");
  check(/used/.test(await refused("p1", { ...pieces[0], name: "a.ogg" })) && /GM/.test(await refused("p1", { ...pieces[0], kind: "texture" })), "players can't send anything else");

  // Lists of looks.
  const who = { type: "skeleton-minion" };
  const add = (model, look) => ask("gm", { type: "looks-change", who, change: { op: "add", model, look } });
  check((await ask("gm", { type: "looks-get", who })).list.length === 0 && actors.length === 0, "asking for a list makes nothing in Foundry");
  await add("flat", { flat: 1, pic: "foundry3d-pictures/gm/orc-0123abcd.png" });
  await add("flat", { flat: 1, pic: "goblin.png" });
  await add("asset:bundled/clutter/farm/Cow.obj", { obj: "asset:bundled/clutter/farm/Cow.obj", size: 2 });
  let l = await add("knight");
  check(l.list.length === 4 && l.draw === "2d" && l.name === "Skeleton Minion" && l.list[2].look.size === 2, "any kind of look goes in; the first says 2D or 3D");
  check(/GM/.test(await refused("p1", { type: "looks-get", who })), "players don't get at it");
  const place = async (count, more = {}) => {
    const at = tokens.length;
    await ask("gm", { type: "enemy-place", enemies: Array.from({ length: count }, (_, i) => ({ ...who, draw: true, x: i, z: 0, ...more })) });
    return tokens.slice(at);
  };
  const looks = (ts) => new Set(ts.map((t) => { const f = t.flags.foundry3d; const o = f.look ? JSON.parse(f.look) : {}; return o.pic || o.obj || f.model; }));
  let ts = await place(60);
  check(ts.length === 60 && looks(ts).size === 2 && ts.every((t) => t.flags.foundry3d.drawn), "2D: every one draws one of the pictures");
  await ask("gm", { type: "looks-change", who, change: { op: "draw", draw: "3d" } });
  ts = await place(60);
  check([...looks(ts)].sort().join() === "asset:bundled/clutter/farm/Cow.obj,knight", "3D: only models and objects");
  await ask("gm", { type: "looks-change", who, change: { op: "draw", draw: "both" } });
  check(looks(await place(200)).size === 4, "both: all of them");
  await ask("gm", { type: "looks-change", who, change: { op: "often", id: l.list[3].id, w: 1000 } });
  const often = (await place(100)).filter((t) => t.flags.foundry3d.model === "knight").length;
  check(often > 85, `how often counts (${often} of 100)`);
  ts = await place(1, { draw: false, model: "mage" });
  check(ts[0].flags.foundry3d.model === "mage" && !ts[0].flags.foundry3d.drawn, "a look chosen by hand stays");
  const at = tokens.length;
  await bot.placeEnemies([{ type: "skeleton-minion", x: 0, z: 0, rot: 0, y: 0, scene: "hall", spawned: true, draw: true }]);
  check(tokens[at].flags.foundry3d.drawn && tokens[at].flags.foundry3d.spawned, "SPAWN draws too");
  const one = tokens[at], before = one.flags.foundry3d.look + one.flags.foundry3d.model;
  await ask("gm", { type: "enemy-draw", ids: [one.id] });
  check(one.flags.foundry3d.look + one.flags.foundry3d.model !== before, "drawing again gives another one");
  l = await ask("gm", { type: "looks-get", who: { id: one.id } });
  check(l.list.length === 4 && l.draw === "both", "a placed one leads to its kind's list");
  for (const e of l.list) await ask("gm", { type: "looks-change", who: { id: one.id }, change: { op: "remove", id: e.id } });
  check(/No looks/.test(await refused("gm", { type: "enemy-draw", ids: [one.id] })), "without a list it says so");
  ts = await place(1, { model: "mage" });
  check(ts[0].flags.foundry3d.model === "mage", "... and new ones get the look they were placed with");

  // Save as default for this kind.
  const plan = { flat: 1, pic: "a.png", size: 1.5, height: 70, shape: { head: 1.2 } };
  const save = (list, placed = false) => (async () => { const save = String(Math.random()); let r; for (const [i, [t, look]] of list.entries()) r = await ask("gm", { type: "looks-default", save, id: t.id, look, placed, last: i === list.length - 1 }); return r; })();
  const shows = (t) => { const o = JSON.parse(t.flags.foundry3d.look || "{}"); return [o.pic || t.flags.foundry3d.model, o.size ?? 1, t.actor.getFlag("foundry3d", "height") || 50, o.shape?.head ?? 1].join(); };
  const [old, first] = await place(2, { draw: false, model: "mage" });
  l = await save([[first, plan]]);
  check(l.type === "looks" && l.list.length === 1 && l.draw !== "3d" && l.list[0].look.height === 70, "a kind without a list: its default look");
  check(shows(first) === "a.png,1.5,70,1.2" && shows(old) === "mage,1,50,1", "the creature has it, the other placed ones stay");
  ts = await place(5);
  check(ts.every((t) => shows(t) === "a.png,1.5,70,1.2"), "new ones: the same picture, size, height and shape");
  l = await save([[old, { flat: 1, pic: "b.png", height: 20 }]]);
  check(l.list.length === 1 && shows((await place(1))[0]) === "b.png,1,20,1", "saved again, from any of them: that one instead");
  check(shows(ts[0]) === "a.png,1.5,70,1.2", "... the placed ones stay");
  l = await save([[old, { flat: 1, pic: "c.png" }]], true);
  check(l.list.length === 1 && shows(ts[0]) === "c.png,1,50,1" && shows(first) === "c.png,1,50,1", "ticked: the placed ones too");
  l = await ask("gm", { type: "looks-change", who, change: { op: "add", model: "flat", look: { flat: 1, pic: "d.png" } } });
  const ids = Object.fromEntries(l.list.map((e) => [e.look.pic, e.id]));
  const many = await place(40);
  const c = many.filter((t) => t.flags.foundry3d.from === ids["c.png"]), d = many.filter((t) => t.flags.foundry3d.from === ids["d.png"]);
  await ask("gm", { type: "enemy-look", id: d[0].id, look: { flat: 1, pic: "own.png" } });
  l = await save([[d[0], { flat: 1, pic: "own.png", size: 2 }]], true);
  check(l.list.length === 2 && l.list.find((e) => e.id === ids["d.png"]).look.pic === "own.png", "several looks: the one this creature had, also after Change look...");
  check(shows(d[1]) === "own.png,2,50,1" && shows(c[0]) === "c.png,1,50,1", "... and of the placed ones only those with that look");
  l = await save([[c[0], { flat: 1, pic: "c.png", size: 3 }], [d[0], { flat: 1, pic: "own.png", size: 3 }], [c[1], { flat: 1, pic: "c.png", size: 4 }]], true);
  check(l.list.length === 2 && l.list.map((e) => e.look.pic + e.look.size).sort().join() === "c.png3,own.png3" && shows(c[2]) === "c.png,3,50,1" && shows(d[1]) === "own.png,3,50,1", "several picked: each changes its own look, the first one counts");
  l = await ask("gm", { type: "looks-change", who, change: { op: "look", id: ids["c.png"], look: { flat: 1, pic: "c.png", size: 5, height: 90 } } });
  check(l.list[0].look.size === 5 && l.list[0].look.height === 90 && l.list[0].id === ids["c.png"], "size and height of a look in the list");
  check(/GM/.test(await refused("p1", { type: "looks-default", id: old.id, look: plan })), "players can't");
  const copy = await place(1, { draw: false, model: "mage", h: 80 });
  check(copy[0].actor.getFlag("foundry3d", "height") === 80, "a copy keeps the height");

  // The whole kind's height and stand.
  const stand = (s, w = who) => ask("gm", { type: "looks-change", who: w, change: { op: "stand", stand: s } });
  const base = { height: 50, turn: 0, tip: 0, lift: 0 };
  const seen = async (t) => { // as positions tell it (foundry.js getPositions)
    game.scenes.set("s", scene); t.width = 1;
    const e = (await F.getPositions({ sceneId: "s", tokens: [], sceneTag: "hall" })).enemies.find((x) => x.id === t.id);
    const l = JSON.parse(t.flags.foundry3d.look || "{}");
    return [e.h, ...["turn", "tip", "lift"].map((k) => l[k] || e.st?.[k] || 0)].join();
  };
  const kept = JSON.stringify((await ask("gm", { type: "looks-get", who })).list.map((e) => e.look.pic));
  l = await stand({ height: 40, turn: 90, lift: 0.5 });
  check(l.stand.height === 40 && l.stand.turn === 90 && l.stand.tip === undefined && JSON.stringify(l.list.map((e) => e.look.pic)) === kept, "a height and a turn for the whole kind leave its list as it is");
  for (const e of l.list) l = await ask("gm", { type: "looks-change", who, change: { op: "look", id: e.id, look: { ...e.look, ...base, height: 40, lift: 0.5 } } });
  check(l.list.every((e) => e.look.height === 50 && !(e.own || []).length), "numbers like the kind's go on following it");
  ts = await place(30);
  check(looks(ts).size === 2 && (await Promise.all(ts.map(seen))).every((x) => x === "40,0,0,0.5" || x === "40,90,0,0.5"), "new ones still draw their looks, and are as tall as the kind");
  const [plainOne] = await place(1, { draw: false, model: "mage" });
  check((await seen(plainOne)) === "40,90,0,0.5", "also one with a usual look");
  l = await ask("gm", { type: "looks-change", who, change: { op: "look", id: l.list[0].id, look: { ...l.list[0].look, ...base, height: 50, lift: 0 } } });
  check([...l.list[0].own].sort().join() === "height,lift", "a normal height set by hand on a look counts");
  const own = (await place(40)).find((t) => t.flags.foundry3d.from === l.list[0].id), other = tokens.findLast((t) => t.flags.foundry3d.from === l.list[1].id);
  check(/^50,\d+,0,0$/.test(await seen(own)) && /^40,\d+,0,0.5$/.test(await seen(other)), "... for those that draw it only");
  await ask("gm", { type: "enemy-height", id: other.id, h: 70 });
  await ask("gm", { type: "enemy-height", id: plainOne.id, h: 50 });
  await stand({ height: 30 });
  check((await seen(other)).startsWith("70") && (await seen(plainOne)) === "50,90,0,0.5" && (await seen(own)).startsWith("50") && (await seen(ts[0])).startsWith("30"), "the kind changes again: those placed follow, but for heights set by hand");
  await ask("gm", { type: "enemy-draw", ids: [other.id, ts[0].id] });
  check((await seen(other)).startsWith("70") && (await seen(ts[0])).replace("50", "30").startsWith("30"), "another random look: a height set in Selection stays");
  await ask("gm", { type: "enemy-height", id: other.id, h: 30 });
  await stand({ height: 45 });
  check((await seen(other)).startsWith("45"), "set to the same as the kind: it follows again");
  await ask("gm", { type: "enemy-look", id: plainOne.id, look: { obj: "asset:bundled/clutter/farm/Cow.obj", ...base, height: 45, lift: 0.5 } });
  check((await seen(plainOne)) === "45,0,0,0.5" && plainOne.flags.foundry3d.own.join() === "turn", "turned back by hand in the character editor");
  await save([[ts[0], { flat: 1, pic: "c.png", size: 2, ...base, height: 45 }]]);
  l = await ask("gm", { type: "looks-get", who });
  check(l.stand.height === 45 && l.list.length === 2, "Save as default leaves the kind's numbers");
  check((await seen((await place(1, { draw: false, model: "asset:bundled/clutter/farm/Cow.obj", look: { v: 1, obj: "asset:bundled/clutter/farm/Cow.obj", size: 2 } }))[0])) === "45,90,0,0.5", "an object as it was made to fit has the kind's too");
  l = await stand({ ...base });
  check(!Object.keys(l.stand).length && /GM/.test(await refused("p1", { type: "looks-change", who, change: { op: "stand", stand: { height: 9 } } })), "back to normal; players can't");
  check(actors.length === 1 && folders.length === 1, "one actor for the kind");
  console.log(bad ? `LOOKS: ${bad} problem(s)` : "LOOKS: all right");
  process.exit(bad ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
