// Checks "Rename..." (dm_mode.gd _ask_rename, bot.js renameScene): a scene gets another name in the middle of a game,
// and its players, fight, creatures, items, triggers, music, scripts and checkpoints stay with it, also after the
// rules bot was started anew. Everything is real but Foundry (fake_foundry.js):
//   node tools/check_rename.js     (LOG=1: what they say)
const { wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot } = require("./fake_foundry");

const room = (x) => JSON.stringify({ format: 1, version: 1, rooms: [{ p: [[-9 + x, -7], [9 + x, -7], [9 + x, 7], [-9 + x, 7]], h: 2.5 }], doors: [[9 + x, 0, 1, 0, "Gate", 0]], spawn: [3, 2, 0] });
const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(room(0)), "worlds/w/foundry3d-scenes/cave.json": Buffer.from(room(0)) });
let bot;
const games = [];
process.on("exit", () => { bot?.p.kill(); for (const g of games) g.quit(); });

(async () => {
  await F.start();
  bot = startBot(F);
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "the rules bot is in", 60);
  if (bot.ended !== undefined) { console.log(bot.log); process.exit(1); }
  await F.run(`(async () => { const a = await Actor.create({ name: "Mike", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 50, max: 50 }, silver: 3, abilities: { strength: { value: 0 }, agility: { value: -19 }, presence: { value: 0 }, toughness: { value: 0 } } }, items: [] });
    await game.users.get("p1").update({ character: a.id });
    const c = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 90, max: 90 }, attack: "Bite d4", armor: "", special: "" } });
    const there = (scene) => ({ name: "Goblin", actorId: c.id, width: 1, x: 5050, y: 5050, elevation: 0, disposition: -1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + c.id, model: "skeleton-minion", scene, rot: 0 } } });
    await game.scenes.get("sync").createEmbeddedDocuments("Token", [there("hall"), there("cave")]); })()`);
  const enter = async (id, name) => {
    const g = await startGame(id, null, false, F.url);
    games.push(g);
    await g.ask({ size: [1280, 720] });
    await g.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("${id}", "${name}", ""))` });
    return g;
  };
  const gm = await enter("gm", "GM"), mike = await enter("p1", "Mike");
  await until(() => gm.see("m.joined and m.is_dm and m.load_state == ''"), "the GM is in", 60);
  await until(() => mike.see("m.joined and m.load_state == '' and m.load_name == 'hall'"), "the player is in", 60);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.others.has('p1') and m.enemies.size() == 1 and m.load_state == ''"), "the GM sees both");
  const goblin = await gm.see("m.enemies.keys()[0]");
  const walk = async (x, z) => { await mike.ask({ do: `m._send({'type': 'move', 'x': ${x}, 'z': ${z}, 'path': [[${x}, ${z}, 0.0, 0.0]]}); m.token.position = Vector3(${x}, m.token.position.y, ${z})` }); await wait(1200); };

  // Something of every kind that goes by the scene's name.
  await gm.ask({ do: `m.dm._set_logic({"triggers": [{"id": "t1", "name": "Trap", "cells": [[1, 1]], "script": "WHEN player ENTERS\\nONCE\\nWAIT 14\\nSAY \\"Boom\\""}, {"id": "t2", "name": "Later", "cells": [[-4, -4]], "script": "WHEN player ENTERS\\nSAY \\"Later\\""}], "checkpoints": [{"name": "Well", "x": 2, "z": -3}]})` });
  await gm.ask({ do: "m._send({'type': 'loot-place', 'ref': {'src': 'world', 'id': 'rope000000000000'}, 'name': 'Rope', 'look': 'chest', 'x': 4.0, 'z': 4.0, 'y': 0.0, 'scene': 'hall'})" });
  await wait(4000);
  await walk(2, -3);
  await gm.ask({ do: "m._send({'type': 'door-use', 'x': 9.0, 'z': 0.0, 'level': 0.0, 'key': '9.00,0.00,0.00', 'scene': 'hall'})" });
  await until(() => mike.see("m.view.door_open.size() == 1"), "a door is open");
  await gm.ask({ do: "m._send({'type': 'initiative-mode', 'mode': 'individual'})" });
  await gm.ask({ do: `m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}, {'id': '${goblin}'}]})` });
  await until(async () => { if (await mike.see("m.roll_prompt.panel.visible")) await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" }); return mike.see("m.my_turn"); }, "it is the player's turn", 10);
  await walk(1, 1);
  await until(() => gm.see("m.dm.trig_ran.has('t1')"), "a trigger has gone off, and its script waits");
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.dm.undo_mark('Volume')" });
  await gm.ask({ do: "m.view.set_vol('music', 0.5)" });
  await gm.ask({ do: "m.dm.undo_commit()" });
  const steps = await gm.see("m.dm.undo_stack.size()");

  // Names that can't be.
  await gm.ask({ do: "m.set_meta('loads', 0); m.load_layer.visibility_changed.connect(func(): m.set_meta('loads', m.get_meta('loads') + 1))" });
  await mike.ask({ do: "m.set_meta('loads', 0); m.load_layer.visibility_changed.connect(func(): m.set_meta('loads', m.get_meta('loads') + 1))" });
  await gm.ask({ do: "m.dm._on_file_menu(8)" });
  await until(() => gm.see("m.dm.rename_dialog != null and m.dm.rename_dialog.visible"), "File > Rename... asks for the name");
  await gm.ask({ do: "m.dm.rename_edit.text = 'Cave'" });
  await gm.ask({ do: "m.dm.rename_dialog.get_ok_button().pressed.emit()" });
  check(await gm.see("m.dm.rename_dialog.visible and m.dm.rename_note.text.contains('cave')"), "the name of another scene is refused, and it says so");
  const turn = () => mike.see('[m.turn_active, m.my_turn, int(m.turn_msg.get("round", 0)), m.turn_msg.get("order", []).size(), snappedf(m.token.position.x, 0.01), snappedf(m.token.position.z, 0.01)]');
  const was = JSON.stringify(await turn());
  if (process.env.SHOTS) await gm.ask({ shot: process.env.SHOTS + "/rename.png" });
  await gm.ask({ do: "m.dm.rename_edit.text = 'Great hall!'" });
  await gm.ask({ do: "m.dm.rename_dialog.get_ok_button().pressed.emit()" });
  await until(() => gm.see("m.dm.loaded_scene == 'Great-hall'"), "the scene has its new name for the GM");
  await until(() => mike.see("m.load_name == 'Great-hall'"), "and for the player");
  check((await gm.see("m.get_meta('loads')")) === 0 && (await mike.see("m.get_meta('loads')")) === 0, "nobody had to load it again");
  await until(() => gm.see("m.dm.scene_names.has('Great-hall') and not m.dm.scene_names.has('hall') and m.dm.scene_names.has('cave')"), "the list of scenes has the new name only");
  check((await gm.see("m.dm.undo_stack.size()")) === steps, "the GM can still undo");
  await wait(2500);
  check(JSON.stringify(await turn()) === was, "place and fight are as they were: " + was + " / " + JSON.stringify(await turn()));
  check(await gm.see(`m.others.has('p1') and m.enemies.has('${goblin}') and m.enemies.size() == 1`), "the GM sees the player and the creature");
  check(await mike.see(`m.enemies.has('${goblin}') and m.view.door_open.size() == 1`), "the player sees the creature, and the door is open");
  await until(() => mike.see("str(m.say_label.text).contains('Boom')"), "the script that was waiting went on", 20);

  // An older client, or a message that was on its way.
  await gm.ask({ do: "m._send({'type': 'door-use', 'x': 9.0, 'z': 0.0, 'level': 0.0, 'key': '9.00,0.00,0.00', 'scene': 'hall'})" });
  await until(() => mike.see("m.view.door_open.size() == 0"), "a message with the old name still counts");
  // Changes go on being saved, and reach the player.
  await gm.ask({ do: "m.dm.undo_mark('Volume')" });
  await gm.ask({ do: "m.view.set_vol('music', 0.25)" });
  await gm.ask({ do: "m.dm.undo_commit()" });
  await until(() => JSON.parse(F.files.get("worlds/w/foundry3d-scenes/Great-hall.json") || "{}").vol?.music === 0.25, "changes are saved under the new name", 15);
  await until(() => mike.see("float(m.last_scene[1].get('vol', {}).get('music', 1.0)) == 0.25"), "and the player gets them");
  const kept = await F.run(`(() => { const s = game.scenes.get("sync"), j = (n) => game.journal.filter((e) => e.getFlag("foundry3d", "logicFor") === n);
    return { tokens: s.tokens.contents.map((t) => t.flags.foundry3d?.scene || t.flags.foundry3d?.spot?.scene || "").sort(), now: j("Great-hall").map((e) => [e.name, !!e.getFlag("foundry3d", "deleted"), e.getFlag("foundry3d", "logic").includes("Boom"), e.getFlag("foundry3d", "loot")?.includes("Rope")]),
      old: j("hall").map((e) => !!e.getFlag("foundry3d", "deleted")), at: game.actors.contents.map((a) => a.flags.foundry3d?.checkpoint?.scene).filter(Boolean) }; })()`);
  check(JSON.stringify(kept) === JSON.stringify({ tokens: ["Great-hall", "Great-hall", "cave"], now: [["3D triggers: Great-hall", false, true, true]], old: [true], at: ["Great-hall"] }), "Foundry keeps all of it under the new name: " + JSON.stringify(kept));

  // The rules bot is started anew in the middle of it.
  bot.p.kill();
  await until(() => bot.ended !== undefined, "(the rules bot is stopped)");
  bot = startBot(F, bot.dir);
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "the rules bot is back", 60);
  await until(() => mike.see("m.joined and m.rejoin.is_empty() and m.load_state == '' and m.load_name == 'Great-hall' and m.turn_active"), "the player is in the same scene and fight", 40);
  await until(() => gm.see(`m.rejoin.is_empty() and m.dm.loaded_scene == 'Great-hall' and m.enemies.has('${goblin}')`), "the GM too", 40);
  await gm.ask({ do: "m._send({'type': 'turn-stop', 'scene': 'Great-hall'})" });
  await until(() => mike.see("not m.turn_active"), "(the fight ends)");
  await walk(-4, -4);
  await until(() => mike.see("str(m.say_label.text).contains('Later')"), "its triggers still go off");

  // One nobody is in, from File > Open..., to the name that is free now.
  await gm.ask({ do: "m.dm._on_open()" });
  await until(() => gm.see("m.dm.open_list.item_count == 2"), "Open... lists both");
  await gm.ask({ do: "m.dm.open_list.select(0 if str(m.dm.open_list.get_item_metadata(0)) == 'cave' else 1)" });
  await gm.ask({ do: "m.dm._on_open_rename()" });
  await gm.ask({ do: "m.dm.rename_edit.text = 'hall'" });
  await gm.ask({ do: "m.dm.rename_dialog.get_ok_button().pressed.emit()" });
  await until(() => gm.see("m.dm.scene_names.has('hall') and not m.dm.scene_names.has('cave')"), "another scene takes the old name");
  await gm.ask({ do: "m.dm.open_dialog.hide()" });
  check(await gm.see("m.dm.loaded_scene == 'Great-hall'") && await mike.see("m.load_name == 'Great-hall'"), "the first one keeps its own");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see(`m.dm.loaded_scene == 'hall' and m.load_state == '' and m.enemies.size() == 1 and not m.enemies.has('${goblin}')`), "it opens, with its own creature");
  await gm.ask({ do: "m._open_scene('Great-hall')" });
  await until(() => gm.see(`m.dm.loaded_scene == 'Great-hall' and m.load_state == '' and m.enemies.has('${goblin}')`), "so does the first");
  check(bot.ended === undefined, "the bot runs on");
  console.log(problems() ? `RENAME: ${problems()} problems` : "RENAME: all right");
  process.exit(problems() ? 1 : 0);
})();
