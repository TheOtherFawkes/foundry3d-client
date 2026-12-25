// Checks creatures and characters that follow their player: by themselves once they are given, round
// walls, told to stay / go / follow by the player, played, in a fight, given on, into the next scene.
// The whole rules bot and three real games around a small stand-in for Foundry:
//   node tools/check_followers.js        (LOG=1: what they say; SHOTS=<folder>: pictures, in a window, which also checks "Go to where I look")
const path = require("path");
const { root, wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems, shots } = require("./stand_in");
const T = require(path.join(root, "rules-bot/triggers.js"));
for (const s of ['FOLLOW "Goblin"', "FOLLOW THAT player", 'FOLLOW "Goblin" "Mike"', "SPAWN warrior COUNT 2 FOR player"]) {
  let r; try { r = T.parseScript("WHEN player ENTERS\n" + s); } catch (e) { r = e.message; }
  check(typeof r === "object", "reads: " + s + (typeof r === "string" ? " " + r : ""));
}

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
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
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
  const dog = await place("Dog", -10, 0), rat = await place("Rat", -10, -2), foe = await place("Foe", 12, -5);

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

  const seenAt = (id, g = gm) => g.see(`(func(p): return [p.x, p.z]).call(m.enemies["${id}"]["node"].position)`);
  const seenChar = (key, g = gm) => g.see(`(func(p): return [p.x, p.z]).call(m.others["${key}"]["node"].position)`);
  const apart = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const doing = (id, sc = "hall") => bot.run(`stateNow("${sc}").beings.get("${id}")?.doing || ""`);
  // A player walks with the real keys' movement: their own game is put there step by step.
  const spot = { p1: [-13, 5], p2: [-13, 5] };
  const walk = async (user, x, z, as = "") => {
    const g = games[user], from = spot[user], n = Math.max(1, Math.ceil(apart(from, [x, z]) / 0.4));
    for (let i = 1; i <= n; i++) {
      spot[user] = [from[0] + ((x - from[0]) * i) / n, from[1] + ((z - from[1]) * i) / n];
      await g.ask({ do: `m.token.position = Vector3(${spot[user][0]}, 0, ${spot[user][1]})` });
      await wait(100);
    }
  };
  const order_ = (g, what, who = "{}", to = "") => g.ask({ do: `m._order("${what}", ${who}, "${to}")` });
  const entry = (id) => `m.party.entries.filter(func(e): return e.tokenId == "${id}" or e.actorId == "${id}")[0]`;
  const give = (id, on = true, scene = "hall", to = "p1") => bot.message({ from: "gm", to: "bot", type: "char-owners", id, player: to, on, scene }, "gm");

  // ---------- Given: it follows ----------
  const before = await seenAt(dog);
  await give(dog);
  await until(async () => (await doing(dog)) === "follow", "a creature given to Mike follows him by itself");
  check(sync.tokens.get(dog).disposition === 1, "... and is on the players' side");
  await until(async () => apart(await seenAt(dog), spot.p1) < 2.2, "... it comes to him", 10);
  check(apart(before, await seenAt(dog)) > 2, "... from where it stood");
  await walk("p1", -4, 5);
  const lag = [];
  for (const [x, z] of [[1, 5.5], [4, 0], [5, -5]]) { await walk("p1", x, z); lag.push(apart(await seenAt(dog), spot.p1)); }
  check(Math.max(...lag) < 6, "it keeps up on the way: " + lag.map((n) => n.toFixed(1)));
  await until(async () => apart(await seenAt(dog), spot.p1) < 2.2, "round the wall, and it stops beside him", 8);
  check(apart(await seenAt(dog), await seenAt(dog, ann)) < 0.7, "... in the same place on Ann's screen");
  // Still again soon, however slow the computer: it doesn't take one more step later.
  let still = [99, 99];
  await until(async () => { const was = still; await wait(500); still = await seenAt(dog); return apart(was, still) < 0.02; }, "it stands", 10);
  // On the GM's screen Mike is a little behind where he really is: often just where the dog will stop. That is no reason to stop farther back.
  gm.sent.length = 0;
  await gm.ask({ do: `m.others["p1"]["node"].position = Vector3(6.3, 0, -5); m._answer_route({"req": -1, "list": [{"id": "${foe}", "follow": [5, -5, 0], "lead": "p:p1", "keep": 1.3}, {"id": "${foe}", "follow": [5, -5, 0], "lead": "p:p2", "keep": 1.3}]})` });
  let ends = [];
  await until(() => (ends = gm.sent.find((m) => m.type === "route" && m.req === -1)?.list.map((r) => apart(r.points.at(-1), [5, -5])) || []).length === 2, "ways to follow");
  check(ends[0] < 1.4 && ends[1] > 1.9, "a follower stops beside its leader, wherever the GM's screen has him, but not in somebody else: " + ends.map((n) => n.toFixed(2)));
  await wait(3000);
  check(apart(still, await seenAt(dog)) < 0.1, "... and stands while he stands");
  await gm.ask({ do: `m.dm._set_selection(["${dog}"])` }); await wait(300);
  check(/following/.test(await gm.see("m.dm.behave.state.text")) && (await gm.see("m.dm.behave.move_pick.text")) === "Follows", "the GM's Selection says so: " + (await gm.see("m.dm.behave.state.text")));
  await gm.shot("1 follows");

  // ---------- Told by the player ----------
  await mike.shot("2 portraits");
  check((await mike.see("m.party.anyone_follows()")) === true, "his portraits know");
  await mike.ask({ key: "Z" });
  await until(async () => (await doing(dog)) === "", "Z: it stays here");
  await walk("p1", 5, 3);
  await wait(800);
  check(apart(await seenAt(dog), still) < 0.3, "... while he walks on");
  await mike.ask({ key: "Z" });
  await until(async () => apart(await seenAt(dog), spot.p1) < 2.2, "Z again: it comes", 8);
  await mike.ask({ do: `m.party.open_menu(${entry(dog)}, m.party.tiles[1]["button"])` });
  const items = await mike.see("range(m.party._menu.item_count).map(func(i): return m.party._menu.get_item_text(i))");
  check(items.join() === "Stay here,Go to where I look,Give to Ann", "right click on its portrait: " + items);
  await mike.shot("3 menu");
  await mike.ask({ do: "m.party._menu.hide(); m.token.rotation.y = 0.0; m.look_pitch = -0.2; m._update_camera()" });
  await order_(mike, "go", entry(dog));
  await wait(3500);
  const went = await seenAt(dog);
  if (shots) check(apart(went, spot.p1) > 2.2 && Math.abs(went[0] - spot.p1[0]) < 1 && went[1] < spot.p1[1], "Go to where I look: " + went.map((n) => n.toFixed(1)));
  await order_(mike, "follow", entry(dog));
  await until(async () => apart(await seenAt(dog), spot.p1) < 2.2, "Follow me", 8);

  // ---------- Click it, then right click ----------
  // He turns to a place, so that it is under the crosshair.
  const face = async (x, z, y) => mike.ask({ do: `m.token.rotation.y = atan2(-(${x} - m.token.position.x), -(${z} - m.token.position.z)); m.look_pitch = atan2(${y} - 0.85, Vector2(${x} - m.token.position.x, ${z} - m.token.position.z).length()); m._update_camera()` });
  const middle = "m.get_viewport().get_visible_rect().size / 2.0";
  const strikes = (globalThis.strikes = []);
  F.flowStep = async ({ kind, attacker, target }) => { globalThis.strikes.push([kind, attacker.name, target.name]); throw new Error("only a test"); };
  await mike.ask({ do: `m._pick_target("e:${dog}", false)` });
  await wait(400);
  await face(9, 5, 0);
  await wait(200);
  if (shots) check(/Right click: Dog goes there/.test(await mike.see(`m.followers.hint(${middle})`)), "Dog picked: " + await mike.see(`m.followers.hint(${middle})`));
  await mike.ask({ do: `m.followers.command(${middle})` });
  if (shots) await until(async () => apart(await seenAt(dog), [9, 5]) < 1, "right click on the ground: it goes there", 10);
  else await wait(1000);
  if (shots) await until(async () => (await doing(dog)) === "", "... and stays"); // (without drawing no ground is hit)
  await face(12, -5, 0.5);
  await wait(200);
  check(/Right click: Dog attacks/.test(await mike.see(`m.followers.hint(${middle})`)), "over a creature: " + await mike.see(`m.followers.hint(${middle})`));
  await mike.shot("3b attack hint");
  await mike.ask({ do: `m.followers.command(${middle})` });
  await until(async () => apart(await seenAt(dog), [12, -5]) < 1.8, "right click on it: it goes there", 12);
  check(strikes.length === 1 && strikes[0].join() === "attack,Dog,Foe", "... and attacks once: " + JSON.stringify(strikes));
  bot.message({ from: "p2", to: "bot", type: "party-order", do: "attack", who: [{ tokenId: dog }], target: { id: foe } }, "p2");
  await wait(600);
  check(strikes.length === 1 && /isn't yours/.test(errors.splice(0).join()), "Ann can't tell his dog");
  await mike.ask({ do: "m._clear_targets()" });
  check((await mike.see(`m.followers.command(${middle})`)) === false, "nothing picked: a right click does nothing");
  await order_(mike, "follow", entry(dog));
  await until(async () => apart(await seenAt(dog), spot.p1) < 2.2, "Follow me", 10);
  errors.length = 0;

  // ---------- Another character of his ----------
  await mike.ask({ do: `m._go_into(${entry(second.id)})` });
  await until(() => mike.see("m.possessing"), "Mike plays his second character");
  await until(async () => (await doing(dog)) === "follow", "... the dog goes with whoever he plays");
  spot.p1 = await mike.see("[m.token.position.x, m.token.position.z]");
  await walk("p1", 10, 4);
  await until(async () => apart(await seenAt(dog), spot.p1) < 2.2, "... there", 8);
  check(apart(await seenChar("p1"), spot.p1) > 3, "the first one stands where he left it");
  await order_(mike, "follow", entry(mikeActor.id));
  await until(async () => apart(await seenChar("p1"), spot.p1) < 2.2, "... until it is told to follow", 10);
  await walk("p1", 10, -4);
  await until(async () => apart(await seenChar("p1"), spot.p1) < 2.2 && apart(await seenChar("p1", ann), spot.p1) < 2.2, "... it does, on Ann's screen too", 8);
  check(apart(await seenChar("p1"), await seenAt(dog)) > 0.4, "the two don't stand in each other");
  // Into the dog, and back.
  await mike.ask({ do: `m._go_into(${entry(dog)})` });
  await until(() => mike.see("m.possess_enemy"), "Mike plays the dog");
  await until(async () => (await doing(dog)) !== "follow", "... it goes where he goes");
  spot.p1 = await mike.see("[m.token.position.x, m.token.position.z]");
  await walk("p1", 5, 0);
  await until(async () => apart(await seenChar("p1"), spot.p1) < 2.4, "... and the first one follows the dog", 8);
  await mike.ask({ do: `m._go_into(${entry(mikeActor.id)})` });
  await until(() => mike.see("not m.possessing"), "back in the first");
  spot.p1 = await mike.see("[m.token.position.x, m.token.position.z]");
  await walk("p1", 3, 5);
  await until(async () => apart(await seenAt(dog), spot.p1) < 2.2, "the dog follows again", 8);
  check(!errors.length, "no errors " + errors.splice(0).join(" "));

  // ---------- A fight ----------
  await gm.ask({ do: "m.dm._set_selection([]); m.dm._on_turn_toggle()" });
  await until(() => gm.see("m.dm.turn_on"), "a fight");
  if (errors.length) console.log(errors.splice(0));
  check(fight.order.map((o) => o.name).sort().join() === "Ann,Dog,Mike,Second", "the dog is in it with the players, the rat isn't: " + fight.order.map((o) => o.name));
  const stood = await seenAt(dog);
  await walk("p1", 3, 3);
  await wait(700);
  check(apart(stood, await seenAt(dog)) < 0.2, "nobody follows in a fight");
  for (let i = 0; i < 6 && fight.order[fight.at].name !== "Dog"; i++) { bot.message({ from: "gm", to: "bot", type: "turn-next", scene: "hall" }, "gm"); await wait(500); }
  const was = await seenAt(dog);
  bot.message({ from: "p1", to: "bot", type: "party-order", do: "go", who: [{ tokenId: dog, path: [[was[0] + 1, was[1], 0]] }] }, "p1");
  await until(async () => Math.abs((await seenAt(dog))[0] - was[0]) > 0.7, "on its own turn he sends it a square without playing it", 5);
  await mike.ask({ key: "X" });
  await until(() => mike.see("m.possess_enemy and m.my_turn"), "X: he plays it on its own turn");
  await mike.ask({ key: "Enter" });
  await until(() => fight.order[fight.at].name !== "Dog", "... and ends it");
  await mike.ask({ do: `m._go_into(${entry(mikeActor.id)})` });
  await gm.ask({ do: "m.dm._on_turn_toggle()" });
  await until(() => gm.see("not m.dm.turn_on"), "the fight is over");
  await until(async () => (await doing(dog)) === "follow", "... and it follows again");

  // ---------- Given on, the next scene ----------
  await order_(mike, "give", entry(dog), "p2");
  await until(async () => (await ann.see("m.party.entries.size()")) === 2 && !(await mike.see("m.party.entries")).some((e) => e.tokenId === dog), "Give to Ann: it is hers");
  await until(async () => apart(await seenAt(dog), await seenChar("p2")) < 2.3, "... and goes to her", 12);
  await give(rat);
  await until(async () => (await doing(rat)) === "follow", "the rat is Mike's now");
  await bot.run(`runBlock(T.parseScript("WHEN player ENTERS\\nFOLLOW \\"Foe\\"").body, { sc: stateNow("hall"), trigger: { name: "T" }, key: "p:p1", who: { kind: "player", userId: "p1", name: "Mike" }, that: null, x: 0, z: 0, test: null, stopped: false, logic: stateNow("hall").logic })`);
  await until(async () => apart(await seenAt(foe), await seenChar("p1")) < 2.6, 'FOLLOW "Foe": that one too, whoever it belongs to', 15);
  bot.message({ from: "gm", to: "bot", type: "player-move", userId: "p1", x: -12, z: -5, y: 0, scene: "hall" }, "gm");
  await until(async () => apart(await seenAt(rat), [-12, -5]) < 2.3, "Mike is put behind the wall: the rat goes along at once", 3);
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "next" }, "gm");
  await until(() => sync.tokens.get(rat).flags.foundry3d.scene === "next" && sync.tokens.get(dog).flags.foundry3d.scene === "next", "the next scene: both are there", 20);
  check(sync.tokens.get(foe).flags.foundry3d.scene === "hall", "... the foe stayed");
  await until(async () => (await doing(rat, "next")) === "follow", "... and follow there");
  await give(rat, false, "next");
  await wait(500);
  check(sync.tokens.get(rat).disposition === -1, "taken away again: it is on its own side");
  await wait(500);
  check(!errors.length, "no errors " + errors.splice(0).join(" "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `FOLLOWERS: ${problems()} problem(s)` : "FOLLOWERS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
