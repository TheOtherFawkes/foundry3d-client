// Checks how players without a character come into the game: the creation screen, nothing made for
// them, what the GM sees, and "You are ..." on their screen. Runs the whole rules bot against a small
// stand-in for Foundry, together with the real game, which is played with mouse clicks:
//   node tools/check_creation.js        (SHOTS=<folder>: in a window, with pictures of the screens)
const fs = require("fs");
const http = require("http");
const net = require("net");
const os = require("os");
const path = require("path");
const { spawn } = require("child_process");
const root = path.join(__dirname, "..");
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "creation-"));
const shots = process.env.SHOTS || "";
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let bad = 0;
const check = (ok, text) => { console.log((ok ? "ok       " : "PROBLEM  ") + text); if (!ok) bad++; };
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
  addItem(i) { this.items.push(new Doc({ id: newId("item"), type: "misc", system: {}, _stats: { createdTime: Date.now() }, ...i })); this.items.at(-1).getRollData = () => ({}); }
  testUserPermission(u, level) { return (this.ownership[u.id] ?? this.ownership.default) >= { OWNER: 3 }[level]; }
  toObject() { const { id, name, type, img, system, flags, ownership, items } = this; return clone({ _id: id, name, type, img, system, flags, ownership, items: items.map((i) => ({ ...i, getRollData: null })) }); }
  async getTokenDocument(d) { return { toObject: () => ({ name: this.name, actorId: this.id, width: 1, elevation: 0, flags: {}, ...d }) }; }
  async delete() { game.actors.drop(this); }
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
  CONFIG: { Actor: { typeLabels: {} }, MB: { abilitySheetOrder: ["strength", "agility", "presence", "toughness"], armorTiers: {}, itemEquipmentTypes: [], handed: {}, weaponTypes: {} }, Canvas: { detectionModes: {} } },
  document: { createElement: () => ({ set innerHTML(t) { this.textContent = t.replace(/<[^>]*>/g, ""); } }) },
});
// The game system's own generator, as in characters.json.
fs.writeFileSync(path.join(tmp, "generator.mjs"), `
export async function findAllowedClasses() { return globalThis.classes; }
export async function scvmifyActor(actor, cls) {
  await actor.update({ name: "Rolled " + cls.name, "system.hp": { value: 5, max: 5 } });
  actor.addItem({ type: "weapon", name: "Sword", system: { equipped: true, damageDie: "d6", weaponType: "melee" } });
}`);
globalThis.classes = ["Fanged Deserter", "Gutterborn Scum"].map((name, i) => ({ uuid: "class" + i, name }));
globalThis.fromUuid = async (id) => globalThis.classes.find((c) => c.uuid === id);
const hall = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] };
let sceneAsked = 0;
const server = http.createServer((req, res) => {
  if (!req.url.includes("hall.json")) return res.writeHead(404).end();
  if (req.url.includes("?v=")) sceneAsked++;
  res.end(JSON.stringify(hall));
});

// ---------- The bot: all of it, only the browser is left out ----------
function startBot() {
  const dir = path.join(root, "rules-bot");
  const home = path.join(tmp, "bot");
  fs.mkdirSync(home, { recursive: true });
  for (const f of ["config.example.json", "characters.json"]) fs.copyFileSync(path.join(dir, f), path.join(home, f));
  fs.writeFileSync(path.join(home, "current-scene.json"), JSON.stringify({ name: "hall", path: "hall.json", version: "1", worldId: "w" }));
  globalThis.foundry = { utils: { getRoute: (p) => (p.startsWith("systems/") ? "file://" + path.join(tmp, "generator.mjs") : `http://127.0.0.1:${server.address().port}/${p}`), deepClone: clone } };
  let source = fs.readFileSync(path.join(dir, "bot.js"), "utf8").replace(/\r\n/g, "\n");
  source = source.replace("await startFoundry();", "page = stand.page; gameSystem = await Systems.start(page, game.system.id, {}); worldName = 'w';").replace(/^setInterval\(/gm, "stand.timer = setInterval(")
    + "\nstand.message = onMessage; stand.user = onUserConnection; stand.sessions = sessions; stand.making = making;";
  const stand = { page: { evaluate: async (f, a) => (typeof f === "string" ? (0, eval)(f) : clone(await f(clone(a)))) } };
  process.env.FOUNDRY3D_URL = "http://stand-in";
  new Function("require", "__dirname", "stand", source)((f) => require(f.startsWith("./") ? path.join(dir, f) : f), home, stand);
  return stand;
}

// ---------- The game ----------
const bin = path.join(root, "Godot");
const godot = process.env.GODOT || path.join(bin, fs.readdirSync(bin).filter((f) => /^Godot_v.*(linux\.x86_64|win64\.exe)$/.test(f)).pop());
function startGame(userId, bot) {
  return new Promise((ready) => {
    const answers = new Map();
    const g = { sent: [], n: 0 };
    const line = net.createServer((s) => {
      let text = "";
      const write = (o) => s.write(JSON.stringify(o) + "\n");
      g.message = (d) => write({ msg: d });
      g.ask = (cmd) => new Promise((r) => { answers.set(++g.n, r); write({ id: g.n, ...cmd }); });
      g.see = (code) => g.ask({ see: code });
      g.press = async (label) => { const e = await g.ask({ press: label }); if (e) check(false, `press "${label}": ${e}`); };
      g.shot = (name) => (shots ? g.ask({ shot: path.join(shots, name + ".png") }) : null);
      s.on("data", (b) => {
        text += b;
        for (let i; (i = text.indexOf("\n")) >= 0; text = text.slice(i + 1)) {
          const o = JSON.parse(text.slice(0, i));
          if (o.send) { g.sent.push(o.send); if (g.bot && !g.deaf) g.bot.message(o.send); }
          else if (o.id) { answers.get(o.id)(o.v); answers.delete(o.id); }
          else ready(g);
        }
      });
      s.on("error", () => {});
    }).listen(0, "127.0.0.1", () => {
      const home = path.join(tmp, "game-" + userId + ids++);
      fs.mkdirSync(home);
      const p = spawn(godot, [...(shots ? ["--rendering-method", "gl_compatibility"] : ["--headless"]), "--path", path.join(root, "client"), "res://tests/creation_check.tscn", "--",
        "--port=" + line.address().port, "--user=" + userId, "--url=http://127.0.0.1:" + server.address().port],
      { env: { ...process.env, XDG_DATA_HOME: home, XDG_CONFIG_HOME: home, XDG_CACHE_HOME: home, APPDATA: home } });
      const errors = (b) => { const t = String(b); if (process.env.LOG) process.stderr.write(t); if (/SCRIPT ERROR/.test(t)) check(false, userId + ": " + t.trim().slice(0, 600)); };
      p.stdout.on("data", errors);
      p.stderr.on("data", errors);
      g.quit = () => { p.kill(); line.close(); };
    });
    g.bot = bot;
  });
}

// What the stand-in doesn't have (files, playlists) the bot complains about; LOG=1 shows it.
if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  const leave = (id, bot) => { game.users.get(id).active = false; bot.user(id, false); };
  const names = () => game.actors.map((a) => a.name).join();
  const you = (g) => g.see("m.hud.you_label.text if m.hud.you_label.is_visible_in_tree() else ''");

  // ---------- Mörk Borg, with the system's generator ----------
  newWorld("morkborg");
  // What an older version made by itself for Mike: empty, with its token still in the scene.
  const old = await Actor.create({ name: "mike", type: "character" });
  await game.scenes[0].createEmbeddedDocuments("Token", [{ name: "mike", actorId: old.id, actorLink: true, width: 1, x: 5000, y: 5000, hidden: false, flags: { foundry3d: { player: "p1" } } }]);
  // Ann has a character with something in it.
  const ann = await Actor.create({ name: "Ann the Bold", type: "character", ownership: { default: 0, p2: 3 } });
  await game.users.get("p2").update({ character: ann.id });
  let bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.is_open()"), "a player with nothing but an untouched empty character gets the creation screen");
  check(names() === "mike,Ann the Bold" && !bot.sessions.size, "no character is made for them, and the old empty one is still in Foundry");
  await until(() => game.scenes[0].tokens[0].hidden, "... but no longer stands in the scene", 3);
  await until(() => gm.see("m.roll_prompt.wait_box.get_child_count() == 1 and m.roll_prompt.wait_box.get_child(0).text.contains('Mike')"), "the GM sees that Mike is making a character");
  await until(() => sceneAsked === 1, "the scene downloads meanwhile");
  await until(() => mike.see("m.char_creator.types.size() == 1"), "the screen knows what there is to make");
  check(!(await mike.see("m.char_creator.owned_box.visible or m.char_creator.replace_check.visible")), "it shows nothing about characters they don't have");
  for (const [w, h] of [[1280, 720], [1024, 600], [1920, 1080]]) {
    await mike.ask({ size: [w, h] });
    const r = await mike.see("m.char_creator.panel.get_global_rect()");
    check(r[0] >= 0 && r[1] >= 0 && r[0] + r[2] <= w && r[1] + r[3] <= h, `it fits a window of ${w}x${h}: ${r.map(Math.round)}`);
    await mike.shot(`create-${w}`);
  }
  await mike.ask({ key: "Escape" });
  await mike.see("m.char_creator.toggle()");
  check(await mike.see("m.char_creator.is_open()"), "Esc doesn't lead past it into nothing");

  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.roll_box.visible"), "a roll shows");
  await mike.ask({ size: [1024, 600] });
  let r = await mike.see("m.char_creator.panel.get_global_rect()");
  check(r[0] >= 0 && r[1] >= 0 && r[0] + r[2] <= 1024 && r[1] + r[3] <= 600, "the screen with a roll fits a window of 1024x600: " + r.map(Math.round));
  await mike.shot("create-roll-1024");
  await mike.ask({ size: [1280, 720] });
  await mike.shot("create-roll-1280");
  await mike.press("Roll again");
  await wait(600);
  check(game.actors.length === 3, "rolling again leaves only the new roll");
  await mike.press("Leave game");
  leave("p1", bot);
  await until(() => names() === "mike,Ann the Bold", "leaving the screen leaves nothing half-made in Foundry");
  check(await mike.see("m.connect_panel.is_visible_in_tree() and not m.char_creator.is_open()"), "... and leads to the start screen");
  await until(() => gm.see("m.roll_prompt.wait_box.get_child_count() == 0"), "... and the GM no longer waits for them");

  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.types.size() == 1"), "they come back to the screen the next time");
  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.roll_box.visible"), "and roll again");
  const rolledName = await mike.see("m.char_creator.roll_name.text");
  await mike.press("Play " + rolledName);
  await until(() => mike.see("m.joined and m.load_state == ''"), "they enter the world with it", 30);
  check(!(await mike.see("m.making or m.char_creator.is_open()")), "the screen is gone");
  const at = await mike.see("[m.token.position.x, m.token.position.z]");
  check(Math.abs(at[0] - 3) < 0.1 && Math.abs(at[1] - 2) < 0.1, "they stand at the spawn point: " + at);
  check(game.users.get("p1").character?.name === rolledName, "it is their assigned character in Foundry");
  check(sceneAsked === 1, "the scene wasn't downloaded a second time");
  await until(() => gm.see("m.roll_prompt.wait_box.get_child_count() == 0"), "the GM's note is gone");

  // ---------- "You are ..." ----------
  check((await you(mike)) === "You are " + rolledName, "the top of the screen says who they are: " + (await you(mike)));
  await game.users.get("p1").character.update({ name: "Grimwald" });
  await until(async () => (await you(mike)) === "You are Grimwald", "a new name in Foundry shows", 4);
  await ann.update({ ownership: { ...ann.ownership, p1: 3 } });
  const annGame = await enter("p2", bot);
  await until(() => annGame.see("m.joined and not m.making and m.load_state == ''"), "a player with an assigned character goes straight in", 30);
  check((await you(annGame)) === "You are Ann the Bold" && !(await annGame.see("m.char_creator.is_open()")), "... as " + (await you(annGame)));
  check(await annGame.see("m.others.has('p1') and m.looks.has('p1')"), "... and sees how the others look");
  leave("p2", bot);
  const long = "Grimwald Aethelred von Schattenburg zu Untergrund the Thrice Cursed";
  await mike.see("m.hud.change('downloads', {'hidden': true})"); // (the stand-in has no library files, so it would stay)
  const order = ["Grimwald", "Skeleton Minion 1", "Skeleton Minion 2", "Skeleton Warrior 1", "Ann the Bold", "Skeleton Mage 1"];
  for (const [w, h] of [[1280, 720], [1024, 600], [1920, 1080], [2560, 1440]]) {
    await mike.ask({ size: [w, h] });
    for (const name of ["Grimwald", long]) {
      await mike.see(`m.hud.set_name_text("${name}")`);
      await mike.see(`m.hud.set_turn_order(${JSON.stringify(order.map((n, i) => ({ name: n, now: !i, mine: !i })))})`);
      await mike.see("m.hud.set_turn_text('Round 1   YOUR TURN')");
      await wait(250);
      const a = await mike.see("m.hud.rect_of('you')"), b = await mike.see("m.hud.rect_of('turns')");
      const apart = a[0] >= b[0] + b[2] || a[1] >= b[1] + b[3];
      check(apart && a[0] >= 0 && a[1] < h / 5 && a[0] + a[2] <= w && a[1] + a[3] < h / 2, `${w}x${h}: a ${name === long ? "long" : "short"} name stands at the top, clear of the turn order: ${a.map(Math.round)} / ${b.map(Math.round)}`);
      await mike.shot(`you-${w}-${name === long ? "long" : "short"}`);
    }
    await mike.see("m.hud.set_turn_text('')");
  }
  await mike.ask({ size: [1280, 720] });
  await mike.see("m.hud.set_name_text('Grimwald')");
  await mike.shot("you-calm");
  // Another of their characters.
  await until(() => mike.see("m.party.entries.size() == 2"), "a character shared with them is one of theirs");
  await mike.see("m._go_into(m.party.entries.filter(func(e): return not e.current)[0])");
  await until(async () => (await you(mike)) === "You are Ann the Bold", "switching to another character changes the line");
  await mike.see("m.hud.change('you', {'hidden': true})");
  await wait(100);
  check((await you(mike)) === "", "like every piece it can be hidden");
  await mike.see("m.hud.reset_layout()");
  leave("p1", bot);
  await mike.see("m._leave_game('')");

  // ---------- The GM gives them one while they are at it; the bot starts anew ----------
  await game.users.get("p1").update({ character: null });
  for (const a of [...game.actors]) if (a.name !== "mike") await a.delete();
  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.types.size() == 1"), "a player whose character was deleted gets the creation screen");
  await wait(1500);
  const gift = await Actor.create({ name: "Karg", type: "character", ownership: { default: 0, p1: 3 } });
  await game.users.get("p1").update({ character: gift.id });
  await until(() => mike.see("m.char_creator.owned_box.visible and m.char_creator.status.text.contains('Karg')"), "a character the GM assigns meanwhile appears there");
  await mike.ask({ size: [1024, 600] });
  r = await mike.see("m.char_creator.panel.get_global_rect()");
  check(r[1] >= 0 && r[1] + r[3] <= 600, "with that list too it fits a window of 1024x600: " + r.map(Math.round));
  await mike.shot("create-given");
  await mike.press("Play this character");
  await until(() => mike.see("m.joined and m.load_state == ''"), "... and they go in with it", 30);
  check((await you(mike)) === "You are Karg", "... " + (await you(mike)));
  leave("p1", bot);
  await mike.see("m._leave_game('')");

  await game.users.get("p1").update({ character: null });
  const second = await Actor.create({ name: "Vretch", type: "character", ownership: { default: 0, p1: 3 } });
  await second.update({ "system.hp": { value: 3, max: 3 } });
  clearInterval(bot.timer);
  await wait(300);
  for (const t of game.scenes[0].tokens) t.hidden = true;
  bot = startBot();
  await wait(1500);
  gm.bot = bot;
  await gm.see("m._send({'type': 'join'})");
  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.owned.size() == 2"), "a player with characters but none selected chooses, or makes a new one");
  await mike.shot("create-choose");
  clearInterval(bot.timer);
  bot = startBot(); // started anew while they choose
  await wait(1500);
  mike.bot = bot;
  await mike.see("m.char_creator.owned_list.select(1)");
  const pick = await mike.see("m.char_creator.owned[1].name");
  await mike.press("Play this character");
  await until(() => mike.see("m.joined and m.load_state == ''"), "the choice still counts after the bot was started anew", 30);
  check((await you(mike)) === "You are " + pick && game.users.get("p1").character?.name === pick, "... and is their assigned character from now on: " + pick);
  leave("p1", bot);
  await mike.see("m._leave_game('')");
  clearInterval(bot.timer);

  // ---------- A game system nothing is known about ----------
  newWorld("other");
  bot = startBot();
  await wait(1500);
  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.types.size() == 1"), "in a game system without creation data the screen comes too");
  await mike.ask({ size: [1280, 720] });
  await mike.shot("create-other");
  await mike.see("m.char_creator.name_edit.set_text('Bodil')");
  await mike.press("Create and play");
  await until(() => mike.see("m.joined and m.load_state == ''"), "and a blank character leads into the world", 30);
  check((await you(mike)) === "You are Bodil" && names() === "Bodil", "... " + (await you(mike)));

  for (const g of Object.values(games)) g.quit();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(bad ? `CREATION CHECK: ${bad} problem(s)` : "CREATION CHECK: all right");
  process.exit(bad ? 1 : 0);
})();
