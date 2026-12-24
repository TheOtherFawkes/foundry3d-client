// Whatever the GM saves of the scene that players are in reaches them by itself: live changes, Save as over it, an
// import, undo afterwards, another scene saved meanwhile. Needs no Foundry:
//   node tools/check_save.js        (LOG=1: what they say)
const fs = require("fs");
const path = require("path");
const { tmp, wait, check, until, Doc, Actor, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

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

const room = (...kinds) => ({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], doors: [[0, -7, 1, 0, "Gate"]], props: kinds.map((k, i) => [k, 2 * i - 4, 4, 0, 1, -1]), spawn: [3, 2, 0] });
const put = (name, scene) => files.set(`worlds/w/foundry3d-scenes/${name}.json`, Buffer.from(JSON.stringify(scene)));
put("hall", room("pillar"));
files.set("hall.json", files.get("worlds/w/foundry3d-scenes/hall.json"));
put("attic", room("barrel", "crate"));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  let shown = 0;
  const got = [];
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) { if (id === "p1") got.push(relay[shown].d.type); games[id]?.message(relay[shown].d); } }, 10);
  newWorld("other");
  for (const [id, name] of [["p1", "Mike"], ["p2", "Ann"]]) {
    const a = await Actor.create({ name, type: "hero", ownership: { default: 0, [id]: 3 }, system: { hp: { value: 5, max: 5 } } });
    await game.users.get(id).update({ character: a.id });
  }
  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const open = async (n) => { await gm.ask({ do: `m._open_scene('${n}')` }); await until(() => gm.see(`m.dm.loaded_scene == '${n}' and m.load_state == ''`), `... and has the scene ${n} open`, 30); };
  await open("hall");
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in it", 30);

  const has = async (g) => (await g.see("','.join(m.view.props.values().map(func(p): return p['kind']))"));
  const kinds = (t) => t.split(",").sort().join(",");
  const both = async (want, text) => {
    await until(async () => kinds(await has(mike)) === kinds(want), `${text}: the player has it`, 20);
    if (kinds(await has(mike)) !== kinds(want)) console.log("  wanted " + want + ", has " + (await has(mike)));
  };
  const step = async (code) => { await gm.ask({ do: "m.dm.undo_mark()" }); await gm.ask({ do: code }); await gm.ask({ do: "m.dm.undo_commit()" }); await wait(1500); };
  const show = async () => { await gm.ask({ do: "m.dm._on_show_to_players()" }); await wait(1500); await until(() => mike.see("m.load_state == ''"), "... shown to the players", 20); };
  const quiet = () => { const n = got.filter((t) => t === "load-scene").length; return () => got.filter((t) => t === "load-scene").length === n; };

  await show(); // (an old scene file: it is stored in today's form)
  let calm = quiet();
  await mike.ask({ do: "m.view.set_door_open(m.view.door_open.keys()[0] if not m.view.door_open.is_empty() else '0.00,-7.00,0.00', true)" });
  await step("m.dm.view.add_prop('table', 0, 0, 0, 1)");
  await both("pillar,table", "An object laid");
  await gm.ask({ key: "Escape" });
  await gm.ask({ do: "m.dm._on_save()" });
  await until(async () => /players here have it/.test(await gm.see("m.dm.status_label.text")), "File > Save says that the players have it");
  check(calm(), "... as a change, without a loading screen");

  await open("attic");
  calm = quiet();
  await step("m.dm.view.add_prop('chair', 0, 0, 0, 1)");
  await until(() => JSON.parse(files.get("worlds/w/foundry3d-scenes/attic.json")).props.length === 3, "Another scene changed: Foundry has it", 20);
  check(kinds(await has(mike)) === "pillar,table", "... and the player's own stays as it is");
  await gm.ask({ do: "m.dm._save_as_named('hall')" });
  await both("barrel,crate,chair", "Save as over the players' scene");
  check(calm() && (await mike.see("m.load_state == ''")), "... without a loading screen");
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.dm._all_stored()"), "... and the GM is in it now", 20);
  await step("m.dm.view.add_prop('altar', 2, 0, 0, 1)");
  await both("barrel,crate,chair,altar", "A change after that");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await both("barrel,crate,chair", "Undo");
  await gm.ask({ do: "m.dm.undo_step(true)" });
  await both("barrel,crate,chair,altar", "Redo");

  const hills = (g) => g.see("JSON.stringify(m.view.to_data().get('terrain', {}).get('blocks', {})).md5_text()");
  const flat = await hills(mike);
  for (const n of ["Terrain shaped", "... shaped further"]) {
    await gm.ask({ do: "m.dm.undo_mark()" });
    await gm.ask({ do: "m.view.terrain.cover(Rect2(-6, 10, 12, 8)); m.view.terrain.brush(Vector2(0, 14), 3.0, 1.5)" });
    await gm.ask({ do: "m.dm.undo_commit()" });
    await until(async () => (await hills(mike)) !== flat && (await hills(mike)) === (await hills(gm)), n + ": the player has the same ground", 15);
  }

  // Somebody comes in just while the GM changes things.
  const ann = await enter("p2", bot);
  for (const [k, x] of [["stool", -2], ["bench", -4], ["well", -6]]) await step(`m.dm.view.add_prop('${k}', ${x}, -3, 0, 1)`);
  await both("barrel,crate,chair,altar,stool,bench,well", "Three more in a row");
  await until(async () => kinds(await has(ann)) === kinds("barrel,crate,chair,altar,stool,bench,well"), "... whoever joined meanwhile too", 30);

  // A file in the import folder with the name of the scene that is open and shown.
  fs.mkdirSync(path.join(tmp, "bot", "import"), { recursive: true });
  fs.writeFileSync(path.join(tmp, "bot", "import", "hall.json"), JSON.stringify({ name: "hall", scene: room("statue", "coffin"), logic: {} }));
  await gm.ask({ do: 'm._send({"type": "scene-list"})' });
  await both("statue,coffin", "The scene imported anew");
  await until(async () => (await gm.see("m.load_state == ''")) && kinds(await has(gm)) === kinds("statue,coffin"), "... the GM has the new one open", 20);
  await step("m.dm.view.add_prop('rug', 0, 0, 0, 1)");
  await both("statue,coffin,rug", "... and goes on from there");

  // The same while a change of the old one is on its way.
  fs.writeFileSync(path.join(tmp, "bot", "import", "hall.json"), JSON.stringify({ name: "hall", scene: room("altar"), logic: {} }));
  await gm.ask({ do: `m._send({"type": "scene-list"}); m.view.add_prop('well', 0, 0, 0, 1); m.dm._check_unsaved(); m.dm._live_push()` });
  await wait(4000);
  await both("altar", "Imported while the GM changes the old one");
  await until(async () => (await gm.see("m.load_state == ''")) && kinds(await has(gm)) === "altar", "... the GM has the same", 20);
  await step("m.dm.view.add_prop('rug', 0, 0, 0, 1)");
  await both("altar,rug", "... and goes on from there");
  await until(() => JSON.parse(files.get("worlds/w/foundry3d-scenes/hall.json")).props.length === 2, "Foundry has the same", 20);
  console.log(problems() ? `${problems()} PROBLEMS` : "ALL GOOD");
  process.exit(problems() ? 1 : 0);
})();
