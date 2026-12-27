// Checks items lying in a scene: laid with a click on flat ground, on a hill, in a pit and on an upper floor, picked,
// moved and removed by the GM in both modes, undone, and taken by a player with E. The whole rules bot and two
// real games around a small stand-in for Foundry; picking needs a screen:
//   xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_laid.js        (SHOTS=<folder>: with pictures; ONLY=creature: only a creature that picks one up; LOG=1: what they say)
process.env.SHOTS ||= require("fs").mkdtempSync(require("path").join(require("os").tmpdir(), "laid-"));
const { wait, check, until, newId, clone, List, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

if (!process.env.LOG) console.warn = console.error = () => {};
// A flat ground, a hill 3 high around (36, 36), a pit 2 deep around (36, 68), and a house whose upper floor is at 3.
const heights = new Float32Array(32 * 32);
for (let z = 0; z < 32; z++) for (let x = 0; x < 32; x++) heights[z * 32 + x] = 3 * Math.min(1, Math.max(0, Math.min(x, z, 31 - x, 31 - z) - 1) / 5);
const box = (x, z, r, y) => ({ p: [[x - r, z - r], [x + r, z - r], [x + r, z + r], [x - r, z + r]], h: 2.5, y });
const hall = JSON.stringify({ format: 1, props: [["candles", 5, -5, 0, 1, -1]], rooms: [box(0, 0, 8, 0), box(-30, 0, 5, 0), box(-30, 0, 5, 3)], terrain: { at: [20, 20], cell: 1, blocks: { "0,0": Buffer.from(heights.buffer).toString("base64"), "0,1": Buffer.from(heights.map((h) => h * -2 / 3).buffer).toString("base64") } }, spawn: [-6, 5, 0] });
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
    if (d.type === "error" && process.env.LOG) console.log("ERRMSG " + d.message);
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
  const bot = startBot(" await page.evaluate(Trade.install); await page.evaluate(Placing.install); await page.evaluate(Throwing.install);", { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } });
  Object.assign(globalThis.foundry.utils, utils);
  await wait(1500);
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 60);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM comes", 60);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.load_state == '' and m.dm.loaded_scene == 'hall'"), "the GM is in", 60);
  if (problems()) process.exit(1);

  const spots = { "flat ground": [2, 0, 2], "a hill": [36, 3, 36], "a pit": [36, -2, 68], "an upper floor": [-30, 3, 0] };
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
  const gob = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 5, max: 5 }, attack: "Knife d4", special: "" } });
  gob.effects = new Map(); // (as Foundry has them)
  gob.getRollData = () => gob.system;
  // A creature picks up what the GM laid, like anyone else: into its own items, not those of its kind.
  const creature = async () => {
    await mode(false, "select");
    const [tok] = await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: gob.id, width: 1, x: 5250, y: 4950, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + gob.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
    const own = new Actor({ id: gob.id, name: "Goblin", type: "creature", system: clone(gob.system), items: [] }); // (as in Foundry: this one's own copy)
    Object.assign(own, { effects: new Map(), getRollData: () => own.system });
    Object.defineProperty(tok, "actor", { get: () => own });
    const mine = () => tok.actor.items.map((i) => i.name);
    const kind = game.actors.get(gob.id).items.length, rope = await lay([3, 0, 1]);
    await gm.ask({ do: `m._send({"type": "possess", "tokenId": "${tok.id}"})` });
    await until(() => gm.see("m.possess_enemy and m.load_state == ''"), "the GM plays the creature", 20);
    const was = mine().length;
    await gm.ask({ do: `m._send({"type": "loot-take", "id": "${rope.id}", "y": 0.0})` });
    await until(() => mine().length === was + 1, "... it picks up what the GM laid: " + mine(), 6);
    check(game.actors.get(gob.id).items.length === kind, "... only this one has it, not its kind");
    await until(async () => !(await gm.see(`m.view.laid.has('${rope.id}')`)), "... and it is gone from the floor", 5);
    await until(() => gm.see("str(m.sheet.data).contains('Rope')"), "... its sheet shows it", 5);
  };
  if (process.env.ONLY) { await creature(); check(!errors.length, "no errors: " + errors.join(" / ")); process.exit(problems() ? 1 : 0); }
  for (const [name, p] of Object.entries(spots)) {
    const l = await lay(p);
    check(!!l && Math.hypot(l.x - p[0], l.z - p[2]) < 0.3 && Math.abs(l.y - p[1]) < 0.3, `${name}: it lies where the GM clicked: ` + JSON.stringify(l));
    await gm.shot("laid-" + name.replace(/ /g, "-"));
    await take(p, `${name}: a player takes it with E`);
  }

  // Two close together: the wheel says which one E takes.
  const side = [2.5, 0, 2.2], one = await lay(spots["flat ground"]), two = await lay(side);
  await mike.ask({ do: "m.token.position = Vector3(1.8, 0, 2)" });
  await wait(1200);
  check(/take Rope.*1 of 2/.test(await mike.see("m.hud.hint_label.text")), "two in reach: " + (await mike.see("m.hud.hint_label.text")));
  await mike.ask({ mouse: { at: [[640, 360]], button: "wheel" } });
  await wait(300);
  check(/2 of 2/.test(await mike.see("m.hud.hint_label.text")), "the wheel goes to the other");
  const meant = (await mike.see("m.in_reach.chosen")).replace("loot:", ""); // (the one looked at comes first)
  await mike.ask({ key: "E" });
  await until(async () => (await laid()).map((l) => l.id).join() === [one.id, two.id].filter((i) => i !== meant).join(), "E takes that one", 5);
  await mike.ask({ key: "E" });
  await until(count(0), "... then the one that is left", 5);
  await mike.ask({ do: "m.token.position = Vector3(-6, 0, 5)" }); // (out of the way of the GM's clicks)
  await wait(1200);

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
  // The build level is higher up than the ground one clicks; typed places are one step; the scene's own steps come in between.
  await gm.ask({ do: "m.dm.view.edit_level = 3.0" });
  const low = await lay(spots["flat ground"]);
  check(Math.hypot(low.x - 2, low.z - 2) < 0.1 && low.y === 0, "with a higher build level it still lies where the GM clicked: " + JSON.stringify(low));
  await gm.ask({ do: "m.dm.view.edit_level = 0.0" });
  await mode(true, "select");
  await wait(400);
  await click([low.x, 0.15, low.z]);
  check((await picked()).length === 1, "it is picked");
  const steps = Number(await gm.see("m.dm.undo_stack.size()"));
  for (const x of [2.5, 3, 3.5]) await gm.ask({ do: `m.dm.laid.move([['${low.id}', m.dm.laid._spot(Vector3(${x}, 0, 2), 0.0)]], true)` });
  await until(() => near([3.5, 0, 2]), "typed", 5);
  check(Number(await gm.see("m.dm.undo_stack.size()")) === steps + 1, "typing a place is one step");
  await undo();
  await until(() => near([2, 0, 2]), "undone at once", 5);
  await gm.ask({ do: "m.dm.view.base = {'t': 'sand', 's': 2.0, 'r': 0, 'c': 'ffffff'}" }); // a change without a step of its own
  await gm.ask({ key: "Delete" });
  await until(count(0), "taken away after a change of the scene", 5);
  await mode(false, "select");
  await undo();
  await until(() => near([2, 0, 2]), "Ctrl+Z in Play mode brings the item back, not the scene's change", 5);
  check(String(await gm.see("m.dm.view.base['t']")) === "sand", "... and the scene stays");
  // Place surface: saved for the kind, the picked one lies like that on both screens, also hung in the air and bigger.
  await click([2, 0.15, 2]);
  await wait(300);
  const kind = await gm.see("m.dm._picked_kind()[0]");
  await gm.ask({ do: "m.dm.open_place_surface(m.dm._picked_kind()[0], m.dm._picked_kind()[1])\n\tm.dm.place_surface.lay_on(m.dm.place_surface._sides.filter(func(s): return absf(s['n'].y) < 0.1)[0])\n\tm.dm.place_surface.get_ok_button().pressed.emit()\n\tm.dm.place_surface.hide()" });
  const stands = (g, v) => g.see(`(func(): var n = ${v}.props[${v}.laid['${low.id}']]['node'].transform; return [n.origin, n.basis.x, n.basis.y, n.basis.z].map(func(q): return "%.2f %.2f %.2f" % [q.x + 0.001, q.y + 0.001, q.z + 0.001])).call()`);
  const both = async () => JSON.stringify(await stands(gm, "m.dm.view")) === JSON.stringify(await stands(mike, "m.view"));
  const up = async () => Number(String((await stands(mike, "m.view"))[2]).split(" ")[1]);
  await until(async () => (await mike.see(`m.view.resting.list.has('${kind}')`)) && Math.abs(await up()) < 0.05, "Place surface: it lies on its side for the player", 8);
  check(await both(), "... exactly as for the GM");
  check((game.user.flags?.foundry3d?.resting || "").includes(kind), "... and Foundry keeps it");
  await gm.ask({ do: `m.dm.laid._place_at('${low.id}', Vector3(2, 1.5, 2))` });
  await until(async () => (await laid()).some((l) => l.id === low.id && l.h === 1.5 && l.r && l.y === 0), "hung in the air", 5);
  await wait(500);
  check(await both(), "... for both");
  await gm.ask({ do: `m.dm.laid._place_at('${low.id}', Vector3(2, 0, 2))` });
  await until(async () => (await laid()).some((l) => l.id === low.id && !l.h), "and down again", 5);
  await click([2, 0.15, 2]);
  await gm.ask({ do: "m.dm._on_edit_menu(5)" });
  await until(count(0), "Edit > Delete", 5);
  // One that was laid before the click found the floor: inside the hill, at height 0.
  const old = (look, x) => gm.ask({ do: `m._send({'type': 'loot-place', 'scene': 'hall', 'ref': {'src': 'world', 'id': '${rope.id}'}, 'name': 'Rope', 'count': 1, 'look': '${look}', 'x': ${x}, 'y': 0, 'z': 36})` });
  await old("chest", 34);
  await until(count(1), "an old one inside the hill", 5);
  await look([34, 3, 36]);
  await mode(true, "select");
  await click([34, 3.2, 36]);
  check((await picked()).length === 1, "an old one inside the hill lies on it now: the GM can pick it");
  // It can look like any object of the Library, in that one's own size; anything else becomes a chest.
  const barrel = "asset:bundled/clutter/fantasy-props-megakit/Barrel.gltf";
  await old(barrel, 40);
  await old("../secret", 42);
  await until(count(3), "laid with another look", 5);
  check(await gm.see("m.dm.content.loot.map(func(l): return l['look'])").then((l) => l[1] === barrel && l[2] === "chest"), "... it keeps an object's name, and nothing else");
  await until(() => gm.see(`m.view.props.values().any(func(o): return o['kind'] == '${barrel}' and o['size'] == 1.0 and o.has('laid'))`), "... the GM sees that object", 5);
  await gm.ask({ do: "m._send({'type': 'loot-remove', 'scene': 'hall', 'ids': m.dm.content.loot.slice(1).map(func(l): return l['id'])})" });
  await until(count(1), "... removed", 5);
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
  // What light an item gives in somebody's hand: in the Item tool, in Selection and in the editor.
  const lighted = (b) => gm.see(`(func(): var b = ${b}; return [b.is_visible_in_tree(), b._on.button_pressed, b._rows.visible, b._bright.value, b._dim.value, b._color.color.to_html(false)]).call()`).then(String);
  const tool = "m.dm.content.light_box", sel = "m.dm.laid.light_box";
  const lamp = await Item.create({ name: "Oil lamp", type: "misc", system: { quantity: 1 } });
  const pickItem = (i) => gm.ask({ do: `m.dm.content._picks['items'] = {'src': 'world', 'id': '${i.id}', 'name': '${i.name}', 'type': 'misc'}\n\tm.dm.content._show_picks()` });
  await mode(false, "item");
  await pickItem(lamp);
  await until(async () => (await lighted(tool)) === "true,true,true,3,6.75,ffd08a", "the Item tool shows the light of a lamp", 5);
  await gm.shot("light-tool");
  await pickItem(rope);
  await until(async () => (await lighted(tool)).startsWith("true,false,false"), "... a rope gives none", 5);
  await gm.ask({ do: `${tool}._on.button_pressed = true` });
  await gm.ask({ do: `${tool}._bright.value = 4.5` });
  await gm.ask({ do: `${tool}._dim.value = 9` });
  await until(() => mike.see("str(m.sheet.data).contains('light 4.5 m, dim 9 m')"), "the GM lets ropes shine: the player's own rope says so on the sheet", 5);
  await mike.ask({ key: "L" });
  const token = () => game.scenes.get("sync").tokens.find((t) => t.actorId === gret.id);
  await until(() => token().light?.bright === 3 && token().light?.dim === 6, "... and L takes it in the hand, lit", 5);
  await gm.ask({ do: `${tool}._bright.value = 12` });
  await until(() => token().light?.bright === 8 && token().light?.dim === 8, "... brighter, while it is held", 5);
  const glow = await lay([4, 0, 4]);
  await mode(false, "select");
  await wait(600);
  await click([glow.x, 0.15, glow.z]);
  await until(async () => (await lighted(sel)).startsWith("true,true,true,12,12"), "Selection of one that lies there shows it too", 5);
  await gm.shot("light-selection");
  await gm.ask({ do: "m.dm.laid.delete()" });
  await gm.ask({ do: `m.sheet.edit.open([{"userId": "p1"}], "${gret.items.find((i) => i.name === "Rope").id}")` });
  await until(async () => (await gm.see("m.sheet.edit.data.get('item', {}).get('fields', []).filter(func(f): return f['g'] == 'Light').map(func(f): return '%s %s %s' % [f['l'], f['k'], int(f['v']) if f['v'] is float else f['v']])")).join() === "Gives light bool true,Bright (m) number 12,Dim (m) number 12,Colour color ffa04a", "... and so does the editor", 5);
  await until(() => gm.see("m.sheet.find_children('*', 'ColorPickerButton', true, false).any(func(c): return c.is_visible_in_tree() and c.color.to_html(false) == 'ffa04a')"), "... with its colour", 5);
  await gm.shot("light-editor");
  await gm.ask({ do: "(func(): var c = m.sheet.find_children('*', 'ColorPickerButton', true, false).filter(func(c): return c.is_visible_in_tree())[0]; c.color = Color('00ff00'); c.popup_closed.emit()).call()" });
  await until(() => (token().light?.color?.css || token().light?.color) === "#00ff00", "changed there: green", 5);
  await gm.ask({ do: "m.sheet.edit.close()" });
  // An object of the scene that gives light.
  await mode(true, "select");
  await gm.ask({ do: "m.dm.builder.sel = [{'t': 'prop', 'i': m.dm.view.props.keys()[0]}]" });
  await wait(600);
  await gm.ask({ do: "for c in m.find_children('*', 'ScrollContainer', true, false): c.scroll_vertical = 330" });
  await wait(200);
  await gm.shot("light-object");
  const candles = () => gm.see("m.dm.view.light_of('candles')");
  await gm.ask({ do: "m.dm._inspect_object_set(m.dm.view.props.keys()[0], 'l0', 7.5)" });
  await gm.ask({ do: "m.dm._inspect_object_set(m.dm.view.props.keys()[0], 'l2', Color('00ff00'))" });
  const now = await candles();
  check(now[0] === 7.5 && now[1] >= 7.5 && now[2] === "00ff00", "... and changes it, for all candles: " + now);
  // Delete removes a picked creature too, in both modes, and nothing else.
  for (const scene of [false, true]) {
    const [tok] = await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: gob.id, width: 1, x: 5250, y: 4950, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, unknown: 1, type: "actor:" + gob.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
    const where = scene ? "Scene mode" : "Play mode";
    await until(() => gm.see(`m.enemies.has('${tok.id}')`), where + ": a creature", 8);
    await mode(scene, "select");
    await look([3, 0, 0]);
    await wait(500);
    await click([3, 0.5, 0]);
    check((await gm.see("m.dm.selection")).join() === tok.id, where + ": a click picks the creature");
    await gm.ask({ key: "Delete" });
    await until(() => !game.scenes.get("sync").tokens.get(tok.id), where + ": Delete removes it", 5);
  }
  if (!process.env.ONLY) await creature();
  check(!errors.length, "no errors: " + errors.join(" / "));
  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `LAID ITEMS: ${problems()} problem(s)` : "LAID ITEMS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
