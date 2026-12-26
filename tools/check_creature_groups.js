// Checks the groups the GM puts creatures and characters in: made and changed in Selection, who runs from
// whom because of them, what trigger scripts do with them; and creatures that open no doors.
// The whole rules bot and two real games around a small stand-in for Foundry:
//   node tools/check_creature_groups.js        (LOG=1: what they say; ONLY=select|flee|script|doors: one part; SHOTS=<folder>: pictures, in a window)
const path = require("path");
const { root, wait, check, until, Actor, Doc, newId, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");
const only = process.env.ONLY || "";
const T = require(path.join(root, "rules-bot/triggers.js"));

const parses = (s) => { try { return T.parseScript(s); } catch (e) { return e.message; } };
for (const s of ['WHEN anyone NOT IN "Rats" ENTERS\nIF IN "Bats" OR "Cats"\nSAY "x"\nEND', 'WHEN player WITHIN 3 OF GROUP "Rats"\nFLEE GROUP "Rats" FROM anyone NOT IN "Rats" WITHIN 5 SPEED 4 SEEN', 'WHEN scene STARTS\nSPAWN warrior COUNT 2 AT 1 2 IN "Rats"\nACT GROUP "Rats" sleep KEEP\nHALT GROUP "Rats"\nTURNS START WITH GROUP "Rats" "Bats"']) check(typeof parses(s) === "object", "reads: " + s.replace(/\n/g, " / ") + (typeof parses(s) === "string" ? " " + parses(s) : ""));
for (const s of ["WHEN anyone IN ENTERS", 'WHEN anyone ENTERS\nIF NOT IN\nEND', "WHEN anyone ENTERS\nHALT GROUP"]) check(typeof parses(s) === "string", "says what is wrong: " + parses(s));

// Two halves with one shut door between them.
const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-15, -7], [15, -7], [15, 7], [-15, 7]], h: 2.5 }], lines: [{ a: [0, -7], b: [0, 7], h: 2.5, w: -1 }], doors: [[0, 3, 1, 0, "Gate", 0]], spawn: [-13, 5, 0] });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(hall));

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
  const mikeActor = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: mikeActor.id });
  globalThis.Folder = { create: async (d) => { const f = new Doc({ id: newId("folder"), ...d }); game.folders.push(f); return f; } };
  let made = 0;
  const place = async (name, x, z) => {
    const a = await Actor.create({ id: String(++made).padStart(16, "A"), name, type: "monster", system: { hp: { value: 4, max: 4 } } });
    const [t] = await sync.createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950 + z * 100, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
    return t.id;
  };
  const gnawer = await place("Gnawer", 6, -4), whisker = await place("Whisker", 8, -4), guard = await place("Guard", 13, 5);
  const F = require(path.join(root, "rules-bot/foundry.js"));
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await gm.ask({ size: [1600, 900] });
  await until(async () => (await gm.see("m.enemies.size()")) === 3, "the GM sees everybody");
  errors.length = 0;

  const at = (id) => gm.see(`(func(p): return [p.x, p.z]).call(m.enemies["${id}"]["node"].position)`);
  const apart = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const doing = (id) => bot.run(`stateNow("hall").beings.get("${id}")?.doing || ""`);
  const doingIs = (id, want, text, s = 6) => until(async () => want.includes(await doing(id)), text, s);
  let me = [-13, 5];
  const walk = async (x, z) => {
    const n = Math.max(1, Math.ceil(apart(me, [x, z]) / 0.6)), from = me;
    for (let i = 1; i <= n; i++) {
      me = [from[0] + ((x - from[0]) * i) / n, from[1] + ((z - from[1]) * i) / n];
      await mike.ask({ do: `m.token.position = Vector3(${me[0]}, 0, ${me[1]})` });
      bot.message({ from: "p1", to: "bot", type: "move", scene: "hall", x: me[0], z: me[1], path: [[me[0], me[1], 0, 0]] });
      await wait(80);
    }
  };
  const logic = (scripts) => bot.run(`setLogic(stateNow("hall"), { triggers: ${JSON.stringify(scripts.map((script, i) => ({ id: "t" + i, name: "T" + i, cells: [], script })))}, checkpoints: [] }, false)`);
  const said = (text) => relay.filter((r) => r.d.type === "trigger-say" && r.d.text === text).length;
  const line = (l) => bot.run(`runBlock(T.parseScript(${JSON.stringify("WHEN player ENTERS\n" + l)}).body, { sc: stateNow("hall"), trigger: { name: "T" }, key: "p:p1", who: { kind: "player", userId: "p1", name: "Mike" }, that: null, x: 0, z: 0, test: null, stopped: false, logic: stateNow("hall").logic })`);
  const put = (id, x, z) => bot.run(`(async () => { await foundry(F.enemyMove, { sceneId: syncSceneId, id: "${id}", x: ${x}, z: ${z}, rot: 0 }); behave.put(stateNow("hall"), "${id}", { x: ${x}, z: ${z}, y: 0 }); await broadcastPositions(); })()`);
  const ui = (code) => gm.ask({ do: code });
  const pick = async (ids, folk = []) => { await ui(`m.dm._set_selection(${JSON.stringify(ids)}, ${JSON.stringify(folk)})`); await wait(200); };
  const choose = (what, value) => ui(`for i in m.dm.behave.${what}.item_count: if str(m.dm.behave.${what}.get_item_metadata(i)) == "${value}": m.dm.behave.${what}.select(i); m.dm.behave.${what}.item_selected.emit(i)`);
  const saved = (id) => JSON.parse(sync.tokens.get(id).flags.foundry3d.behave || "null");
  const flag = (id) => sync.tokens.get(id).flags.foundry3d.groups || [];
  const kept = () => bot.run("foundry(Groups.stored)");
  const button = () => gm.see('m.dm.creature_buttons["groups"].text');
  const add = async (name) => { await ui(`m.dm.groups_window._new.text = "${name}"`); await ui("m.dm.groups_window._add()"); await wait(500); };

  // ---------- Made and changed in Selection ----------
  if (!only || only === "select") {
  await pick([gnawer, whisker]);
  check((await button()) === "Groups...", "nobody is in a group yet");
  await gm.press("Groups...");
  await wait(300);
  await add("Rats");
  const rats = Object.keys(await kept())[0];
  check(rats && (await kept())[rats] === "Rats" && flag(gnawer).includes(rats) && flag(whisker).includes(rats) && !flag(guard).length, "a new group, and both picked ones are in it");
  await until(async () => (await button()) === "Groups: Rats...", "the button says so");
  await gm.shot("1 groups");
  await pick([gnawer, guard]);
  check((await button()) === "Groups: Rats (1 of 2)...", "of two picked, one is in it: " + (await button()));
  await add("Town guard");
  await pick([guard], ["p1"]);
  const town = Object.keys(await kept()).find((k) => k !== rats);
  await ui(`m.dm.groups_window._rows["${town}"]["tick"].button_pressed = true`);
  await wait(500);
  const actor = game.actors.get(mikeActor.id);
  check((actor.flags.foundry3d?.groups || []).includes(town) && flag(guard).includes(town), "a player's character can be in one");
  await pick([gnawer]);
  await ui(`m.dm.groups_window._rows["${town}"]["tick"].button_pressed = false`);
  await wait(500);
  check(!flag(gnawer).includes(town) && flag(gnawer).includes(rats), "out of one, still in the other");
  await ui(`m.dm.groups_window._rows["${town}"]["name"].text = "Watch"`);
  await ui(`m.dm.groups_window._rename("${town}")`);
  await wait(500);
  check((await kept())[town] === "Watch", "another name");
  await ui(`m.dm.groups_window._rows["${town}"]["name"].text = "rats"`);
  await ui(`m.dm.groups_window._rename("${town}")`);
  await wait(500);
  check((await kept())[town] === "Watch" && /already/.test(errors.splice(0).join()), "not two of one name, and it says so");
  await ui("m.dm.groups_window.hide()");
  const before = sync.tokens.size ?? [...sync.tokens].length;
  await pick([whisker]);
  await ui("m.dm._on_duplicate()");
  await wait(1200);
  const copy = [...sync.tokens].find((t) => t.name !== "Whisker" && /Whisker/.test(t.name)) || [...sync.tokens].at(-1);
  check([...sync.tokens].length === before + 1 && flag(copy.id).includes(rats), "a duplicate is in the same group");
  await bot.run(`foundry(F.enemyDelete, { sceneId: syncSceneId, ids: ["${copy.id}"] }).then(broadcastPositions)`).catch(() => sync.deleteEmbeddedDocuments("Token", [copy.id]));
  await wait(500);

  }
  if (only && only !== "select") {
    await pick([gnawer, whisker]);
    await gm.press("Groups...");
    await add("Rats");
    await pick([guard], ["p1"]);
    await add("Watch");
    await ui("m.dm.groups_window.hide()");
  }
  const groupsKept = await kept();
  const [rats, town] = ["Rats", "Watch"].map((n) => Object.entries(groupsKept).find((e) => e[1] === n)[0]);

  // ---------- Who they run from ----------
  if (!only || only === "flee") {
  await pick([gnawer, whisker]);
  await gm.press("Runs away");
  await choose("from_pick", "groups but");
  await wait(300);
  check(saved(gnawer).flee.from === "groups" && saved(gnawer).flee.except === 1, "From: Everyone except these groups");
  await wait(600);
  check(!["flee", "cornered"].includes(await doing(gnawer)), "no group ticked: from nobody");
  await ui("m.dm.behave._fill_groups()");
  await ui("for i in m.dm.behave.groups_menu.get_popup().item_count: if m.dm.behave.groups_menu.get_popup().get_item_text(i) == 'Rats': m.dm.behave._on_group(i)");
  await wait(500);
  check(saved(gnawer).flee.groups.join() === rats && saved(whisker).flee.groups.join() === rats, "Rats ticked, for both");
  check((await gm.see("m.dm.behave.groups_menu.text")) === "Rats", "the button names it");
  await gm.shot("2 runs from all but rats");
  await wait(1500);
  check((await doing(gnawer)) === "ready" && (await doing(whisker)) === "ready", "two rats beside each other stay calm");
  await put(guard, 6, 0);
  await wait(300);
  await until(async () => apart(await at(gnawer), [6, 0]) > 4.8, "a creature that is no rat scares them", 8);
  await put(guard, 13, 6);
  await until(async () => apart(await at(gnawer), [6, -4]) < 0.4, "... and they come back", 15);
  // Mike among the rats is no reason to run; else he is.
  await bot.run(`putInGroup([{ userId: "p1" }], "${rats}", true).then(broadcastPositions)`);
  await walk(-1, 3); 
  await walk(5, -2);
  await wait(900);
  check((await doing(gnawer)) === "ready", "a character who is in the group doesn't scare them");
  await bot.run(`putInGroup([{ userId: "p1" }], "${rats}", false).then(broadcastPositions)`);
  await doingIs(gnawer, ["flee", "cornered"], "taken out of it, he does");
  await walk(-1, 3); await walk(-13, 5);
  await choose("from_pick", "groups");
  await ui("m.dm.behave._fill_groups()");
  await ui("for i in m.dm.behave.groups_menu.get_popup().item_count: if m.dm.behave.groups_menu.get_popup().get_item_text(i) in ['Rats', 'Watch']: m.dm.behave._on_group(i)");
  await wait(400);
  check(saved(gnawer).flee.except === 0 && saved(gnawer).flee.groups.join() === town, "Only these groups: Watch");
  await put(gnawer, 6, -4); await put(whisker, 8, -4);
  await wait(1200);
  check((await doing(gnawer)) === "ready", "calm: nobody of the Watch is near");
  await put(guard, 6, -1);
  await doingIs(gnawer, ["flee", "cornered"], "they run from the Watch");
  await put(guard, 13, 6);
  await gm.press("Runs away");
  await wait(300);
  check(saved(gnawer).flee.on === 0, "Runs away off");
  check(!errors.length, "no errors " + errors.splice(0).join(" "));

  }

  // ---------- Scripts ----------
  if (!only || only === "script") {
  await bot.run(`behave.command(stateNow("hall"), behave.members(stateNow("hall"), { groups: ["Rats"], kind: "enemy" }), { op: "flee", stop: true })`);
  await put(gnawer, 6, -4); await put(whisker, 8, -4);
  await wait(400);
  logic(['WHEN anyone NOT IN "Rats" WITHIN 2 OF GROUP "Rats"\nSAY "stranger"', 'WHEN player IN "Watch" WITHIN 2 OF GROUP "Rats"\nSAY "watch"', 'WHEN player IN "Rats" WITHIN 2 OF GROUP "Rats"\nSAY "wrong"',
    'WHEN player WITHIN 2 OF "Gnawer"\nIF IN "Watch"\nSAY "in"\nEND\nIF NOT IN "Watch" OR "Rats"\nSAY "wrong"\nEND\nIF IN "Rats"\nSAY "wrong"\nEND']);
  await wait(500);
  await walk(-1, 3); await walk(4.5, -4);
  await until(() => said("stranger") === 1 && said("watch") === 1 && said("in") === 1, "WHEN NOT IN, IN, IF IN");
  check(!said("wrong"), "... and no wrong branch");
  await walk(-1, 3); await walk(-13, 5);
  await line('MOVE GROUP "Rats" TO 10 0 SPEED 6');
  await until(async () => apart(await at(gnawer), [10, 0]) < 1.6 && apart(await at(whisker), [10, 0]) < 1.6, "MOVE GROUP: both walk", 8);
  check((await at(guard))[0] > 12.5, "... nobody else");
  await line('FLEE GROUP "Rats" FROM anyone NOT IN "Rats" WITHIN 3 SPEED 5');
  await wait(1200);
  check(!["flee", "cornered"].includes(await doing(gnawer)), "FLEE FROM anyone NOT IN: not from each other");
  await put(guard, 10, 1.5);
  await doingIs(gnawer, ["flee", "cornered"], "... but from the guard");
  await line('FLEE GROUP "Rats" STOP');
  await put(guard, 13, 6);
  const count = [...sync.tokens].length;
  await line('SPAWN warrior COUNT 1 AT -10 -5 IN "Rats"');
  await until(() => [...sync.tokens].length === count + 1 && flag([...sync.tokens].at(-1).id).includes(rats), "SPAWN ... IN");
  await gm.ask({ do: `m.dm.send.call({"type": "logic-check", "name": "T", "script": 'WHEN anyone IN "Nobody" ENTERS'})` });
  await until(async () => /no group named "Nobody"/.test(await gm.see("m.dm.trig_result.text")), "Check script knows which groups there are");
  check(!errors.length, "no errors " + errors.splice(0).join(" "));

  }

  // ---------- Doors ----------
  if (!only || only === "doors") {
  logic([]);
  await put(gnawer, 4, 3); await put(whisker, 4, -3);
  await wait(300);
  await pick([gnawer]);
  await gm.press("Opens doors");
  await wait(400);
  check(saved(gnawer).doors === 0 && saved(whisker)?.doors !== 0, "Opens doors off, for the picked one");
  const open = () => gm.see("m.view.door_open.size()");
  const go = (x, z) => ui(`m.dm._order_move(Vector3(${x}, 0, ${z}))`);
  await go(-4, 3);
  await wait(3000);
  const stood = await at(gnawer);
  check(stood[0] > 0 && stood[0] < 1.6 && (await open()) === 0, "sent through a shut door it stops before it: " + stood.map((n) => n.toFixed(1)));
  check(/Shut door "Gate"/.test(await gm.see("m.dm.status_label.text")), "... the GM is told: " + (await gm.see("m.dm.status_label.text")));
  await line('MOVE "Gnawer" TO -4 3 SPEED 5');
  await wait(2500);
  check((await at(gnawer))[0] > 0 && (await open()) === 0, "nor by a script");
  await line('OPEN "Gate"');
  await until(async () => (await open()) === 1, "somebody opens it");
  await go(-4, 3);
  await until(async () => apart(await at(gnawer), [-4, 3]) < 0.6, "through an open door it goes", 8);
  // Shut in its face while it is on the way.
  await go(-13, -5);
  await until(async () => apart(await at(gnawer), [-13, -5]) < 1, "away from it", 10);
  await line('MOVE "Gnawer" TO 8 3 SPEED 3');
  await wait(900);
  await line('CLOSE "Gate"');
  await wait(5500);
  check((await at(gnawer))[0] < 0 && (await open()) === 0, "shut while it is on its way: it stays outside: " + (await at(gnawer)).map((n) => n.toFixed(1)));
  await pick([whisker]);
  await go(-4, 0);
  await until(async () => apart(await at(whisker), [-4, 0]) < 0.8 && (await open()) === 1, "the other one opens it, as always", 10);
  // Wandering and running away keep to it too.
  await line('CLOSE "Gate"');
  await put(gnawer, 2, 3);
  await line('WANDER "Gnawer" WITHIN 5 OF 0 3 SPEED 6 WAIT 0');
  let least = 9;
  await wait(600);
  for (let i = 0; i < 60; i++, await wait(100)) least = Math.min(least, (await at(gnawer))[0]);
  check(least > 0 && (await open()) === 0, "wandering it stays on its side: " + least.toFixed(2));
  await pick([gnawer, whisker]);
  await gm.press("Opens doors"); // (the first one's was off: on for both)
  await wait(400);
  check(saved(gnawer).doors === 1 && saved(whisker).doors === 1, "for several at once");
  await until(async () => (await at(gnawer))[0] < 0, "now it goes through", 15);
  check(!errors.length, "no errors " + errors.splice(0).join(" "));

  }

  // ---------- What players hear ----------
  const heard = relay.filter((r) => r.to.includes("p1") && (r.d.type === "groups" || /"gr":|"bh":|Watch/.test(JSON.stringify(r.d))));
  check(!heard.length, "players hear nothing of groups " + heard.slice(0, 2).map((r) => JSON.stringify(r.d).slice(0, 200)));
  await ui("m.dm.open_groups()");
  await ui(`m.dm.groups_window._rows["${town}"]["row"].get_child(3).pressed.emit()`);
  await wait(200);
  check(await gm.see("m.dm.groups_window._ask.visible"), "Delete asks first");
  await gm.shot("3 delete");
  await ui("m.dm.groups_window._ask.confirmed.emit()");
  await wait(500);
  check(Object.keys(await kept()).join() === rats, "Delete: one group is left");
  check((await gm.see("m.dm.groups.size()")) === 1, "... on the GM's screen too");
  console.log(problems() ? `GROUPS: ${problems()} problems` : "GROUPS: all right");
  process.exit(problems() ? 1 : 0);
})();
