// Uses every control for the sky, the draw distance and the landscape on the horizon as the GM, and
// looks on the player's screen whether it does what it says. Needs no Foundry:
//   node tools/check_sky.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const path = require("path");
const { shots, wait, check, until, clone, Doc, Actor, newId, newWorld, relay, files, root, server, startBot, startGame, problems } = require("./stand_in");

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

// An older scene: open land, a room, and a sky that was never chosen.
const scene = { format: 1, rooms: [{ p: [[-9, -7], [-3, -7], [-3, -1], [-9, -1]], h: 2.5 }], grounds: [{ p: [[-3, -3], [3, -3], [3, 3], [-3, 3]], h: [], f: -1, y: 0, u: 1 }],
  props: [["pillar", 0, -60, 0, 6, -1], ["pillar", 4, -60, 0, 6, -1]], sky: { k: "dark" }, spawn: [3, 2, 0] };
files.set("hall.json", Buffer.from(JSON.stringify(scene)));
files.set("worlds/w/foundry3d-scenes/hall.json", Buffer.from(JSON.stringify(scene)));

// The host's own picture, no panorama and with an awkward shape.
files.set("foundry3d-textures/Own sky.png", require("fs").readFileSync(path.join(root, "client/assets/textures/backdrops/Hills.png")));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot, id === "p1")).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  newWorld("other");
  const a = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: a.id });
  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  check(await gm.see("m.view.sky['k'] == 'image'") || await gm.see("m.dm.loaded_scene != ''"), "the empty world has a sky");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);

  const B = "m.dm.builder.";
  const rect = async (expr) => {
    await gm.ask({ do: `for s in [${expr}]: for p in m.find_children("*", "ScrollContainer", true, false): if p.is_ancestor_of(s): p.ensure_control_visible(s)` }).catch(() => {});
    await wait(100);
    return gm.see(`${expr}.get_global_rect()`);
  };
  const click = async (expr) => { const r = await rect(expr); await gm.ask({ mouse: { at: [[r[0] + Math.min(r[2] / 2, 12), r[1] + r[3] / 2]] } }); };
  const type = async (expr, text) => {
    await click(expr + ".get_line_edit()");
    await gm.ask({ do: `${expr}.get_line_edit().select_all()` });
    await gm.ask({ type: text });
    await gm.ask({ key: "Enter" });
  };
  // Chosen in the picture browser, as the button in World opens it.
  const sky = async (name, button = "sky_button") => {
    await gm.ask({ do: `${B}${button}.pressed.emit()` });
    const v = "m.dm._browsers['sky']._viewer";
    check(await gm.see(`${v}.visible`), "the skies open as pictures");
    if (/^(Dark|The usual)/.test(name)) return gm.ask({ do: `${v}._none.pressed.emit()` });
    const at = await gm.see(`${v}._keys.map(func(k): return ${v}._list._items[k]["name"]).find("${name.replace("My picture: ", "")}")`);
    check(at >= 0, `... with ${name}`);
    await gm.ask({ do: `${v}._show_alone(${at})` });
    await gm.ask({ do: `${v}._use.pressed.emit()` });
  };
  const both = async (expr, text, seconds = 12) => { await until(() => gm.see(expr), text + " (GM)", 5); await until(() => mike.see(expr), text + " (player)", seconds); };
  const S = "m.view.fx.sky.", env = "m.view.env.";
  const picture = async (name) => { if (shots) for (const [n, g] of [["gm", gm], ["player", mike]]) await g.ask({ shot: path.join(shots, `${name}_${n}.png`) }); };

  await gm.ask({ size: [1500, 1900] });
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.panels.open_all(false)" });
  await gm.ask({ do: "m.panels.open_window('dm.world')" });
  await wait(400);
  await both("m.view.sky.get('t', '').ends_with('Day with clouds.jpg')", "an older scene with open land has the open sky");
  await until(() => mike.see(`${S}_held.size() == 5`), "the player has its pictures", 20);
  // As WebP, which is smaller, but not shrunk as other pictures are.
  const own = require("fs").readFileSync(path.join(root, "client/assets/textures/skies/Day with clouds.jpg"));
  const lib = [...files.keys()].find((f) => /^foundry3d-library\/webp-\d+\/assets\/textures\/skies\/Day with clouds\.jpg\.webp$/.test(f));
  const sharp = require(path.join(root, "rules-bot/node_modules/sharp"));
  check(lib && files.get(lib).length < own.length && (await sharp(files.get(lib)).metadata()).width === (await sharp(own).metadata()).width, "... from Foundry, in full size: " + lib);
  check(await mike.see(`load('res://textures.gd').library()['file:skies/Dusk.jpg']['path'].contains('library/')`), "... and none of its own");
  check(await gm.see(`${B}sky_button.text == 'Day with clouds'`), "the button says so");
  check(await mike.see(`${env}fog_enabled and ${env}fog_depth_end == 150.0`), "the player's view fades out at 150 m");
  check(await gm.see(`not ${env}fog_enabled`), "the GM's doesn't");
  await picture("start");

  for (const n of ["Clear day", "Dusk", "Overcast", "Starry night", "Stormy", "Sunset"]) {
    await sky(n);
    await both(`m.view.sky.get('t', '') == 'file:skies/${n}.jpg' and ${S}_held.has('file:skies/${n}.jpg')`, "sky " + n);
  }
  await picture("sunset");
  await sky("My picture: Own sky");
  await both(`m.view.sky.get('t', '') == 'file:Own sky.png' and ${S}_held.has('file:Own sky.png')`, "a picture of one's own");
  await sky("Dark (no sky, indoors)");
  await both(`m.view.sky['k'] == 'dark' and ${env}background_mode == Environment.BG_COLOR and not ${S}_veil.visible`, "Dark: no sky and nothing on the horizon");
  check(await gm.see(`not ${B}parts['horizon'].visible`), "... so its settings are hidden");
  await sky("Day with clouds");
  await both(`${env}background_mode == Environment.BG_SKY`, "the sky is back");
  await gm.ask({ do: `${B}time_from.select(1)\n\t${B}time_from.item_selected.emit(1)` });
  await both("m.view.sky.get('h') == 12.0", "Time of day: Fixed hour");
  await gm.ask({ do: `${B}time_slider.value = 21` });
  await both(`m.view.sky.get('h') == 21.0 and ${S}_held.has('file:skies/Starry night.jpg')`, "at 21:00 the night sky comes");
  // Another picture for the night, and for dusk.
  await picture("night-usual");
  check(await gm.see(`${B}parts['sky_times'].visible and ${B}sky_times['night'].text == 'Starry night' and ${B}sky_times['dusk'].text == 'Dusk'`), "with an hour, dusk and night show their usual skies");
  await sky("Moonlit night", "sky_times['night']");
  await both(`m.view.sky.get('night') == 'file:skies/Moonlit night.jpg' and ${S}_held.has('file:skies/Moonlit night.jpg') and not ${S}_held.has('file:skies/Starry night.jpg') and ${S}_sky_mat.get_shader_parameter('has_a')`, "the night's sky is another one");
  check(await gm.see(`${B}sky_times['night'].text == 'Moonlit night'`), "... as its button says");
  await picture("night-moon");
  await sky("Sunset", "sky_times['dusk']");
  await gm.ask({ do: `${B}time_slider.value = 18` });
  await both(`m.view.sky.get('dusk') == 'file:skies/Sunset.jpg' and ${S}_held.has('file:skies/Sunset.jpg') and not ${S}_held.has('file:skies/Dusk.jpg')`, "so is the one at dusk");
  await picture("dusk-sunset");
  await sky("Stormy");
  await both("m.view.sky.get('night') == 'file:skies/Moonlit night.jpg' and m.view.sky.get('t') == 'file:skies/Stormy.jpg'", "another sky for the day leaves them");
  await gm.ask({ do: `${B}time_from.select(2)\n\t${B}time_from.item_selected.emit(2)` });
  await both("m.view.sky.get('c') == 1 and m.view.sky.get('dusk') == 'file:skies/Sunset.jpg' and m.view.sky.get('night') == 'file:skies/Moonlit night.jpg'", "the world clock uses them too");
  await until(() => { const s = JSON.parse(files.get("worlds/w/foundry3d-scenes/hall.json")).sky; return s.night === "file:skies/Moonlit night.jpg" && s.dusk === "file:skies/Sunset.jpg"; }, "they are saved with the scene", 15);
  await sky("The usual one", "sky_times['night']");
  await both("not m.view.sky.has('night') and m.view.sky.has('dusk')", "back to the usual night");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await both("m.view.sky.get('night') == 'file:skies/Moonlit night.jpg'", "undo");
  await sky("Day with clouds");
  await gm.ask({ do: `${B}time_from.select(0)\n\t${B}time_from.item_selected.emit(0)` });
  await both("not m.view.sky.has('h')", "None: the sky keeps its own light");
  check(await gm.see(`not ${B}parts['sky_times'].visible`), "... and no dusk or night to choose");

  const D = (k) => `${B}distance_ui['${k}']`;
  await type(D("d"), "40");
  await both("m.view.distance['d'] == 40.0", "Draw distance 40 is typed");
  await until(() => mike.see(`${env}fog_depth_end == 40.0 and m.camera.far < 45.0`), "... the player sees 40 m far");
  check(await gm.see(`not ${env}fog_enabled and m.camera.far > 1000.0`), "... the GM as far as before");
  await picture("near");
  await gm.ask({ do: "m.dm.builder._add_sel({'t': 'prop', 'i': m.view.props.keys()[0]})" });
  await wait(300);
  await gm.ask({ do: "m.dm._inspect_object_set(m.view.props.keys()[0], 'far', true)" });
  await until(() => mike.see("m.view.sees_always() and m.camera.far == 4000.0"), "Always visible: the player sees that object beyond it");
  await picture("always");
  // Several objects at once, with fog on them; and where the scene's own fog starts.
  await gm.ask({ do: "m.dm.builder._add_sel({'t': 'prop', 'i': m.view.props.keys()[1]})" });
  await wait(300);
  check(await gm.see(`${B}parts['picked_objects'].visible and not ${B}far_check.button_pressed`), "two objects picked: their shared settings show");
  await gm.ask({ do: `${B}far_check.button_pressed = true` });
  await wait(300);
  await gm.ask({ do: `${B}far_fog.value = 40.0` });
  const fogged = (n) => `m.view.props.values().filter(func(o): return o.get('far', false) and is_equal_approx(o.get('fa', 0.0), ${n})).size() == 2`;
  await both(fogged(0.4), "40 % fog on both, for the player too");
  await wait(1000);
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await both(fogged(0), "Undo takes the fog off both");
  await gm.ask({ do: "m.dm.undo_step(true)" });
  await both(fogged(0.4), "Redo puts it back");
  await gm.ask({ do: `${B}fog_ui['on'].button_pressed = true` });
  await both("m.view.fog.get('on') == 1 and m.view.fog['st'] == 30.0", "Fog starts 30 m away unless told otherwise");
  await type(`${B}fog_ui['st']`, "12");
  await both("m.view.fog['st'] == 12.0", "Distance fog starts at 12 m");
  await until(() => mike.see(`${env}fog_depth_begin == 12.0`), "... on the player's screen");
  await gm.ask({ do: `${B}fog_ui['on'].button_pressed = false` });
  await type(D("d"), "2500");
  await both("m.view.distance['d'] == 2500.0", "Draw distance above the arrows' range");
  await click(D("on"));
  await both("m.view.distance['on'] == 0", "Draw distance off");
  check(await mike.see(`not ${env}fog_enabled`), "... nothing fades for the player");
  await click(D("on"));
  for (const [i, k] of ["clouds", "mountains", "hills", "trees"].entries()) {
    await click(D(k));
    await both(`m.view.distance['${k}'] == 0 and ${S}_veil_mats[0].get_shader_parameter('shown')[${i}] == 0.0`, `without ${k}`);
  }
  await until(() => mike.see(`${S}_held.size() == 1`), "the player's horizon is empty");
  await click(D("trees"));
  await both(`${S}_veil_mats[0].get_shader_parameter('shown')[3] > 0.0`, "trees again");
  await type(D("size"), "250");
  await both(`m.view.distance['size'] == 250.0 and is_equal_approx(${S}_veil_mats[1].get_shader_parameter('tall').w, 0.085 * 2.5)`, "Their height 250 %");
  await picture("tall");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  await both("m.view.distance['size'] == 100.0", "undo");
  check(await gm.see("m.view.distance == {'on': 1, 'd': 2500.0, 'trees': 1, 'hills': 0, 'mountains': 0, 'clouds': 0, 'size': 100.0}"), "... only the last change");
  // Saved and opened again.
  await until(() => { const s = JSON.parse(files.get("worlds/w/foundry3d-scenes/hall.json")); return s.distance?.clouds === 0 && s.distance.size === 100 && s.props[0][18] === 1 && s.sky.k === "image"; }, "it is saved with the scene", 15);
  await gm.ask({ do: "m.dm._new_scene()" });
  check(await gm.see("m.view.sky['k'] == 'image' and m.view.distance['clouds'] == 1"), "a new scene has the open sky and everything on the horizon");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.view.distance['clouds'] == 0"), "opened again it is as it was", 20);
  // No red line in the far distance: the ring of the weapon's reach only shows for short reaches.
  check(await mike.see("not m.reach_ring.visible or m.get_script().get_script_constant_map()['Reach'].RING_MOST <= 8.0"), "no ring far away on the player's screen");
  console.log(problems() ? `SKY: ${problems()} problem(s)` : "SKY: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
