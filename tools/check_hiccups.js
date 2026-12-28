// Checks that a short hiccup of Foundry or of the disk loses nothing: a failed upload of a library file, steps that come
// while others are written, an item Foundry would not hand out, a file of the bot's that can't be read.
// Needs no Foundry and no Godot:
//   node tools/check_hiccups.js
const fs = require("fs");
const os = require("os");
const path = require("path");
const root = path.join(__dirname, "..");
const source = fs.readFileSync(path.join(root, "rules-bot/bot.js"), "utf8").replace(/\r\n/g, "\n");
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "hiccups-"));
let bad = 0;
const check = (ok, text) => { console.log((ok ? "ok       " : "PROBLEM  ") + text); if (!ok) bad++; };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
console.warn = console.error = () => {};

// Parts of the bot, as text ("" if there is no such function).
const cut = (name) => source.match(new RegExp(`^(async )?function ${name}\\(.*?^}$`, "ms"))?.[0] || "";
const cases = (name) => source.match(new RegExp(`^      case "${name}": \\{.*?^      \\}$`, "ms"))[0];

async function uploads() {
  fs.mkdirSync(path.join(tmp, "assets/a"), { recursive: true });
  const names = Array.from({ length: 12 }, (_, i) => `a/${i}.obj`);
  for (const n of names) fs.writeFileSync(path.join(tmp, "assets", n), "o");
  fs.writeFileSync(path.join(tmp, "assets/index.json"), JSON.stringify({ entries: names.map((n) => ({ path: n })) }));
  process.env.FOUNDRY3D_LIBRARY = tmp;
  const { Library } = require("../rules-bot/library.js");
  const make = (upload) => Object.assign(new Library("http://127.0.0.1:1", upload), { waits: [5, 10], saveRecord() {} });
  let tries = 0;
  const some = await make(async () => { if (++tries < 3) throw new Error("502"); }).ensure(["assets/a/0.obj"]);
  check(some.ok === 1 && !some.missing.length && tries === 3, `an upload that fails twice is there after the third try (${tries})`);
  tries = 0;
  const none = await make(async () => { tries++; throw new Error("502"); }).ensure(names.map((n) => "assets/" + n));
  check(none.missing.length === 12 && tries > 12 && tries <= 18, `with Foundry gone, twelve files are tried ${tries} times in all, not three times each`);
  const sent = [];
  const list = make(async (f) => { sent.push(f.name); if (sent.length < 2) throw new Error("502"); });
  list.catalog = () => ({ v: 1, files: [{ lib: "assets", rel: "a" }] });
  const two = await list.ensure(["modular.json", "assets/index.json"]).catch(() => ({ ok: 0 }));
  check(two.ok === 2 && sent.join() === "modular.json,modular.json,index.json", "the character list is tried again too, and what comes after it goes up: " + sent);
  sent.length = 0;
  list.catalog = () => ({ v: 1, files: [] });
  await list.ensure(["modular.json"]).catch(() => {});
  check(!sent.length, "a library without characters doesn't replace the list of one that has them");
  const answer = global.fetch;
  for (const [status, name, up] of [[200, "is there", 0], [500, "may be there", 0], [404, "isn't there", 1]]) {
    global.fetch = async () => ({ ok: status === 200, status });
    sent.length = 0;
    await list.ensure(["modular.json"]).catch(() => {});
    check(!!sent.length === !!up, `a library without characters, the server says ${status} (the list ${name}): ${up ? "the empty one goes up" : "nothing goes up"}`);
  }
  // The GM who has the characters uploads their list while the empty one fails.
  let there = false;
  global.fetch = async () => ({ ok: there, status: there ? 200 : 404 });
  sent.length = 0;
  const race = make(async (f) => { sent.push(f.name); there = true; throw new Error("502"); });
  race.catalog = () => ({ v: 1, files: [] });
  await race.ensure(["modular.json"]).catch(() => {});
  check(sent.length === 1, "an empty list that failed isn't sent again without asking: " + sent.length);
  sent.length = 0;
  const lost = make(async (f) => { sent.push(f.name); });
  lost.catalog = () => ({ v: 1, files: [] });
  global.fetch = async () => ({ ok: false, status: 404 });
  await lost.ensure(["modular.json"]).catch(() => {});
  await lost.ensure(["modular.json"]).catch(() => {});
  check(sent.length === 2, "an empty list that is gone from the server goes up again: " + sent.length);
  global.fetch = answer;
  let down = true;
  sent.length = 0;
  const start = Object.assign(make(async (f) => { if (down) throw new Error("502"); sent.push(f.name); }), { waits: [1000, 1000] });
  start.catalog = () => ({ v: 1, files: [{ lib: "assets", rel: "a" }] });
  const first = await Promise.race([start.syncIndexes().catch(() => null), new Promise((r) => setTimeout(r, 900))]);
  down = false;
  await start.queue;
  check(first?.missing.length === 2 && sent.join() === "index.json,modular.json", "the bot's start doesn't wait for a failed list, which goes up right after: " + sent);
  // The folder the game names has only the list, the one beside the bot has files. (A copy of library.js there: the
  // real folders are whatever this computer has.)
  const bare = path.join(tmp, "bare"), beside = path.join(tmp, "build");
  for (const d of [bare + "/assets", beside + "/assets/a", beside + "/rules-bot"]) fs.mkdirSync(d, { recursive: true });
  for (const d of [bare, beside]) fs.writeFileSync(path.join(d, "assets/index.json"), '{"entries":[]}');
  fs.copyFileSync(path.join(__dirname, "../rules-bot/library.js"), beside + "/rules-bot/library.js");
  process.env.FOUNDRY3D_LIBRARY = bare;
  const roots = () => new (require(beside + "/rules-bot/library.js").Library)("http://127.0.0.1:1", async () => {}).roots.assets;
  check(roots() === path.join(beside, "assets"), "a folder with only the list doesn't hide one with the files");
  fs.rmSync(beside + "/assets", { recursive: true });
  check(roots() === path.join(bare, "assets"), "... but its list will do if there is no other");
  process.env.FOUNDRY3D_LIBRARY = tmp;
}

async function steps() {
  const written = [], told = [];
  let running = 0, most = 0, slow = async () => wait(20);
  const player = (n) => ({ scene: "hall", sceneId: "s", tokenId: "t" + n });
  const w = {
    pendingMoves: new Map(), teleportedAt: new Map(), sessions: new Map([["p1", player(1)], ["p2", player(2)]]), F: { moveToken: "moveToken" },
    foundry: async (_f, a) => { most = Math.max(most, ++running); try { await slow(a); written.push([a.tokenId, a.x]); } finally { running--; } }, send: (m) => told.push(m), stateNow: () => ({}),
  };
  const flush = new Function(...Object.keys(w), `const actingSession = (id) => sessions.get(id);\n${cut("flushMoves")}\n${cut("writeMoves")}\nreturn flushMoves;`)(...Object.values(w));
  const at = (x) => ({ x, z: 0, y: 0 });

  w.pendingMoves.set("p1", at(1)).set("p2", at(1));
  const first = flush();
  await wait(5);
  w.pendingMoves.set("p2", at(2)); // p2 walks on while p1 is written
  await first;
  await flush();
  check(written.filter((o) => o[0] === "t2").at(-1)[1] === 2, "a step that comes while others are written is not lost: " + JSON.stringify(written));

  most = 0;
  w.pendingMoves.set("p1", at(3));
  const a = flush();
  await wait(5);
  w.pendingMoves.set("p1", at(4));
  await Promise.all([a, flush()]);
  check(most === 1 && written.at(-1)[1] === 4, "one place is written after the other, the newest last");

  slow = async () => { await wait(10); throw Object.assign(new Error("no answer"), { cut: true }); };
  w.pendingMoves.set("p1", at(5));
  const b = flush();
  await wait(2);
  w.teleportedAt.set("p1", Date.now());
  await b;
  check(!w.pendingMoves.has("p1"), "a place from before a jump doesn't come back after a lost connection");
  w.pendingMoves.set("p1", at(6));
  await flush();
  check(w.pendingMoves.get("p1")?.x === 6 && !told.length, "... any other is written later");
}

async function loot() {
  for (const [how, error, back] of [["said no", new Error("That item is no longer in Foundry."), true], ["did not answer", Object.assign(new Error("no answer"), { cut: true }), false]]) {
    const items = [{ id: "7", name: "Rope", count: 1, ref: { src: "world", id: "i" }, x: 0, z: 0, y: 0 }], s = { scene: "hall", at: { x: 0, z: 0, y: 0 }, actorId: "a", character: { name: "Mike" } };
    const turn = { player: { userId: "p1", lootTaken: [] } };
    const w = {
      actingSession: () => s, lootOf: async () => items, lootChanged: async () => {}, mayAct: () => true, placed: { reach: () => 2 }, turnIn: () => turn, send() {}, sendTo() {}, F: { giveItem: 1 },
      foundry: async () => { throw error; }, actorRef: () => ({ actorId: "a" }), escapeHtml: (t) => t, sendSheets: async () => {}, Fill: {},
    };
    const take = new Function(...Object.keys(w), `${cut("giveTo")}\nreturn async (from, msg) => { switch (msg.type) {\n${cases("loot-take")}\n} };`)(...Object.values(w));
    const said = await take("p1", { type: "loot-take", id: "7" }).then(() => "", (e) => e.message);
    check(said === error.message && items.length === (back ? 1 : 0) && turn.player.lootTaken.length === (back ? 0 : 1), `Foundry ${how}: the item ${back ? "lies there again" : "doesn't come back, it may have been handed out"}`);
  }
}

// The bot's list of what lies in the scenes, with w in place of the rest of the bot.
function lootOfBot(w) {
  const line1 = source.match(/^const inLootLine = .*?^};$/ms)[0], doubt = source.match(/^  doubt\(scene.*?\) \{.*?^  \},$/ms)?.[0].replace("5000", "50") || "doubt() {},";
  return new Function(...Object.keys(w), `let nextLootId = 1, lootLine = Promise.resolve(), settlingDoubts = null; const lootLists = new Map(), doubts = new Map();\n${line1}\n${["lootOf", "lootChanged", "readLoot", "settleDoubts"].map(cut).join("\n")}\nreturn { inLootLine, lootOf, lootChanged, ${doubt} };`)(...Object.values(w));
}

// Foundry answers too late, but does what it was asked all the same. The bot's list, Foundry's and what Reset turn takes
// back must agree afterwards, also about what somebody else picks up at that moment.
async function late() {
  const laid = { k: "p1", name: "Rope", count: 1, doc: { name: "Rope" }, by: "a", who: "Mike", x: 0, z: 0, y: 0, look: "chest" };
  const sword = { money: "gold", name: "Sword", count: 1, x: 0, z: 0, y: 0, look: "chest" }; // (the GM's: no key, only the bot's list knows)
  const world = (...stored) => {
    const o = { stored, slow: true, given: 0, sent: [], turn: { placed: [], lootTaken: [] } };
    let line = Promise.resolve();
    const F = { loadLoot: "loadLoot", saveLoot: "saveLoot" }, Trade = { run: "trade" };
    const foundry = async (f, a) => {
      if (f === F.loadLoot) return JSON.parse(JSON.stringify(o.stored));
      if (f === F.saveLoot) { o.stored = JSON.parse(JSON.stringify(a.loot)); return true; }
      if (f === "trade" || a.what === "over") return line;
      if (a.what === "about") return a.arg.list.map(() => ({ light: null, set: null }));
      if (a.what === "info") return { id: "i", name: "Rope", light: null, set: null };
      const { k } = a.arg.l;
      if (a.what === "take" && !o.stored.some((l) => l.k === k)) throw new Error("twice");
      const work = line = (async () => {
        await wait(o.slow ? 60 : 0);
        if (a.what === "take") { o.given++; o.stored = o.stored.filter((l) => l.k !== k); } else o.stored = [...o.stored, { ...laid, ...a.arg.l }];
      })();
      if (o.slow) throw Object.assign(new Error("Foundry did not answer in time."), { cut: true });
      await work;
      return a.what === "take" ? {} : { entry: { ...laid, ...a.arg.l }, light: null };
    };
    const Placing = require("../rules-bot/placing.js");
    const w = { foundry, F, Trade, Placing, isLive: () => true, send: (m) => o.sent.push(m), lootMessage: (_to, _s, list) => list.length, dms: new Map(), tellGms() {}, pageError: (e) => e.message, cleanRef: () => null, isRecord: (v) => !!v && typeof v === "object",
      cleanText: (t) => t, laidLook: (t) => t, lies: () => ({}), placed: { shine: async () => {} }, sessions: new Map(), sendSheets: async () => {} };
    const bot = lootOfBot(w);
    let id = 1;
    o.placed = Placing.placing({ foundry, send() {}, metres: 1.5, reach: () => 2, list: bot.lootOf, changed: bot.lootChanged, one: bot.inLootLine, gm: () => true, turn: () => o.turn, done: async () => {}, doubt: bot.doubt, lies: () => ({}), forget() {}, may: () => true, nextId: () => "n" + id++ });
    return Object.assign(o, { bot, list: () => bot.lootOf("hall") });
  };
  const b = { s: { scene: "hall", position: { x: 0, z: 0, y: 0 }, character: { name: "Mike" } }, ref: { actorId: "a" }, by: "a" };

  let w = world(laid);
  await w.placed.take("p1", b, (await w.list())[0].id).catch(() => {});
  w.slow = false;
  const again = (await w.list())[0];
  if (again) await w.placed.take("p1", b, again.id).catch(() => {});
  await wait(100);
  check(w.given === 1 && !w.stored.length && !(await w.list()).length, `an item that Foundry hands over too late is theirs once (${w.given}), and lies there no more`);
  check(w.sent.at(-1) === 0, "... which everybody hears");
  check(w.turn.lootTaken.length === 1, `... and Reset turn lays it back (${w.turn.lootTaken.length})`);

  w = world();
  await w.placed.drop({ b, itemId: "i", all: false, scene: "hall", spot: { x: 0, z: 0, y: 0 }, lit: false, turn: w.turn }).catch(() => {});
  const lies = await w.list();
  await wait(100);
  check(lies.length === 1 && w.stored.length === 1, `an item that Foundry lays down too late lies there (${lies.length}, in Foundry ${w.stored.length})`);
  check(w.turn.placed.length === 1 && w.turn.placed[0].k === lies[0]?.k, "... and Reset turn takes it back");

  w = world(laid, sword);
  const both = await w.list(), take = w.placed.take("p1", b, both.find((l) => l.k).id).catch(() => {});
  await wait(5);
  both.splice(both.findIndex((l) => l.name === "Sword"), 1); // somebody else picks this one up meanwhile (loot-take)
  const other = w.bot.lootChanged("hall");
  await Promise.all([take, other]);
  await wait(150);
  check(!(await w.list()).length && !w.stored.length, `what somebody else picks up meanwhile doesn't come back (${(await w.list()).map((l) => l.name)}; in Foundry ${w.stored.map((l) => l.name)})`);
}

// The same with what really runs in Foundry's page (trade.js, placing.js, foundry.js), around a small stand-in for its
// documents: something else is still going on there when the bot stops waiting.
async function queued() {
  const Trade = require("../rules-bot/trade.js"), Placing = require("../rules-bot/placing.js"), F = require("../rules-bot/foundry.js");
  let flag = null, raw = JSON.stringify([{ k: "p1", doc: { _id: "i", name: "Rope", system: {} }, by: "a", x: 0, z: 0, name: "Rope", count: 1 }]), given = 0, open, hand;
  const busy = new Promise((r) => (open = r)), slow = new Promise((r) => (hand = r));
  const actor = { name: "Mike", items: new Map(), async createEmbeddedDocuments(_t, l) { await slow; given++; for (const d of l) this.items.set(d._id, d); } };
  const was = Object.fromEntries(["game", "foundry", "foundry3dCore", "ChatMessage"].map((n) => [n, globalThis[n]]));
  const entry = { getFlag: (_s, k) => (k === "logicFor" ? "hall" : raw), update: async (c) => { raw = c["flags.foundry3d.loot"]; } };
  globalThis.game = { actors: new Map([["a", actor]]), items: { find: () => null }, packs: [], documentTypes: { Item: ["misc"] }, journal: [entry], user: { setFlag: async (_s, _k, v) => { flag = v; }, getFlag: () => flag, unsetFlag: async () => { flag = null; } } };
  globalThis.foundry = { utils: { deepClone: structuredClone, randomID: () => "new" } };
  globalThis.foundry3dCore = { loot: () => ({ items: [], money: [] }), lightOf: () => null, nameKey: () => "", system: { plainItem: "misc" } };
  Trade.install();
  Placing.install();
  let late = true, work, silent = 1;
  const foundry = async (f, a) => {
    if (a.what === "over" && silent-- > 0) throw Object.assign(new Error("Foundry did not answer in time."), { cut: true });
    if (a.what !== "take" || !late) return f(a);
    late = false;
    work = f(a);
    throw Object.assign(new Error("Foundry did not answer in time."), { cut: true });
  };
  const mike = { importSnap: { snap: {} } }, sheets = [], told = [];
  const w = { foundry, F, Trade, Placing, isLive: () => true, send: (m) => told.push(m), lootMessage: (_to, _s, list) => list.length, dms: new Map(), tellGms() {}, pageError: (e) => e.message, cleanRef: () => null, isRecord: (v) => !!v && typeof v === "object",
    cleanText: (t) => t, laidLook: (t) => t, lies: () => ({}), placed: { shine: async () => {} }, sessions: new Map([["p1", mike]]), sendSheets: async (k) => { sheets.push(k); } };
  const bot = lootOfBot(w), turn = { lootTaken: [] };
  const placed = Placing.placing({ foundry, send() {}, reach: () => 2, list: bot.lootOf, changed: bot.lootChanged, one: bot.inLootLine, gm: () => true, turn: () => turn, done: async () => {}, doubt: bot.doubt });
  const b = { s: { scene: "hall", character: { name: "Mike" } }, ref: { actorId: "a" }, key: "p1", by: "a" };
  const id = (await bot.lootOf("hall"))[0].id;
  const before = globalThis.f3dTrade.safely([], () => busy); // a trade that takes long
  await placed.take("p1", b, id).catch(() => {});
  check(!mike.importSnap, "an item that may be theirs by now: undoing an import can't double it");
  open();
  await before;
  await wait(20);
  await wait(80);
  hand();
  const again = placed.take("p1", b, id);
  await work;
  const there = await again;
  check(given === 1 && there === false && JSON.parse(raw).length === 0 && turn.lootTaken.length === 1, `... a trade was still going on: it is theirs once (${given}), and lies there no more`);
  check(sheets.includes("p1"), "... and their sheet shows it");
  await wait(20);
  check(told.at(-1) === 0, "... everybody hears it, also when Foundry didn't answer at first either");

  globalThis.ChatMessage = { getSpeaker() { throw new Error("no speaker"); }, create: async () => {} };
  const said = await F.giveItem({ actorId: "a", name: "Stone", count: 1, label: "Picked up" }).then(() => "", (e) => e.message);
  check(said === "" && given === 2, "a chat that fails doesn't say that they didn't get it: " + said);
  Object.assign(globalThis, was);
}

function kept() {
  const { Keep } = require("../rules-bot/keep.js"), file = path.join(tmp, "fights.json");
  fs.writeFileSync(file, '{"w":{"rou');
  new Keep(file).write("other", { round: 1 });
  check(fs.existsSync(file + ".unreadable") && fs.readFileSync(file + ".unreadable", "utf8") === '{"w":{"rou', "a file that can't be read is kept aside before it is written anew");
  const full = path.join(tmp, "music.json");
  fs.writeFileSync(full, "{broken");
  fs.mkdirSync(full + ".unreadable"); // can't be kept aside just now
  const keep = new Keep(full);
  keep.write("w", { round: 1 });
  const before = fs.readFileSync(full, "utf8");
  fs.rmdirSync(full + ".unreadable");
  keep.write("w", { round: 1 });
  check(before === "{broken" && fs.readFileSync(full + ".unreadable", "utf8") === "{broken" && new Keep(full).read("w")?.round === 1, "... and stays as it is until that worked");
  const over = path.join(tmp, "over.json"), k = new Keep(over);
  k.write("w", { round: 1 });
  fs.mkdirSync(over + ".new"); // can't be written just now
  k.write("w", null);
  fs.rmdirSync(over + ".new");
  k.write("w", null);
  check(new Keep(over).read("w") === null, "a fight that ended while the disk was full doesn't come back with the next start");
  const shown = path.join(tmp, "current-scene.json"), swaps = [];
  const disk = { writeFileSync: (f, t) => { swaps.push(["write", f]); fs.writeFileSync(f, t); }, renameSync: (a, b) => { swaps.push(["rename", b]); fs.renameSync(a, b); } };
  new Function("fs", "currentScenePath", `const currentScene = { name: "hall" }, apart = {};\n${cut("rememberCurrentScene")}\nrememberCurrentScene();`)(disk, shown);
  check(JSON.parse(fs.readFileSync(shown, "utf8")).name === "hall" && !swaps.some(([how, f]) => how === "write" && f === shown), "the shown scene is replaced in one go");
}

(async () => {
  for (const part of [uploads, steps, loot, late, queued, kept]) await part();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(bad ? `HICCUPS: ${bad} problem(s)` : "HICCUPS: all right");
  process.exit(bad ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
