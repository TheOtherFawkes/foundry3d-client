// Checks the ring that shows how far one's weapon reaches, and the distance under the crosshair:
// a real player's game with the whole rules bot and the Mörk Borg rules around a small stand-in for
// Foundry. Needs a screen (SHOTS = where its pictures go):
//   SHOTS=<folder> node tools/check_reach.js        (LOG=1: what they say)
const { wait, check, until, Actor, relay, newWorld, files, server, shots, startBot, startGame, problems } = require("./stand_in");

const hills = new Float32Array(32 * 32).map((_v, i) => 0.25 * Math.sin((i % 32) * 1.3) * Math.sin(Math.floor(i / 32) * 1.1));
const TERRAIN = { at: [-16, -16], cell: 1, blocks: { "0,0": Buffer.from(hills.buffer).toString("base64") } };
const land = { format: 1, textures: [{ t: "grass", s: 2, r: 0, c: "ffffff" }], base: 0, sky: { k: "day" }, spawn: [0, 0, 0], terrain: TERRAIN };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(land)));
if (!process.env.LOG) console.warn = console.error = () => {};
if (!shots) { console.log("Needs a screen: set SHOTS=<folder>."); process.exit(1); }
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  newWorld("morkborg");
  CONFIG.MB.itemEquipmentTypes = ["weapon"];
  const gret = await Actor.create({ name: "Gret", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } },
    items: [{ name: "Sword", type: "weapon", system: { equipped: true, weaponType: "melee", damageDie: "d6" } }, { name: "Bow", type: "weapon", system: { equipped: false, weaponType: "ranged", damageDie: "d6" } }] });
  for (const i of gret.items) i.getRollData = () => i.system;
  await game.users.get("p1").update({ character: gret.id });
  const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 4, max: 4 } } });
  await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: goblin.id, width: 1, x: 4950, y: 4650, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  game.users.get("p1").active = true;
  const mike = games.p1 = await startGame("p1", bot);
  await mike.ask({ join: 1 });
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  await mike.ask({ size: [1280, 800] });
  await until(() => mike.see("m.enemies.size() == 1"), "they see a goblin");
  const look = async (yaw, pitch) => { await mike.ask({ do: `m.token.rotation.y = ${yaw}; m.look_pitch = ${pitch}; m._update_camera()` }); await wait(300); };
  const size = () => mike.see("[m.reach_ring.visible, m.reach_ring.material_override.get_shader_parameter('far')]");
  await look(0, -0.1);
  const line = await mike.see("m.hud.target_label.text");
  check(/: 4\.5 m\. Too far \(Sword\)$/.test(line) && await mike.see("m.hud.target_label.is_visible_in_tree()"), "the distance stands under the crosshair: " + line);
  let r = await size();
  check(r[0] && Math.abs(r[1] - 1) < 0.001, "a sword has its ring, 1.5 m around the feet: " + JSON.stringify(r));
  await look(0, -0.7);
  await mike.shot("ring_sword");

  // What it was that looked like the border of the map: the same ring at a bow's range.
  await mike.ask({ do: "var o = m.Reach.make_ring(); o.name = 'Old'; m.add_child(o); m.Reach.size_ring(o, Vector3.ZERO, 30.0)" });
  await look(0.3, 0);
  await mike.shot("ring_old_bow");
  await mike.ask({ do: "m.get_node('Old').queue_free()" });
  await gret.items.find((i) => i.name === "Sword").update({ "system.equipped": false });
  await gret.items.find((i) => i.name === "Bow").update({ "system.equipped": true });
  Hooks.call("updateItem", gret, {});
  await until(async () => !(await size())[0], "a bow has none");
  await look(0.3, 0);
  await mike.shot("ring_bow");
  await look(0, -0.1);
  await until(async () => /4\.5 m\. In range \(Bow\)$/.test(await mike.see("m.hud.target_label.text")), "... but its distance");
  await gret.items.find((i) => i.name === "Bow").update({ "system.equipped": false });
  Hooks.call("updateItem", gret, {});
  await until(async () => (await size())[0], "bare hands have one again");

  // The player's own settings, with the mouse.
  await mike.ask({ do: "m.settings.open(); m.settings._tabs.current_tab = 3" });
  await wait(300);
  await mike.shot("ring_settings");
  const spot = async (key, part = 0.5) => { const p = await mike.see(`(func(c): return [c.global_position.x + c.size.x * ${part}, c.global_position.y + c.size.y / 2]).call(m.settings._widgets['${key}'][0])`); return p; };
  await mike.ask({ mouse: { at: [await spot("reach_ring_width", 0.8)] } });
  await mike.ask({ mouse: { at: [await spot("reach_ring_color")] } });
  await wait(300);
  check(await mike.see("m.settings._widgets['reach_ring_color'][0].get_popup().visible"), "a click on the colour opens the colours");
  await mike.shot("ring_colours");
  await mike.ask({ do: "m.settings._widgets['reach_ring_color'][0].get_popup().hide()" });
  await mike.ask({ do: "m.settings._widgets['reach_ring_color'][0].color_changed.emit(Color(0.2, 0.6, 1.0, 1.0))" });
  await mike.ask({ do: "m.settings.close()" });
  const wide = await mike.see("m.settings.value('reach_ring_width')");
  await look(0, -0.7);
  await mike.shot("ring_changed");
  check(wide > 30 && Math.abs(await mike.see("m.reach_ring.material_override.get_shader_parameter('width')") - wide / 150) < 0.001, `the line is as wide as set: ${wide} cm`);
  check(await mike.see("m.reach_ring.material_override.get_shader_parameter('color').is_equal_approx(Color(0.2, 0.6, 1.0, 1.0))"), "... and has the colour that was picked");
  await mike.ask({ do: "m.settings.open()" });
  await mike.ask({ mouse: { at: [await spot("reach_ring", 0.1)] } });
  await mike.ask({ do: "m.settings.close()" });
  await wait(200);
  check(!(await size())[0], "switched off it is gone");
  const kept = await mike.see("(func(c): return [c.load('user://settings.cfg'), c.get_value('settings', 'reach_ring'), c.get_value('settings', 'reach_ring_color').to_html()]).call(ConfigFile.new())");
  check(kept[0] === 0 && kept[1] === false && kept[2] === "3399ffff", "all of it is kept on this computer");
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `REACH: ${problems()} problem(s)` : "REACH: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
