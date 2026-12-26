// Checks "Save as default for this kind" and "Looks of its kind..." in the real game: the GM dresses
// creatures in the character editor, with the whole rules bot around a small stand-in for Foundry:
//   node tools/check_creature_looks.js        (LOG=1: what it says, SHOTS=<folder>: pictures, in a window)
const { wait, check, until, clone, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const PICTURE = require("path").join(__dirname, "..", "client", "runner", "runner.png");
const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(hall));
files.set("foundry3d-pictures/gm/b.png", require("fs").readFileSync(PICTURE));
if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  newWorld("other");
  // As in Foundry each creature on the map has an actor of its own (the stand-in shares one).
  const scene = game.scenes.get("sync"), create = scene.createEmbeddedDocuments;
  scene.createEmbeddedDocuments = async (...a) => (await create(...a)).map((t) => {
    const { items, effects, ...base } = game.actors.get(t.actorId);
    const own = Object.assign(new Doc(clone(base)), { items, effects });
    Object.defineProperty(t, "actor", { value: own });
    return t;
  });
  const goblin = await Actor.create({ name: "Goblin", type: "monster", system: { hp: { value: 4, max: 4 } } });
  goblin.id = "goblin0000000001"; // (as long as Foundry's ids are)
  const place = async (x, model, more = {}) => (await scene.createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: goblin.id, width: 1, x: 5000 + x * 100, y: 5000, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model, scene: "hall", rot: 0, ...more } } }]))[0];
  const look = (l) => ({ look: JSON.stringify({ v: 1, ...l }) });
  const pic = (n) => look({ flat: 1, pic: `foundry3d-pictures/gm/${n}.png` });
  const a = await place(-4, "skeleton-warrior"), b = await place(-2, "flat", pic("b")), c = await place(0, "flat", pic("c")), d = await place(2, "knight");

  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  game.users.get("gm").active = true;
  const gm = await startGame("gm", bot);
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) { if (relay[shown].d.type === "error") console.log("error: " + relay[shown].d.message); if (relay[shown].to.includes("gm")) gm.message(relay[shown].d); } }, 10);
  await gm.ask({ join: 1 });
  await until(() => gm.see("m.joined"), "the GM is in");
  await gm.ask({ size: [1920, 1080] });
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the hall is open", 20);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await until(() => gm.see("m.enemies.size() == 4 and m.enemy_looks.size() == 2"), "the creatures are there");

  const own = (t) => (t.flags.foundry3d.look ? JSON.parse(t.flags.foundry3d.look) : null);
  const tall = (t) => t.actor.getFlag("foundry3d", "height") || 50;
  const list = () => JSON.parse(goblin.getFlag("foundry3d", "looks") || '{"list":[]}').list;
  const E = "m.look_editor";
  const pick = async (...ts) => { await gm.ask({ do: `m.dm._select("${ts[0].id}"); m.dm.selection.assign(${JSON.stringify(ts.map((t) => t.id))})` }); await wait(200); };
  const dress = async (...ts) => { await pick(...ts); await gm.ask({ do: "m.dm._on_edit_look()" }); await until(() => gm.see(`${E}.is_open()`), "the character editor opens"); await wait(400); };
  const put = (t, model, more = {}) => bot.message({ from: "gm", to: "bot", type: "enemy-place", scene: "hall", enemies: [{ type: "actor:" + goblin.id, draw: true, model, x: 5, z: 3, ...more }] });
  const newest = async () => { const n = scene.tokens.length; put(); for (let i = 0; i < 50 && scene.tokens.length === n; i++) await wait(50); await wait(150); return scene.tokens.at(-1); };

  // One creature without a look of its own.
  await dress(a);
  check((await gm.see(`str(${E}.look["parts"]["body"])`)).startsWith("Skeleton_Warrior"), "a skeleton starts as that skeleton: " + (await gm.see(`str(${E}.look["parts"]["body"])`)));
  await gm.ask({ do: `${E}.size_slider.value = 1.3; ${E}.height_slider.value = 80; ${E}.shape_sliders["head"].value = 1.4` });
  await gm.shot("default");
  await wait(300);
  const scale = (t) => gm.see(`m.enemies["${t.id}"]["node"].model.scale.y * m.enemies["${t.id}"]["node"].scale.y`);
  const wide = await scale(a);
  await gm.press("Save as default for this kind");
  await until(() => list().length === 1 && tall(a) === 80, "saved");
  check(list()[0].look.size === 1.3 && list()[0].look.height === 80 && list()[0].look.shape.head === 1.4, "the kind's look has size, height and shape");
  await until(() => gm.see(`m.enemies["${a.id}"]["lk"] != "(saving)" and int(m.enemies["${a.id}"]["height"]) == 80`), "the map has it back");
  await wait(700);
  check(Math.abs((await scale(a)) - wide) < 0.01, "as big on the map as in the editor");
  check(own(b).pic.endsWith("b.png") && !own(d), "the other placed ones stay");
  let t = await newest();
  check(own(t)?.size === 1.3 && tall(t) === 80 && own(t).shape.head === 1.4, "a new one looks the same");
  await until(() => gm.see(`m.enemies.has("${t.id}") and int(m.enemies["${t.id}"]["height"]) == 80 and str(m.enemies["${t.id}"]["lk"]) != ""`), "... on the map too");
  await wait(600);
  check(Math.abs((await scale(t)) - wide) < 0.01, "... and as big");
  await dress(a);
  check((await gm.see(`${E}.height_slider.value`)) === 80, "opened again: the same height");
  await gm.press("Cancel");

  // The kind turned: also one that is only a model.
  const kind = (stand) => bot.message({ from: "gm", to: "bot", type: "looks-change", who: { id: d.id }, change: { op: "stand", stand } });
  const face = `m.enemies["${d.id}"]["node"].model.rotation.y`;
  const f0 = await gm.see(face);
  kind({ turn: 90, lift: 1 });
  await until(() => gm.see(`absf(absf(angle_difference(${face}, ${f0})) - PI / 2) < 0.01 and m.enemies["${d.id}"]["node"].model.position.y > 0.9`), "the whole kind turned and lifted: a plain model too");
  kind({ turn: 0, lift: 0 });
  await until(() => gm.see(`absf(angle_difference(${face}, ${f0})) < 0.01`), "... and back");

  // Several: only what was changed.
  await dress(b, c, d);
  await gm.ask({ do: `${E}.size_slider.value = 2.0` });
  await wait(300);
  await gm.press("Save");
  await until(() => own(b).size === 2 && own(c).size === 2 && own(d)?.size === 2, "several picked: all get the size");
  check(own(b).pic.endsWith("b.png") && own(c).pic.endsWith("c.png") && !own(d).flat && own(d).parts.body.startsWith("Knight"), "... and each keeps its picture or model");
  check(tall(b) === 50 && list().length === 1, "... Save alone leaves the kind as it is");

  // With the tick box.
  await dress(b);
  await gm.ask({ do: `${E}.size_slider.value = 0.8` });
  await gm.press("As default: also change the ones already placed");
  await gm.press("Save as default for this kind");
  await until(() => [a, b, c, d, t].every((x) => own(x).size === 0.8 && own(x).pic.endsWith("b.png") && tall(x) === 50), "ticked: all placed ones too");
  check(list().length === 1, "still one look for the kind");

  // How the sword sits in the hand.
  await dress(d);
  await gm.ask({ do: `${E}.look.erase("flat"); ${E}._set_part("right", "Knight/1H_Sword"); ${E}._fill()` });
  await gm.ask({ do: `${E}.head_sliders["nose_size"].value = 0.8` });
  await gm.ask({ do: `${E}.hold_buttons["right"].pressed.emit(); ${E}.hold_sliders["right:a"].value = 40; ${E}.hold_sliders["right:s"].value = 1.5` });
  await gm.press("Save");
  await until(() => own(d)?.hold?.right?.a === 40 && own(d).hold.right.s === 1.5, "how an item sits in the hand is kept");
  check(own(d)?.head?.nose_size === 0.8, "the shape of its own head is kept");
  await dress(d);
  check((await gm.see(`${E}.hold_sliders["right:a"].value`)) === 40, "... and is there when opened again");
  await gm.press("Cancel");

  // The list.
  await pick(b);
  await gm.ask({ do: "m.dm.creature_buttons['looks'].pressed.emit()" });
  const W = "m.dm.looks_window";
  await until(() => gm.see(`${W}.visible and ${W}.list.size() == 1`), "Looks of its kind opens");
  await gm.shot("looks");
  await gm.ask({ do: `${W}._cells.values()[0]["size"].value = 1.7; ${W}._cells.values()[0]["height"].value = 30` });
  await until(() => list()[0].look.size === 1.7 && list()[0].look.height === 30, "size and height there");
  check((await gm.see(`${W}._cells.values()[0]["height"].value`)) === 30, "... and they show");
  t = await newest();
  check(own(t).size === 1.7 && tall(t) === 30, "a new one has them");
  await gm.ask({ do: `${W}._edit(${W}.list[0]["id"])` });
  await until(() => gm.see(`${E}.is_open() and m.preview != null and not ${W}.visible`), "Edit... opens the character editor");
  await wait(500);
  check((await gm.see(`${E}.height_slider.value`)) === 30 && !(await gm.see(`${E}.default_button.visible`)), "with that look, without the button for creatures");
  await gm.shot("edit");
  await gm.ask({ do: `${E}.width_slider.value = 1.2` });
  await gm.press("Save");
  await until(() => list()[0].look.width === 1.2, "saved in the list");
  await until(() => gm.see(`${W}.visible and m.preview == null and not ${E}.is_open()`), "back in the list");
  await gm.ask({ do: `${W}._edit(${W}.list[0]["id"])` });
  await wait(300);
  await gm.press("Cancel");
  await until(() => gm.see(`${W}.visible and m.preview == null`), "Cancel leads back too");
  check(list()[0].look.width === 1.2, "... and changes nothing");

  // The whole kind: height and turn.
  const S = `${W}._stand`;
  const now = (t, k) => gm.see(`m.enemies["${t.id}"]["node"].model.${k}`);
  const [e0, p0] = [JSON.stringify(list()), await now(a, "position.y")];
  await gm.ask({ do: `${S}["height"].value = 40; ${S}["lift"].value = 1.0; ${S}["tip"].value = 90` });
  await until(() => JSON.parse(goblin.getFlag("foundry3d", "stand") || "{}").tip === 90, "height and stand of the whole kind");
  check(JSON.stringify(list()) === e0, "... its list stays as it is");
  await until(() => gm.see(`int(m.enemies["${a.id}"]["height"]) == 40 and int(m.enemies["${t.id}"]["height"]) == 30`), "those placed follow, but for one with its own height");
  await wait(300);
  check((await now(a, "tip")) > 1.5 && (await now(a, "position.y")) > p0 + 0.9, "its picture is tipped and in the air");
  await gm.shot("stand");
  check((await gm.see(`${W}._cells.values()[0]["height"].value`)) === 30, "the look in the list keeps its own height");
  await gm.ask({ do: `${W}._cells.values()[0]["height"].value = 40` });
  await until(() => list()[0].look.height === 50, "set to the kind's: it follows");
  check((await gm.see(`${W}._cells.values()[0]["height"].value`)) === 40, "... and shows it");
  await gm.ask({ do: `${W}.hide()` });
  await gm.ask({ do: "m.dm.cam_pitch = 0.3; m.dm.zoom = 9.0" });
  await wait(300);
  await gm.shot("tipped");
  await dress(a);
  check((await gm.see(`${E}.height_slider.value`)) === 40 && (await gm.see(`${E}.fit_boxes["tip"].value`)) === 90, "the character editor shows the kind's numbers");
  await gm.ask({ do: `${E}.fit_boxes["tip"].value = 0` });
  await wait(400);
  check(Math.abs(await now(a, "tip")) < 0.01, "changed there");
  await gm.ask({ do: `${E}._use_object("chest")` });
  check((await gm.see(`${E}.look["tip"] == 90 and ${E}.look["lift"] == 1`)), "another kind of look keeps what is its kind's");
  check((await gm.see(`${E}.without_kind(${E}.look).has("tip")`)) === false, "... which isn't remembered for that object");
  await gm.press("Cancel");
  await until(() => gm.see(`${E}._ask.visible`), "Cancel asks first");
  await gm.press("Don't save");
  await wait(200);
  check((await now(a, "tip")) > 1.5, "cancelled: as before");
  await dress(a);
  await gm.ask({ do: `${E}.fit_boxes["tip"].value = 0` });
  await gm.press("Save");
  await until(() => (a.flags.foundry3d.own || []).join() === "tip" && !own(a).lift, "saved: only that is its own");
  await wait(1500);
  check(Math.abs(await now(a, "tip")) < 0.01 && (await now(a, "position.y")) > p0 + 0.9 && (await now(b, "tip")) > 1.5, "on the map too, the others stay");
  await pick(b);
  await gm.ask({ do: "m.dm.creature_buttons['looks'].pressed.emit()" });
  await until(() => gm.see(`${W}.visible and ${S}["height"].value == 40`), "opened again: the kind's numbers");
  await gm.ask({ do: `${S}["height"].value = 50; ${S}["lift"].value = 0; ${S}["tip"].value = 0` });
  await until(() => goblin.getFlag("foundry3d", "stand") === "{}", "back to normal");
  await wait(300);
  await gm.ask({ do: `${W}.hide()` });

  // Duplicate keeps the height.
  await pick(d);
  const n = scene.tokens.length;
  await d.actor.update({ "flags.foundry3d.height": 90 });
  await until(() => gm.see(`int(m.enemies["${d.id}"]["height"]) == 90`), "a height from Selection");
  await d.update({ "flags.foundry3d.drawn": false });
  await until(() => gm.see(`not m.enemies["${d.id}"]["drawn"]`), "not from the list");
  await gm.ask({ do: "m.dm._on_duplicate()" });
  await until(() => scene.tokens.length > n && tall(scene.tokens.at(-1)) === 90 && own(scene.tokens.at(-1)).pic.endsWith("b.png"), "Duplicate copies look and height");

  // Attitude in Selection: Foundry's own disposition of the token; a copy has it too.
  await pick(d);
  await gm.ask({ do: "m.dm.attitude_pick.select(2); m.dm.attitude_pick.item_selected.emit(2)" });
  await until(() => d.disposition === 1, "Attitude: Friendly");
  await until(() => gm.see(`m.enemies["${d.id}"]["attitude"] == 1`), "... and the GM's game knows");
  const count = scene.tokens.length;
  await gm.ask({ do: "m.dm._on_duplicate()" });
  await until(() => scene.tokens.length > count && scene.tokens.at(-1).disposition === 1, "Duplicate is friendly too");
  gm.quit();
  console.log(problems() ? `CREATURE LOOKS: ${problems()} problem(s)` : "CREATURE LOOKS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
