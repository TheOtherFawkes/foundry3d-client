// Checks who sees creatures' names and hit points: hidden from the start, shown and hidden again by
// each of the GM's switches, in every kind of message, for players, the GM, and a GM who plays
// somebody. Needs no Foundry, a small stand-in takes its place:  node tools/check_names.js
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");
const root = path.join(__dirname, "..");
const F = require(path.join(root, "rules-bot/foundry.js"));
require(path.join(root, "rules-bot/core.js")).install({});
const source = fs.readFileSync(path.join(root, "rules-bot/bot.js"), "utf8").replace(/\r\n/g, "\n");
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "names-"));
let bad = 0;
const check = (ok, text) => { console.log((ok ? "ok       " : "PROBLEM  ") + text); if (!ok) bad++; };

const bin = path.join(root, "Godot");
const godot = process.env.GODOT || path.join(bin, fs.readdirSync(bin).filter((f) => /^Godot_v.*(linux\.x86_64|win64\.exe)$/.test(f)).pop());
function game(part, file) {
  const r = spawnSync(godot, ["--headless", "--path", path.join(root, "client"), "res://tests/names_check.tscn", "--", "--part=" + part, "--file=" + file], {
    encoding: "utf8", timeout: 300000, maxBuffer: 1 << 28,
    env: { ...process.env, XDG_DATA_HOME: tmp, XDG_CONFIG_HOME: tmp, XDG_CACHE_HOME: tmp, APPDATA: tmp },
  });
  const lines = (r.stdout + r.stderr).split("\n");
  lines.forEach((l, i) => { if (/^(ok  |PROBLEM|NAMES CHECK)/.test(l)) console.log(l); else if (/SCRIPT ERROR/.test(l)) check(false, l + " " + lines[i + 1]); });
  if (r.status !== 0 || !lines.some((l) => l.startsWith("NAMES CHECK"))) bad++;
}

// ---------- Foundry ----------
const get = (o, k) => k.split(".").reduce((x, p) => x?.[p], o);
const put = (o, set) => { for (const [k, v] of Object.entries(set)) { const ks = k.split("."), last = ks.pop(); ks.reduce((x, p) => (x[p] ??= {}), o)[last] = v; } };
const actor = { id: "actor", name: "Skeleton Minion", type: "creature", system: { hp: { value: 4, max: 4 } }, getFlag: (s, k) => ({ enemyType: "skeleton-minion" })[k],
  async getTokenDocument(d) { const t = { width: 1, displayName: 50, ...d }; return { updateSource() {}, toObject: () => t }; } };
let n = 0;
const token = (d) => ({ id: "abcdefgh"[n++], x: 0, y: 0, width: 1, elevation: 0, displayName: 0, flags: {}, actor: { ...actor, system: { hp: { value: 4, max: 4 } } }, ...d, async update(c) { put(this, c); } });
const tokens = [];
tokens.get = (id) => tokens.find((t) => t.id === id);
const scene = { grid: { size: 100, distance: 1 }, dimensions: { sceneX: 0, sceneY: 0, sceneWidth: 10000, sceneHeight: 10000 }, tokens,
  async createEmbeddedDocuments(_t, docs) { return docs.map((d) => { const t = token(d); tokens.push(t); return t; }); },
  async updateEmbeddedDocuments(_t, list) { for (const { _id, ...c } of list) put(tokens.get(_id), c); } };
const users = ["bot", "gm", "gm2", "p1", "p2"].map((id) => ({ id, active: true, role: id[0] === "p" ? 1 : 4 }));
const hooks = {};
const got = Object.fromEntries(users.map((u) => [u.id, []])); // what Foundry hands to whom
Object.assign(globalThis, {
  CONST: { TOKEN_DISPOSITIONS: {}, USER_ROLES: { PLAYER: 1, GAMEMASTER: 4 } }, Hooks: { on: (k, f) => (hooks[k] = f) }, Roll: class { async evaluate() { return this; } },
  DOMParser: class { parseFromString(t) { return { body: { textContent: t.replace(/<[^>]*>/g, "") } }; } },
  game: { actors: Object.assign([actor], { get: () => actor }), scenes: Object.assign(new Map([["s", scene]]), { contents: [scene] }), user: users[0], users: Object.assign(users, {}),
    socket: { emit(_e, d, o) { for (const u of users) if (u.id !== "bot" && (!o || o.recipients.includes(u.id))) got[u.id].push(structuredClone(d)); } } },
});

// ---------- The bot ----------
const cut = (name) => source.match(new RegExp(`^(async )?function ${name}\\(.*?^}$`, "ms"))[0];
const line = (name) => source.match(new RegExp(`^(const|let) ${name}\\b.*$`, "m"))[0];
const cases = (name) => source.match(new RegExp(`^      case "${name}": \\{.*?^      \\}$`, "ms"))[0];
const mike = { character: { name: "Mike" }, scene: "hall", tokenId: "tm", players: new Set(["p1"]) };
const world = {
  F, require: (f) => require(path.join(root, "rules-bot", f)), page: { evaluate: async (f, a) => f(a) }, MODULE_EVENT: "e", foundry: async (f, a) => f(a), syncSceneId: "s",
  sessions: new Map([["p1", mike], ["p2", { ...mike, character: { name: "Ann" }, tokenId: "tm2", players: new Set(["p2"]) }]]), possessed: new Map(), dms: new Map([["gm", { view: "hall" }], ["gm2", { view: "hall" }]]),
  parties: new Map(), looking: new Map(), fights: new Map(), states: new Map([["hall", { acts: new Map() }]]), shownName: () => "hall", isHere: (u) => u.startsWith("p"), isAway: () => false,
  playersOf: (u) => [u], sceneOf: (m) => m.scene, requireDm: (u) => { if (!u.startsWith("gm")) throw new Error("Only the GM."); },
  refreshFallen: async () => new Map(), audienceOf: () => ["all"], shareBodies: (_s, list) => list, turnIn: () => null, turnStateMessage: () => ({}),
  gravesNow: null, hideRolls: false, MAX_MESSAGE: 50000, console, behave: { learn() {} }, moveFactors: new Map(), easy: new Set(), gameIcons() {},
};
const code = [source.match(/^const SCENE_EVENTS .*?\]\);$/ms)[0], line("names"), line("rollLog"), line("ROLLS_ON_JOIN"), line("rollMessage"), line("namesChanged"), line("PIECE"), line("watchers"), "const lookAround = () => {}, tellWhere = () => {}, soundScene = () => 'hall', heardAt = new Map(), onItsWay = () => ({}), riders = { learn() {}, entry: () => ({}) }, comesAlong = () => false, loadEntry = () => ({});", line("sceneSeen"), line("isLive"), "function flushSoon() {}", "let broadcasting = false;",
  ...["send", "emit", "creaturesOf", "tellNames", "onRoll", "sendRollLog", "sendGraves", "readPositions", "broadcastPositions"].map(cut),
  "const flows = require('./flows.js')({ send, sessions, possessed, dms, playersOf, hiddenNow: () => false, onShow() {}, onStep: async () => {}, onEnd() {}, step: (a) => step(a) }); let step;",
  "return { send, onRoll, flows, setStep: (f) => (step = f), graves: (g) => { gravesNow = g; sendGraves('all'); }, broadcastPositions, tellNames, handle: async (from, msg) => { switch (msg.type) {", cases("enemy-names"), "} } };"].join("\n");
const bot = new Function(...Object.keys(world), code)(...Object.values(world));
const settle = () => new Promise((r) => setTimeout(r, 20));
const take = async () => { await settle(); const out = structuredClone(got); for (const k in got) got[k].length = 0; return out; };

(async () => {
  const file = path.join(tmp, "names.json");
  game("press", file);
  const press = JSON.parse(fs.readFileSync(file, "utf8"));
  check(["one", "group", "all", "none"].every((k) => press[k].length === 1), "each switch sends one order");

  // An older scene with a creature whose name Foundry showed; two new ones.
  tokens.push(token({ name: "Skeleton Minion 1", displayName: 50, flags: { foundry3d: { enemy: true, type: "skeleton-minion", scene: "hall" } } }));
  await F.startNames({ sceneId: "s" });
  await F.enemyPlace({ sceneId: "s", types: { "skeleton-minion": {} }, list: [1, 2].map((x) => ({ type: "skeleton-minion", scene: "hall", x, z: 0, rot: 0 })) });
  check(tokens.map((t) => t.displayName).join() === "20,20,20" && tokens.map((t) => t.flags.foundry3d.unknown).join() === "1,2,3", "old and new creatures start hidden, in Foundry too, each with its number");
  const people = ["tm", "tm2"].map((id, i) => token({ id, name: ["Mike", "Ann"][i], x: 5000, y: 5300 }));
  const find = tokens.get;
  tokens.get = (id) => people.find((t) => t.id === id) || find(id);
  await F.installRolls();
  const report = [];
  globalThis.window = { __f3dRoll: (e) => { report.push(e); bot.onRoll(e); } };

  // Every kind of message about creature a (and Mike).
  const a = () => ({ id: "a", userId: "", name: "Skeleton Minion 1" }), me = { id: "", userId: "p1", name: "Mike" };
  const say = (id, flavor, speaker) => {
    const m = { id, timestamp: 1, author: users[0], speaker, flavor, content: "", rolls: [], flags: {}, updateSource(c) { put(this.flags, { ...c.flags }); } };
    m.rolls = [{ formula: "1d4", total: 3, result: "3", dice: [] }];
    globalThis.foundry3dRolls.now = { rolls: [] };
    hooks.preCreateChatMessage(m);
    globalThis.foundry3dRolls.now = null;
    hooks.createChatMessage(m);
    return m;
  };
  const everything = async () => {
    bot.send({ to: "all", type: "attack-result", attacker: a(), target: me, weapon: "Claws", hit: true, damage: 1, hp: 7, hpBefore: 8, maxHp: 8 });
    bot.send({ to: "all", type: "attack-result", attacker: me, target: a(), weapon: "Sword", hit: true, damage: 1, hp: 3, hpBefore: 4, maxHp: 4 });
    bot.send({ to: "all", type: "hp-changed", attacker: me, names: "Mike, Skeleton Minion 1", list: [{ ...a(), amount: -1, hp: 3, maxHp: 4 }] });
    bot.send({ to: "all", type: "trigger-hp", id: "a", userId: "", amount: -1, hp: 3, maxHp: 4 });
    bot.send({ to: "all", type: "turn-state", active: true, current: { kind: "enemy", id: "a", name: "Skeleton Minion 1" }, order: [a(), { id: "b", name: "Skeleton Minion 2" }, me] });
    for (const u of ["p1", "gm"]) {
      bot.send({ to: u, type: "prompt", id: 1, step: 1, name: "Mike", title: "Dodge", text: "Skeleton Minion 1 attacks", choices: [{ id: "x", label: "Roll" }] });
      bot.send({ to: u, type: "body", who: { id: "a" }, name: "Skeleton Minion 1", items: [], money: [] });
      bot.send({ to: u, type: "error", message: "Skeleton Minion 1 is dead." });
    }
    bot.send({ to: "all", type: "graves", list: [{ id: "g", name: "Old Ann", how: "Skeleton Minion", by: "a" }] });
    await bot.broadcastPositions();
    return take();
  };
  const said = (list) => JSON.stringify(list);
  const m1 = say("r1", "Trap: Skeleton Minion 1 takes 3 HP (now 1/4).", { actor: "actor", token: "a", alias: "Skeleton Minion" });
  check(JSON.stringify(m1.flags).includes('"a"'), "a chat message keeps which creature it is about");
  bot.setStep(async () => ({ state: {}, shows: [], prompt: { who: "target", title: "Dodge", text: "Skeleton Minion 1 attacks with claws.", choices: [{ id: "r", label: "Roll" }] } }));

  const joined = (name) => [{ to: "all", type: "joined", role: "player", character: { name, hp: 5, maxHp: 5, abilities: {}, weapon: { name: "Sword", ranged: false } }, position: { x: 0, z: 0, y: 0 } }, { to: "all", type: "system", can: ["attack"], initiative: "party" }];
  const screens = { player: [], gm: [] };
  const step = (name, r, labels, log, never, target = "") => {
    screens.player.push({ step: name, messages: [...(screens.player.length ? [] : joined("Mike")), ...r.p1], labels, log, never, target });
    screens.gm.push({ step: name, messages: r.gm, labels: { a: "Skeleton Minion 1", b: "Skeleton Minion 2", c: "Skeleton Minion 3" } });
  };

  await bot.broadcastPositions();
  await bot.flows.begin({ kind: "attack", refs: { attacker: { key: "e:a", tokenId: "a", enemy: true, name: "Skeleton Minion 1" }, target: { key: "p:p1", userId: "p1", name: "Mike" } }, scene: "hall" });
  let r = await everything();
  check(!/Skeleton Minion/.test(said(r.p1)) && !/Skeleton Minion/.test(said(r.p2)), "hidden: no message to a player holds the name");
  const kinds = new Set(r.p1.filter((m) => /Unknown creature 1/.test(said(m))).map((m) => m.type));
  check(["positions", "attack-result", "hp-changed", "turn-state", "prompt", "body", "error", "roll-log"].every((k) => kinds.has(k)), "... each says \"Unknown creature 1\" instead: " + [...kinds].join(", "));
  check(/"name":"Unknown creature 2"/.test(said(r.p1.find((m) => m.type === "turn-state"))), "... and others have other numbers");
  check(r.p1.find((m) => m.type === "graves").list[0].how === "an unknown creature", "... on a gravestone too");
  const hpOf = (list) => said(list.filter((m) => m.type !== "attack-result" || m.target.id)).match(/"(hp|maxHp|hpBefore)":/g);
  check(!hpOf(r.p1.filter((m) => m.type !== "joined")), "no message to a player holds a creature's hit points");
  check(r.p1.find((m) => m.type === "attack-result" && m.target.userId).hp === 7, "... but their own are there");
  check(!/now \d/.test(said(r.p1)) && !/now \d/.test(said(r.gm)), "... nor does an old line of the dice log");
  check(/Skeleton Minion 1/.test(said(r.gm)) && !/Unknown/.test(said(r.gm)) && hpOf(r.gm), "the GM gets names and hit points");
  check(["gm", "p1"].every((u) => r[u].filter((m) => m.type === "positions").every((m) => m.to === u || !m.not?.includes(u))) && r.gm.filter((m) => m.type === "hp-changed").length === 1, "everybody gets each message once");
  step("hidden", r, { a: "", b: "", c: "" }, ["Unknown creature 1"], "Skeleton Minion", "Unknown creature 1");

  // The GM's switches, one after the other.
  const flip = async (order) => { await bot.handle("gm", order); await settle(); return everything(); };
  r = await flip(press.one[0]);
  check(tokens[0].displayName === 30 && tokens[1].displayName === 20, "one shown: Foundry says the same");
  check(/Skeleton Minion 1/.test(said(r.p1)) && !/Skeleton Minion [23]/.test(said(r.p1)) && !/Unknown creature 1/.test(said(r.p1)), "... players read it everywhere, and only that one");
  check(r.p1.some((m) => m.type === "roll-log" && !m.start && /Skeleton Minion 1/.test(said(m))), "... also in lines of the dice log from before");
  check(r.p1.some((m) => m.type === "waiting") && r.p1.some((m) => m.type === "prompt" && m.id === 1 && /Skeleton Minion 1/.test(m.text)), "... and in the question that is open");
  check(!hpOf(r.p1), "... still without hit points");
  step("one shown", r, { a: "Skeleton Minion 1", b: "", c: "" }, ["Skeleton Minion 1"], "Unknown creature 1");
  r = await flip(press.group[0]);
  step("group shown", r, { a: "Skeleton Minion 1", b: "Skeleton Minion 2", c: "Skeleton Minion 3" }, ["Skeleton Minion 1"], "Unknown");
  r = await flip(press.none[0]);
  check(!/Skeleton Minion/.test(said(r.p1)), "all hidden again");
  step("all hidden", r, { a: "", b: "", c: "" }, ["Unknown creature 1"], "Skeleton Minion");
  r = await flip(press.all[0]);
  check(!/Unknown/.test(said(r.p1)), "all shown");
  step("all shown", r, { a: "Skeleton Minion 1", b: "Skeleton Minion 2", c: "Skeleton Minion 3" }, ["Skeleton Minion 1"], "Unknown");
  await bot.handle("p1", press.none[0]).then(() => check(false, "a player can't hide names"), () => check(true, "a player can't switch them"));

  // Changed in Foundry; a restart; placed now; removed.
  tokens[1].displayName = 0;
  r = await everything();
  check(/Unknown creature 2/.test(said(r.p1.filter((m) => m.type === "positions"))), "hidden by hand in Foundry: hidden in the game");
  await F.startNames({ sceneId: "s" });
  check(tokens.map((t) => t.displayName).join() === "30,0,30", "a restart leaves the choice as it is");
  await F.enemyPlace({ sceneId: "s", types: { "skeleton-minion": {} }, list: [{ type: "skeleton-minion", scene: "hall", x: 3, z: 0, rot: 0 }] });
  await F.enemyPlace({ sceneId: "s", types: { "skeleton-minion": {} }, list: [{ type: "skeleton-minion", scene: "cellar", x: 3, z: 0, rot: 0 }] });
  check(tokens[3].displayName === 20 && tokens[3].flags.foundry3d.unknown === 4 && tokens[4].flags.foundry3d.unknown === 1, "one placed later starts hidden");
  await F.enemyScene({ sceneId: "s", id: tokens[4].id, scene: "hall" });
  check(tokens[4].flags.foundry3d.unknown === 5, "one that comes from another scene gets a free number");
  await flip(press.none[0]);
  tokens.splice(0, 1);
  r = await everything();
  check(!/Skeleton Minion/.test(said(r.p1)), "one that is gone stays unknown");
  const again = require(path.join(root, "rules-bot/names.js"))();
  const e = globalThis.foundry3dRolls.entry(m1);
  again.remember(e.c);
  check(!/Skeleton/.test(said(again.view({ type: "roll-log", list: [{ name: e.name, what: e.what }] }, new Set()))), "... also after a restart, in the dice log");

  // Playing: the GM sees what the player sees; who plays or owns a creature knows it.
  tokens.unshift(token({ name: "Skeleton Minion 1", id: "a", displayName: 20, flags: { foundry3d: { enemy: true, unknown: 1, scene: "hall" } } }));
  world.possessed.set("gm", { ownerId: "p1", tokenId: "tm" });
  r = await everything();
  check(!/Skeleton Minion/.test(said(r.gm)) && !hpOf(r.gm) && /Skeleton Minion 1/.test(said(r.gm2)), "a GM who plays Mike gets what Mike's player gets, another GM everything");
  world.possessed.set("gm", { enemy: true, tokenId: "a" });
  r = await everything();
  check(/Skeleton Minion 1/.test(said(r.gm)) && /Unknown creature 2/.test(said(r.gm)), "a GM who plays a creature knows that one");
  world.possessed.delete("gm");
  world.parties.set("p2", [{ enemy: true, tokenId: "a" }]);
  r = await everything();
  check(/Skeleton Minion 1/.test(said(r.p2)) && !/Skeleton Minion/.test(said(r.p1)), "a player who was given a creature knows it, the others don't");

  // Names inside others, and people.
  const N = require(path.join(root, "rules-bot/names.js"))(() => ["Rat"]);
  N.learn([{ id: "x", name: "Goblin 1", bn: "Goblin", nn: 1 }, { id: "y", name: "Goblin 12", bn: "Goblin", nn: 2, ns: 1 }, { id: "z", name: "Rat", bn: "Rat", nn: 3 }], "hall");
  check(N.view({ type: "error", message: "Goblin 1, Goblin 12, Goblins and Rat" }, new Set()).message === "Unknown creature 1, Goblin 12, Goblins and Rat", "only whole names, and never a player's");

  fs.writeFileSync(file, JSON.stringify(screens));
  game("screens", file);
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(bad ? `NAMES: ${bad} problem(s)` : "NAMES: all right");
  process.exit(bad ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
