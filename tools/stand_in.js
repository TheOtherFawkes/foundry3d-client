// A small stand-in for Foundry with the whole rules bot and the real game around it, for the checks
// that play the game with mouse clicks (check_creation.js, check_music.js).  STOP=1: ends at the first problem.
const fs = require("fs");
const http = require("http");
const net = require("net");
const os = require("os");
const path = require("path");
const { spawn } = require("child_process");
const root = path.join(__dirname, "..");
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "foundry3d-check-"));
const shots = process.env.SHOTS || "";
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let bad = 0;
const check = (ok, text) => { console.log((ok ? "ok       " : "PROBLEM  ") + text); if (!ok) { bad++; if (process.env.STOP) process.exit(1); } };
async function until(fn, text, seconds = 15) {
  for (const end = Date.now() + seconds * 1000; Date.now() < end; await wait(60)) if (await fn()) return check(true, text);
  check(false, text);
}

// ---------- Foundry ----------
let ids = 0;
const newId = (p) => p + String(++ids).padStart(4, "0");
const clone = (v) => (v === undefined ? undefined : structuredClone(v));
const put = (o, set) => { for (const [k, v] of Object.entries(set)) { const ks = k.split("."), last = ks.pop(); ks.reduce((x, p) => (x[p] ??= {}), o)[last] = clone(v); } };
class List extends Array {
  static get [Symbol.species]() { return Array; }
  get(id) { return this.find((d) => d.id === id); }
  get contents() { return [...this]; }
  get size() { return this.length; }
  drop(d) { this.splice(this.indexOf(d), 1); }
}
const hooks = {};
const Hooks = { on: (k, f) => ((hooks[k] ??= []).push(f), f), off: (k, f) => { hooks[k] = (hooks[k] || []).filter((x) => x !== f); }, call: (k, ...a) => (hooks[k] || []).forEach((f) => f(...a)) };
class Doc {
  constructor(d) { this.flags = {}; Object.assign(this, clone(d)); }
  getFlag(s, k) { return this.flags?.[s]?.[k]; }
  async setFlag(s, k, v) { await this.update({ [`flags.${s}.${k}`]: v }); }
  async unsetFlag(s, k) { delete this.flags?.[s]?.[k]; }
  updateSource(c) { put(this, c); }
  async update(c) { put(this, c); if (this.documentName) Hooks.call("update" + this.documentName, this, c); return this; }
}
let template = {};
class Actor extends Doc {
  static TYPES = ["base", "character", "creature"];
  documentName = "Actor";
  effects = new List();
  constructor(d) {
    super({ img: "icons/mystery-man.svg", ownership: { default: 0 }, ...d });
    this.system = { ...clone(template), ...clone(d.system) };
    this.items = new List(...[]);
    for (const i of d.items || []) this.addItem(i);
  }
  // Status effects as Foundry has them: an active effect with its statuses.
  get statuses() { return new Set(this.allApplicableEffects().filter((e) => !e.disabled).flatMap((e) => [...e.statuses])); }
  given = []; // effects that items give
  allApplicableEffects() { return [...this.effects, ...this.given]; }
  get temporaryEffects() { return this.allApplicableEffects().filter((e) => !e.disabled && e.statuses.size); }
  addEffect(d) {
    const e = Object.assign(new Doc({ id: newId("effect"), ...d }), { statuses: new Set(d.statuses || []), parent: this });
    e.delete = async () => this.effects.drop(e);
    this.effects.push(e);
    return e;
  }
  async toggleStatusEffect(id, { active }) {
    const s = CONFIG.statusEffects.find((o) => o.id === id);
    const have = this.effects.filter((e) => e.statuses.size === 1 && e.statuses.has(id));
    if (active && !have.length) return this.addEffect({ name: s.name, img: s.img, statuses: [id] });
    if (!active) for (const e of have) await e.delete();
  }
  addItem(i) { this.items.push(new Doc({ id: newId("item"), type: "misc", system: {}, _stats: { createdTime: Date.now() }, ...i })); this.items.at(-1).getRollData = () => ({}); }
  testUserPermission(u, level) { return (this.ownership[u.id] ?? this.ownership.default) >= { OWNER: 3 }[level]; }
  toObject() { const { id, name, type, img, system, flags, ownership, items } = this; return clone({ _id: id, name, type, img, system, flags, ownership, items: items.map((i) => ({ ...i, getRollData: null })) }); }
  async getTokenDocument(d) { const more = {}; return { updateSource(c) { Object.assign(more, c); }, toObject: () => ({ name: this.name, actorId: this.id, width: 1, elevation: 0, flags: {}, ...d, ...more }) }; }
  async delete() { game.actors.drop(this); }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) this.items.drop(this.items.get(id)); }
  static async create(d) {
    const a = new Actor({ id: newId("actor"), _stats: { createdTime: Date.now() }, ...d });
    a.ownership = { ...a.ownership, bot: 3 };
    Hooks.call("preCreateActor", a);
    if (world.system === "morkborg") a.addItem({ type: "class", name: "Classless Adventurer" }); // as that system does
    game.actors.push(a);
    return a;
  }
}
class Token extends Doc {
  get actor() { return game.actors.get(this.actorId); }
  toObject() { const { documentName, ...d } = this; return clone(d); }
}
const user = (id, name, role) => new Doc({ id, name, role, active: false, character: null });
const world = { system: "" };
const relay = []; // what the bot sent: { to, not, d }
function newWorld(system) {
  world.system = system;
  template = { hp: { value: 1, max: 1 }, omens: { value: 0, max: 0 }, abilities: { strength: { value: 0 }, agility: { value: 0 }, presence: { value: 0 }, toughness: { value: 0 } } };
  Actor.TYPES = system === "morkborg" ? ["base", "character", "creature"] : ["base", "hero", "monster"];
  const users = new List(user("bot", "Bot", 4), user("gm", "GM", 4), user("p1", "Mike", 1), user("p2", "Ann", 1));
  for (const u of users) {
    const update = u.update.bind(u);
    u.update = (c) => update(typeof c.character === "string" ? { ...c, character: null } : c).then(() => { if (typeof c.character === "string") u.character = game.actors.get(c.character) || null; });
  }
  const tokens = new List();
  const scene = new Doc({ id: "sync", name: "3D Sync Grid", grid: { size: 100, distance: 1 }, dimensions: { sceneX: 0, sceneY: 0, sceneWidth: 10000, sceneHeight: 10000 } });
  scene.tokens = tokens;
  scene.createEmbeddedDocuments = async (_t, l) => l.map((d) => { const t = new Token({ id: newId("token"), ...d }); tokens.push(t); return t; });
  // As Foundry without a canvas: they are gone, then it stumbles.
  scene.deleteEmbeddedDocuments = async (_t, l) => { for (const id of l) tokens.drop(tokens.get(id)); throw new TypeError("Cannot read properties of null (reading 'clipboard')"); };
  scene.updateEmbeddedDocuments = async (_t, l) => { for (const { _id, ...c } of l) await tokens.get(_id).update(c); };
  const scenes = new List(scene);
  globalThis.game = {
    actors: new List(), users, user: users[0], scenes, journal: new List(), items: new List(), packs: new List(), messages: new List(), playlists: new List(), folders: new List(), combats: new List(),
    world: { id: "w" }, system: { id: system, title: system }, i18n: { localize: (k) => k, lang: "en" }, settings: { settings: new Map(), get: () => null },
    socket: { emit: (_e, d, o) => { relay.push({ to: o ? o.recipients : ["gm", "p1", "p2"], d: clone(d) }); } },
  };
}
Object.assign(globalThis, {
  Hooks, Actor, window: globalThis, ChatMessage: {}, Roll: class {},
  CONST: { USER_ROLES: { GAMEMASTER: 4 }, DOCUMENT_OWNERSHIP_LEVELS: { OWNER: 3 }, TOKEN_DISPOSITIONS: { HOSTILE: -1, NEUTRAL: 0, FRIENDLY: 1 } },
  CONFIG: { statusEffects: [], Actor: { typeLabels: {} }, MB: { abilitySheetOrder: ["strength", "agility", "presence", "toughness"], armorTiers: {}, itemEquipmentTypes: [], handed: {}, weaponTypes: {} }, Canvas: { detectionModes: {} } },
  document: { createElement: () => ({ set innerHTML(t) { this.textContent = t.replace(/<[^>]*>/g, ""); } }) },
  DOMParser: class { parseFromString(t) { return { body: { textContent: t.replace(/<[^>]*>/g, "") } }; } },
});
// The game system's own generator, as in characters.json.
fs.writeFileSync(path.join(tmp, "generator.mjs"), `
export async function findAllowedClasses() { return globalThis.classes; }
export async function scvmifyActor(actor, cls) {
  await actor.update({ name: "Rolled " + cls.name, "system.hp": { value: 5, max: 5 } });
  actor.addItem({ type: "weapon", name: "Sword", system: { equipped: true, damageDie: "d6", weaponType: "melee" } });
  for (const c of globalThis.companions || []) await Actor.create(c); // (and what comes along with them)
}`);
globalThis.classes = ["Fanged Deserter", "Gutterborn Scum"].map((name, i) => ({ uuid: "class" + i, name }));
globalThis.fromUuid = async (id) => globalThis.classes.find((c) => c.uuid === id);
const hall = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] };
const files = new Map(); // what lies in Foundry's data folder besides that: path -> Buffer
let sceneAsked = 0;
const server = http.createServer((req, res) => {
  const file = files.get(decodeURIComponent(req.url.split("?")[0].slice(1)));
  if (file) return res.end(file);
  if (!req.url.includes("hall.json")) return res.writeHead(404).end();
  if (req.url.includes("?v=")) sceneAsked++;
  res.end(JSON.stringify(hall));
});

// ---------- The bot: all of it, only the browser is left out ----------
// more = what else runs once its page is there; page = what else the page can do.
// The cleaning of texts needs a real browser and has its own check there (check_clean_text.js).
const CLEAN = " globalThis.f3dClean = (t) => String(t ?? '');";
function startBot(more = "", page = {}) {
  const dir = path.join(root, "rules-bot");
  const home = path.join(tmp, "bot");
  fs.mkdirSync(home, { recursive: true });
  for (const f of ["config.example.json", "characters.json"]) fs.copyFileSync(path.join(dir, f), path.join(home, f));
  fs.writeFileSync(path.join(home, "current-scene.json"), JSON.stringify({ name: "hall", path: "hall.json", version: "1", worldId: "w" }));
  globalThis.foundry = { ...globalThis.foundry, utils: { getRoute: (p) => (p.startsWith("systems/") ? "file://" + path.join(tmp, "generator.mjs") : `http://127.0.0.1:${server.address().port}/${p}`), deepClone: clone } };
  let source = fs.readFileSync(path.join(dir, "bot.js"), "utf8").replace(/\r\n/g, "\n");
  source = source.replace("await startFoundry();", "page = stand.page; gameSystem = await Systems.start(page, game.system.id, {}); await learnSystem(page); await page.evaluate(Turns.install, Systems.METRES); await page.evaluate(Acts.install); await page.evaluate(Turns.sweep); await page.evaluate(Story.install); worldName = 'w';" + more + CLEAN).replace(/^setInterval\(/gm, "stand.timer = setInterval(")
    + "\nstand.message = (d, sender = d.from) => onMessage(d, sender); stand.user = onUserConnection; stand.sessions = sessions; stand.making = making; stand.run = (code) => eval(code);";
  const stand = { page: { ...page, evaluate: async (f, a) => (typeof f === "string" ? (0, eval)(f) : clone(await f(clone(a)))) } };
  process.env.FOUNDRY3D_URL ||= "http://stand-in"; // (a check that needs answers about files sets the address of server)
  new Function("require", "__dirname", "stand", source)((f) => require(f.startsWith("./") ? path.join(dir, f) : f), home, stand);
  return stand;
}

// ---------- The game ----------
const bin = path.join(root, "Godot");
const godot = process.env.GODOT || path.join(bin, fs.readdirSync(bin).filter((f) => /^Godot_v.*(linux\.x86_64|win64\.exe)$/.test(f)).pop());
// A player's build: the game without the asset library, which then has to come from Foundry.
function bareClient() {
  const to = path.join(tmp, "bare");
  if (fs.existsSync(to)) return to;
  fs.mkdirSync(to);
  for (const e of fs.readdirSync(path.join(root, "client"), { withFileTypes: true })) {
    if (e.name === "assets" || e.name === "assets-external") continue;
    const from = path.join(root, "client", e.name);
    if (e.isDirectory()) fs.symlinkSync(from, path.join(to, e.name), "junction");
    else fs.copyFileSync(from, path.join(to, e.name));
  }
  return to;
}
// real: the address of a server (fake_foundry.js) the game connects to itself, in place of the bot here.
// how: { exe: a built game to run in place of the source, home: the folder of its own files, of an earlier one }
function startGame(userId, bot, bare = false, real = "", how = {}) {
  return new Promise((ready) => {
    const answers = new Map();
    const g = { sent: [], n: 0 };
    const line = net.createServer((s) => {
      let text = "";
      const write = (o) => s.write(JSON.stringify(o) + "\n");
      g.message = (d, by = "bot") => write({ msg: d, by }); // by = the user Foundry names as its sender
      g.ask = (cmd) => new Promise((r) => { answers.set(++g.n, r); write({ id: g.n, ...cmd }); });
      g.see = (code) => g.ask({ see: code });
      g.press = async (label) => { const e = await g.ask({ press: label }); if (e) check(false, `press "${label}": ${e}`); };
      g.shot = (name) => (shots ? g.ask({ shot: path.join(shots, name + ".png") }) : null);
      s.on("data", (b) => {
        text += b;
        for (let i; (i = text.indexOf("\n")) >= 0; text = text.slice(i + 1)) {
          const o = JSON.parse(text.slice(0, i));
          if (o.send) { g.sent.push(o.send); if (g.bot && !g.deaf) g.bot.message(o.send, userId); }
          else if (o.id) { answers.get(o.id)(o.v); answers.delete(o.id); }
          else ready(g);
        }
      });
      s.on("error", () => {});
    }).listen(0, "127.0.0.1", () => {
      const home = how.home || path.join(tmp, "game-" + userId + ids++);
      fs.mkdirSync(home, { recursive: true });
      const p = g.p = spawn(how.exe || godot, [...(shots ? ["--rendering-method", "gl_compatibility", "--audio-driver", "Dummy"] : ["--headless"]), ...(how.exe ? ["--audio-driver", "Dummy"] : ["--path", bare ? bareClient() : path.join(root, "client"), "res://tests/creation_check.tscn"]), "--",
        "--port=" + line.address().port, "--user=" + userId, "--url=" + (real || "http://127.0.0.1:" + server.address().port), ...(real ? ["--real=1"] : [])],
      { env: { ...process.env, XDG_DATA_HOME: home, XDG_CONFIG_HOME: home, XDG_CACHE_HOME: home, APPDATA: home } });
      g.home = home;
      p.on("exit", (c) => { g.ended = c ?? -1; });
      const errors = (b) => { const t = String(b); if (process.env.LOG) process.stderr.write(t); if (/SCRIPT ERROR/.test(t) && !how.breaks) check(false, userId + ": " + t.trim().slice(0, 600)); };
      p.stdout.on("data", errors);
      p.stderr.on("data", errors);
      g.quit = () => { p.kill(); line.close(); };
      process.on("exit", () => p.kill());
    });
    g.bot = bot;
  });
}

module.exports = { tmp, root, shots, wait, check, until, newId, clone, List, Hooks, Doc, Actor, relay, newWorld, files, server, startBot, startGame,
  problems: () => bad, sceneAsked: () => sceneAsked };
