// Checks the world clock: Foundry's world time, what the GM and scripts do with it, and the sky on
// the GM's and a player's screen. The whole rules bot and real games around a small stand-in for
// Foundry; no real Foundry is ever touched.
//   node tools/check_clock.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const { wait, check, until, Hooks, relay, newWorld, server, startBot, startGame, problems } = require("./stand_in");
const { Clock, install } = require("../rules-bot/clock.js");
const T = require("../rules-bot/triggers.js");

if (!process.env.LOG) console.warn = console.error = () => {};
const H = 3600, D = 24 * H;

async function rules() {
  const said = [], passed = [];
  let ms = new Date(2026, 5, 1, 12, 0, 0).getTime(), t = 0, saved = null, fail = false, others = 0;
  const c = new Clock({ now: () => ms, warn: () => {}, onChange: () => said.push(c.message("all")), onPass: (a, b) => passed.push([a, b]),
    page: async (what, arg) => {
      if (what === "read") return { t, how: saved || {}, hours: 24, mins: 60, secs: 60 };
      if (what === "save") return void (saved = arg);
      if (fail) throw new Error("no");
      t += arg + others;
      others = 0;
      return t;
    } });
  const pass = async (sec) => { for (let i = 0; i < sec; i++) { ms += 1000; c.tick(); } await c.queue; };
  t = 5 * D + 8 * H;
  await c.start();
  await pass(600);
  check(c.ofDay === 8 * H && t === 5 * D + 8 * H, "at first it stands still, and Foundry's time is left alone");
  await c.set({ run: "speed", speed: 60 });
  await pass(60);
  check(c.ofDay === 9 * H && t === 5 * D + 9 * H, "60 times as fast: an hour in a minute, in Foundry too");
  t += 2 * H;
  c.heard({ t });
  check(c.ofDay === 11 * H, "somebody else in Foundry adds two hours: they count");
  others = 7;
  await pass(1);
  check(c.time === t && t === 5 * D + 11 * H + 60 + 7, "also while we are writing");
  passed.length = 0;
  await c.set({ sec: 6 * H });
  check(c.ofDay === 6 * H && t === 5 * D + 6 * H && !passed.length, "set to an earlier hour of the same day; nothing goes off");
  await c.set({ add: 8 * H });
  check(c.ofDay === 14 * H && c.passed([12, 0], ...passed.at(-1)) && !c.passed([14, 30], ...passed.at(-1)), "eight hours later: noon went by");
  check(c.passed([0, 0], D - 5, D + 5) && c.passed([23, 59], D - 100, D + 5) && !c.passed([0, 0], D, D + 5) && c.passed([3, 0], 0, 3 * D) && !c.passed([25, 0], 0, 3 * D), "times over midnight, and once however long the leap");
  check(c.between([18, 0], [6, 0]) === false && c.between([14, 0], [14, 1]) && c.between([22, 0], [15, 0]), "between two times, over midnight too");
  await c.set({ run: "" });
  await pass(100);
  check(c.ofDay === 14 * H, "paused, it stands still");
  await c.set({ run: "real" });
  const d = new Date(ms);
  check(Math.abs(c.ofDay - (d.getHours() * H + d.getMinutes() * 60 + d.getSeconds())) < 1 && Math.floor(c.time / D) === 5, "real time: this computer's time of day, on the same day");
  await pass(300);
  const e = new Date(ms);
  check(Math.abs(c.ofDay - (e.getHours() * H + e.getMinutes() * 60 + e.getSeconds())) < 1, "and it keeps to it");
  said.length = 0;
  ms += 3600e3 * 2;
  c.at += 3600e3 * 2; // the computer's clock was changed, no time went by
  c.tick();
  check(said.length === 1, "this computer's clock is changed: everybody hears of it");
  await c.set({ run: "speed", speed: 1, sky: [[30, 2], [6, 0.5], ["x", 1], [6, 0.7]], light: [] });
  check(JSON.stringify(c.how.sky) === "[[6,0.5],[24,1]]" && c.how.light === null && c.how.speed === 1, "curves are made safe");
  await c.set({ speed: -3, run: "backwards" });
  check(c.how.speed === 1 && c.how.run === "speed", "a speed or a way to run that can't be is left out");
  fail = true;
  const was = c.time;
  await c.set({ add: H }).then(() => check(false, "a write that fails is reported"), () => check(true, "a write that fails is reported"));
  fail = false;
  await pass(1);
  check(c.time === was + H + 1 && t === c.time, "and made up for later");
  const again = new Clock({ now: () => ms, onChange() {}, onPass() {}, page: async () => ({ t, how: saved, hours: 24, mins: 60, secs: 60 }) });
  await again.start();
  check(again.how.run === "speed" && again.how.sky.length === 2 && again.time === c.time, "after a restart of the bot it goes on as it was");
}

(async () => {
  await rules();
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, got = { gm: [], p1: [] };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    if (relay[shown].d.to !== "all" && relay[shown].d.to !== id) continue;
    got[id]?.push(relay[shown].d);
    games[id]?.message(relay[shown].d);
  } }, 10);
  newWorld("morkborg");
  // Foundry's time, as its documentation describes it.
  let world = 3 * D + 12 * H;
  game.time = { get worldTime() { return world; }, calendar: { days: { hoursPerDay: 24, minutesPerHour: 60, secondsPerMinute: 60 } },
    advance: async (d) => { world += d; Hooks.call("updateWorldTime", world, d, {}, "bot"); return world; } };
  const page = {};
  const bot = startBot("globalThis.__f3dClock = (r) => clock.heard(r); await page.evaluate(Clock.install);", page);
  await until(() => bot.run("clock.ready"), "the bot has Foundry's time");
  await wait(1200);
  for (const u of ["gm", "p1"]) game.users.get(u).active = true;
  await Actor.create({ name: "Mike", type: "character", ownership: { default: 0, p1: 3 } });
  const gm = (games.gm = await startGame("gm", bot)), mike = (games.p1 = await startGame("p1", bot));
  for (const g of [gm, mike]) { await g.ask({ size: [1280, 720] }); await g.ask({ join: 1 }); }
  await until(async () => (await gm.see("m.joined and m.load_state == ''")) && (await mike.see("m.joined and m.load_state == ''")), "the GM and a player are in", 40);
  check(await gm.see("m.view.clock.known and m.view.clock.text() == '12:00'") && await mike.see("m.view.clock.text() == '12:00'"), "both have the time");
  check(await mike.see("not m.view.sky.has('c') and m.view.sky_hour() < 0.0"), "the scene doesn't follow it");

  // The GM's controls, in Play mode.
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await gm.ask({ do: "m.panels.open_window('dm.world')" });
  await wait(300);
  await gm.ask({ do: "m.dm.builder.clock_ui.now.text_submitted.emit('18:30')" });
  await until(async () => world === 3 * D + 18.5 * H && (await mike.see("m.view.clock.text() == '18:30'")), "18:30 typed in: Foundry and the player have it");
  await until(() => gm.see("m.dm.builder.clock_ui.now.text == '18:30'"), "and the field shows it");
  await gm.press("+ 1 h");
  await until(() => world === 3 * D + 19.5 * H, "+ 1 h");
  await gm.press("- 10 min");
  await until(() => world === 3 * D + 19.5 * H - 600, "- 10 min");
  await gm.ask({ do: "m.dm.builder.clock_ui.now.text_submitted.emit('99')" });
  await wait(300);
  check(world === 3 * D + 19.5 * H - 600 && await gm.see("m.dm.builder.clock_ui.now.text == '19:20'"), "a time that can't be changes nothing");
  const from = world;
  await gm.ask({ do: "m.dm.builder.clock_ui.run.item_selected.emit(1)" });
  await until(() => gm.see("m.dm.builder.clock_ui.speed_row.is_visible_in_tree()"), "Running: the speed shows");
  await gm.ask({ do: "m.dm.builder.clock_ui.speed.set_value(600.0)" });
  await until(() => world > from + 1200, "600 times as fast, Foundry's time goes on by itself");
  const [a, b] = [await gm.see("m.view.clock.of_day()"), await mike.see("m.view.clock.of_day()")];
  check(Math.abs(a - b) < 300 && Math.abs(b - (world % D)) < 1500, `the GM, the player and Foundry agree (${Math.round(a)}, ${Math.round(b)}, ${world % D})`);
  await gm.ask({ do: "m.dm.builder.clock_ui.run.item_selected.emit(2)" });
  await wait(500);
  const now = new Date();
  check(Math.abs((world % D) - (now.getHours() * H + now.getMinutes() * 60 + now.getSeconds())) < 5 && await gm.see("not m.dm.builder.clock_ui.steps.visible"), "Real time: Foundry has this computer's time of day");
  await gm.ask({ do: "m.dm.builder.clock_ui.run.item_selected.emit(0)" });
  await until(() => gm.see("m.view.clock.run == ''"), "Paused");
  await game.time.advance(100);
  await until(async () => Math.abs((await mike.see("m.view.clock.of_day()")) - (world % D)) < 1.5, "another module changes the time: the player has it");
  bot.message({ to: "bot", from: "p1", type: "clock-set", sec: 0 });
  await wait(300);
  check(world % D !== 0, "a player can't set it");

  // A scene that follows it.
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.dm.builder.clock_ui.now.text_submitted.emit('12:00')" });
  await gm.ask({ do: "m.view.set_sky({'k': 'day'})" });
  await gm.ask({ do: "m.dm.builder.sync_sky()" });
  await gm.ask({ do: "m.dm.builder.time_from.select(2)" });
  await gm.ask({ do: "m.dm.builder.time_from.item_selected.emit(2)" });
  check(await gm.see("m.view.sky.get('c') == 1 and m.dm.builder.clock_ui.is_visible_in_tree()"), "Time of day: World clock");
  await gm.ask({ do: "m.dm.undo_step(false)" });
  check(await gm.see("not m.view.sky.has('c') and m.dm.builder.time_from.selected == 0"), "undo takes it back");
  await gm.ask({ do: "m.dm.undo_step(true)" });
  check(await gm.see("m.view.sky.get('c') == 1 and m.dm.builder.time_from.selected == 2"), "redo");
  const kept = await bot.run("JSON.stringify([cleanScene({ sky: { k: 'day', c: 1, h: 5 } }).sky, cleanScene({ sky: { k: 'day', h: 5 } }).sky])");
  check(kept === '[{"k":"day","c":1},{"k":"day","h":5}]', "the bot keeps the switch when the scene is saved: " + kept);
  await mike.ask({ do: "m.view.set_sky({'k': 'day', 'c': 1})" });
  const light = () => mike.see("m.view.env.ambient_light_color.get_luminance()");
  await wait(2500);
  const noon = await light();
  await mike.shot("clock-noon");
  await gm.ask({ do: "m.dm.builder.clock_ui.now.text_submitted.emit('23:00')" });
  const between = new Set();
  for (const end = Date.now() + 3000; Date.now() < end; await wait(20)) between.add(await light());
  const night = await light();
  await mike.shot("clock-night");
  await gm.shot("clock-gm");
  check(night < noon * 0.5 && between.size > 4, `the player's light goes down smoothly (${noon.toFixed(2)} to ${night.toFixed(2)} by way of ${between.size - 2} others)`);
  // The curves.
  await gm.ask({ do: "m.dm.builder.clock_ui.open_curves()" });
  await wait(300);
  await gm.shot("clock-curves");
  await gm.ask({ do: "m.dm.builder.clock_ui._curves['light'].points.assign([[0.0, 1.0], [12.0, 1.0]])" });
  await gm.ask({ do: "m.dm.builder.clock_ui._curves['light'].changed.emit(true)" });
  await wait(600);
  check(Math.abs((await light()) - noon) < 0.02 && game.user.getFlag("foundry3d", "clock").light.length === 2, "the GM's own light curve: as bright at night, and it is kept in Foundry");
  await gm.ask({ do: "m.dm.send.call({'type': 'clock-set', 'light': null})" });
  await until(async () => Math.abs((await light()) - night) < 0.02, "Usual light: dark again");

  // Triggers.
  const logic = T.cleanLogic({ triggers: [
    { id: "a", name: "Gates", cells: [], script: "WHEN time 6:00\nSAY \"The gates open.\"" },
    { id: "b", name: "Once", cells: [], script: "WHEN time 6:30\nONCE\nIF time 18:00 TO 6:00\nSAY \"night\"\nELSE\nSAY \"morning\"\nEND" }] }, {});
  check(!logic.errors.length, "WHEN time and IF time are read " + logic.errors.join(" "));
  globalThis.__logic = logic.logic;
  const said = () => got.p1.filter((d) => d.type === "trigger-say").map((d) => d.text).join("|");
  await bot.run("setLogic(states.get('hall'), globalThis.__logic)");
  await gm.press("+ 8 h");
  await until(() => said() === "The gates open.|morning" || said() === "morning|The gates open.", "eight hours later both have gone off");
  await gm.press("+ 1 h");
  await wait(500);
  check(said().split("|").length === 2, "and only then: " + said());
  for (let i = 0; i < 3; i++) { await gm.press("+ 8 h"); await wait(100); }
  await wait(600);
  check(said().split("|").length === 3, "the next day the one without ONCE again: " + said());
  for (const g of [gm, mike]) g.quit();
  console.log(problems() ? `CLOCK: ${problems()} problems` : "CLOCK: all right");
  process.exit(problems() ? 1 : 0);
})();
