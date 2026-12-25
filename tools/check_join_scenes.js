// A saved scene laid into the open one (client dm_join.gd, scene_join.gd, rules-bot/joins.js), with the
// whole rules bot and the real game. Needs no Foundry:
//   node tools/check_join_scenes.js        (LOG=1: what they say; SHOTS=<folder> under xvfb-run: pictures)
const path = require("path");
const { wait, check, until, Doc, Actor, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

const folders = new Set(["worlds/w/foundry3d-scenes"]);
class FilePicker {
  static async browse(_s, dir) {
    if (!folders.has(dir)) throw new Error("no such folder");
    return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, file) {
    const b = Buffer.from(await file.arrayBuffer());
    files.set(dir + "/" + file.name, b);
    if (file.name === "hall.json") files.set("hall.json", b); // the stand-in's shown scene lies there
    return { path: dir + "/" + file.name };
  }
}
Object.assign(globalThis, { foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } } });
globalThis.JournalEntry = class extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); game.journal.push(j); return j; } };

const put = (name, scene) => files.set(`worlds/w/foundry3d-scenes/${name}.json`, Buffer.from(JSON.stringify(scene)));
const day = { k: "day" };
put("hall", { format: 1, sky: day, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5, w: 0 }], textures: [{ t: "stone", s: 1, r: 0, c: "ffffff" }], doors: [[0, -7, 1, 0, "Gate"]],
  props: [["table", 0, 4, 0, 1, -1, 0, -1, 0, "Chest"]], spawn: [3, 2, 0] });
files.set("hall.json", files.get("worlds/w/foundry3d-scenes/hall.json"));
const blocks = { "0,0": Buffer.from(Float32Array.from({ length: 1024 }, (_, k) => (k % 32 > 24 && k / 32 > 24 ? 2 : 0)).buffer).toString("base64") };
put("mill", { format: 1, sky: day, textures: [{ t: "bricks", s: 1, r: 0, c: "ffffff" }, { t: "stone", s: 1, r: 0, c: "ffffff" }],
  rooms: [{ p: [[0, 0], [8, 0], [8, 6], [0, 6]], h: 3, w: 0, f: 1, g: 1, roof: 1 }, { p: [[8, 1], [12, 1], [12, 5], [8, 5]], h: 3, w: 0, g: 1 }],
  lines: [{ a: [4, 0], b: [4, 6], h: 3, w: 0, bump: [0, 1], g: 1, y: 0 }],
  doors: [[4, 3, 1, 0, "Gate"], [0, 3, 1, 1, "Back door"]], pieces: [{ a: [12, 1], b: [12, 5], t: "window", f: [-1, 1, -1, -1, -1, -1] }],
  props: [["chest", 2, 2, 0, 1, -1, 0, -1, 0, "Chest", -1, 0, 0, 0, 7, 0], ["barrel", 2, 2.5, 0, 0.4, -1, 0, -1, 0, "", -1, 0.6, 0, 0, 8, 7], ["tree", 16, 8, 0, 1, -1]],
  lights: [{ x: 2, z: 2, y: 0, b: 2, d: 4, c: "ffcc88", neg: 0, on: "Chest" }], sounds: [{ x: 6, z: 3, y: 0, s: "drip", r: 5, v: 0.5 }], effects: [[10, 3, "fire", 0]],
  stickers: [{ t: "moss", p: [6, 0, 3], n: [0, 1, 0], r: 0, w: 1, h: 1, name: "Rune" }], terrain: { at: [-4, -4], cell: 0.5, blocks } });

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  newWorld("other");
  const sync = game.scenes.get("sync");
  sync.deleteEmbeddedDocuments = async (_t, ids) => { for (const id of ids) sync.tokens.drop(sync.tokens.get(id)); };
  const mikeA = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: mikeA.id });
  const goblin = await Actor.create({ name: "Goblin", type: "monster", system: { hp: { value: 4, max: 4 } } });
  const place = (name, scene, x, z, more = {}) => sync.createEmbeddedDocuments("Token", [{ name, actorId: goblin.id, width: 1, height: 1, x: 5000 + x * 100 - 50, y: 5000 + z * 100 - 50, elevation: 0, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model: "skeleton-minion", scene, rot: 0, unknown: 1, ...more } } }]);
  await place("Goblin 1", "hall", -5, 0);
  Object.getPrototypeOf(sync.tokens[0]).toObject = function () { return JSON.parse(JSON.stringify({ ...this, _id: this.id })); };
  await place("Goblin 1", "mill", 6, 4, { behave: JSON.stringify({ move: "patrol", points: [[6, 4, 0], [6, 2, 0]] }) });
  const script = 'WHEN player ENTERS\nIF open "Gate"\n  SPAWN skeleton-minion AT 6 4\nEND\nMOVE "Goblin 1" TO 6 2  # to 1 1\nTELEPORT "Camp"\nSAY "Gate"';
  const logic = { triggers: [{ id: "t1", name: "Trap", cells: [[6, 3], [7, 3]], script }], checkpoints: [{ name: "Camp", x: 2, z: 4 }] };
  await JournalEntry.create({ name: "mill", flags: { foundry3d: { logicFor: "mill", logic: JSON.stringify(logic) } } });
  await JournalEntry.create({ name: "hall", flags: { foundry3d: { logicFor: "hall", logic: JSON.stringify({ triggers: [], checkpoints: [{ name: "camp", x: 1, z: 1 }] }) } } });
  const original = String(files.get("worlds/w/foundry3d-scenes/mill.json"));

  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "... and has the hall open", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in it", 30);

  const text = (g, part) => g.see(`JSON.stringify(m.view.to_data().get('${part}', []))`);
  const here = () => sync.tokens.filter((t) => t.flags.foundry3d.enemy && t.flags.foundry3d.scene === "hall");
  const spot = (t) => t && [(t.x + 50 - 5000) / 100, (t.y + 50 - 5000) / 100];
  const start = await gm.see("JSON.stringify(m.dm._snapshot())");

  await gm.ask({ do: "m.dm._on_file_menu(6)" });
  await until(() => gm.see("m.dm.join.dialog.visible and m.dm.join.list.item_count == 2"), "File > Add a saved scene... lists the scenes");
  await gm.ask({ do: "m.dm.join.list.select(1); m.dm.join.dialog.hide(); m.dm.join._chosen()" });
  await until(() => gm.see("m.dm.tool == 'join' and m.dm.join.holding()"), "The mill is in the hand");
  await gm.shot("1-in-hand");

  // Its left edge beside the hall's right one, a corner near a corner.
  await gm.ask({ do: "m.dm.join._look_around()" });
  const pivot = JSON.parse(await gm.see("JSON.stringify([m.dm.join.piece.pivot.x, m.dm.join.piece.pivot.y])"));
  const near = [9.3 + pivot[0], -6.6 + pivot[1]]; // its corner (0, 0) comes to (9.3, -6.6)
  await gm.ask({ do: `m.dm.join.at = m.dm.join._snap(Vector2(${near}))['at']` });
  check((await gm.see("m.dm.join.at.distance_to(m.dm.join.piece.pivot + Vector2(9, -7)) < 0.001")) === true, "Its corner snaps to the hall's corner");
  const edge = await gm.see(`str(m.dm.join._snap(Vector2(${9.3 + pivot[0]}, ${-3.4 + pivot[1]}))['at'] - m.dm.join.piece.pivot)`);
  check(/^\(9(\.0)?, -3(\.0)?\)$/.test(edge), "... and its edge to the hall's edge: " + edge);
  await gm.ask({ do: "m.dm.join.put_down()" });
  await until(() => gm.see("m.dm.join.step != null and not m.dm.join.busy"), "Put down", 40);
  await gm.ask({ do: "m.dm.focus = Vector3(8, 0, 0); m.dm.zoom = 34.0; m.dm._update_camera()" });
  await wait(1500);
  await gm.shot("2-put-down");
  let s = JSON.parse(await gm.see("JSON.stringify(m.dm._snapshot())"));
  check(s.scene.rooms.length === 3 && s.scene.lines.length >= 2, `Its rooms and walls are there, a wall is kept where the rooms touch (${s.scene.lines.length} straight walls)`);
  check(s.scene.doors.map((d) => d[4]).join() === "Gate,Gate 2,Back door", "Doors: " + s.scene.doors.map((d) => d[4]));
  check(s.scene.props.map((p) => p[9] || "").includes("Chest 2") && s.scene.lights[0].on === "Chest 2", "The light follows its own chest, now Chest 2");
  const kid = s.scene.props.find((p) => p[0] === "barrel"), box = s.scene.props.find((p) => p[9] === "Chest 2");
  check(kid && box && kid[15] === box[14] && kid[15] > 0, "What stood on the chest still does");
  check(s.logic.checkpoints.map((c) => c.name).join() === "camp,Camp 2", "Checkpoints: " + s.logic.checkpoints.map((c) => c.name));
  console.log(s.logic.triggers[0].script.replace(/^/gm, "         "));
  check(/open "Gate 2"/.test(s.logic.triggers[0].script) && /AT 15 -3/.test(s.logic.triggers[0].script) && /"Goblin 1 ?2?" TO|"Goblin 2" TO 15 -5  # to 1 1/.test(s.logic.triggers[0].script) && /TELEPORT "Camp 2"/.test(s.logic.triggers[0].script) && /SAY "Gate"/.test(s.logic.triggers[0].script), "Its script means its own things and places");
  check(!!s.scene.terrain, "Its hill came along");
  await until(() => here().length === 2, "Its creature is there", 20);
  let g2 = here()[1];
  if (g2) check(g2.name === "Goblin 2" && spot(g2).join() === "15,-3" && JSON.parse(g2.flags.foundry3d.behave).points[1].join() === "15,-5,0", `... ${g2.name} at ${spot(g2)}, its patrol too`);
  await until(async () => (await text(mike, "rooms")) === (await text(gm, "rooms")) && (await text(mike, "props")) === (await text(gm, "props")), "The player has all of it", 20);

  // Turned by an odd angle, somewhere else: still one step.
  const steps = await gm.see("m.dm.undo_stack.size()");
  await gm.ask({ do: "m.dm.join.turn_box.value = 33.0" });
  await until(() => gm.see("m.dm.join.step != null and not m.dm.join.busy and abs(m.dm.joins[0]['t'] - deg_to_rad(33.0)) < 0.001"), "Turned by 33 degrees", 30);
  await gm.ask({ do: "m.dm.join.x_box.value = 26.0" });
  await until(() => gm.see("m.dm.join.step != null and not m.dm.join.busy and m.dm.joins[0]['x'] == 26.0"), "... and moved", 30);
  check((await gm.see("m.dm.undo_stack.size()")) === steps, "... still one undo step");
  await wait(2500);
  s = JSON.parse(await gm.see("JSON.stringify(m.dm._snapshot())"));
  const [px, pz] = pivot, a = (33 * Math.PI) / 180, j = s.logic.joins[0];
  const to = (x, z) => [(x - px) * Math.cos(a) - (z - pz) * Math.sin(a) + j.x, (x - px) * Math.sin(a) + (z - pz) * Math.cos(a) + j.z];
  g2 = here().find((t) => t.name !== "Goblin 1");
  check(here().length === 2 && g2 && Math.hypot(spot(g2)[0] - to(6, 4)[0], spot(g2)[1] - to(6, 4)[1]) < 0.02, "Its creature went along (one only)");
  check(Math.hypot(s.scene.rooms[1].p[0][0] - to(0, 0)[0], s.scene.rooms[1].p[0][1] - to(0, 0)[1]) < 0.02 && s.scene.doors.length === 3 && s.scene.pieces.length === 1, "Its rooms, doors and window are where they belong");
  check((await gm.see("m.view.shapes.size()")) === 2, "Its two rooms are still one shape");
  await gm.ask({ do: "m.dm.focus = Vector3(20, 0, 0); m.dm._update_camera()" });
  await wait(800);
  await gm.shot("3-turned");

  const was = spot(g2) || [0];

  // As one piece with Select.
  await gm.ask({ do: "m.dm.join.done()" });
  check((await gm.see("m.dm.tool == 'select' and m.dm.builder.sel.size() >= 10")) === true, "Done: all of it is picked");
  await gm.ask({ do: "m.dm.builder.clear_selection(); m.dm.builder._add_sel({'t': 'room', 'i': 1}); m.dm.undo_mark('Move'); m.dm.builder._take_snapshot(); m.dm.builder._move_by(Vector2(3, 0), 0.0, Vector2.ZERO); m.dm.undo_commit()" });
  await until(() => gm.see("m.dm.joins[0]['x'] == 29.0"), "Picking one part and moving it moves all");
  await until(() => { const t = here().find((q) => q.name !== "Goblin 1"); return t && Math.abs(spot(t)[0] - was[0] - 3) < 0.02; }, "... its creature too", 15);
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await wait(1500);
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await until(() => gm.see("not m.dm.joins.size()"), "Undo takes all of it away");
  const now = await gm.see("JSON.stringify(m.dm._snapshot())");
  check(now === start, "... and the scene is what it was");
  if (now !== start) { const p = JSON.parse(start), q = JSON.parse(now); for (const k in { ...p.scene, ...q.scene }) if (JSON.stringify(p.scene[k]) !== JSON.stringify(q.scene[k])) console.log("  " + k, JSON.stringify(p.scene[k])?.slice(0, 300), JSON.stringify(q.scene[k])?.slice(0, 300)); console.log(JSON.stringify(p.logic), JSON.stringify(q.logic)); }
  await until(() => here().length === 1, "... its creature is gone", 15);
  await until(async () => (await mike.see("m.view.rooms.size()")) === 1, "... for the player too", 15);
  await gm.ask({ do: "m.dm.undo_step(true)" });
  await until(() => here().length === 2, "Redo brings it back", 15);

  // With the gizmo; what is said in its scripts, and what happened to its creatures.
  const mine = () => here().find((t) => t.flags.foundry3d.join);
  const goes = () => gm.see("m.dm.triggers[0]['script'].get_slice('AT ', 1).get_slice('\n', 0)");
  const b0 = spot(mine()), at0 = (await goes()).split(" ").map(Number);
  await gm.ask({ do: "m.dm.builder.clear_selection(); m.dm.builder._add_sel({'t': 'room', 'i': 1}); m.dm.builder._show_marks()" });
  await wait(300);
  await gm.ask({ do: "m.dm.gizmo._on_begin(2); m.dm.gizmo._items.map(func(it): it['node'].global_position += Vector3(4, 0, 0)); m.dm.gizmo._on_changed(2, Vector3.ZERO); m.dm.gizmo._on_end(2)" }); // TransformMode.TRANSLATE
  await until(() => Math.hypot(spot(mine())[0] - b0[0] - 4, spot(mine())[1] - b0[1]) < 0.03, "The gizmo takes its creature along", 15);
  const at1 = (await goes()).split(" ").map(Number);
  check(Math.hypot(at1[0] - at0[0] - 4, at1[1] - at0[1]) < 0.03, `... and the places in its scripts: ${at0} -> ${at1}`);
  await mine().update({ name: "Chief" });
  await gm.ask({ do: "m.dm.builder.clear_selection(); m.dm.builder.select_all()" });
  check(await gm.see("m.dm.builder.sel.any(func(r): return r['t'] == 'zone') and m.dm.builder.sel.any(func(r): return r['t'] == 'checkpoint')"), "Select all takes its trigger zones and checkpoints too");
  await gm.ask({ do: "m.dm.undo_mark('Group'); m.dm.builder.lock_selection(); m.dm.undo_commit()" });
  check((await gm.see("m.dm.joins[0]['g'].size() == 1 and m.dm.builder._picked_joins().size() == 1")) === true, "Grouped with other things it stays an added scene");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await wait(500);
  await gm.ask({ do: "m.dm.builder.clear_selection(); m.dm.builder._add_sel({'t': 'room', 'i': 1}); m.dm.undo_mark('Delete'); m.dm.builder.delete_selection(); m.dm.undo_commit()" });
  await until(() => here().length === 1, "Deleted", 15);
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await until(() => mine()?.name === "Chief" && Math.hypot(spot(mine())[0] - b0[0] - 4, spot(mine())[1] - b0[1]) < 0.03, "Undo brings its creature back as it was", 15);
  check(await gm.see("m.dm.redo_stack.size() == 1"), "... in one step");

  await gm.ask({ do: "m.dm.builder.clear_selection(); m.dm.builder._add_sel({'t': 'room', 'i': 1}); m.dm.undo_mark('Delete'); m.dm.builder.delete_selection(); m.dm.undo_commit()" });
  await until(async () => here().length === 1 && (await gm.see("m.view.rooms.size() == 1 and not m.dm.joins.size() and not m.dm.triggers.size()")), "Deleting it takes its creature and triggers along", 15);
  check(String(files.get("worlds/w/foundry3d-scenes/mill.json")) === original && sync.tokens.filter((t) => t.flags.foundry3d.scene === "mill").length === 1, "The saved mill is as it was");
  console.log(problems() ? `${problems()} PROBLEMS` : "ALL GOOD");
  process.exit(problems() ? 1 : 0);
})();
