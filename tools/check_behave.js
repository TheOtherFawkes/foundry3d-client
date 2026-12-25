// Checks creatures that move by themselves (wander, patrol, flee) and the distances triggers watch:
// the script lines, the GM's controls in Selection, and what the GM and a player see of it.
// The whole rules bot and two real games around a small stand-in for Foundry:
//   node tools/check_behave.js        (LOG=1: what they say; ONLY=script|controls|crowd; SHOTS=<folder>: pictures, in a window)
const path = require("path");
const { root, wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems, shots } = require("./stand_in");
const T = require(path.join(root, "rules-bot/triggers.js"));
const only = process.env.ONLY || "";
const crowd = Number(process.env.CROWD || 150);

// ---------- The script lines ----------
const parses = (s) => { try { return T.parseScript(s); } catch (e) { return e.message; } };
for (const s of ['WHEN player ENTERS\nIF NOT passed\nMOVE "Cart" TO 1 2 SPEED 3\nEND', 'WHEN "Bob" LEAVES\nPATROL "Guard" 1 2, 3 4 PINGPONG WAIT 2 STRAIGHT\nHALT "Guard"', "WHEN scene STARTS\nONCE\nSAY \"hm\"",
  'WHEN player WITHIN 3 OF "Goblin"\nSAY "x"', 'WHEN "Goblin" BEYOND 4.5 OF "Idol"\nONCE EACH\nFLEE THAT', 'WHEN anyone ENTERS\nIF NOT "Goblin" WITHIN 2 OF "Idol" AND chance 50\nEND'.replace(" AND chance 50", ""),
  'WHEN enemy ENTERS\nIF BEYOND 2 OF "Idol"\nWANDER "A" WITHIN 3 OF -1 2 SPEED 2 WAIT 0 STRAIGHT\nELSE\nFLEE "A" FROM "Mike" WITHIN 4 SPEED 5 SEEN\nFLEE "A" STOP\nEND']) check(typeof parses(s) === "object", "reads: " + s.replace(/\n/g, " / "));
for (const s of ['WHEN player WITHIN OF "A"', "WHEN player WITHIN 3 OF THAT", 'WHEN player WITHIN -1 OF "A"', 'WHEN player ENTERS\nWANDER Goblin', 'WHEN player ENTERS\nFLEE "A" FROM']) check(typeof parses(s) === "string", "says what is wrong: " + parses(s));

// Two halves with a way through at the south end; a stone idol in the east.
const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-15, -7], [15, -7], [15, 7], [-15, 7]], h: 2.5 }], lines: [{ a: [0, -7], b: [0, 4], h: 2.5, w: -1 }],
  props: [["statue", 12, -5, 0, 1, -1, -1, -1, 0, "Idol"]], spawn: [-13, 5, 0] });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(hall));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [], sent = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    sent[d.type] = (sent[d.type] || 0) + 1;
    if (d.type === "error" && !/createDirectory/.test(d.message)) errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const sync = game.scenes.get("sync");
  let writes = 0;
  const update = sync.updateEmbeddedDocuments;
  sync.updateEmbeddedDocuments = async (...a) => { writes++; return update(...a); };
  const mikeActor = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: mikeActor.id });
  let made = 0;
  const place = async (name, x, z, more = {}) => {
    const a = await Actor.create({ id: String(++made).padStart(16, "A"), name, type: "monster", system: { hp: { value: 4, max: 4 } } });
    const [t] = await sync.createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950 + z * 100, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0, ...more } } }]);
    return t.id;
  };
  const goblin = await place("Goblin 1", 5, 0), goblin2 = await place("Goblin 2", 8, 0), guard = await place("Guard", -8, -4);

  // As much of a fight as this needs: one who has the turn.
  const F = require(path.join(root, "rules-bot/foundry.js"));
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const turnOf = () => ({ tokenId: game.scenes.get("sync").tokens.find((t) => t.name === "Mike").id, name: "Mike" });
  globalThis.fightTurn = turnOf;
  F.combatStart = async () => ({ combatId: "c", roll: "" });
  F.combatState = async () => ({ round: 1, turn: 0, current: globalThis.fightTurn(), order: [globalThis.fightTurn()] });
  F.combatEnd = async () => {};
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await until(async () => (await gm.see("m.enemies.size()")) === 3, "the GM sees everybody");
  errors.length = 0;

  const at = (id, g = gm) => g.see(`(func(p): return [p.x, p.z]).call(m.enemies["${id}"]["node"].position)`);
  const apart = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const doing = (id) => bot.run(`stateNow("hall").beings.get("${id}")?.doing || ""`);
  const doingIs = (id, want, text, s = 6) => until(async () => [].concat(want).includes(await doing(id)), text, s);
  // Where Mike is: his own game says so, as if he had walked.
  let me = [-13, 5];
  const walk = async (x, z) => { // steps of a quarter square, ten a second
    const n = Math.max(1, Math.ceil(apart(me, [x, z]) / 0.6)), from = me;
    for (let i = 1; i <= n; i++) {
      me = [from[0] + ((x - from[0]) * i) / n, from[1] + ((z - from[1]) * i) / n];
      await mike.ask({ do: `m.token.position = Vector3(${me[0]}, 0, ${me[1]})` });
      bot.message({ from: "p1", to: "bot", type: "move", scene: "hall", x: me[0], z: me[1], path: [[me[0], me[1], 0, 0]] });
      await wait(80);
    }
  };
  const logic = (scripts, live = false) => bot.run(`setLogic(stateNow("hall"), { triggers: ${JSON.stringify(scripts.map((script, i) => ({ id: "t" + i, name: "T" + i, cells: [], script })))}, checkpoints: [{ name: "gate", x: 0, z: 6, y: 0 }] }, ${live})`);
  const says = () => relay.filter((r) => r.d.type === "trigger-say").map((r) => r.d.text);
  const said = (text) => says().filter((t) => t === text).length;
  const line = (l) => bot.run(`runBlock(T.parseScript(${JSON.stringify("WHEN player ENTERS\n" + l)}).body, { sc: stateNow("hall"), trigger: { name: "T" }, key: "p:p1", who: { kind: "player", userId: "p1", name: "Mike" }, that: null, x: 0, z: 0, test: null, stopped: false, logic: stateNow("hall").logic })`);
  const tour = async (id, ms, g = gm) => { const out = []; for (const end = Date.now() + ms; Date.now() < end; await wait(100)) out.push(await at(id, g)); return out; };
  const span = (l) => Math.max(...l.map((p) => apart(p, l[0])));
  const teleported = (id, x, z) => bot.run(`(async () => { await foundry(F.enemyMove, { sceneId: syncSceneId, id: "${id}", x: ${x}, z: ${z}, rot: 0 }); behave.put(stateNow("hall"), "${id}", { x: ${x}, z: ${z}, y: 0 }); await broadcastPositions(); })()`);

  const fight = (on) => bot.run(on ? 'startTurnMode("hall", "test", [...sessions.values()].map((s) => s.tokenId))' : 'stopTurnMode("hall")');

  if (!only || only === "script") {
    // ---------- Distances ----------
    logic(['WHEN player WITHIN 3 OF "Goblin 1"\nSAY "near"', 'WHEN player BEYOND 6 OF "Goblin 1"\nSAY "far"', 'WHEN player WITHIN 2.5 OF "Idol"\nONCE\nSAY "idol"', 'WHEN player WITHIN 2 OF "gate"\nSAY "gate"',
      'WHEN "Goblin" WITHIN 3 OF "Mike"\nSAY "both ways"', 'WHEN "Mike" WITHIN 3 OF "Goblin 2"\nIF player WITHIN 3 OF THAT\nSAY "that"\nEND\nIF BEYOND 50 OF "Idol"\nSAY "wrong"\nEND\nIF NOT "Goblin 2" WITHIN 50 OF "Idol"\nSAY "wrong"\nEND\nIF WITHIN 50 OF "Nobody"\nSAY "wrong"\nELSE\nSAY "nobody"\nEND']);
    await wait(700);
    check(!says().length, "nothing goes off before anybody moves");
    await walk(0, 6);
    await until(() => said("gate") === 1, "WITHIN of a checkpoint");
    await walk(2.6, 1);
    await until(() => said("near") === 1, "WITHIN of a creature");
    check(apart(me, await at(goblin)) <= 3.01, "... and not before");
    await until(() => said("both ways") === 1, "a group's name stands for each of them, creatures can be WHO too");
    await walk(8, 2);
    await until(() => said("that") === 1 && said("nobody") === 1, "IF WITHIN, BEYOND, NOT, THAT, a name nobody has");
    check(!said("wrong") && !said("far"), "... no wrong branch, and not beyond yet");
    // It moves along: the creature goes away from him.
    await line('MOVE "Goblin 1" TO 13 5 SPEED 3');
    await walk(3, 2);
    await until(() => said("far") === 1, "BEYOND goes off as the creature walks away");
    const before = said("near");
    await line('MOVE "Goblin 1" TO 3.5 2 SPEED 4');
    await until(() => said("near") === before + 1, "WITHIN goes off when the creature comes to him", 8);
    await doingIs(goblin, "", "MOVE ends");
    // An object that glides.
    await line('MOVE "Idol" TO 3 4 SPEED 5');
    await until(() => said("idol") === 1, "WITHIN of an object that glides to him", 8);
    await line('MOVE "Idol" TO 12 -5 SPEED 20');
    await wait(1200);
    await line('MOVE "Idol" TO 3 4 SPEED 20');
    await wait(1500);
    check(said("idol") === 1, "ONCE: only once");
    check(!errors.length, "no errors " + errors.splice(0).join(" "));

    // ---------- Wander ----------
    logic([]);
    await walk(-5, 5);
    await walk(-13, 5);
    await line('WANDER "Goblin 2" WITHIN 3 OF 8 0 SPEED 3 WAIT 0.3');
    let seen = await tour(goblin2, 9000);
    check(seen.slice(20).every((p) => apart(p, [8, 0]) < 3.2), "WANDER stays in its area: " + Math.max(...seen.slice(20).map((p) => apart(p, [8, 0]))).toFixed(2));
    check(span(seen) > 1.5, "... and goes about: " + span(seen).toFixed(2));
    check(apart(await at(goblin2), await at(goblin2, mike)) < 0.6, "... in the same place on the player's screen");
    check(seen.filter((p, i) => i && apart(p, seen[i - 1]) < 0.01).length > 5, "... with pauses");
    await line('WANDER "Goblin 1" WITHIN 6 OF 1 0 SPEED 4 WAIT 0');
    seen = await tour(goblin, 9000);
    check(!seen.some((p, i) => i && p[0] * seen[i - 1][0] < 0 && p[1] < 3.8), "... never through the wall");
    await line('HALT "Goblin"');
    await wait(500);
    check(span(await tour(goblin, 1500)) < 0.05 && span(await tour(goblin2, 1500)) < 0.05, "HALT stops both of them");

    // ---------- Flee ----------
    await teleported(goblin, 5, 0);
    await teleported(goblin2, 13, 6);
    await line('FLEE "Goblin 1" WITHIN 4 SPEED 4');
    await walk(-2, 6); await walk(1, 6);
    check((await doing(goblin)) !== "flee", "FLEE: not from farther away");
    await walk(3, 2);
    await doingIs(goblin, "flee", "FLEE: it runs when he is near");
    await wait(2500);
    const d = apart(me, await at(goblin));
    check(d > 4, "... till it is far enough: " + d.toFixed(1));
    await walk(1, 6); await walk(-8, 6);
    await until(async () => apart(await at(goblin), [5, 0]) < 0.3, "... and goes back afterwards", 15);
    await line('FLEE "Goblin 1" FROM "Guard" WITHIN 4 SPEED 4');
    await walk(1, 6); await walk(4, 1);
    await wait(700);
    check((await doing(goblin)) !== "flee", "FROM a name: not from Mike");
    await line('MOVE "Guard" TO 4 1 SPEED 6');
    await doingIs(goblin, "flee", "... but from that one", 9);
    await line('FLEE "Goblin 1" FROM anyone WITHIN 3 SPEED 4');
    await line('FLEE "Goblin 1" STOP');
    const still = await at(goblin);
    await wait(1500);
    await walk(still[0] + 0.7, still[1]);
    await wait(700);
    check(!["flee", "cornered"].includes(await doing(goblin)), "FLEE STOP");
    // Wandering and fleeing together; SEEN.
    await teleported(goblin, 1.2, -5); await walk(4, 6); await walk(-3, 6); 
    await line('FLEE "Goblin 1" WITHIN 4 SPEED 4 SEEN');
    await walk(-1.2, -5);
    await wait(1200);
    check((await doing(goblin)) !== "flee", "SEEN: not through a wall");
    await line('FLEE "Goblin 1" WITHIN 4 SPEED 4');
    await doingIs(goblin, "flee", "... without it, through the wall too");
    // ---------- Patrol ----------
    await line('PATROL "Guard" -8 -4, -4 -4, -4 0 SPEED 3 PINGPONG WAIT 0.2');
    seen = await tour(guard, 12000);
    check([[-8, -4], [-4, -4], [-4, 0]].every((c) => seen.some((p) => apart(p, c) < 0.3)), "PATROL gets to each point");
    // A fight, and after it.
    await line('WANDER "Goblin 2" WITHIN 2 SPEED 2 WAIT 0');
    await fight(true);
    await wait(700);
    const stood = [span(await tour(guard, 1500)), span(await tour(goblin2, 800)), await doing(guard)];
    check(stood[0] < 0.05 && stood[1] < 0.05 && stood[2] === "fight", "everybody stops in a fight " + stood);
    await line('MOVE "Goblin 1" TO 10 5 SPEED 3');
    await until(async () => apart(await at(goblin), [10, 5]) < 0.3, "... only MOVE goes on", 8);
    await fight(false);
    await wait(500);
    check(span(await tour(guard, 3000)) > 0.5 && span(await tour(goblin2, 1500)) > 0.2, "... and they go on after it");
    // Dead ones; the scene anew.
    const actorOf = (id) => sync.tokens.get(id).actor;
    await actorOf(guard).update({ "system.hp.value": 0 });
    await doingIs(guard, "dead", "a dead one stops");
    const lies = await at(guard);
    await wait(1500);
    check(apart(lies, await at(guard)) < 0.6, "... and lies where it fell");
    await actorOf(guard).update({ "system.hp.value": 4 });
    logic([]);
    await wait(800);
    check((await doing(guard)) === "" && span(await tour(goblin2, 1500)) < 0.05, "triggers anew: what scripts told them is over");
    check(!errors.length, "no errors " + errors.splice(0).join(" "));
  }

  // ---------- The GM's controls ----------
  const own = (id) => bot.run(`stateNow("hall").beings.get("${id}")?.own || null`);
  const saved = (id) => JSON.parse(sync.tokens.get(id).flags.foundry3d.behave || "null");
  const ui = (code) => gm.ask({ do: code });
  const pick = async (...ids) => { await ui(`m.dm._set_selection(${JSON.stringify(ids)})`); await wait(150); };
  const choose = (what, value) => ui(`for i in m.dm.behave.${what}.item_count: if str(m.dm.behave.${what}.get_item_metadata(i)) == "${value}": m.dm.behave.${what}.select(i); m.dm.behave.${what}.item_selected.emit(i)`);
  const number = async (id, v) => { await ui(`m.dm.behave.spins["${id}"].value = ${v}`); await wait(500); };
  const tick = (id) => gm.press(id);
  const seen = (what) => gm.see(`m.dm.behave.${what}.is_visible_in_tree()`);
  const click = async (x, z, button = "") => { const p = await gm.see(`(func(p): return [p.x, p.y]).call(m.dm.camera.unproject_position(Vector3(${x}, 0, ${z})))`); await gm.ask({ mouse: { at: [p], ...(button ? { button } : {}) } }); await wait(100); };
  if (!only || only === "controls") {
    await gm.ask({ size: [1600, 900] });
    logic([]);
    await walk(-5, 5); await walk(-13, 5);
    await teleported(guard, -4, -3); await teleported(goblin, 5, 0); await teleported(goblin2, 13, 6);
    await ui("m.dm.focus = Vector3(0, 0, 0)");
    await wait(500);
    await pick(guard);
    await gm.shot("1 stays");
    check((await seen("move_pick")) && !(await seen('spins["radius"]')) && !(await seen("draw_button")) && !(await seen("stop_button")) && !(await seen("state")), "a creature that stays shows no settings of the others " + [await seen("move_pick"), await seen("stop_button"), await seen("state"), await seen("draw_button")]);
    // Wanders
    await choose("move_pick", "wander");
    await doingIs(guard, "wander", "Wanders: it wanders");
    check(saved(guard).move === "wander" && apart(saved(guard).centre, [-4, -3]) < 0.1, "... kept on its token, around where it stood");
    await number("radius", 2); await number("speed", 3); await number("pause", 0.2);
    check(saved(guard).radius === 2 && saved(guard).speed === 3 && saved(guard).pause === 0.2, "Within, Speed, Pause are kept");
    check((await seen("through_check")) && !(await seen("back_check")), "only its settings show");
    let t = await tour(guard, 6000);
    check(t.slice(10).every((p) => apart(p, [-4, -3]) < 2.2) && span(t) > 0.8, "... it does that: " + span(t).toFixed(2));
    check((await gm.see("m.dm.behave.area.visible")) && Math.abs((await gm.see("(m.dm.behave.area.mesh as TorusMesh).outer_radius")) - 2) < 0.02, "the ring on the map is as big");
    check(/wandering/.test(await gm.see("m.dm.behave.state.text")), "it says so: " + (await gm.see("m.dm.behave.state.text")));
    await gm.shot("2 wanders");
    // Stop here, Go on
    await gm.press("Stop here");
    await doingIs(guard, "held", "Stop here");
    await wait(400);
    check(span(await tour(guard, 2000)) < 0.05, "... it stands");
    await gm.press("Go on");
    await doingIs(guard, "wander", "Go on");
    check(span(await tour(guard, 3000)) > 0.3, "... it walks");
    // The GM drags it, turns it, sends it.
    await ui(`m.dm._send_move("${guard}", Vector2i(-6, 2), 0.0, 0.0)`);
    await doingIs(guard, "held", "dragged: it stays there");
    await wait(5000);
    check(apart(await at(guard), [-6, 2]) < 0.1 && apart(saved(guard).centre, [-6, 2]) < 0.1, "... and its area came along");
    check(/Go on/.test(await gm.see("m.dm.status_label.text") || ""), "... the GM is told how it goes on");
    await gm.press("Go on");
    t = await tour(guard, 4000);
    check(t.every((p) => apart(p, [-6, 2]) < 2.2) && span(t) > 0.5, "... and goes about there");
    await gm.ask({ key: "R" });
    await doingIs(guard, "held", "turned with R: it stays");
    await wait(500);
    const here = await at(guard);
    check(apart(here, await at(guard, mike)) < 0.3, "... where it was seen: " + here.map((n) => n.toFixed(1)));
    // A route
    await choose("move_pick", "stay");
    await wait(300);
    check(saved(guard).move === "stay" && !(await seen("go_button")), "Stays: nothing left to go on with");
    await teleported(guard, -4, -3);
    await wait(5000);
    await choose("move_pick", "patrol");
    check(await gm.see("m.dm.behave.drawing"), "Patrols a route without one: draw it");
    await click(-4, 0); await click(-2, 0); await click(-1, -2);
    await gm.shot("3 drawing");
    check((await gm.see("m.dm.behave.clicks.size()")) === 3, "three clicks, three points");
    await click(-1, -2, "right");
    check((await gm.see("m.dm.behave.clicks.size()")) === 2, "right click takes the last back");
    await gm.press("Finish route");
    await doingIs(guard, "patrol", "Finish route: it walks");
    await number("speed", 3); await number("pause", 0);
    const route = saved(guard).points;
    check(route.length === 3 && apart(route[0], [-4, -3]) < 0.2 && apart(route[1], [-4, 0]) < 0.2 && apart(route[2], [-2, 0]) < 0.2, "the route: " + JSON.stringify(route));
    t = await tour(guard, 6000);
    check(route.every((c) => t.some((p) => apart(p, c) < 0.35)), "... it gets to each");
    await gm.press("Back the same way");
    await wait(300);
    check(saved(guard).back === 1, "Back the same way");
    t = await tour(guard, 6000);
    check(route.every((c) => t.some((p) => apart(p, c) < 0.35)) && !t.some((p) => p[0] > -3.5 && p[1] < -0.6), "... it never cuts across");
    await gm.press("Draw route...");
    await click(-4, 0);
    await gm.ask({ key: "Escape" });
    check(!(await gm.see("m.dm.behave.drawing")) && saved(guard).points.length === 3, "Esc keeps the old route");
    await gm.press("Draw route...");
    await click(2, -3);
    await gm.ask({ key: "Enter" });
    await wait(400);
    check(saved(guard).points.length === 2, "Enter finishes");
    t = await tour(guard, 5000);
    check(!t.some((p, i) => i && p[0] * t[i - 1][0] < 0 && p[1] < 3.8), "round the wall");
    await gm.press("Goes through walls");
    await wait(300);
    check(saved(guard).through === 1, "Goes through walls");
    t = await tour(guard, 6000);
    check(t.some((p, i) => i && p[0] * t[i - 1][0] < 0 && p[1] < 2), "... it does");
    await choose("move_pick", "stay");
    // Runs away
    await wait(300);
    await pick(goblin);
    await gm.press("Runs away");
    await wait(300);
    check(saved(goblin).flee.on === 1 && saved(goblin).flee.from === "players", "Runs away from players");
    await number("flee_within", 3); await number("flee_speed", 5);
    check(saved(goblin).flee.within === 3 && saved(goblin).flee.speed === 5, "Nearer than, Speed");
    await gm.shot("4 runs away");
    await walk(1, 6); await walk(1.2, 0);
    await wait(700);
    check((await doing(goblin)) === "ready", "... it watches");
    await walk(2.6, 0);
    await doingIs(goblin, ["flee"], "... and runs");
    await until(async () => /running/.test(await gm.see("m.dm.behave.state.text")), "it says so", 3); // (the bot has to tell the GM first)
    await walk(1, 6); await walk(-5, 6);
    await until(async () => apart(await at(goblin), [5, 0]) < 0.3, "... and comes back", 15);
    const names = await gm.see("m.dm.behave.names()");
    check(JSON.stringify(names).includes('["All called Goblin","Goblin"]') && JSON.stringify(names).includes('["Mike","Mike"]'), "names to choose from: " + names.map((n) => n[0]));
    await ui('m.dm.behave._fill_from("players")');
    await choose("from_pick", "Guard");
    await wait(300);
    check(saved(goblin).flee.from === "Guard", "From the Guard");
    await walk(1, 6); await walk(3, 0);
    await wait(700);
    check((await doing(goblin)) === "ready", "... not from Mike");
    await ui(`m.dm._send_move("${guard}", Vector2i(4, 1), 0.0, 0.0)`);
    await doingIs(goblin, "flee", "... but from the Guard");
    await ui(`m.dm._send_move("${guard}", Vector2i(-6, -4), 0.0, 0.0)`);
    await walk(1, 6); await walk(-5, 6); await walk(-1.2, 0);
    await ui('m.dm.behave._fill_from("Guard")');
    await choose("from_pick", "players");
    await gm.press("Only from those it can see");
    await wait(300);
    check(saved(goblin).flee.seen === 1, "Only from those it can see");
    await teleported(goblin, 1.2, 0);
    await wait(1200);
    check((await doing(goblin)) !== "flee", "... not through the wall");
    // Several at once; a copy; the trigger window; Reset triggers.
    await walk(-5, 6); await walk(-13, 5);
    await pick(goblin, goblin2);
    await choose("move_pick", "wander");
    await wait(400);
    check(saved(goblin).move === "wander" && saved(goblin2).move === "wander" && saved(goblin).flee.on === 1 && !saved(goblin2).flee.on, "two at once: only what was changed");
    await pick(goblin);
    const count = sync.tokens.length;
    await gm.press("Duplicate");
    await until(() => sync.tokens.length === count + 1, "Duplicate");
    check(!errors.length, "no errors " + errors.splice(0).join(" "));
    check(JSON.parse(sync.tokens.at(-1).flags.foundry3d.behave || "{}").move === "wander", "... it wanders too");
    logic([]);
    await wait(500);
    await doingIs(goblin2, "wander", "triggers anew: its own goes on");
    check((await relay.filter((r) => r.d.type === "behaviours").every((r) => r.to.join() === "gm")), "players aren't told what creatures are up to");
    await ui("m.dm._set_edit_mode(true)");
    await ui('m.dm._use_tool("trigger")');
    await ui("m.dm._on_new_trigger()");
    for (const [start, has] of [["WHEN player WITHIN 3", /^WHEN player WITHIN 3 OF "[^"]+"$/], ["WANDER", /^WANDER "[^"]+" WITHIN 5$/], ["FLEE", /^FLEE "[^"]+" WITHIN 5$/]]) {
      await ui(`for i in m.dm.trigger_templates.size(): if m.dm.trigger_templates[i].begins_with('${start}'): m.dm._on_template(i); break`);
      const l = await gm.see("m.dm.template_line.text");
      check(has.test(l) && !l.includes('"Name"') && (await gm.see("m.dm.template_name.visible")), "the trigger window writes: " + l);
    }
    const lines = (await gm.see("m.dm.trigger_templates")).filter((l) => /WITHIN|BEYOND|WANDER|FLEE|HALT|MOVE|PATROL|STARTS/.test(l));
    for (const l of lines) {
      const real = l.replace(/x z, x z/, "1 2, 3 4").replace(/x z/, "1 2");
      const text = /^WHEN/.test(l) ? real + "\nSTOP" : "WHEN player ENTERS\n" + real + (/^IF/.test(l) ? "\nSTOP\nEND" : "");
      check(typeof parses(text) === "object", "its line works: " + l + (typeof parses(text) === "string" ? " " + parses(text) : ""));
    }
    await gm.shot("5 trigger window");
    await ui("m.dm._set_edit_mode(false)");
    check(!errors.length, "no errors " + errors.splice(0).join(" "));
  }

  // ---------- A crowd ----------
  if (!only || only === "crowd") {
    logic([]);
    const people = [];
    for (let i = 0; i < crowd; i++) people.push(await place("Rat " + (i + 1), -14 + (i % 28), -6 + ((i * 7) % 12), { behave: JSON.stringify({ move: "", flee: {} }) }));
    await until(async () => (await gm.see("m.enemies.size()")) >= crowd, crowd + " creatures are there", 60);
    const frames = async (g) => { await g.ask({ do: "m.set_meta('t0', Time.get_ticks_usec()); m.set_meta('f0', Engine.get_process_frames())" }); await wait(8000); return (await g.see("(Time.get_ticks_usec() - m.get_meta('t0')) / 1000.0 / maxf(1.0, Engine.get_process_frames() - m.get_meta('f0'))")); };
    const measure = async (what) => {
      for (const k in sent) delete sent[k];
      writes = 0;
      const cpu = process.cpuUsage();
      const [a, b] = await Promise.all([frames(gm), frames(mike)]);
      const used = process.cpuUsage(cpu);
      console.log(`         ${what}: a picture takes ${a.toFixed(1)} ms (GM), ${b.toFixed(1)} ms (player); in 8 s ${writes} writes, ${sent["enemy-path"] || 0} walks, ${sent["route-get"] || 0} questions, bot ${((used.user + used.system) / 80000).toFixed(0)} % busy`);
      return { a, b, writes };
    };
    await measure("standing still");
    for (const id of people) await sync.tokens.get(id).update({ "flags.foundry3d.behave": JSON.stringify({ move: "wander", radius: 5, pause: 2, speed: 1, flee: { on: 1, within: 3 } }) });
    await wait(5000);
    const walking = await measure("wandering, and watching for players");
    check(walking.writes < 60, "the creatures share their writes");
    check(await bot.run(`[...stateNow("hall").beings.values()].filter((b) => b.doing === "wander").length`) >= crowd * 0.8, "they all wander");
    check(!errors.length, "no errors " + errors.splice(0).join(" "));
  }

  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `BEHAVE: ${problems()} problem(s)` : "BEHAVE: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
