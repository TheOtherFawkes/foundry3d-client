// Checks groups in different scenes: the GM ticks players at "Players are on" and sends them elsewhere; what
// happens in one scene stays there (walking, SAY, doors, pings, fights); who leaves comes back where they were.
// At the end: players far from each other on a big map. The whole rules bot and three real games around a small stand-in for Foundry:
//   node tools/check_groups.js        (LOG=1: what they say; SHOTS=<folder>: pictures, in a window)
const path = require("path");
const { root, wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const hall = { format: 1, rooms: [{ p: [[-15, -7], [15, -7], [15, 7], [-15, 7]], h: 2.5 }], spawn: [-10, 5, 0] };
for (const [name, s] of [["hall", hall], ["cave", { ...hall, spawn: [5, 5, 0] }],
  ["plain", { format: 1, rooms: [], spawn: [0, 0, 0], sky: { k: "day" }, distance: { on: 1, d: 40 } }]])
  for (const f of [name + ".json", `worlds/w/foundry3d-scenes/${name}.json`]) files.set(f, Buffer.from(JSON.stringify(s)));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [], got = { gm: [], p1: [], p2: [] };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error" && !/createDirectory/.test(d.message)) errors.push(d.message);
    for (const id of to) { got[id]?.push(d); games[id]?.message(d); }
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const sync = game.scenes.get("sync");
  const hero = async (name, p) => Actor.create({ name, type: "hero", ownership: { default: 0, [p]: 3 }, system: { hp: { value: 5, max: 5 } } });
  const mikeActor = await hero("Mikael", "p1"), annActor = await hero("Greta", "p2");
  await game.users.get("p1").update({ character: mikeActor.id });
  await game.users.get("p2").update({ character: annActor.id });
  let made = 0;
  const place = async (name, x, z, owner = "") => {
    const a = await Actor.create({ id: String(++made).padStart(16, "A"), name, type: "monster", ownership: { default: 0, ...(owner ? { [owner]: 3 } : {}) }, system: { hp: { value: 4, max: 4 } } });
    const [t] = await sync.createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950 + z * 100, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
    return t.id;
  };
  const dog = await place("Dog", -10, 0, "p2"), foe = await place("Foe", 12, -5), horse = await place("Horse", -9, 4);
  const F = require(path.join(root, "rules-bot/foundry.js"));
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const fight = (globalThis.fight = { order: [], at: 0 });
  F.combatStart = async ({ tokenIds }) => { globalThis.fight.order = tokenIds.map((id) => ({ tokenId: id, name: game.scenes.get("sync").tokens.get(id).name })); return { combatId: "c", roll: "" }; };
  F.combatState = async () => ({ round: 1, turn: globalThis.fight.at, current: globalThis.fight.order[globalThis.fight.at], order: globalThis.fight.order });
  F.combatNext = async () => { const f = globalThis.fight; f.at = (f.at + 1) % f.order.length; return { round: 1, newRound: false }; };
  F.combatRemove = async ({ tokenIds }) => { const f = globalThis.fight; f.order = f.order.filter((o) => !tokenIds.includes(o.tokenId)); f.at = 0; return { left: f.order.length, moved: true, round: 1 }; };
  F.combatEnd = async () => {};
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  let mike = await enter("p1", bot), ann = await enter("p2", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "Mike is in", 30);
  await until(() => ann.see("m.joined and m.load_state == ''"), "Ann is in", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM looks at the hall", 20);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await until(async () => /this scene  ▾$/.test(await gm.see("m.dm.chip_label.text")), "the top bar says where they are: " + (await gm.see("m.dm.chip_label.text")));
  bot.message({ from: "gm", to: "bot", type: "ride-set", ids: [horse], change: { n: 2 }, scene: "hall" }, "gm");
  await until(() => mike.see(`not m.riding.info(m.enemies["${horse}"]).is_empty()`), "a horse with two seats");
  const door = (scene) => bot.run(`setDoor(stateNow("${scene}"), "1.00,1.00,0.00", true)`);
  errors.length = 0;

  // ---------- Ann rides to the cave ----------
  bot.message({ from: "p2", to: "bot", type: "ride-on", id: horse }, "p2");
  await until(() => ann.see(`m.riding.driving()`), "Ann rides");
  await gm.ask({ do: "m._open_scene('cave')" });
  await until(() => gm.see("m.dm.loaded_scene == 'cave' and m.load_state == ''"), "the GM looks at the cave", 20);
  const menu = () => gm.see("range(m.dm.chip_label.get_popup().item_count).map(func(i): return m.dm.chip_label.get_popup().get_item_text(i))");
  await gm.ask({ do: "m.dm.chip_label.show_popup()" });
  await wait(300);
  check((await menu()).join("|") === "hall|Greta (Ann)|Mikael (Mike)||Send the ticked to cave", "its menu: " + (await menu()).join("|"));
  const pick = async (text) => gm.ask({ do: `m.dm.chip_label.get_popup().id_pressed.emit(m.dm.chip_label.get_popup().get_item_id(range(m.dm.chip_label.get_popup().item_count).filter(func(i): return m.dm.chip_label.get_popup().get_item_text(i) == "${text}")[0]))` });
  await pick("Greta (Ann)");
  await wait(200);
  await gm.shot("1 menu");
  await pick("Send the ticked to cave");
  await gm.ask({ do: "m.dm.chip_label.get_popup().hide()" });
  await until(() => ann.see("m.load_name == 'cave' and m.load_state == ''"), "Ann is in the cave", 20);
  check((await mike.see("m.load_name")) === "hall" && (await mike.see("m.load_state")) === "", "Mike is still in the hall");
  await until(async () => /cave|this scene/.test(await gm.see("m.dm.chip_label.text")) && /hall \(1\)/.test(await gm.see("m.dm.chip_label.text")), "the top bar shows both: " + (await gm.see("m.dm.chip_label.text")));
  await gm.shot("2 both");
  await until(async () => !(await mike.see("m.others.has('p2')")) && !(await mike.see(`m.enemies.has("${dog}")`)), "Mike sees neither her nor her dog");
  await until(() => ann.see(`m.enemies.has("${dog}")`), "her dog came along");
  await until(() => ann.see(`m.riding.driving()`), "... and she still rides");
  check((await mike.see(`m.enemies.has("${foe}")`)) && !(await ann.see(`m.enemies.has("${foe}")`)), "the foe stayed in the hall");
  await wait(6500);
  check(await ann.see(`m.riding.driving()`) && sync.tokens.get(horse).flags.foundry3d.riders?.length === 1, "a while later too, and Foundry knows it: " + JSON.stringify(sync.tokens.get(horse).flags.foundry3d.riders));
  check((await bot.run(`creature("${dog}") === stateNow("cave").beings.get("${dog}")`)) === true, "nothing of the dog is left behind in the hall");

  // ---------- Each scene for itself ----------
  for (const l of Object.values(got)) l.length = 0;
  const here = async (type, user = "p1", other = "p2", more = () => true) => { await wait(400); return got[user].some((d) => d.type === type && more(d)) && !got[other].some((d) => d.type === type && more(d)); };
  const steps = async (g) => { for (let i = 0; i < 12; i++) { await g.ask({ do: "m.token.position.x += 0.3" }); await wait(100); } };
  await steps(mike);
  check(got.p2.every((d) => d.type !== "path") && Math.abs(await bot.run("sessions.get('p1').at.x") - (await mike.see("m.token.position.x"))) < 0.5, "Mike's steps stay in the hall");
  check(!got.gm.some((d) => d.type === "path"), "... not to the GM, who looks at the cave");
  await bot.run('runBlock(T.parseScript("WHEN player ENTERS\\nSAY \\"Drip\\"\\nSOUND bell").body, { sc: stateNow("cave"), trigger: { name: "T" }, key: "p:p2", who: { kind: "player", userId: "p2", name: "Greta" }, that: null, x: 0, z: 0, test: null, stopped: false, logic: stateNow("cave").logic })');
  check(await here("trigger-say", "p2", "p1") && await here("trigger-sound", "p2", "p1"), "a script in the cave speaks and sounds only there");
  await door("hall");
  check(await here("door-state"), "a door in the hall only there");
  bot.message({ from: "p2", to: "bot", type: "ping", scene: "cave", x: 1, y: 0, z: 1 }, "p2");
  check(await here("ping", "p2", "p1") && got.gm.some((d) => d.type === "ping"), "a ping in the cave only there, and at the GM's");
  check(await here("positions", "p1", "p2", (d) => d.scene === "hall") && await here("positions", "p2", "p1", (d) => d.scene === "cave"), "each hears only of who is with them");

  // ---------- A fight in the hall ----------
  bot.message({ from: "gm", to: "bot", type: "turn-start", scene: "hall", members: [{ userId: "p1" }, { userId: "p2" }, { id: foe }] }, "gm");
  await until(() => mike.see("m.turn_active"), "a fight in the hall");
  check(fight.order.map((o) => o.name).join() === "Mikael,Foe", "Greta isn't in it: " + fight.order.map((o) => o.name));
  check(!(await ann.see("m.turn_active")), "... and walks freely");
  // ---------- Ann leaves and comes back ----------
  games.p2.quit(); delete games.p2;
  game.users.get("p2").active = false; bot.user("p2", false);
  await wait(500);
  ann = await enter("p2", bot);
  await until(() => ann.see("m.joined and m.load_name == 'cave' and m.load_state == ''"), "Ann comes back into the cave", 30);
  check(JSON.stringify(JSON.parse(require("fs").readFileSync(path.join(require("./stand_in").tmp, "bot/current-scene.json"))).apart) === JSON.stringify({ [annActor.id]: "cave" }), "... and the bot would know it after a restart");
  // ---------- She goes back, into the fight ----------
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "hall", who: ["p2"] }, "gm");
  await until(() => ann.see("m.load_name == 'hall' and m.load_state == ''"), "Ann is sent back to the hall", 20);
  await until(() => mike.see("m.others.has('p2')"), "Mike sees her again");
  check((await mike.see("m.turn_active")) === true, "the fight goes on");
  check(await bot.run('stateNow("hall").doorOpen.size') === 1, "the hall is as it was");
  bot.message({ from: "gm", to: "bot", type: "turn-stop", scene: "hall" }, "gm");
  // ---------- One after the other: the last one takes the scene for newcomers along ----------
  for (const u of ["p2", "p1"]) { bot.message({ from: "gm", to: "bot", type: "scene-show", name: "cave", who: [u] }, "gm"); await until(() => games[u].see("m.load_name == 'cave' and m.load_state == ''"), u + " goes to the cave", 20); }
  await until(async () => (await bot.run("shownName()")) === "cave" && (await gm.see("m.dm.shown_scene")) === "cave", "it is the players' scene now");
  await until(async () => (await gm.see("m.dm.chip_label.text")) === "Players are on: this scene  ▾", "the top bar: " + (await gm.see("m.dm.chip_label.text")));
  // ---------- A big map: what is too far away to be seen isn't sent (seesMoving) ----------
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "plain" }, "gm");
  for (const u of ["p1", "p2"]) await until(() => games[u].see("m.load_name == 'plain' and m.load_state == ''"), u + " comes to the plain", 20);
  await gm.ask({ do: "m._open_scene('plain')" });
  await until(() => gm.see("m.dm.loaded_scene == 'plain' and m.load_state == ''"), "so does the GM", 20);
  const put = (id, x) => bot.message({ from: "gm", to: "bot", type: "player-move", userId: id, x, z: 0, y: 0, scene: "plain" }, "gm");
  put("p1", -120); put("p2", 0);
  await wait(1500);
  const walkDog = async (x) => { const from = await bot.run(`(({ x, z }) => [x, z, 0])(behave.where(stateNow("plain").beings.get("${dog}")))`); await bot.run(`behave.held(stateNow("plain"), "${dog}"); walkEnemy(stateNow("plain"), "${dog}", ${JSON.stringify(from)}, [[${x}, 3, 0]], 3)`); };
  for (const l of Object.values(got)) l.length = 0;
  await walkDog(60);
  await steps(ann);
  check(await here("path", "gm", "p1") && await here("enemy-path", "p2", "p1"), "Mike, far away, gets neither Ann's steps nor the dog's way");
  put("p1", 10);
  await wait(400);
  const screen = await mike.see(`[m.enemies["${dog}"]["node"].position.x, m.enemies["${dog}"]["node"].position.z]`), real = await bot.run(`behave.where(stateNow("plain").beings.get("${dog}"))`);
  check(Math.hypot(screen[0] - real.x, screen[1] - real.z) < 1.5, `beside them at once he sees the dog where it is: ${screen.map((n) => n.toFixed(1))} / ${real.x.toFixed(1)},${real.z.toFixed(1)}`);
  for (const l of Object.values(got)) l.length = 0;
  await steps(ann);
  check(got.p1.some((d) => d.type === "path") && !got.p2.some((d) => d.userId === "p2" && d.type === "path"), "... and gets Ann's steps, which she doesn't get back herself: " + ["p1", "p2"].map((u) => u + " " + got[u].filter((d) => d.type === "path").map((d) => d.userId + (d.led ? " led" : ""))));
  const [there, hers] = [await mike.see("m.others['p2']['node'].position.x"), await ann.see("m.token.position.x")];
  check(Math.abs(there - hers) < 1.5, `she is where she is: ${there.toFixed(1)} / ${hers.toFixed(1)}`);
  await wait(500);
  check(!errors.length, "no errors " + errors.splice(0).join(" "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `GROUPS: ${problems()} problem(s)` : "GROUPS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
