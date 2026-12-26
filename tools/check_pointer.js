// Checks pings and measuring in the real game, with the mouse: the GM and a player, with the whole
// rules bot around a small stand-in for Foundry. Needs a screen (SHOTS = where its pictures go):
//   SHOTS=<folder> node tools/check_pointer.js        (LOG=1: what they say)
const { wait, check, until, Actor, relay, newWorld, files, server, shots, startBot, startGame, problems } = require("./stand_in");

const room = () => JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], props: [["crate", -4, 0, 0, 2, -1]], spawn: [3, 2, 0] });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json", "worlds/w/foundry3d-scenes/cave.json"]) files.set(f, Buffer.from(room()));
if (!process.env.LOG) console.warn = console.error = () => {};
if (!shots) { console.log("Needs a screen: set SHOTS=<folder>."); process.exit(1); }
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const hero = await Actor.create({ name: "Gret", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: hero.id });
  game.users.get("p1").color = { css: "#3388ff" };
  game.users.get("gm").color = "#cc2222";
  const beast = await Actor.create({ name: "Goblin", type: "monster", system: { hp: { value: 4, max: 4 } } });
  await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: beast.id, width: 1, x: 5000, y: 4700, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + beast.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  await gm.ask({ size: [1920, 1080] }); // (smaller, the windows cover the spots it clicks)
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  await mike.ask({ size: [1280, 800] });
  const open = async (name) => { await gm.ask({ do: `m._open_scene('${name}')` }); await until(() => gm.see(`m.dm.loaded_scene == '${name}' and m.load_state == ''`), `the GM has ${name} open`, 20); };
  await open("hall");
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await until(() => gm.see("m.enemies.size() == 1 and m.others.size() == 1"), "the GM sees everybody");

  const P = "m.pointer";
  const at = async (g, x, y, z) => { const p = await g.see(`(func(v): return [v.x, v.y]).call(m.camera.unproject_position(Vector3(${x}, ${y}, ${z})))`); return p.map(Math.round); };
  const pings = (g) => g.see(`${P}._pings.map(func(p): return [p["at"].x, p["at"].y, p["at"].z, p["name"], p["color"].to_html(false)])`);
  const none = async () => { for (const g of [gm, mike]) await g.ask({ do: `${P}._pings = []` }); };
  const near = (p, x, y, z, d = 0.1) => p && Math.hypot(p[0] - x, p[1] - y, p[2] - z) < d;

  // Pings.
  const spot = await at(gm, 2, 0, -3);
  await gm.ask({ mouse: { at: [spot] } });
  await wait(900);
  check(!(await pings(gm)).length, "a click is no ping");
  await gm.ask({ mouse: { at: [spot], up: false } });
  await until(async () => (await pings(mike)).length === 1, "the GM holds the button still: the player sees a ping", 4);
  await gm.ask({ mouse: { at: [spot], held: true } });
  let p = await pings(mike);
  check(near(p[0], 2, 0, -3) && p[0][3] === "GM" && p[0][4] === "cc2222", "... at that spot, as the GM, in their colour: " + JSON.stringify(p[0]));
  check((await pings(gm)).length === 1, "... and so does the GM");
  await mike.ask({ do: "m.token.rotation.y = PI; m._update_camera()" });
  await wait(200);
  await mike.shot("ping_behind");
  await mike.ask({ do: "m.token.rotation.y = 0.2; m._update_camera()" });
  await mike.shot("ping_player");
  await until(async () => !(await pings(mike)).length, "a ping goes away", 8);
  const drag = [await at(gm, -2, 0, -5), await at(gm, 2, 0, -1)];
  await gm.ask({ mouse: { at: drag } });
  await wait(700);
  const foeAt = await gm.see("(func(v): return [v.x, v.y, v.z]).call(m.enemies.values()[0]['node'].position)");
  check(!(await pings(gm)).length, "a box pings nothing");

  await mike.ask({ mouse: { at: [[640, 560]], button: "middle" } });
  await until(async () => (await pings(gm)).length === 1, "a player's middle click: the GM sees a ping", 4);
  p = await pings(gm);
  check(p[0][3] === "Gret (Mike)" && p[0][4] === "3388ff" && Math.abs(p[0][1]) < 0.05, "... with the character's name and the player's: " + JSON.stringify(p[0]));
  await gm.shot("ping_gm");
  await none();
  await mike.ask({ key: "B" });
  await until(async () => (await pings(gm)).length === 1, "a player's key does the same", 4);
  await none();
  await gm.ask({ mouse: { at: [spot], button: "none", up: false } }).catch(() => {});
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ key: "B" });
  await until(async () => (await pings(mike)).length === 1, "so does the GM's, in Scene mode too", 4);
  await none();
  await open("cave");
  await gm.ask({ key: "B" });
  await until(async () => (await pings(gm)).length === 1, "a ping in another scene shows there", 4);
  await wait(300);
  check(!(await pings(mike)).length, "... and not to players who are elsewhere");
  await open("hall");

  // The GM as somebody else: only that name, and a creature's only once it is shown.
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  const goblin = game.scenes.get("sync").tokens.contents.find((t) => t.flags.foundry3d.enemy);
  const pingAs = async (want, sees, text) => {
    await gm.ask({ do: `m._send(${JSON.stringify({ type: "possess", ...want })})` });
    await until(() => gm.see("m.possessing and m.load_state == ''"), text, 20);
    await wait(500);
    await gm.ask({ do: "if m.warn_dialog != null: m.warn_dialog.hide()" }); // (its player is there too)
    await gm.ask({ mouse: { at: [[640, 560]], button: "middle" } });
    await until(async () => (await pings(mike))[0]?.[3] === sees, `... and pings as "${sees}": ` + JSON.stringify(await pings(mike)), 4);
    await gm.shot("ping_as");
    await none();
    await gm.ask({ do: "m._send({'type': 'unpossess'})" });
    await until(async () => gm.see("not m.possessing and m.load_state == '' and m.view.props.size() == 1"), "... and stops", 6);
  };
  await pingAs({ userId: "p1" }, "Gret", "the GM plays the player's character");
  const show = (on) => gm.ask({ do: `m._send({'type': 'enemy-names', 'ids': ['${goblin.id}'], 'scene': 'hall', 'on': ${on}})` });
  await show(true);
  await until(() => mike.see("m.enemies.values()[0]['name'] == 'Goblin'"), "the GM shows a creature's name", 5);
  await pingAs({ tokenId: goblin.id }, "Goblin", "the GM plays a creature whose name players know");
  await show(false);
  await until(() => mike.see("m.enemies.values()[0]['name'].begins_with('Unknown')"), "the GM hides its name", 5);
  await pingAs({ tokenId: goblin.id }, "Unknown Creature", "the GM plays it again");
  await gm.ask({ mouse: { at: [spot], up: false } });
  await until(async () => (await pings(mike))[0]?.[3] === "GM", "and back above the map it is the GM", 4);
  await gm.ask({ mouse: { at: [spot], held: true } });
  await none();

  // Measuring. A square is 1.5 m.
  const length = (g) => g.see(`${P}.metres(${P}.line[0], ${P}.line[1]) if ${P}.line.size() == 2 else ""`);
  for (const scene of [true, false]) {
    await gm.ask({ do: `m.dm._set_edit_mode(${scene})` });
    await gm.press("Measure");
    const a = await at(gm, 2, 0, -1), b = await at(gm, 6, 0, 2);
    const undo = await gm.see("m.dm.undo_stack.size() if 'undo_stack' in m.dm else 0");
    await gm.ask({ mouse: { at: [a] } });
    await gm.ask({ mouse: { at: [b] } });
    const got = await length(gm);
    check(Math.abs(parseFloat(got) - 7.5) < 0.12, `${scene ? "Scene" : "Play"} mode, click and click: 4 and 3 squares are ${got}`);
    await gm.shot("measure_" + (scene ? "scene" : "play"));
    await gm.ask({ mouse: { at: [b, a] } });
    check(Math.abs(parseFloat(await length(gm)) - 7.5) < 0.12, "... and by dragging");
    check((await gm.see("m.dm.undo_stack.size() if 'undo_stack' in m.dm else 0")) === undo, "... which changes nothing in the scene");
    await gm.ask({ key: "Escape" });
    check((await gm.see(`${P}.line.size() == 0 and ${P}.on()`)), "Esc takes the line away");
    await gm.ask({ key: "Escape" });
    check(!(await gm.see(`${P}.on()`)), "... and then the tool");
  }
  await gm.ask({ key: "U" });
  check(await gm.see(`${P}.on()`), "the key picks the tool");
  const top = await gm.see("m.view.surface_hit(Vector3(-4, 5, 0), Vector3.DOWN)['position'].y");
  const c = await at(gm, -4, top, 0), d = await at(gm, 2, 0, -1), foe = await at(gm, foeAt[0], 0.5, foeAt[2]);
  await gm.ask({ mouse: { at: [c, d] } });
  const slant = 1.5 * Math.hypot(6, top, 1);
  check(top > 0.5 && Math.abs(parseFloat(await length(gm)) - slant) < 0.15, `heights count: from the top of a crate ${await length(gm)}, ${slant.toFixed(2)} m expected`);
  await gm.ask({ mouse: { at: [foe] } });
  check(near(await gm.see(`[${P}.line[0].x, ${P}.line[0].y, ${P}.line[0].z]`), ...foeAt, 0.02), "a creature counts from where it stands");
  await gm.ask({ mouse: { at: [d], button: "right" } });
  check(await gm.see(`${P}.line.is_empty() and ${P}.on()`), "a right click takes the line away");

  await mike.ask({ key: "U" });
  await wait(300);
  check(await mike.see(`${P}.on()`) && (await mike.see("m.hud.hint_label.text")).startsWith("Measuring"), "a player measures with the key: " + (await mike.see("m.hud.hint_label.text")));
  await mike.ask({ do: "m.token.rotation.y = 0.0; m.look_pitch = -0.4; m._update_camera()" });
  await mike.shot("measure_from_me");
  await mike.ask({ mouse: { at: [[500, 560]] } });
  await mike.ask({ do: "m.token.rotation.y = 0.5; m.look_pitch = -0.25; m._update_camera()" });
  await mike.ask({ mouse: { at: [[500, 560]] } });
  const own = await mike.see(`${P}.line[0].distance_to(${P}.line[1]) * 1.5`);
  check(own > 0.3 && Math.abs(parseFloat(await length(mike)) - own) < 0.06, "... click and click: " + (await length(mike)));
  check(await mike.see("m.my_targets.is_empty()"), "... without taking a target");
  await mike.shot("measure_player");
  await mike.ask({ key: "U" });
  check(!(await mike.see(`${P}.on()`)), "... and the key again ends it");
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `POINTER: ${problems()} problem(s)` : "POINTER: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
