// Checks new characters while an old one lives (warning, the GM's yes, Settings > Gameplay), "No re-rolls",
// whose the creatures are when their character dies, and gravestones as part of the rules module.
// The whole rules bot and real games around a small stand-in for Foundry:
//   node tools/check_new_character.js        (LOG=1: what they say; SHOTS=<folder>: in a window, with pictures)
const fs = require("fs");
const { tmp, wait, check, until, Actor, relay, newWorld, server, startBot, startGame, problems } = require("./stand_in");
if (!process.env.LOG) console.warn = console.error = () => {};

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error") errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  const leave = async (id, bot) => { game.users.get(id).active = false; bot.user(id, false); await games[id].see("m._leave_game('')"); };
  const hero = async (name, p, type = "character") => {
    const a = await Actor.create({ name, type, ownership: { default: 0, [p]: 3 }, system: { hp: { value: 5, max: 5 }, silver: 30 },
      items: [{ type: "weapon", name: "Mace", system: { quantity: 1 } }, { type: "misc", name: "Rope", system: { quantity: 1 } }] });
    await game.users.get(p).update({ character: a.id });
    return a;
  };
  let made = 0;
  const creature = async (name, x) => {
    const a = await Actor.create({ id: String(++made).padStart(16, "A"), name, type: world().monster, system: { hp: { value: 4, max: 4 } } });
    const [t] = await game.scenes[0].createEmbeddedDocuments("Token", [{ name, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950, elevation: 0, disposition: 0, displayName: 20,
      flags: { foundry3d: { enemy: true, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
    return { a, t };
  };
  const world = () => ({ monster: game.system.id === "morkborg" ? "creature" : "monster" });
  const owned = (c, u = "p1") => (c.a.ownership[u] ?? 0) >= 3;
  const status = (g) => g.see("m.char_creator.status.text");
  const inside = (g, text) => until(() => g.see("m.joined and not m.making and m.load_state == ''"), text, 30);
  const set = (gm, s) => gm.see(`m._send(${JSON.stringify({ type: "gameplay-set", ...s })})`);
  const items = (a) => a.items.filter((i) => i.type !== "class").map((i) => i.name).join();

  CONFIG.MB.itemEquipmentTypes = ["weapon", "armor", "shield", "misc", "ammo", "container", "scroll"];
  newWorld("morkborg");
  const gret = await hero("Gret", "p1");
  let bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await inside(mike, "Mike is in, as Gret");

  // ---------- Followers belong to the character ----------
  const dog = await creature("Dog", 1), rat = await creature("Rat", 2);
  await gm.see(`m._send({"type": "char-owners", "id": "${dog.t.id}", "player": "p1", "on": true})`);
  await until(() => owned(dog), "the GM gives Mike a dog");
  await rat.a.update({ ownership: { ...rat.a.ownership, p1: 3 } }); // (in Foundry itself)
  await until(() => JSON.parse(rat.t.flags.foundry3d.of || "{}").p1 === gret.id, "a rat given in Foundry belongs to Gret too");
  check(JSON.parse(dog.t.flags.foundry3d.of || "{}").p1 === gret.id, "the dog belongs to Gret, not to Mike");

  // ---------- The warning, and the GM's yes ----------
  await mike.see("m.char_creator.open()");
  await until(() => mike.see("m.char_creator.types.size() == 1 and m.char_creator.rules.get('state') == 'ask'"), "Mike opens the Characters window: the GM has to be asked");
  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.warn_box.is_visible_in_tree()"), "a warning comes first");
  console.log("         " + (await mike.see("m.char_creator.warn_label.text")));
  await mike.shot("warning");
  check(game.actors.length === 3 && !(await gm.see("m.roll_prompt.panel.visible")), "nothing is made yet, and the GM isn't asked");
  await mike.press("Cancel");
  await wait(300);
  check(!(await mike.see("m.char_creator.warn_box.visible")) && gret.system.hp.value === 5 && !bot.run("newChars").has(0), "Cancel changes nothing");
  await mike.see("m._send({'type': 'char-roll', 'actorType': 'character', 'pool': []})");
  await until(() => errors.some((e) => /ask the GM/.test(e)), "the rules bot refuses a roll without the GM's yes");
  await mike.see("m._send({'type': 'char-new', 'name': 'Cheat', 'actorType': 'character'})");
  await wait(500);
  check(game.actors.length === 3, "... and a blank character too");

  await mike.press("Roll a random character");
  await mike.press("Accept and ask the GM");
  await until(() => mike.see("m.char_creator.rules.get('state') == 'waiting'"), "Accept asks the GM: " + (await status(mike)));
  await until(() => gm.see("m.roll_prompt.panel.is_visible_in_tree()"), "the GM gets the question");
  await gm.shot("question");
  await gm.press("Forbid");
  await until(async () => /doesn't allow/.test(await status(mike)), "Forbid: Mike is told");
  check(gret.system.hp.value === 5 && items(gret) === "Mace,Rope", "... and Gret is as before");

  await mike.press("Roll a random character");
  await mike.press("Accept and ask the GM");
  await until(() => gm.see("m.roll_prompt.panel.is_visible_in_tree()"), "asked again");
  await gm.press("Allow");
  await until(() => mike.see("m.char_creator.rules.get('state') == 'yes' and m.char_creator.cost_label.is_visible_in_tree()"), "Allow: the window says what it costs");
  console.log("         " + (await mike.see("m.char_creator.cost_label.text")));
  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.roll_box.is_visible_in_tree()"), "Mike rolls");
  await mike.shot("rolled");
  await wait(300);
  check(gret.system.hp.value === 5 && items(gret) === "Mace,Rope" && gret.system.silver === 30, "Gret still lives, with everything they have");

  // ---------- No re-rolls ----------
  const first = await mike.see("m.char_creator.roll.id");
  check(!(await mike.see("m.char_creator.roll_again.is_visible_in_tree() or m.char_creator.make_button.is_visible_in_tree()")), "no button to roll again");
  errors.length = 0;
  await mike.see("m._send({'type': 'char-roll', 'actorType': 'character', 'pool': []})");
  await until(() => errors.some((e) => /Your roll stands/.test(e)), "the rules bot refuses a second roll");
  await mike.see("m._send({'type': 'char-new', 'name': 'Cheat', 'actorType': 'character'})");
  await wait(500);
  check(game.actors.length === 4, "... and a blank one instead");
  await mike.see("m.char_creator.close()");
  await leave("p1", bot);
  await wait(1500);
  check(!!game.actors.get(first), "the roll is kept when Mike leaves");
  await enter("p1", bot);
  await inside(mike, "Mike is back, as Gret");
  await mike.see("m.char_creator.open()");
  await until(() => mike.see(`m.char_creator.roll.get("id") == "${first}" and m.char_creator.roll_box.is_visible_in_tree()`), "the same roll is still there");
  await gm.see("m.settings.open()");
  await until(() => gm.see("m.settings._again_box.is_visible_in_tree() or m.settings._again_box.get_child_count() == 3"), "Settings > Gameplay lists the players");
  await gm.see("m.settings._tabs.set_current_tab(4)");
  await wait(200);
  await gm.shot("gameplay");
  check(await gm.see("not m.settings._tabs.is_tab_hidden(4) and m.settings._no_rerolls.button_pressed and m.settings._new_character.selected == 0"), "... with re-rolls refused, as Mörk Borg wants it, and Ask me each time");
  check(await mike.see("m.settings.is_gm.call() == false"), "players don't have that tab");
  await gm.press("Mike");
  await until(() => mike.see("m.char_creator.roll_again.is_visible_in_tree()"), "the GM lets Mike roll once more");
  check(!(await mike.see("m.char_creator.warn_box.visible")), "without another warning");
  await mike.press("Roll again");
  await until(() => mike.see(`m.char_creator.roll.get("id") != "${first}" and not m.char_creator._busy`), "... and there is another");
  await until(() => mike.see("not m.char_creator.roll_again.is_visible_in_tree()"), "but only once");
  check(!game.actors.get(first), "the first roll is gone");
  check(game.users.get("p1").getFlag("foundry3d", "reroll") === false, "the GM's tick is used up");
  await gm.see("m.settings.close()");

  // ---------- The new one enters, the old one dies ----------
  if (!(await mike.see("['yes'].has(m.char_creator.rules.get('state'))"))) check(false, "the GM's yes still counts after leaving: " + (await mike.see("m.char_creator.rules.get('state')")));
  const name = await mike.see("m.char_creator.roll_name.text");
  await mike.press("Play " + name);
  await until(() => game.users.get("p1").character?.name === name, "Mike plays " + name);
  await until(() => gret.system.hp.value < 0 && items(gret) === "" && !gret.system.silver, `Gret is dead, with nothing left (HP ${gret.system.hp.value}, "${items(gret)}", ${gret.system.silver} silver)`);
  await inside(mike, "the new character is in the scene");
  await wait(500);
  check(!(await mike.see("m.death.active()")), "no death screen for it");
  await mike.see("m.char_creator.close()");
  await until(() => !owned(dog) && !owned(rat), "Gret's dog and rat are nobody's now", 5);
  await wait(1000);
  const stood = dog.t.x;
  await wait(2000);
  check(!owned(dog) && !owned(rat) && (await mike.see("m.party.entries.filter(func(e): return not e.get('dead', false)).size()")) === 1, "the new character has none of them: " + JSON.stringify(await mike.see("m.party.entries.map(func(e): return e.name)")));
  check(game.scenes[0].tokens.includes(dog.t) && dog.t.x === stood, "the dog is still there, and stays where it is");
  const now = game.users.get("p1").character;
  await gm.see(`m._send({"type": "char-owners", "id": "${dog.t.id}", "player": "p1", "on": true})`);
  await until(() => owned(dog) && JSON.parse(dog.t.flags.foundry3d.of).p1 === now.id, "the GM can give it to the new character");
  await until(() => gm.see("m.graves.list.size() == 1"), "Gret has a gravestone (Mörk Borg's own rule)");
  check(!!gret.getFlag("foundry3d", "grave"), "... kept with Gret in Foundry");

  // ---------- Dying otherwise, coming back, being deleted ----------
  await now.update({ "system.hp": { value: -1, max: 5 } });
  await until(() => !owned(dog), "the character is killed: the dog is nobody's");
  await now.update({ "system.hp": { value: 3, max: 5 } });
  await until(() => owned(dog), "the death is undone: the dog is theirs again");

  // ---------- Always allowed, the old one kept ----------
  await set(gm, { set: { newCharacter: "keep", rerolls: true } });
  await until(() => gm.see("m.settings._new_character.selected == 2 and not m.settings._no_rerolls.button_pressed"), "the GM allows them always, and keeps the old ones; re-rolls allowed");
  await mike.see("m.char_creator.open()");
  await until(() => mike.see("m.char_creator.rules.get('state') == 'tell' and m.char_creator.roll.is_empty()"), "Mike's window knows");
  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.warn_box.is_visible_in_tree()"), "the warning still comes");
  console.log("         " + (await mike.see("m.char_creator.warn_label.text")));
  await mike.press("Accept");
  await until(() => mike.see("m.char_creator.roll_box.is_visible_in_tree()"), "Accept rolls at once");
  const one = await mike.see("m.char_creator.roll.id");
  await mike.press("Roll again");
  await until(() => mike.see(`m.char_creator.roll.id != "${one}" and not m.char_creator._busy`), "and again");
  await mike.press("Play " + (await mike.see("m.char_creator.roll_name.text")));
  await until(() => game.users.get("p1").character !== now, "Mike plays the next one");
  await inside(mike, "it is in the scene");
  await wait(1500);
  check(now.system.hp.value === 3 && items(now) === "Sword", "the old one lives, with its things");
  check(owned(dog), "and keeps its dog");
  check(!game.scenes[0].tokens.some((t) => t.actorId === now.id && !t.hidden), "... out of the scene");

  // ---------- Never ----------
  await set(gm, { set: { newCharacter: "forbid" } });
  await mike.see("m.char_creator.open()");
  await until(() => mike.see("m.char_creator.rules.get('state') == 'no' and m.char_creator.types.size() == 1"), "the GM forbids them");
  const before = game.actors.length;
  await mike.press("Roll a random character");
  await wait(400);
  check(game.actors.length === before && /allows no new character/.test(await status(mike)), "... " + (await status(mike)));
  await mike.see("m.char_creator.close()");
  await now.delete();
  await until(() => !owned(dog), "a deleted character's dog is nobody's");
  await set(gm, { set: null });
  await until(() => gm.see("m.settings._new_character.selected == 0 and m.settings._no_rerolls.button_pressed"), "Reset brings back the usual: ask, no re-rolls");

  // ---------- After a death nobody asks ----------
  const third = game.users.get("p1").character;
  await third.update({ "system.hp": { value: -2, max: 5 } });
  await wait(1500);
  await mike.see("m.char_creator.open()");
  await until(() => mike.see("m.char_creator.rules.get('state') == 'free' and m.char_creator.types.size() == 1"), "a dead character's player needs no permission");
  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.roll_box.is_visible_in_tree()"), "they roll at once, without a warning");
  await mike.press("Play " + (await mike.see("m.char_creator.roll_name.text")));
  await until(() => game.users.get("p1").character !== third, "and play it");
  await inside(mike, "in the scene");
  check(items(third) === "Sword", "the dead one's things stay on the body");

  // ---------- What was given before this was kept ----------
  await leave("p1", bot);
  await leave("gm", bot);
  clearInterval(bot.timer);
  await wait(1200);
  newWorld("morkborg");
  const dead = await hero("Old Gret", "p1");
  await dead.update({ "system.hp": { value: -1, max: 5 } });
  await hero("Vretch", "p1");
  await hero("Annika", "p2");
  const left = await creature("Left dog", 1), anns = await creature("Ann's cat", 2);
  await left.a.update({ ownership: { default: 0, p1: 3 } });
  await anns.a.update({ ownership: { default: 0, p2: 3 } });
  bot = startBot();
  await wait(1500);
  await enter("gm", bot);
  await until(() => !owned(left), "a creature left over from a dead character is nobody's, once");
  check(owned(anns, "p2"), "who has no dead character keeps theirs");
  await gm.see(`m._send({"type": "char-owners", "id": "${left.t.id}", "player": "p1", "on": true})`);
  await until(() => owned(left), "it can be given again");
  await wait(2500);
  check(owned(left), "... and stays");
  await leave("gm", bot);
  clearInterval(bot.timer);
  await wait(1200);

  // ---------- Another game system ----------
  delete globalThis.foundry3dRules; // (another page)
  newWorld("other");
  const bodil = await hero("Bodil", "p1", "hero");
  bot = startBot();
  await wait(1500);
  await enter("gm", bot);
  await until(() => gm.see("m.joined and m.dm.rule_names.is_empty()"), "another system, without a rules module");
  await enter("p1", bot);
  await inside(mike, "Mike is in");
  check(!(await gm.see("m.dm.builder.grave_check.visible")), "no Gravestones tick there");
  await gm.see("m._send({'type': 'gameplay-get'})");
  await until(() => gm.see("m.settings._no_rerolls.button_pressed == false"), "re-rolls are allowed there");
  await set(gm, { set: { newCharacter: "allow" } });
  await mike.see("m.char_creator.open()");
  await until(() => mike.see("m.char_creator.rules.get('state') == 'tell' and m.char_creator.types.size() == 1"), "new characters are always allowed");
  await mike.see("m.char_creator.name_edit.set_text('Karl')");
  await mike.press("Create and play");
  await mike.press("Accept");
  await until(() => game.users.get("p1").character?.name === "Karl", "a blank one replaces the old one");
  await until(() => bodil.system.hp.value === 0 && items(bodil) === "", `which is dead, by the core's own rule (HP ${bodil.system.hp.value}, "${items(bodil)}")`);
  await wait(1500);
  check(!bodil.getFlag("foundry3d", "grave"), "and gets no gravestone");

  for (const g of Object.values(games)) g.quit();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(problems() ? `NEW CHARACTER CHECK: ${problems()} problem(s)` : "NEW CHARACTER CHECK: all right");
  process.exit(problems() ? 1 : 0);
})();
