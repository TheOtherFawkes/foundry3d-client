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
    if (d.type === "error") errors.push(d.message);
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
  const place = async (name, x, z, more = {}) => {
    const a = await Actor.create({ name, type: "monster", system: { hp: { value: 4, max: 4 } } });
    const [t] = await sync.createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950 + z * 100, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0, ...more } } }]);
    return t.id;
  };
  const goblin = await place("Goblin 1", 5, 0), goblin2 = await place("Goblin 2", 8, 0), guard = await place("Guard", -8, -4);

  // As much of a fight as this needs: one who has the turn.
  const F = require(path.join(root, "rules-bot/foundry.js"));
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
    check(span(await tour(guard, 1500)) < 0.05 && span(await tour(goblin2, 800)) < 0.05 && (await doing(guard)) === "fight", "everybody stops in a fight");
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

  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `BEHAVE: ${problems()} problem(s)` : "BEHAVE: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
