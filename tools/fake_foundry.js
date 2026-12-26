// A small Foundry web server on 127.0.0.1 for check_reconnect.js: join page, sessions, game page, Socket.IO
// messages and a world that lives on. The rules bot comes in with its real browser and the games over
// their real connection. It can be stopped, started again, forget its sessions, or have a tunnel's error
// page answer in its place. Its game page is the stand-in for Foundry of stand_in.js, in a browser.
const fs = require("fs");
const http = require("http");
const path = require("path");
const { wsServer: WebSocketServer } = require(path.join(__dirname, "../rules-bot/node_modules/playwright-core/lib/utilsBundle"));

const standIn = fs.readFileSync(path.join(__dirname, "stand_in.js"), "utf8").replace(/\r\n/g, "\n");
const foundry = standIn.slice(standIn.indexOf("// ---------- Foundry ----------"), standIn.indexOf("Object.assign(globalThis, {\n  Hooks"));

// What runs in the browser. START = { user, active, world } comes from the server.
function gamePage() {
  const utils = {
    randomID: () => newId("new"), deepClone: clone, getRoute: (p) => "/" + p,
    getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o),
    setProperty: (o, p, v) => { const ks = p.split("."), last = ks.pop(); ks.reduce((x, k) => (x[k] ??= {}), o)[last] = v; },
  };
  class FilePicker {
    static async browse(_s, dir) { return (await fetch("/browse?" + encodeURIComponent(dir))).json(); }
    static async createDirectory() {}
    static async upload(_s, dir, file) { await fetch("/upload/" + dir + "/" + encodeURIComponent(file.name), { method: "POST", body: file }); return { path: dir + "/" + file.name }; }
  }
  const slow = () => new Promise((r) => setTimeout(r, 2));
  class Item extends Doc {
    getRollData() { return {}; }
    toObject() { const { id, name, type, img, system, flags } = this; return clone({ _id: id, name, type, img, system, flags }); }
  }
  Object.defineProperty(Item.prototype, "documentName", { value: "Item" });
  Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); Object.defineProperty(d, "parent", { value: this }); this.items.push(d); return d; };
  Actor.prototype.createEmbeddedDocuments = async function (_t, l, o) { await slow(); return l.map((i) => this.addItem(o?.keepId ? i : { ...i, _id: undefined })); };
  Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { await slow(); for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
  Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) { await slow(); for (const id of l) this.items.drop(this.items.get(id)); };
  Actor.prototype.getRollData = function () { return this.system; };
  Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };
  class Combat extends Doc {
    documentName = "Combat";
    combatants = new List();
    round = 0; turn = null; started = false;
    static async create(d) { const c = new Combat({ id: newId("combat"), ...d }); c.combatants = new List(); game.combats.push(c); return c; }
    get turns() { return [...this.combatants].sort((a, b) => (b.initiative ?? -1) - (a.initiative ?? -1)); }
    get combatant() { return this.turn === null ? null : this.turns[this.turn]; }
    put(d) { const c = { ...d }; Object.defineProperty(c, "token", { get: () => game.scenes.get("sync").tokens.get(d.tokenId) }); Object.defineProperty(c, "name", { get: () => c.token?.name }); this.combatants.push(c); return c; }
    async createEmbeddedDocuments(_t, l) { return l.map((d) => this.put({ id: newId("fighter"), initiative: null, get getInitiativeRoll() { const c = this; return () => ({ total: 0, async evaluate() { this.total = (c.name === "Mike" ? 6 : 2); } }); }, ...d })); }
    async deleteEmbeddedDocuments(_t, l) { for (const id of l) this.combatants.drop(this.combatants.get(id)); }
    async rollInitiative(l) { for (const id of l) { const c = this.combatants.get(id); c.initiative = c.name === "Mike" ? 6 : 2; } }
    async updateEmbeddedDocuments(_t, l) { for (const { _id, ...c } of l) Object.assign(this.combatants.get(_id), c); }
    _sortCombatants(a, b) { return (b.initiative ?? -1) - (a.initiative ?? -1); }
    isFriendlyCombatant(c) { return c.token?.disposition === 1; }
    async rollAll() { await this.rollInitiative(this.combatants.map((c) => c.id)); }
    async startCombat() { this.started = true; this.round = 1; this.turn = 0; }
    async nextTurn() { if (++this.turn >= this.combatants.length) { this.turn = 0; this.round++; } }
    async delete() { game.combats.drop(this); Hooks.call("deleteCombat", this); }
  }
  class Roll {
    constructor(formula) { this.formula = formula; this.dice = []; this.terms = []; }
    static validate() { return true; }
    async evaluate() { const [, n, f] = this.formula.match(/^(\d*)d(\d+)/); const results = Array.from({ length: Number(n) || 1 }, () => ({ result: 1 + Math.floor(Math.random() * f), active: true })); this.dice.push({ faces: Number(f), results }); this.terms = this.dice; this.total = results.reduce((m, r) => m + r.result, 0); this.result = String(this.total); return this; }
    toJSON() { return { formula: this.formula, total: this.total }; }
  }
  class ChatMessage extends Doc {
    documentName = "ChatMessage";
    static getSpeaker({ actor }) { return { actor: actor?.id, alias: actor?.name }; }
    static async create(d) {
      const m = new ChatMessage({ id: newId("msg"), whisper: [], blind: false, style: 0, timestamp: Date.now(), content: "", ...d, author: null, rolls: [] });
      m.rolls = d.rolls || [];
      m.by(d.author || game.user.id);
      Hooks.call("preCreateChatMessage", m);
      game.messages.push(m);
      Hooks.call("createChatMessage", m);
      return m;
    }
    by(id) { this.from = id; Object.defineProperty(this, "author", { get: () => game.users.get(this.from), set: (v) => { this.from = v; }, enumerable: false }); }
  }
  class JournalEntry extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); j.pages = new List(); game.journal.push(j); return j; } }
  class PlaylistSound extends Doc { documentName = "PlaylistSound"; _createSound() { return null; } }

  Object.assign(globalThis, {
    Hooks, Actor, Combat, Roll, ChatMessage, JournalEntry,
    foundry: { utils, applications: { apps: { FilePicker: { implementation: FilePicker } }, handlebars: { renderTemplate: async (_f, d) => "<p>" + d.cardTitle + "</p>" } } },
    CONST: { USER_ROLES: { GAMEMASTER: 4 }, DOCUMENT_OWNERSHIP_LEVELS: { OBSERVER: 2, OWNER: 3 }, TOKEN_DISPOSITIONS: { HOSTILE: -1, NEUTRAL: 0, FRIENDLY: 1 }, CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 }, PLAYLIST_MODES: { DISABLED: -1, SEQUENTIAL: 0, SHUFFLE: 1, SIMULTANEOUS: 2 } },
    CONFIG: { Actor: { typeLabels: {} }, PlaylistSound: { documentClass: PlaylistSound }, sounds: {}, Canvas: { detectionModes: {} },
      MB: { abilitySheetOrder: ["strength", "agility", "presence", "toughness"], armorTiers: {}, itemEquipmentTypes: ["ammo", "armor", "container", "misc", "scroll", "shield", "weapon"], handed: {}, weaponTypes: {} } },
    classes: ["Fanged Deserter", "Gutterborn Scum"].map((name, i) => ({ uuid: "class" + i, name })),
  });
  globalThis.fromUuid = async (id) => classes.find((c) => c.uuid === id);
  ids = Date.now() % 1e10; // (no number twice, however often the page is loaded)
  newWorld("morkborg");
  Object.assign(game.world, { title: "World" });
  game.modules = new Map([["foundry3d", { active: true }]]);
  game.audio = { locked: true };
  game.settings.get = (_m, k) => (k === "noCanvas" ? !!localStorage.getItem(k) : null); // (of this browser, as there)
  game.settings.set = async (_m, k, v) => localStorage.setItem(k, v ? "1" : "");
  game.tables = new List();
  for (const u of game.users) u.isGM = u.role >= 3;

  // The world as it was left, and every change of it to the server.
  const was = START.world || {};
  for (const a of was.actors || []) game.actors.push(new Actor({ ...a, id: a._id, items: a.items }));
  const scene = game.scenes.get("sync");
  for (const t of was.tokens || []) scene.tokens.push(new Token(t));
  for (const u of game.users) { Object.assign(u, was.users?.[u.id] ? { flags: was.users[u.id].flags, character: game.actors.get(was.users[u.id].character) || null } : {}); u.active = START.active.includes(u.id); }
  for (const j of was.journal || []) { const d = new JournalEntry(j); d.pages = new List(); game.journal.push(d); }
  for (const { from, ...m } of was.messages || []) { const d = new ChatMessage(m); d.by(from); game.messages.push(d); }
  for (const { combatants, ...c } of was.combats || []) { const d = new Combat(c); Object.assign(d, c, { combatants: new List() }); for (const x of combatants) d.put(x); game.combats.push(d); }
  let time = was.time ?? 3 * 86400 + 12 * 3600;
  game.time = { get worldTime() { return time; }, calendar: { days: { hoursPerDay: 24, minutesPerHour: 60, secondsPerMinute: 60 } }, advance: async (d) => { time += d; Hooks.call("updateWorldTime", time, d, {}, "bot"); return time; } };
  const list = new Doc({ id: "tavern", name: "Tavern", mode: -1, playing: true, sorting: "a", channel: "music", fade: null, seed: null });
  Object.defineProperty(list, "sounds", { value: new List() });
  const song = new PlaylistSound({ id: "crowd", name: "Crowd", path: "sounds/crowd.ogg", playing: true, pausedTime: null, repeat: true, volume: 0.5, fade: null, sort: 0, channel: "" });
  Object.defineProperty(song, "parent", { value: list });
  list.sounds.push(song);
  game.playlists.push(list);
  const state = () => JSON.stringify({
    actors: game.actors.map((a) => a.toObject()), tokens: scene.tokens.map((t) => ({ ...t })), time,
    users: Object.fromEntries(game.users.map((u) => [u.id, { flags: u.flags, character: u.character?.id }])), journal: game.journal.map((j) => ({ ...j, pages: undefined })),
    messages: game.messages.map((m) => ({ ...m })), combats: game.combats.map((c) => ({ ...c })),
  });

  // The connection: what Foundry's page does with Socket.IO.
  const on = {}, tell = (e, ...a) => (on[e] || []).forEach((f) => f(...a));
  let ws, tries = 0, sent = "";
  const socket = game.socket = {
    connected: false,
    on: (e, f) => { (on[e] ??= []).push(f); },
    emit: (e, d, o) => { if (socket.connected) ws.send("42" + JSON.stringify([e, d, o])); },
  };
  const connect = () => {
    ws = new WebSocket(`ws://${location.host}/socket.io/?EIO=4&transport=websocket`);
    ws.onmessage = async ({ data }) => {
      if (data[0] === "0") ws.send("40");
      else if (data === "2") ws.send("3");
      else if (data.startsWith("40")) { socket.connected = true; tries = 0; tell("connect"); game.ready = true; }
      else if (data.startsWith("42")) {
        const [e, d, ...more] = JSON.parse(data.slice(2));
        if (e === "active") { const u = game.users.get(d.id); if (u) { u.active = d.on; Hooks.call("userConnected", u, d.on); } }
        else if (e === "run") ws.send("42" + JSON.stringify(["ran", { n: d.n, v: await (0, eval)(d.code) }]));
        else tell(e, d, ...more);
      }
    };
    ws.onclose = () => {
      const had = socket.connected;
      socket.connected = false;
      if (had) tell("disconnect", "transport close");
      // As Foundry does: a few more tries, then it leaves for a page that isn't its own.
      if (++tries > 3) location.href = "/no"; else setTimeout(connect, 700);
    };
  };
  setInterval(() => { if (!socket.connected) return; const s = state(); if (s !== sent) { sent = s; ws.send("42" + JSON.stringify(["world", s])); } }, 60);
  connect();
}

const joinPage = `<!DOCTYPE html><form><select name="userId"><option value=""></option><option value="bot">Bot</option><option value="gm">GM</option></select><input type="password" name="password"><button name="join" type="submit">Join</button></form>
<script>document.forms[0].onsubmit = async (e) => { e.preventDefault(); const f = new FormData(e.target);
const r = await fetch("/join", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ action: "join", userId: f.get("userId"), password: f.get("password") }) });
if (r.ok) location.href = "/game"; };</script>`;

class FakeFoundry {
  constructor(files = {}) {
    this.files = new Map(Object.entries(files)); // path in the data folder -> Buffer
    this.world = null;
    this.users = [["bot", "Bot", 4], ["gm", "GM", 4], ["p1", "Mike", 1], ["p2", "Ann", 1]].map(([_id, name, role]) => ({ _id, name, role }));
    this.sessions = new Map(); // session -> user id
    this.sockets = new Set();  // { ws, user }
    this.error = 0;            // answers everything with this status, as a tunnel without its server does
    this.port = 0;
    this.logins = [];          // who came in through the join form
    this.asked = new Map();
    this.names = true;         // it says who sent a message, as Foundry does (its last argument)
    this.keeps = true;         // it hands a message only to its recipients
    this.n = 0;
  }

  get url() { return "http://127.0.0.1:" + this.port; }

  async start() {
    this.server = http.createServer((req, res) => this.answer(req, res));
    this.wss = new WebSocketServer({ noServer: true });
    this.server.on("upgrade", (req, s, head) => {
      if (this.error) return s.end(`HTTP/1.1 ${this.error} Error\r\n\r\n`);
      this.wss.handleUpgrade(req, s, head, (ws) => this.connected(ws, this.sessions.get(this.session(req))));
    });
    await new Promise((r) => this.server.listen(this.port, "127.0.0.1", r));
    this.port = this.server.address().port;
  }

  // The server is gone, with all its connections. forget: it was restarted, so nobody is logged in any more.
  async stop({ forget = false } = {}) {
    if (forget) this.sessions.clear();
    for (const s of [...this.sockets]) s.ws.terminate();
    this.server.closeAllConnections();
    await new Promise((r) => this.server.close(r));
  }

  // One user's connection breaks.
  cut(user) { for (const s of [...this.sockets]) if (s.user === user) s.ws.terminate(); }
  // A tunnel that lost its server.
  fail(status) {
    this.error = status;
    if (status) for (const s of [...this.sockets]) s.ws.terminate();
  }

  session(req) { return /(?:^|;\s*)session=([^;]*)/.exec(req.headers.cookie || "")?.[1] || ""; }
  active() { return [...new Set([...this.sockets].map((s) => s.user).filter(Boolean))]; }

  answer(req, res) {
    const url = new URL(req.url, this.url), p = decodeURIComponent(url.pathname);
    const html = (t, code = 200, more = {}) => res.writeHead(code, { "Content-Type": "text/html", ...more }).end(t);
    if (this.error) return html(`<title>Error 1033</title>Cloudflare Tunnel error`, this.error);
    const body = async () => { const b = []; for await (const c of req) b.push(c); return Buffer.concat(b); };
    const sid = this.session(req);
    if (p === "/join" && req.method === "POST") {
      return body().then((b) => {
        const d = JSON.parse(b);
        const id = d.userId;
        this.sessions.set(sid, id);
        this.logins.push(id);
        res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify({ request: "join", status: "success", redirect: "/game" }));
      });
    }
    if (p === "/join") {
      this.sessions.delete(sid); // Foundry's join page logs whoever opens it out
      const s = sid || "s" + ++this.n + Math.random().toString(36).slice(2);
      return html(joinPage, 200, { "Set-Cookie": `session=${s}; Path=/` });
    }
    if (p === "/game") {
      const user = this.sessions.get(sid);
      if (!user) return res.writeHead(302, { Location: "/join" }).end();
      return html(`<!DOCTYPE html><script>const START = ${JSON.stringify({ user, active: [...this.active(), user], world: this.world }).replace(/</g, "\\u003c")};\n${foundry}\n(${gamePage})();</script>`);
    }
    if (p.startsWith("/systems/")) return res.writeHead(200, { "Content-Type": "text/javascript" }).end(`export async function findAllowedClasses() { return globalThis.classes; }\nexport async function scvmifyActor() {}\nexport async function rollPartyInitiative() { const r = await new Roll("1d6").evaluate(); await ChatMessage.create({ content: "initiative", rolls: [r] }); }`);
    if (p === "/browse") {
      const dir = decodeURIComponent(url.search.slice(1));
      return res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify({ files: [...this.files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] }));
    }
    if (p.startsWith("/upload/")) return body().then((b) => { this.files.set(p.slice(8), b); res.end("{}"); });
    const f = this.files.get(p.slice(1));
    return f ? res.end(f) : html("not found", 404);
  }

  connected(ws, user) {
    const me = { ws, user };
    const say = (s, ...a) => s.ws.send("42" + JSON.stringify(a));
    const before = this.active();
    this.sockets.add(me);
    ws.send('0{"sid":"x","upgrades":[],"pingInterval":25000,"pingTimeout":20000}');
    const alive = setInterval(() => ws.send("2"), 25000);
    ws.on("error", () => {});
    ws.on("close", () => {
      clearInterval(alive);
      this.sockets.delete(me);
      if (user && !this.active().includes(user)) for (const s of this.sockets) if (s.user) say(s, "active", { id: user, on: false });
    });
    ws.on("message", (b) => {
      const t = String(b);
      if (t === "40") {
        ws.send('40{"sid":"x"}');
        say(me, "session", { sessionId: "x", userId: user || null });
        if (user && !before.includes(user)) for (const s of this.sockets) if (s.user && s !== me) say(s, "active", { id: user, on: true });
      } else if (t.startsWith("42")) {
        const ask = /^42(\d+)\["getJoinData"/.exec(t); // the join page's list of users
        if (ask) return void ws.send(`43${ask[1]}` + JSON.stringify([{ users: this.users, activeUsers: this.active() }]));
        const [e, d, o] = JSON.parse(t.slice(2).replace(/^\d+/, ""));
        if (e === "world") this.world = JSON.parse(d);
        else if (e === "ran") { this.asked.get(d.n)?.(d.v); this.asked.delete(d.n); }
        else if (e === "module.foundry3d") for (const s of [...this.sockets]) if (s !== me && s.user && (!this.keeps || !o?.recipients || o.recipients.includes(s.user))) say(s, e, d, ...(this.names ? [user] : []));
      }
    });
  }

  // Runs code in the game page of the rules bot, as somebody who works in Foundry would.
  async run(code) {
    const s = [...this.sockets].find((o) => o.user === "bot");
    if (!s) return undefined;
    const n = ++this.n;
    return new Promise((r) => { this.asked.set(n, r); s.ws.send("42" + JSON.stringify(["run", { n, code }])); setTimeout(() => r(undefined), 3000); });
  }
}
// A folder with all of the rules bot, its scene "hall" shown. RULES_BOT=<folder>: another version of it.
function botFolder() {
  const { tmp, root } = require("./stand_in");
  const from = process.env.RULES_BOT || path.join(root, "rules-bot"), to = fs.mkdtempSync(path.join(tmp, "rules-bot-"));
  for (const e of fs.readdirSync(from)) {
    if (/^(node_modules|\.|scenes$|import$|config\.json|current-scene|fights|library-)/.test(e)) continue;
    fs.cpSync(path.join(from, e), path.join(to, e), { recursive: true });
  }
  fs.symlinkSync(fs.realpathSync(path.join(root, "rules-bot/node_modules")), path.join(to, "node_modules"), "junction");
  fs.writeFileSync(path.join(to, "current-scene.json"), JSON.stringify({ name: "hall", path: "worlds/w/foundry3d-scenes/hall.json", version: "1", worldId: "w" }));
  return to;
}
// The whole rules bot with its browser, a program of its own, in the world of F.
function startBot(F, again = "") { // again: the folder of an earlier one, with all it kept
  const { spawn } = require("child_process");
  const to = again || botFolder();
  const bot = { log: "", dir: to };
  bot.p = spawn(process.execPath, ["bot.js"], { cwd: to, env: { ...process.env, FOUNDRY3D_URL: F.url, FOUNDRY3D_BOT_USER: "Bot", FOUNDRY3D_BOT_PASSWORD: "", FOUNDRY3D_LIBRARY: "" } });
  for (const s of [bot.p.stdout, bot.p.stderr]) s.on("data", (b) => { bot.log += b; if (process.env.LOG) process.stderr.write("BOT " + b); });
  bot.p.on("exit", (c) => { bot.ended = c ?? -1; });
  bot.says = (t) => bot.log.includes(t);
  bot.count = (t) => bot.log.split(t).length - 1;
  return bot;
}

module.exports = { FakeFoundry, startBot, botFolder };
