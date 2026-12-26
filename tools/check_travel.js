// Checks a trip along the road of a travel scene: the party walks by itself, players drift within
// the group, whoever nobody is in and friendly creatures come along, it stops and goes on, and
// who comes later joins the group. The whole rules bot and real games around a small stand-in for
// Foundry:
//   node tools/check_travel.js        (LOG=1: what they say; SHOTS=<folder>: pictures, in a window)
const { wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems, shots } = require("./stand_in");

const road = JSON.stringify({ format: 1, textures: [{ t: "dirt", s: 2, r: 0, c: "ffffff" }], sky: { k: "day" }, distance: { on: 1, d: 100 },
  travel: { on: 1, path: 0, w: 3, v: 1.2, spread: 4, dens: 5, reach: 20, seed: 3, clutter: [["x", 1, [["tree_gen", 1], ["rock", 1]]]] } });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(road));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error" && !/createDirectory/.test(d.message)) errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const sync = game.scenes.get("sync");
  const hero = (name, owner) => Actor.create({ name, type: "hero", ownership: { default: 0, [owner]: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: (await hero("Mike", "p1")).id });
  await game.users.get("p2").update({ character: (await hero("Nora", "p2")).id });
  let made = 0;
  const place = async (name, x, z, disposition) => {
    const a = await Actor.create({ id: String(++made).padStart(16, "A"), name, type: "monster", system: { hp: { value: 4, max: 4 } } });
    const [t] = await sync.createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950 + z * 100, elevation: 0, disposition, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
    return t.id;
  };
  const mule = await place("Mule", 1, 3, 1), wolf = await place("Wolf", 2, -3, -1), hermit = await place("Hermit", 6, -60, 1);

  const F = require("../rules-bot/foundry.js");
  require("../rules-bot/core.js").install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const turnOf = () => ({ tokenId: sync.tokens.find((t) => t.name === "Mike").id, name: "Mike" });
  F.combatStart = async () => ({ combatId: "c", roll: "" });
  F.combatState = async () => ({ round: 1, turn: 0, current: turnOf(), order: [turnOf()] });
  F.combatEnd = async () => {};

  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined"), "a player is in", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await until(() => mike.see("m.load_state == '' and m.view.road.on() and m.view.road.strips.size() > 3"), "the player sees the road", 40);
  await gm.ask({ do: "m.panels.open_window('dm.world')" });
  await until(() => gm.see("m.dm.travel_ui.play_box.is_visible_in_tree()"), "the GM has the walk's controls");
  // The clutter list and its window show every change at once.
  const ui = "m.dm.travel_ui", rows = () => gm.see(`${ui}._list._items.get_root().get_children().map(func(r): return [r.get_text(0), r.get_text(1)])`);
  const there = () => gm.see("m.view.travel['clutter'].map(func(e): return [e[0], e[1]])");
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: `${ui}._clutter.pressed.emit()` });
  const rowsAre = (n, text) => until(async () => (await rows()).length === n && (await there()).length === n, text, 3);
  await rowsAre(1, "the clutter window shows the list");
  for (const [kind, n] of [["bush", 2], ["fern", 3]]) {
    await gm.ask({ do: `m.dm.set("prop_kind", "${kind}")` });
    await gm.ask({ do: `${ui}._list.add.emit(${ui}._clutter)` });
    await gm.ask({ do: `${ui}._menu.index_pressed.emit(0)` });
    await gm.ask({ do: `${ui}._menu.hide()` });
    await rowsAre(n, "one more shows at once: " + kind);
  }
  await gm.ask({ do: `${ui}._list._on_often(${ui}._list._items, ${ui}._list._items.get_root().get_child(1), 7.0)` });
  await until(async () => (await there())[1][1] === 7 && (await rows())[1][1] === "7", "How often counts at once", 3);
  await wait(1000); // (quick changes are one undo step)
  await gm.ask({ do: `${ui}._list._items.button_clicked.emit(${ui}._list._items.get_root().get_child(2), 3, 0, 1)` });
  await rowsAre(2, "taking one out shows at once");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await rowsAre(3, "undo too");
  await gm.ask({ do: `${ui}._list.hide()` });
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  // Somebody who has gone: their character stays with the party.
  const nora = await enter("p2", bot);
  await until(() => nora.see("m.joined and m.load_state == ''"), "another player is in", 40);
  await bot.run('sendAllToSpawn(stateNow("hall"), new Map(), [...sessions.values()])');
  await wait(500);
  const p1 = await mike.see("[m.token.position.x, m.token.position.z]"), p2 = await nora.see("[m.token.position.x, m.token.position.z]");
  check(Math.hypot(p1[0] - p2[0], p1[1] - p2[1]) > 0.8 && Math.abs(p1[0]) < 1.5 && Math.abs(p2[0]) < 1.5, "side by side on the road when the scene is shown");
  await nora.quit();
  delete games.p2;
  game.users.get("p2").active = false;
  await bot.run('onUserConnection("p2", false)');
  errors.length = 0;

  const me = (g = mike) => g.see("[m.token.position.x, m.token.position.z]");
  const middle = () => bot.run('travel.middle(stateNow("hall"))');
  const spot = (key) => bot.run(`(() => { const s = sessions.get("${key}"); return [(s.at || s.position).x, (s.at || s.position).z]; })()`);
  const beast = (id, g = gm) => g.see(`(func(p): return [p.x, p.z]).call(m.enemies["${id}"]["node"].position)`);
  const press = () => gm.ask({ do: "m.dm.travel_ui._go.pressed.emit()" });

  const from = await me();
  await press();
  await until(() => mike.see("true and m._travels()"), "Set off: the player walks along");
  await wait(6000);
  let at = await me(), s = await middle();
  check(at[1] < from[1] - 5, `he gets on by himself (${(from[1] - at[1]).toFixed(1)} squares in 6 s)`);
  check(Math.abs(at[1] + s) <= 4.6, `he is with the group (${(at[1] + s).toFixed(1)} from its middle)`);
  check(Math.abs((await spot("p2"))[1] + s) < 4.6, "the character nobody is in comes along");
  check(Math.abs((await gm.see('m.others["p2"]["node"].position.z')) + s) < 6, "... as the GM sees it");
  check(Math.abs((await gm.see('m.others["p1"]["node"].position.z')) - at[1]) < 3, "the GM sees the player walk");
  check((await gm.see('m.others["p1"]["node"].current')) !== (await gm.see('m.others["p1"]["node"]._clip("idle")')), "... with the walking animation");
  check(Math.abs((await beast(mule))[1] + s) < 8, "the friendly creature comes along");
  check(Math.abs((await beast(wolf))[1] + 3) < 0.1 && Math.abs((await beast(hermit))[1] + 60) < 0.1, "a hostile one and one farther along the road stay");
  if (shots) { await mike.shot("travel-player"); await gm.shot("travel-gm"); }

  // The GM's view, lost somewhere, back to the party, and along with it.
  await gm.ask({ do: "m.dm.set('focus', Vector3(900, 0, 700))" });
  await gm.ask({ key: "P" });
  await wait(2500);
  check(Math.abs((await gm.see("m.dm.focus.z")) + (await middle())) < 6 && Math.abs(await gm.see("m.dm.focus.x")) < 4, "the GM's view finds the party and goes along (key P)");

  // Within the group: keys, also while a window with a text box has them.
  const hold = (key, on) => mike.ask({ do: `Input.${on ? "action_press" : "action_release"}('${key}')` });
  const off = async () => (await me())[1] + (await mike.see("m.view.road.trip['s']"));
  await mike.ask({ do: "m.token.rotation.y = 0.0" });
  const o1 = await off();
  await hold("move_forward", true); await wait(2000); await hold("move_forward", false);
  const o2 = await off();
  check(o2 < o1 - 0.5 && o2 > o1 - 2.5, `forward: a little ahead (${(o1 - o2).toFixed(1)})`);
  await hold("move_forward", true); await wait(9000); await hold("move_forward", false);
  check((await off()) > -4.3, "... but not out of the group: " + (await off()).toFixed(1));
  await hold("move_back", true); await wait(4000); await hold("move_back", false);
  const o3 = await off();
  check(o3 > -2.5, `back: slower (${o3.toFixed(1)})`);
  const x1 = (await me())[0];
  await hold("strafe_left", true); await wait(1500); await hold("strafe_left", false);
  check((await me())[0] < x1 - 0.5, "sideways");
  await hold("strafe_left", true); await wait(5000); await hold("strafe_left", false);
  check((await me())[0] > -2.1, "... but not into the woods");

  // Every window a player can open: the walk goes on, on every screen.
  const others = () => gm.see('m.others["p1"]["node"].position.z');
  const goesOn = async (name, open, shut, up) => {
    await mike.ask({ do: open });
    await until(() => mike.see(up), `${name}: open`, 5);
    await wait(700);
    const a = await me(), g = await others(), t = Date.now();
    await wait(2500);
    const b = await me(), h = await others(), far = 1.2 * (Date.now() - t) / 1000;
    check(a[1] - b[1] > far * 0.6 && Math.abs(await off()) < 4.8 && g - h > far * 0.5, `${name}: he walks on with the group (${(a[1] - b[1]).toFixed(1)} squares, ${(g - h).toFixed(1)} as the GM sees it)`);
    if (shots) await mike.shot("travel-" + name.replace(/ /g, "-"));
    await mike.ask({ do: shut });
    await wait(200);
  };
  await mike.ask({ do: "m.token.rotation.y = 1.4" }); // (looks aside: the figure walks along the road all the same)
  await goesOn("character editor", "m._open_window('look')", "m._close_look_editor()", "m.look_editor.is_open() and m.preview != null and m.preview.model != null");
  await mike.ask({ do: "m._open_window('look')" });
  await wait(1500);
  check(await mike.see("absf(m.preview.position.z - m.token.position.z) < 0.3 and m.preview.current != m.preview._clip('idle') and absf(m.preview.rotation.y) < 1.1"), "... the figure in the editor walks too");
  check(await mike.see("(func(q): return not m.camera.is_position_behind(m.preview.position) and Rect2(Vector2.ZERO, m.get_viewport().get_visible_rect().size).has_point(q)).call(m.camera.unproject_position(m.preview.position + Vector3(0, 0.6, 0)))"), "... and stays in the picture");
  const took = await mike.see("(func(t): m.look_camera.set('_key', []); m.look_camera._place(0.016); return (Time.get_ticks_usec() - t) / 1000.0).call(Time.get_ticks_usec())");
  check(took < 6, `... following him costs little (${took} ms)`);
  await mike.ask({ do: "m.look_editor._set_num('height', 70.0)" });
  await goesOn("colours and sizes while walking", "m.look_editor._randomize()", "m.look_editor._randomize()", "m.look_editor.is_open()");
  await goesOn("own pictures", "m.look_editor.kinds._pictures.open(m.look_editor.panel, '', '', func(_p): pass)", "m.look_editor.kinds._pictures.hide()", "m.look_editor.kinds._pictures.visible");
  await mike.ask({ do: "m._close_look_editor()" });
  check(await mike.see("m.preview == null or not m.look_editor.is_open()"), "closed again");
  for (const [id, up, shut] of [["sheet", "m.sheet.is_open()", "m.sheet.close()"], ["roll_log", "m.roll_log.is_open()", "m.roll_log.close()"], ["handouts", "m.handouts.is_open()", "m.handouts.close()"],
    ["animate", "m.acts_menu.visible", "m.acts_menu.hide()"], ["macros", "m.macro_editor.is_open()", "m.macro_editor.close()"], ["characters", "m.char_creator.is_open()", "m.char_creator.close()"],
    ["help", "m.panels.help_open()", "m.panels.toggle_help()"], ["hud", "m.hud.editor.is_open()", "m.hud.editor.close()"]])
    await goesOn(id, `m._open_window('${id}')`, shut, up);
  await goesOn("Game menu", "m.settings.open_menu()", "m.settings.close_menu()", "true");
  await goesOn("Settings", "m.settings.open()", "m.settings.close()", "m.settings.is_open()");
  await mike.ask({ do: "m._open_window('sheet')" });
  await goesOn("sheet editor", "m.sheet.open_own_edit()", "m.sheet.edit.close()", "m.sheet.edit.is_open()");
  await mike.ask({ do: "m.sheet.close()" });
  await mike.ask({ do: "m.token.rotation.y = 0.0" });

  // Stopped: everybody stands and walks as usual. Then on again.
  await press();
  await until(async () => !(await mike.see("true and m._travels()")), "Stop: he stands");
  await wait(1500);
  at = await me();
  const mu = await beast(mule), no = await spot("p2");
  await wait(1500);
  const went = [(await me())[1] - at[1], (await beast(mule))[1] - mu[1], (await spot("p2"))[1] - no[1]];
  check(went[0] === 0 && Math.abs(went[1]) < 0.05 && went[2] === 0, "nobody moves on" + (went.some((x) => x) ? " " + went : ""));
  s = await middle();
  await press();
  await until(() => mike.see("true and m._travels()"), "it goes on");
  check(Math.abs((await middle()) - s) < 6, "from where they stood");

  // Stopped, and they run off in all directions: Set off brings them back first.
  await press();
  await until(async () => !(await mike.see("true and m._travels()")), "stopped once more");
  const camp = await middle(), dog = await place("Dog", 1, -camp, 1);
  await bot.run(`foundry(({ id }) => game.scenes.get("sync").tokens.get(id).actor.update({ ownership: { default: 0, p1: 3 } }), { id: "${dog}" })`);
  await until(() => bot.run(`!!stateNow("hall").beings.get("${dog}")?.owners?.length && behave.isFollowing(stateNow("hall").beings.get("${dog}"))`), "he has a dog now");
  await bot.run(`(() => { const sc = stateNow("hall"); placeBeing(sc, "p:p1", { x: 45, z: ${-camp - 30}, y: 0 }); placeBeing(sc, "p:p2", { x: -70, z: ${-camp + 25}, y: 0 }); placeBeing(sc, "e:${dog}", { x: 60, z: ${-camp + 90}, y: 0 }); })()`);
  await until(async () => (await me())[0] === 45, "he is far off in the woods");
  await press();
  await until(() => mike.see("true and m._travels()"), "Set off again");
  await wait(1000);
  s = await middle();
  const spots = [await me(), await spot("p2"), await bot.run(`(({ x, z }) => [x, z])(behave.where(stateNow("hall").beings.get("${dog}")))`)];
  check(spots.every((p) => Math.abs(p[0]) <= 2.1 && Math.abs(p[1] + s) < 6), "both characters and the dog are on the road at once: " + JSON.stringify(spots) + " middle " + -s);
  check(Math.hypot(spots[0][0] - spots[1][0], spots[0][1] - spots[1][1]) > 0.7, "... not in one another");
  check(Math.abs(await gm.see('m.others["p1"]["node"].position.x')) < 2.1, "... on the GM's screen too");

  // Far along: Foundry has them there too, and who comes joins the group.
  await bot.run('(() => { const t = stateNow("hall").trip; t.s += 5000; t.told = 0; })()');
  await until(async () => (await middle()) > 5000 && (await mike.see("m.view.road.trip['s']")) > 5000, "far along the road");
  await until(async () => Math.abs(await off()) < 5, "who is far behind catches up", 30);
  await wait(2500);
  s = await middle();
  const token = sync.tokens.find((t) => t.name === "Mike");
  check(Math.abs((token.y + 50 - 5000) / 100 + s) < 8, "Foundry's token is there: " + (token.y + 50 - 5000) / 100 + " " + -s);
  check(await mike.see("m.view.road.strips.has(floori(m.camera.global_position.z / 24.0))"), "with scenery around");
  const again = await enter("p2", bot);
  await until(() => again.see("m.joined and m.load_state == ''"), "the other player comes back", 40);
  await until(async () => Math.abs((await me(again))[1] + (await middle())) < 5, "... and walks with the group");
  check((await again.see("m.view.road.plan(-10)")).toString() === (await mike.see("m.view.road.plan(-10)")).toString(), "both see the same scenery");

  // Another speed, a fight.
  await gm.ask({ do: "m.dm.travel_ui._speed.set_value(3.0)" });
  await until(() => mike.see("is_equal_approx(m.view.road.trip['v'], 3.0)"), "another speed");
  await bot.run('startTurnMode("hall", "test", [...sessions.values()].map((s) => s.tokenId))');
  await until(async () => !(await mike.see("true and m._travels()")), "a fight stops them");
  await press();
  await until(() => errors.some((e) => /fight/.test(e)), "they can't set off in a fight");
  await bot.run('stopTurnMode("hall")');
  errors.splice(0, errors.length, ...errors.filter((e) => !/fight/.test(e)));
  await press();
  await until(() => mike.see("true and m._travels()"), "afterwards they can");

  // Players set off themselves, if the GM lets them.
  await press();
  await until(async () => !(await mike.see("true and m._travels()")), "stopped");
  check(!(await mike.see("true and m._may_set_off()")), "a player can't set off by himself");
  await mike.ask({ do: "m._send({'type': 'travel-set', 'on': true, 'scene': 'hall'})" });
  await until(() => errors.some((e) => /The GM says when/.test(e)), "nor by a message");
  errors.length = 0;
  await gm.ask({ do: "m.dm.travel_ui._players.set_pressed(true)" });
  await until(() => mike.see("true and m._may_set_off()"), "the GM lets players do it");
  await until(() => gm.see("m.dm.travel_ui._players.button_pressed and m.view.road.trip['p']"), "... and the tick stays");
  await wait(300);
  if (shots) await mike.shot("travel-hint");
  await mike.ask({ key: "O" });
  await until(() => mike.see("true and m._travels()"), "with the key he sets off");
  await until(() => gm.see("m.dm.travel_ui._go.text == 'Stop'"), "the GM can stop it");
  await mike.ask({ do: "m._send({'type': 'travel-set', 'on': false, 'scene': 'hall'})" });
  await until(() => errors.some((e) => /The GM says when/.test(e)), "a player can't");
  errors.length = 0;
  await gm.ask({ do: "m.dm.travel_ui._players.set_pressed(false)" });
  await until(() => mike.see("not m.view.road.trip['p']"), "the GM takes it back");
  check(!errors.length, "no error messages" + (errors.length ? ": " + errors.join(" / ") : ""));
  console.log(problems() ? problems() + " problems" : "All fine.");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
