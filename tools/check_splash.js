// Checks the picture behind the log-in screens: our own, then the GM's, the world's, the game system's,
// and how the GM sets it. The whole rules bot and real games around a small stand-in for Foundry; no
// real Foundry is ever touched.
//   node tools/check_splash.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const { tmp, root, wait, check, until, List, relay, newWorld, files, server, startBot, startGame, problems, Actor } = require("./stand_in");
const fs = require("fs"), path = require("path");

if (!process.env.LOG) console.warn = console.error = () => {};

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, got = { gm: [], p1: [], p2: [] };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    if (relay[shown].d.to !== "all" && relay[shown].d.to !== id) continue;
    got[id]?.push(relay[shown].d);
    games[id]?.message(relay[shown].d);
  } }, 10);
  newWorld("morkborg");
  const pic = (n) => fs.readFileSync(path.join(root, n));
  const MODULE = pic("rules-bot/systems/morkborg/splash.jpg"), OTHER = pic("client/skins/morkborg/" + fs.readdirSync(path.join(root, "client/skins/morkborg")).find((f) => f.endsWith(".png")));
  const FP = { fails: false, browse: async (_s, dir) => ({ files: [...files.keys()].filter((f) => f.startsWith(dir + "/")) }), createDirectory: async () => {},
    upload: async (_s, folder, file) => { if (FP.fails) return false; files.set(`${folder}/${file.name}`, Buffer.from(await file.arrayBuffer())); return { path: folder + "/" + file.name }; } };
  globalThis.foundry = { applications: { apps: { FilePicker: { implementation: FP } } } };
  const known = () => JSON.parse(files.get("foundry3d-splash/w.json") || "{}");

  // ---------- Before anybody has logged in ----------
  const mike = await startGame("p1", null);
  await mike.ask({ size: [1280, 720] });
  const screen = (g) => g.see("m.splash.shown");
  // As Foundry's answer at its log-in page gives it.
  const data = (world) => `m.link._on_join_data([{"world": ${JSON.stringify(world)}, "users": [{"_id": "p1", "name": "Mike", "role": 1}], "activeUsers": []}])`;
  const look = async (g, world, want, why) => {
    await g.ask({ do: "m.splash.reset()" });
    await g.ask({ do: data(world) });
    await until(async () => (await screen(g)) === want, why);
    await wait(150);
    check((await screen(g)) === want, why + " (and stays)");
  };
  await mike.ask({ do: "m.link.world_known.connect(func(w): m.splash.find(m.link.base_url, w))" });
  check((await screen(mike)) === "" && (await mike.see("m.splash.visible and m.splash.size == m.get_viewport().get_visible_rect().size")), "our own picture fills the first screen: " + (await mike.see("str(m.splash.visible, m.splash.size, m.get_viewport().get_visible_rect().size)")));
  // The opening screens: on the screen, below the die of our own picture (its lower edge at 0.52 of the height).
  const screens = async (name, panel, code) => {
    if (code) await mike.ask({ do: code });
    for (const [w, h] of [[1280, 720], [1024, 600], [1920, 1080]]) {
      await mike.ask({ size: [w, h] });
      const r = await mike.see(`m.${panel}.get_global_rect()`);
      check((await mike.see(`m.${panel}.visible`)) && r[0] >= 0 && r[0] + r[2] <= w && r[1] + r[3] <= h && r[1] >= h * 0.52, `${name} at ${w}x${h}: ` + r.map(Math.round));
      const v = await mike.see("m.splash.get_node('Version').get_global_rect()");
      check((await mike.see("m.splash.get_node('Version').is_visible_in_tree()")) && v[0] + v[2] <= w && v[0] + v[2] >= w - 20 && v[1] >= 0 && v[1] <= 20 && v[1] + v[3] < r[1], `the version is top right (${v.map(Math.round)})`);
      await mike.shot(`opening-${name}-${w}`);
    }
    await mike.ask({ size: [1280, 720] });
  };
  await screens("start", "start_panel");
  await screens("server", "connect_panel", "m._pick_role('player')");
  await screens("user", "user_panel", `m._on_users_received([{"id": "p1", "name": "Mike", "role": 1, "active": false}, {"id": "p2", "name": "Ann", "role": 1, "active": true}])`);
  await screens("name", "user_panel", "m._on_users_received([])");
  await screens("gm", "gm_panel", `m._show_gm_login([{"id": "bot", "name": "RulesBot", "gm": true, "active": false}, {"id": "gm", "name": "GM", "gm": true, "active": false}])`);
  await mike.ask({ do: "m.gm_status.text = \"The rules bot couldn't start: there is no answer from Foundry at http://localhost:30000. Is it running?\"" });
  await screens("gm-status", "gm_panel");
  await mike.ask({ do: "m._show_only(m.start_panel)" });
  await mike.press("Settings");
  await mike.shot("opening-settings");
  await mike.ask({ key: "Escape" });
  await look(mike, { id: "w" }, "", "a server without the module's folder: our own stays");
  files.set("maps/my world.png", OTHER);
  await look(mike, { id: "w", background: "maps/my%20world.png" }, "maps/my%20world.png", "the world's own from Foundry shows");
  await look(mike, { id: "w", background: "maps/gone.png" }, "", "one that is gone: our own");
  files.set("maps/bad.png", Buffer.from("not a picture"));
  await look(mike, { id: "w", background: "maps/bad.png" }, "", "one that isn't a picture: our own");

  // ---------- The bot shares the system's ----------
  const bot = startBot();
  await until(() => known().system === "foundry3d-splash/morkborg.jpg", "the bot puts the rules module's picture into Foundry");
  check(files.get("foundry3d-splash/morkborg.jpg")?.equals(MODULE) && known().picture === "", "as it is, and names no picture of the GM");
  await look(mike, { id: "w" }, "foundry3d-splash/morkborg.jpg", "Mörk Borg's shows once the address is known");
  await mike.ask({ do: "m._show_only(m.user_panel)" });
  await mike.shot("splash-morkborg");
  await look(mike, { id: "w", background: "maps/my%20world.png" }, "maps/my%20world.png", "the world's own from Foundry goes before it");
  await bot.run("shareSplash()");
  check([...files.keys()].filter((f) => f.startsWith("foundry3d-splash/")).length === 2, "starting again stores nothing twice");

  // ---------- The GM's ----------
  await wait(1200);
  game.users.get("gm").active = true;
  const gm = (games.gm = await startGame("gm", bot));
  gm.bot = bot;
  await gm.ask({ size: [1280, 720] });
  await gm.ask({ join: 1 });
  await until(() => gm.see("m.joined"), "the GM is in");
  check(await gm.see("not m.splash.visible"), "in the game the picture is gone");
  await gm.ask({ do: "m.dm._on_file_menu(5)" });
  await until(() => gm.see("m.dm.splash.visible and m.dm.splash.choose.text == 'Picture: the usual one' and m.dm.splash.preview.texture != null"), "File > Log-in picture... shows the usual one");
  const own = path.join(tmp, "My castle.png");
  fs.writeFileSync(own, OTHER);
  await gm.ask({ do: `m.pictures.upload(m.dm.splash._use, '${own}', 'splash')` });
  await until(() => known().picture === "foundry3d-splash/My castle.png", "a picture from the GM's computer is the new one");
  check(files.get("foundry3d-splash/My castle.png")?.equals(OTHER), "stored as it is");
  await until(() => gm.see("m.dm.splash.note.text.begins_with('Saved') and m.dm.splash.choose.text == 'Picture: My castle' and m.dm.splash.preview.texture != null"), "and the GM sees it");
  await wait(400);
  await gm.shot("splash-gm");
  await look(mike, { id: "w", background: "maps/my%20world.png" }, "foundry3d-splash/My castle.png", "players get the GM's, before the world's own");
  bot.message({ to: "bot", from: "p1", type: "splash-set", picture: "maps/bad.png" });
  await wait(300);
  check(known().picture === "foundry3d-splash/My castle.png", "a player can't change it");
  await bot.run("shareSplash()");
  check(known().picture === "foundry3d-splash/My castle.png", "it is still the one after a restart of the bot");
  FP.fails = true;
  await gm.ask({ do: "m.dm.splash._use('')" });
  await until(() => gm.see("m.dm.splash.note.text.contains('refused')"), "Foundry refuses: the GM reads it");
  FP.fails = false;
  await gm.ask({ do: "m.dm.splash._use('')" });
  await until(() => known().picture === "", "The usual one takes it back");
  await look(mike, { id: "w" }, "foundry3d-splash/morkborg.jpg", "and players see the system's again");

  // ---------- Another server ----------
  await mike.ask({ do: "m._on_back_pressed()" });
  check((await screen(mike)) === "" && (await mike.see("m.splash.visible")), "Back: our own again");
  await mike.ask({ do: data({ id: "w" }) });
  await mike.ask({ do: "m.splash.reset()" });
  await wait(600);
  check((await screen(mike)) === "", "an answer that comes late changes nothing");

  // ---------- Until the player stands in the scene ----------
  await look(mike, { id: "w" }, "foundry3d-splash/morkborg.jpg", "the picture is there again");
  await wait(1200); // (as Foundry would, the bot sees them come)
  mike.bot = bot;
  games.p1 = mike;
  game.users.get("p1").active = true;
  await mike.ask({ join: 1 });
  await until(() => mike.see("m.making and m.char_creator.is_open()"), "a player without a character makes one");
  check(await mike.see("m.splash.visible and m.splash.shown == 'foundry3d-splash/morkborg.jpg'"), "the log-in picture stays behind it");
  await wait(400);
  await mike.shot("splash-making");
  await until(() => mike.see("m.char_creator.types.size() == 1"), "there is something to make");
  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.roll_box.visible"), "they roll one");
  await mike.ask({ do: "m.load_layer.visibility_changed.connect(func(): if m.load_layer.visible: m.set_meta('behind', m.load_picture.visible and m.load_picture.texture == m.splash.texture))" });
  await mike.ask({ do: "m.get_tree().process_frame.connect(func(): if not m.splash.visible and not m.load_layer.visible and not m.in_scene: m.set_meta('grass', true))" });
  await mike.press("Play " + (await mike.see("m.char_creator.roll_name.text")));
  await until(() => mike.see("m.joined and m.load_state == '' and m.in_scene and not m.splash.visible"), "the picture goes once they stand in the scene", 40);
  check(await mike.see("m.get_meta('behind', false)"), "it is also behind the loading screen of the first scene");
  check(!(await mike.see("m.has_meta('grass')")), "the empty world never shows");
  await mike.ask({ do: "m.in_scene = false" });
  await mike.ask({ do: "m._load_begin('hall')" });
  await mike.shot("splash-loading");
  await mike.ask({ do: "m._load_end()" });
  await mike.ask({ do: "m.in_scene = true" });
  await mike.ask({ do: "m._load_begin('cave')" });
  check(!(await mike.see("m.load_picture.visible or m.splash.visible")), "the next scenes load without it");

  // ---------- A system without one ----------
  check(require("../rules-bot/systems.js").splash("dnd5e") === null && require("../rules-bot/systems.js").splash("../x") === null, "a system without a picture has none");
  for (const g of [mike, gm]) g.quit();
  console.log(problems() ? `SPLASH: ${problems()} problems` : "SPLASH: all right");
  process.exit(problems() ? 1 : 0);
})();
