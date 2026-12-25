// The adventure "The Crooked Tower" (tools/adventures/crooked-tower.json, made for the game of 2026-12-22) as a GM
// would run it: imported into a stand-in world, shown, and walked from the gate to the glass sun with the walking
// keys and E. Every trigger goes off, the wrong turns too.
//   node tools/check_tower.js        (LOG=1: what they say; SHOTS=<folder> under xvfb-run: pictures)
const fs = require("fs");
const path = require("path");
const { tmp, root, shots, wait, check, until, newId, clone, List, Hooks, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const NAME = "crooked-tower", file = path.join(root, "tools/adventures", NAME + ".json");
const tower = JSON.parse(fs.readFileSync(file, "utf8"));

// ---------- What this needs of Foundry ----------
let d20 = 2;
class Item extends Doc {
  static TYPES = ["misc", "weapon", "armor"];
  documentName = "Item";
  getRollData() { return this.system; }
  toObject() { const { id, name, type, img, system, flags } = this; return clone({ _id: id, name, type, img, system, flags }); }
}
Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); Object.defineProperty(d, "parent", { value: this }); this.items.push(d); return d; };
Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };
Actor.prototype.createEmbeddedDocuments = async function (t, l) { return l.map((d) => (t === "Item" ? this.addItem(d) : this.addEffect(d))); };
Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) { for (const id of l) this.items.drop(this.items.get(id)); };
const make = Actor.create;
let made = 0;
Actor.create = (d) => make.call(Actor, { id: "Actor" + String(++made).padStart(11, "0"), ...d }); // Foundry's ids have 16 letters and digits
class Combat extends Doc {
  documentName = "Combat";
  combatants = new List();
  round = 0; turn = null; started = false;
  static async create(d) { const c = new Combat({ id: newId("combat"), ...d }); c.combatants = new List(); game.combats.push(c); return c; }
  get turns() { return [...this.combatants].sort((a, b) => (b.initiative ?? -1) - (a.initiative ?? -1)); }
  get combatant() { return this.turn === null ? null : this.turns[this.turn]; }
  async createEmbeddedDocuments(_t, l) { return l.map((d) => { const token = game.scenes.get("sync").tokens.get(d.tokenId); const c = { id: newId("fighter"), name: token.name, token, initiative: null, get getInitiativeRoll() { const c = this; return () => ({ total: 0, async evaluate() { this.total = (c.name === "Gret" ? 6 : 2); } }); }, ...d }; this.combatants.push(c); return c; }); }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) this.combatants.drop(this.combatants.get(id)); }
  async rollInitiative(l) { for (const id of l) this.combatants.get(id).initiative = this.combatants.get(id).name === "Gret" ? 6 : 2; }
  async updateEmbeddedDocuments(_t, l) { for (const { _id, ...c } of l) Object.assign(this.combatants.get(_id), c); }
  async rollAll() { await this.rollInitiative(this.combatants.map((c) => c.id)); }
  async startCombat() { this.started = true; this.round = 1; this.turn = 0; }
  async nextTurn() { if (++this.turn >= this.combatants.length) { this.turn = 0; this.round++; } }
  async delete() { game.combats.drop(this); Hooks.call("deleteCombat", this); }
}
const folders = new Set(["worlds/w/foundry3d-scenes"]);
class FilePicker {
  static async browse(_s, dir) {
    if (!folders.has(dir)) throw new Error("no such folder");
    return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, f) { files.set(dir + "/" + f.name, Buffer.from(await f.arrayBuffer())); return { path: dir + "/" + f.name }; }
}
Object.assign(globalThis, {
  Item, Combat,
  foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } }, handlebars: { renderTemplate: async (_f, d) => "<p>" + d.cardTitle + "</p>" } } },
  Folder: { create: async (d) => { const f = new Doc({ id: newId("folder"), ...d }); game.folders.push(f); return f; } },
  JournalEntry: class extends Doc { pages = []; static async create(d) { const j = new JournalEntry({ id: newId("journal"), ownership: { default: 0 }, ...d }); game.journal.push(j); return j; } },
  DOMParser: class { parseFromString(t) { return { body: { textContent: t.replace(/<[^>]*>/g, "") }, querySelector: () => null }; } },
  Roll: class { // a d20 shows what is set here, any other die 1
    constructor(formula, data) { this.formula = formula.replace(/@([\w.]+)/g, (_, k) => k.split(".").reduce((o, p) => o?.[p], data) ?? 0); this.dice = []; this.terms = []; }
    async evaluate() {
      this.total = this.formula.split("+").map((p) => p.trim()).reduce((n, p) => {
        const [, count, faces] = p.match(/^(\d*)d(\d+)$/) || [];
        if (!faces) return n + Number(p);
        const results = Array.from({ length: Number(count) || 1 }, () => ({ result: faces === "20" ? d20 : 1, active: true }));
        this.dice.push({ faces: Number(faces), results });
        this.terms.push({ results });
        return n + results.reduce((m, r) => m + r.result, 0);
      }, 0);
      this.result = String(this.total);
      return this;
    }
    async toMessage(d) { return ChatMessage.create({ ...d, rolls: [this] }); }
    toJSON() { return { formula: this.formula, total: this.total }; }
  },
  ChatMessage: class extends Doc {
    documentName = "ChatMessage";
    static getSpeaker({ actor }) { return { actor: actor?.id, alias: actor?.name }; }
    static async create(d) {
      const m = new ChatMessage({ id: newId("msg"), whisper: [], blind: false, style: 0, timestamp: Date.now(), content: "", ...d, rolls: [] });
      m.rolls = d.rolls || [];
      m.author = game.user;
      Hooks.call("preCreateChatMessage", m);
      game.messages.push(m);
      Hooks.call("createChatMessage", m);
      return m;
    }
  },
});

if (!process.env.LOG) console.warn = console.error = console.info = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [], notices = [], sounds = [];
  let said = [], shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error") errors.push(d.message);
    if (d.type === "away-notice") notices.push(d.text);
    if (d.type === "trigger-say") { said.push(d.text); if (process.env.LOG) console.log("         \"" + d.text + '"'); }
    if (d.type === "trigger-sound") sounds.push(d.sound);
    for (const id of to) if (d.to === "all" || d.to === id || !d.to) games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  Hooks.callAll = Hooks.call;
  Doc.prototype.getFlag = function (s, k) { return k.split(".").reduce((o, p) => o?.[p], this.flags?.[s]); };
  Object.assign(CONST, { CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 } });
  CONFIG.sounds = { dice: "dice.wav" };
  for (const u of game.users) u.isGM = u.role >= 3;
  const sync = game.scenes.get("sync");
  sync.deleteEmbeddedDocuments = async (_t, ids) => { for (const id of ids) sync.tokens.drop(sync.tokens.get(id)); };
  const gret = await Actor.create({ name: "Gret", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 20, max: 20 }, abilities: { strength: { value: 0 }, agility: { value: 0 }, presence: { value: 0 }, toughness: { value: 0 } } },
    items: [{ name: "Sword", type: "weapon", system: { equipped: true, weaponType: "melee", damageDie: "d6", handed: 1 } }] });
  gret.getRollData = () => gret.system;
  await game.users.get("p1").update({ character: gret.id });
  const orvaneActor = await Actor.create({ name: "Orvane", type: "creature", system: { hp: { value: 14, max: 14 }, attack: "Glass knife d6", morale: 9, armor: "" } });

  // ---------- Import, as a file laid in the folder ----------
  const importDir = path.join(tmp, "bot", "import");
  fs.mkdirSync(importDir, { recursive: true });
  fs.copyFileSync(file, path.join(importDir, NAME + ".json"));
  const bot = startBot(`Object.assign(globalThis.foundry.utils, { randomID: () => String(Math.random()), getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o), setProperty: (o, p, v) => { const k = p.split("."), l = k.pop(); k.reduce((x, n) => (x[n] ??= {}), o)[l] = v; } });
    window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls); await page.evaluate(F.installAreas, 1.5); initiative = await page.evaluate(F.initiativeMode, {});`, { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1500, 900] }); await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm");
  await until(() => gm.see("m.joined"), "the GM is in", 40);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" }); // Scene mode reads the import folder
  await until(() => fs.existsSync(path.join(importDir, "done", NAME + ".json")) || fs.existsSync(path.join(importDir, "failed", NAME + ".json")), "the file is read", 60);
  check(fs.existsSync(path.join(importDir, "done", NAME + ".json")), "... and nothing was wrong with it");
  const saved = JSON.parse(files.get(`worlds/w/foundry3d-scenes/${NAME}.json`)), parts = (s) => Object.fromEntries(Object.entries(s).filter(([, v]) => Array.isArray(v)).map(([k, v]) => [k, v.length]));
  const lost = Object.entries(parts(tower.scene)).filter(([k, n]) => (parts(saved)[k] ?? 0) !== n).map(([k, n]) => `${k} ${parts(saved)[k] ?? 0} of ${n}`);
  check(!lost.length, "all of it is saved" + (lost.length ? ", but not: " + lost.join(", ") : ""));
  await gm.ask({ do: `m._open_scene('${NAME}')` });
  await until(() => gm.see(`m.dm.loaded_scene == '${NAME}' and m.load_state == ''`), "the GM opens it", 120);
  const built = await gm.see("m.dm.triggers.size()");
  check(built === tower.logic.triggers.length, `with its ${built} triggers`);
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: NAME }, "gm");
  const p = await enter("p1");
  await until(() => p.see(`m.joined and m.load_state == '' and m.last_scene.size() and m.last_scene[0] == '${NAME}'`), "the player is there", 120);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  bot.message({ from: "gm", to: "bot", type: "enemy-place", scene: NAME, enemies: [{ type: "", ref: { src: "world", id: orvaneActor.id }, model: "skeleton-mage", x: 2.5, z: -8, y: 12, rot: 3.14 }] }, "gm");
  await until(() => p.see("m.enemies.size() == 1"), "Orvane waits at the top");

  // ---------- Walking: the real keys, along the way the game finds ----------
  await p.ask({ do: `m.set_meta("pf", load("res://pathfind.gd").new(m.view))` });
  const at = () => p.see("[m.token.position.x, m.token.position.y, m.token.position.z]");
  const plan = async (from, to) => {
    await p.ask({ do: `m.set_meta("pf_ok", false); (func(): m.set_meta("pf_ok", await m.get_meta("pf").ready(m.get_tree()))).call()` });
    for (let i = 0; i < 600 && !(await p.see(`m.get_meta("pf_ok")`)); i++) await wait(100);
    return JSON.parse(await p.see(`JSON.stringify((func(w): return {"r": w["reached"], "l": w["locked"], "p": w["points"].map(func(q): return [q.x, q.y, q.z])}).call(m.get_meta("pf").find(Vector3(${from}), Vector3(${to}))))`));
  };
  const door = async () => {
    // As a player would: a shut door in the way is opened with E.
    if ((await p.see(`(func(i): return i >= 0 and not m.view.door_open.has(m.view.door_key(i)) and m.view.door_info[i]["k"] != "hidden").call(m.view.usable_door_near(Vector2(m.token.position.x, m.token.position.z), 1.6, m.token.position.y))`))) {
      await p.ask({ key: "E" });
      await wait(900);
    }
  };
  let shot = 0;
  // until: ends the walk when it is true (a trigger that moves us away).
  const go = async (x, y, z, label, end = () => false) => {
    const from = await at(), way = await plan(from, [x, y, z]);
    let ok = way.r && !way.l, stuck = "";
    if (shots) {
      // (drawing without a graphics card is too slow to steer: along the way in steps)
      let [px, py, pz] = from;
      for (const q of ok ? way.p : []) {
        const n = Math.max(1, Math.ceil(Math.hypot(q[0] - px, q[2] - pz) / 0.8)), [ax, ay, az] = [px, py, pz];
        for (let i = 1; i <= n && !(await end()); i++) {
          [px, py, pz] = [ax + ((q[0] - ax) * i) / n, ay + ((q[1] - ay) * i) / n, az + ((q[2] - az) * i) / n];
          await p.ask({ do: `m.token.position = Vector3(${px}, m.view.ground_at(Vector2(${px}, ${pz}), ${py} + 0.3), ${pz}); m.token.rotation.y = ${Math.atan2(ax - q[0], az - q[2])}` });
          await door();
        }
      }
      await wait(800);
    }
    for (const q of ok && !shots ? way.p : []) {
      let best = Infinity, still = Date.now();
      for (;;) {
        if (await end()) break;
        const a = await at(), d = Math.hypot(q[0] - a[0], q[2] - a[2]);
        if (d < 0.15) break;
        if (d < best - 0.05) [best, still] = [d, Date.now()];
        else if (Date.now() - still > 1500 && Date.now() - still < 1700) await door();
        else if (Date.now() - still > 6000) { stuck = `stuck at ${a.map((v) => v.toFixed(2))} on the way to ${q.map((v) => v.toFixed(2))}`; break; }
        // (the way is made for creatures, which are 3 cm narrower: past a corner a player steps aside)
        const aside = Date.now() - still > 700 ? ["strafe_right", "strafe_left"][Math.floor((Date.now() - still) / 700) % 2] : "";
        if (aside) await p.ask({ do: `Input.action_press("${aside}"); m.get_tree().create_timer(0.05).timeout.connect(func(): Input.action_release("${aside}"))` });
        await p.ask({ do: `m.token.rotation.y = ${Math.atan2(-(q[0] - a[0]), -(q[2] - a[2]))}; Input.action_press("move_forward")` });
        await wait(d < 0.6 ? 5 : 30);
        if (d < 0.6) await p.ask({ do: `Input.action_release("move_forward")` });
      }
      if (stuck) break;
    }
    await p.ask({ do: `Input.action_release("move_forward")` });
    const a = await at();
    if (await end()) ok = true;
    else if (ok) ok = !stuck && Math.abs(a[1] - y) < 0.3;
    check(ok, `   walks to ${label}` + (ok ? "" : way.l ? ": a locked door is in the way" : stuck ? ": " + stuck : way.r ? `: ends at ${a.map((v) => v.toFixed(2))}` : `: no way, only to ${way.p.at(-1)?.map((v) => v.toFixed(2))}`));
    await wait(400);
    if (shots) await p.shot(`${String(++shot).padStart(2, "0")}-${label.replace(/\W+/g, "-")}`);
    return ok;
  };
  const says = (text, label) => until(() => said.some((t) => text.test(t)), `   ${label}: "${text.source}"`, 8);
  const use = async (hint, text) => {
    said = [];
    await until(() => p.see(`(m._use_spot_here() == ${JSON.stringify(hint)})`), `   E would: ${hint}`, 3);
    await wait(750);
    await p.ask({ key: "E" });
    await says(text, "E");
    await wait(500);
  };
  const doorKey = Object.fromEntries(tower.scene.doors.map((d) => [d[4], [d[0], d[1], d[5]].map((v) => v.toFixed(2)).join(",")]));
  const open = (name) => p.see(`m.view.door_open.has("${doorKey[name]}")`);
  const hp = () => gret.system.hp.value;
  const plain = (n) => n.replace(/ \d+$/, "");
  const fight = async (names) => {
    await until(() => p.see("m.turn_active"), "   a fight begins", 12);
    await until(() => { const c = game.combats[0]; return c && names.every((n) => c.combatants.some((o) => plain(o.name) === n)) && c.combatants.some((o) => o.name === "Gret"); }, "   ... with Gret, " + names.join(", "));
    await wait(1200);
    const me = await at();
    for (const t of sync.tokens.filter((o) => o.flags.foundry3d?.enemy && names.includes(plain(o.name)))) {
      const e = await p.see(`(func(e): return [e["node"].position.x, e["node"].position.y, e["node"].position.z]).call(m.enemies["${t.id}"])`);
      const w = await plan(e, me);
      check(w.r && !w.l, `   ... ${t.name} finds a way to them from ${e.map((v) => v.toFixed(1))}` + (w.r ? "" : `, only to ${w.p.at(-1)?.map((v) => v.toFixed(1))}`));
    }
    if (shots) await p.shot(`${String(++shot).padStart(2, "0")}-fight`);
    bot.message({ from: "gm", to: "bot", type: "turn-stop", scene: NAME }, "gm");
    await until(async () => !(await p.see("m.turn_active")), "   the GM ends it");
    const dead = sync.tokens.filter((t) => t.flags.foundry3d?.enemy && plain(t.name) !== "Orvane").map((t) => t.id);
    bot.message({ from: "gm", to: "bot", type: "enemy-delete", scene: NAME, ids: dead }, "gm");
    await until(() => p.see("m.enemies.size() == 1"), "   ... and clears them away");
  };

  console.log("-- the levers");
  const start = await at();
  check(Math.hypot(start[0], start[2] - 17) < 1.6, "the player stands at the gate");
  await go(0, 0, 9.5, "the hall behind the tower door");
  await says(/Three levers wait/, "going in");
  await go(-3, 0, 8, "the crow lever");
  await go(0, 0, 7, "the moon lever");
  let before = hp();
  await use("Pull the moon lever", /The crow screams/);
  check(hp() === before - 1, "   ... and it hurts");
  await go(-3, 0, 8, "the crow lever");
  await use("Pull the crow lever", /folds its wings/);
  check((await open("Flag crow")) === true, "   ... the crow is down");
  await go(3, 0, 8, "the ember lever");
  before = hp();
  await use("Pull the ember lever", /levers snap back/);
  check(hp() === before - 1 && (await open("Flag crow")) === false, "   ... it hurts, the crow is up again");
  await go(-3, 0, 8, "the crow lever again");
  await use("Pull the crow lever", /folds its wings/);
  await go(0, 0, 7, "the moon lever again");
  await use("Pull the moon lever", /silver moon/);
  await go(3, 0, 8, "the ember lever again");
  await use("Pull the ember lever", /Stone grinds aside/);
  await until(() => open("Hall passage"), "   the hall passage is open", 3);
  await go(0, 0, 0, "the hall itself");
  await go(5, 0, 5, "the foot of the stairs");
  console.log("-- the library");
  await go(-7.4, 4, 0, "the library");
  await says(/all blank/, "going in");
  const locked = await plan(await at(), [-5, 4, 5]);
  check(locked.l || !locked.r, "   the gate to the stairs is locked");
  await go(-9.9, 4, 0, "the chained book");
  await until(() => p.see(`(m._use_spot_here() == "Open the chained book")`), "   the book is in reach", 3);
  d20 = 2;
  await use("Open the chained book", /reads you instead/);
  await fight(["Skeleton Warrior", "Skeleton Mage"]);
  await until(() => open("Library gate"), "   the gate is open", 3);
  console.log("-- the lamp");
  await go(0, 8, 0, "the lamp room");
  d20 = 2;
  before = hp();
  said = [];
  await go(9, 8, 0, "the black glass", async () => said.length > 0);
  await says(/glass floor swallows/, "a failed test");
  await wait(400);
  check(await p.see(`m.say_label.visible and m.roll_prompt.feed_box.get_child_count() > 0 and not Rect2(m.say_label.global_position, m.say_label.get_combined_minimum_size()).intersects(m.roll_prompt.feed_box.get_global_rect())`), "   ... the text stands clear of the dice");
  await until(async () => { const a = await at(); return Math.hypot(a[0], a[2]) < 0.6 && Math.abs(a[1] - 4) < 0.3; }, "   ... and they are back on the library landing", 5);
  check(hp() === before - 1, "   ... hurt");
  await go(9.9, 8, 0, "the flame, over the glass that has had its fun");
  await use("Take the bottled flame", /whispers the names/);
  check(gret.items.some((i) => i.name === "Bottled flame"), "   the bottled flame is theirs");
  if (!shots) check(await p.see(`m.say_label.text.contains("Gret got Bottled flame.") and m.say_label.text.contains("whispers")`), "   both lines can be read");
  check(await p.see(`m.view.sticker_fx.states.get("way up", false)`), "   the way up shows");
  await until(() => open("Lamp door"), "   the lamp door is open", 3);
  console.log("-- the glass sun");
  await go(0, 12, 0, "the top of the tower");
  await go(0, 12, -7, "Orvane");
  await says(/My leftovers/, "going in");
  await fight(["Orvane", "Skeleton Minion"]);
  await go(0, 12, -9.8, "the glass sun");
  before = hp();
  await use("Smash the glass sun", /does not break/);
  check(hp() === before - 1, "   ... it burns");
  d20 = 15;
  await use("Smash the glass sun", /lamps of Sallow Mere/);

  // ---------- Afterwards ----------
  check(["thud", "click", "bell", "whoosh", "alarm"].every((s) => sounds.includes(s)), "all its sounds were played: " + [...new Set(sounds)]);
  const states = relay.filter((r) => r.d.type === "trigger-state").at(-1)?.d.ran || {};
  const never = tower.logic.triggers.filter((t) => !states[t.id]?.n).map((t) => t.name);
  check(!never.length, "every trigger went off" + (never.length ? ", but not: " + never.join(", ") : ""));
  bot.message({ from: "gm", to: "bot", type: "triggers-reset", scene: NAME }, "gm");
  await until(async () => (await open("Library gate")) === false && (await open("Hall passage")) === false, "Reset triggers shuts the doors again");
  const real = errors.filter((e) => !/rules-bot.log/.test(e)); // (the stand-in has no playlists)
  check(!real.length, "no errors" + (real.length ? ": " + [...new Set(real)].join(" | ") : ""));
  check(!notices.filter((t) => /line \d|can't/.test(t)).length, "no script complained" + (notices.length ? ": " + [...new Set(notices)].join(" | ") : ""));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? problems() + " problems" : "All fine");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
