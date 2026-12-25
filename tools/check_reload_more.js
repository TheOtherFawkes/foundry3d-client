// Checks "Reload scene" together with what came at the same time as it: a player's request for a new
// character, a kept roll, gravestones, creatures that belong to a character, and heights in a carved cave.
// Everything is real but Foundry (fake_foundry.js):
//   node tools/check_reload_more.js     (LOG=1: what they say)
const fs = require("fs");
const os = require("os");
const path = require("path");
const { wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot } = require("./fake_foundry");

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] });
const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(hall) });
const caveFile = path.join(os.tmpdir(), "f3d-cave-" + process.pid + ".json");
let bot;
const games = [];
process.on("exit", () => { bot?.p.kill(); for (const g of games) g.quit(); fs.rmSync(caveFile, { force: true }); });

(async () => {
  await F.start();
  bot = startBot(F);
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "the rules bot is in", 60);
  if (bot.ended !== undefined) { console.log(bot.log); process.exit(1); }
  // Mike plays Gret, had Old Gret before, and has a roll from last time that he never played. The dog is his.
  await F.run(`(async () => { const hero = (name, hp, flags = {}, owner = 3) => Actor.create({ name, type: "character", flags: { foundry3d: flags }, ownership: { default: 0, p1: owner }, system: { hp: { value: hp, max: 5 }, silver: 3, abilities: { strength: { value: 0 }, agility: { value: 0 }, presence: { value: 0 }, toughness: { value: 0 } } }, items: [{ type: "misc", name: "Rope", system: { quantity: 1 } }] });
    const gret = await hero("Gret", 5); await hero("Old Gret", -1); await hero("Vretch", 5, { draft: "p1 roll1", draftChoice: "Gutterborn Scum" }, 0);
    await game.users.get("p1").update({ character: gret.id });
    const c = await Actor.create({ name: "Dog", type: "creature", ownership: { default: 0, p1: 3 }, system: { hp: { value: 9, max: 9 }, attack: "Bite d4", armor: "", special: "" } });
    await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Dog", actorId: c.id, width: 1, x: 5050, y: 5050, elevation: 0, disposition: 1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + c.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]); })()`);
  const enter = async (id, name) => {
    const g = await startGame(id, null, false, F.url);
    games.push(g);
    await g.ask({ size: [1280, 720] });
    await g.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("${id}", "${name}", ""))` });
    return g;
  };
  const gm = await enter("gm", "GM"), mike = await enter("p1", "Mike");
  const everybody = async (text) => {
    await until(() => gm.see("m.joined and m.is_dm and m.load_state == '' and m.rejoin.is_empty()"), text + ": the GM", 60);
    await until(() => mike.see("m.joined and m.load_state == '' and m.rejoin.is_empty()"), text + ": the player", 60);
  };
  await everybody("in");
  for (const g of [gm, mike]) await g.ask({ do: "m.set_meta('loads', 0); m.load_layer.visibility_changed.connect(func(): m.set_meta('loads', m.get_meta('loads') + int(m.load_layer.visible)))" });
  let times = 0;
  const reload = async (text) => {
    times++;
    await gm.press("Reload scene");
    await until(async () => (await gm.see("m.get_meta('loads')")) === times && (await mike.see("m.get_meta('loads')")) === times, text + ": both load it");
    await everybody(text);
  };
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.others.has('p1') and m.enemies.size() == 1 and m.load_state == ''"), "the GM sees both");
  await gm.ask({ do: "m.set_meta('loads', 0)" });
  await mike.ask({ do: "m.set_meta('loads', 0); m.get_tree().process_frame.connect(func(): if m.splash.visible: m.set_meta('splash', true))" });
  const stones = (n) => async () => (await gm.see("m.graves.list.size()")) === n && (await mike.see("m.graves.list.size()")) === n;
  await until(stones(1), "Old Gret's gravestone stands for both");

  // ---------- A request that waits ----------
  await mike.ask({ do: "m.char_creator.open()" });
  await until(() => mike.see("m.char_creator.roll_box.is_visible_in_tree() and m.char_creator.rules.get('state') == 'ask'"), "Mike's old roll is still there");
  await mike.press("Play Vretch");
  await mike.press("Accept and ask the GM");
  await until(() => gm.see("m.roll_prompt.panel.is_visible_in_tree()"), "the GM is asked for a new character");
  await reload("while the GM is asked");
  check(await gm.see("m.roll_prompt.panel.is_visible_in_tree() and m.roll_prompt.prompts.size() == 1"), "the question is still there, once");
  check(await mike.see("m.char_creator.is_open() and m.char_creator.rules.get('state') == 'waiting'"), "Mike's window is still open and waits");
  check(await stones(1)() && await gm.see("m.graves.get_child_count() > 0") && await mike.see("m.graves.get_child_count() > 0"), "the gravestone stands again, for both");
  await until(() => gm.see("m.others.has('p1') and m.enemies.size() == 1"), "character and dog are there again");
  check((await F.run(`game.actors.find((a) => a.name === "Gret").system.hp.value`)) === 5, "Gret lives");
  await gm.press("Allow");
  await until(() => mike.see("m.char_creator.rules.get('state') == 'yes'"), "the GM's yes arrives");

  // ---------- A roll in the window ----------
  await reload("with a roll and the GM's yes");
  check(await mike.see("m.char_creator.is_open() and m.char_creator.rules.get('state') == 'yes' and m.char_creator.roll_box.is_visible_in_tree()"), "roll and yes are still there");
  await mike.press("Play Vretch");
  await gm.press("Reload scene"); // right into the change
  await until(() => F.run(`game.users.get("p1").character?.name === "Vretch"`), "Mike plays Vretch");
  await until(stones(2), "Gret's gravestone too, for both");
  await until(() => gm.see("m.load_state == ''"), "(the GM has loaded)", 30);
  await until(() => mike.see("m.load_state == '' and m.joined and m.view.rooms.size() == 1"), "Mike too", 30);
  await until(() => F.run(`(game.actors.find((a) => a.name === "Dog").ownership.p1 ?? 0) < 3`), "the dog is nobody's now");
  await until(() => gm.see("m.enemies.values().map(func(e): return [e.entry.name, e.dead]) == [['Gret', true], ['Dog', false]]"), "it is still there, beside Gret's body");
  check(!(await mike.see("m.get_meta('splash', false)")), "the log-in picture never came back in between");
  check(!(await mike.see("m.death.active()")), "and no death screen");
  await until(() => gm.see("m.others.has('p1')"), "the GM sees Vretch");

  // ---------- A carved cave: heights ----------
  await gm.ask({ do: `var o = load("res://dungeon_gen.gd").PRESETS["Carved cave"].duplicate(); o.merge({"seed": 4, "climb": 14.0, "loops": 1.0, "clutter": 0.0}, true); var made = load("res://dungeon_gen.gd").generate(o); var t = made["cave"]["tunnels"].reduce(func(a, b): return a if a["y"][a["from"] + 2] > b["y"][b["from"] + 2] else b); var i = t["from"] + 2; m.set_meta("spot", Vector3(roundf(t["pts"][i].x), t["y"][i], roundf(t["pts"][i].y))); FileAccess.open("${caveFile}", FileAccess.WRITE).store_string(JSON.stringify(made["scene"]))` });
  F.files.set("worlds/w/foundry3d-scenes/cave.json", fs.readFileSync(caveFile));
  await gm.ask({ do: "m.char_creator.close()" });
  await mike.ask({ do: "m.char_creator.close()" });
  await gm.ask({ do: "m._open_scene('cave')" });
  await until(() => gm.see("m.dm.loaded_scene == 'cave' and m.load_state == '' and not m.view.rock.is_empty()"), "the GM opens a carved cave", 60);
  await gm.ask({ do: "m._send({'type': 'scene-show', 'name': 'cave'})" });
  await until(() => mike.see("m.load_name == 'cave' and m.load_state == '' and not m.view.rock.is_empty()"), "Mike comes to it", 60);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "var p = m.get_meta('spot'); p.y = m.view.rock.near(Vector2(p.x, p.z), p.y, 1.5); m.set_meta('spot', p); m.set_meta('c', Vector2i(int(p.x), int(p.z))); m.dm.undo_mark('Marks')" });
  const y = await gm.see("m.get_meta('spot').y");
  check(y > 3, "a passage high up: " + y.toFixed(2));
  await gm.ask({ do: `m.dm._set_logic({"triggers": [{"id": "t1", "name": "Pull the lever", "cells": [], "script": "WHEN player USES\\nSAY \\"Boom\\""}], "checkpoints": []})` });
  await gm.ask({ do: `m.dm.trig_list.select(0) if m.dm.get("trig_list") is ItemList else null; m.dm.triggers[0]["cells"]["%d,%d" % [m.get_meta('c').x, m.get_meta('c').y]] = m.dm._square_height(m.get_meta('c'), m.get_meta('spot'))` });
  await gm.ask({ do: "m.dm._place_checkpoint(m.get_meta('c'), true, m.get_meta('spot').y)" });
  await gm.ask({ do: "m.view.add_effect(m.get_meta('c').x, m.get_meta('c').y, 'smoke', 0.0, 0, m.dm._effect_height(m.get_meta('c'), m.get_meta('spot')))" });
  await gm.ask({ do: "m.view.add_light(m.get_meta('spot'), 2.0, 4.0, 'ffaa55', 0, '')" });
  await gm.ask({ do: "m.view.spawn = m.get_meta('spot').snapped(Vector3(0.05, 0.01, 0.05))" });
  await gm.ask({ do: "m.dm.undo_commit()" });
  await wait(5000); // it saves itself
  const seen = () => gm.see("JSON.stringify([m.dm.triggers[0]['cells'], m.dm.checkpoints, m.view.effects.keys(), m.view.lights.map(func(l): return [l['x'], l['y'], l['z']]), m.view.spawn])");
  const had = await seen(), steps = await gm.see("m.dm.undo_stack.size()");
  check(steps > 0 && had.includes("smoke") && new RegExp(",smoke,\\d").test(had), "zone, checkpoint, effect, light and spawn point lie there: " + had);
  await gm.ask({ do: "m.set_meta('loads', 0)" });
  await mike.ask({ do: "m.set_meta('loads', 0)" });
  times = 0;
  await reload("the cave");
  check((await seen()) === had, "all of them are where they were: " + (await seen()));
  check((await gm.see("m.dm.undo_stack.size()")) === steps, "and the GM can still undo: " + steps + " / " + (await gm.see("m.dm.undo_stack.size()")));
  await until(() => mike.see("m.use_spots.size() == 1 and m.use_spots.values()[0][0][1] != null"), "Mike's game knows the lever's height");
  const at = await gm.see("[m.get_meta('c').x, m.get_meta('c').y]");
  const lever = async (h) => { await mike.ask({ do: `m.token.position = Vector3(${at[0]}, ${h}, ${at[1]})` }); return mike.see("str(m._use_spot_here())"); };
  check((await lever(y)) === "Pull the lever" && (await lever(y - 4)) === "", "and names it there, but not in the rock far below");
  check(bot.ended === undefined, "the bot runs on");
  console.log(problems() ? `RELOAD MORE: ${problems()} problems` : "RELOAD MORE: all right");
  process.exit(problems() ? 1 : 0);
})();
