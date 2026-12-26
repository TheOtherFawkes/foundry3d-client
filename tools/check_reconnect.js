// Checks what happens when the connection to Foundry is lost: the rules bot in its real browser and two
// real games over their real connection, around a small Foundry web server of our own (fake_foundry.js)
// that is stopped, started again, restarted and hidden behind error pages. No real Foundry is ever touched:
//   node tools/check_reconnect.js     (SHOTS=<folder> under xvfb-run: with pictures; LOG=1: what they say)
//   RULES_BOT=<folder>: another version of the rules bot
const fs = require("fs");
const path = require("path");
const { root, wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot } = require("./fake_foundry");

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], doors: [], spawn: [3, 2, 0] });
const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(hall), "sounds/crowd.ogg": fs.readFileSync(path.join(root, "client/sounds/crowd_loop.ogg")) });

let bot;
const games = [];
process.on("exit", () => { bot?.p.kill(); for (const g of games) g.quit(); });

(async () => {
  await F.start();
  bot = startBot(F);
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
  // It is one and the same player from beginning to end: nothing that happens to the connection starts it anew.
  const music = async (g) => { const e = (await g.see("m.mix_player._on.values().map(func(c): return [c['p'].get_instance_id(), c['p'].playing, c['p'].get_playback_position()])"))[0]; return e && { node: String(e[0]), on: e[1], at: e[2], then: Date.now() }; };
  const song = await music(mike);
  const playsOn = async (text) => {
    const now = await music(mike), off = now ? (((now.at - song.at - (now.then - song.then) / 1000) % 25) + 37.5) % 25 - 12.5 : 99;
    check(now?.on && now.node === song.node && Math.abs(off) < 0.8, `${text}: the music was never cut off (${off.toFixed(2)} s off)`);
  };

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
    await playsOn(text);
  };
  await walks(1, 1, "at first");
  // A GM who builds a new scene without a name hears nothing of any scene. The rules bot is there all the same.
  await gm.ask({ do: "m.dm._set_edit_mode(true); m.dm.loaded_scene = ''" });
  let silent = 0;
  for (let i = 0; i < 26; i++) { await wait(500); if (await gm.see("m.lost_panel.visible")) silent++; }
  check(!silent, "a GM in a scene without a name isn't told that the rules bot is gone");
  if (process.env.ONLY === "quiet") process.exit(problems() ? 1 : 0);
  await gm.ask({ do: "m._open_scene('hall')" });
  await wait(1500);
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == '' and m.others.has('p1') and m.enemies.size() == 1"), "back in the scene");
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });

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
  await playsOn("without a connection");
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
  // The GM's game starts one, as "Join as GM" does: whoever was in the game is in it again by itself.
  const joined = () => F.run(`game.scenes.get("sync").tokens.filter((t) => t.name === "Mike").length`);
  const back = async (text) => {
    await until(async () => (await gm.see("m.joined_boot")) !== last && (await mike.see("m.joined_boot")) !== last, text + ": both have joined it", 60);
    last = await gm.see("m.joined_boot");
    await everything(text);
    await walks(1, 1, text);
    await walks(2, 1, text);
    check((await joined()) === 1, text + ": there is one of them");
  };
  let last = await gm.see("m.joined_boot");
  await gm.ask({ do: `m.bot.bot_dir = ${JSON.stringify(bot.dir)}; m.bot.start("${F.url}", "Bot", "")` });
  await back("a new rules bot");
  // It breaks down: it is started again without anybody doing anything.
  await gm.ask({ do: "OS.kill(m.bot._pid)" });
  await until(() => gm.see("m.lost_panel.visible and 'again' in m.lost_label.text"), "the GM reads that it is started again", 5);
  await gm.shot("bot stopped");
  await back("a rules bot that broke down");
  // It hangs: the GM's game notices (after 90 seconds; not waited for here).
  const pid = await gm.see("m.bot._pid");
  process.kill(pid, "SIGSTOP");
  await until(() => gm.see("m.quiet > 8.0"), "it hangs: nothing is heard of it", 15);
  await gm.ask({ do: "m.quiet = 91.0" });
  await until(() => gm.see(`m.bot._pid != ${pid}`), "the GM's game ends it", 5);
  await back("a rules bot that hung");
  // The GM leaves with the File menu and joins again; the players notice nothing.
  await gm.ask({ do: "m.dm._on_file_menu(7)" });
  await until(() => gm.see("not m.joined and m.connect_panel.visible or m.start_panel.visible"), "the GM can leave the game", 5);
  await gm.shot("gm left");
  await wait(1500);
  check(await mike.see("m.joined and m.rejoin.is_empty() and not m.lost_panel.visible"), "the player stays in");
  await gm.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("gm", "GM", ""))` });
  await until(() => gm.see("m.joined and m.is_dm and m.load_state == ''"), "and the GM comes in again", 40);
  // Leaving without a rules bot.
  await gm.ask({ do: "m.bot.stop()" });
  await until(() => mike.see("m.lost_panel.visible"), "it is stopped", 15);
  await gm.ask({ do: "m.dm._on_file_menu(7)" });
  await until(() => gm.see("not m.joined and not m.lost_panel.visible"), "the GM can leave without it too", 8);
  // Leaving still works, and entering again.
  await mike.ask({ do: "m._leave_game('')" });
  check(await mike.see("not m.joined and not m.lost_panel.visible and m.rejoin.is_empty()"), "one can leave the game meanwhile");
  console.log(problems() ? `${problems()} PROBLEMS` : "all fine");
  if (problems() && !process.env.LOG) console.log(bot.log.slice(-3000));
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.error("PROBLEM  " + e.stack); process.exit(1); });
