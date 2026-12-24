// Checks what happens when the connection to Foundry is lost: the rules bot in its real browser and two
// real games over their real connection, around a small Foundry web server of our own (fake_foundry.js)
// that is stopped, started again, restarted and hidden behind error pages. No real Foundry is ever touched:
//   node tools/check_reconnect.js     (SHOTS=<folder> under xvfb-run: with pictures; LOG=1: what they say)
//   RULES_BOT=<folder>: another version of the rules bot
const fs = require("fs");
const path = require("path");
const { spawn } = require("child_process");
const { tmp, root, wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry } = require("./fake_foundry");

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], doors: [], spawn: [3, 2, 0] });
const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(hall), "sounds/crowd.ogg": fs.readFileSync(path.join(root, "client/sounds/crowd_loop.ogg")) });

function startBot() {
  const from = process.env.RULES_BOT || path.join(root, "rules-bot"), to = path.join(tmp, "rules-bot");
  fs.mkdirSync(to);
  for (const e of fs.readdirSync(from)) {
    if (/^(node_modules|\.|scenes$|import$|config\.json|current-scene|library-)/.test(e)) continue;
    fs.cpSync(path.join(from, e), path.join(to, e), { recursive: true });
  }
  fs.symlinkSync(fs.realpathSync(path.join(root, "rules-bot/node_modules")), path.join(to, "node_modules"), "junction");
  fs.writeFileSync(path.join(to, "current-scene.json"), JSON.stringify({ name: "hall", path: "worlds/w/foundry3d-scenes/hall.json", version: "1", worldId: "w" }));
  const bot = { log: "" };
  bot.p = spawn(process.execPath, ["bot.js"], { cwd: to, env: { ...process.env, FOUNDRY3D_URL: F.url, FOUNDRY3D_BOT_USER: "Bot", FOUNDRY3D_BOT_PASSWORD: "", FOUNDRY3D_LIBRARY: "" } });
  for (const s of [bot.p.stdout, bot.p.stderr]) s.on("data", (b) => { bot.log += b; if (process.env.LOG) process.stderr.write("BOT " + b); });
  bot.p.on("exit", (c) => { bot.ended = c ?? -1; });
  bot.says = (t) => bot.log.includes(t);
  bot.count = (t) => bot.log.split(t).length - 1;
  return bot;
}

let bot;
const games = [];
process.on("exit", () => { bot?.p.kill(); for (const g of games) g.quit(); });

(async () => {
  await F.start();
  bot = startBot();
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "the rules bot is in, with its browser", 60);
  if (bot.ended !== undefined) { console.log(bot.log); process.exit(1); }
  await F.run(`(async () => { const a = await Actor.create({ name: "Mike", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 }, silver: 3 }, items: [{ name: "Arrow", type: "ammo", system: { quantity: 9 } }] });
    await game.users.get("p1").update({ character: a.id });
    const c = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 4, max: 4 } } });
    await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: c.id, width: 1, x: 5250, y: 5250, elevation: 0, disposition: -1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + c.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]); })()`);
  const enter = async (id, name) => {
    const g = await startGame(id, null, false, F.url);
    games.push(g);
    await g.ask({ size: [1280, 720] });
    await g.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("${id}", "${name}", ""))` });
    return g;
  };
  const gm = await enter("gm", "GM"), mike = await enter("p1", "Mike");
  await until(() => gm.see("m.joined and m.is_dm and m.load_state == ''"), "the GM is in", 40);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 40);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.others.has('p1') and m.enemies.size() == 1"), "the GM sees them and a creature");
  await until(() => mike.see("m.mix_player._on.size() == 1"), "music plays");

  const at = (g, code) => g.see(code);
  const token = () => F.run(`(() => { const t = game.scenes.get("sync").tokens.find((t) => t.name === "Mike"); return t ? [t.x, t.y] : null; })()`);
  // The player walks: Foundry has it, and the GM sees it.
  const walks = async (x, z, text) => {
    await mike.ask({ do: `m.token.position = Vector3(${x}, m.token.position.y, ${z})` });
    await until(async () => { const t = await token(); return t && Math.abs(t[0] - (5000 + x * 100 - 50)) < 3 && Math.abs(t[1] - (5000 + z * 100 - 50)) < 3; }, text + ": a step is in Foundry");
    await until(() => gm.see(`m.others.has('p1') and Vector2(m.others['p1']['node'].position.x - ${x}, m.others['p1']['node'].position.z - ${z}).length() < 0.2`), text + ": the GM sees it");
  };
  const log = async (g) => g.see("m.roll_log.entries.size()");
  const everything = async (text) => {
    await until(() => mike.see("m.rejoin.is_empty() and m.joined and not m.lost_panel.visible"), text + ": the player is back in", 45);
    await until(() => gm.see("m.rejoin.is_empty() and m.joined and m.is_dm and not m.lost_panel.visible"), text + ": the GM is back in", 45);
    check(await mike.see("m.load_state == '' and m.view.rooms.size() == 1 and not m.user_panel.visible"), text + ": the scene is still on the screen");
  };
  await walks(1, 1, "at first");

  if (process.env.RULES_BOT) { // the old one: what it does
    await F.stop();
    await wait(12000);
    await F.start();
    await wait(25000);
    console.log(bot.log.slice(-1500));
    process.exit(0);
  }

  // ---------- A fight, a door, the clock: they go on afterwards ----------
  await gm.ask({ do: "m._send({'type': 'initiative-mode', 'mode': 'individual'})" });
  await gm.ask({ do: "m._send({'type': 'clock-set', 'run': 'speed', 'speed': 60})" });
  await gm.ask({ do: "m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}, {'id': m.enemies.keys()[0]}]})" });
  await until(() => mike.see("m.turn_active"), "a fight is on");
  await until(async () => { if (await mike.see("m.roll_prompt.panel.visible")) await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" }); return mike.see("m.my_turn"); }, "it is the player's turn", 10);
  const stays = async (text) => {
    await until(() => mike.see("m.turn_active and m.my_turn"), text + ": the fight goes on, still their turn");
    check((await F.run("game.combats.length")) === 1, text + ": it is the same fight in Foundry");
  };

  // ---------- The server is gone for a while ----------
  await F.stop();
  await until(() => mike.see("m.lost_panel.visible"), "the player reads that the connection was lost", 5);
  await until(() => gm.see("m.lost_panel.visible"), "the GM too", 5);
  check(await mike.see("m.joined and m.view.rooms.size() == 1"), "the game stays on the screen");
  await mike.shot("lost");
  await wait(9000);
  check((await mike.see("m.token.position.x")) !== undefined && bot.ended === undefined, "everything still runs");
  F.fail(530);
  await F.start();
  await wait(9000);
  check(bot.says("the server answered with error 530"), "a tunnel's error page isn't taken for Foundry");
  F.fail(0);
  await until(() => bot.count("Back in Foundry") === 1, "the rules bot is back in Foundry", 45);
  await everything("after an outage");
  check(F.logins.filter((u) => u === "bot").length === 1, "with the session it had");
  check(!bot.says("game is not defined"), "and nothing ran on a page that isn't Foundry's");
  await stays("after an outage");
  await walks(2, 1, "after an outage");
  const n = await log(mike);
  await mike.ask({ do: "m._send({'type': 'dice-roll', 'formula': '1d6', 'show': 'all'})" });
  await until(async () => (await log(mike)) > n, "a roll reaches the dice log");
  await wait(1200);
  check((await log(mike)) === n + 1 && (await log(gm)) === (await log(mike)), "once, on both screens");
  const t1 = await F.run("game.time.worldTime");
  await wait(2500);
  check((await F.run("game.time.worldTime")) > t1, "the world clock goes on");
  await mike.shot("back");

  // ---------- Foundry was restarted: nobody is logged in any more ----------
  await F.stop({ forget: true });
  await wait(3000);
  await F.start();
  await until(() => bot.count("Back in Foundry") === 2, "after a restart of Foundry the rules bot logs in anew", 45);
  await everything("after a restart");
  check(F.logins.filter((u) => u === "bot").length === 2 && F.logins.filter((u) => u === "p1").length >= 2, "through the join form, everybody");
  await stays("after a restart");
  await walks(2, 2, "after a restart");

  // ---------- Only one of them ----------
  F.cut("bot");
  await until(() => bot.count("Back in Foundry") === 3, "only the bot drops: it is back", 30);
  await everything("only the bot");
  await stays("only the bot");
  await walks(1, 2, "only the bot");
  F.cut("p1");
  await until(() => mike.see("m.lost_panel.visible"), "only the player drops: they read it", 5);
  await everything("only the player");
  await stays("only the player");
  await walks(0, 2, "only the player");
  F.cut("gm");
  await until(() => gm.see("m.lost_panel.visible"), "only the GM drops: they read it", 5);
  await everything("only the GM");
  await gm.ask({ do: "m._send({'type': 'turn-stop', 'scene': 'hall'})" });
  await until(() => mike.see("not m.turn_active"), "the GM can still end the fight");

  // ---------- Things under way ----------
  // The GM changes the scene while nobody is there: it is stored and shown afterwards.
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await F.stop();
  await wait(1500);
  await gm.ask({ do: "m.view.add_prop('table', 2, 2, 0.0, 1.0)" });
  await gm.ask({ do: "m.dm._check_unsaved()" });
  await F.start();
  await F.run("1");
  await until(() => bot.count("Back in Foundry") === 4, "a short outage", 45);
  await everything("a short outage");
  await until(() => JSON.parse(F.files.get("worlds/w/foundry3d-scenes/hall.json")).props?.length === 1, "what the GM built meanwhile is in Foundry", 20);
  await until(() => mike.see("m.view.props.size() == 1"), "and on the player's screen", 20);
  // Again and again, while everybody is still coming back.
  for (let i = 0; i < 4; i++) { F.fail(530); await wait(300); F.fail(0); await wait(900 + 700 * i); }
  await until(async () => { const s = bot.count("Lost the connection"), b = bot.count("Back in Foundry"); return s === b && s > 4; }, "it drops again and again: the bot is back at the end", 60);
  await everything("dropping again and again");
  await walks(1, 1, "dropping again and again");
  // In the middle of coming back, at different moments.
  for (const ms of [0, 5, 15, 30, 60, 120]) {
    const n = bot.count("Rules module:"), b = bot.count("Back in Foundry");
    F.cut("bot");
    for (let i = 0; i < 3000 && bot.count("Rules module:") === n; i++) await wait(2);
    await wait(ms);
    F.cut("bot");
    for (let i = 0; i < 200 && (bot.count("Back in Foundry") === b || bot.count("Back in Foundry") < bot.count("Lost the connection")); i++) await wait(100);
    if (bot.count("Back in Foundry") === b || bot.count("Back in Foundry") < bot.count("Lost the connection")) check(false, `cut off again ${ms} ms after the rules came: the bot never came back`);
  }
  await everything("cut off while coming back");
  await walks(2, 1, "cut off while coming back");
  check(bot.ended === undefined && !bot.says("game is not defined"), "the rules bot never stopped");

  // Nobody answers but the server is there: the bot's program is gone.
  bot.p.kill();
  await until(() => mike.see("m.lost_panel.visible and 'rules bot' in m.lost_label.text"), "without a rules bot the game says so", 15);
  await mike.shot("no bot");
  // Leaving still works, and entering again.
  await mike.ask({ do: "m._leave_game('')" });
  check(await mike.see("not m.joined and not m.lost_panel.visible and m.rejoin.is_empty()"), "one can leave the game meanwhile");
  console.log(problems() ? `${problems()} PROBLEMS` : "all fine");
  if (problems() && !process.env.LOG) console.log(bot.log.slice(-3000));
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.error("PROBLEM  " + e.stack); process.exit(1); });
