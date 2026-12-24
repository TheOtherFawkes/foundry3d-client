// Checks the hotkeys in the real game, the GM's and a player's: none is used twice in one mode, and
// none does anything while somebody types. And that the weapon's range is read in metres.
//   node tools/check_keys.js        (LOG=1: what they say; SHOTS=<folder> under xvfb-run: pictures)
const { wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

files.set("hall.json", Buffer.from(JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] })));
files.set("worlds/w/foundry3d-scenes/hall.json", files.get("hall.json"));
if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const hero = await Actor.create({ name: "Gret", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: hero.id });
  const beast = await Actor.create({ name: "Goblin", type: "monster", system: { hp: { value: 4, max: 4 } } });
  await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: beast.id, width: 1, x: 5000, y: 4700, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + beast.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot), mike = await enter("p1", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  for (const g of [gm, mike]) await g.ask({ size: [1920, 1080] });

  const H = "load('res://tests/keys_help.gd')";
  const twice = await gm.see(`${H}.twice()`);
  check(!twice.length, "no key is used twice in one mode" + (twice.length ? ": " + twice.join("; ") : ""));

  const typing = async (g, mode, where) => {
    const r = await g.see(`${H}.typing(m, "${mode}")`);
    check(r && r.fields > 0 && !r.bad.length, `${where}: ${r?.fields} fields, no hotkey does anything in them` + (r?.bad.length ? ": " + r.bad.slice(0, 8).join("; ") : ""));
  };
  for (const scene of [true, false]) {
    const mode = scene ? "gm_scene" : "gm_play";
    await gm.ask({ do: `m.dm._set_edit_mode(${scene})` });
    await gm.ask({ do: "m.panels.open_all(true)" });
    await wait(500);
    await typing(gm, mode, scene ? "Scene mode" : "Play mode");
    await gm.ask({ do: "m.dm._on_save_as()" });
    await wait(200);
    await typing(gm, mode, "... with Save as open");
    await gm.ask({ do: "m.dm.save_dialog.hide()" }).catch(() => {});
  }
  const q = await gm.see("m.view.fx.quality");
  await gm.ask({ do: "m.get_viewport().gui_release_focus()" });
  await gm.ask({ key: "F2" });
  check((await gm.see("m.view.fx.quality")) !== q, "without a field they work");

  for (const [name, open, shut] of [["macros", "m.macro_editor.toggle()", "m.macro_editor.close()"],
    ["chat and dice", "m.roll_log.toggle()", "m.roll_log.close()"], ["Characters", "m.char_creator.open()", "m.char_creator.close()"]]) {
    await mike.ask({ do: open });
    await wait(400);
    await mike.shot("keys_" + name.replace(/ /g, "_"));
    await typing(mike, "player", "player, " + name);
    await mike.ask({ do: shut });
    await wait(100);
  }

  // The range: decided in squares, read in metres.
  const line = (squares) => mike.see(`load('res://reach.gd').line("Goblin", "Sword", ${squares}, load('res://reach.gd').judge({"bands": [{"to": 1, "label": "In reach"}], "tooFar": "Too far"}, ${squares}, true))`);
  for (const [squares, want] of [[1.0, "Goblin: 1.5 m. In reach (Sword)"], [1.04, "Goblin: 1.5 m. In reach (Sword)"], [1.1, "Goblin: 1.65 m. Too far (Sword)"], [10, "Goblin: 15.0 m. Too far (Sword)"]]) {
    const got = await line(squares.toFixed(2));
    check(got === want, `${squares} squares: "${got}"`);
  }
  await mike.ask({ do: "m.my_targets = ['e:' + str(m.enemies.keys()[0])]" });
  await until(async () => / m\./.test(await mike.see("m.hud.target_label.text")) || / m( |$)/.test(await mike.see("m.hud.target_label.text")), "under the crosshair: metres", 4);
  const under = await mike.see("m.hud.target_label.text"), far = await mike.see("m.token.position.distance_to(m.enemies.values()[0]['node'].position)");
  check(!/square/.test(under) && Math.abs(parseFloat(under.split(": ")[1]) - far * 1.5) < 0.1, `... "${under}" for ${far.toFixed(2)} squares`);
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `KEYS: ${problems()} problem(s)` : "KEYS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
