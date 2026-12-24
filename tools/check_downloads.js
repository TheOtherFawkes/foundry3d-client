// What a player's first visit to a generated town downloads: small WebP copies of the pictures, the size set in Settings;
// with an older rules bot the pictures as before. Two players' builds without the library. Needs no Foundry:
//   node tools/check_downloads.js        (SHOTS=<folder>: in a window, with pictures of both; LOG=1: what they say)
const path = require("path");
const { shots, wait, check, until, Doc, Actor, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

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

let got = []; // what was downloaded: [address, bytes]
server.prependListener("request", (req) => {
  const f = decodeURIComponent(req.url.split("?")[0].slice(1));
  if (req.method !== "HEAD" && files.has(f)) got.push([f, files.get(f).length]);
});
const mb = (list) => list.reduce((n, g) => n + g[1], 0) / 1e6;
const picture = (g) => /\.(png|jpe?g|webp)$/i.test(g[0]);
const report = (text) => console.log(`         ${text}: ${got.length} files, ${mb(got).toFixed(1)} MB (pictures ${mb(got.filter(picture)).toFixed(1)}, lists ${mb(got.filter((g) => /\.json$/.test(g[0]))).toFixed(1)}, models ${mb(got.filter((g) => /\.(gltf|glb|obj|mtl)$/.test(g[0]))).toFixed(1)})`);

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot, id !== "gm")).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  newWorld("other");
  for (const [id, name] of [["p1", "Mike"], ["p2", "Ann"]]) {
    const a = await Actor.create({ name, type: "hero", ownership: { default: 0, [id]: 3 }, system: { hp: { value: 5, max: 5 } } });
    await game.users.get(id).update({ character: a.id });
  }
  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const town = await gm.see(`JSON.stringify((func(): var o = m.dm.DmGenerator.Gen.clean({"kind": "town", "rooms": 12, "size": 7.0, "clutter": 0.6, "hills": 2.0, "roofs": true, "theme": "village", "style": "theme"}); o["seed"] = 4; return m.dm.DmGenerator.Gen.generate(o)["scene"]).call())`);
  files.set("worlds/w/foundry3d-scenes/town.json", Buffer.from(town));
  await gm.ask({ do: 'm._send({"type": "scene-show", "name": "town"})' });
  await until(() => relay.some((r) => r.d.type === "scene-shown"), "a town is shown", 30);

  const there = async (id, b, text) => {
    got = [];
    const t = Date.now();
    const g = await enter(id, b);
    await until(() => g.see("m.joined and m.load_state == '' and m.load_name == 'town'"), text, 400);
    await wait(3000);
    report(`${Math.round((Date.now() - t) / 1000)} s`);
    check(await g.see("m.assets._failed.keys().all(func(k): return k == 'assets-external/index.json')") /* (packs that may be kept out of builds) */, "... nothing is missing");
    if (problems()) console.log("         " + (await g.see("JSON.stringify([m.assets._errors, m.assets._failed.keys()])")).slice(0, 1500));
    if (!shots) return g;
    for (const [name, yaw] of [["a", 0], ["b", 1.6], ["c", 3.1], ["d", 4.7]]) {
      await g.ask({ do: `for o in m.others.values(): o["node"].visible = false\n\tm.hud.visible = false\n\tm.token.rotation.y = ${yaw}` });
      await wait(400);
      await g.shot(`${id}_${name}`);
    }
    return g;
  };
  // An older rules bot: it knows nothing of small copies.
  const older = { message: (o) => bot.message(o.type === "asset-need" ? { ...o, files: o.files.map((f) => f.replace(/^webp-.*/, "nothing")) } : o) };
  const ann = await there("p2", older, "A player with an older rules bot");
  const before = mb(got.filter(picture));
  const had = new Set(got.map((g) => g[0].replace('foundry3d-library/', '')));
  check(got.filter(picture).every((g) => !/webp/.test(g[0])), "... gets the pictures as they were");
  delete games.p2; // (she would fetch how Mike looks, the old way, among his)
  const mike = await there("p1", bot, "A player with today's");
  const after = mb(got.filter(picture));
  check(got.filter(picture).every((g) => /webp-1024\/.*\.webp$/.test(g[0])), "... gets small copies");
  for (const g of got.filter((g) => picture(g) && !/webp-/.test(g[0])).slice(0, 12)) console.log("         " + g);
  check(after < before / 4, `${after.toFixed(1)} MB of pictures in place of ${before.toFixed(1)}`);

  games.p2 = ann;
  got = [];
  ann.bot = bot;
  const again = async (g) => { await g.ask({ do: 'm._fetch_scene({"name": "town", "path": "worlds/w/foundry3d-scenes/town.json", "version": m.scene_version})' }); await wait(1500); await until(() => g.see("m.load_state == '' and m.assets.left() == 0 and m.assets._jobs.is_empty()"), "... the scene loads", 200); };
  await again(ann);
  check(!got.some((g) => had.has(g[0].replace(/^foundry3d-library\/(webp-\d+\/)?/, "").replace(/\.webp$/, ""))), "The pictures an older version downloaded are used as they are");

  got = [];
  await mike.ask({ do: 'm.settings.set_value("download", 2)' });
  await again(mike);
  report("Large");
  check(got.some((g) => /webp-2048/.test(g[0])) && !got.some((g) => /webp-1024/.test(g[0])), "Downloads set to Large: they come anew, bigger");
  got = [];
  await mike.ask({ do: 'm.settings.set_value("download", 0)' });
  await again(mike);
  check(!got.some(picture), "Set to Small: what is here is good enough");
  await wait(1500);
  check(await mike.see("FileAccess.file_exists(m.assets._sides_file())"), "... and the game remembers what it has");
  console.log(problems() ? `${problems()} PROBLEMS` : "ALL GOOD");
  process.exit(problems() ? 1 : 0);
})();
