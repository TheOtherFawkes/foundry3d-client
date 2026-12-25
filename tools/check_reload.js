// Checks "Reload scene" (dm_mode.gd _reload_scene): the scene comes anew for the GM and every player in it,
// and places, a running fight, an open door, a trigger that has gone off and the GM's undo steps stay.
// Everything is real but Foundry (fake_foundry.js):
//   node tools/check_reload.js     (LOG=1: what they say)
const fs = require("fs");
const path = require("path");
const { wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot } = require("./fake_foundry");

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], doors: [[9, 0, 1, 0, "Gate", 0]], spawn: [3, 2, 0] });
const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(hall) });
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
    await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: c.id, width: 1, x: 5050, y: 5050, elevation: 0, disposition: -1, displayName: 20, flags: { foundry3d: { enemy: true, type: "actor:" + c.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]); })()`);
  const enter = async (id, name) => {
    const g = await startGame(id, null, false, F.url);
    games.push(g);
    await g.ask({ size: [1280, 720] });
    await g.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("${id}", "${name}", ""))` });
    return g;
  };
  let gm = await enter("gm", "GM"), mike = await enter("p1", "Mike");
  const everybody = async () => {
    await until(() => gm.see("m.joined and m.is_dm and m.load_state == '' and m.rejoin.is_empty()"), "the GM is in", 60);
    await until(() => mike.see("m.joined and m.load_state == '' and m.rejoin.is_empty()"), "the player is in", 60);
  };
  await everybody();
  const look = async () => {
    await gm.ask({ do: "m._open_scene('hall')" });
    await until(() => gm.see("m.others.has('p1') and m.enemies.size() == 1 and m.load_state == ''"), "the GM sees both");
  };
  await look();
  const goblin = await gm.see("m.enemies.keys()[0]");
  const place = () => mike.see("[snappedf(m.token.position.x, 0.01), snappedf(m.token.position.z, 0.01)]");
  const walk = async (x, z) => { await mike.ask({ do: `m._send({'type': 'move', 'x': ${x}, 'z': ${z}, 'path': [[${x}, ${z}, 0.0, 0.0]]}); m.token.position = Vector3(${x}, m.token.position.y, ${z})` }); await wait(1200); };

  await gm.ask({ do: `m.dm._set_logic({"triggers": [{"id": "t1", "name": "Trap", "cells": [[1, 1]], "script": "WHEN player ENTERS\\nONCE\\nSAY \\"Boom\\""}], "checkpoints": []})` });
  await wait(4000); // it saves itself
  await walk(1, 1);
  await until(() => gm.see("m.dm.trig_ran.has('t1')"), "a trigger has gone off");
  await gm.ask({ do: "m._send({'type': 'initiative-mode', 'mode': 'individual'})" });
  await gm.ask({ do: `m._send({'type': 'turn-start', 'scene': 'hall', 'members': [{'userId': 'p1'}, {'id': '${goblin}'}]})` });
  await until(async () => { if (await mike.see("m.roll_prompt.panel.visible")) await mike.ask({ do: "m.roll_prompt.choice_box.get_child(0).pressed.emit()" }); return mike.see("m.my_turn"); }, "it is the player's turn", 10);
  await gm.ask({ do: "m._send({'type': 'door-use', 'x': 9.0, 'z': 0.0, 'level': 0.0, 'key': '9.00,0.00,0.00', 'scene': 'hall'})" });
  await until(() => mike.see("m.view.door_open.size() == 1"), "a door is open");
  // A change in Scene mode, for something to undo.
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.dm.undo_mark('Volume')" });
  await gm.ask({ do: "m.view.set_vol('music', 0.5)" });
  await gm.ask({ do: "m.dm.undo_commit()" });
  await gm.ask({ do: "m.dm.focus = Vector3(4, 0, 3)" });
  const steps = await gm.see("m.dm.undo_stack.size()");
  check(steps > 0, "the GM has steps to undo: " + steps);

  const turn = () => mike.see('[m.turn_active, m.my_turn, int(m.turn_msg.get("round", 0)), snappedf(m.turn_used, 0.1), m.turn_msg.get("order", []).size()]');
  const was = JSON.stringify([await place(), await turn()]);
  const seen = async (g) => g.ask({ do: "m.set_meta('loads', 0); m.load_layer.visibility_changed.connect(func(): m.set_meta('loads', m.get_meta('loads') + int(m.load_layer.visible)))" });
  await seen(gm); await seen(mike);
  await mike.ask({ do: "m.view.clear()" }); // something is wrong with their picture
  await mike.ask({ do: "m.others.clear()" });
  await gm.press("Reload scene");
  await until(async () => (await gm.see("m.get_meta('loads')")) === 1 && (await mike.see("m.get_meta('loads')")) === 1, "both load the scene");
  await everybody();
  check(await mike.see("m.view.rooms.size() == 1 and m.enemies.size() == 1 and m.load_name == 'hall'"), "the player sees the room and the creature again");
  check(await gm.see("m.others.has('p1') and m.enemies.size() == 1 and m.dm.loaded_scene == 'hall'"), "the GM too");
  check(JSON.stringify([await place(), await turn()]) === was, "place and fight are as they were: " + was + " / " + JSON.stringify([await place(), await turn()]));
  await until(() => mike.see("m.view.door_open.size() == 1"), "the door is still open for the player", 5);
  check(await gm.see("m.view.door_open.size() == 1"), "... and for the GM");
  check(await gm.see("m.dm.edit_mode and m.dm.focus.distance_to(Vector3(4, 0, 3)) < 0.01"), "the GM is where they were, in the same mode");
  check((await gm.see("m.dm.undo_stack.size()")) === steps, "and can still undo");
  await gm.ask({ do: "m._send({'type': 'turn-stop', 'scene': 'hall'})" });
  await until(() => mike.see("not m.turn_active"), "(the fight ends)");
  await until(() => gm.see("m.dm.trig_ran.has('t1')"), "the GM still sees that the trigger has gone off", 5);
  const booms = await gm.see("int(m.dm.trig_ran['t1'].get('n', 0))");
  await walk(-3, -3);
  await walk(1, 1);
  check((await gm.see("int(m.dm.trig_ran['t1'].get('n', 0))")) === booms, "it doesn't go off a second time");
  check(bot.ended === undefined, "the bot runs on");
  console.log(problems() ? `RELOAD: ${problems()} problems` : "RELOAD: all right");
  process.exit(problems() ? 1 : 0);
})();
