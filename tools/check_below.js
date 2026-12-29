// Checks what is built below 0 in the real game: a cellar with stairs reaches a player whole, the player walks down and up
// again, and a creature is put down there and sent up. The whole rules bot, a GM's and a player's game around a small stand-in for Foundry:
//   node tools/check_below.js        (LOG=1: what they say; SHOTS=<folder> under xvfb-run: pictures)
const { wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const cellar = { format: 1, rooms: [{ p: [[-4, -4], [4, -4], [4, 4], [-4, 4]], h: 2.5, y: -3 }], ramps: [{ a: [3.5, 0], b: [-2.5, 0], w: 1.5, y0: 0, y1: -3, k: "stairs", s: -1, fill: 1 }],
  props: [["table", -3, -3, 0, 1, -1, 0, -1, -3], ["crate", 10, 10, 0, 1, -1, 0, -1, -1.001], ["barrel", 8, 8, 0, 1, -1]], spawn: [6, 0, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(cellar)));
if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  newWorld("other");
  const hero = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: hero.id });
  const sync = game.scenes.get("sync");
  const a = await Actor.create({ id: "A".repeat(16), name: "Ogre", type: "monster", system: { hp: { value: 4, max: 4 } } });
  const [ogre] = await sync.createEmbeddedDocuments("Token", [{ name: "Ogre", actorId: a.id, width: 1, x: 4950 + 6 * 100, y: 4950 + 3 * 100, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const bot = startBot();
  await wait(1500);
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm");
  await until(() => gm.see("m.joined"), "the GM is in", 40);
  const mike = await enter("p1");
  await until(() => mike.see("m.joined and m.load_state == ''"), "the player is in", 40);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM opens the cellar", 40);
  let v = await mike.see("m.view.rooms[0]['y']");
  check(Math.abs(v + 3) < 0.01, "the room is at -3");
  v = await mike.see("m.view.ramps[0]['y1']");
  check(Math.abs(v + 3) < 0.01, "the stairs end at -3");
  const props = await mike.see("m.view.props.values().map(func(p): return [p['kind'], p['y'], p.get('t', false)])");
  const prop = (kind) => props.find((p) => p[0] === kind);
  check(Math.abs(prop("table")[1] + 3) < 0.01 && !prop("table")[2], "the table is on the floor below 0");
  check(Math.abs(prop("crate")[1] + 1) < 0.01 && !prop("crate")[2], "the crate is at -1");
  check(prop("barrel")[2], "the barrel is on top");
  const at = () => mike.see("[m.token.position.x, m.token.position.z, m.token.position.y]");
  await mike.ask({ do: "m.token.rotation.y = PI / 2" });
  await mike.ask({ do: 'Input.action_press("move_forward")' });
  await until(async () => (await at())[0] < -2.8, "Mike walks to the foot of the stairs", 20);
  await mike.ask({ do: 'Input.action_release("move_forward")' });
  check(Math.abs((await at())[2] + 3) < 0.1, "... and stands on the floor below 0");
  await until(async () => Math.abs((await gm.see('m.others["p1"]["node"].position.y')) + 3) < 0.15, "the GM sees him down there");
  await mike.ask({ do: "m.token.rotation.y = -PI / 2" });
  await mike.shot("below_player");
  await mike.ask({ do: 'Input.action_press("move_forward")' });
  await until(async () => (await at())[0] > 5, "Mike walks up the stairs", 20);
  await mike.ask({ do: 'Input.action_release("move_forward")' });
  check(Math.abs((await at())[2]) < 0.1, "Mike is back on the ground");
  const node = () => gm.see(`(func(p): return [p.x, p.z, p.y]).call(m.enemies["${ogre.id}"]["node"].position)`);
  await gm.ask({ do: `m.dm._send_move("${ogre.id}", Vector2(-3, 2), 0.0, -3.0)` });
  await until(async () => {
    const p = await node();
    return p.every((v, i) => Math.abs(v - [-3, 2, -3][i]) < 0.3);
  }, "the GM puts a creature down there");
  check(Math.abs(sync.tokens.get(ogre.id).elevation / (sync.grid.distance || 1) + 3) < 0.01, "the creature's token is below 0");
  bot.message({ from: "gm", to: "bot", type: "enemy-orders", scene: "hall", orders: [{ id: ogre.id, from: [-3, 2, -3], path: [[-2.5, 0, -3], [3.5, 0, 0], [6, 0, 0]] }] }, "gm");
  await until(async () => {
    const p = await node();
    return p.every((v, i) => Math.abs(v - [6, 0, 0][i]) < 0.4);
  }, "sent up the stairs it arrives on the ground", 40);
  mike.quit();
  gm.quit();
  console.log(problems() ? `BELOW: ${problems()} problem(s)` : "BELOW: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
