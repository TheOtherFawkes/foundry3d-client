// Checks "Fill the scene": what is suggested suits the party, comes from the ticked lists and roll tables,
// can be changed and taken back; treasure on the ground and on bodies; and shops: buying, selling, running
// out, too little money, Reset turn. The whole rules bot and two real games around a small stand-in for Foundry:
//   node tools/check_fill.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const Fill = require("../rules-bot/fill.js");
const { wait, check, until, newId, clone, List, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

if (!process.env.LOG) console.warn = console.error = () => {};
const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [-6, 5, 0] });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(hall));
const utils = {
  randomID: () => newId("new"),
  getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o),
  setProperty: (o, p, v) => { const ks = p.split("."), last = ks.pop(); ks.reduce((x, k) => (x[k] ??= {}), o)[last] = v; },
};
const long = (p) => newId(p).padEnd(16, "0"); // as Foundry's ids are
const plainCreate = Actor.create;
Actor.create = (d) => plainCreate.call(Actor, { id: long("actor"), ...d });
class Item extends Doc {
  static TYPES = ["base", "ammo", "armor", "misc", "weapon", "class"];
  documentName = "Item";
  getRollData() { return this.system; }
  toObject() { const { id, name, type, img, system, flags } = this; return clone({ _id: id, name, type, img, system, flags }); }
  static async create(d) { const i = new Item({ system: {}, ...d, id: long("item") }); game.items.push(i); return i; }
}
Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); d.parent = this; this.items.push(d); return d; };
Actor.prototype.createEmbeddedDocuments = async function (_t, l, o) { return l.map((i) => this.addItem(o?.keepId ? i : { ...i, _id: undefined })); };
Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) { for (const id of l) this.items.drop(this.items.get(id)); };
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

// The arithmetic first: many draws, whatever the dice say.
const pool = [2, 4, 7, 12, 30].map((n) => ({ ref: { src: "world", id: "a" + n }, name: "A" + n, strength: n }));
let over = 0, empty = 0, wrong = 0;
for (let i = 0; i < 3000; i++) {
  const budget = 3 + Math.random() * 80;
  const l = Fill.fight({ pool, rolls: [], budget, count: 0, size: 4 }), all = l.reduce((n, e) => n + e.n * e.strength, 0);
  if (all > budget * 1.05 + 0.01) over++;
  if (all < budget * 0.4) empty++;
  if (Fill.fight({ pool, rolls: [], budget, count: 5, size: 4 }).reduce((n, e) => n + e.n, 0) !== 5) wrong++;
}
check(!over && !wrong, `fights keep to what was asked for (${over} too strong, ${wrong} not as many as asked)`);
check(empty < 150, `and use it up (${empty} of 3000 far too weak)`);
const worth = Fill.treasure({ pool: [5, 10, 20].map((n) => ({ ref: { src: "world", id: "i" + n }, name: "I" + n, price: n })), rolls: [], budget: 50, count: 0, money: { path: "x", label: "Silver" } });
check(worth.reduce((n, e) => n + e.n * (e.money ? 1 : e.price), 0) === 50, "treasure is worth exactly what was asked for, the rest in money");

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error") errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };

  newWorld("morkborg");
  globalThis.Item = Item;
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  globalThis.foundry3dCards = async (_a, run) => { await run(); return { text: "", messages: [] }; };
  const sync = game.scenes.get("sync");
  sync.deleteEmbeddedDocuments = async (_t, l) => { for (const id of l) sync.tokens.drop(sync.tokens.get(id)); };
  globalThis.Folder = { create: async (d) => { const f = new Doc({ id: newId("folder"), ...d }); game.folders.push(f); return f; } };
  globalThis.Roll = class { constructor(f) { this.f = f; } async evaluate() { const m = /^(\d*)d(\d+)$/.exec(this.f); this.total = m ? (Number(m[1]) || 1) * Math.ceil(m[2] / 2) : Number(this.f); return this; } };
  CONFIG.MB.itemEquipmentTypes = ["ammo", "armor", "misc", "weapon"];
  ChatMessage.getSpeaker = () => ({});
  ChatMessage.create = async (d) => d;
  const gret = await Actor.create({ name: "Gret", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 8, max: 8 }, silver: 60 },
    items: [{ name: "Sword", type: "weapon", system: { quantity: 1, equipped: true, damageDie: "d6", price: 20 } }, { name: "Pebble", type: "misc", system: { quantity: 1 } }] });
  await game.users.get("p1").update({ character: gret.id });
  const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 4, max: 4 }, armor: "-d2", attack: "Knife d4" } });
  const troll = await Actor.create({ name: "Troll", type: "creature", system: { hp: { value: 30, max: 30 }, attack: "Club d10" } });
  await Item.create({ name: "Rope", type: "misc", system: { quantity: 1, price: 4, description: "Long." } });
  await Item.create({ name: "Fanged Deserter", type: "class" });
  const packed = [["Lantern", 10], ["Crowbar", 8], ["Tent", 12]].map(([name, price]) => Object.assign(new Item({ id: long("item"), name, type: "misc", system: { quantity: 1, price } }), { pack: "mb.gear" }));
  game.packs.push(Object.assign({ id: "mb.gear", collection: "mb.gear", title: "Gear", documentName: "Item", getIndex: async () => packed.map((i) => ({ _id: i.id, name: i.name })), getDocuments: async () => packed, getDocument: async (id) => packed.find((i) => i.id === id) }));
  const table = (id, name, results) => Object.assign(new Doc({ id, name, uuid: "RollTable." + id }), { documentName: "RollTable", results, roll: async () => ({ results: [results[Math.floor(Math.random() * results.length)]] }) });
  game.tables = new List(table("t1", "Who comes", [{ description: "2d4 goblins" }, { description: "A bad smell" }]), table("t2", "Loot", [{ description: "3d6 silver" }, { description: "2 x Rope" }, { description: "A jar of teeth" }]),
    table("t3", "Odds", [{ description: "10-foot pole" }]), table("t4", "Ends", [{ description: "50 feet of rope" }]), table("t5", "More", [{ description: "3x Torch" }]));
  const uuid = globalThis.fromUuid;
  globalThis.fromUuid = async (id) => game.tables.find((t) => t.uuid === id) || uuid(id);

  const bot = startBot(" Object.assign(globalThis.foundry.utils, page.utils); await page.evaluate(Trade.install); await page.evaluate(Fill.install, gameSystem.data.encounters.levels); initiative = await page.evaluate(F.initiativeMode, { mode: 'individual' });", { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM comes", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.load_state == '' and m.dm.loaded_scene == 'hall'"), "the GM is in", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(false); m.dm.open_fill()" });
  await until(() => gm.see("m.dm.fill != null and not m.dm.fill.sources.is_empty()"), "the window knows the party and the lists");
  if (problems()) process.exit(1);
  const strong = await gm.see("m.dm.fill.strength");
  check(strong === 15, "the party's strength is what the rules module says: " + strong); // 8 HP + 2 x 3.5
  check(await gm.see("m.dm.fill.sources.any(func(s): return s['name'] == 'Gear') and m.dm.fill.sources.any(func(s): return s['name'] == 'Who comes')"), "compendiums and roll tables are listed");

  const sources = async (page, list) => gm.ask({ do: `m.dm.fill.ticked['${page}'] = ${JSON.stringify(list)}` });
  const draft = (p) => gm.see(`m.dm.fill.drafts['${p}'].map(func(e): return [e['name'], e['n'], e.get('money', false)])`);
  const ask = async (p) => { await gm.ask({ do: `m.dm.fill.drafts['${p}'] = []; m.dm.fill.suggest('${p}')` }); await until(() => gm.see(`not m.dm.fill.drafts['${p}'].is_empty() or m.dm.fill._note.text.begins_with('There is')`), "a suggestion for " + p); return draft(p); };
  await sources("fight", ["world:Actor"]);
  await gm.ask({ do: "m.dm.fill._budgets['fight'].value = 30" });
  let l = await ask("fight");
  check(l.length === 1 && l[0][0] === "Goblin" && l[0][1] >= 2, "a fight it can win, no troll: " + JSON.stringify(l));
  await sources("fight", ["table:RollTable.t1"]);
  await gm.ask({ do: "m.dm.fill._counts['fight'].value = 3" });
  l = await ask("fight");
  check(l.length === 1 && l[0][0] === "Goblin" && l[0][1] === 3, "from a roll table that only says 2d4 goblins: " + JSON.stringify(l));
  await sources("treasure", ["pack:mb.gear", "table:RollTable.t2"]);
  await gm.ask({ do: "m.dm.fill._tabs.current_tab = 1; m.dm.fill._budgets['treasure'].value = 45" });
  l = await ask("treasure");
  check(l.length > 0, "treasure from a compendium and a table: " + JSON.stringify(l));
  for (const [t, name, n] of [["t3", "10-foot pole", 1], ["t4", "50 feet of rope", 1], ["t5", "Torch", 3]]) {
    await sources("treasure", ["table:RollTable." + t]);
    await gm.ask({ do: "m.dm.fill._counts['treasure'].value = 1" });
    l = await ask("treasure");
    check(l[0][0] === name && l[0][1] === n, `a table's "${name}": ` + JSON.stringify(l));
  }
  await gm.ask({ do: "m.dm.fill._counts['treasure'].value = 0" });
  // Its carrier leaves the fight: it lies in the scene, with a place.
  await gm.ask({ do: "m.dm.fill.drafts['treasure'] = [{'name': 'Silver', 'money': true, 'n': 5}]; m.dm.fill.drafts['treasure'][0]['who'] = m.dm.fill.drafts['fight'][0]; m.dm.fill._changed('treasure'); m.dm.fill._other('fight', m.dm.fill.drafts['fight'][0])" });
  await until(() => gm.see("m.dm.fill._lies(m.dm.fill.drafts['treasure'][0]) and m.dm.fill.drafts['treasure'][0].get('spots', []).size() == 1"), "treasure whose carrier is gone has a place on the map");
  // What is placed is what the GM made of it.
  await gm.ask({ do: "m.dm.fill.drafts['treasure'] = [{'name': 'Silver', 'money': true, 'n': 25}, {'name': 'A jar of teeth', 'n': 1, 'price': null, 'who': 1}]; m.dm.fill._changed('treasure')" });
  await sources("shop", ["world:Item", "pack:mb.gear"]);
  await gm.ask({ do: "m.dm.fill._tabs.current_tab = 2; m.dm.fill._name.text = 'Old Marta'; m.dm.fill._sell.value = 150" });
  l = await ask("shop");
  check(l.length === 4 && !l.some((e) => e[0] === "Fanged Deserter"), "a shop with things, not classes: " + JSON.stringify(l));
  await gm.ask({ do: "for e in m.dm.fill.drafts['shop']: e['n'] = 3 if e['name'] == 'Rope' else 1" });
  await gm.ask({ do: "m.dm.fill.shop_spot = Vector3(3, 0, -1); m.dm.fill._show()" });
  await wait(300);
  await gm.shot("fill-shop");
  await gm.ask({ do: "m.dm.fill._tabs.current_tab = 0; m.dm.fill._show()" });
  await wait(300);
  await gm.shot("fill-fight");
  errors.length = 0;
  await gm.ask({ do: "m.dm.fill.place()" });
  const tokens = game.scenes.get("sync").tokens;
  await until(() => gm.see("m.dm.fill._note.text.begins_with('Placed')"), "everything is placed");
  check(await gm.see("m.dm.fill._note.text") === "Placed: 4 creatures and 1 thing that lies there.", "and said: " + await gm.see("m.dm.fill._note.text"));
  check(goblin.items.some((i) => i.name === "A jar of teeth"), "a creature carries what was only words in a table");
  let marta = tokens.find((t) => t.name === "Old Marta");
  check(!!marta && ["Rope", "Lantern", "Crowbar", "Tent"].every((n) => marta.actor.items.some((i) => i.name === n)), "the shopkeeper has the wares");
  // Taken back, and placed again.
  await gm.ask({ do: "m.dm.fill.take_back()" });
  await until(() => gm.see("m.enemies.is_empty() and m.loot.is_empty()"), "taken back: all of it is gone");
  await gm.ask({ do: "m.dm.fill.place()" });
  await until(() => gm.see("m.dm.fill._note.text.begins_with('Placed') and m.enemies.size() == 4"), "placed again");
  marta = tokens.find((t) => t.name === "Old Marta");
  await gm.ask({ do: "m.dm.fill.hide()" });

  // The money that lies there.
  await until(() => mike.see("m.loot.size() == 1 and m.enemies.size() == 4"), "the player sees it");
  const stand = async (x, z) => { await mike.ask({ do: `m.token.position = Vector3(${x}, 0, ${z}); m.token.rotation.y = 0.0` }); await wait(900); };
  const coin = await mike.see("[m.loot[0]['x'], m.loot[0]['z']]");
  await stand(coin[0], coin[1]);
  await mike.ask({ do: "m._send({'type': 'loot-take', 'id': str(m.loot[0]['id'])})" });
  await until(() => gret.system.silver === 85, "25 silver picked up");

  // The shop.
  await stand(3, 0.6);
  await until(() => mike.see("'' != m._shop_near()"), "somebody who sells is in reach");
  await mike.ask({ key: "E" });
  await until(() => mike.see("m.shop_window.is_open()"), "E opens the shop");
  await wait(300);
  await mike.shot("shop");
  check(await mike.see("m.shop_window.title.text.begins_with('Old Marta   You have 85 MB.Silver')"), "whose it is, and the money we have: " + await mike.see("m.shop_window.title.text"));
  const last = () => relay.filter((r) => r.d.type === "shop").at(-1).d;
  const rope = last().wares.find((w) => w.name === "Rope");
  check(rope.price === 6 && rope.n === 3, "at one and a half times the price: " + JSON.stringify(rope));
  check(last().mine.length === 1 && last().mine[0].name === "Sword" && last().mine[0].price === 10, "it buys what has a price, for half");
  const deal = async (item, n, price, sell) => { const k = relay.length; await mike.ask({ do: `m.shop_window._wait = false; m.shop_window._deal('${item}', ${n}, ${price}, ${sell})` }); await until(() => relay.slice(k).some((r) => r.d.type === "shop"), "an answer"); return last(); };
  await deal(rope.id, 2, 6, false);
  check(gret.system.silver === 73 && gret.items.find((i) => i.name === "Rope")?.system.quantity === 2 && marta.actor.items.find((i) => i.name === "Rope").system.quantity === 1, "two bought: paid, theirs, and one is left");
  let r = await deal(rope.id, 2, 6, false);
  check(gret.system.silver === 73 && /sold out/.test(r.note), "more than there is: refused, nothing paid");
  r = await deal(rope.id, 1, 1, false);
  check(gret.system.silver === 73 && /price has changed/.test(r.note), "another price than the shop's: refused");
  await deal(last().mine.find((w) => w.name === "Sword").id, 1, 10, true);
  check(gret.system.silver === 83 && !gret.items.some((i) => i.name === "Sword") && marta.actor.items.some((i) => i.name === "Sword"), "sold: the money and the sword changed hands");
  await gret.update({ "system.silver": 3 });
  r = await deal(last().wares.find((w) => w.name === "Tent").id, 1, 18, false);
  check(gret.system.silver === 3 && /You need 18/.test(r.note), "too little money: refused");
  // The GM changes it while it is open.
  await gm.ask({ do: `m.dm.open_fill('${marta.id}')` });
  await until(() => gm.see("not m.dm.fill.drafts['shop'].is_empty()"), "the GM sees what it has");
  // Bought and sold while the GM has the window open: it stays so, and what the GM typed counts too.
  await gret.update({ "system.silver": 50 });
  await gret.addItem({ name: "Ring", type: "misc", system: { quantity: 1, price: 8, description: 'Shiny.<section class="secret">Cursed!</section>' } });
  await marta.actor.addItem({ name: "Axe", type: "weapon", system: { quantity: 3, price: 10 } });
  await gm.ask({ do: "m.dm.fill._note.text = ''" });
  await gm.ask({ do: `m.dm.fill.open_shop('${marta.id}', 'Old Marta')` });
  await until(() => gm.see("m.dm.fill.drafts['shop'].any(func(e): return e['name'] == 'Axe')"), "the GM's window knows three axes");
  await mike.ask({ do: "m.shop_window.enter(m.shop_window.id)" });
  await until(() => last().wares.some((w) => w.name === "Axe"), "the player's too");
  await until(() => mike.see("m.shop_window.rows.get_children().any(func(r): return r.get_child(0).text == 'Axe (x3)')"), "... in the list");
  await mike.ask({ do: `(func(): for r in m.shop_window.rows.get_children(): if r.get_child(0).text == 'Axe (x3)': r.get_child(-1).pressed.emit()).call()` });
  const axes = (a) => a.items.filter((i) => i.name === "Axe").map((i) => i.system.quantity).join();
  await until(() => axes(gret) === "1" && axes(marta.actor) === "2" && gret.system.silver === 35, "one axe of three can be bought, for the price of one");
  check(last().mine.find((w) => w.name === "Ring").text === "Shiny.", "what only the GM is to read isn't told");
  await deal(last().mine.find((w) => w.name === "Ring").id, 1, 4, true);
  await gm.ask({ do: "m.dm.fill._save_shop()" });
  await until(() => gm.see("m.dm.fill._note.text == 'Saved.'"), "the GM saves the shop as they had it on screen");
  check(axes(marta.actor) === "2" && marta.actor.items.some((i) => i.name === "Ring"), "the axe stays sold, the ring stays: " + axes(marta.actor));
  await gm.ask({ do: "m.dm.fill._note.text = ''\n\tm.dm.fill.drafts['shop'] = m.dm.fill.drafts['shop'].filter(func(e): return e['name'] != 'Ring')\n\tfor e in m.dm.fill.drafts['shop']:\n\t\tif e['name'] == 'Axe': e['n'] = 5\n\tm.dm.fill._save_shop()" });
  await until(() => axes(marta.actor) === "5" && !marta.actor.items.some((i) => i.name === "Ring"), "more axes, and the ring taken out by the GM");
  // Save pressed twice before the answer: once more and a new row, only once. Then the new row taken out again before it.
  await until(() => gm.see("m.dm.fill._note.text == 'Saved.'"), "saved");
  const rows = (n) => marta.actor.items.filter((i) => i.name === n).map((i) => i.system.quantity).join();
  const candles = () => marta.actor.items.filter((i) => i.name === "Candle").length; // (one by one: a plain item has no count here)
  await gm.ask({ do: "m.dm.fill._note.text = ''\n\tm.dm.fill.drafts['shop'].append({'name': 'Candle', 'n': 10, 'ask': 2.0})\n\tfor e in m.dm.fill.drafts['shop']:\n\t\tif e['name'] == 'Axe': e['n'] = 8\n\tm.dm.fill._save_shop()\n\tm.dm.fill._save_shop()" });
  await until(() => gm.see("m.dm.fill._note.text == 'Saved.'"), "saved twice");
  await wait(1000);
  check(rows("Axe") === "8" && candles() === 10, `... counts once: axes ${rows("Axe")}, candles ${candles()}`);
  await gm.ask({ do: "m.dm.fill._note.text = ''\n\tm.dm.fill.drafts['shop'].append({'name': 'Bell', 'n': 2, 'ask': 2.0})\n\tm.dm.fill._save_shop()\n\tm.dm.fill.drafts['shop'].pop_back()\n\tm.dm.fill._save_shop()" });
  await until(() => gm.see("m.dm.fill._note.text == 'Saved.'"), "a new row taken out again before the answer");
  await wait(1000);
  check(!marta.actor.items.some((i) => i.name === "Bell"), "... is not there");
  // Restocked while the last ones are sold: what the GM added is there, as the thing it was.
  const axe = marta.actor.items.find((i) => i.name === "Axe");
  marta.actor.items.drop(axe);
  await gm.ask({ do: "m.dm.fill._note.text = ''\n\tfor e in m.dm.fill.drafts['shop']:\n\t\tif e['name'] == 'Axe': e['n'] = 12\n\tm.dm.fill._save_shop()\n\tm.dm.fill._save_shop()" });
  await until(() => gm.see("m.dm.fill._note.text == 'Saved.'"), "restocked");
  await wait(1000);
  check(rows("Axe") === "4" && marta.actor.items.find((i) => i.name === "Axe").type === "weapon" && await gm.see("m.dm.fill.drafts['shop'].any(func(e): return e['name'] == 'Axe')"), "eight sold, four put on top: " + rows("Axe"));
  await gret.update({ "system.silver": 3 });
  await gm.ask({ do: "m.dm.fill._endless.button_pressed = true\n\tfor e in m.dm.fill.drafts['shop']:\n\t\tif e['name'] == 'Tent': e['ask'] = 1.0\n\tm.dm.fill._save_shop()" });
  await until(() => last().endless && last().wares.find((w) => w.name === "Tent")?.price === 1, "the player's window follows");
  await gm.shot("fill-own-shop");
  await gm.ask({ do: "m.dm.fill.hide()" });
  await gret.addItem({ name: "Heirloom", type: "weapon", system: { quantity: 1, price: 2 } });
  // In a fight: Reset turn gives the money back and the thing too.
  await gm.ask({ do: "m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}]})" });
  await until(() => mike.see("m.roll_prompt.panel.visible or m.my_turn"), "a fight");
  if (!(await mike.see("m.my_turn"))) await gm.ask({ do: "m._send({'type': 'turn-next'})" });
  await until(() => mike.see("m.my_turn"), "the player's turn");
  if (!(await mike.see("m.shop_window.is_open()"))) { await mike.ask({ key: "E" }); await until(() => mike.see("m.shop_window.is_open()"), "open again"); }
  await mike.ask({ do: "m.shop_window.enter(m.shop_window.id)" });
  await until(() => last().mine.some((w) => w.name === "Heirloom"), "something of one's own");
  await deal(last().mine.find((w) => w.name === "Heirloom").id, 1, 1, true);
  check(marta.actor.items.some((i) => i.name === "Heirloom") && gret.system.silver === 4, "... sold to a shop that never runs out");
  await deal(last().wares.find((w) => w.name === "Tent").id, 2, 1, false);
  check(gret.system.silver === 2 && gret.items.find((i) => i.name === "Tent")?.system.quantity === 2 && marta.actor.items.find((i) => i.name === "Tent").system.quantity === 1, "never runs out: two bought of one, and it still has it");
  await mike.ask({ do: "m._send({'type': 'turn-reset'})" });
  await until(() => gret.system.silver === 3 && !gret.items.some((i) => i.name === "Tent"), "Reset turn: money back, tent gone");
  await until(() => gret.items.some((i) => i.name === "Heirloom"), "what was sold is theirs again");
  check(!marta.actor.items.some((i) => i.name === "Heirloom"), "... and the shop no longer has it");
  check(marta.actor.items.find((i) => i.name === "Tent").system.quantity === 1, "and the shop has what it had");
  check(!errors.length, "no errors: " + errors.join(" / "));
  check(game.actors.includes(troll) && !troll.items.some((i) => i.type !== "class"), "nobody else was touched");

  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `FILL: ${problems()} problem(s)` : "FILL: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
