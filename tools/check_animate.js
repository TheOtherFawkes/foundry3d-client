// Checks every way to have somebody do an animation: the GM's Animate menu, a player's own macro and
// a trigger, for players' characters, creatures, friendly ones, objects, flat pictures and whoever is
// played with Play as, in the shown scene and in another one, as the GM and a player see it.
// The whole rules bot and two real games around a small stand-in for Foundry:
//   node tools/check_animate.js        (LOG=1: what they say)
const fs = require("fs");
const path = require("path");
const { root, wait, check, until, newId, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

// Two kinds of message with one name: the bot's switch quietly takes the first.
const source = fs.readFileSync(path.join(root, "rules-bot/bot.js"), "utf8").replace(/\r\n/g, "\n");
const handler = source.match(/^async function \w+\([^\n]*\n(?:(?!^}$)[^\n]*\n)*?      case "enemy-place": (?:(?!^}$)[^\n]*\n)*/m)[0];
const names = [...handler.matchAll(/^      case "([^"]+)"/gm)].map((m) => m[1]);
const twice = names.filter((n, i) => names.indexOf(n) !== i);
check(names.length > 80 && !twice.length, `each of the ${names.length} messages has a name of its own${twice.length ? ", but not " + twice : ""}`);

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json", "worlds/w/foundry3d-scenes/cave.json"]) files.set(f, Buffer.from(hall));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error") errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const people = [];
  for (const [n, u] of [["Mike", "p1"], ["Ann", "p2"]]) {
    const a = await Actor.create({ name: n, type: "hero", ownership: { default: 0, [u]: 3 }, system: { hp: { value: 5, max: 5 } } });
    await game.users.get(u).update({ character: a.id });
    people.push(a);
  }
  const place = async (name, scene, x, more = {}, disposition = -1) => {
    const a = await Actor.create({ name, type: "monster", system: { hp: { value: 4, max: 4 } } });
    const [t] = await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 5000 + x * 100, y: 5000, elevation: 0, disposition, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene, rot: 0, ...more } } }]);
    return t.id;
  };
  const look = (l) => ({ look: JSON.stringify({ v: 1, ...l }) });
  const who = {
    "an enemy": await place("Goblin", "hall", -4),
    "a friendly NPC": await place("Innkeeper", "hall", -2, {}, 1),
    "an object as a creature": await place("Mimic", "hall", 0, look({ obj: "chest" })),
    "a flat picture": await place("Ghost", "hall", 2, look({ flat: 1, pic: "foundry3d-pictures/p1/none.png" })),
  };
  const far = await place("Bat", "cave", 0);

  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  const ann = await enter("p2", bot);
  await until(() => ann.see("m.joined and m.load_state == ''"), "another player is in", 30);
  const open = async (scene) => {
    await gm.ask({ do: `m._open_scene('${scene}')` });
    await until(() => gm.see(`m.dm.loaded_scene == '${scene}' and m.load_state == ''`), `the GM has ${scene} open`, 20);
    await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  };
  await open("hall");
  await until(async () => (await gm.see("m.enemies.size()")) === 4 && (await gm.see("m.others.size()")) === 2, "the GM sees everybody");

  errors.length = 0; // (Foundry's playlists, which the stand-in leaves out)

  // What a body is doing: its own clip, or the moves of a whole body.
  const doing = (b) => `(func(a): return a.acts > a.get_meta('was', 0) or a.loop_clip != "" or a.acting or absf(a.moves.ahead) + absf(a.moves.side) + absf(a.moves.up) + absf(a.moves.pitch) + absf(a.moves.roll) + absf(a.moves.yaw) + absf(a.moves.tall) + a.moves.lie > 0.03).call(${b})`;
  const body = (id) => (id.startsWith("p") ? `m.others["${id}"]["node"]` : `m.enemies["${id}"]["node"]`);
  const own = "m.my_shadow", ownToo = "m.my_body";
  const rest = async (list) => { for (const [g, b] of list) await g.ask({ do: `${b}.set_meta('was', ${b}.acts)` }); };
  const pick = (list) => gm.ask({ do: `m.dm.selection.assign(${JSON.stringify(list.filter((i) => !i.startsWith("p")))}); m.dm.picked_players.assign(${JSON.stringify(list.filter((i) => i.startsWith("p")))})` });
  const animate = (id) => gm.ask({ do: `for i in m.dm.act_menu.get_popup().item_count: if str(m.dm.act_menu.get_popup().get_item_metadata(i)) == "${id}": m.dm._on_act(i)` });
  const seen = async (list, text) => {
    for (const [g, b, where] of list) await until(() => g.see(doing(b)), `${text}: ${where}`, 6);
    check(!errors.length, `${text}: no error ${errors.splice(0).join(" ")}`);
  };
  const moves = await gm.see("m.dm.Avatar.Moves.MOVES.keys()");
  const once = (await gm.see("m.dm.Avatar.Moves.MOVES.keys().filter(func(k): return not m.dm.Avatar.Moves.MOVES[k].has('loop'))"))[0];
  const loop = moves.includes("talk") ? "talk" : "dance";

  // ---------- The GM's menu ----------
  const everybody = Object.values(who).concat("p1");
  for (const [name, id] of [...Object.entries(who), ["a player's character", "p1"]]) {
    const list = [[gm, body(id), "on the GM's screen"], [ann, body(id), "on another player's"], ...(id === "p1" ? [[mike, own, "on their own"], [mike, ownToo, "on their own, looking down"]] : [])];
    for (const act of [once, loop]) {
      await pick([id]);
      await rest(list);
      await animate(act);
      await seen(list, `${name}, ${act}`);
      await animate("");
      await wait(900);
    }
  }
  await pick(everybody);
  await animate("keep");
  await animate(loop);
  const kept = (g, b) => g.see(`${b}.kept`);
  for (const [g, b, where] of [...everybody.map((i) => [ann, body(i), i]), [mike, own, "own shadow"], [mike, ownToo, "own body"]]) {
    await until(async () => (await kept(g, b)) === loop, `all at once, it goes on: ${where}`, 6);
  }
  await animate("");
  await until(async () => (await kept(ann, body(who["an enemy"]))) === "" && (await kept(mike, ownToo)) === "", "Stop ends it", 6);
  await animate("keep");
  check(!errors.length, "no error " + errors.splice(0).join(" "));

  // ---------- The player's own choice: Q, and a hotkey ----------
  const onAll = [[mike, own, "on their own screen"], [mike, ownToo, "on their own, looking down"], [ann, body("p1"), "on another player's"], [gm, body("p1"), "on the GM's"]];
  const choose = (id) => mike.ask({ do: `m._open_acts(); for i in m.acts_menu.item_count: if str(m.acts_menu.get_item_metadata(i)) == "${id}" and not m.acts_menu.is_item_disabled(i): m.acts_menu.index_pressed.emit(i); m.acts_menu.hide()` });
  await mike.ask({ key: "Q" });
  await until(() => mike.see("m.acts_menu.visible"), "Q opens the list of animations");
  const offered = await mike.see(`m.dm.Avatar.Moves.MOVES.keys().all(func(k): return range(m.acts_menu.item_count).any(func(i): return str(m.acts_menu.get_item_metadata(i)) == k))`);
  check(offered, "with every one of them");
  await mike.shot("animate-menu");
  await mike.ask({ do: "m.acts_menu.hide()" });
  await rest(onAll);
  await choose(once);
  await seen(onAll, `a player chooses ${once}`);
  await wait(1500);
  const goesOn = async (what) => { for (const [g, b, where] of onAll) await until(async () => (await kept(g, b)) === what, `${what || "nothing"} goes on ${where}`, 6); };
  await mike.ask({ do: "m.hud.hotbar.set_slot(9, m._slot_choices().filter(func(c): return c.has('action') and str(c['action'].get('id', '')) == 'dance')[0])" });
  await mike.ask({ key: "0" });
  await goesOn("dance");
  await mike.ask({ key: "0" });
  await goesOn("");
  await wait(400);
  await choose("sit");
  await goesOn("sit");
  await mike.ask({ do: "m.token.position += Vector3(0.6, 0, 0)" });
  await goesOn("");
  await wait(400);
  await choose("sleep");
  await goesOn("sleep");
  await choose("");
  await goesOn("");
  check(!errors.length, "no error " + errors.splice(0).join(" "));

  // ---------- Macros and triggers ----------
  await rest([[mike, own], [ann, body("p1")]]);
  await people[0].setFlag("foundry3d", "macros", JSON.stringify([{ id: "wave", name: "Wave", script: `ACT ${once}` }]));
  mike.bot.message(await mike.see('{"from": "p1", "to": "bot", "type": "macro-run", "id": "wave"}'));
  await seen([[mike, own, "on their own screen"], [ann, body("p1"), "on another player's"]], "a player's macro");
  await rest([[ann, body(who["an enemy"])], [mike, own]]);
  await bot.run(`(async () => { for (const name of ["Goblin", "Mike"]) await runAction({ op: "act", name, act: "${once}", seconds: 0, keep: false }, { sc: stateNow("hall"), trigger: { name: "Bell" }, who: {}, x: 0, z: 0 }); })()`);
  await seen([[ann, body(who["an enemy"]), "a creature"], [mike, own, "a player"]], "a trigger");

  // ---------- Another scene than the players', and Play as ----------
  await open("cave");
  await until(() => gm.see(`m.enemies.has("${far}")`), "the GM sees the creature there");
  await pick([far]);
  await animate(once);
  await seen([[gm, body(far), "on the GM's screen"]], "in a scene the players aren't in");
  await open("hall");
  await until(() => gm.see(`m.enemies.has("${who["an enemy"]}")`), "the GM is back");
  for (const [name, id] of [["a creature", who["an enemy"]], ["a player's character", "p1"]]) {
    await pick([id]);
    await gm.ask({ do: `m.dm.selected_player = "${id === "p1" ? id : ""}"; m.dm.selected_id = "${id === "p1" ? "" : id}"; m.dm._on_play_as()` });
    await until(() => gm.see("m.possessing"), `the GM plays ${name}`);
    await until(() => gm.see("m.my_shadow.model != null and m.my_shadow.visible"), "... and has its body");
    for (const act of [once, loop]) {
      const list = [[gm, own, "on their own body"], [ann, body(id), "on a player's screen"]];
      await rest(list);
      gm.bot.message({ from: "gm", to: "bot", type: "animate", scene: "hall", who: [id === "p1" ? { userId: id } : { id }], act, keep: false });
      await seen(list, `Play as ${name}, ${act}`);
      if (act === once) check((await gm.see("m.my_shadow.acts - m.my_shadow.get_meta('was', 0)")) === 1, "... once, not twice");
      await wait(1500);
      gm.bot.message({ from: "gm", to: "bot", type: "animate", scene: "hall", who: [id === "p1" ? { userId: id } : { id }], act: "", keep: false });
      await wait(900);
    }
    await gm.ask({ do: "m._send({'type': 'unpossess'})" });
    await until(async () => !(await gm.see("m.possessing")), "... and stops", 6);
  }
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `ANIMATE: ${problems()} problem(s)` : "ANIMATE: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
