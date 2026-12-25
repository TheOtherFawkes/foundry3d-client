// A campaign folder (LLM.md, "Campaigns") through the whole rules bot: imported, imported again, and every
// scene walked by a player from its spawn to the end, with its puzzles solved on the way:
//   node tools/check_campaign.js        (LOG=1: what they say; SHOTS=<folder> under xvfb-run: pictures; ONLY=<scene>)
const fs = require("fs");
const path = require("path");
const { tmp, root, shots, wait, check, until, Doc, Actor, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

const NAME = "nine-nights-unburied", from = path.join(root, "campaigns", NAME);
// Where a player goes: [x, z], then "use" = E there; a text = what has to show up afterwards.
const WALKS = {
  "corpse-house": [[7.7, 3.2], [-2, 2.7], [12.2, 2], ["Touch Saint Vael, who reaps", /too early/], ["Touch Saint Orla, who weeps", /warm/], ["Touch Saint Hob, who sleeps", /sinks/],
    ["Touch Saint Vael, who reaps", /swings open/], [17, 8], [25.6, 9]],
  "gallows-road": [[0, -30], [0, -60], [0, -72], ["Lay a coin in the bowl", /thousand owners/], ["Break the bread", /stone/], ["Write your name in the book", /gate opens/], [0, -118]],
  "drowned-camp": [[-3, 1.5], ["Look into Tomas's pack", /toe tag/], ["Look into Wenna's pack", /turnips/], ["Sleep by the fire", /mere stands up/], [-13, -35.5]],
  tollen: [[0, 3.5], [-4.9, 8], [15.3, 0.4], [20, 0], ["Read the small stone", /key lies/], [20, 0.2], ["Climb down the hole", /swallowed/]],
  "the-quiet-mouth": [[14.5, 1.9], [16, 11], [27, 0], ["Pull the bell rope", /splits/, 0], ["Pull the bell rope", /cracks/, 1], ["Pull the bell rope", /gives her up/, 2], ["Ring Mother Hush", /let go/]],
};

const folders = new Set(["worlds/w/foundry3d-scenes"]);
class FilePicker {
  static async browse(_s, dir) {
    if (!folders.has(dir)) throw new Error("no such folder");
    return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, file) { files.set(dir + "/" + file.name, Buffer.from(await file.arrayBuffer())); return { path: dir + "/" + file.name }; }
}
const pageOf = class extends Doc { testUserPermission() { return false; } };
Object.assign(globalThis, {
  foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } },
  Folder: class { static async create(d) { const f = new Doc({ id: newId("folder"), ...d }); game.folders.push(f); return f; } },
  Item: class extends Doc { static TYPES = ["misc", "weapon", "armor"]; static async create(d) { const i = new Item({ id: newId("item"), ...d }); i.documentName = "Item"; i.toObject = () => JSON.parse(JSON.stringify({ ...i, _id: i.id })); game.items.push(i); return i; } },
  JournalEntry: class extends Doc {
    pages = [];
    testUserPermission(u) { return (this.ownership?.[u.id] ?? 0) >= 2; }
    async createEmbeddedDocuments(_t, l) { for (const p of l) this.pages.push(new pageOf({ id: newId("page"), ...p })); return this.pages; }
    static async create(d) { const j = new JournalEntry({ id: newId("journal"), ownership: { default: 0 }, ...d }); game.journal.push(j); return j; }
  },
});

// Foundry's ids have 16 letters and digits.
const make = Actor.create;
let made = 0;
Actor.create = (d) => make.call(Actor, { id: "Actor" + String(++made).padStart(11, "0"), ...d });

const importDir = path.join(tmp, "bot", "import");
function bring() {
  fs.mkdirSync(path.join(importDir, NAME), { recursive: true });
  for (const f of fs.readdirSync(from).filter((n) => n.endsWith(".json"))) fs.copyFileSync(path.join(from, f), path.join(importDir, NAME, f));
}

if (!process.env.LOG) console.warn = console.error = console.info = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [], said = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error") errors.push(d.message);
    if (d.type === "trigger-say") said.push(d.text);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("morkborg");
  const sync = game.scenes.get("sync");
  sync.deleteEmbeddedDocuments = async (_t, ids) => { for (const id of ids) sync.tokens.drop(sync.tokens.get(id)); };
  const mike = await Actor.create({ name: "Mike", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 50, max: 50 } } });
  await game.users.get("p1").update({ character: mike.id });

  // ---------- Import ----------
  bring();
  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  bot.message({ from: "gm", to: "bot", type: "scene-list" }, "gm");
  await until(() => fs.existsSync(path.join(importDir, "done", NAME)) || fs.existsSync(path.join(importDir, "failed", NAME)), "the folder is read", 60);
  const wrong = path.join(importDir, "failed", NAME + ".error.txt");
  check(!fs.existsSync(wrong), "nothing went wrong" + (fs.existsSync(wrong) ? ": " + fs.readFileSync(wrong, "utf8") : ""));
  const want = Object.keys(WALKS).map((n) => JSON.parse(fs.readFileSync(path.join(from, n + ".json"), "utf8")));
  const mark = (all) => all.filter((d) => d.flags?.foundry3d?.importKey).length;
  const counts = () => [mark(game.actors), mark(game.items), mark(game.journal), sync.tokens.filter((t) => t.flags.foundry3d?.enemy).length].join();
  const first = counts();
  check(sync.tokens.filter((t) => t.flags.foundry3d?.enemy).length === want.reduce((n, s) => n + s.creatures.length, 0), `everybody stands there (actors, items, papers, creatures: ${first})`);
  for (const s of want) {
    const j = game.journal.find((e) => e.flags?.foundry3d?.logicFor === s.name);
    check(files.has(`worlds/w/foundry3d-scenes/${s.name}.json`) && JSON.parse(j.flags.foundry3d.logic).triggers.length === s.logic.triggers.length, s.name + " is saved with its triggers");
    const { errors: bad } = require(path.join(root, "rules-bot/triggers.js")).cleanLogic(s.logic);
    check(!bad.length, "... which all can be read" + (bad.length ? ": " + bad.join("; ") : ""));
    const names = sync.tokens.filter((t) => t.flags.foundry3d?.scene === s.name).map((t) => t.name);
    const asked = s.logic.triggers.flatMap((t) => [...t.script.matchAll(/^\s*(?:ACT|MOVE|TURNS START WITH) "([^"]+)"/gm)].map((m) => m[1])).filter((n) => !(s.scene.props || []).some((p) => p[9] === n));
    for (const n of new Set(asked)) check(names.some((x) => x === n || x.replace(/ \d+$/, "") === n), `... its scripts find "${n}"`);
  }
  check(game.journal.filter((j) => j.flags?.foundry3d?.importKey).every((j) => j.ownership.default === 0 && j.pages.length), "all papers are hidden from players");
  const hedda = sync.tokens.find((t) => t.name === "Hedda Grole");
  check(hedda && hedda.displayName === 30 && game.actors.get(hedda.actorId).prototypeToken.disposition === 1 && /Peasant/.test(hedda.flags.foundry3d.look), "Hedda is known, friendly and dressed");
  await sync.deleteEmbeddedDocuments("Token", [hedda.id]);
  bring();
  // The first time it can't be moved away (open in another program): not read again. Two GMs ask at once: read once.
  const rename = fs.renameSync, kept = files.get("worlds/w/foundry3d-scenes/tollen.json");
  fs.renameSync = () => { throw new Error("EBUSY"); };
  let uploads = 0;
  const set = files.set.bind(files);
  files.set = (k, v) => { if (k.endsWith("/tollen.json")) uploads++; return set(k, v); };
  const from0 = relay.length;
  for (let i = 0; i < 2; i++) bot.message({ from: "gm", to: "bot", type: "scene-list" }, "gm");
  const stuck = () => relay.slice(from0).filter(({ d }) => d.type === "away-notice" && d.text.includes("can't be moved")).length;
  await until(() => fs.existsSync(path.join(importDir, "already-imported.txt")), "a folder that can't be moved is remembered", 60);
  await wait(1500);
  check(stuck() === 1 && uploads === 1, `... read once, and told once: ${uploads}, ${stuck()}`);
  check(kept !== files.get("worlds/w/foundry3d-scenes/tollen.json"), "(it was read)");
  files.set("worlds/w/foundry3d-scenes/tollen.json", kept);
  bot.message({ from: "gm", to: "bot", type: "scene-list" }, "gm");
  await wait(3000);
  check(files.get("worlds/w/foundry3d-scenes/tollen.json") === kept, "... what the GM changed since stays");
  fs.renameSync = rename;
  files.set = set;
  bot.message({ from: "gm", to: "bot", type: "scene-list" }, "gm");
  await until(() => fs.existsSync(path.join(importDir, "done", NAME + " (2)")), "the same folder again", 60);
  const less = first.split(",").map(Number); less[3]--;
  check(counts() === less.join(), "... adds nothing, and nobody the GM removed comes back");

  // ---------- Every scene, from its spawn to the end ----------
  let g = null;
  const ground = (x, z, y) => g.see(`m.view.ground_at(Vector2(${x}, ${z}), ${y})`);
  for (const s of want) {
    if (process.env.ONLY && process.env.ONLY !== s.name) continue;
    said.length = 0;
    bot.message({ from: "gm", to: "bot", type: "scene-show", name: s.name }, "gm");
    if (!g) g = await enter("p1", bot);
    await until(() => g.see(`m.joined and m.load_state == '' and m.last_scene.size() and m.last_scene[0] == '${s.name}'`), "-- " + s.name + ": the player is there", 120);
    await wait(1500);
    const at = await g.see("[m.token.position.x, m.token.position.y, m.token.position.z]");
    check(Math.hypot(at[0] - s.scene.spawn[0], at[2] - s.scene.spawn[1]) < 1.6, "... at the spawn point: " + at.map((v) => v.toFixed(1)));
    const here = s.creatures.length - (s.name === "corpse-house" ? 1 : 0);
    await until(async () => (await g.see("m.enemies.size()")) === here, "... and sees everybody");
    let [x, y, z] = at;
    const plan = async () => {
      await g.ask({ do: `m.set_meta("pf_ok", false); (func(): m.set_meta("pf_ok", await m.get_meta("pf").ready(m.get_tree()))).call()` });
      for (let i = 0; i < 600 && !(await g.see(`m.get_meta("pf_ok")`)); i++) await wait(100);
    };
    await g.ask({ do: `m.set_meta("pf", load("res://pathfind.gd").new(m.view))` });
    const go = async (tx, tz, label) => {
      await plan();
      const way = JSON.parse(await g.see(`JSON.stringify((func(w): return {"r": w["reached"], "l": w["locked"], "p": w["points"].map(func(q): return [q.x, q.y, q.z])}).call(m.get_meta("pf").find(Vector3(${x}, ${y}, ${z}), Vector3(${tx}, ${await ground(tx, tz, y + 0.3)}, ${tz}))))`));
      const end = way.p.at(-1) || [x, y, z], off = Math.hypot(end[0] - tx, end[2] - tz);
      check(way.r || off < 1.0, `   walks to ${label || [tx, tz]}` + (way.l ? " (a locked door is in the way)" : off >= 1 ? ` (stops ${off.toFixed(1)} short, at ${end.map((v) => v.toFixed(1))})` : ""));
      for (const q of way.p) {
        const n = Math.max(1, Math.ceil(Math.hypot(q[0] - x, q[2] - z) / 1.2)), [ax, ay, az] = [x, y, z];
        for (let i = 1; i <= n; i++) {
          [x, y, z] = [ax + ((q[0] - ax) * i) / n, ay + ((q[1] - ay) * i) / n, az + ((q[2] - az) * i) / n];
          await g.ask({ do: `m.token.position = Vector3(${x}, m.view.ground_at(Vector2(${x}, ${z}), ${y} + 0.3), ${z})` });
          await wait(60);
        }
      }
      await wait(500);
    };
    let n = 0;
    for (const step of WALKS[s.name]) {
      if (typeof step[0] === "number") { await go(step[0], step[1]); if (shots) await g.shot(`${s.name}-${n++}`); continue; }
      const zones = s.logic.triggers.filter((t) => t.name === step[0]);
      const cells = zones[step[2] || 0].cells, c = cells[Math.floor(cells.length / 2)];
      let best = c;
      await go(best[0], best[1], step[0]);
      if (shots) await g.shot(`${s.name}-${n++}`);
      if (await g.see("m.turn_active")) await bot.message({ from: "gm", to: "bot", type: "turn-stop" }, "gm");
      await wait(400);
      said.length = 0;
      await g.ask({ do: `m._send({"type": "use"})` });
      await until(() => said.some((t) => step[1].test(t)), `   E: ${step[0]}: ${step[1]}`, 12);
      if (!said.some((t) => step[1].test(t))) console.log("        said instead: " + said.join(" | "));
      await wait(900);
    }
    if (s.name === "corpse-house") check(await g.see(`m.enemies.values().all(func(e): return e.has("node"))`), "... still there");
  }
  const real = errors.filter((e) => !/createDirectory|rules-bot.log/.test(e)); // (the stand-in has no playlists)
  check(!real.length, "no errors were sent" + (real.length ? ": " + [...new Set(real)].slice(0, 5).join(" | ") : ""));
  console.log(problems() ? problems() + " problems" : "All fine");
  process.exit(problems() ? 1 : 0);
})();
