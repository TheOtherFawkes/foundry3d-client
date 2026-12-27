// A 3D model as the whole scene, from the GM's computer to a player's: File > New from 3D model..., stored in Foundry
// (a small one sent in pieces, a big one read by the bot itself and stored in parts), downloaded by a player's build,
// walked through, its door opened, resized and put back. Needs no Foundry:
//   node tools/check_scene_model.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say; MODEL=<glb>: that one, for the pictures, with SIZE=<%> and WALK)
const fs = require("fs");
const path = require("path");
const { tmp, wait, check, until, Doc, Actor, newId, newWorld, relay, files, server, startBot, startGame, problems } = require("./stand_in");

const folders = new Set(["worlds/w/foundry3d-scenes"]);
let hiccup = 0; // so many uploads fail
class FilePicker {
  static async browse(_s, dir) {
    if (!folders.has(dir)) throw new Error("no such folder");
    return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, file) {
    if (/\.\d+\.glb$/.test(file.name) && hiccup-- > 0) throw new Error("lost");
    files.set(dir + "/" + file.name, Buffer.from(await file.arrayBuffer()));
    return { path: dir + "/" + file.name };
  }
}
Object.assign(globalThis, { foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } } });
globalThis.JournalEntry = class extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); game.journal.push(j); return j; } };
const stored = () => [...files.keys()].filter((f) => f.startsWith("foundry3d-models/")).map((f) => f.slice(17));

// The same model with `more` bytes of nothing behind it.
function bigger(glb, more) {
  const n = glb.readUInt32LE(12);
  const json = JSON.parse(glb.toString("utf8", 20, 20 + n));
  const bin = Buffer.concat([glb.subarray(28 + n), Buffer.alloc(more, 7)]);
  json.buffers[0].byteLength = bin.length;
  let text = Buffer.from(JSON.stringify(json));
  text = Buffer.concat([text, Buffer.alloc((4 - (text.length % 4)) % 4, 32)]);
  const head = Buffer.alloc(20), mid = Buffer.alloc(8);
  head.write("glTF"); head.writeUInt32LE(2, 4); head.writeUInt32LE(28 + text.length + bin.length, 8); head.writeUInt32LE(text.length, 12); head.write("JSON", 16);
  mid.writeUInt32LE(bin.length, 0); mid.write("BIN\0", 4);
  return Buffer.concat([head, text, mid, bin]);
}

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const enter = async (id, bot, bare) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot, bare)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  newWorld("other");
  const a = await Actor.create({ name: "Mike", type: "hero", ownership: { default: 0, p1: 3 }, system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: a.id });
  delete process.env.FOUNDRY3D_MODELS;
  const bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");

  const small = path.join(tmp, "My House.glb"), big = path.join(tmp, "Big.glb");
  if (process.env.MODEL) fs.copyFileSync(process.env.MODEL, small);
  else await gm.ask({ do: `var f = FileAccess.open("${small}", FileAccess.WRITE)\n\tf.store_buffer(load("res://tests/test_house.gd").new().make())` });
  if (process.env.MODEL) process.env.FOUNDRY3D_MODELS = await gm.see("ProjectSettings.globalize_path('user://models')"); // (not in pieces: it takes long)
  const UI = "m.dm.model_ui.";
  const open = async (file, name) => {
    await gm.ask({ do: `${UI}read("${file}", ${UI}_begin)` });
    await until(() => gm.see("m.dm.save_dialog != null and m.dm.save_dialog.visible and not m.view.hull.busy()"), `${name}: read, and its scene asks for a name`, 40);
    console.log("         " + (await gm.see("m.dm.status_label.text")));
  };
  const named = (name) => gm.ask({ do: `m.dm.save_edit.text = "${name}"\n\tm.dm.save_dialog.hide()\n\tm.dm._on_save_as_confirmed()` });

  await gm.ask({ do: `${UI}read("/x/thing.c4d", ${UI}_begin)` });
  check((await gm.see("m.dm.note_dialog.dialog_text")).includes(".glb"), "a file of another kind: says what to export instead");
  await gm.ask({ do: "m.dm.note_dialog.hide()" });

  // ---------- A small one, to a bot on another computer ----------
  await open(small, "a small model");
  check((await gm.see("m.dm.save_edit.text")) === "My-House", "... its name is suggested");
  await named("house");
  if (process.env.SIZE) await gm.ask({ do: `${UI}_size.value = ${process.env.SIZE}` });
  await until(() => gm.see("m.dm.loaded_scene == 'house' and m.dm._all_stored() and not m.dm.has_unsaved()"), "... sent in pieces, and the scene saved after it", 40);
  const id = await gm.see("m.view.hull.spec['id']");
  check(process.env.MODEL || stored().includes(id + ".glb") && files.get(`foundry3d-models/${id}.glb`).equals(fs.readFileSync(small)), "... Foundry has the very same file");
  const scene = JSON.parse(files.get("worlds/w/foundry3d-scenes/house.json"));
  check(scene.model?.id === id && (process.env.MODEL || (scene.doors.length === 1 && scene.doors[0][7] === "Door_front")), "... and the scene names it and its door: " + JSON.stringify([scene.model, scene.doors]));

  await gm.ask({ do: "m.dm.view.spawn = Vector3(0, 0, 6)\n\tm.dm._check_unsaved()" });
  await gm.ask({ do: "m.dm._on_show_to_players()" });
  await until(() => relay.some((r) => r.d.type === "scene-shown"), "shown to the players", 20);
  const mike = await enter("p1", bot, true);
  await until(() => mike.see("m.joined and m.load_state == '' and m.load_name == 'house'"), "a player's build loads it", 60);
  check(await mike.see(`FileAccess.file_exists("user://models/${id}.glb") and m.view.hull.problem == "" and not m.view.hull.busy() and m.view.hull.box().size.y > 1.0`), "... and has the model");
  await gm.shot("gm above");
  if (process.env.MODEL) {
    // WALK="x,z x,z ...;yaw|...": the player walks there from the first of them, for a picture each.
    for (const [i, one] of (process.env.WALK || "").split("|").entries()) {
      if (!one) continue;
      const [way, yaw] = one.split(";"), spots = way.split(" ");
      await mike.ask({ do: `m.token.position = Vector3(${spots[0].split(",")[0]}, 0, ${spots[0].split(",")[1]})\n\tm.token.rotation.y = ${yaw || 0}` });
      for (const spot of spots.slice(1)) await mike.ask({ do: `m.token.position = load("res://tests/test_house.gd").walk(m.view, m.token.position, Vector2(${spot}))` });
      console.log("         walked to " + (await mike.see("[m.token.position.x, m.token.position.y, m.token.position.z]")).map((v) => v.toFixed(2)));
      await wait(600);
      await mike.shot("player walked " + (i + 1));
    }
    for (const [name, x, z, yaw, pitch] of [["porch", 0, 9, 0, 0.1], ["side", 9, 5, 0.9, 0.1]]) {
      await mike.ask({ do: `m.token.position = Vector3(${x}, 0, ${z})\n\tm.token.rotation.y = ${yaw}\n\tm.look_pitch = ${pitch}` });
      await wait(600);
      await mike.shot("player " + name);
    }
  } else {
    // ---------- Walking in ----------
    const go = async (x, z) => {
      await mike.ask({ do: `m.token.position = load("res://tests/test_house.gd").walk(m.view, m.token.position, Vector2(${x}, ${z}))` });
      return mike.see("[m.token.position.x, m.token.position.y, m.token.position.z]");
    };
    await mike.ask({ do: "m.token.position = Vector3(-1.27, 0, 6.5)\n\tm.token.rotation.y = 0.0" });
    await wait(500);
    await mike.shot("player outside");
    const mid = (await gm.see("[m.view.doors[0].x, m.view.doors[0].y]"));
    const [xs, zs] = mid;
    let p = await go(xs, zs + 0.8);
    check(p[1] > 0.25 && p[1] < 0.45, "the player walks up onto the porch: " + p.map((v) => v.toFixed(2)));
    p = await go(xs, zs - 1.2);
    check(p[2] > zs, "... the shut door stops them");
    await wait(400);
    await mike.shot("player at the door");
    await mike.ask({ do: "m._send({\"type\": \"door-use\", \"key\": m.view.door_key(0)})" });
    await until(() => mike.see("m.view.door_open.has(m.view.door_key(0))"), "... they open it, through the bot", 5);
    await until(() => gm.see("m.view.door_open.has(m.view.door_key(0))"), "... the GM sees it open", 5);
    await wait(900);
    p = await go(xs, zs - 1.2);
    check(p[2] < zs - 1 && p[1] < 0.2, "... and they walk in: " + p.map((v) => v.toFixed(2)));
    await wait(400);
    await mike.shot("player inside");

    // ---------- Another size, and undo ----------
    await gm.ask({ do: "m.dm._set_edit_mode(true)" });
    await gm.ask({ do: UI + "_size.value = 150.0" });
    await until(() => mike.see("absf(m.view.hull.spec.get('s', 0.0) - 1.5) < 0.001 and not m.view.hull.busy()"), "the GM makes it bigger: the player's follows", 20);
    await gm.ask({ do: "m.dm.undo_step(false)" });
    await until(() => mike.see("absf(m.view.hull.spec.get('s', 0.0) - 1.0) < 0.001 and not m.view.hull.busy() and m.view.doors.size() == 1"), "... undone in one step", 20);
  }

  // ---------- A big one: the bot reads it, and stores it in parts ----------
  fs.writeFileSync(big, bigger(fs.readFileSync(small), 40 * 1024 * 1024));
  process.env.FOUNDRY3D_MODELS = await gm.see("ProjectSettings.globalize_path('user://models')");
  hiccup = 1;
  await open(big, "a big model");
  await named("big");
  await until(() => gm.see("m.dm.loaded_scene == 'big' and m.dm._all_stored() and not m.dm.has_unsaved()"), "... stored, though one part failed at first", 60);
  const bigId = await gm.see("m.view.hull.spec['id']");
  const parts = stored().filter((f) => f.startsWith(bigId)).sort();
  const list = JSON.parse(files.get(`foundry3d-models/${bigId}.json`) || "{}");
  check(parts.length === list.parts + 1 && !parts.includes(bigId + ".glb") && parts.every((f) => files.get("foundry3d-models/" + f).length <= 16 * 1024 * 1024), "... in parts of 16 MB at most: " + parts.join(" "));
  // One part is out of reach for a while: the player's game says so, and goes on where it was.
  const lost = "foundry3d-models/" + parts[1], kept = files.get(lost);
  files.delete(lost);
  await gm.ask({ do: "m.dm._on_show_to_players()" });
  await until(() => mike.see("m.load_state in ['pause', 'failed'] and m.load_step == 'model'"), "a part is missing: the player's game waits and tries again", 40);
  files.set(lost, kept);
  await until(() => mike.see("m.load_state == '' and m.load_name == 'big' and m.view.hull.problem == ''"), "... then it is there", 60);
  check(await mike.see(`FileAccess.get_sha256("user://models/${bigId}.glb").left(16) == "${bigId}"`), "... the very same file, put together");

  // ---------- Foundry refuses ----------
  if (!process.env.MODEL) {
    fs.writeFileSync(big, bigger(fs.readFileSync(small), 20 * 1024 * 1024));
    hiccup = 1000;
    await open(big, "one Foundry won't take");
    await named("refused");
    await until(() => gm.see("m.dm.note_dialog.visible and m.dm.note_dialog.dialog_text.contains('stored in Foundry')"), "... the GM is told", 60);
    await until(() => files.has("worlds/w/foundry3d-scenes/refused.json"), "... and the rest of the scene is saved", 20);
  }
  console.log(problems() ? `SCENE MODEL CHECK: ${problems()} problem(s)` : "SCENE MODEL CHECK: all good");
  process.exit(problems() ? 1 : 0);
})();
