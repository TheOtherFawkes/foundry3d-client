// Soft edges on their way from the GM's game through the rules bot to Foundry and to a player: all kinds,
// with a hole, a mask and objects; what a change, undo and a fresh load make of them. Needs no Foundry:
//   node tools/check_soft.js        (LOG=1: what they say)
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

const look = (t) => ({ t, s: 1, r: 0, c: "ffffff" });
const scene = { format: 1, textures: [look("planks"), look("plaster"), look("stone"), look("dirt")],
  rooms: [{ p: [[-9, -7], [-3, -7], [-3, -1], [-9, -1]], h: 2.5, f: 0, w: 1, r: 2 }, { p: [[2, -7], [8, -7], [8, -1], [2, -1]], h: 2.5, f: 2, w: 1 }],
  grounds: [{ p: [[-3, -3], [3, -3], [3, 3], [-3, 3]], f: 3, y: 0, u: 1 }], doors: [[-6, -1]],
  props: [["pillar", 0, 5, 0, 1, -1], ["barrel", 4, 5, 0.5, 1.5, -1], ["pillar", 6, 5, 0, 1, -1, 0, -1, 0, "Post", 1, 0, 0, 0, 0, 0, "", 1.5, 1, 0.4], ["barrel", 8, 5, 0, 1, -1, 0, -1, 0, "", -1, 0.1, 0.1, 0, 0, 0, "", 1, 0, 0, 0, 2]], spawn: [0, 2, 0] };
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

  // What each of them has: the areas, the mask, and what the objects carry.
  const sorted = (v) => (Array.isArray(v) ? v.map(sorted) : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, sorted(v[k])])) : v);
  const pick = (d) => JSON.stringify(sorted([d.soft || [], d.mask || null, d.props.map((o) => [o[0], ...[17, 18, 19, 20, 21, 23].map((i) => o[i] || 0)]), (d.pieces || []).map((p) => [p.a, p.b, p.s || 0, p.e || 0]).sort()]));
  const has = async (g) => pick(JSON.parse(await g.see("JSON.stringify(m.view.to_data())")));
  const kept = () => pick(JSON.parse(files.get("worlds/w/foundry3d-scenes/hall.json")));
  const same = async (text) => {
    await until(async () => (await gm.see("m.dm._all_stored() and not m.dm.has_unsaved()")), text + ": stored", 20);
    const want = await has(gm);
    check(kept() === want, text + ": Foundry has just what the GM has");
    if (kept() !== want) console.log("  GM      " + want + "\n  Foundry " + kept());
    await until(async () => (await has(mike)) === want, text + ": the player too", 10);
    if ((await has(mike)) !== want) console.log("  GM      " + want + "\n  player  " + (await has(mike)));
    return JSON.parse(want);
  };
  const step = async (code) => { await gm.ask({ do: code }); await gm.ask({ do: "m.dm._check_unsaved()" }); await wait(300); };
  const S = "m.dm.smoother.";
  const first = await same("Before");
  check(first[0].length === 0, "... with no soft edges");

  const drawn = "m.view.soft_fx.joins._recs.values().filter(func(r): return r.nodes.any(func(n): return is_instance_valid(n))).size()";
  await step(S + "_all(0.4)");
  let d = await same("Every edge softened");
  const kinds = new Set(d[0].map((z) => z.k || ""));
  check(["", "floor", "foot", "corner", "roof"].every((k) => kinds.has(k)), "... all five kinds are there: " + [...kinds].map((k) => k || "textures").join(", "));
  check(d[2].every((o) => o[4] === 0.4) && d[2][2].join() === "pillar,1.5,1,0.4,0.4,0,0" && d[2][3].join() === "barrel,1,0,0,0.4,2,0", "... the objects' own too, beside height, always visible, fog and how they stand on bumps");
  await until(async () => (await mike.see(drawn)) > 0 && (await mike.see(drawn)) === (await gm.see(drawn)), "... and the player sees as many of them as the GM", 20);

  await step(`m.view.ground.smooth([m.view.Regions.piece(PackedVector2Array([Vector2(-7, -5), Vector2(-5, -5), Vector2(-5, -3), Vector2(-7, -3)]))], 0.0, 0.0, ["", "foot"])`);
  d = await same("A hole in it");
  check(d[0].some((z) => z.h?.length), "... is a hole");

  await step(`m.view.gm_mask = {"m": 2, "t": ["planks", ""]}; m.view.gm_mask_loaded.emit(); ${S}rules("smooth", func(): ${S}_all(0.7))`);
  d = await same("With a mask");
  check(d[1]?.m === 2 && d[0].some((z) => z.mask?.m === 2 && z.mask.t.join() === "planks,"), "... which the areas keep");

  const second = "m.view.props.keys()[1]";
  await step(`m.dm._inspect_object_set(${second}, "ns", false)`);
  d = await same("An object without a shadow");
  check(d[2][1][6] === 1 && d[2][0][6] === 0, "... just that one");
  check(await mike.see(`m.view.props[${second}]["node"].find_children("*", "GeometryInstance3D", true, false).all(func(g): return g.cast_shadow == 0)`), "... and on the player's screen it casts none");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await wait(300);
  check((await same("... undone"))[2][1][6] === 0, "... it casts one again");
  await gm.ask({ do: "m.dm.undo_step(true)" });
  await wait(300);
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await wait(300);

  await gm.ask({ do: "m.dm.undo_step(false)" });
  await wait(300);
  await same("Undo");
  await gm.ask({ do: "m.dm.undo_step(true)" });
  await wait(300);
  const last = await same("Redo");
  check(patches >= 5, `all of it reached the player as changes (${patches}), not as whole scenes`);

  await mike.ask({ do: 'm._send({"type": "scene-again"})' });
  await wait(1500);
  await until(async () => (await mike.see("m.load_state == ''")) && (await has(mike)) === JSON.stringify(last), "loaded afresh from Foundry: the same", 30);
  await until(async () => (await mike.see(drawn)) === (await gm.see(drawn)), "... and drawn the same", 20);

  await step("m.view.gm_mask = {}; m.view.gm_mask_loaded.emit(); " + S + "_all(0.0)");
  d = await same("Every edge made sharp");
  check(d[0].length === 0 && d[2].every((o) => o[4] === 0), "... nothing is left of them");

  // What a scene file may hold that the game wouldn't write.
  const odd = bot.run(`cleanScene({ soft: [{ p: [[0, 0], [1, 0], [1, 1]], w: 1, k: "nonsense" }, { p: [[0, 0]], w: 1 }, { p: [[0, 0], [1, 0], [1, 1]], w: -1 }, null, { p: "x", w: 1 }], props: [["pillar", 0, 0, 0, 1, -1, 0, -1, 0, "", -1, 0, 0, 0, 0, 0, "", 1, 0, 0, "x"]] })`);
  check(odd.soft.length === 1 && !("k" in odd.soft[0]) && odd.props[0].length <= 9, "what makes no sense is left out");
  console.log(problems() ? `${problems()} PROBLEMS` : "ALL GOOD");
  process.exit(problems() ? 1 : 0);
})();
