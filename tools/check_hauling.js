// Checks animals and vehicles from a character's starting gear, and hauling: two players near each other, slopes,
// doors, a fight, letting go and picking up, an animal that pulls, riding, things on the cart, leaving and
// coming back, the next scene, Reset turn. The whole rules bot and three real games around a stand-in for Foundry:
//   node tools/check_hauling.js        (LOG=1: what they say; STOP=drop: only up to letting go; SHOTS=<folder>: pictures, in a window)
const path = require("path");
const { root, wait, check, until, newId, clone, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems, shots } = require("./stand_in");
const hall = { format: 1, rooms: [{ p: [[-15, -7], [15, -7], [15, 7], [-15, 7]], h: 2.5 }], lines: [{ a: [0, -7], b: [0, 7], h: 2.5, w: -1 }], doors: [[0, 3, 1, 0, "Gate", 0]],
  ramps: [{ a: [5, -4], b: [11, -4], w: 3, y0: 0, y1: 1.5, k: "ramp", s: -1, fill: 1 }], spawn: [-10, 3, 0] };
for (const [name, s] of [["hall", hall], ["next", { ...hall, lines: [], doors: [], ramps: [], spawn: [5, 5, 0] }]])
  for (const f of [name + ".json", `worlds/w/foundry3d-scenes/${name}.json`]) files.set(f, Buffer.from(JSON.stringify(s)));

if (!process.env.LOG) console.warn = console.error = () => {};
const write = () => wait(1);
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
Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); d.parent = this; this.items.push(d); return d; };
Actor.prototype.createEmbeddedDocuments = async function (_t, l, o) { await write(); return l.map((i) => this.addItem(o?.keepId ? i : { ...i, _id: undefined })); };
Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { await write(); for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) {
  await write();
  for (const id of l) if (!this.items.get(id)) throw new Error("no such item");
  // As the system does: what is in a bag goes with it.
  for (const id of l) { const i = this.items.get(id); this.items.drop(i); for (const c of i.system.items || []) if (this.items.get(c)) this.items.drop(this.items.get(c)); }
};
Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };
const plainUpdate = Actor.prototype.update;
Actor.prototype.update = async function (c) { await write(); return plainUpdate.call(this, c); };

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error" && !/createDirectory/.test(d.message)) errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("morkborg");
  Actor.TYPES = ["base", "character", "creature", "follower", "container"];
  CONFIG.MB.itemEquipmentTypes = ["ammo", "armor", "container", "misc", "scroll", "shield", "weapon"];
  ChatMessage.getSpeaker = () => ({});
  ChatMessage.create = async (d) => d;
  // (ids as long as Foundry's)
  const create = Actor.create;
  Actor.create = (d) => create.call(Actor, { ...d, id: newId("A").padStart(16, "x") });
  const sync = game.scenes.get("sync");
  const anns = await Actor.create({ name: "Vark", type: "character", ownership: { default: 0, p2: 3 }, system: { hp: { value: 5, max: 5 }, silver: 3 }, items: [{ name: "Torch", type: "misc", system: { quantity: 4 } }] });
  await game.users.get("p2").update({ character: anns.id });
  const F = require(path.join(root, "rules-bot/foundry.js"));
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const fight = (globalThis.fight = { order: [], at: 0 });
  F.combatStart = async ({ tokenIds }) => { globalThis.fight.order = tokenIds.map((id) => ({ tokenId: id, name: game.scenes.get("sync").tokens.get(id).name })); return { combatId: "c", roll: "" }; };
  F.combatState = async () => ({ round: 1, turn: globalThis.fight.at, current: globalThis.fight.order[globalThis.fight.at], order: globalThis.fight.order });
  F.combatNext = async () => { const f = globalThis.fight; f.at = (f.at + 1) % f.order.length; return { round: 1, newRound: false }; };
  F.combatEnd = async () => {};
  const bot = startBot(" Object.assign(globalThis.foundry.utils, page.utils); await page.evaluate(Trade.install);", { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot), ann = await enter("p2", bot);
  let mike = await enter("p1", bot);
  await until(() => ann.see("m.joined and m.load_state == ''"), "Ann is in", 30);

  // ---------- A new character with a monkey, a donkey and a wagon ----------
  globalThis.companions = [{ name: "Monkey", type: "follower", system: { hp: { value: 2, max: 2 } } }, { name: "Donkey", type: "container", system: { capacity: { max: 15 } } }];
  const add = Actor.prototype.addItem;
  // (the wagon comes as a thing with a rope in it)
  Actor.prototype.addItem = function (i) { const r = add.call(this, i); if (i.name === "Sword") { add.call(this, { id: "wagonitem", name: "Small Wagon", type: "container", system: { quantity: 1, items: ["rope1"] } }); add.call(this, { id: "rope1", name: "Rope", type: "misc", system: { quantity: 1 } }); } return r; };
  await until(() => mike.see("m.making and m.char_creator.types.size() == 1"), "Mike makes a character", 30);
  await gm.ask({ do: 'm._send({"type": "gameplay-set", "set": {"rerolls": true}})' }); // (Mörk Borg has none)
  await until(() => mike.see("m.char_creator.rules.get('again') == true"), "the GM allows re-rolls");
  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.roll_box.visible"), "a roll shows");
  check(!sync.tokens.some((t) => /Donkey/.test(t.name)), "nothing of a mere roll stands in the scene");
  await mike.press("Roll again");
  await wait(800);
  check(game.actors.filter((a) => /Donkey/.test(a.name)).length === 1, "rolling again leaves one donkey");
  bot.message({ from: "p1", to: "bot", type: "char-keep", id: game.actors.find((a) => a.type === "character" && a.id !== anns.id).id, name: "Gret Mudfoot" }, "p1");
  await until(() => mike.see("m.joined and m.load_state == ''"), "Mike is in with his character", 30);
  Actor.prototype.addItem = add;
  const token = (name) => sync.tokens.find((t) => t.name === name);
  await until(() => ["Monkey", "Donkey", "Small Wagon"].every((n) => token("Gret's " + n)), "his monkey, donkey and wagon come with him: " + sync.tokens.map((t) => t.name).join());
  const grets = game.actors.find((a) => a.name === "Gret Mudfoot"), wagonActor = game.actors.find((a) => a.name === "Gret's Small Wagon");
  const cart = token("Gret's Small Wagon").id, donkey = token("Gret's Donkey").id, monkey = token("Gret's Monkey").id;
  check(!grets.items.some((i) => /Wagon|Rope/.test(i.name)) && wagonActor.items.some((i) => i.name === "Rope"), "the wagon is no thing in his bag any more, and what was in it is in it");
  check([cart, donkey, monkey].every((id) => sync.tokens.get(id).actor.ownership.p1 === 3), "they are his");
  await until(() => mike.see(`m.enemies.size() == 3 and m.riding.own().size() == 3`), "he sees them, and that they are his");
  await until(() => mike.see(`m.riding.info(m.enemies["${cart}"]).get("m") == "haul" and m.riding.info(m.enemies["${donkey}"]).get("m") == "self" and m.riding.info(m.enemies["${monkey}"]).is_empty()`), "the wagon is hauled, the donkey goes by itself, the monkey is no vehicle");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 60);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });

  const at = (what, g) => g.see(`(func(p): return [p.x, p.z, p.y]).call(${what}.position)`);
  const on = (g, id) => at(`m.enemies["${id}"]["node"]`, g), other = (key, g) => at(`m.others["${key}"]["node"]`, g);
  const apart = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const spot = {};
  const here = async (user) => (spot[user] = (await at("m.token", games[user])).slice(0, 2));
  const walk = async (user, x, z) => {
    const g = games[user], from = await here(user), n = Math.max(1, Math.ceil(apart(from, [x, z]) / 0.35));
    for (let i = 1; i <= n; i++) {
      spot[user] = [from[0] + ((x - from[0]) * i) / n, from[1] + ((z - from[1]) * i) / n];
      await g.ask({ do: `m.token.rotation.y = ${Math.atan2(from[0] - x, from[1] - z)}; m.token.position = Vector3(${spot[user][0]}, m.token.position.y, ${spot[user][1]})` });
      await wait(100);
    }
  };
  const go = async (g, x, z) => { await g.ask({ do: `m.token.position = Vector3(${x}, 0, ${z})` }); await wait(500); };
  const face = async (g, id) => { const p = await on(g, id); await g.ask({ do: `m.token.rotation.y = atan2(m.token.position.x - (${p[0]}), m.token.position.z - (${p[1]}))` }); };
  // To the side of it, looking at it.
  const beside = async (user, id) => { const p = await on(games[user], id); await walk(user, p[0], p[1] + 1.2); await face(games[user], id); await wait(300); };
  const hint = (g) => g.see("m.riding.hint()");
  const by = (id, sc = "hall") => bot.run(`riders.get(stateNow("${sc}"), "${id}")?.by || ""`);
  const both = async (id, g = [mike, ann, gm]) => Promise.all(g.map((o) => on(o, id)));

  // They follow him, the wagon doesn't.
  const parked = await on(gm, cart);
  await walk("p1", -5, 5);
  await until(async () => apart(await on(gm, monkey), [-5, 5]) < 3 && apart(await on(gm, donkey), [-5, 5]) < 3, "monkey and donkey follow him", 15);
  check(apart(await on(gm, cart), parked) < 0.1, "the wagon stays where it is");

  // ---------- Hauling ----------
  const sword = grets.items.find((i) => i.name === "Sword");
  check(sword.system.equipped === true, "he has a sword in his hand");
  await beside("p1", cart);
  check(/pull/.test(await hint(mike)), "beside the wagon: " + (await hint(mike)));
  await mike.shot("1 beside the wagon");
  await mike.ask({ key: "E" });
  await until(async () => (await by(cart)) === "p:p1", "E: he pulls it");
  check(sword.system.equipped === false, "... and has put the sword away");
  await until(() => mike.see("'put away' in m.roll_label.text"), "... and is told");
  await walk("p1", -6, 3);
  await wait(700);
  const behind = async (id, who, most, text) => {
    const ps = await both(id), w = [await at("m.token", mike), await other("p1", ann), await other("p1", gm)];
    const far = ps.map((p, i) => apart(p, w[i]));
    check(far.every((f) => f > 0.4 && f < most), `${text}: ${far.map((f) => f.toFixed(2))}`);
  };
  await behind(cart, "p1", 3, "it is behind him on all three screens");
  await mike.shot("2 pulling"); 
  await gm.ask({ do: `m.dm.focus = m.others["p1"]["node"].position` });
  await gm.ask({ do: "m.dm.cam_pitch = 0.6; m.dm.zoom = 7.0" });
  await gm.shot("2 pulling, from above");

  // Through a door and up a slope.
  await go(ann, -3, 5);
  bot.message({ from: "p1", to: "bot", type: "door-use", key: "0.00,3.00,0.00" }, "p1");
  await wait(600);
  await walk("p1", 3.5, 3);
  await wait(700);
  await behind(cart, "p1", 3, "through the door");
  check((await both(cart)).every((p) => p[0] > 0), "... it is on the other side, for everybody");
  await walk("p1", 3.5, -4);
  await walk("p1", 9.5, -4);
  await wait(700);
  await behind(cart, "p1", 3, "up the slope");
  const h = await both(cart), p1 = await at("m.token", mike);
  check(p1[2] > 0.9 && h.every((p) => p[2] > 0.3 && p[2] < p1[2] + 0.05), `... at the height of the slope: ${h.map((p) => p[2].toFixed(2))}, he is at ${p1[2].toFixed(2)}`);
  await gm.ask({ do: `m.dm.focus = m.others["p1"]["node"].position` });
  await gm.shot("3 on the slope");
  await walk("p1", 3.5, -4);
  await walk("p1", 3.5, 0);
  await wait(3500);
  const rest = await both(cart);
  check(rest.every((p) => apart(p, rest[0]) < 0.35), "after a while it stands at the same place for everybody: " + rest.map((p) => p.slice(0, 2).map((v) => v.toFixed(2))));

  // Slower with a heavy wagon.
  check((await mike.see("m.riding.slowed(4.0)")) === 4, "as fast as he walks");
  bot.message({ from: "p1", to: "bot", type: "ride-set", ids: [cart], change: { s: 2 } }, "p1");
  await until(async () => (await mike.see("m.riding.slowed(4.0)")) === 2, "its owner makes it slower: he walks slower with it");
  bot.message({ from: "p1", to: "bot", type: "ride-set", ids: [cart], change: { s: 0 } }, "p1");

  // ---------- Letting go, taking the sword ----------
  bot.message({ from: "p1", to: "bot", type: "sheet-action", action: { kind: "equip", itemId: sword.id } }, "p1");
  await until(async () => (await by(cart)) === "", "he takes his sword: he lets go of the wagon", 6);
  check(sword.system.equipped === true, "... the sword is in his hand");
  const left = await on(gm, cart);
  await walk("p1", 6, 2);
  await wait(500);
  check(apart(await on(gm, cart), left) < 0.3, "... the wagon stays");
  await beside("p1", cart);
  await mike.ask({ key: "E" });
  await until(async () => (await by(cart)) === "p:p1" && sword.system.equipped === false, "picked up again: the sword is away");
  await wait(600);
  check(/let go/.test(await hint(mike)), await hint(mike));
  // Let go of while walking, with a slow Foundry: it stands still at once on both screens, no jerk and no turn.
  const store = sync.updateEmbeddedDocuments;
  sync.updateEmbeddedDocuments = async function (...a) { await wait(400); return store.apply(this, a); };
  await walk("p1", 3, 1);
  const goesOn = walk("p1", -2, 2);
  await wait(700);
  await mike.ask({ key: "E" });
  const how = (g) => g.see(`(func(n): return [n.position.x, n.position.z, n.rotation.y]).call(m.enemies["${cart}"]["node"])`);
  const still = [[], []];
  for (const t0 = Date.now(); Date.now() - t0 < 4000; await wait(30)) (await Promise.all([how(mike), how(gm)])).forEach((p, i) => still[i].push(p));
  await goesOn;
  check((await by(cart)) === "", "E lets go");
  sync.updateEmbeddedDocuments = store;
  for (const [i, who] of [[0, "whoever let go"], [1, "somebody else"]]) {
    const l = still[i].slice(i ? 20 : 3), sum = l.slice(1).reduce((m, p, n) => m + apart(p, l[n]), 0), turn = l.slice(1).reduce((m, p, n) => m + Math.abs(Math.atan2(Math.sin(p[2] - l[n][2]), Math.cos(p[2] - l[n][2]))), 0);
    check(sum < 0.3 && turn < 0.4, `it settles quietly for ${who}: moved ${sum.toFixed(2)}, turned ${turn.toFixed(2)} (${l.length} looks)`);
    if (process.env.LOG) console.log(l.map((p) => p.map((n) => n.toFixed(2)).join(" ")).join(" | "));
  }

  if (process.env.STOP === "drop") process.exit(problems() ? 1 : 0);
  // ---------- A fight ----------
  await wait(500);
  await beside("p1", cart);
  await mike.ask({ key: "E" });
  await until(async () => (await by(cart)) === "p:p1", "he pulls it again");
  await gm.ask({ do: "m.dm._set_selection([]); m.dm._on_turn_toggle()" });
  await until(() => mike.see("m.turn_active"), "a fight starts while he pulls it");
  check((await by(cart)) === "p:p1", "... he still has it");
  check(!globalThis.fight.order.some((o) => /Wagon/.test(o.name)), "the wagon has no turn: " + globalThis.fight.order.map((o) => o.name));
  for (let i = 0; i < 6 && !(await mike.see("m.my_turn")); i++) { await gm.ask({ key: "N" }); await wait(500); }
  await until(() => mike.see("m.my_turn"), "his turn");
  const start = await at("m.token", mike), cartStart = await on(gm, cart);
  await walk("p1", start[0] + 2, start[1]);
  await wait(600);
  await behind(cart, "p1", 3, "it comes along on his turn");
  await mike.ask({ key: "E" });
  await until(async () => (await by(cart)) === "", "he lets go");
  await mike.see("m.cargo_window.look('" + cart + "')");
  await until(() => mike.see("m.cargo_window.visible"), "what is on it can be seen", 5);
  const rope = wagonActor.items.find((i) => i.name === "Rope");
  bot.message({ from: "p1", to: "bot", type: "cargo-move", id: cart, way: "out", item: rope.id, n: 1 }, "p1");
  await until(() => grets.items.some((i) => i.name === "Rope"), "he takes the rope from it");
  await mike.ask({ do: "m.cargo_window.close()" });
  bot.message({ from: "p1", to: "bot", type: "turn-reset" }, "p1");
  await until(async () => (await by(cart)) === "p:p1", "Reset turn: he has the wagon again", 6);
  await until(() => wagonActor.items.some((i) => i.name === "Rope") && !grets.items.some((i) => i.name === "Rope"), "... and the rope is on it");
  await until(async () => apart(await on(gm, cart), cartStart) < 0.5 && apart(await at("m.token", mike), start) < 0.2, "... where they were", 6);
  await gm.ask({ do: "m.dm._on_turn_toggle()" });
  await until(() => mike.see("not m.turn_active"), "over");
  await wait(500);

  // ---------- What it carries ----------
  await mike.ask({ key: "I" });
  await until(() => mike.see("m.cargo_window.visible"), "I shows what is on the one beside him, or the one he pulls");
  await mike.ask({ key: "I" });
  await until(() => mike.see("not m.cargo_window.visible"), "... and closes it");
  await mike.see(`m.cargo_window.look("${cart}")`);
  await until(() => mike.see(`m.cargo_window.visible and m.cargo_window.id == "${cart}"`), "the wagon's");
  await mike.shot("4 what it carries");
  check(await mike.see("m.cargo_window.pulled.visible"), "... with who pulls it");
  await mike.press("Put on");
  await until(() => wagonActor.items.some((i) => i.name === "Sword") && !grets.items.some((i) => i.name === "Sword"), "he puts his sword on it");
  // Ann, who doesn't own it, takes from it too.
  const cp = await on(ann, cart);
  await go(ann, cp[0], cp[1] - 1.2); await face(ann, cart);
  await until(async () => (await ann.see("m.riding.cargo()")) === cart, "Ann stands beside it");
  await ann.ask({ key: "I" });
  await until(() => ann.see("m.cargo_window.visible"), "... and looks too");
  bot.message({ from: "p2", to: "bot", type: "cargo-move", id: cart, way: "out", item: wagonActor.items.find((i) => i.name === "Sword").id, n: 1 }, "p2");
  await until(() => anns.items.some((i) => i.name === "Sword") && !wagonActor.items.some((i) => i.name === "Sword"), "... and takes the sword");
  await until(() => mike.see("not str(m.cargo_window.rows.find_children('*', 'Label', true, false).map(func(l): return l.text)).contains('Sword')"), "... which Mike sees", 5);
  bot.message({ from: "p2", to: "bot", type: "cargo-move", id: cart, way: "in", item: anns.items.find((i) => i.name === "Torch").id, n: 3 }, "p2");
  await until(() => wagonActor.items.find((i) => i.name === "Torch")?.system.quantity === 3 && anns.items.find((i) => i.name === "Torch").system.quantity === 1, "she puts three of four torches on it");
  await ann.ask({ do: "m.cargo_window.close()" });

  // ---------- The donkey pulls it, and somebody rides ----------
  const dp = await on(mike, cart);
  bot.message({ from: "gm", to: "bot", type: "enemy-move", scene: "hall", id: donkey, x: dp[0] - 2, z: dp[1] + 1, y: 0, rot: 0 }, "gm");
  bot.message({ from: "gm", to: "bot", type: "behave-go", scene: "hall", ids: [donkey], on: true }, "gm"); // (a drag holds it)
  await wait(1200);
  await until(() => mike.see(`"e:${donkey}" in m.riding.pullers("${cart}", false)`), "the donkey is near", 8);
  await mike.ask({ do: `m._send(m.riding.haul("${cart}", "e:${donkey}"))` });
  await until(async () => (await by(cart)) === "e:" + donkey, "he hands it to the donkey");
  await mike.ask({ do: "m.cargo_window.close()" });
  await until(async () => (await hint(ann)).includes("get on") || (await hint(ann)).includes("ride"), "the wagon can be ridden now: " + (await hint(ann)), 5).catch(() => {});
  await walk("p1", 5, 5);
  await walk("p1", 10, 4);
  await until(async () => { const [d, c] = [await on(gm, donkey), await on(gm, cart)]; return apart(d, [10, 4]) < 3.5 && apart(c, d) < 3.5; }, "the donkey follows him and pulls the wagon", 20);
  await gm.ask({ do: `m.dm.focus = m.others["p1"]["node"].position` });
  await gm.shot("5 the donkey pulls"); 
  await wait(2500);
  const cn = await on(ann, cart);
  await go(ann, cn[0], cn[1] + 1.2); await face(ann, cart); await wait(300);
  check(/ride|get on/.test(await hint(ann)), "Ann can get on: " + (await hint(ann)));
  await ann.ask({ key: "E" });
  await until(() => ann.see("not m.riding.mine().is_empty()"), "... she is on it");
  check(!(await ann.see("m.riding.driving()")), "... and drives nothing");
  await walk("p1", 10, 0);
  await walk("p1", 4, 3);
  await until(async () => apart(await on(gm, cart), [4, 3]) < 6 && apart(await other("p2", gm), await on(gm, cart)) < 0.9, "she is pulled along", 15);
  await gm.ask({ do: `m.dm.focus = m.others["p2"]["node"].position` });
  await gm.shot("6 Ann rides on the wagon");
  await ann.ask({ key: "E" });
  await until(() => ann.see("m.riding.mine().is_empty()"), "she gets off");

  // ---------- Settings: on the sheet, and the GM's ----------
  await mike.ask({ key: "C" });
  await until(() => mike.see("m.sheet.is_open() and m.sheet.find_children('*', 'CheckBox', true, false).filter(func(c): return c.text == 'Vehicle or mount' and c.is_visible_in_tree()).size() == 3"), "his sheet has the three of them");
  await mike.shot("7 sheet");
  const box = (g, id, root) => `${root}.find_children('*', 'VBoxContainer', true, false).filter(func(c): return "is_one" in c and c.ids == ["${id}"])[0]`;
  await mike.ask({ do: box(mike, cart, "m.sheet") + ".itself.pressed.emit()" });
  await until(() => sync.tokens.get(cart).flags.foundry3d.ride.m === "self", "Self-propelled on his sheet");
  await until(async () => (await by(cart)) === "", "... nobody pulls it any more");
  await mike.ask({ do: box(mike, monkey, "m.sheet") + ".is_one.button_pressed = true" });
  await until(() => sync.tokens.get(monkey).flags.foundry3d.ride?.m === "self", "any creature can be one: the monkey");
  bot.message({ from: "gm", to: "bot", type: "ride-set", scene: "hall", ids: [monkey], change: { n: 9 } }, "gm");
  await until(() => mike.see(`m.riding.load_text("${monkey}") != "" and not m.riding.too_much("${monkey}")`), "... it carries little: " + (await mike.see(`m.riding.load_text("${monkey}")`)));
  await bot.run(`riders.getOn(stateNow(sessions.get("p1").scene), "${monkey}", "p:p1")`);
  await until(() => mike.see(`m.riding.too_much("${monkey}")`), "the baby monkey with him on it: too much, and it carries him");
  await mike.shot("8b on the monkey");
  await bot.run(`riders.getOff(stateNow(sessions.get("p1").scene), "p:p1")`);
  await mike.ask({ do: box(mike, monkey, "m.sheet") + ".is_one.button_pressed = false" });
  await until(() => !sync.tokens.get(monkey).flags.foundry3d.ride?.m, "... and no longer");
  await mike.ask({ key: "Escape" });
  errors.length = 0;
  bot.message({ from: "p2", to: "bot", type: "ride-set", ids: [cart], change: { m: "haul" } }, "p2");
  await until(() => errors.length === 1, "Ann can't change his: " + errors.join());
  errors.length = 0;
  await gm.ask({ do: `m.dm._set_selection(["${cart}"])` });
  await wait(400);
  await gm.ask({ do: "m.dm.creature_box.get_children().filter(func(c): return \"box\" in c)[0].box.hauled.pressed.emit()" });
  await until(() => sync.tokens.get(cart).flags.foundry3d.ride.m === "haul", "the GM sets Hauled again");
  await gm.shot("8 selection");
  // Anything pulls anything: the monkey the wagon, from the GM's window.
  await gm.ask({ do: `m.dm._send_here(m.riding.haul("${cart}", "e:${monkey}"))` });
  await until(async () => (await by(cart)) === "e:" + monkey, "the monkey pulls the wagon");
  await gm.ask({ do: `m.dm._send_here(m.riding.haul("${cart}", ""))` });
  await until(async () => (await by(cart)) === "", "the GM unhitches it");

  // ---------- Torches are held ----------
  const has = (name) => anns.items.find((i) => i.name === name), held = (name) => !!has(name).system.equipped;
  const equip = (name) => bot.message({ from: "p2", to: "bot", type: "sheet-action", action: { kind: "equip", itemId: has(name).id } }, "p2");
  const burns = () => ann.see("m.hud.lit");
  anns.addItem({ name: "Bow", type: "weapon", system: { quantity: 1, handed: 2, weaponType: "ranged", damageDie: "d6" } });
  anns.addItem({ name: "Shield", type: "shield", system: { quantity: 1 } });
  const hand = (name) => has(name).flags?.foundry3d?.hand;
  const light = () => { const l = sync.tokens.find((t) => t.actorId === anns.id).light || {}; return [l.bright || 0, l.dim || 0, l.color?.css || l.color || ""].join(" "); };
  const act = (action) => bot.message({ from: "p2", to: "bot", type: "sheet-action", action }, "p2");
  const L = async () => { await wait(600); await ann.ask({ key: "L" }); };
  equip("Shield");
  await until(() => held("Shield"), "a shield on her arm");
  equip("Sword");
  await until(() => held("Sword"), "... and a sword");
  await L();
  await until(async () => held("Torch") && !held("Shield") && held("Sword") && await burns(), "L takes the torch in the left hand in place of the shield, and it is lit");
  check(hand("Torch") === "left", "... in the left one");
  const plain = light();
  await ann.shot("9 torch");
  await L();
  await until(async () => !held("Torch") && held("Shield") && !(await burns()), "L again: put away and out, the shield is back");
  // Another thing that gives light, with a light of its own.
  anns.addItem({ name: "Blue torch", type: "misc", system: { quantity: 1 }, flags: { foundry3d: { light: { bright: 6, dim: 12, color: "3040ff" } } } });
  anns.addItem({ name: "Lantern oil", type: "misc", system: { quantity: 1 } });
  anns.addItem({ name: "Oil lamp", type: "misc", system: { quantity: 1 } });
  await until(() => ann.see("str(m.sheet.data).contains('Blue torch')"), "a blue torch, a lamp and lamp oil");
  await ann.ask({ key: "C" });
  await ann.ask({ do: 'm.sheet.show_tab("items")' });
  const drops = 'm.sheet.lists["items"]._top.find_children("*", "OptionButton", true, false)';
  await until(async () => (await ann.see(`" ".join(range(${drops}[0].item_count).map(func(i): return ${drops}[0].get_item_text(i)))`)) === "Torch Blue torch Oil lamp", "her sheet asks which one is her torch: no oil");
  check(/light 6 m, dim 12 m/.test(await ann.see(`str(m.sheet.lists["items"].find_children("*", "Label", true, false).map(func(l): return l.text))`)), "... and says how far it shines");
  await ann.shot("9a which torch");
  await ann.ask({ do: `${drops}[0].item_selected.emit(1)` });
  await until(() => anns.flags.foundry3d.torch?.item === has("Blue torch").id, "she picks the blue one");
  await wait(300);
  await ann.ask({ do: `${drops}[1].item_selected.emit(1)` });
  await until(() => anns.flags.foundry3d.torch?.hand === "right", "... in the right hand");
  await ann.ask({ key: "C" });
  await L();
  await until(async () => held("Blue torch") && !held("Sword") && held("Shield") && !held("Torch") && await burns(), "L takes that one, in place of the sword");
  check(/#3040ff$/.test(light()) && light() !== plain, `... with its own light: ${light()}, the plain torch has ${plain}`);
  await has("Blue torch").update({ "flags.foundry3d.light": { bright: 1.5, dim: 3, color: "ff0000" } });
  await until(() => /#ff0000$/.test(light()), "its light is changed while it burns", 5);
  act({ kind: "torch-item", itemId: has("Torch").id });
  await until(() => held("Torch") && !held("Blue torch") && light() === plain, "the plain torch again: she changes them at once");
  act({ kind: "torch-hand", hand: "left" });
  await until(() => hand("Torch") === "left" && !held("Shield"), "... and moves it to the left hand");
  await L();
  await until(async () => !held("Torch") && !(await burns()), "... away");
  for (const n of ["Blue torch", "Oil lamp", "Lantern oil"]) anns.items.drop(has(n));
  if (held("Shield")) equip("Shield");
  if (held("Sword")) equip("Sword");
  await until(() => !held("Shield") && !held("Sword"), "her hands are empty");
  equip("Torch");
  await until(async () => held("Torch") && await burns(), "Equip on the sheet lights it too");
  equip("Sword");
  await until(() => held("Sword"), "a sword goes with it");
  await wait(1500);
  check(held("Torch") && await burns(), "... it burns on");
  equip("Bow");
  await until(() => held("Bow") && !held("Torch") && !held("Sword"), "a bow needs both hands: sword and torch are put away");
  await until(async () => !(await burns()) && !(sync.tokens.find((t) => t.actorId === anns.id).light?.dim > 0), "... and the light is out", 5);
  equip("Torch");
  await until(() => held("Torch") && !held("Bow"), "the torch again: the bow is put away");
  equip("Sword");
  await until(() => held("Sword"), "sword and torch");
  equip("Shield");
  await until(() => held("Shield") && !held("Torch") && held("Sword"), "a shield takes the torch's hand");
  equip("Torch");
  await until(() => held("Torch") && !held("Shield"), "... and the other way round");
  // Anything in either hand.
  const inHand = (side) => ann.see(`"\\n".join(m.hud.content["held"]["${side}"].map(func(e): return str(e["text"])))`);
  const swapHand = (name) => bot.message({ from: "p2", to: "bot", type: "sheet-action", action: { kind: "hand", itemId: has(name).id } }, "p2");
  await until(async () => /Sword/.test(await inHand("right")) && /Torch/.test(await inHand("left")), "sword right, torch left");
  swapHand("Sword");
  await until(async () => /Sword/.test(await inHand("left")) && /Torch/.test(await inHand("right")), "the sword goes in the left hand, the torch in the right one");
  await ann.ask({ key: "C" });
  await ann.ask({ do: 'm.sheet.show_tab("items")' });
  await ann.ask({ do: `m.sheet.lists["items"].pick("${has("Sword").id}")` });
  await until(() => ann.see("m.sheet.is_open() and str(m.sheet.find_children('*', 'Button', true, false).map(func(b): return b.text)).contains('To right hand')"), "the sheet has a button for the other hand");
  await ann.shot("9b either hand");
  await ann.ask({ key: "C" });
  anns.addItem({ name: "Knife", type: "weapon", system: { quantity: 1, handed: 1, weaponType: "melee", damageDie: "d4" } });
  equip("Knife");
  await until(() => held("Knife") && held("Sword") && !held("Torch"), "a weapon in each hand");
  equip("Torch");
  await until(() => held("Torch") && held("Sword") && !held("Knife"), "the torch again, in the hand it was in");
  await until(burns, "it burns");
  // Shooting with the bow from the sheet, without taking it up first.
  bot.message({ from: "p2", to: "bot", type: "attack", itemId: has("Bow").id, target: { id: monkey }, targetId: monkey, light: { a: 2, b: 2, los: true, dist: 3 } }, "p2");
  await until(() => !held("Torch"), "shooting a bow puts it away too", 5);
  await until(async () => !(await burns()), "... and out", 5);
  await wait(500);
  equip("Torch");
  await until(burns, "it burns once more");
  bot.message({ from: "gm", to: "bot", type: "haul-set", scene: "hall", id: cart, by: "p:p2", gap: 1.5 }, "gm");
  await until(async () => (await by(cart)) === "p:p2" && !held("Torch"), "pulling the wagon takes both hands");
  await until(async () => !(await burns()), "... the light is out", 5);
  await gm.ask({ do: `m.dm._send_here(m.riding.haul("${cart}", ""))` });
  await until(async () => (await by(cart)) === "", "she lets go");
  errors.length = 0;

  // ---------- Leaving and coming back ----------
  await wait(500);
  await beside("p1", cart);
  await mike.ask({ key: "E" });
  await until(async () => (await by(cart)) === "p:p1", "he pulls it himself");
  await wait(1500);
  const tokens = sync.tokens.length;
  mike.quit(); game.users.get("p1").active = false; bot.user("p1", false);
  await wait(1500);
  const stood = await on(gm, cart);
  mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "he leaves and comes back", 30);
  await wait(1500);
  check(sync.tokens.length === tokens, "... nothing is there twice");
  check(apart(await on(mike, cart), stood) < 0.4, "... the wagon is where it was");
  check((await by(cart)) === "p:p1", "... and he still has it");

  // ---------- The next scene ----------
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "next" }, "gm");
  await until(() => [cart, donkey, monkey].every((id) => sync.tokens.get(id).flags.foundry3d.scene === "next"), "the next scene: all come along, the wagon too as he pulls it", 20);
  await until(() => mike.see(`m.load_state == '' and m.enemies.has("${cart}")`), "... he sees it there", 20);
  await wait(1500);
  check((await by(cart, "next")) === "p:p1" && apart(await on(mike, cart), await at("m.token", mike)) < 3, "... behind him");
  await mike.ask({ key: "E" });
  await until(async () => (await by(cart, "next")) === "", "he lets go");
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "hall" }, "gm");
  await until(() => sync.tokens.get(donkey).flags.foundry3d.scene === "hall", "back: the donkey comes along", 20);
  await wait(1000);
  check(sync.tokens.get(cart).flags.foundry3d.scene === "next", "... the wagon he left stays there");
  check(!errors.length, "no errors " + errors.splice(0).join(" "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `HAULING: ${problems()} problem(s)` : "HAULING: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
