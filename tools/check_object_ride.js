// Checks objects of the scene that the GM makes vehicles in Scene mode (client/dm_object_ride.gd), and Undo. The
// whole rules bot and two real games around a stand-in for Foundry (stand_in.js):
//   xvfb-run -a -s "-screen 0 1920x1200x24" node tools/check_object_ride.js     (SHOTS=<folder>: pictures)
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
  game.folders = game.folders || [];
  globalThis.Folder = { create: async (d) => { const f = { id: newId("folder"), ...d }; game.folders.push(f); return f; } };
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
  const token = (name) => sync.tokens.find((t) => t.name === name);
  await until(() => ann.see("m.joined and m.load_state == ''"), "Ann is in", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  errors.length = 0;

  // ---------- An object of the scene becomes a vehicle ----------
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  const boxOf = (node) => gm.see(`(func(b): return [b.position.x, b.position.y, b.position.z, b.size.x, b.size.y, b.size.z]).call(${node}.find_children("*", "MeshInstance3D", true, false).filter(func(q): return q.is_visible_in_tree()).map(func(q): return q.global_transform * q.get_aabb()).reduce(func(a, c): return a.merge(c)))`);
  await gm.ask({ do: `m.dm.undo_mark("t"); m.set_meta("pid", m.view.add_prop("bench", 8.3, -5.4, 0.7, 1.5)); m.view.paint_prop(m.get_meta("pid"), {"t": "bricks", "s": 1.0, "r": 0, "c": "ff8080"}); m.view.props[m.get_meta("pid")]["name"] = "Raft"; m.dm.undo_commit(); m.dm.builder.sel = [{"t": "prop", "i": m.get_meta("pid")}]` });
  await wait(500);
  const asObject = await boxOf('m.view.props[m.get_meta("pid")]["node"]');
  check(await gm.see("m.dm.object_ride.is_visible_in_tree()"), "an object picked in Scene mode: Selection has Vehicle or mount");
  await gm.shot("8 object"); 
  await gm.ask({ do: "m.dm.object_ride.tick.button_pressed = true" });
  await until(() => token("Raft"), "it becomes a creature of that name " + errors, 10);
  if (!token("Raft")) { console.log(errors, await gm.see("m.dm.status_label.text if \"status_label\" in m.dm else 0")); process.exit(1); }
  const raft = token("Raft").id;
  await until(() => gm.see(`m.dm.selection == ["${raft}"] and not m.view.props.has(m.get_meta("pid"))`), "... picked in its place, the object is gone", 10);
  await wait(1500);
  const asCreature = await boxOf(`m.enemies["${raft}"]["node"].pivot`);
  if (errors.length) console.log(errors);
  check(asObject.every((v, i) => Math.abs(v - asCreature[i]) < 0.08), "... it stands and looks the same: " + [asObject, asCreature].map((b) => b.map((v) => v.toFixed(2))).join(" / "));
  check(await gm.see(`m.dm.creature_box.find_children("*", "SpinBox", true, false).filter(func(s): return s.is_visible_in_tree() and s.tooltip_text.begins_with("How many can be on it")).size() == 1`), "... with its seats, in Scene mode");
  await gm.shot("9 vehicle"); 
  await until(() => ann.see(`m.enemies.has("${raft}") and m.riding.info(m.enemies["${raft}"]).get("r") == 1`), "the player sees one she can ride");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await until(async () => !token("Raft") && (await gm.see(`m.view.prop_by_name("Raft") >= 0`)), "Undo: an object again", 10);
  await gm.ask({ do: "m.dm.undo_step(false); m.dm._set_edit_mode(false)" });
  await wait(1500);

  check(!errors.length, "no errors " + errors.splice(0).join(" "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `OBJECT RIDE: ${problems()} problem(s)` : "OBJECT RIDE: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
