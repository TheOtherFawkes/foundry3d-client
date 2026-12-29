// Checks that players put their own items down in the world: a torch on the floor, on a wall, a ceiling, an upper
// floor and in a carved cave, its light for everybody, moving it with the gizmo, putting it out, taking it back,
// what others and the GM may do, and what the rules bot refuses. The whole rules bot, a GM's and two players'
// games around a small stand-in for Foundry; the gizmo needs a screen:
//   xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_place.js        (SHOTS=<folder>: pictures; LOG=1: what they say)
const fs = require("fs"), os = require("os"), path = require("path");
const { spawn, spawnSync } = require("child_process");
const part = process.argv[2];
if (!part) { // both parts at once
  const all = ["house", "cave", "looks"].map((p) => new Promise((r) => { let out = ""; const c = spawn(process.execPath, [__filename, p], { stdio: ["ignore", "pipe", "inherit"] }); c.stdout.on("data", (b) => (out += b)); c.on("exit", (code) => { console.log(out); r(code); }); }));
  Promise.all(all).then((c) => process.exit(c.some(Boolean) ? 1 : 0));
  return;
}
const wanted = process.env.SHOTS;
process.env.SHOTS ||= fs.mkdtempSync(path.join(os.tmpdir(), "place-"));
const { root, wait, check, until, newId, clone, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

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

// ---------- The scenes: a house with an upper floor, a wall inside; a carved cave ----------
const box = (r, y) => ({ p: [[-r, -r], [r, -r], [r, r], [-r, r]], h: 2.5, y, roof: 1 });
const put = (name, scene) => { for (const f of [name + ".json", `worlds/w/foundry3d-scenes/${name}.json`]) files.set(f, Buffer.from(JSON.stringify(scene))); };
put("hall", { format: 1, sky: { k: "dark" }, distance: { on: 0 }, lighting: { on: 1, amb: 0.15 }, rooms: [box(8, 0), box(8, 3)], lines: [{ a: [-3, -4], b: [3, -4], h: 2.5, w: -1, y: 0 }], props: [["table", -5, 5, 0, 1, -1]], spawn: [0, 0, 0] });
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "cave-")), out = path.join(tmp, "cave.json");
const bin = path.join(root, "Godot"), godot = process.env.GODOT || path.join(bin, fs.readdirSync(bin).filter((f) => /^Godot_v.*(linux\.x86_64|win64\.exe)$/.test(f)).pop());
if (part === "cave") spawnSync(godot, ["--headless", "--path", path.join(root, "client"), "res://tests/cave_move_check.tscn", "--", "--out=" + out], { timeout: 120000, env: { ...process.env, XDG_DATA_HOME: tmp, APPDATA: tmp } });
const cave = part === "cave" ? JSON.parse(fs.readFileSync(out, "utf8")) : { spots: [[0, 0, 0]], scene: {} }, high = cave.spots.reduce((a, b) => (a[2] > b[2] ? a : b));
const rock = { ...cave.scene.rock };
delete rock.w; delete rock.f;
put("cave", { format: 1, rock, sky: { k: "dark" }, distance: { on: 0 }, lighting: { on: 1, amb: 0.15 }, spawn: high });

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error" && !/createDirectory|rules-bot\.log/.test(d.message)) errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("morkborg");
  Actor.TYPES = ["base", "character", "creature"];
  CONFIG.MB.itemEquipmentTypes = ["ammo", "armor", "misc", "weapon"];
  ChatMessage.getSpeaker = () => ({});
  ChatMessage.create = async (d) => d;
  const create = Actor.create;
  Actor.create = (d) => create.call(Actor, { ...d, id: newId("A").padStart(16, "x") });
  const karg = await Actor.create({ name: "Karg", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } },
    items: [{ name: "Torch", type: "misc", system: { quantity: 3 } }, { name: "Rope", type: "misc", system: { quantity: 1 } }] });
  const vark = await Actor.create({ name: "Vark", type: "character", ownership: { default: 0, p2: 3 }, system: { hp: { value: 5, max: 5 } }, items: [] });
  await game.users.get("p1").update({ character: karg.id });
  await game.users.get("p2").update({ character: vark.id });
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const F = require(path.join(root, "rules-bot/foundry.js"));
  globalThis.fight = { order: [], at: 0 };
  F.combatStart = async ({ tokenIds }) => { globalThis.fight.order = tokenIds.map((id) => ({ tokenId: id, name: game.scenes.get("sync").tokens.get(id).name })); return { combatId: "c", roll: "" }; };
  F.combatState = async () => ({ round: 1, turn: globalThis.fight.at, current: globalThis.fight.order[globalThis.fight.at], order: globalThis.fight.order });
  F.combatNext = async () => { globalThis.fight.at = (globalThis.fight.at + 1) % globalThis.fight.order.length; return { round: 1, newRound: false }; };
  F.combatEnd = async () => {};
  const bot = startBot(" Object.assign(globalThis.foundry.utils, page.utils); await page.evaluate(Trade.install); await page.evaluate(Placing.install); await page.evaluate(Throwing.install);", { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } });
  globalThis.foundry.applications = { apps: { FilePicker: { implementation: FilePicker } } };
  await wait(1500);
  const mike = await enter("p1", bot), ann = await enter("p2", bot), gm = await enter("gm", bot);
  for (const [g, n] of [[mike, "Mike"], [ann, "Ann"]]) await until(() => g.see("m.joined and m.load_state == '' and m.party.entries.size() > 0"), n + " is in", 60);
  await until(() => gm.see("m.joined"), "the GM comes", 30);
  const open = async (name) => {
    await gm.ask({ do: `m._open_scene('${name}')` });
    await until(() => gm.see(`m.load_state == '' and m.dm.loaded_scene == '${name}'`), "the GM has " + name + " open", 60);
    await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  };
  await open("hall");
  if (problems()) process.exit(1);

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
  const hint = (g = mike) => g.see("m.hud.hint_label.text");
  const prop = (g, id, what) => g.see(`(func(v): return v.props[v.laid['${id}']]${what}).call(${g === gm ? "m.dm.view" : "m.view"})`);
  const light = (g, p) => g.see(`${g === gm ? "m.dm.view" : "m.view"}.fx.light_at(Vector3(${p}))`);
  const last = async () => (await loot()).at(-1);
  const place = async (p, text) => {
    const n = (await loot()).length;
    await look(mike, p);
    await mike.ask({ key: "P" });
    await until(() => mike.see("not m.placing.item.is_empty()"), text + ": P takes the torch in hand", 5);
    await wait(400);
    await click(mike);
    await until(async () => (await loot()).length === n + 1, text + ": a click puts it there", 5);
    return last();
  };

  if (part === "house") {
  // ---------- On the floor ----------
  check((await light(ann, [2, 0, -1.5])) === 0, "it is dark");
  const one = await place([2, 0, -1.5], "the floor");
  check(Math.hypot(one.x - 2, one.z + 1.5) < 0.2 && one.y === 0 && !one.h, "it stands where he looked: " + JSON.stringify(one));
  check(count(karg, "Torch") === 2, "one torch less in the inventory");
  for (const [g, n] of [[mike, "Mike"], [ann, "Ann"], [gm, "the GM"]]) await until(async () => (await loot(g)).length === 1 && (await light(g, [2, 0, -1.5])) === 2, n + " sees its light", 5);
  await mike.shot("floor");
  await ann.shot("floor-ann");

  // ---------- On a wall ----------
  await look(mike, [-1, 1.3, -4]);
  const wall = await place([-1, 1.3, -4], "a wall");
  check(Math.abs(wall.x + 1) < 0.2 && wall.h > 0.8 && wall.h < 1.8 && Math.abs(wall.z + 4) < 0.35, "it hangs on the wall: " + JSON.stringify(wall));
  await until(async () => (await light(ann, [-1, 0, -2])) === 2, "its light falls into the room for Ann too", 5);
  const upright = await prop(ann, wall.id, "['node'].global_basis.y.normalized().y"), outward = await prop(ann, wall.id, "['node'].global_basis.z.normalized().z");
  check(upright > 0.99 && Math.abs(outward - 1) < 0.01, "upright, away from the wall: " + [upright, outward]);
  await stand(ann, [-1, 0, -1.5]);
  await look(ann, [-1, 1, -4]);
  await ann.shot("wall");

  // ---------- Moving it with the gizmo ----------
  await stand(mike, [0, 0, -2]);
  await look(mike, [one.x, 0.35, one.z]);
  check(/E: take Torch/.test(await hint()) && /P: move it/.test(await hint()), "he looks at his torch: " + (await hint()));
  await mike.ask({ key: "P" });
  await until(async () => (await mike.see("m.placing.again")) === one.id, "P: it is in his hand", 5);
  check(!(await mike.see("m.placing.moving()")) && /arrows and rings/.test(await mike.see("m.placing.hint()")), "a ghost, and P again for the gizmo is offered");
  const from = mike.sent.length;
  await look(mike, [one.x - 1, 0, one.z]);
  await wait(300);
  await click(mike);
  await until(async () => { const l = (await loot(ann)).find((o) => o.id === one.id); return l && one.x - l.x > 0.5 && one.x - l.x < 1.5; }, "a click puts it there, for Ann too", 5);
  check(!(await mike.see("m.placing.busy()")) && mike.sent.slice(from).some((m) => m.type === "item-move" && m.live === false), "his hand is empty, and the place is told");
  Object.assign(one, (await loot(ann)).find((l) => l.id === one.id));
  await look(mike, [one.x, 0.35, one.z]);
  await mike.ask({ key: "P" });
  await wait(300);
  await mike.ask({ key: "P" });
  await wait(500);
  check((await mike.see("m.placing.moving()")) && (await mike.see("m.placing.bar.visible")), "P twice: the gizmo and its bar");
  check((await mike.see("Input.mouse_mode")) === 0, "the mouse is free");
  await mike.shot("gizmo");
  // The arrow along x: found with the gizmo's own size.
  const handle = (axis) => mike.see(`(func(): var g = m.placing._gizmo; var at = g.transform; var a = m.camera.unproject_position(at.origin); var b = m.camera.unproject_position(at.origin + at.basis[${axis}].normalized() * g._gizmo_scale * (g.GIZMO_ARROW_OFFSET + 0.17)); return [a.x, a.y, b.x, b.y]).call()`);
  const drag = async (by, axis = 0) => {
    const [ax, ay, bx, by_] = await handle(axis);
    const len = Math.hypot(bx - ax, by_ - ay), u = [(bx - ax) / len, (by_ - ay) / len];
    await mike.ask({ mouse: { at: [[bx, by_], [bx + u[0] * by, by_ + u[1] * by], [bx + u[0] * by, by_ + u[1] * by]], real: true } });
  };
  const was = [await prop(ann, one.id, "['x']"), await prop(ann, one.id, "['z']")], sent = mike.sent.length;
  await drag(70);
  await until(async () => Math.hypot((await prop(ann, one.id, "['x']")) - was[0], (await prop(ann, one.id, "['z']")) - was[1]) > 0.2, "an arrow is dragged: Ann sees it elsewhere", 5);
  await wait(600);
  const now = (await loot(ann)).find((l) => l.id === one.id);
  check(Math.abs((await prop(mike, one.id, "['x']")) - now.x) < 0.02 && Math.abs((await prop(ann, one.id, "['x']")) - now.x) < 0.02, "everybody has it in the same place");
  check(mike.sent.slice(sent).some((m) => m.type === "item-move" && m.live === false), "the last place is told");
  await drag(1500);
  await wait(800);
  const far = (await loot(ann)).find((l) => l.id === one.id);
  check(Math.hypot(far.x - 0, far.z + 2) <= 5.05, "dragged far away it stays within reach: " + Math.hypot(far.x, far.z + 2).toFixed(2));
  // Put out and lit.
  await mike.ask({ do: "m.placing._lit.button_pressed = false" });
  await until(async () => (await loot(ann)).find((l) => l.id === one.id).lit === 0 && (await light(ann, [far.x, 0, far.z])) < 2, "put out: dark for Ann", 5);
  await wait(300);
  await mike.ask({ do: "m.placing._lit.button_pressed = true" });
  await until(async () => (await light(ann, [far.x, 0, far.z])) === 2, "lit again", 5);
  await mike.ask({ key: "Escape" });
  check(!(await mike.see("m.placing.busy()")), "Esc: done");

  // ---------- Others ----------
  await stand(ann, [far.x, 0, far.z + 0.6]);
  await look(ann, [far.x, 0.3, far.z]);
  check(/take Torch/.test(await hint(ann)) && /move it/.test(await hint(ann)), "Ann is offered it too: " + (await hint(ann)));
  errors.length = 0;
  for (const m of [`{'type': 'item-move', 'id': '%', 'x': ${far.x + 0.3}, 'y': 0.0, 'z': ${far.z}}`, "{'type': 'loot-lit', 'id': '%', 'lit': false}"]) await ann.ask({ do: `m._send(${m.replace("%", one.id)})` });
  const near = [far.x + 0.3, 0, far.z];
  await until(async () => { const l = (await loot()).find((o) => o.id === one.id); return Math.abs(l.x - near[0]) < 0.02 && l.lit === 0; }, "she moves it and puts it out: " + errors.join(" | "), 5);
  await ann.ask({ do: `m._send({'type': 'loot-take', 'id': '${one.id}', 'y': 0.0})` });
  await until(() => count(vark, "Torch") === 1, "she takes it", 5);
  const hers = vark.items.find((i) => i.name === "Torch");
  await ann.ask({ do: `m._send({'type': 'item-place', 'scene': 'hall', 'itemId': '${hers.id}', 'x': ${far.x}, 'y': 0.0, 'z': ${far.z}, 'lit': true})` });
  await until(async () => count(vark, "Torch") === 0 && (await loot()).some((l) => l.who === "Vark"), "and puts it down herself", 5);
  one.id = (await loot()).find((l) => l.who === "Vark").id;
  errors.length = 0;
  for (const m of ["{'type': 'item-place', 'itemId': '" + karg.items.find((i) => i.name === "Rope").id + "', 'x': 7.0, 'y': 0.0, 'z': 7.0, 'lit': true}", `{'type': 'item-move', 'id': '${one.id}', 'x': -7.0, 'y': 0.0, 'z': 7.0}`]) await mike.ask({ do: `m._send(${m})` });
  await until(() => errors.length === 2 && errors.every((e) => /reach/.test(e)), "and him beyond his reach: " + errors.join(" | "), 5);
  check(count(karg, "Rope") === 1, "the rope is still his");
  // What the GM laid there: players move it too.
  const book = new Item({ id: "bookbookbookbook", name: "Book", type: "misc", system: {} });
  game.items.push(book);
  await gm.ask({ do: `m.dm.send.call({'type': 'loot-place', 'scene': 'hall', 'ref': {'src': 'world', 'id': '${book.id}'}, 'name': 'Book', 'count': 1, 'look': 'chest', 'x': -1.5, 'y': 0.0, 'z': -1.5})` });
  await until(async () => (await loot()).some((l) => l.name === "Book"), "the GM lays a book there", 5);
  const its = async () => (await loot(ann)).find((l) => l.name === "Book");
  await stand(mike, [0, 0, 0]);
  await look(mike, [-1.5, 0.2, -1.5]);
  check(/P: move it/.test(await hint()), "Mike is offered to move it: " + (await hint()));
  await mike.ask({ do: `m._send({'type': 'item-move', 'id': '${(await its()).id}', 'x': -2.0, 'y': 0.0, 'z': -1.0})` });
  await until(async () => { const l = await its(); return l.x === -2 && l.z === -1; }, "he moves it, everybody sees it", 5);
  await gm.ask({ do: `m.dm.send.call({'type': 'loot-remove', 'scene': 'hall', 'ids': ['${(await its()).id}']})` });
  await until(async () => !(await its()), "gone again", 5);
  // The GM: no limits.
  await gm.ask({ do: `m.dm.send.call({'type': 'loot-move', 'scene': 'hall', 'items': [{'id': '${one.id}', 'x': -6.0, 'y': 0.0, 'z': -6.0, 'lies': true}]})` });
  await until(async () => (await loot()).some((l) => l.id === one.id && l.x === -6), "the GM moves it anywhere", 5);
  await gm.ask({ do: `m.dm.laid.pick('${one.id}')` });
  await wait(300);
  check((await gm.see("m.dm.laid.lit_tick.visible and m.dm.laid.lit_tick.button_pressed")) && /Vark/.test(await gm.see("m.dm.laid.owner_label.text")), "Selection says who put it there and that it burns");
  await gm.ask({ do: "m.dm.laid.lit_tick.button_pressed = false" });
  await until(async () => (await light(mike, [-6, 0, -6])) === 0, "the GM puts it out", 5);
  await wait(300);
  await gm.ask({ do: "m.dm.laid.lit_tick.button_pressed = true" });
  await gm.shot("gm");

  // ---------- Any item, from the Character window; on a table ----------
  await stand(mike, [-4.1, 0, 4.1]);
  await look(mike, [-5, 0.75, 5]);
  await mike.ask({ do: `m._run_action({'kind': 'place', 'itemId': '${karg.items.find((i) => i.name === "Rope").id}'})` });
  await until(() => mike.see("not m.placing.item.is_empty()"), "Place: the rope in hand", 5);
  await wait(500);
  await mike.shot("ghost");
  check(/Click: put Rope there/.test(await hint()), await hint());
  await click(mike);
  await until(() => count(karg, "Rope") === 0, "the rope left the inventory", 5);
  const rope = await last();
  check(rope.h > 0.3 && /^-?0.0,1.0,-?0.0$/.test(rope.m) && rope.lit === undefined, "it lies on the table, without a light: " + JSON.stringify(rope));
  await wait(500);
  check(/E: take Rope/.test(await hint()), "still looking at it: " + (await hint()));
  await mike.ask({ key: "E" });
  await until(() => count(karg, "Rope") === 1, "E takes it back", 5);

  // ---------- Foundry fails halfway; put down with a right click: nothing happens ----------
  failing = true;
  errors.length = 0;
  await mike.ask({ do: `m._run_action({'kind': 'place', 'itemId': '${karg.items.find((i) => i.name === "Rope").id}'})` });
  await until(() => mike.see("not m.placing.item.is_empty()"), "again", 5);
  await wait(300);
  await click(mike);
  await until(() => errors.length > 0, "Foundry says no", 5);
  failing = false;
  await wait(500);
  check(count(karg, "Rope") === 1 && !(await loot()).some((l) => l.name === "Rope"), "then it is still on him and not in the scene");
  await mike.ask({ key: "P" });
  await until(() => mike.see("not m.placing.item.is_empty()"), "a torch in hand", 5);
  await click(mike, { button: "right" });
  check(!(await mike.see("m.placing.busy()")) && count(karg, "Torch") === 1, "a right click keeps it");

  // ---------- The upper floor ----------
  await stand(mike, [0, 3, 0]);
  const up = await place([1.5, 3, 1.5], "the upper floor");
  check(up.y === 3 && !up.h, "it stands on the upper floor: " + JSON.stringify(up));
  check((await light(ann, [1.5, 3, 1.5])) === 2 && (await light(ann, [1.5, 0, 1.5])) === 0, "its light stays up there");
  check(count(karg, "Torch") === 0, "that was the last one");
  await look(mike, [-3, 4, 0]);
  errors.length = 0;
  await mike.ask({ key: "P" });
  await until(() => errors.some((e) => /no torch/.test(e)), "without one: " + errors.join(), 5);

  // ---------- A fight: only on one's turn; Reset turn ----------
  await gm.ask({ do: "m.dm.send.call({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}, {'userId': 'p2'}]})" });
  await until(() => mike.see("m.turn_active"), "a fight", 10);
  await wait(1500);
  if (await mike.see("m.turn_active and m.my_turn")) {
    await look(mike, [1.5, 3.35, 1.5]);
    await mike.ask({ key: "E" });
    await until(() => count(karg, "Torch") === 1, "taken on his turn", 5);
    await mike.ask({ key: "Backspace", shift: true });
    await until(async () => count(karg, "Torch") === 0 && (await loot()).some((l) => l.y === 3), "Reset turn: it stands there again", 10);
  } else console.log("(not his turn first: left out)");
  await gm.ask({ do: "m.dm.send.call({'type': 'turn-stop', 'scene': 'hall'})" });
  await until(() => mike.see("not m.turn_active"), "over", 10);

  }
  // ---------- The next scene, a carved cave; what lies in the hall stays there ----------
  if (part === "house") await stand(mike, [0, 0, 0]);
  else await place([1.5, 0, 1.5], "the hall");
  const left = (await loot()).length;
  await karg.update({});
  karg.addItem({ name: "Torch", type: "misc", system: { quantity: 2 } });
  if (part === "cave") {
  await open("cave");
  await gm.ask({ do: "m.dm.send.call({'type': 'scene-show', 'name': 'cave'})" });
  for (const [g, n] of [[mike, "Mike"], [ann, "Ann"]]) await until(() => g.see("m.load_name == 'cave' and m.load_state == ''"), n + " is in the cave", 60);
  await stand(mike, [high[0], high[2], high[1]]);
  await look(mike, [high[0] + 1, high[2], high[1]]);
  const deep = await place([high[0] + 1, high[2], high[1]], "a cave floor");
  check(Math.abs(deep.y - high[2]) < 0.5, "on the cave's floor, high up: " + JSON.stringify(deep) + " " + high);
  await until(async () => (await light(ann, [deep.x, deep.y, deep.z])) === 2, "its light for Ann", 5);
  // A cave wall: the first steep thing around him.
  const wallAt = await mike.see(`(func():
\t\tfor i in 32:
\t\t\tvar h = m.view.surface_hit(m.camera.global_position, Vector3(cos(i * TAU / 32), 0.1, sin(i * TAU / 32)))
\t\t\tif not h.is_empty() and absf(h['normal'].y) < 0.4 and h['position'].distance_to(m.camera.global_position) < 4.5:
\t\t\t\treturn [h['position'].x, h['position'].y, h['position'].z]
\t\treturn []).call()`);
  if (wallAt?.length) {
    const hung = await place(wallAt, "a cave wall");
    check(hung.h > 0.3 && Math.hypot(hung.x - wallAt[0], hung.z - wallAt[2]) < 0.5, "it hangs there: " + JSON.stringify(hung));
    await mike.shot("cave");
  } else console.log("(no wall near enough)");
  await open("hall");
  await gm.ask({ do: "m.dm.send.call({'type': 'scene-show', 'name': 'hall'})" });
  await until(() => mike.see("m.load_name == 'hall' and m.load_state == ''"), "back in the hall", 60);
  await until(async () => (await loot()).length === left, "everything there is as it was left: " + left, 10);
  check((await loot()).every((l) => l.who), "with who put it there");
  }
  if (part === "looks") {
    // ---------- What the GM sets: model, animation, reach ----------
    const M = "asset:bundled/clutter/fantasy-props-megakit/", bag = M + "Bag.gltf", scroll = M + "Scroll_1.gltf";
    const its = async (g) => (await loot(g)).find((l) => l.name === "Rope");
    const drop = async (name, p) => { // as with its Place button
      const n = (await loot()).length, it = karg.items.find((i) => i.name === name);
      await look(mike, p);
      await mike.ask({ do: `m.placing.ask('${it.id}')` });
      await until(() => mike.see("not m.placing.item.is_empty()"), name + " in hand", 5);
      await wait(400);
      await click(mike);
      await until(async () => (await loot()).length === n + 1, name + " is put down", 5);
      return last();
    };
    const rope = await drop("Rope", [2, 0, -1.5]);
    check(/Rope_1/.test(rope.look) && !rope.act, "a rope looks like one: " + rope.look);
    await gm.ask({ do: `m.dm.laid.pick('${rope.id}')` });
    const box = "m.dm.laid.look_box";
    await until(() => gm.see(`${box}.is_visible_in_tree() and ${box}.look == '${rope.look}'`), "Selection shows its look", 5);
    await gm.ask({ do: `${box}._pick('${bag}', 'float')` });
    await until(async () => { const l = (await its(ann)); return l.look === bag && l.act === "float"; }, "the GM changes this one, Ann sees it", 5);
    const y = async () => ann.see(`(func(): return m.view.item_moves._live.values()[0]['pivot'].position.y if not m.view.item_moves._live.is_empty() else -1.0).call()`);
    const y1 = await y();
    await until(async () => { const y2 = await y(); return y1 > 0 && y2 > 0 && y2 !== y1; }, "it floats there", 5);
    check((await count(karg, "Rope")) === 0, "still off him");
    await gm.ask({ do: "m.dm.undo_step(false)" });
    await until(async () => { const l = (await its(ann)); return l.look === rope.look && !l.act; }, "undo", 5);
    await gm.ask({ do: "m.dm.undo_step(true)" });
    await until(async () => (await its(ann)).look === bag, "redo", 5);
    await until(() => gm.see(`${box}.look == '${bag}'`), "Selection shows it again", 5);
    await gm.ask({ do: `${box}._default.pressed.emit()` });
    await until(() => gm.see(`${box}._usual.visible`), "Set as default", 5);
    await until(async () => (await its(ann)).look === bag && !(await its(gm)).own, "it is like all ropes now", 5);
    await stand(mike, [1, 0, -1.5]);
    await look(mike, [2, 0.1, -1.5]);
    await mike.ask({ key: "E" });
    await until(() => count(karg, "Rope") === 1, "he takes the rope", 5);
    const again = await drop("Rope", [2, 0, -2]);
    check(again.look === bag && again.act === "float", "put down again it looks as the GM set: " + [again.look, again.act]);
    await gm.ask({ do: `m.dm.laid.pick('${again.id}')` });
    await until(() => gm.see(`${box}._usual.visible`), "Selection knows of the default", 5);
    await gm.ask({ do: `${box}._usual.pressed.emit()` });
    await until(async () => /Rope_1/.test((await its(ann)).look), "Forget default: a rope as usual", 5);
    // The Item tool
    const lamp = karg.items.find((i) => i.name === "Torch");
    game.items.push({ id: "worldtorch000001", name: lamp.name, type: lamp.type, system: lamp.system, flags: {}, documentName: "Item" });
    await gm.ask({ do: `m.dm.content.look_box.show_item({'ref': {'src': 'world', 'id': 'worldtorch000001'}})` });
    await until(() => gm.see("'Torch_Metal' in m.dm.content.look_box.look"), "the Item tool shows an item's usual look", 5);
    // Every move the list offers works on any model
    for (const act of ["turn", "dance", "sleep", "tremble"]) {
      await gm.ask({ do: `${box}._pick('${scroll}', '${act}')` });
      await until(async () => (await its(ann)).act === act && (await ann.see("m.view.item_moves._live.size()")) === 1, act, 5);
      await wait(400);
    }
    await ann.shot("looks");
    // The reach
    await stand(mike, [0, 0, -2]);
    await gm.ask({ do: "m.dm.send.call({'type': 'gameplay-set', 'set': {'reach': 1.0}})" });
    await until(() => mike.see("m.place_reach == 1.0"), "the GM makes the reach shorter", 5);
    const torch = karg.items.find((i) => i.name === "Torch"), from = errors.length;
    await mike.ask({ do: `m._send({'type': 'item-place', 'scene': 'hall', 'itemId': '${torch.id}', 'x': 3.0, 'y': 0.0, 'z': -2.0})` });
    await until(() => errors.slice(from).some((e) => /reach/.test(e)), "3 squares are too far now", 5);
    await gm.ask({ do: "m.dm.send.call({'type': 'gameplay-set', 'set': null})" });
    await until(() => mike.see("m.place_reach == 5.0"), "back to the usual", 5);
  }
  if (wanted) console.log("Pictures: " + wanted);
  console.log(problems() ? problems() + " problems" : "All good.");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
