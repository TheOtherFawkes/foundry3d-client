// Checks throwing (throwing.gd, rules-bot/throwing.js, data/throw.json): the line and the landing zone, success, miss and
// fumble, walls, hurting somebody or passing it to them, whoever stands where it lands, a burning torch, how far, the GM's
// settings, turns and Reset turn. The whole rules bot, a GM's and two players' games around a small stand-in for Foundry:
//   xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_throw.js        (SHOTS=<folder>: pictures; LOG=1: what they say)
const fs = require("fs"), os = require("os"), path = require("path");
const wanted = process.env.SHOTS;
process.env.SHOTS ||= fs.mkdtempSync(path.join(os.tmpdir(), "throw-"));
const { root, wait, check, until, newId, clone, Hooks, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

// ---------- Foundry: files, journals, items ----------
const folders = new Set(["worlds/w/foundry3d-scenes"]);
class FilePicker {
  static async browse(_s, dir) {
    if (!folders.has(dir)) throw new Error("no such folder");
    return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, file) { files.set(dir + "/" + file.name, Buffer.from(await file.arrayBuffer())); return { path: dir + "/" + file.name }; }
}
Object.assign(globalThis, { foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } } });
globalThis.JournalEntry = class extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); game.journal.push(j); return j; } };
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
let failing = false; // Foundry refuses to delete an item
Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); d.parent = this; this.items.push(d); return d; };
Actor.prototype.createEmbeddedDocuments = async function (_t, l, o) { await wait(1); return l.map((i) => this.addItem(o?.keepId ? i : { ...i, _id: undefined })); };
Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { await wait(1); for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) { await wait(1); if (failing) throw new Error("Foundry said no"); for (const id of l) this.items.drop(this.items.get(id)); };
Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };

// ---------- A hall with a wall across, and an upper floor ----------
const hall = { format: 1, sky: { k: "dark" }, distance: { on: 0 }, lighting: { on: 1, amb: 0.25 }, rooms: [{ p: [[-12, -12], [12, -12], [12, 12], [-12, 12]], h: 4, roof: 1 }],
  lines: [{ a: [-6, -6], b: [6, -6], h: 4, w: -1, y: 0 }], spawn: [0, 0, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(hall)));
if (!process.env.LOG) console.warn = console.error = () => {};
let d20 = 10;
const rolled = [];
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error" && !/createDirectory|rules-bot\.log/.test(d.message)) errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  Actor.TYPES = ["base", "character", "creature"];
  Hooks.callAll = Hooks.call;
  Object.assign(CONST, { CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 } });
  CONFIG.sounds = { dice: "dice.wav" };
  CONFIG.MB.itemEquipmentTypes = ["ammo", "armor", "misc", "weapon"];
  globalThis.DOMParser = class { parseFromString(t) { return { body: { textContent: t.replace(/<[^>]*>/g, "") }, querySelector: () => null }; } };
  globalThis.Roll = class { // a d20 shows what is set here, any other die 3
    constructor(formula, data) { this.formula = formula.replace(/@([\w.]+)/g, (_, k) => k.split(".").reduce((o, p) => o?.[p], data) ?? 0); this.dice = []; this.terms = []; }
    async evaluate() {
      this.total = this.formula.split("+").map((p) => p.trim()).reduce((n, p) => {
        const [, count, faces] = p.match(/^(\d*)d(\d+)$/) || [];
        if (!faces) return n + Number(p);
        const results = Array.from({ length: Number(count) || 1 }, () => ({ result: faces === "20" ? d20 : 3, active: true }));
        this.dice.push({ faces: Number(faces), results });
        this.terms.push({ results });
        return n + results.reduce((m, r) => m + r.result, 0);
      }, 0);
      this.result = String(this.total);
      rolled.push(this.formula);
      return this;
    }
    toJSON() { return { formula: this.formula, total: this.total }; }
  };
  for (const u of game.users) u.isGM = u.role >= 3;
  globalThis.ChatMessage = class extends Doc {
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
  };
  const make = Actor.create;
  Actor.create = (d) => make.call(Actor, { ...d, id: newId("A").padStart(16, "x") });
  const person = async (name, user, strength, items) => {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 }, items,
      system: { hp: { value: 9, max: 9 }, abilities: { strength: { value: strength }, agility: { value: 0 }, presence: { value: 0 }, toughness: { value: 0 } } } });
    a.getRollData = () => a.system;
    for (const i of a.items) i.getRollData = () => i.system;
    await game.users.get(user).update({ character: a.id });
    return a;
  };
  const thing = (name, carryWeight, more) => ({ name, type: "misc", system: { quantity: 1, carryWeight, ...more } });
  const karg = await person("Karg", "p1", 2, [thing("Torch", 1, { quantity: 9 }), thing("Rope", 1), thing("Anvil", 5), thing("Stone", 0, { quantity: 60 }), thing("Barrel", 2),
    { name: "Knife", type: "weapon", system: { quantity: 1, carryWeight: 1, damageDie: "d6", weaponType: "melee", equipped: false } }]);
  const vark = await person("Vark", "p2", 0, []);
  const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 99, max: 99 }, attack: "Knife d4", special: "" } });
  goblin.getRollData = () => goblin.system;
  const [foe] = await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: goblin.id, width: 1, x: 5250, y: 4950, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const F = require(path.join(root, "rules-bot/foundry.js"));
  globalThis.fight = { order: [], at: 0 };
  F.combatStart = async ({ tokenIds }) => { globalThis.fight.order = tokenIds.map((id) => ({ tokenId: id, name: game.scenes.get("sync").tokens.get(id).name })); return { combatId: "c", roll: "" }; };
  F.combatState = async () => ({ round: 1, turn: globalThis.fight.at, current: globalThis.fight.order[globalThis.fight.at], order: globalThis.fight.order });
  F.combatNext = async () => { globalThis.fight.at = (globalThis.fight.at + 1) % globalThis.fight.order.length; return { round: 1, newRound: false }; };
  F.combatEnd = async () => {};
  const bot = startBot(`globalThis.foundry.applications = { handlebars: { renderTemplate: async (_f, d) => "<p>" + d.cardTitle + "</p>" }, ...globalThis.foundry.applications }; Object.assign(globalThis.foundry.utils, page.utils);
    window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls); await page.evaluate(F.installAreas, 1.5);
    await page.evaluate(Trade.install); await page.evaluate(Placing.install); await page.evaluate(Throwing.install);`, { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } });
  globalThis.foundry.applications = { ...globalThis.foundry.applications, apps: { FilePicker: { implementation: FilePicker } } };
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  const mike = await enter("p1"), ann = await enter("p2"), gm = await enter("gm");
  for (const [g, n] of [[mike, "Mike"], [ann, "Ann"]]) await until(() => g.see("m.joined and m.load_state == '' and m.party.entries.size() > 0"), n + " is in", 60);
  await until(() => gm.see("m.joined"), "the GM is in", 40);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.load_state == '' and m.dm.loaded_scene == 'hall'"), "the GM has the hall open", 60);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  if (problems()) process.exit(1);
  errors.length = 0;

  const count = (a, n) => a.items.reduce((s, i) => s + (i.name === n ? i.system.quantity ?? 1 : 0), 0);
  const loot = (g = mike) => g.see(g === gm ? "m.dm.content.loot" : "m.loot");
  const stand = async (g, p) => { await g.ask({ do: `m.token.position = Vector3(${p})` }); await wait(1300); };
  // Looks straight at a point: the crosshair is the middle of the picture.
  const look = async (g, p) => {
    await g.ask({ mouse: { at: [[640, 360]], button: "none", up: false, held: true } });
    for (let i = 0; i < 2; i++) await g.ask({ do: `var d = Vector3(${p}) - m.camera.global_position\n\tm.token.rotation.y = atan2(-d.x, -d.z)\n\tm.look_pitch = atan2(d.y, Vector2(d.x, d.z).length())\n\tm._update_camera()` });
    await wait(250);
  };
  const click = (g, o = {}) => g.ask({ mouse: { at: [[640, 360]], ...o } });
  const light = (g, p) => g.see(`${g === gm ? "m.dm.view" : "m.view"}.fx.light_at(Vector3(${p}))`);
  const last = async () => (await loot()).at(-1);
  const hint = (g = mike) => g.see("m.hud.hint_label.text");
  const flat = (a, b) => Math.hypot(a.x - b[0], a.z - b[2]);
  const it = (a, n) => a.items.find((i) => i.name === n);
  const aim = async (name, p) => {
    await look(mike, p);
    await mike.ask({ do: `m._run_action({'kind': 'throw', 'itemId': '${it(karg, name).id}'})` });
    await until(() => mike.see("m.throwing.busy()"), "", 5);
    await wait(400);
  };
  const thrown = () => relay.findLast((r) => r.d.type === "thrown")?.d;
  // Answers what is asked: the thrower's own question with `what`, all others with their first choice.
  const settle = async (ms = 4000) => {
    for (let t = 0; t < ms; t += 100) {
      const ask = relay.find((r) => r.d.type === "prompt" && !r.done);
      if (ask) { ask.done = true; bot.message({ from: ask.to[0], to: "bot", type: "prompt-answer", id: ask.d.id, step: ask.d.step, choice: ask.d.choices[0].id }, ask.to[0]); }
      await wait(100);
    }
  };
  const go = async (name, p, die, what) => { // the whole of it; what: the choice, if somebody stands there
    d20 = die;
    const n = relay.filter((r) => r.d.type === "thrown").length;
    await aim(name, p);
    await click(mike);
    if (what !== undefined) {
      await until(() => mike.see("m.throwing._asking and m.roll_prompt.panel.visible"), name + ": hurt them or pass it, that is asked", 5);
      if (what === "hurt" && !go.shot) { go.shot = true; await mike.shot("question"); }
      await mike.ask({ do: `m.roll_prompt._pick(m.roll_prompt.HERE, 1, '${what}')` });
    }
    await until(() => relay.filter((r) => r.d.type === "thrown").length > n, name + " flies (d20 = " + die + "): " + errors.join(" | "), 6);
    const sent = relay.findLast((r) => r.d.type === "thrown");
    check(sent.d.to === "all" && ["p1", "p2"].every((u) => sent.to.includes(u)), name + ": everybody sees it fly: " + JSON.stringify(sent.to));
    await settle(1800);
    return thrown();
  };

  // ---------- On the ground: right there, near it, further off ----------
  await stand(ann, [8, 0, 8]);
  await stand(mike, [0, 0, 0]);
  await aim("Rope", [-3, 0, -1]);
  check((await mike.see("[m.throwing._line.visible, m.throwing._ring.visible, m.throwing._zone.visible, m.throwing.why]")).join() === "true,true,true,", "the line, the spot and the zone around it show");
  check(/Rope/.test(await hint()) && /of 9.0 m/.test(await hint()), "how far: " + (await hint()));
  await mike.shot("aim");
  await click(mike, { button: "right" });
  check(!(await mike.see("m.throwing.busy() or m.throwing._line.visible")) && count(karg, "Rope") === 1, "a right click keeps it");
  const to = [-3, 0, -1];
  let t = await go("Rope", to, 15);
  await until(async () => (await loot(ann)).length === 1 && (await loot(gm)).length === 1, "it lies there for everybody", 5);
  let l = await last();
  check(flat(l, to) < 0.12 && l.y === 0 && count(karg, "Rope") === 0, "success: right there, and no longer his: " + JSON.stringify(l));
  check(!(await loot())[0].lt, "a rope gives no light");
  await ann.ask({ do: `m._send({'type': 'loot-take', 'id': '${l.id}', 'y': 0.0})` });
  await wait(500);
  check(count(vark, "Rope") === 0, "Ann is too far away to take it");
  await stand(ann, [-3, 0, 0]);
  await ann.ask({ do: `m._send({'type': 'loot-take', 'id': '${l.id}', 'y': 0.0})` });
  await until(() => count(vark, "Rope") === 1, "beside it she can", 5);
  await stand(ann, [8, 0, 8]);
  const offs = { 5: [], 1: [] };
  for (const die of [5, 5, 5, 1, 1, 1]) { await go("Stone", to, die); offs[die].push(flat(await last(), mike.sent.findLast((m) => m.type === "item-throw").at)); }
  check(offs[5].every((d) => d > 0.001 && d <= 1.03), "a miss: up to 1 square off: " + offs[5].map((d) => d.toFixed(2)));
  check(offs[1].every((d) => d > 0.001 && d <= 2.03), "a fumble: up to 2 squares off: " + offs[1].map((d) => d.toFixed(2)));

  // ---------- Never through a wall ----------
  const close = [0, 0, -5.7], own = Math.random;
  Math.random = () => 0.75; // straight at the wall, 1.73 squares
  t = await go("Stone", close, 1);
  Math.random = own;
  l = await last();
  check(l.z > -6 && Math.abs(l.x) < 0.1, "a fumble towards a wall stops before it: " + [l.x, l.z]);
  await aim("Stone", [0, 0, -8]);
  const at = await mike.see("m.throwing.at");
  check(at === null || Number(String(at).split(",").pop().replace(")", "")) > -6, "one can't aim behind it: " + at);
  await click(mike, { button: "right" });

  // ---------- How far ----------
  await aim("Torch", [-8, 0, 0]);
  check((await mike.see("m.throwing.why")) === "Too far.", "a torch doesn't fly 8 squares: " + (await hint()));
  await mike.shot("too-far");
  let n = (await loot()).length;
  await click(mike);
  await wait(500);
  check((await mike.see("m.throwing.busy()")) && (await loot()).length === n, "a click there throws nothing");
  await click(mike, { button: "right" });
  errors.length = 0;
  bot.message({ from: "p1", to: "bot", type: "item-throw", scene: "hall", itemId: it(karg, "Torch").id, at: [-9, 0, 0], what: "", light: {} }, "p1");
  await until(() => errors.some((e) => /doesn't fly that far/.test(e)), "the bot refuses it too: " + errors, 5);
  await mike.ask({ do: `m._run_action({'kind': 'throw', 'itemId': '${it(karg, "Anvil").id}'})` });
  await until(() => errors.some((e) => /Anvil is too heavy to throw/.test(e)), "an anvil can't be thrown at all", 5);

  // ---------- A burning torch burns on, one from the bag lies there unlit ----------
  await go("Torch", to, 15);
  check((await last()).lit === 0, "from the bag: not burning");
  await mike.ask({ do: "m._run_action({'kind': 'torch'})" });
  await wait(1500);
  let torchSeen = false;
  (async () => { for (let i = 0; i < 125; i++) { if ((await ann.see("m.view.fx._carried.keys().filter(func(k): return str(k).begins_with('thrown:')).size()")) > 0) torchSeen = true; await wait(40); } })();
  t = await go("Torch", [3, 0, 3], 15);
  check(torchSeen, "Ann sees its light while it flies");
  await wait(1000);
  check((await ann.see("m.view.fx._carried.keys().filter(func(k): return str(k).begins_with('thrown:')).size()")) === 0, "and no longer once it lies there");
  l = await last();
  check(l.lit === 1 && t.lt, "from the hand: it burns: " + JSON.stringify(l));
  await until(async () => (await light(ann, [3, 0, 3])) === 2, "and gives light for Ann", 5);
  await mike.shot("torch");

  // ---------- At a creature ----------
  const hp = () => foe.actor.system.hp.value, spot = [3, 0, 0];
  check((await mike.see("m.enemies.size()")) === 1, "a goblin stands there");
  rolled.length = 0;
  t = await go("Stone", [3, 0.6, 0], 15, "hurt");
  check(hp() === 96 && rolled.some((f) => /^1?d4/.test(f)), "a stone thrown at it: d4 as an improvised weapon: " + hp() + " " + rolled);
  l = await last();
  check(flat(l, spot) < 0.6, "the stone lies at its feet: " + [l.x, l.z]);
  rolled.length = 0;
  await go("Knife", [3, 0.6, 0], 15, "hurt");
  check(hp() === 93 && rolled.some((f) => /^1?d6/.test(f)), "a knife does its own damage: " + hp() + " " + rolled);
  rolled.length = 0;
  t = await go("Stone", [3, 0.6, 0], 5, "hurt");
  check(hp() === 93 && t.missed, "a miss does it no harm: " + hp());

  // ---------- To another player ----------
  await stand(ann, [0, 0, 3]);
  const before = { karg: count(karg, "Stone"), vark: count(vark, "Stone") };
  n = (await loot()).length;
  t = await go("Stone", [0, 0.6, 3], 15, "pass");
  check(t.caught?.userId === "p2" && count(vark, "Stone") === before.vark + 1 && count(karg, "Stone") === before.karg - 1 && (await loot()).length === n, "passed: she caught it: " + JSON.stringify(t.caught));
  check(vark.system.hp.value === 9, "unharmed");
  t = await go("Barrel", [0, 0.6, 3], 5, "pass");
  check(!t.caught && count(vark, "Barrel") === 0 && (await loot()).some((x) => x.name === "Barrel"), "a bad pass lies on the ground");
  check(vark.system.hp.value === 9, "and does her no harm");
  d20 = 5; // she fails her dodge as well
  await aim("Torch", [0, 0.6, 3]);
  await click(mike);
  await until(() => mike.see("m.throwing._asking"), "aimed at her", 5);
  await mike.ask({ do: "m.roll_prompt._pick(m.roll_prompt.HERE, 1, '')" });
  check(!(await mike.see("m.throwing.busy() or m.roll_prompt.panel.visible")), "Don't throw: nothing happens");

  // ---------- Whoever stands where it comes down is hit, whatever was meant ----------
  await stand(ann, [-3, 0, 1]);
  Math.random = () => 0.25; // to +z, half a square
  t = await go("Stone", [-3, 0, 0.35], 5);
  Math.random = own;
  await settle(2500);
  for (let i = 0; i < 30 && vark.system.hp.value !== 6; i++) await settle(300);
  check(vark.system.hp.value === 6, "a stone for the ground comes down on Ann: she had to dodge, and is hurt: " + vark.system.hp.value);

  // ---------- The GM's settings ----------
  await gm.ask({ do: `m._send({'type': 'item-weight-set', 'item': {'laid': '${(await loot()).find((x) => x.name === "Barrel").id}', 'scene': 'hall'}, 'size': 'none'})` });
  await wait(400);
  await gm.ask({ do: `m.dm.laid.pick('${(await loot()).find((x) => x.name === "Barrel").id}')` });
  await until(() => gm.see("m.dm.laid.weight_box.is_visible_in_tree() and m.dm.laid.weight_box._pick.selected == 4 and 'Heavy' in m.dm.laid.weight_box._pick.get_item_text(0)"), "Selection: how heavy a barrel counts", 5);
  await gm.shot("gm");
  await gm.ask({ do: "m.settings.open()" });
  await until(() => gm.see("m.settings._throw_far['light'].value == 18.0 and m.settings._throw_far['medium'].value == 9.0 and m.settings._throw_far['heavy'].value == 4.5 and not m.settings._throw_strong.button_pressed"), "Settings > Gameplay: 18, 9 and 4.5 m, Strength off", 5);
  await gm.ask({ do: "m.settings._tabs.current_tab = 4" });
  await wait(300);
  await gm.shot("settings");
  const far = async (name) => { await aim(name, to); const f = await mike.see("m.throwing.item['far']"); await click(mike, { button: "right" }); return f; };
  check((await far("Torch")) === 6 && (await far("Stone")) === 12, "medium 6 squares, light 12");
  await gm.ask({ do: "m.settings._throw_far['medium'].value = 12.0" });
  await wait(500);
  check((await far("Torch")) === 8, "the GM makes it 12 m");
  await gm.ask({ do: "m.settings._throw_strong.button_pressed = true" });
  await wait(500);
  check((await far("Torch")) === 10, "with Strength +2: a quarter further: " + (await far("Torch")));
  await gm.ask({ do: "m._send({'type': 'gameplay-set', 'set': null})" });
  await gm.ask({ do: "m.settings.close()" });
  await wait(500);
  check((await far("Torch")) === 6, "back to the usual");

  // ---------- Ask me ----------
  karg.addItem(thing("Barrel", 2));
  await wait(500);
  await gm.ask({ do: `m._send({'type': 'item-weight-set', 'item': {'laid': '${(await loot()).find((x) => x.name === "Barrel").id}', 'scene': 'hall'}, 'size': 'ask'})` });
  errors.length = 0;
  await mike.ask({ do: `m._run_action({'kind': 'throw', 'itemId': '${it(karg, "Barrel").id}'})` });
  await until(() => errors.some((e) => /GM is asked whether Barrel can be thrown/.test(e)), "the GM is asked whether Barrel can be thrown", 5);
  await until(() => relay.find((r) => r.d.type === "prompt" && r.to.includes("gm") && /Throw Barrel/.test(r.d.title)), "the GM is asked about the Barrel", 5);
  const ask = relay.find((r) => r.d.type === "prompt" && r.to.includes("gm") && /Throw Barrel/.test(r.d.title));
  bot.message({ from: "gm", to: "bot", type: "prompt-answer", id: ask.d.id, step: ask.d.step, choice: "no" }, "gm");
  ask.done = true;
  await until(() => mike.see("m.sheet.no_throw.has('barrel')"), "a no: nobody has the button any more", 5);
  errors.length = 0;
  await mike.ask({ do: `m._run_action({'kind': 'throw', 'itemId': '${it(karg, "Barrel").id}'})` });
  await until(() => errors.some((e) => /Barrel can't be thrown/.test(e)), "Barrel can't be thrown", 5);

  // ---------- A fight: one's turn, the attack is used up, Reset turn ----------
  await gm.ask({ do: "m.dm.send.call({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}]})" });
  await settle(2500);
  if (await mike.see("m.turn_active and m.my_turn")) {
    const had = hp(), stones = count(karg, "Stone"), lies = (await loot()).length;
    await go("Stone", [3, 0.6, 0], 15, "hurt");
    check(hp() === had - 3 && count(karg, "Stone") === stones - 1, "thrown on his turn: " + hp());
    errors.length = 0;
    bot.message({ from: "p1", to: "bot", type: "item-throw", scene: "hall", itemId: it(karg, "Stone").id, at: [3, 0, 0], who: { id: foe.id }, what: "hurt", light: { los: true, dist: 3 } }, "p1");
    await until(() => errors.length > 0, "that was his attack: " + errors, 5);
    await mike.ask({ key: "Backspace", shift: true });
    await until(async () => count(karg, "Stone") === stones && hp() === had && (await loot()).length === lies, "Reset turn: he has it again, and the goblin its hit points", 8);
  } else check(false, "his turn");
  await gm.ask({ do: "m.dm.send.call({'type': 'turn-stop', 'scene': 'hall'})" });
  await wait(500);
  errors.length = 0;
  for (const g of Object.values(games)) g.quit();
  if (!wanted) fs.rmSync(process.env.SHOTS, { recursive: true, force: true });
  console.log(problems() ? `THROW: ${problems()} problem(s)` : "THROW: all good");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
