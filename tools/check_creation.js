// Checks how players without a character come into the game: the creation screen, nothing made for
// them, what the GM sees, and "You are ..." on their screen. Runs the whole rules bot against a small
// stand-in for Foundry, together with the real game, which is played with mouse clicks:
//   node tools/check_creation.js        (SHOTS=<folder>: in a window, with pictures of the screens)
const fs = require("fs");
const { tmp, shots, wait, check, until, Actor, relay, newWorld, server, startBot, startGame, problems, sceneAsked } = require("./stand_in");

// What the stand-in doesn't have (files, playlists) the bot complains about; LOG=1 shows it.
if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  const leave = (id, bot) => { game.users.get(id).active = false; bot.user(id, false); };
  const names = () => game.actors.map((a) => a.name).join();
  const you = (g) => g.see("m.hud.you_label.text if m.hud.you_label.is_visible_in_tree() else ''");

  // ---------- Mörk Borg, with the system's generator ----------
  newWorld("morkborg");
  // What an older version made by itself for Mike: empty, with its token still in the scene.
  const old = await Actor.create({ name: "mike", type: "character" });
  await game.scenes[0].createEmbeddedDocuments("Token", [{ name: "mike", actorId: old.id, actorLink: true, width: 1, x: 5000, y: 5000, hidden: false, flags: { foundry3d: { player: "p1" } } }]);
  // Ann has a character with something in it.
  const ann = await Actor.create({ name: "Ann the Bold", type: "character", ownership: { default: 0, p2: 3 } });
  await game.users.get("p2").update({ character: ann.id });
  let bot = startBot();
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.is_open()"), "a player with nothing but an untouched empty character gets the creation screen");
  check(names() === "mike,Ann the Bold" && !bot.sessions.size, "no character is made for them, and the old empty one is still in Foundry");
  await until(() => game.scenes[0].tokens[0].hidden, "... but no longer stands in the scene", 3);
  await until(() => gm.see("m.roll_prompt.wait_box.get_child_count() == 1 and m.roll_prompt.wait_box.get_child(0).text.contains('Mike')"), "the GM sees that Mike is making a character");
  await until(() => sceneAsked() === 1, "the scene downloads meanwhile");
  await until(() => mike.see("m.char_creator.types.size() == 1"), "the screen knows what there is to make");
  check(!(await mike.see("m.char_creator.owned_box.visible or m.char_creator.warn_box.visible or m.char_creator.cost_label.visible")), "it shows nothing about characters they don't have");
  for (const [w, h] of [[1280, 720], [1024, 600], [1920, 1080]]) {
    await mike.ask({ size: [w, h] });
    const r = await mike.see("m.char_creator.panel.get_global_rect()");
    check(r[0] >= 0 && r[1] >= 0 && r[0] + r[2] <= w && r[1] + r[3] <= h, `it fits a window of ${w}x${h}: ${r.map(Math.round)}`);
    await mike.shot(`create-${w}`);
  }
  await mike.ask({ key: "Escape" });
  await mike.see("m.char_creator.toggle()");
  check(await mike.see("m.char_creator.is_open()"), "Esc doesn't lead past it into nothing");

  await mike.press("Roll a random character");
  await until(() => mike.see("m.char_creator.roll_box.visible"), "a roll shows");
  await mike.ask({ size: [1024, 600] });
  let r = await mike.see("m.char_creator.panel.get_global_rect()");
  check(r[0] >= 0 && r[1] >= 0 && r[0] + r[2] <= 1024 && r[1] + r[3] <= 600, "the screen with a roll fits a window of 1024x600: " + r.map(Math.round));
  await mike.shot("create-roll-1024");
  await mike.ask({ size: [1280, 720] });
  await mike.shot("create-roll-1280");
  await mike.ask({ size: [1920, 1080] });
  await wait(500);
  check(await mike.see("[m.char_creator.roll_scroll, m.char_creator.ticks.get_parent()].all(func(s): return not s.get_v_scroll_bar().visible)"), "on a big screen all of the roll shows without scrolling");
  await mike.shot("create-roll-1920");
  await mike.ask({ size: [1280, 720] });
  check(!(await mike.see("m.char_creator.roll_again.is_visible_in_tree() or m.char_creator.make_button.is_visible_in_tree()")), "Mörk Borg: the first roll stands");
  const stands = await mike.see("m.char_creator.roll_name.text");
  await mike.press("Leave game");
  leave("p1", bot);
  await wait(1500);
  check(names() === "mike,Ann the Bold," + stands, "leaving keeps the roll: " + names());
  check(await mike.see("m.connect_panel.is_visible_in_tree() and not m.char_creator.is_open()"), "... and leads to the start screen");
  await until(() => gm.see("m.roll_prompt.wait_box.get_child_count() == 0"), "... and the GM no longer waits for them");

  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.types.size() == 1"), "they come back to the screen the next time");
  await until(() => mike.see("m.char_creator.roll_box.visible"), "and the same roll waits for them");
  const rolledName = await mike.see("m.char_creator.roll_name.text");
  await mike.press("Play " + rolledName);
  await until(() => mike.see("m.joined and m.load_state == ''"), "they enter the world with it", 30);
  check(rolledName === stands, "... " + rolledName);
  check(!(await mike.see("m.making or m.char_creator.is_open()")), "the screen is gone");
  const at = await mike.see("[m.token.position.x, m.token.position.z]");
  check(Math.abs(at[0] - 3) < 0.1 && Math.abs(at[1] - 2) < 0.1, "they stand at the spawn point: " + at);
  check(game.users.get("p1").character?.name === rolledName, "it is their assigned character in Foundry");
  check(sceneAsked() === 1, "the scene wasn't downloaded a second time");
  await until(() => gm.see("m.roll_prompt.wait_box.get_child_count() == 0"), "the GM's note is gone");

  // ---------- "You are ..." ----------
  check((await you(mike)) === "You are " + rolledName, "the top of the screen says who they are: " + (await you(mike)));
  await game.users.get("p1").character.update({ name: "Grimwald" });
  await until(async () => (await you(mike)) === "You are Grimwald", "a new name in Foundry shows", 4);
  await ann.update({ ownership: { ...ann.ownership, p1: 3 } });
  const annGame = await enter("p2", bot);
  await until(() => annGame.see("m.joined and not m.making and m.load_state == ''"), "a player with an assigned character goes straight in", 30);
  check((await you(annGame)) === "You are Ann the Bold" && !(await annGame.see("m.char_creator.is_open()")), "... as " + (await you(annGame)));
  check(await annGame.see("m.others.has('p1') and m.looks.has('p1')"), "... and sees how the others look");
  leave("p2", bot);
  await annGame.see("m._leave_game('')"); // (or it goes on saying "here", and they are back)
  const long = "Grimwald Aethelred von Schattenburg zu Untergrund the Thrice Cursed";
  await mike.see("m.hud.change('downloads', {'hidden': true})"); // (the stand-in has no library files, so it would stay)
  const order = ["Grimwald", "Skeleton Minion 1", "Skeleton Minion 2", "Skeleton Warrior 1", "Ann the Bold", "Skeleton Mage 1"];
  for (const [w, h] of [[1280, 720], [1024, 600], [1920, 1080], [2560, 1440]]) {
    await mike.ask({ size: [w, h] });
    for (const name of ["Grimwald", long]) {
      await mike.see(`m.hud.set_name_text("${name}")`);
      await mike.see(`m.hud.set_turn_order(${JSON.stringify(order.map((n, i) => ({ name: n, now: !i, mine: !i })))})`);
      await mike.see("m.hud.set_turn_text('Round 1   YOUR TURN')");
      await wait(250);
      const a = await mike.see("m.hud.rect_of('you')"), b = await mike.see("m.hud.rect_of('turns')");
      const apart = a[0] >= b[0] + b[2] || a[1] >= b[1] + b[3];
      check(apart && a[0] >= 0 && a[1] < h / 5 && a[0] + a[2] <= w && a[1] + a[3] < h / 2, `${w}x${h}: a ${name === long ? "long" : "short"} name stands at the top, clear of the turn order: ${a.map(Math.round)} / ${b.map(Math.round)}`);
      await mike.shot(`you-${w}-${name === long ? "long" : "short"}`);
    }
    await mike.see("m.hud.set_turn_text('')");
  }
  await mike.ask({ size: [1280, 720] });
  await mike.see("m.hud.set_name_text('Grimwald')");
  await mike.shot("you-calm");
  // Another of their characters.
  await until(() => mike.see("m.party.entries.size() == 2"), "a character shared with them is one of theirs");
  await mike.see("m._go_into(m.party.entries.filter(func(e): return not e.current)[0])");
  await until(async () => (await you(mike)) === "You are Ann the Bold", "switching to another character changes the line");
  await mike.see("m.hud.change('you', {'hidden': true})");
  await wait(100);
  check((await you(mike)) === "", "like every piece it can be hidden");
  await mike.see("m.hud.reset_layout()");
  leave("p1", bot);
  await mike.see("m._leave_game('')");

  // ---------- The GM gives them one while they are at it; the bot starts anew ----------
  await game.users.get("p1").update({ character: null });
  for (const a of [...game.actors]) if (a.name !== "mike") await a.delete();
  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.types.size() == 1"), "a player whose character was deleted gets the creation screen");
  await wait(1500);
  const gift = await Actor.create({ name: "Karg", type: "character", ownership: { default: 0, p1: 3 } });
  await game.users.get("p1").update({ character: gift.id });
  await until(() => mike.see("m.char_creator.owned_box.visible and m.char_creator.status.text.contains('Karg')"), "a character the GM assigns meanwhile appears there");
  await mike.ask({ size: [1024, 600] });
  r = await mike.see("m.char_creator.panel.get_global_rect()");
  check(r[1] >= 0 && r[1] + r[3] <= 600, "with that list too it fits a window of 1024x600: " + r.map(Math.round));
  await mike.shot("create-given");
  await mike.press("Play this character");
  await until(() => mike.see("m.joined and m.load_state == ''"), "... and they go in with it", 30);
  check((await you(mike)) === "You are Karg", "... " + (await you(mike)));
  leave("p1", bot);
  await mike.see("m._leave_game('')");

  await game.users.get("p1").update({ character: null });
  const second = await Actor.create({ name: "Vretch", type: "character", ownership: { default: 0, p1: 3 } });
  await second.update({ "system.hp": { value: 3, max: 3 } });
  clearInterval(bot.timer);
  await wait(300);
  for (const t of game.scenes[0].tokens) t.hidden = true;
  bot = startBot();
  await wait(1500);
  gm.bot = bot;
  await gm.see("m._send({'type': 'join'})");
  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.owned.size() == 2"), "a player with characters but none selected chooses, or makes a new one");
  await mike.shot("create-choose");
  clearInterval(bot.timer);
  bot = startBot(); // started anew while they choose
  await wait(1500);
  mike.bot = bot;
  await mike.see("m.char_creator.owned_list.select(1)");
  const pick = await mike.see("m.char_creator.owned[1].name");
  await mike.press("Play this character");
  await until(() => mike.see("m.joined and m.load_state == ''"), "the choice still counts after the bot was started anew", 30);
  check((await you(mike)) === "You are " + pick && game.users.get("p1").character?.name === pick, "... and is their assigned character from now on: " + pick);
  leave("p1", bot);
  await mike.see("m._leave_game('')");
  clearInterval(bot.timer);

  // ---------- A game system nothing is known about ----------
  newWorld("other");
  bot = startBot();
  await wait(1500);
  await enter("p1", bot);
  await until(() => mike.see("m.making and m.char_creator.types.size() == 1"), "in a game system without creation data the screen comes too");
  await mike.ask({ size: [1280, 720] });
  await mike.shot("create-other");
  await mike.see("m.char_creator.name_edit.set_text('Bodil')");
  await mike.press("Create and play");
  await until(() => mike.see("m.joined and m.load_state == ''"), "and a blank character leads into the world", 30);
  check((await you(mike)) === "You are Bodil" && names() === "Bodil", "... " + (await you(mike)));

  for (const g of Object.values(games)) g.quit();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(problems() ? `CREATION CHECK: ${problems()} problem(s)` : "CREATION CHECK: all right");
  process.exit(problems() ? 1 : 0);
})();
