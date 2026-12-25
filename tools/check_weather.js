// Checks wind, smoke, and who is inside: the GM's controls, what a player sees and hears, the
// flag that rules modules read. The whole rules bot and two real games around a stand-in for Foundry:
//   node tools/check_weather.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const path = require("path");
const { shots, wait, check, until, Doc, Actor, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

const folders = new Set(["foundry3d-textures", "worlds/w/foundry3d-scenes"]);
class FilePicker {
  static async browse(_s, dir) {
    if (!folders.has(dir)) throw new Error("no such folder");
    return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, file) {
    const b = Buffer.from(await file.arrayBuffer());
    files.set(dir + "/" + file.name, b);
    if (file.name === "hall.json") files.set("hall.json", b); // the stand-in's shown scene lies there
    return { path: dir + "/" + file.name };
  }
}
Object.assign(globalThis, { foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } } });
globalThis.JournalEntry = class extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); game.journal.push(j); return j; } };

// A roofed room with a door gap in the south, open land around it, a fire inside and one outside.
const scene = { format: 1, rooms: [{ p: [[-6, -6], [2, -6], [2, 2], [-6, 2]], h: 2.5, roof: 1 }], doors: [[-2, 2]], effects: [[-5, -5, "smoke", 0], [6, 4, "smoke", 0], [4, 6, "fire", 0]],
  lights: [{ x: -4, z: -2, y: 0, b: 2, d: 7, c: "ffaa55", neg: 0 }], lighting: { on: 1, amb: 55 }, sky: { k: "day" },
  props: [["pillar", 8, 0, 0, 1, -1], ["pillar", -4.5, -1, 0, 1, -1]], spawn: [-2, 5, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(scene)));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  const a = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: a.id });
  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot), mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  await until(() => gm.see("m.joined"), "the GM is in");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  const picture = async (name, g = mike) => { if (shots) { await wait(700); await g.ask({ shot: path.join(shots, name + ".png") }); } };
  const token = () => game.scenes.get("sync").tokens.find((t) => t.name === "Mike");
  const place = () => token()?.flags.foundry3d.place;
  const W = "m.view.fx.weather.", UI = "m.dm.builder.weather_ui";
  const stand = (x, z, yaw) => mike.ask({ do: `m.token.position = Vector3(${x}, 0, ${z}); m.token.rotation.y = ${yaw}` });

  await gm.ask({ size: [1500, 900] });

  // Inside and outside.
  await until(() => place()?.inside === false, "the token knows that he is outside", 8);
  await stand(-2, -2, 0.9);
  await until(() => place()?.inside === true, "... and in the room that he is inside", 8);
  check(place().weather === "clear", "... with the weather");

  // Wind without rain, by the GM's own controls.
  const sound = (g) => g.see(`${W}_layers.has('wind') and ${W}_layers['wind']['sound'].playing`);
  await stand(6, 8, 0.3);
  await wait(500);
  check(!(await sound(mike)), "a breeze of 1 m/s is silent");
  await gm.ask({ do: "m.dm._set_edit_mode(false); m.panels.open_window('dm.world')" });
  await gm.ask({ do: `${UI}['w'].value = 9.0` });
  await until(() => mike.see(`m.view.weather_over != null and m.view.weather_over['k'] == 'clear' and m.view.weather_over['w'] == 9.0`), "9 m/s of wind in clear weather reach the player");
  await until(() => sound(mike), "... who hears it");
  await until(() => place()?.wind === 9, "... and the token's flag has it", 8);
  const smoke = "m.get_tree().get_nodes_in_group('in_wind')";
  await until(() => mike.see(`${smoke}.filter(func(p): return p.gravity.x > p.get_meta('gravity').x + 0.4).size() == 2`), "the wind takes the smoke and fire outside along, not those inside", 8);
  check(await mike.see(`${W}_layers['wind']['node'].visible`), "streaks fly by");
  await picture("wind");
  const loud = () => mike.see(`${W}_layers['wind']['sound'].volume_db`);
  await wait(1500);
  const out = await loud();
  await stand(-5, -5.3, 2.5);
  await wait(2500);
  const inn = await loud(), hz = await mike.see("AudioServer.get_bus_effect(AudioServer.get_bus_index('Weather'), 0).cutoff_hz");
  check(inn < out - 5 && hz < 8000, `inside it is softer and duller (${out.toFixed(1)} -> ${inn.toFixed(1)} dB, ${Math.round(hz)} Hz)`);

  // Smoke, placed with the Light tool.
  await gm.ask({ do: "m.dm._set_edit_mode(true); m.dm._set_tool('light')" });
  await gm.ask({ do: "m.dm.fx_panel.kind.select(2); m.dm.fx_panel._pick_kind(2); m.dm.fx_panel.dim.value = 5.0" });
  await gm.ask({ do: "m.panels.open_all(false)" });
  await wait(400);
  const spot = await gm.see("(func(p): return [p.x, p.y]).call(m.dm.camera.unproject_position(Vector3(-3, 0, -3)))");
  await gm.ask({ mouse: { at: [spot] } });
  await until(() => mike.see("m.view.lights.size() == 2 and m.view.lights[1]['neg'] == 2"), "smoke reaches the player", 12);
  await wait(700);
  const hidden = (x, z, x2, z2) => mike.see(`m.view.fx.dark_between(Vector3(${x}, 0, ${z}), Vector3(${x2}, 0, ${z2}))`);
  check(await hidden(-5, -5, 0, 0), "who is behind thick smoke isn't seen");
  check(!(await hidden(-5, 4, 1, 4)), "the wall keeps it in: outside one sees");
  check(await mike.see("m.view.fx.light_at(Vector3(-3, 0, -2)) > 0"), "the lamp still lights the place");
  await stand(1, 1, 0.8);
  await picture("smoke_far");
  await stand(-1.5, -1.5, 0.9);
  await picture("smoke_in");
  await picture("smoke_gm", gm);
  await gm.ask({ do: "m.dm._inspect_light_set(1, 'e', 0.2)" });
  await until(() => mike.see("m.view.lights.size() > 1 and m.view.lights[1].get('e') == 20.0"), "a haze of 20 %", 8);
  check(!(await hidden(-5, -5, 0, 0)), "... through which one is seen");
  await picture("haze");
  await stand(-2, 9, 0);
  await picture("house");
  console.log(problems() ? `WEATHER: ${problems()} problem(s)` : "WEATHER: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
