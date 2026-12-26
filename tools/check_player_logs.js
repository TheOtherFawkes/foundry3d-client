// Players' logs on their way to the GM (client/debug_log.gd, client/log_sender.gd, rules-bot/player_logs.js):
// the real rules bot in its browser and games over their real connection, around fake_foundry.js.
//   node tools/check_player_logs.js                     the game from source
//   BUILT=<folder of a build> node tools/check_player_logs.js   a finished build (each player gets a copy of it)
const fs = require("fs");
const path = require("path");
const { tmp, root, wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot } = require("./fake_foundry");
const PARTS = ["tick", "leave", "kill"]; // each a world of its own; without PART= all of them side by side
const part_ = process.env.PART;
if (!part_) {
  const { spawn } = require("child_process");
  Promise.all(PARTS.map((PART) => new Promise((done) => {
    const p = spawn(process.execPath, [__filename], { env: { ...process.env, PART } });
    let out = "";
    for (const s of [p.stdout, p.stderr]) s.on("data", (b) => { out += b; });
    p.on("exit", (c) => { console.log(`---- ${PART}\n${out}`); done(c); });
  }))).then((c) => process.exit(c.some(Boolean) ? 1 : 0));
  return;
}
const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] })) });
const built = process.env.BUILT || "";
const games = [];
let bot;
process.on("exit", () => { bot?.p.kill(); for (const g of games) g.quit(); });
const list = (dir) => (fs.existsSync(dir) ? fs.readdirSync(dir).sort() : []);
const read = (...p) => fs.readFileSync(path.join(...p), "utf8");
const version = /config\/version="(.*)"/.exec(fs.readFileSync(path.join(root, "client/project.godot"), "utf8"))[1];
const PASSWORD = "Rabenfels77";

(async () => {
  await F.start();
  F.users.find((u) => u._id === "p1").name = "Rosalinde Quark";
  const saw = []; // log messages that reached somebody else than the rules bot
  const connected = F.connected.bind(F);
  F.connected = (ws, user) => {
    const send = ws.send.bind(ws);
    ws.send = (t) => { if (/"type":"log-(part|hello)"/.test(t) && user !== "bot") saw.push(user); send(t); };
    connected(ws, user);
  };
  const got = path.join(tmp, "from players");
  process.env.FOUNDRY3D_LOGS = got;
  bot = startBot(F);
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "the rules bot is in", 60);
  if (bot.ended !== undefined) { console.log(bot.log); process.exit(1); }
  await F.run(`(async () => { for (const [u, name] of [["p1", "Mike"], ["p2", "Anna"]]) { const a = await Actor.create({ name, type: "character", ownership: { default: 0, [u]: 3 }, system: { hp: { value: 5, max: 5 } } }); await game.users.get(u).update({ character: a.id }); } })()`);

  const exes = {};
  const start = async (id, home) => {
    let exe;
    if (built) {
      const dir = path.join(tmp, "install " + id);
      if (!exes[id]) {
        fs.mkdirSync(dir);
        const name = fs.readdirSync(built).find((f) => /^Foundry3D\.(x86_64|exe)$/.test(f));
        fs.copyFileSync(path.join(built, name), path.join(dir, name));
        fs.chmodSync(path.join(dir, name), 0o755);
        fs.writeFileSync(path.join(dir, "override.cfg"), '[application]\nrun/main_scene="res://tests/creation_check.tscn"\n');
        exes[id] = path.join(dir, name);
      }
      exe = exes[id];
    }
    const g = await startGame(id, null, false, F.url, { exe, home, breaks: true });
    games.push(g);
    g.logs = built ? path.join(path.dirname(exe), "logs") : path.join(g.home, "godot/app_userdata/3D Foundry Client/game-logs");
    return g;
  };
  const enter = async (g, id, name) => {
    await g.ask({ do: `m.join_role = "player"; m.url_edit.text = "${F.url}"; m._on_connect_pressed()` });
    await until(() => g.see("m.user_panel.visible"), name + ": the user list", 15);
    await g.ask({ do: `m.link.login("${id}", "${name}", "${PASSWORD}")` });
    await until(() => g.see("m.joined and m.load_state == ''"), name + " is in", 40);
  };
  const close = async (g, most = 9) => {
    const t = Date.now();
    g.ask({ do: "m._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)" });
    await until(() => g.ended !== undefined, "the game closes", most);
    return Date.now() - t;
  };
  const tick = (g, on) => g.ask({ do: `m.send_logs.button_pressed = ${on}` });
  const breaks = (g) => g.ask({ do: "m.nothing_like_this()" });
  const mikes = path.join(got, "Mike"), anns = path.join(got, "Ann");

  const finish = () => {
    check(!saw.length, "no log ever reached another player " + saw);
    check(!bot.says("Could not keep"), "the rules bot had no trouble");
    process.exit(problems() ? 1 : 0);
  };
  let mike = await start("p1"), n, took;
  if (part_ === "leave") return void (await tick(mike, true), await leave());
  if (part_ === "kill") return void (await tick(mike, true), await kill());

  // ---------- Without the tick ----------
  check((await mike.see("m.send_logs.button_pressed")) === false, "the tick is off at first");
  await enter(mike, "p1", "Rosalinde Quark");
  await breaks(mike);
  await wait(6000);
  took = await close(mike);
  check(took < 2500, `without the tick it closes at once (${took} ms)`);
  check(!list(got).length, "without the tick nothing is sent");
  check(list(mike.logs).length === 1, "the full log is in " + path.relative(tmp, mike.logs));
  const own = read(mike.logs, list(mike.logs)[0]);
  const sees = /script error/.test(own);
  check(own.slice(0, 1500).includes(version), "the version is at its top");
  check(sees, "it has the script error" + (built ? " (needs a build with the debug templates)" : ""));
  check(/session +end/.test(own) && own.includes("==== Frame rate"), "its end, and the frame rates");

  // ---------- With it: an error, the window closes; two players ----------
  mike = await start("p1", mike.home);
  const ann = await start("p2");
  for (const g of [mike, ann]) await tick(g, true);
  await enter(mike, "p1", "Rosalinde Quark");
  await enter(ann, "p2", "Ann");
  await wait(2000);
  check(!list(got).length, "nothing is sent while nothing is wrong (nor the log from before the tick)");
  await mike.ask({ do: `print("connecting to ${F.url}/join?session=abc as Rosalinde Quark with ${PASSWORD}, 10.1.2.3:30000 " + OS.get_environment("HOME"))` });
  await mike.ask({ do: "m.get_tree().process_frame.connect(func(): m.get_node('gone').x())" }); // every frame anew
  if (sees) await until(() => list(mikes).length === 1, "a script error sends the last lines at once", 15);
  else await mike.ask({ do: "m.DebugLog.critical('a test')" });
  await until(() => list(mikes).length === 1, "one file came", 15);
  await wait(10000);
  check(list(mikes).length === 1, "the same error in every frame is sent once");
  const part = read(mikes, list(mikes)[0]);
  check(part.startsWith("Version " + version + "\n"), "and the version before them");
  check(/ error 1\.log$/.test(list(mikes)[0]) && part.length < 200000, `only the last lines (${part.length} characters)`);
  await Promise.all([close(mike), close(ann)]);
  await until(() => list(mikes).length === 2 && list(anns).length === 1, "both players' full logs came, apart", 5);
  const full = read(mikes, list(mikes)[0].includes("error") ? list(mikes)[1] : list(mikes)[0]);
  check(full === read(mike.logs, list(mike.logs).at(-1)), "it is the whole log, the same as on the player's computer");
  check(full.length < 400000, `the error in every frame doesn't fill the log (${full.length} characters)`);
  check(/session +end/.test(full), "to its end");
  const all = [own, part, full, read(anns, list(anns)[0])].join("\n") + ["events.jsonl", "errors-summary.txt"].map((f) => { const d = path.join(mike.home, "godot/app_userdata/3D Foundry Client/debug"); return list(d).map((s) => read(d, s, f)).join("\n"); }).join("\n");
  for (const [what, t] of [["server address", "127.0.0.1"], ["another address", "10.1.2.3"], ["log-in name", "Rosalinde"], ["password", PASSWORD], ["session", "session=abc"], ["home folder", require("os").homedir()]])
    check(!all.toLowerCase().includes(t.toLowerCase()), "not in any log: the " + what);
  check(all.includes("<server>") && all.includes("<user 1>"), "something else stands there");

  if (process.env.SHOW) console.log(part.slice(0, 3000), list(got), list(mikes));
  finish();

  // ---------- A long log, after leaving the game ----------
  async function leave() {
  await enter(mike, "p1", "Rosalinde Quark");
  await close(mike);
  mike = await start("p1", mike.home);
  check((await mike.see("m.send_logs.button_pressed")) === true, "the tick is remembered");
  await enter(mike, "p1", "Rosalinde Quark");
  await mike.ask({ do: "for i in 60000: m.DebugLog.event('test', str(i).sha256_text())" });
  await mike.ask({ do: "m._leave_game('You left the game.')" });
  await wait(1500);
  n = list(mikes).length;
  took = await close(mike);
  await until(() => list(mikes).length === n + 1, `a long log comes through, also after "Leave game" (${took} ms)`, 5);
  const long = list(mikes).filter((f) => !f.includes("error")).at(-1);
  check(read(mikes, long) === read(mike.logs, list(mike.logs).at(-1)), `all of it (${Math.round(fs.statSync(path.join(mikes, long)).size / 1024)} KB)`);

  // ---------- The rules bot is gone when the window closes ----------
  mike = await start("p1", mike.home);
  await enter(mike, "p1", "Rosalinde Quark");
  bot.p.kill();
  await wait(1500);
  n = list(mikes).length;
  took = await close(mike);
  check(took < 7500, `without a rules bot closing takes a few seconds at most (${took} ms)`);
  bot = startBot(F, bot.dir);
  await until(() => bot.says("Waiting for players"), "the rules bot is back", 60);
  mike = await start("p1", mike.home);
  await enter(mike, "p1", "Rosalinde Quark");
  await until(() => list(mikes).length === n + 1, "that log comes the next time", 45);
  await tick(mike, false);
  await breaks(mike);
  await wait(5000);
  await close(mike);
  check(list(mikes).length === n + 1, "the tick taken away: nothing more is sent");
  finish();
  }

  // ---------- Killed, then started again ----------
  async function kill() {
  await enter(mike, "p1", "Rosalinde Quark");
  await mike.ask({ do: "print('just before the crash')" });
  await wait(1500);
  n = list(mikes).length;
  mike.p.kill("SIGKILL");
  await until(() => mike.ended !== undefined, "the game is killed");
  mike = await start("p1", mike.home);
  await enter(mike, "p1", "Rosalinde Quark");
  await until(() => list(mikes).length === n + 1, "at the next start its log comes", 75);
  const crashed = read(mikes, list(mikes).filter((f) => !f.includes("error")).at(-1));
  check(crashed.includes("just before the crash") && crashed.includes("stopped without closing"), "with its last lines, and that it crashed");

  finish();
  }
})();
