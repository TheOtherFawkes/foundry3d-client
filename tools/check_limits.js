// Checks that long lists and unusual file names come through whole: 4000 items in Foundry's search,
// a texture and a sound with letters outside English in their names,
// and a player's game when the GM has no packs of their own. Needs no Foundry:
//   node tools/check_limits.js        (LOG=1: what it says)
const path = require("path");
const { wait, check, until, Doc, Actor, List, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

const folders = new Set(["worlds/w/foundry3d-scenes", "foundry3d-textures"]);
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
if (!process.env.LOG) console.warn = console.error = () => {};

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  process.env.FOUNDRY3D_URL = "http://127.0.0.1:" + server.address().port; // the bot asks it whether there is a character list
  const games = {};
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot, id !== "gm")).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  newWorld("other");
  const a = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: a.id });
  game.items = new List(...Array.from({ length: 4000 }, (_, i) => new Doc({ id: "it" + i, name: "A thing with quite a long name " + i, type: "misc" })));
  game.packs = [{ documentName: "Item", collection: "w.bad", metadata: { label: "Broken pack" }, getIndex: async () => { throw new Error("no"); } }];
  const wall = "file:Wände (alt), 2.png", drip = "sounds/Tröpfeln, leise (2).ogg";
  files.set("foundry3d-textures/" + wall.slice(5), Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==", "base64"));
  files.set(drip, Buffer.from("OggS"));
  files.set("worlds/w/foundry3d-scenes/hall.json", Buffer.from(JSON.stringify({ format: 1, textures: [{ t: wall, s: 1 }], rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5, f: 0 }], sounds: [{ x: 0, z: 0, y: 0, s: drip, r: 5, v: 1, on: 1 }], spawn: [3, 2, 0] })));

  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  await gm.ask({ do: 'm.dm.content.kind = "items"\n\tm._send({"type": "content-list", "kind": "items", "query": "", "source": "all"})' });
  await until(() => gm.see("m.dm.content._found.size() == 4000"), "all 4000 items are found");
  check((await gm.see("m.dm.content._status.text")).includes("Broken pack"), "a compendium that can't be read is named");
  await gm.ask({ do: 'm._send({"type": "texture-list"})' });
  await until(() => relay.some((r) => r.d.type === "texture-list" && JSON.stringify(r.d).includes("Wände (alt), 2.png")), "the texture is in the list");

  await gm.ask({ do: 'm._send({"type": "scene-show", "name": "hall"})' });
  await until(() => relay.some((r) => r.d.type === "scene-shown"), "the scene is shown", 30);
  const p1 = await enter("p1", bot);
  await until(() => p1.see("m.joined and m.load_state == '' and m.load_name == 'hall'"), "a player is in it", 200);
  await wait(2000);
  const got = JSON.parse(await p1.see('JSON.stringify([m.view.to_data()])'));
  check(JSON.stringify(got).includes("Wände (alt), 2.png") && JSON.stringify(got).includes("Tröpfeln, leise (2).ogg"), "the texture and the sound reach the player");
  check(await p1.see("m.assets._errors.is_empty()"), "no failed download without the GM's own packs " + (await p1.see("JSON.stringify(m.assets._errors)")));

  // More than Foundry's server lets through at once: in pieces, and whole again in the game.
  const before = relay.length, long = "Wörter 😀 ".repeat(200000);
  await bot.run(`send({ to: "all", type: "trigger-say", scene: "hall", text: ${JSON.stringify("many")}, more: ${JSON.stringify(long)} })`);
  await until(() => p1.see(`m.find_children('*', 'Label', true, false).any(func(l): return l.text == "many")`), "a very long message arrives");
  check(relay.slice(before).every((r) => JSON.stringify(r.d).length < 1000000) && relay.slice(before).filter((r) => r.d.type === "part").length > 3, "... in pieces under a megabyte");
  const macro = (n) => JSON.stringify([...Array.from({ length: n }, (_, i) => `ROLL a${i} 99d6`), 'SAY "ok"'].join("\n"));
  const dice = (n) => bot.run(`Mac.runMacro(Mac.parseMacro(${macro(n)}).prog, {}, async (c) => Array(c).fill(1)).then(() => "ok", (e) => e.message)`);
  check((await dice(202)) === "ok" && /Too many dice/.test(await dice(203)), "a macro with more dice than Foundry's chat holds says so");

  if (problems()) console.log(await gm.see("m.dm.status_label.text"), relay.filter((r) => r.d.type === "error").map((r) => r.d.message).slice(0, 5));
  for (const g of Object.values(games)) g.quit();
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM " + e.stack); process.exit(1); });
