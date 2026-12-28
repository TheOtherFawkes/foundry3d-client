// Checks that creatures attack each other, and who waits during a fight (rules-bot/keep.js, takeUpFights in
// bot.js). Everything is real but Foundry (fake_foundry.js):
//   node tools/check_attacks.js     (LOG=1: what they say)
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
    const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 90, max: 90 }, attack: "Bite d4", armor: "", special: "" } });
    const rat = await Actor.create({ name: "Rat", type: "creature", system: { hp: { value: 90, max: 90 }, attack: "Bite d4", armor: "", special: "" } });
    const friend = await Actor.create({ name: "Friend", type: "creature", system: { hp: { value: 90, max: 90 }, attack: "Bite d4", armor: "", special: "" } });
    await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: goblin.id, width: 1, x: 5050, y: 5050, elevation: 0, disposition: -1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }, { name: "Rat", actorId: rat.id, width: 1, x: 5150, y: 5050, elevation: 0, disposition: -1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + rat.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }, { name: "Friend", actorId: friend.id, width: 1, x: 5050, y: 5150, elevation: 0, disposition: 1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + friend.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]); })()`);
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
    await until(() => gm.see("m.others.has('p1') and m.enemies.size() == 3 and m.load_state == ''"), "the GM sees both", 45);
  };
  await look();

  const idOf = async (name) => await gm.see(`m.enemies.keys().filter(func(k): return str(m.enemies[k].get("name", "")) == "${name}")[0]`);
  const hp = (name) => F.run(`game.scenes.get("sync").tokens.find((t) => t.name === "${name}").actor.system.hp.value`);
  const goblin = await idOf("Goblin");
  const rat = await idOf("Rat");
  const friend = await idOf("Friend");
  const fromOf = {};
  fromOf[goblin] = [0.5, 0.5, 0.0];
  fromOf[rat] = [1.5, 0.5, 0.0];
  fromOf[friend] = [0.5, 1.5, 0.0];
  const order = (id, victim, path = []) => gm.ask({ do: `m._send({'type': 'enemy-orders', 'scene': 'hall', 'orders': [{'id': '${id}', 'from': ${JSON.stringify(fromOf[id])}, 'path': ${JSON.stringify(path)}, 'attack': ${JSON.stringify(victim)}, 'light': {'a': 2, 'b': 2, 'los': true, 'dist': 1.0}}]})` });
  // 1. Dice 0.999: Goblin attacks the Rat by order
  F.run("Math.random = () => 0.999");
  await order(goblin, { id: rat });
  await until(async () => (await hp("Rat")) < 90, "a creature attacks another one, and the damage lands on it", 60);
  check((await hp("Goblin")) === 90, "hp(\"Goblin\") is still 90");

  // 2. order(goblin, {'id': goblin}): nobody attacks itself
  const ratHpBefore = await hp("Rat");
  await order(goblin, { id: goblin });
  await wait(1500);
  check((await hp("Goblin")) === 90, "nobody attacks itself: the attacker keeps its hp");
  check((await hp("Rat")) === ratHpBefore, "nobody attacks itself: the target keeps its hp");
  // 3. GM window, right click rule: the Friend is picked
  await gm.ask({ do: `m.dm._set_selection(['${friend}'])` });
  await until(async () => { const o = await gm.see("m.dm._orderable()"); return o.includes(friend); }, "the Friend is orderable", 60);
  check((await gm.see(`m.enemies['${friend}'].attitude`)) === 1, "a friendly creature is known as friendly");

  // 4. Dice 0.575, no fight on: Mike moves beside the Goblin and attacks it
  F.run("Math.random = () => 0.575");
  const mikeHits = bot.count("Mike attacks Goblin");
  await mike.ask({ do: `m._send({'type': 'move', 'x': 1.5, 'z': 1.0, 'path': [[2.0, 1.5, 0.0, 0.0], [1.5, 1.0, 0.0, 0.0]]}); m.token.position = Vector3(1.5, m.token.position.y, 1.0)` });
  await wait(1500);
  await mike.ask({ do: `m._send({'type': 'attack', 'targetId': '${goblin}', 'facing': 0.0, 'light': {'a': 2, 'b': 2, 'los': true, 'dist': 0.8}})` });
  await wait(2500);
  while (await mike.see("m.roll_prompt.panel.visible")) { await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" }); await wait(800); }
  check(bot.count("Mike attacks Goblin") > mikeHits, "Mike attacks Goblin");
  await until(async () => (await hp("Goblin")) < 90, "12 against 12 hits", 60);
  // 5. Fight with only Mike and the Goblin: the Rat (outside) is ordered to attack the Goblin
  await gm.ask({ do: "m._send({'type': 'initiative-mode', 'mode': 'individual'})" });
  await gm.ask({ do: `m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}, {'id': '${goblin}'}]})` });
  await wait(500);
  const goblinHp = await hp("Goblin");
  await order(rat, { id: goblin });
  await wait(2000);
  check((await hp("Goblin")) === goblinHp, "a creature outside the fight can't attack");
  // 6. The Rat is ordered to walk
  await order(rat, null, [[1.5, 1.5, 0.0, 0.0]]);
  await until(async () => { const p = await gm.see(`[m.enemies['${rat}'].node.position.x, m.enemies['${rat}'].node.position.z]`); return Math.hypot(p[0] - 1.5, p[1] - 1.5) < 0.3; }, "the GM can still move it", 60);
  // 7. gm sends turn-act for the Rat, free: the Rat attacks the Goblin
  await gm.ask({ do: `m._send({'type': 'turn-act', 'scene': 'hall', 'who': {'id': '${rat}'}, 'free': true})` });
  await wait(1500);
  fromOf[rat] = [1.5, 1.5, 0.0];
  const goblinBefore = await hp("Goblin");
  await order(rat, { id: goblin });
  await wait(1500);
  await until(async () => (await hp("Goblin")) < goblinBefore, "after Act now it can", 60);

  // at the end: quit as the model does, and report
  for (const g of games.splice(0)) g.quit();
  bot.p.kill();
  await wait(1500);
  console.log(problems() ? `${problems()} PROBLEMS` : "all fine");
  if (problems()) console.log(bot.log.slice(-3000));
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.error("PROBLEM  " + e.stack); process.exit(1); });
