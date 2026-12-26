// Checks vehicles and mounts: seats given by the GM, getting on and off with E, driving, passengers,
// the GM's drag and orders, a fight, the next scene.
// The whole rules bot and three real games around a small stand-in for Foundry:
//   node tools/check_vehicles.js        (LOG=1: what they say; SHOTS=<folder>: pictures, in a window)
const path = require("path");
const { root, wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems, shots } = require("./stand_in");
const hall = { format: 1, rooms: [{ p: [[-15, -7], [15, -7], [15, 7], [-15, 7]], h: 2.5 }], lines: [{ a: [0, -7], b: [0, 4], h: 2.5, w: -1 }], spawn: [-13, 5, 0] };
for (const [name, s] of [["hall", hall], ["next", { ...hall, lines: [], spawn: [5, 5, 0] }]])
  for (const f of [name + ".json", `worlds/w/foundry3d-scenes/${name}.json`]) files.set(f, Buffer.from(JSON.stringify(s)));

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
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const sync = game.scenes.get("sync");
  const hero = async (name, p) => Actor.create({ name, type: "hero", ownership: { default: 0, [p]: 3 }, system: { hp: { value: 5, max: 5 } } });
  const mikeActor = await hero("Mike", "p1"), annActor = await hero("Ann", "p2"), second = await hero("Second", "p1");
  await game.users.get("p1").update({ character: mikeActor.id });
  await game.users.get("p2").update({ character: annActor.id });
  let made = 0;
  const place = async (name, x, z) => {
    const a = await Actor.create({ id: String(++made).padStart(16, "A"), name, type: "monster", system: { hp: { value: 4, max: 4 } } });
    const [t] = await sync.createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950 + z * 100, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
    return t.id;
  };
  const horse = await place("Horse", -10, 0), cart = await place("Cart", 5, 0), foe = await place("Foe", 12, -5);
  sync.tokens.get(cart).flags.foundry3d.look = JSON.stringify({ v: 1, obj: "table" });

  const F = require(path.join(root, "rules-bot/foundry.js"));
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  // (these run as text in the page: what they remember is global)
  const fight = (globalThis.fight = { order: [], at: 0 });
  F.combatStart = async ({ tokenIds }) => { globalThis.fight.order = tokenIds.map((id) => ({ tokenId: id, name: game.scenes.get("sync").tokens.get(id).name })); return { combatId: "c", roll: "" }; };
  F.combatState = async () => ({ round: 1, turn: globalThis.fight.at, current: globalThis.fight.order[globalThis.fight.at], order: globalThis.fight.order });
  F.combatNext = async () => { const f = globalThis.fight; f.at = (f.at + 1) % f.order.length; return { round: 1, newRound: false }; };
  F.combatEnd = async () => {};
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot), ann = await enter("p2", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "Mike is in", 30);
  await until(() => ann.see("m.joined and m.load_state == ''"), "Ann is in", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await until(async () => (await gm.see("m.enemies.size()")) === 3, "the GM sees everybody");
  errors.length = 0;

  const at = (what, g) => g.see(`(func(p): return [p.x, p.z, p.y]).call(${what}.position)`);
  const horseOn = (g, id = horse) => at(`m.enemies["${id}"]["node"]`, g), other = (key, g) => at(`m.others["${key}"]["node"]`, g);
  const apart = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const spot = { p1: [-13, 5], p2: [-13, 5] };
  const walk = async (user, x, z) => {
    const g = games[user], from = spot[user], n = Math.max(1, Math.ceil(apart(from, [x, z]) / 0.5));
    for (let i = 1; i <= n; i++) {
      spot[user] = [from[0] + ((x - from[0]) * i) / n, from[1] + ((z - from[1]) * i) / n];
      await g.ask({ do: `m.token.position = Vector3(${spot[user][0]}, 0, ${spot[user][1]})` });
      await wait(100);
    }
  };
  const face = (g, x, z) => g.ask({ do: `m.token.rotation.y = atan2(m.token.position.x - (${x}), m.token.position.z - (${z}))` });
  const riders = (id, sc = "hall") => bot.run(`JSON.stringify([riders.get(stateNow("${sc}"), "${id}")?.keys, riders.driverOf(stateNow("${sc}"), "${id}")])`);

  // ---------- Seats ----------
  await gm.ask({ do: `m.dm._set_selection(["${horse}"])` });
  await wait(300);
  const box = `m.dm.creature_box.get_children().filter(func(c): return "box" in c)[0].box`;
  check(!(await gm.see(box + ".more.visible")), "not a vehicle: nothing more shows");
  await gm.ask({ do: box + ".is_one.button_pressed = true" });
  await until(() => gm.see(box + ".more.visible"), "the GM gives the horse two seats");
  await gm.ask({ do: box + ".seats.value = 2" });
  await until(() => sync.tokens.get(horse).flags.foundry3d.ride.n === 2, "... two seats");
  await gm.shot("1 selection");
  check(sync.tokens.get(horse).flags.foundry3d.ride.n === 2, "... kept on its token");
  check((await mike.see("m.riding.hint()")) === "", "too far away: no hint");

  // ---------- Riding ----------
  await walk("p1", -10.6, 0.6); await face(mike, -10, 0);
  await until(async () => /ride/.test(await mike.see("m.riding.hint()")), "beside it: " + (await mike.see("m.riding.hint()")));
  const eye = await mike.see("m.camera.position.y");
  await mike.shot("2 beside the horse");
  await mike.ask({ key: "E" });
  await until(() => mike.see("m.riding.driving()"), "E: Mike is on it and drives");
  await wait(300);
  check((await mike.see("m.camera.position.y")) > eye + 0.1, "... and looks down from up there");
  spot.p1 = (await at("m.token", mike)).slice(0, 2);
  await walk("p1", -5, -4);
  await until(async () => apart(await horseOn(ann), [-5, -4]) < 0.1 && apart(await other("p1", ann), [-5, -4]) < 0.6, "the horse goes where he goes, on Ann's screen");
  check((await other("p1", ann))[2] > 0.1, "... he sits on it: " + (await other("p1", ann))[2]);
  check(apart(await horseOn(mike), spot.p1) < 0.05 && apart(await horseOn(gm), spot.p1) < 0.1, "... on his own and the GM's too");
  await until(() => Math.abs(sync.tokens.get(horse).x - 4450) < 20, "... in Foundry too", 4);
  check((await mike.see("m.riding.speed()")) === 6, "riding is faster than walking");
  await walk("p2", -5.6, -3.4); await face(ann, -5, -4);
  await ann.shot("3 Mike on the horse");
  await ann.ask({ key: "E" });
  await until(() => ann.see("m.riding.carried()"), "Ann gets on behind him");
  await gm.shot("4 two riders from above");
  await walk("p1", -5, 5); await walk("p1", 3, 5);
  await until(async () => apart(await at("m.token", ann), [3, 5]) < 0.1, "... and goes along");
  check(apart(JSON.parse(await bot.run(`JSON.stringify([sessions.get("p2").at.x, sessions.get("p2").at.z])`)), [3, 5]) < 0.3, "... for the rules bot too");
  await ann.shot("5 behind Mike");
  // V while riding: the editor's camera has the picture alone.
  for (const [g, who] of [[mike, "the driver"], [ann, "a passenger"]]) {
    await g.ask({ key: "V" });
    await until(() => g.see("m.look_editor.is_open() and m.preview != null"), "V opens the character editor for " + who);
    await wait(1200);
    const seen = [];
    for (let i = 0; i < 25; i++) { seen.push(await g.see("[m.camera.global_position.distance_to(m.preview.global_position), m.camera.global_position.x, m.camera.global_position.z]")); await wait(23); }
    check(seen.every((c) => c[0] > 1 && apart(c.slice(1), seen[0].slice(1)) < 0.2), "... and the picture stands still: " + [...new Set(seen.map((c) => c.map((n) => n.toFixed(2)).join("/")))].slice(0, 5).join("  "));
    check((await g.see("m.preview.position.y")) > 0.1, "... it shows them on their seat: " + (await g.see("m.preview.position.y")));
    await g.shot("5b V for " + who);
    await g.ask({ key: "V" });
    await until(async () => !(await g.see("m.look_editor.is_open()")), "... V closes it");
  }
  check((await riders(horse)) === '[["p:p1","p:p2"],"p:p1"]' && sync.tokens.get(horse).flags.foundry3d.riders.length === 2, "who is on it is kept: " + (await riders(horse)));

  // ---------- An own seat, kept for this horse ----------
  const eyes = await ann.see("m.camera.position.y");
  await ann.ask({ key: "V" });
  await until(() => ann.see("m.look_editor.is_open() and not m.look_editor.tabs.is_tab_hidden(4)"), "the editor has a tab Seat while she rides");
  const sat = await other("p2", mike);
  await ann.ask({ do: "m.look_editor.tabs.current_tab = 4" });
  await ann.ask({ do: "m.look_editor.seat_sliders[0].value = 0.75" });
  await ann.ask({ do: "m.look_editor.seat_sliders[2].value = 0.6" });
  await ann.ask({ do: "m.look_editor.seat_sliders[3].value = 90" });
  await wait(600);
  await ann.shot("5c her seat");
  check(Math.abs((await other("p2", mike))[2] - sat[2]) < 0.02, "trying it out changes nothing for others");
  await ann.press("Save");
  await until(async () => Math.abs((await other("p2", mike))[2] - sat[2] - 0.5) < 0.03, "Save: Mike sees her sit half a square higher");
  await until(async () => !(await ann.see("m.look_editor.is_open()")), "the editor closes");
  await until(async () => Math.abs((await ann.see("m.camera.position.y")) - eyes - 0.5) < 0.05, "she looks down from higher up");
  check(Math.abs((await mike.see(`angle_difference(m.others["p2"]["node"].rotation.y, m.enemies["${horse}"]["node"].rotation.y)`)) + Math.PI / 2) < 0.05, "... and sideways: " + (await mike.see(`angle_difference(m.others["p2"]["node"].rotation.y, m.enemies["${horse}"]["node"].rotation.y)`)));
  await mike.shot("5d Ann sits sideways");
  await until(() => sync.tokens.get(horse).flags.foundry3d.seats?.[annActor.id]?.[1] === 0.5, "Foundry keeps it on the horse");
  await ann.ask({ key: "E" });
  await until(async () => (await riders(horse)) === '[["p:p1"],"p:p1"]', "she gets off");
  await wait(600);
  await face(ann, 3, 5);
  await ann.ask({ key: "E" });
  await until(() => ann.see("m.riding.carried()"), "... and on again");
  await until(async () => Math.abs((await other("p2", mike))[2] - sat[2] - 0.5) < 0.03, "she sits as before");
  await ann.ask({ key: "V" }); await wait(300);
  await ann.ask({ do: "m.look_editor.seat_sliders[0].value = 3" }); await wait(200);
  await ann.press("Cancel"); await wait(200);
  await ann.press("Don't save"); await wait(500);
  check(Math.abs((await other("p2", mike))[2] - sat[2] - 0.5) < 0.03 && (await ann.see("m.riding.trial == null")), "Cancel leaves it");

  // ---------- Too much ----------
  const news = () => relay.filter((r) => r.d.type === "away-notice" && /carries too much/.test(r.d.text)).map((r) => r.d.text);
  bot.message({ from: "gm", to: "bot", type: "ride-set", scene: "hall", ids: [horse], change: { c: 10 } }, "gm");
  await until(() => mike.see(`m.riding.info(m.enemies["${horse}"]).get("c") == 10`), "the GM says how much the horse can carry");
  check(!news().length, "nothing is too much yet");
  annActor.addItem({ name: "Anvil", type: "misc", system: { weight: 12.5, quantity: 2 } }); Hooks.call("updateActor", annActor);
  await until(() => news().some((t) => /25 of 10/.test(t)), "Ann has an anvil or two: " + news().join());
  await until(async () => /too much: 25 of 10/.test(await mike.see("m.riding.hint()")), "... the hint says so: " + (await mike.see("m.riding.hint()")));
  await gm.shot("5e too much");
  await walk("p1", 3, 4.5);
  await until(async () => apart(await horseOn(ann), [3, 4.5]) < 0.1, "it carries them all the same");
  annActor.items.drop(annActor.items.find((i) => i.name === "Anvil"));

  // ---------- The GM ----------
  await gm.ask({ do: `m.dm._send_move("${horse}", Vector2i(8, -3), 0.0, 0.0)` });
  await until(async () => apart(await at("m.token", mike), [8, -3]) < 0.1 && apart(await at("m.token", ann), [8, -3]) < 0.1, "the GM drags the horse: both go with it");
  bot.message({ from: "gm", to: "bot", type: "enemy-orders", scene: "hall", orders: [{ id: horse, from: [8, -3, 0], path: [[3, -3, 0]] }] }, "gm");
  await until(async () => apart(await at("m.token", mike), [3, -3]) < 0.1 && apart(await horseOn(gm), [3, -3]) < 0.2, "the GM sends it: they ride there");
  spot.p1 = [3, -3];
  await mike.ask({ key: "E" });
  await until(async () => !(await mike.see("m.riding.driving()")), "E: Mike gets off");
  await wait(400);
  const stands = await at("m.token", mike);
  check(apart(stands, [3, -3]) > 0.4 && apart(stands, [3, -3]) < 1.6 && Math.abs((await mike.see("m.camera.position.y")) - eye) < 0.1, "... beside it: " + stands.map((n) => n.toFixed(1)));
  await until(() => ann.see("m.riding.driving()"), "Ann has the reins now");
  spot.p2 = (await at("m.token", ann)).slice(0, 2);
  await walk("p2", 5, 3);
  await until(async () => apart(await horseOn(mike), [5, 3]) < 0.1, "... and rides away");
  await ann.ask({ key: "E" });
  await until(async () => (await riders(horse)) === '[[],""]', "nobody is on it");
  await wait(1500);
  check(apart(await horseOn(mike), [5, 3]) < 0.1 && apart(await horseOn(ann), [5, 3]) < 0.1, "... it stands where she left it");

  // ---------- A cart that goes by itself, in a fight, into the next scene ----------
  // How often in a while its whole model is not simply standing there (it breathes, steps, hops).
  const sways = async (g, id, times = 12) => {
    let n = 0;
    for (let i = 0; i < times; i++) { if (!(await g.see(`m.enemies["${id}"]["node"].pivot.transform.is_equal_approx(Transform3D.IDENTITY)`))) n++; await wait(90); }
    return n;
  };
  check((await sways(ann, cart)) > 8, "an object as a creature breathes");
  bot.message({ from: "gm", to: "bot", type: "ride-set", scene: "hall", ids: [cart], change: { n: 3 } }, "gm");
  await until(() => mike.see(`not m.riding.info(m.enemies["${cart}"]).is_empty()`), "a cart (an object) with three seats");
  await wait(300);
  check((await sways(ann, cart)) === 0 && (await sways(gm, cart)) === 0, "... which as a vehicle stands still, for everybody");
  const rows = `m.dm.creature_box.get_children().filter(func(c): return "lively" in c)[0]`;
  const pickIt = async (id) => { await gm.ask({ do: `m.dm._set_selection(["${id}"])` }); await wait(300); };
  const own = (id) => sync.tokens.get(id).flags.foundry3d.lively, kindOf = (id) => game.actors.get(sync.tokens.get(id).actorId);
  await pickIt(horse);
  check(!(await gm.see(rows + ".lively_row.visible")), "one with animations of its own has no such switch");
  await pickIt(cart);
  check((await gm.see(rows + ".lively_row.visible")) && !(await gm.see(rows + ".lively.button_pressed")), "Selection: Breathes and walks is off for the cart");
  await gm.shot("6 breathes and walks");
  await gm.ask({ do: rows + ".lively.button_pressed = true" });
  await until(() => ann.see(`m.enemies["${cart}"]["node"].lively`), "... switched on");
  check((await sways(ann, cart)) > 8 && own(cart) === true, "... it breathes again");
  await gm.ask({ do: rows + ".lively.button_pressed = false" });
  await until(() => ann.see(`not m.enemies["${cart}"]["node"].lively`), "... and off");
  check(own(cart) === null, "... which is what its kind has: nothing of its own is kept");
  await gm.ask({ do: rows + ".lively.button_pressed = true" });
  await until(() => own(cart) === true, "on again");
  await gm.ask({ do: rows + ".lively_row.get_child(1).pressed.emit()" });
  await until(() => kindOf(cart).flags?.foundry3d?.lively === true && own(cart) === null, "Set for its kind: the whole kind breathes, none has its own value");
  await wait(500);
  check(await ann.see(`m.enemies["${cart}"]["node"].lively`), "... this one too");
  await gm.ask({ do: rows + ".lively.button_pressed = false" });
  await until(() => own(cart) === false, "only this one off");
  await wait(500);
  const before = [...sync.tokens].length;
  await gm.ask({ do: "m.dm._on_duplicate()" });
  await until(() => [...sync.tokens].length === before + 1, "Duplicate");
  const copy = [...sync.tokens].at(-1);
  await until(() => copy.flags.foundry3d.lively === false, "... the copy stands still as well");
  await sync.deleteEmbeddedDocuments("Token", [copy.id]).catch(() => {}); // (it throws without a map, as Foundry does)
  await wait(1200);
  await pickIt(cart);
  // Mike gets on with the character he then leaves, so nobody drives.
  spot.p1 = stands.slice(0, 2);
  await walk("p1", 4.2, 0.4); await face(mike, 5, 0);
  await mike.ask({ key: "E" });
  await until(() => mike.see("m.riding.driving()"), "Mike is on it");
  await mike.shot("6 on the cart");
  await mike.ask({ do: `m._go_into(m.party.entries.filter(func(e): return e.actorId == "${second.id}")[0])` });
  await until(() => mike.see("m.possessing"), "he plays his second character");
  await until(async () => (await riders(cart)) === '[["p:p1"],""]', "... nobody drives now");
  bot.message({ from: "gm", to: "bot", type: "enemy-orders", scene: "hall", orders: [{ id: cart, from: [5, 0, 0], path: [[10, 4, 0]] }] }, "gm");
  await until(async () => apart(await horseOn(ann, cart), [5, 0]) > 0.3, "it sets off");
  check((await sways(ann, cart, 6)) === 0 && apart(await horseOn(ann, cart), [10, 4]) > 0.3, "... and glides on its way");
  await until(async () => apart(await horseOn(ann, cart), [10, 4]) < 0.2 && apart(await other("p1", ann), [10, 4]) < 0.8, "the GM sends the cart: the first one goes along on it");
  await mike.ask({ do: `m._go_into(m.party.entries.filter(func(e): return e.actorId == "${mikeActor.id}")[0])` });
  await until(() => mike.see("not m.possessing and m.riding.driving()"), "back in the first: he drives");
  await gm.ask({ do: "m.dm._set_selection([]); m.dm._on_turn_toggle()" });
  await until(() => mike.see("m.turn_active and m.my_turn"), "a fight, his turn");
  check(!globalThis.fight.order.some((o) => o.name === "Cart"), "the cart has no turn of its own");
  await gm.ask({ do: "m.dm._on_turn_toggle()" });
  await until(() => mike.see("not m.turn_active"), "over");
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "next" }, "gm");
  await until(() => sync.tokens.get(cart).flags.foundry3d.scene === "next", "the next scene: the cart comes with him", 20);
  await until(() => mike.see("m.load_state == '' and m.riding.driving()"), "... and he is still on it", 20);
  check(sync.tokens.get(horse).flags.foundry3d.scene === "hall", "the horse stayed behind");
  await wait(6000);
  check((await riders(cart, "next")) === '[["p:p1"],"p:p1"]', "... for good");
  check(!errors.length, "no errors " + errors.splice(0).join(" "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `VEHICLES: ${problems()} problem(s)` : "VEHICLES: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
