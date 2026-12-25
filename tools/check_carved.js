// A cave carved out of rock (client carved.gd) on its way from the GM's game through the rules bot to
// Foundry and to a player: digging, changes, undo, a fresh load, walking and sight there. Needs no Foundry:
//   node tools/check_carved.js        (LOG=1: what they say)
const path = require("path");
const { wait, check, until, clone, Doc, Actor, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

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

const scene = { format: 1, spawn: [0, 0, 0] };
files.set("hall.json", Buffer.from(JSON.stringify(scene)));
files.set("worlds/w/foundry3d-scenes/hall.json", files.get("hall.json"));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  let shown = 0, patches = 0;
  setInterval(() => { for (; shown < relay.length; shown++) { if (relay[shown].d.type === "scene-patch") patches++; for (const id of relay[shown].to) games[id]?.message(relay[shown].d); } }, 10);
  newWorld("other");
  const a = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: a.id });
  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "... and has the scene open", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in it", 30);

  const sorted = (v) => (Array.isArray(v) ? v.map(sorted) : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, sorted(v[k])])) : v);
  const pick = (d) => JSON.stringify(sorted(d.rock ? { ...d.rock, w: d.textures[d.rock.w]?.t, f: d.textures[d.rock.f]?.t } : null));
  const has = async (g) => pick(JSON.parse(await g.see("JSON.stringify(m.view.to_data())")));
  const kept = () => pick(JSON.parse(files.get("worlds/w/foundry3d-scenes/hall.json")));
  const same = async (text) => {
    await until(async () => (await gm.see("m.dm._all_stored() and not m.dm.has_unsaved()")), text + ": stored", 20);
    const want = await has(gm);
    check(kept() === want, text + ": Foundry has just what the GM has");
    await until(async () => (await has(mike)) === want, text + ": the player too", 10);
    return JSON.parse(want);
  };
  const step = async (code) => { await gm.ask({ do: `m.dm.undo_mark("Dig")` }); await gm.ask({ do: code }); await gm.ask({ do: "m.dm.undo_commit()" }); await gm.ask({ do: "m.dm._check_unsaved()" }); await wait(300); };
  const R = "m.view.rock.";

  await step(`${R}set_looks({"t": "rock", "s": 1.0, "r": 0, "c": "ffffff"}, {"t": "dirt", "s": 1.0, "r": 0, "c": "ffffff"}); ${R}dig(Vector3(0, 0, 0), 4.0, 2.5, 0.3); ${R}dig(Vector3(5, 0, 0), 2.0, 2.0, 0.3); ${R}add_open(Vector3(-4, 1, 0), 2.0)`);
  let d = await same("A cave");
  check(d && d.w === "rock" && d.f === "dirt" && d.open.length === 1, "... with its textures and its opening");
  await until(async () => (await mike.see(R + "work()")) && (await mike.see(R + "_nodes.size()")) > 0, "... and the player's game draws it", 10);
  check(await mike.see("m.view.blocks_line(Vector3(0, 0.2, 0), Vector3(0, 0.2, 12)) and not m.view.blocks_line(Vector3(0, 0.2, 0), Vector3(5, 0.2, 0))"), "... sees along it, and not through rock");
  check(await mike.see("m.view.slide_move(Vector3(0, 0.2, 0), Vector3(0, 0, 12), 0.25).z < 5 and m.view.ground_at(Vector2(0, 0), 0.0) > 0.05"), "... stands on its floor and stops at its walls");
  const before = patches;
  await step(`${R}dig(Vector3(8, 0, 0), 2.0, 2.0, 0.3)`);
  await same("Dug further");
  const sent = relay.filter((r) => r.d.type === "scene-patch").pop();
  check(patches > before && JSON.stringify(sent.d).length < 60000, "... sent as a change");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await wait(300);
  await same("Undo");
  await gm.ask({ do: "m.dm.undo_step(true)" });
  await wait(300);
  const last = JSON.stringify(await same("Redo"));
  await mike.ask({ do: 'm._send({"type": "scene-again"})' });
  await wait(1500);
  await until(async () => (await mike.see("m.load_state == ''")) && (await has(mike)) === last, "loaded afresh from Foundry: the same", 30);
  await step(`${R}fill(Vector3(4, 0, 0), 20.0, 8.0, 0.0)`);
  check((await same("All filled up")) === null, "... nothing of it is left");

  const good = JSON.parse(last).blocks, k = Object.keys(good)[0];
  const odd = bot.run(`cleanScene({ rock: { blocks: { "0,0,0": "rubbish", "a": ${JSON.stringify(good[k])}, "1,0,1": ${JSON.stringify(good[k])}, "2,0,0": 5 }, w: 7, open: [[0, 0], [1, 2, 3, 1], "x"] } })`);
  check(odd.rock && Object.keys(odd.rock.blocks).join() === "1,0,1" && odd.rock.open.length === 1 && odd.rock.w === -1, "what makes no sense is left out");
  console.log(problems() ? `${problems()} PROBLEMS` : "ALL GOOD");
  process.exit(problems() ? 1 : 0);
})();
