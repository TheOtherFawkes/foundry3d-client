// Checks items lying in a scene: laid with a click on flat ground, on a hill and on an upper floor, picked,
// moved and removed by the GM in both modes, undone, and taken by a player with E. The whole rules bot and two
// real games around a small stand-in for Foundry; picking needs a screen:
//   xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_laid.js        (SHOTS=<folder>: with pictures; LOG=1: what they say)
process.env.SHOTS ||= require("fs").mkdtempSync(require("path").join(require("os").tmpdir(), "laid-"));
const { wait, check, until, newId, clone, List, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

if (!process.env.LOG) console.warn = console.error = () => {};
// A flat ground, a hill 3 high around (36, 36), and a house whose upper floor is at 3.
const heights = new Float32Array(32 * 32);
for (let z = 0; z < 32; z++) for (let x = 0; x < 32; x++) heights[z * 32 + x] = 3 * Math.min(1, Math.max(0, Math.min(x, z, 31 - x, 31 - z) - 1) / 5);
const box = (x, z, r, y) => ({ p: [[x - r, z - r], [x + r, z - r], [x + r, z + r], [x - r, z + r]], h: 2.5, y });
const hall = JSON.stringify({ format: 1, rooms: [box(0, 0, 8, 0), box(-30, 0, 5, 0), box(-30, 0, 5, 3)], terrain: { at: [20, 20], cell: 1, blocks: { "0,0": Buffer.from(heights.buffer).toString("base64") } }, spawn: [-6, 5, 0] });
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


(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error" && !/createDirectory|rules-bot\.log/.test(d.message)) errors.push(d.message); // (the stand-in has no folders and no playlists)
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };

  newWorld("morkborg");
  ChatMessage.getSpeaker = () => ({});
  ChatMessage.create = async (d) => d;
  globalThis.Item = Item;
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  globalThis.Folder = { create: async (d) => { const f = new Doc({ id: newId("folder"), ...d }); game.folders.push(f); return f; } };
  CONFIG.MB.itemEquipmentTypes = ["ammo", "armor", "misc", "weapon"];
  const gret = await Actor.create({ name: "Gret", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 8, max: 8 }, silver: 60 }, items: [] });
  await game.users.get("p1").update({ character: gret.id });
  const rope = await Item.create({ name: "Rope", type: "misc", system: { quantity: 1 } });
  const bot = startBot("", { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 60);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM comes", 60);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.load_state == '' and m.dm.loaded_scene == 'hall'"), "the GM is in", 60);
  if (problems()) process.exit(1);

  const spots = { "flat ground": [2, 0, 2], "a hill": [36, 3, 36], "an upper floor": [-30, 3, 0] };
  const at = async (p) => gm.see(`(func(): var q = m.dm.camera.unproject_position(Vector3(${p})); return [q.x, q.y]).call()`);
  const look = async (p) => { await gm.ask({ do: `m.dm.focus = Vector3(${p})\n\tm.dm.zoom = 9.0\n\tm.dm._update_camera()` }); await wait(500); };
  const mode = async (scene, tool) => { await gm.ask({ do: `m.dm._set_edit_mode(${scene})\n\tm.dm.${scene ? "_use_tool" : "_use_gm_tool"}('${tool}')` }); await wait(300); };
  const laid = () => gm.see("m.dm.content.loot");
  const count = (n) => () => laid().then((l) => l.length === n);
  const ropes = () => gret.items.reduce((n, i) => n + (i.name === "Rope" ? i.system.quantity || 1 : 0), 0);
  const lay = async (p) => {
    const n = (await laid()).length;
    await mode(false, "item");
    await gm.ask({ do: `m.dm.content._picks['items'] = {'src': 'world', 'id': '${rope.id}', 'name': 'Rope', 'type': 'misc'}` });
    await look(p);
    await gm.ask({ mouse: { at: [await at(p)] } });
    await until(count(n + 1), "laid", 5);
    return (await laid()).at(-1);
  };
  const take = async (p, text) => {
    const n = ropes();
    await mike.ask({ do: `m.token.position = Vector3(${p[0] + 0.8}, ${p[1]}, ${p[2]})` });
    await wait(1200);
    await mike.ask({ key: "E" });
    await until(() => ropes() === n + 1, text, 5);
  };
  for (const [name, p] of Object.entries(spots)) {
    const l = await lay(p);
    check(!!l && Math.hypot(l.x - p[0], l.z - p[2]) < 0.3 && Math.abs(l.y - p[1]) < 0.3, `${name}: it lies where the GM clicked: ` + JSON.stringify(l));
    await gm.shot("laid-" + name.replace(/ /g, "-"));
    await take(p, `${name}: a player takes it with E`);
  }

  // The GM: Select picks one, a drag moves it, Delete takes it away, Ctrl+Z brings it back, in both modes.
  const picked = () => gm.see("m.dm.laid.picked");
  const click = async (p) => { await gm.ask({ mouse: { at: [await at(p)] } }); await wait(200); };
  const near = async (p) => (await laid()).some((l) => Math.hypot(l.x - p[0], l.z - p[2]) < 0.35 && Math.abs(l.y - p[1]) < 0.35);
  const undo = (redo) => gm.ask({ key: redo ? "Y" : "Z", ctrl: true });
  for (const scene of process.env.QUICK ? [] : [false, true]) for (const [name, p] of Object.entries(spots)) {
    const where = `${scene ? "Scene" : "Play"} mode, ${name}: `;
    const l = await lay(p);
    await mode(scene, "select");
    await wait(600);
    const top = [l.x, l.y + 0.15, l.z];
    await click(top);
    if (process.env.LOG && !(await picked()).length) console.log("dbg", l, await at(top), await gm.see("[m.dm.focus, m.dm.view.levels_shown, m.dm.view.edit_level, m.dm.picker.pressed]"), await gm.see(`m.dm.view.props[m.dm.view.laid.values()[0]]['node'].visible`), await gm.see(`m.dm.picker.stack(Vector2(${await at(top)}), ${!scene})`));
    check((await picked()).join() === l.id, where + "a click picks it");
    await wait(400);
    await gm.shot("picked-" + (scene ? "scene-" : "play-") + name.replace(/ /g, "-"));
    const to = [p[0] - 2, p[1], p[2] - 1];
    await gm.ask({ mouse: { at: [await at(top), await at([to[0], to[1] + 0.15, to[2]])] } });
    await until(() => near(to), where + "a drag moves it", 5);
    await undo();
    await until(() => near(p), where + "undo puts it back", 5);
    await undo(true);
    await until(() => near(to), where + "redo", 5);
    await gm.ask({ key: "Delete" });
    await until(count(0), where + "Delete takes it away", 5);
    await until(() => mike.see("m.loot.is_empty()"), where + "for players too", 5);
    await undo();
    await until(() => near(to), where + "undo brings it back", 5);
    await take(to, where + "and a player takes it");
  }
  // One that was laid before the click found the floor: inside the hill, at height 0.
  const old = (look, x) => gm.ask({ do: `m._send({'type': 'loot-place', 'scene': 'hall', 'ref': {'src': 'world', 'id': '${rope.id}'}, 'name': 'Rope', 'count': 1, 'look': '${look}', 'x': ${x}, 'y': 0, 'z': 36})` });
  await old("chest", 34);
  await until(count(1), "an old one inside the hill", 5);
  await look([34, 3, 36]);
  await mode(true, "select");
  await click([34, 3.2, 36]);
  check((await picked()).length === 1, "an old one inside the hill lies on it now: the GM can pick it");
  if (process.env.LOG) { // every look from close by
    let x = 34.6;
    for (const l of ["crate", "barrel", "table", "rock", "coffin", "altar"]) await old(l, (x += 0.7));
    await until(count(7), "all looks", 5);
    await gm.ask({ do: "m.dm.focus = Vector3(36, 3, 36)\n\tm.dm.zoom = 3.5\n\tm.dm.cam_pitch = 0.6\n\tm.dm._update_camera()" });
    await wait(500);
    await gm.shot("looks");
    await gm.ask({ do: "m._send({'type': 'loot-remove', 'scene': 'hall', 'ids': m.dm.content.loot.slice(1).map(func(l): return l['id'])})" });
    await until(count(1), "one left", 5);
  }
  await take([34, 3, 36], "... and a player can take it");
  check(await mike.see("m.view.laid.is_empty()"), "nothing is left lying");
  check(!errors.length, "no errors: " + errors.join(" / "));
  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `LAID ITEMS: ${problems()} problem(s)` : "LAID ITEMS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
