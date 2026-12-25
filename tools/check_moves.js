// Checks that the GM can move players' characters (drag, right click, several at once) and that
// the player's own screen goes along. Needs no Foundry:
//   node tools/check_moves.js          (SCREEN=1: in a window, which also checks the mouse)
// Three parts: the GM's game with a played-back mouse, the bot's own code with stand-ins for
// the rest, and the player's game, which gets what the bot sent, at the same pace.
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");
const root = path.join(__dirname, "..");
const source = fs.readFileSync(path.join(root, "rules-bot/bot.js"), "utf8").replace(/\r\n/g, "\n");
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "moves-"));
let bad = 0;
const check = (ok, text) => { console.log((ok ? "ok       " : "PROBLEM  ") + text); if (!ok) bad++; };

const bin = path.join(root, "Godot");
const godot = process.env.GODOT || path.join(bin, fs.readdirSync(bin).filter((f) => /^Godot_v.*(linux\.x86_64|win64\.exe)$/.test(f)).pop());
function game(part, file) {
  const r = spawnSync(godot, [...(process.env.SCREEN ? ["--rendering-method", "gl_compatibility"] : ["--headless"]), "--path", path.join(root, "client"), "res://tests/move_check.tscn", "--", "--part=" + part, "--file=" + file], {
    encoding: "utf8", timeout: 300000, maxBuffer: 1 << 28,
    env: { ...process.env, XDG_DATA_HOME: tmp, XDG_CONFIG_HOME: tmp, XDG_CACHE_HOME: tmp, APPDATA: tmp },
  });
  const lines = (r.stdout + r.stderr).split("\n");
  lines.forEach((l, i) => { if (/^(ok  |PROBLEM|MOVE CHECK)/.test(l)) console.log(l); else if (/SCRIPT ERROR/.test(l)) check(false, l + " " + lines[i + 1]); });
  if (r.status !== 0 || !lines.some((l) => l.startsWith("MOVE CHECK"))) bad++;
}

// Parts of the bot, as text.
const cut = (name) => {
  const m = source.match(new RegExp(`^(async )?function ${name}\\(.*?^}$`, "ms"));
  if (!m) throw new Error("bot.js has no function " + name);
  return m[0];
};
const line = (name) => source.match(new RegExp(`^const ${name} = .*$`, "m"))[0];
const cases = (name) => source.match(new RegExp(`^      case "${name}": \\{.*?^      \\}$`, "ms"))[0];
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  const file = path.join(tmp, "moves.json");
  game("gm", file);
  const { drag, walk } = JSON.parse(fs.readFileSync(file, "utf8"));

  const sent = [], fired = [], doors = [], written = [], fails = [];
  const character = (name, x, z) => ({ character: { name }, scene: "hall", sceneId: "s", tokenId: "t" + name, position: { x, z, y: 0 }, at: { x, z, y: 0 }, players: new Set() });
  const sessions = new Map([["p1", character("Mike", -3.6, -2.2)], ["p2", { ...character("Ann", -4.3, 2.4), away: true }]]);
  const trap = { id: "t1", cells: new Map([["3,2", 0.2]]), program: { on: "enters" } };
  const above = { ...trap, id: "t2", cells: new Map([["3,2", 6]]) }; // in a passage over that one: never set off here
  const sc = { name: "hall", zones: new Map([["p:p1", new Set()], ["p:p2", new Set()]]), logic: { triggers: [trap, above], checkpoints: new Map() }, doorOpen: new Set(),
    doors: new Map([["0,0,0", { kind: 1, x: 0, z: 0, y: 0, lock: false, name: "gate" }]]), movedFrom: new Map() };
  const turn = { order: [{ tokenId: "tMike" }, { tokenId: "tAnn" }], player: { userId: "p2", moved: 0, start: { x: 0, z: 0, y: 0 } } };
  const F = { moveToken: "moveToken", getPositions: "getPositions" };
  const world = {
    sessions, possessed: new Map(), pendingMoves: new Map(), teleportedAt: new Map(), dms: new Map([["gm", {}]]), F, syncSceneId: "s", fights: new Map([["hall", turn]]),
    foundry: async (f, a) => { if (f === F.moveToken) written.push(a); return { players: [], enemies: [] }; },
    send: (m) => sent.push({ t: Date.now(), msg: m }), requireDm: () => {}, sceneOf: (m) => m.scene, stateNow: () => sc, stateOf: async () => sc,
    states: new Map([["hall", sc]]), Ground: require("../rules-bot/ground.js"), Systems: { METRES: 1.5 }, gameSystem: { can: [] }, easy: new Set(), riders: { carried: () => false, drives: () => null, driverOf: () => "", slowed: (_sc, _k, v) => v, hauls: () => null, unhook() {} }, watchers: () => [], lookAround() {}, // (nobody rides here, nobody is told who is near)
    isLive: () => true, broadcastPositions: async () => {}, broadcastTurn: () => {}, moveGrace: null,
    fireTrigger: async (_s, t, key) => fired.push(key + " " + t.id), setDoor: (_s, key) => { doors.push(key); sc.doorOpen.add(key); }, console,
  };
  const names = ["jumped", "fallsOff", "cleanPath", "segDist", "doorsOn", "zoneUpdate", "checkpointAt", "reachCheckpoint", "whoOf", "actorKey", "actingSession", "countSteps", "walked", "measureWay", "tellSteps", "ownTurnMount", "maySteer", "mayAct", "mayMove",
    "walkSamples", "turnStartsAt", "leadPlayer"];
  const code = ["DOOR_REACH", "ENEMY_WALK_SPEED", "DOOR_AHEAD", "led", "LED_SEND", "playerKey", "enemyKey", "turnIn", "ZONE_NEAR", "inZone", "groundFor", "hasOwnTurn"].map(line).join("\n")
    + "\n" + source.match(/^const turnFor = .*?^};$/ms)[0] + "\n" + source.match(/^const turnOf = .*?^};$/ms)[0]
    + "\n" + names.map(cut).join("\n")
    + "\nreturn async (from, msg) => { switch (msg.type) {\n" + ["move", "player-move", "enemy-orders"].map(cases).join("\n") + "\n} };";
  const handle = new Function(...Object.keys(world), code)(...Object.values(world));

  const began = Date.now();
  await handle("gm", walk);
  const orders = JSON.parse(JSON.stringify(walk));
  orders.orders[0] = { userId: "p2", from: [-4.3, 2.4, 0], path: [[-6, 4, 0]] };
  await handle("gm", orders);
  const late = setInterval(() => handle("p1", { type: "move", scene: "hall", x: -8, z: -6, y: 0, path: [[-8, -6, 0, 0]] }).catch((e) => fails.push(e.message)), 150);
  const s = sessions.get("p1");
  for (let i = 0; i < 100 && Math.hypot(s.at.x - 4, s.at.z - 3) > 0.01; i++) await wait(100);
  clearInterval(late);
  await wait(50);
  const took = (Date.now() - began) / 1000;
  const mine = sent.filter((m) => m.msg.userId === "p1");
  check(Math.hypot(s.at.x - 4, s.at.z - 3) < 0.01 && mine.at(-1).msg.led === 2, `the bot walks them there, off turn (${took.toFixed(1)} s)`);
  check(!fails.length && mine.every((m) => m.msg.led && m.msg.points.every((p) => p[0] > -4)), "... whatever the player's own game sends meanwhile");
  check(doors.join() === "0,0,0", "... the door on the way opens");
  check(fired.join() === "p:p1 t1", "... and a trigger on it goes off, once, and none in a passage above it");
  check(written.some((w) => w.tokenId === "tMike" && w.x === 4 && w.z === 3), "... and Foundry has the place");
  check(sessions.get("p2").at.x === -6 && sessions.get("p2").at.z === 4 && turn.player.moved === 0 && turn.player.start.x === -6, "a disconnected player's character walks too, and it costs no movement");
  const start = sent[0].t;
  const out = { walk: mine.map((m) => ({ t: m.t - start, msg: m.msg })) };
  // Put somewhere in the middle of a walk: the walk ends.
  const n = sent.length;
  await handle("gm", { ...walk, orders: [{ userId: "p1", from: [4, 3, 0], path: [[-8, 6, 0]] }] });
  await wait(500);
  await handle("gm", drag);
  await wait(700);
  const after = sent.slice(n).filter((m) => m.msg.userId === "p1").map((m) => m.msg);
  check(after.at(-1).type === "teleport" && after.at(-1).x === drag.x && s.at.x === drag.x && written.at(-1).x === drag.x, "a drag puts them there and ends a walk");
  await handle("gm", { ...drag, scene: "other" }).then(() => check(false, "another scene"), (e) => check(/another scene/.test(e.message), "not from another scene"));
  turn.player.userId = "p1";
  await handle("p1", { type: "move", scene: "hall", x: drag.x + 0.4, z: drag.z, y: 0, path: [[drag.x + 0.4, drag.z, 0, 0]] });
  check(Math.abs(s.at.x - drag.x - 0.4) < 0.01 && turn.player.moved < 0.41, "afterwards they walk themselves, from there");
  out.jump = after.at(-1);
  fs.writeFileSync(file, JSON.stringify(out));
  game("player", file);
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(bad ? `MOVES: ${bad} problem(s)` : "MOVES: all right");
  process.exit(bad ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
