// Checks that whoever gets another place in a carved cave stands on the floor there, on everybody's screen and in
// Foundry: put down by the GM, sent, by scripts, followers, a pulled cart, somebody who comes back. The whole rules
// bot, a GM's and a player's game around a small stand-in for Foundry:
//   node tools/check_cave_moves.js        (LOG=1: what they say)
const fs = require("fs"), os = require("os"), path = require("path");
const { spawnSync } = require("child_process");
const { root, wait, check, until, newId, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");
const bin = path.join(root, "Godot"), tmp = fs.mkdtempSync(path.join(os.tmpdir(), "cave-")), out = path.join(tmp, "cave.json");
const godot = process.env.GODOT || path.join(bin, fs.readdirSync(bin).filter((f) => /^Godot_v.*(linux\.x86_64|win64\.exe)$/.test(f)).pop());
spawnSync(godot, ["--headless", "--path", path.join(root, "client"), "res://tests/cave_move_check.tscn", "--", "--out=" + out], { timeout: 120000, env: { ...process.env, XDG_DATA_HOME: tmp, APPDATA: tmp } });
const cave = JSON.parse(fs.readFileSync(out, "utf8")), scene = { format: 1, rock: { ...cave.scene.rock }, spawn: null, sky: { k: "dark" }, distance: { on: 0 }, lighting: { on: 1, amb: 1 } };
delete scene.rock.w; delete scene.rock.f; // (plain: no pictures of the library)
const low = cave.spots.reduce((a, b) => (a[2] < b[2] ? a : b)), high = cave.spots.reduce((a, b) => (a[2] > b[2] ? a : b));
scene.spawn = [low[0], low[1], low[2]];
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(scene)));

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
  globalThis.Folder = { create: async (d) => { const f = new Doc({ id: newId("folder"), ...d }); game.folders.push(f); return f; } };
  Actor.TYPES = ["base", "character", "monster"];
  const sync = game.scenes.get("sync");
  const mikes = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: mikes.id });
  let made = 0;
  const place = async (name, p, flags = {}) => {
    const a = await Actor.create({ id: String(++made).padStart(16, "A"), name, type: "monster", system: { hp: { value: 4, max: 4 } } });
    const [t] = await sync.createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + p[0] * 100, y: 4950 + p[1] * 100, elevation: p[2], disposition: 1, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0, ...flags } } }]);
    return t.id;
  };
  const ogre = await place("Ogre", low), dog = await place("Dog", low, { behave: JSON.stringify({ move: "follow", whom: "Mike" }) });
  const cart = await place("Cart", low, { ride: { m: "haul", r: 1, n: 2 } });
  const F = require(path.join(root, "rules-bot/foundry.js"));
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in", 30);
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "Mike is in the cave", 30);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has it open", 60);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await until(async () => (await gm.see("m.enemies.size()")) === 3 && (await mike.see("m.enemies.size()")) === 3, "both see everybody", 20);

  errors.length = 0; // (the stand-in has no music)
  const node = (g, id) => g.see(`(func(p): return [p.x, p.z, p.y]).call(m.enemies["${id}"]["node"].position)`);
  const me = (g) => g.see("(func(p): return [p.x, p.z, p.y]).call(" + (g === mike ? "m.token" : 'm.others["p1"]["node"]') + ".position)");
  const flat = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const about = (a, b, by = 0.3) => flat(a, b) < by && Math.abs(a[2] - b[2]) < 0.3;
  // On a floor with room for it (in no wall), as the cave itself has it.
  const stands = (g, p) => g.see(`m.view.rock.gap(Vector3(${p[0]}, ${p[2]}, ${p[1]}), 0.15) >= 0.0 and absf(m.view.rock.near(Vector2(${p[0]}, ${p[1]}), ${p[2]}, 1.0) - (${p[2]})) < 0.3`);
  const token = (id) => { const t = sync.tokens.get(id); return [(t.x - 4950) / 100, (t.y - 4950) / 100, t.elevation / (sync.grid.distance || 1)]; };
  const drop = (id, p) => gm.ask({ do: `m.dm._send_move("${id}", Vector2(${p[0]}, ${p[1]}), 0.0, ${p[2]})` });
  const script = (who, action, extra = {}) => bot.run(`(async () => { const sc = stateNow("hall"); await runAction(${JSON.stringify(action)}, { sc, trigger: { id: "t", name: "test" }, logic: { triggers: [], checkpoints: new Map([["up", { name: "up", x: ${high[0]}, z: ${high[1]}, y: ${high[2]} }]]) }, who: ${JSON.stringify(who)}, key: "e:x", label: "test", x: ${low[0]}, z: ${low[1]}, y: ${low[2]}, ...${JSON.stringify(extra)} }); })()`);

  // ---------- The GM puts it down ----------
  for (const [p, q, name] of [[low, high, "straight to a high floor"], [high, low, "straight to a low one"], [low, high, "and up again"]]) {
    await drop(ogre, q);
    let between = 0;
    const t0 = Date.now();
    while (Date.now() - t0 < 1500) {
      const at = await node(mike, ogre);
      if (!about(at, p) && !about(at, q)) between++;
      await wait(15);
    }
    check(about(await node(mike, ogre), q) && about(await node(gm, ogre), q), name + ": it is there on both screens " + (await node(gm, ogre)));
    check(!between, "... at once: it is never seen on the way");
    check(about(token(ogre), q), "... and in Foundry: " + token(ogre));
  }
  await wait(3000);
  check(about(await node(mike, ogre), high) && about(await node(gm, ogre), high), "... and it stays there");
  for (const p of cave.spots) {
    await drop(ogre, p);
    await wait(400);
    if (!about(await node(gm, ogre), p) || !about(token(ogre), p)) check(false, "put on " + p + ": " + (await node(gm, ogre)) + " / " + token(ogre));
  }
  check(true, "put on every floor in turn");
  await drop(ogre, cave.way[0]);
  await wait(500);
  bot.message({ from: "gm", to: "bot", type: "enemy-orders", scene: "hall", orders: [{ id: ogre, from: cave.way[0], path: cave.way.slice(1) }] }, "gm");
  await wait(700);
  check(!about(await node(gm, ogre), cave.way.at(-1)), "sent: it walks");
  await until(async () => about(await node(gm, ogre), cave.way.at(-1), 0.4), "... up the tunnel, to its end", 40);
  check(about(token(ogre), cave.way.at(-1), 0.4), "... in Foundry too: " + token(ogre));

  // ---------- The player, the dog that follows, the cart they pull ----------
  bot.message({ from: "gm", to: "bot", type: "enemy-move", id: cart, x: low[0] + 0.4, z: low[1], y: low[2], rot: 0 }, "gm");
  await wait(300);
  await bot.run(`(async () => { const sc = stateNow("hall"); riders.hook(sc, "${cart}", "p:p1", 1.6, { x: ${low[0]}, z: ${low[1]}, y: ${low[2]}, rot: 0 }); await ridesChanged(sc); })()`);
  await wait(500);
  for (const p of [high, low, high]) {
    bot.message({ from: "gm", to: "bot", type: "player-move", scene: "hall", userId: "p1", x: p[0], z: p[1], y: p[2] }, "gm");
    await until(async () => about(await me(mike), p) && about(await me(gm), p), "the GM puts Mike on " + p.map((n) => n.toFixed(1)));
    await until(async () => flat(await node(gm, cart), p) < 2.2, "... his cart comes along", 5);
    await wait(2800);
    for (const [name, id] of [["cart", cart], ["dog", dog]]) {
      if (id === dog && flat(token(dog), p) > 3) { check(false, "the dog didn't come: " + token(dog)); continue; }
      const a = await node(gm, id), b = await node(mike, id), t = token(id);
      check((await stands(gm, a)) && (await stands(gm, b)) && (await stands(gm, t)) && flat(a, t) < 0.5, `... the ${name} stands on the floor, in no wall: ${a.map((n) => n.toFixed(1))} / ${t.map((n) => n.toFixed(1))}`);
    }
  }

  // ---------- Scripts ----------
  await drop(ogre, low);
  await wait(300);
  await script({ kind: "enemy", id: ogre, name: "Ogre" }, { op: "teleport", checkpoint: "up" });
  await wait(600);
  check(about(await node(mike, ogre), high) && about(token(ogre), high), "TELEPORT up: " + token(ogre));
  const had = new Set(sync.tokens.map((t) => t.id));
  await script({ kind: "scene" }, { op: "spawn", kind: "skeleton-minion", count: 5, at: { x: high[0], z: high[1] } });
  await wait(1500);
  const born = sync.tokens.filter((t) => !had.has(t.id)).map((t) => t.id);
  check(born.length === 5, "SPAWN without a LEVEL, set off far below: five of them");
  for (const id of born) check((await stands(gm, token(id))) && (await stands(mike, await node(mike, id))), "... on a floor: " + token(id));
  await script({ kind: "scene" }, { op: "place", kind: "rock", size: 1, at: { x: high[0], z: high[1] } });
  await wait(300);
  const rock = await bot.run(`JSON.stringify(stateNow("hall").worldProps.at(-1))`);
  check(await stands(gm, [JSON.parse(rock)[1], JSON.parse(rock)[2], JSON.parse(rock)[8]]), "PLACE: " + rock);

  // ---------- Coming back ----------
  await wait(1500);
  const was = await me(gm);
  games.p1.quit();
  delete games.p1;
  game.users.get("p1").active = false;
  Hooks.call("userConnected", game.users.get("p1"), false);
  await wait(1500);
  const again = await enter("p1", bot);
  await until(() => again.see("m.joined and m.load_state == ''"), "Mike comes back", 60);
  await wait(1500);
  const now = await again.see("(func(p): return [p.x, p.z, p.y]).call(m.token.position)");
  check(about(now, was), "... where he stood: " + now);
  await until(async () => (await again.see("m.enemies.size()")) >= 3, "he sees them");
  check(about(await node(again, ogre), high) && (await stands(again, await node(again, cart))), "... on their floors");
  check(!errors.length, "no errors " + errors.splice(0).join(" "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `CAVE MOVES: ${problems()} problem(s)` : "CAVE MOVES: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
