// Checks things that were built apart, together: trading and looting, chat and dice in a fight, the
// world clock over soft edges, and music, clock and Stop all for somebody who joins late. The whole
// rules bot and real games around a small stand-in for Foundry; no real Foundry is ever touched:
//   node tools/check_together.js        (SHOTS=<folder> under xvfb-run: with pictures; LOG=1: what they say)
const path = require("path");
const fs = require("fs");
const { root, wait, check, until, newId, clone, List, Hooks, Doc, Actor, relay, newWorld, files, server, shots, startBot, startGame, problems } = require("./stand_in");

if (!process.env.LOG) console.warn = console.error = () => {};
const H = 3600, D = 24 * H;

// ---------- Foundry, as far as these need it ----------
const utils = {
  randomID: () => newId("new"),
  getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o),
  setProperty: (o, p, v) => { const ks = p.split("."), last = ks.pop(); ks.reduce((x, k) => (x[k] ??= {}), o)[last] = v; },
};
class Item extends Doc {
  documentName = "Item";
  getRollData() { return {}; }
  toObject() { const { id, name, type, img, system, flags } = this; return clone({ _id: id, name, type, img, system, flags }); }
}
Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); Object.defineProperty(d, "parent", { value: this }); this.items.push(d); return d; };
Actor.prototype.createEmbeddedDocuments = async function (_t, l, o) { await wait(1); const made = l.map((i) => this.addItem(o?.keepId ? i : { ...i, _id: undefined })); made.forEach((i) => Hooks.call("createItem", i)); return made; };
Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { await wait(1); for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) { await wait(1); for (const id of l) { const i = this.items.get(id); if (!i) throw new Error("no such item"); this.items.drop(i); Hooks.call("deleteItem", i); } };
Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };
globalThis.Combat = class extends Doc {
  documentName = "Combat";
  combatants = new List();
  round = 0; turn = null; started = false;
  static async create(d) { const c = new Combat({ id: newId("combat"), ...d }); c.combatants = new List(); game.combats.push(c); return c; }
  get turns() { return [...this.combatants].sort((a, b) => (b.initiative ?? -1) - (a.initiative ?? -1)); }
  get combatant() { return this.turn === null ? null : this.turns[this.turn]; }
  async createEmbeddedDocuments(_t, l) { return l.map((d) => { const token = game.scenes.get("sync").tokens.get(d.tokenId); const c = { id: newId("fighter"), name: token.name, token, initiative: null, ...d }; this.combatants.push(c); return c; }); }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) this.combatants.drop(this.combatants.get(id)); }
  async rollInitiative(l) { for (const id of l) { const c = this.combatants.get(id); c.initiative = { Gret: 6, Vark: 4 }[c.name] ?? 2; } }
  async rollAll() { await this.rollInitiative(this.combatants.map((c) => c.id)); }
  async startCombat() { this.started = true; this.round = 1; this.turn = 0; }
  async nextTurn() { if (++this.turn >= this.combatants.length) { this.turn = 0; this.round++; } }
  async delete() { game.combats.drop(this); Hooks.call("deleteCombat", this); }
};
class PlaylistSound extends Doc { documentName = "PlaylistSound"; constructor(d, parent) { super({ pausedTime: null, repeat: false, volume: 0.5, fade: null, sort: 0, channel: "", ...d }); this.id = newId("sound"); Object.defineProperty(this, "parent", { value: parent }); } _createSound() { return null; } }
class Audio { set src(_p) { setTimeout(() => this.onerror?.(), 5); } removeAttribute() {} }
class FilePicker {
  static async browse(_s, dir) { return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] }; }
  static async createDirectory() {}
  static async upload(_s, dir, file) { const b = Buffer.from(await file.arrayBuffer()); files.set(dir + "/" + file.name, b); if (file.name === "hall.json") files.set("hall.json", b); return { path: dir + "/" + file.name }; }
}
Object.assign(globalThis, { Audio, foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } } });
globalThis.JournalEntry = class extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); game.journal.push(j); return j; } };
const look = (t) => ({ t, s: 1, r: 0, c: "ffffff" });
const scene = { format: 1, textures: [look("planks"), look("plaster"), look("grass"), look("dirt")], sky: { k: "day", c: 1 },
  rooms: [{ p: [[-9, -7], [-3, -7], [-3, -1], [-9, -1]], h: 2.5, f: 0, w: 1 }],
  grounds: [{ p: [[-12, -12], [12, -12], [12, 12], [-12, 12]], f: 2, y: 0, u: 1 }, { p: [[0, -4], [6, -4], [6, 4], [0, 4]], f: 3, y: 0, u: 1 }],
  soft: [{ p: [[-12, -12], [12, -12], [12, 12], [-12, 12]], y: 0, w: 0.6 }], spawn: [3, 2, 0] };
files.set("hall.json", Buffer.from(JSON.stringify(scene)));
files.set("worlds/w/foundry3d-scenes/hall.json", files.get("hall.json"));
files.set("foundry3d-sounds/Tavern.ogg", fs.readFileSync(path.join(root, "client/sounds/crowd_loop.ogg")));

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [], got = { gm: [], p1: [], p2: [] };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    const { d } = relay[shown];
    if (d.to !== "all" && d.to !== id) continue;
    if (d.type === "error") errors.push(id + ": " + d.message);
    got[id]?.push(d);
    games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  CONFIG.MB.itemEquipmentTypes = ["ammo", "armor", "container", "misc", "scroll", "shield", "weapon"];
  Object.assign(CONST, { CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 }, PLAYLIST_MODES: { DISABLED: -1, SEQUENTIAL: 0, SHUFFLE: 1, SIMULTANEOUS: 2 } });
  CONFIG.PlaylistSound = { documentClass: PlaylistSound };
  CONFIG.sounds = {};
  game.audio = { locked: true };
  game.tables = new List();
  for (const u of game.users) u.isGM = u.role >= 3;
  const plain = (t) => t.replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&amp;/g, "&");
  globalThis.DOMParser = class { parseFromString(t) { return { body: { textContent: plain(t) }, querySelector: () => null }; } };
  globalThis.Roll = class {
    constructor(formula) { this.formula = formula; this.dice = []; this.terms = []; }
    static validate() { return true; }
    async evaluate() { const [, n, f] = this.formula.match(/^(\d*)d(\d+)/); const results = Array.from({ length: Number(n) || 1 }, () => ({ result: 1 + Math.floor(Math.random() * f), active: true })); this.dice.push({ faces: Number(f), results }); this.total = results.reduce((m, r) => m + r.result, 0); this.result = String(this.total); return this; }
    toJSON() { return { formula: this.formula, total: this.total }; }
  };
  const messages = game.messages;
  globalThis.ChatMessage = class extends Doc {
    documentName = "ChatMessage";
    static getSpeaker({ actor }) { return { actor: actor?.id, alias: actor?.name }; }
    static async create(d) {
      const m = new ChatMessage({ id: newId("msg"), whisper: [], blind: false, style: 0, timestamp: Date.now(), author: game.user.id, content: "", ...d, rolls: [] });
      m.rolls = d.rolls || [];
      Object.defineProperty(m, "author", { get: () => game.users.get(m._author), set: (id) => { m._author = id; }, enumerable: false });
      m.author = d.author || game.user.id;
      Hooks.call("preCreateChatMessage", m);
      messages.push(m);
      Hooks.call("createChatMessage", m);
      return m;
    }
  };
  let world = 3 * D + 12 * H;
  game.time = { get worldTime() { return world; }, calendar: { days: { hoursPerDay: 24, minutesPerHour: 60, secondsPerMinute: 60 } }, advance: async (d) => { world += d; Hooks.call("updateWorldTime", world, d, {}, "bot"); return world; } };
  const tavern = new Doc({ id: "tavern", documentName: "Playlist", name: "Tavern", mode: -1, playing: true, sorting: "a", channel: "music", fade: null, seed: null });
  Object.defineProperty(tavern, "sounds", { value: new List() });
  const spread = (o, c) => { for (const [k, v] of Object.entries(c)) if (k !== "_id" && k !== "sounds") utils.setProperty(o, k, clone(v)); };
  tavern.updateEmbeddedDocuments = async (_t, l) => { for (const c of l) { const x = tavern.sounds.get(c._id); spread(x, c); Hooks.call("updatePlaylistSound", x, c); } };
  tavern.update = async (c) => { spread(tavern, c); await tavern.updateEmbeddedDocuments("PlaylistSound", c.sounds || []); Hooks.call("updatePlaylist", tavern, c); };
  tavern.sounds.push(new PlaylistSound({ name: "Crowd", path: "foundry3d-sounds/Tavern.ogg", playing: true, repeat: true, volume: 0.5 }, tavern));
  game.playlists.push(tavern);

  const person = async (name, user, items, silver) => {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 }, system: { hp: { value: 5, max: 5 }, silver }, items });
    a.getRollData = () => a.system;
    await game.users.get(user).update({ character: a.id });
    return a;
  };
  const gret = await person("Gret", "p1", [{ name: "Arrow", type: "ammo", system: { quantity: 10 } }], 2);
  const vark = await person("Vark", "p2", [{ name: "Scroll of Fire", type: "scroll", system: { quantity: 1 } }], 3);
  const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 0, max: 4 }, silver: 7 }, items: [
    { name: "Arrow", type: "ammo", system: { quantity: 5 } }, { name: "Rusty key", type: "misc", system: { quantity: 1 } }, { name: "Knife", type: "weapon", system: { quantity: 1, equipped: true } }] });
  await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: goblin.id, width: 1, x: 5250, y: 5250, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const everybody = { gret, vark, goblin };
  const has = (a) => [...a.items.filter((i) => i.type !== "class").map((i) => `${i.name}:${i.system.quantity ?? 1}`).sort(), "silver:" + (a.system.silver || 0)].join(" ");
  const all = () => Object.values(everybody).map(has).join(" | ");
  const sum = () => { const n = {}; for (const part of all().split(/ \| | (?=[A-Z]|silver)/)) { const [k, v] = part.split(":"); n[k] = (n[k] || 0) + Number(v); } return JSON.stringify(Object.entries(n).sort()); };

  const page = { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } };
  const bot = startBot(` Object.assign(globalThis.foundry.utils, page.utils); await page.evaluate(Trade.install); window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls);
    globalThis.__f3dClock = (r) => clock.heard(r); await page.evaluate(Clock.install); await music.start(page); combatMusic(); initiative = await page.evaluate(F.initiativeMode, { mode: "individual" });`, page);
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm"), mike = await enter("p1");
  await until(() => gm.see("m.joined and m.load_state == ''"), "the GM is in", 30);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);

  // ---------- Somebody joins late ----------
  const playing = (g) => g.see("m.mix_player._on.values().filter(func(c): return c['p'].playing).map(func(c): return [c['e']['name'], c['p'].get_playback_position(), c['p'].stream.get_length()])");
  await until(async () => (await playing(mike)).length === 1, "music plays for whoever is there");
  await gm.ask({ do: "m.dm.send.call({'type': 'clock-set', 'sec': 66600})" });
  await until(() => mike.see("m.view.clock.text() == '18:30'"), "it is 18:30");
  await wait(2500);
  let ann = await enter("p2");
  await until(() => ann.see("m.joined and m.load_state == ''"), "somebody joins late", 30);
  await until(async () => (await playing(ann)).length === 1, "... and hears the music");
  const [a, b] = await Promise.all([playing(mike), playing(ann)]);
  const apart = Math.abs(a[0][1] - b[0][1]);
  check(Math.min(apart, a[0][2] - apart) < 0.7, `... at the same place as the others (${a[0][1].toFixed(1)} s and ${b[0][1].toFixed(1)} s)`);
  check(await ann.see("m.view.clock.text() == '18:30'"), "... and has the time");
  bot.message({ to: "bot", from: "gm", type: "music-do", what: "stopAll" });
  await until(async () => !(await playing(ann)).length && !(await playing(mike)).length, "Stop all: nobody hears anything");
  games.p2.quit();
  game.users.get("p2").active = false;
  bot.user("p2", false);
  await wait(500);
  ann = await enter("p2");
  await until(() => ann.see("m.joined and m.load_state == ''"), "they join again meanwhile", 30);
  await wait(1500);
  check(await ann.see("m.view.fx.hushed") && !(await playing(ann)).length, "... and it stays silent for them too");
  bot.message({ to: "bot", from: "gm", type: "music-do", what: "hush", on: false });
  await until(async () => !(await ann.see("m.view.fx.hushed")), "... until the GM lets sounds go on");

  // ---------- The clock over soft edges ----------
  const bands = (g) => g.see("m.view.soft_fx.ground.tiles.size()");
  const soft = (g) => g.see("JSON.stringify([m.view.soft, m.view.sky.get('c')])");
  const light = (g) => g.see("m.view.env.ambient_light_color.get_luminance()");
  const before = [await soft(mike), await bands(mike)];
  check(JSON.parse(before[0])[0].length === 1 && JSON.parse(before[0])[1] === 1, "the scene has soft edges and follows the clock");
  await gm.ask({ do: "m.dm.send.call({'type': 'clock-set', 'sec': 43200})" });
  await wait(3500);
  const noon = await light(mike);
  for (const g of [mike, ann]) await g.ask({ do: "m.token.position = Vector3(3, 0, 5.5) if m.link.user_id == 'p1' else Vector3(4, 0, 5.5); m.token.rotation.y = 0.0; m.look_pitch = -0.5; m._update_camera()" });
  await mike.shot("together_noon");
  await gm.ask({ do: "m.dm.send.call({'type': 'clock-set', 'sec': 82800})" });
  await wait(3500);
  await mike.shot("together_night");
  check((await light(mike)) < noon * 0.5, `at night it is darker (${noon.toFixed(2)}, ${(await light(mike)).toFixed(2)})`);
  check(before[0] === (await soft(mike)) && before[1] === (await bands(mike)), "... and the soft edges are what they were");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM opens the scene", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.dm.send.call({'type': 'clock-set', 'run': 'speed', 'speed': 60})" });
  await gm.ask({ do: "m.dm.smoother._all(0.9)" });
  await gm.ask({ do: "m.dm._check_unsaved()" });
  await until(async () => /0\.9/.test(await soft(mike)), "soft edges changed while the time runs: the player has them");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await until(async () => (await soft(mike)) === before[0], "... undone: the player has the old ones");
  const t = await mike.see("m.view.clock.of_day()");
  check(t > 82800 || t < 3600, "... and the time isn't undone with it");
  check((await gm.see("m.view.clock.run")) === "speed", "... it goes on running");
  const file = JSON.parse(files.get("worlds/w/foundry3d-scenes/hall.json"));
  check(file.sky.c === 1 && file.soft.length === 1, "Foundry keeps both");
  await gm.ask({ do: "m.dm.send.call({'type': 'clock-set', 'run': ''})" });
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });

  // ---------- Trading and looting ----------
  const w = "m.trade_window.", id = (x, name) => x.items.find((i) => i.name === name).id;
  const reply = (g) => g.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" });
  const place = async () => { for (const [g, x] of [[mike, 2.5], [ann, 3.5]]) await g.ask({ do: `m.token.position = Vector3(${x}, 0, 3.8); m.token.rotation.y = 0.0; m._send_path(true)` }); await wait(700); };
  const trade = async () => {
    await mike.ask({ do: w + "ask({'userId': 'p2'})" });
    await until(() => ann.see("m.roll_prompt.panel.visible"), "the other one is asked to trade");
    await reply(ann);
    await until(async () => (await mike.see(w + "is_open()")) && (await ann.see(w + "is_open()")), "the trade is open");
  };
  const give = (g, x, name, n) => g.ask({ do: `${w}_give("${id(x, name)}", false, ${n})` });
  const agree = async () => {
    for (const g of [mike, ann]) await until(() => g.see(`${w}_seq == int(${w}trade.get('seq', -1))`), "the offer has arrived", 5);
    await mike.press("Agree");
    await until(() => ann.see("'Gret agrees' in m.trade_window.state.text"), "one agrees");
    await ann.press("Agree");
    await until(async () => !(await mike.see(w + "is_open()")), "both agree, and it is done");
    await wait(300);
  };
  const lootAll = async (what) => {
    if (await mike.see("m.loot_window.is_open()")) await mike.ask({ do: "m.loot_window.close()" });
    await until(() => mike.see("str(m._body_near(false)) != ''"), "a body at their feet");
    await mike.ask({ do: "m._use_nearby()" });
    await until(() => mike.see("m.loot_window.is_open()"), what);
  };
  await place();
  const whole = sum(), first = all();
  await lootAll("the body opens");
  await trade();
  check(await mike.see("m.loot_window.is_open()"), "... and stays open beside a trade");
  await give(mike, gret, "Arrow", 4);
  await mike.shot("together_trade_loot");
  await mike.press("Take all");
  await until(() => has(goblin) === "silver:0", "everything is taken from the body: " + all());
  check(has(gret) === "Arrow:15 Knife:1 Rusty key:1 silver:9", "... and Gret has it: " + has(gret));
  await until(() => mike.see("'Rusty key' in str(m.trade_window.trade)"), "the open trade lists what was just looted");
  await until(() => ann.see("'(x4)' in str(m.trade_window.theirs.find_children('*', 'Label', true, false).map(func(l): return l.text))"), "... and still offers 4 arrows");
  await give(mike, gret, "Knife", 1);
  await agree();
  check(has(vark).startsWith("Arrow:4 Knife:1 Scroll of Fire:1") && sum() === whole, "looted things change hands, nothing is lost or doubled: " + all());

  // ---------- Chat and dice in a fight ----------
  Object.assign(goblin.system, { silver: 7 });
  gret.system.silver = 2;
  for (const [x, l] of [[gret, [["Arrow", "ammo", 10]]], [vark, [["Scroll of Fire", "scroll", 1]]], [goblin, [["Arrow", "ammo", 5], ["Rusty key", "misc", 1], ["Knife", "weapon", 1]]]]) {
    await x.deleteEmbeddedDocuments("Item", x.items.filter((i) => i.type !== "class").map((i) => i.id));
    await x.createEmbeddedDocuments("Item", l.map(([name, type, quantity]) => ({ name, type, system: { quantity } })));
  }
  check(all() === first, "as at the start: " + all());
  bot.message({ to: "bot", from: "gm", type: "turn-start", scene: "hall", members: [{ userId: "p1" }, { userId: "p2" }] });
  for (const g of [mike, ann]) { await until(() => g.see("m.roll_prompt.panel.visible"), "a player is asked for initiative"); }
  await mike.ask({ key: "T" });
  await until(() => mike.see("m.roll_log.is_open() and m.roll_log.chat.line.has_focus()"), "T opens the chat while the roll waits");
  await mike.ask({ type: "rr" });
  await wait(300);
  check(await mike.see("m.roll_prompt.panel.visible and m.roll_log.chat.line.text == 'rr'"), "an R in the chat doesn't roll");
  await mike.ask({ do: "m.roll_log.chat.line.text = ''" });
  await reply(mike); await reply(ann);
  await until(() => mike.see("m.my_turn"), "the fight is on, it is Gret's turn");
  const at = await mike.see("str(m.token.position)");
  await mike.ask({ do: "m.roll_log.chat.line.grab_focus(); m.roll_log.chat.line.edit()" });
  await mike.ask({ type: "wasd next turn" });
  await mike.ask({ key: "Enter" });
  await until(() => messages.contents.at(-1)?.content.includes("wasd next turn"), "what Gret writes goes to Foundry's chat");
  await until(() => ann.see(`not m.roll_log.find("${messages.contents.at(-1).id}").is_empty()`), "... and Ann has it");
  await wait(500);
  check((await mike.see("m.my_turn and not m.turn_waiting")) && at === (await mike.see("str(m.token.position)")), "... and Enter there doesn't end the turn, nor do letters walk");
  const n = messages.length;
  bot.message({ to: "bot", from: "p2", type: "chat-say", text: "hurry up", whom: "" });
  bot.message({ to: "bot", from: "p2", type: "dice-roll", formula: "1d20", show: "all" });
  await until(() => messages.length === n + 2, "whose turn it isn't can write and roll too");
  check(!errors.some((e) => /turn/.test(e)), "... without being told to wait");
  await until(() => mike.see("m.my_turn"), "it is still Gret's turn");

  // ---------- Looting and trading in one turn, then Reset turn ----------
  await mike.ask({ key: "Escape" });
  await mike.ask({ do: "m.roll_log.close()" });
  const turnOf = async () => {
    await lootAll("the body opens in the fight");
    await mike.press("Take all");
    await until(() => has(goblin) === "silver:0", "looted");
    await trade();
    await give(mike, gret, "Knife", 1);
    await give(mike, gret, "Arrow", 12);
    await mike.ask({ do: `${w}_give("system.silver", true, 8)` });
    await agree();
    check(has(vark) === "Arrow:12 Knife:1 Scroll of Fire:1 silver:11", "traded on: " + all());
  };
  await turnOf();
  await mike.ask({ key: "Escape" });
  bot.message({ to: "bot", from: "p1", type: "turn-reset" });
  await until(() => all() === first, "Reset turn: everything is back, on the body too", 6);
  console.log("         " + all());
  await until(() => mike.see("m.my_turn and not m.turn_waiting"), "and the turn begins anew");
  await place();
  await turnOf();
  // Vark has used up some of it: the trade can't go back.
  await vark.deleteEmbeddedDocuments("Item", [id(vark, "Knife")]);
  bot.message({ to: "bot", from: "p1", type: "turn-reset" });
  await wait(1500);
  const names = Object.fromEntries(JSON.parse(sum()));
  check(names.Arrow === 15 && !names.Knife && names["Rusty key"] === 1 && names.silver === 12, "Reset turn with a trade that has to stay: nothing twice, nothing lost: " + all());

  check(!errors.length, "no errors: " + errors.join(" / "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `TOGETHER: ${problems()} problem(s)` : "TOGETHER: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
