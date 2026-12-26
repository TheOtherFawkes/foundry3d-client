// Checks that a fight goes on where it was when the rules bot is started anew (rules-bot/keep.js, takeUpFights in
// bot.js): killed in the middle of a turn, with a question open, and after the whole game was closed.
// Everything is real but Foundry (fake_foundry.js):
//   node tools/check_fight_restart.js     (LOG=1: what they say)
const fs = require("fs");
const path = require("path");
const { wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot } = require("./fake_foundry");

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], doors: [[9, 0, 1, 0, "Gate", 0]], spawn: [3, 2, 0] });
const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(hall) });
let bot;
const games = [];
process.on("exit", () => { bot?.p.kill(); for (const g of games) g.quit(); });

(async () => {
  await F.start();
  bot = startBot(F);
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "the rules bot is in", 60);
  if (bot.ended !== undefined) { console.log(bot.log); process.exit(1); }
  await F.run(`(async () => { const a = await Actor.create({ name: "Mike", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 50, max: 50 }, silver: 3, abilities: { strength: { value: 0 }, agility: { value: -19 }, presence: { value: 0 }, toughness: { value: 0 } } }, items: [] });
    await game.users.get("p1").update({ character: a.id });
    const c = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 90, max: 90 }, attack: "Bite d4", armor: "", special: "" } });
    await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: c.id, width: 1, x: 5050, y: 5050, elevation: 0, disposition: -1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + c.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]); })()`);
  const enter = async (id, name) => {
    const g = await startGame(id, null, false, F.url);
    games.push(g);
    await g.ask({ size: [1280, 720] });
    await g.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("${id}", "${name}", ""))` });
    return g;
  };
  let gm = await enter("gm", "GM"), mike = await enter("p1", "Mike");
  const everybody = async () => {
    await until(() => gm.see("m.joined and m.is_dm and m.load_state == '' and m.rejoin.is_empty()"), "the GM is in", 60);
    await until(() => mike.see("m.joined and m.load_state == '' and m.rejoin.is_empty()"), "the player is in", 60);
  };
  await everybody();
  const look = async () => {
    await gm.ask({ do: "m._open_scene('hall')" });
    await until(() => gm.see("m.others.has('p1') and m.enemies.size() == 1 and m.load_state == ''"), "the GM sees both", 45);
  };
  await look();
  const goblin = await gm.see("m.enemies.keys()[0]");
  const turn = () => mike.see(`{"on": m.turn_active, "mine": m.my_turn, "round": int(m.turn_msg.get("round", 0)), "who": str(m.turn_msg.get("current", {}).get("name", "")), "used": snappedf(m.turn_used, 0.1) if m.my_turn else 0.0, "left": m.turn_counts.map(func(c): return int(c["left"])), "order": m.turn_msg.get("order", []).size()}`);
  const same = async (text, was) => {
    let now;
    for (let i = 0; i < 40; i++) { now = await turn(); if (JSON.stringify(now) === JSON.stringify(was)) break; await wait(250); }
    check(JSON.stringify(now) === JSON.stringify(was), `${text}: the fight is as it was: ${JSON.stringify(now)}${JSON.stringify(now) === JSON.stringify(was) ? "" : " instead of " + JSON.stringify(was)}`);
    check((await F.run("game.combats.length")) === 1, text + ": it is the same fight in Foundry");
  };
  const dir = bot.dir;
  const anew = async (text) => { // it breaks down, without a chance to do anything
    if (process.env.LOG) console.log(fs.readFileSync(path.join(dir, "fights.json"), "utf8").slice(0, 3000));
    const old = [await gm.see("m.joined_boot"), await mike.see("m.joined_boot")];
    bot.p.kill("SIGKILL");
    await wait(500);
    fs.rmSync(path.join(dir, ".browser-profile"), { recursive: true, force: true });
    bot = startBot(F, dir);
    await until(() => bot.says("Waiting for players") || bot.ended !== undefined, text + ": a new rules bot is in", 60);
    await until(async () => (await gm.see("m.joined_boot")) !== old[0] && (await mike.see("m.joined_boot")) !== old[1], text + ": both have joined it", 60);
    await everybody();
  };

  // ---------- In the middle of a player's turn: steps walked, the attack used, a door opened ----------
  await gm.ask({ do: "m._send({'type': 'initiative-mode', 'mode': 'individual'})" });
  await gm.ask({ do: `m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}, {'id': '${goblin}'}]})` });
  await until(() => mike.see("m.turn_active"), "a fight is on");
  await until(async () => { if (await mike.see("m.roll_prompt.panel.visible")) await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" }); return mike.see("m.my_turn"); }, "it is the player's turn", 10);
  await gm.ask({ do: "m._send({'type': 'door-use', 'x': 9.0, 'z': 0.0, 'level': 0.0, 'key': m.view.door_infos.keys()[0] if 'door_infos' in m.view and m.view.door_infos.size() else '9.00,0.00,0.00', 'scene': 'hall'})" });
  const start = await mike.see("[m.token.position.x, m.token.position.z]");
  await mike.ask({ do: "m._send({'type': 'move', 'x': 1.5, 'z': 1.0, 'path': [[2.0, 1.5, 0.0, 0.0], [1.5, 1.0, 0.0, 0.0]]}); m.token.position = Vector3(1.5, m.token.position.y, 1.0)" });
  await wait(1500);
  await mike.ask({ do: `m._send({'type': 'attack', 'targetId': '${goblin}', 'facing': 0.0, 'light': {'a': 2, 'b': 2, 'los': true, 'dist': 0.8}})` });
  await wait(2500);
  while (await mike.see("m.roll_prompt.panel.visible")) { await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" }); await wait(800); }
  let was = await turn();
  check(was.mine && was.left[0] === 1 && was.used > 0.5 && was.used < 6, "they walked and attacked: " + JSON.stringify(was));
  await until(() => gm.see("m.view.door_open.size() == 1"), "a door is open");
  F.cut("p1");
  await until(() => mike.see("not m.rejoin.is_empty()"), "only the player drops");
  await everybody();
  await same("only the player dropped", was);
  await anew("killed in a turn");
  await same("killed in a turn", was);
  check(await mike.see("m.view.door_open.size() == 1"), "the door is still open");
  await mike.ask({ do: "m._send({'type': 'turn-reset'})" });
  await until(async () => { const t = await turn(); return t.used === 0 && t.left.every((n) => n > 0); }, "Reset turn still knows how it began");
  await until(() => mike.see(`Vector2(m.token.position.x - ${start[0]}, m.token.position.z - ${start[1]}).length() < 0.1`), "and where");

  // ---------- A creature's turn, with the question whether the attack is dodged still open ----------
  await look();
  await mike.ask({ do: "m._send({'type': 'move', 'x': 1.5, 'z': 1.0, 'path': [[1.5, 1.0, 0.0, 0.0]]}); m.token.position = Vector3(1.5, m.token.position.y, 1.0)" });
  await wait(1200);
  await gm.ask({ do: "m._send({'type': 'turn-next', 'scene': 'hall'})" });
  await until(async () => /Creature|Goblin/.test((await turn()).who), "the creature's turn");
  await gm.ask({ do: `m._send({'type': 'enemy-orders', 'scene': 'hall', 'orders': [{'id': '${goblin}', 'from': [0.5, 0.5, 0.0], 'path': [], 'attack': 'p1', 'light': {'a': 2, 'b': 2, 'los': true, 'dist': 1.0}}]})` });
  await until(() => mike.see("m.roll_prompt.panel.visible"), "the player is asked to dodge");
  const question = await mike.see("m.roll_prompt.panel.find_children('*', 'Label', true, false).map(func(l): return l.text)");
  was = await turn();
  await anew("killed with a question open");
  await same("killed with a question open", was);
  await until(() => mike.see("m.roll_prompt.panel.visible"), "they are asked again");
  check(JSON.stringify(await mike.see("m.roll_prompt.panel.find_children('*', 'Label', true, false).map(func(l): return l.text)")) === JSON.stringify(question), "the same: " + question);
  await F.run("Math.random = () => 0.01"); // (every die shows 1: no dodge)
  const hits = bot.count("Goblin attacks Mike");
  for (let i = 0; i < 6 && bot.count("Goblin attacks Mike") === hits; i++) { if (await mike.see("m.roll_prompt.panel.visible")) await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" }); await wait(1200); }
  check(bot.count("Goblin attacks Mike") === hits + 1, "their answer ends the attack, once");
  // The GM can take it back, also after one more start.
  const hp = () => F.run("game.actors.find((a) => a.name === 'Mike').system.hp.value");
  await F.run("game.actors.find((a) => a.name === 'Mike').update({ 'system.hp.value': 40 })");
  await wait(1500);
  const kept = JSON.parse(fs.readFileSync(path.join(dir, "fights.json"), "utf8")).w.attacks;
  check(kept.length >= 1 && kept.at(-1)[1].changes[0].damage > 0, "what can be undone is kept: " + kept.length);
  const [last, a] = kept.at(-1), took = a.changes[0].damage;
  await anew("after the attack");
  await gm.ask({ do: `m._send({'type': 'attack-undo', 'attackId': '${last}'})` });
  await until(async () => (await hp()) === 40 + took, `the GM still takes the attack back (${took})`);

  // ---------- The game is closed in the fight, and opened again ----------
  await gm.ask({ do: "m._send({'type': 'turn-next', 'scene': 'hall'})" });
  await until(async () => { const t = await turn(); return t.mine && t.round === 2; }, "round 2");
  was = await turn();
  // The creature acts in between, and that is when the bot breaks down: afterwards the player's turn goes on.
  await gm.ask({ do: `m._send({'type': 'turn-act', 'scene': 'hall', 'who': {'id': '${goblin}'}})` });
  await until(async () => (await mike.see("m.turn_msg.get('waiting', []).size()")) === 1, "the creature acts in between");
  const between = await turn();
  await anew("acting in between");
  await same("acting in between", between);
  await gm.ask({ do: "m._send({'type': 'turn-next', 'scene': 'hall'})" });
  await same("and then", was);
  for (const g of games.splice(0)) g.quit();
  await wait(1500);
  bot.p.kill();
  await wait(1500);
  bot = startBot(F, dir);
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "another evening: the rules bot is in", 60);
  gm = await enter("gm", "GM");
  mike = await enter("p1", "Mike");
  await everybody();
  await same("another evening", was);
  await look();
  await until(() => gm.see("m.dm.turn_active if 'turn_active' in m.dm else true"), "the GM has it too");
  await gm.ask({ do: "m._send({'type': 'turn-stop', 'scene': 'hall'})" });
  await until(() => mike.see("not m.turn_active"), "the GM ends it");
  await anew("after the fight");
  await wait(1500);
  check(await mike.see("not m.turn_active") && (await F.run("game.combats.length")) === 0, "a fight that is over stays over");

  // ---------- Initiative that is still to be rolled ----------
  for (const mode of ["party", "individual"]) {
    await gm.ask({ do: `m._send({'type': 'initiative-mode', 'mode': '${mode}'})` });
    await wait(300);
    await gm.ask({ do: `m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}, {'id': '${goblin}'}]})` });
    await until(() => mike.see("m.roll_prompt.panel.visible"), mode + ": the player is asked for initiative");
    await wait(300);
    await anew(mode + " initiative");
    await until(() => mike.see("m.roll_prompt.panel.visible and bool(m.turn_msg.get('rolling', false))"), "they are asked again");
    await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" });
    await until(async () => (await turn()).who !== "" && !(await mike.see("m.roll_prompt.panel.visible")), "and the first turn begins");
    check((await F.run("game.combats.length")) === 1, "in the same fight");
    await gm.ask({ do: "m._send({'type': 'turn-stop', 'scene': 'hall'})" });
    await until(() => mike.see("not m.turn_active"), "it ends");
  }

  // ---------- Ended in Foundry while the rules bot was away ----------
  await gm.ask({ do: `m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'id': '${goblin}'}]})` });
  await until(() => gm.see("bool(m.turn_msg.get('active', false))"), "one more fight");
  await wait(1200);
  bot.p.kill("SIGKILL");
  F.world.combats = [];
  await wait(500);
  bot = startBot(F, dir);
  await until(() => bot.says("Waiting for players"), "a new rules bot", 60);
  await everybody();
  await until(() => gm.see("not bool(m.turn_msg.get('active', false))"), "a fight that was ended in Foundry doesn't come back");
  check(!bot.says("can't go on") && !bot.says("Could not go on"), "no trouble on the way");
  console.log(problems() ? `${problems()} PROBLEMS` : "all fine");
  if (problems()) console.log(bot.log.slice(-3000));
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.error("PROBLEM  " + e.stack); process.exit(1); });
