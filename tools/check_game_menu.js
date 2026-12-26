// Checks the player's Game menu (client/settings.gd): Esc opens it, it lists every window with its key as it is set now,
// a click opens that window, and Esc closes it again. The whole rules bot and the real game around a stand-in for Foundry.
//   node tools/check_game_menu.js        (SHOTS=<folder> under xvfb-run: with pictures; LOG=1: what they say)
const { wait, check, until, Actor, relay, newWorld, server, startBot, startGame, problems } = require("./stand_in");
if (!process.env.LOG) console.warn = console.error = () => {};

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    const { d } = relay[shown];
    if (d.to === "all" || d.to === id) games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  const gret = await Actor.create({ name: "Gret", type: "character", ownership: { default: 0, p1: 3 }, items: [],
    system: { hp: { value: 5, max: 7 }, omens: { value: 2, max: 2 }, silver: 60, powerUses: { value: 1, max: 3 }, abilities: { strength: { value: 2 }, agility: { value: 0 }, presence: { value: -1 }, toughness: { value: 1 } } } });
  await game.users.get("p1").update({ character: gret.id });
  const bot = startBot("await page.exposeFunction('__f3dJournal', () => {}); await page.evaluate(Journal.install);", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  game.users.get("p1").active = true;
  const mike = games.p1 = await startGame("p1", bot);
  mike.bot = bot;
  await mike.ask({ size: [1600, 900] });
  await mike.ask({ join: 1 });
  await until(() => mike.see("m.joined and m.load_state == ''"), "the player is in", 40);
  const M = "m.settings.", row = (id) => `${M}_menu_rows.filter(func(r): return r["id"] == "${id}")[0]`;
  const click = async (id) => { const [x, y, w, h] = await mike.see(`${row(id)}["button"].get_global_rect()`); await mike.ask({ mouse: { at: [[x + w / 2, y + h / 2]] } }); await wait(150); };
  const menu = async () => { await mike.ask({ key: "Escape" }); await until(() => mike.see(`${M}_menu_panel.is_visible_in_tree()`), "Esc: the Game menu", 5); };
  const list = () => mike.see(`${M}_menu_rows.filter(func(r): return r["button"].visible).map(func(r): return r["button"].text + ":" + r["key"].text)`);

  await menu();
  check((await list()).join() === "Resume:Escape,Character:C,Look:V,Chat and dice:T,Handouts:N,Animations:Q,Macros:M,Cargo:I,Characters:,Keys:F1,Edit HUD:,Settings:,Leave game:", "every window with its key: " + (await list()).join());
  check(await mike.see(`${row("cargo")}["button"].disabled and ${row("cargo")}["button"].tooltip_text.contains("No cart")`), "Cargo is grey while no cart is near");
  await wait(300);
  await mike.shot("menu");
  const open = { sheet: "m.sheet.is_open()", look: "m.look_editor.is_open()", roll_log: "m.roll_log.is_open()", handouts: "m.handouts.is_open()", animate: "m.acts_menu.visible",
    macros: "m.macro_editor.is_open()", characters: "m.char_creator.is_open()", help: "m.panels.help_open()", hud: "m.hud.editor.is_open()" };
  for (const [id, is] of Object.entries(open)) {
    if (!(await mike.see(`${M}_menu_panel.is_visible_in_tree()`))) await menu();
    check(!(await mike.see(is)), id + " is closed");
    await click(id);
    await until(() => mike.see(`${is} and not ${M}is_open()`), "a click opens " + id, 5);
    if (id !== "help") check(await mike.see("Input.mouse_mode != Input.MOUSE_MODE_CAPTURED"), "... with the mouse free");
    if (id === "animate") await mike.ask({ do: "m.acts_menu.hide()" });
    else {
      if (await mike.see("m.get_viewport().gui_get_focus_owner() != null")) await mike.ask({ do: "m.get_viewport().gui_release_focus()" });
      await mike.ask({ key: "Escape" });
    }
    await until(async () => !(await mike.see(is)), "... and Esc closes it", 5);
  }
  // Keys changed in Settings, and one taken away.
  await mike.ask({ do: "m.InputActions.set_keys('macros', [[KEY_P, 0]])\n\tm.InputActions.set_keys('handouts', [])" });
  await menu();
  const now = await list();
  check(now.includes("Macros:P") && now.includes("Handouts:"), "the keys as they are set now: " + now.join());
  await mike.ask({ do: "m.InputActions.set_keys('macros', m.InputActions.default_keys('macros'))\n\tm.InputActions.set_keys('handouts', m.InputActions.default_keys('handouts'))" });
  // A low screen: it scrolls, nothing is cut off.
  await mike.ask({ size: [1280, 420] });
  await wait(300);
  check(await mike.see(`${M}_menu_panel.get_global_rect().position.y >= 0 and ${M}_menu_panel.get_global_rect().end.y <= 420 and ${M}_menu_scroll.get_v_scroll_bar().visible`), "on a low screen it scrolls");
  await mike.shot("menu_low");
  await mike.ask({ size: [1600, 900] });
  await click("leave");
  check(await mike.see(`${M}_menu_confirm.visible and not ${M}_menu_scroll.visible`), "Leave game asks first");
  await mike.ask({ key: "Escape" });
  await mike.ask({ key: "Escape" });
  await until(() => mike.see(`not ${M}is_open()`), "Esc: back to the game", 5);
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `GAME MENU: ${problems()} problem(s)` : "GAME MENU: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM", e); process.exit(1); });
