// Checks how the GM and the rules bot come in: nothing starts before the button in the join window is
// clicked, then the bot, the GM or both, and each of them after the other. The real game starts the real
// rules bot with its browser, in a small Foundry web server of our own (fake_foundry.js):
//   node tools/check_gm_join.js     (SHOTS=<folder> under xvfb-run: with pictures; LOG=1: what they say)
//   ONLY=both|bot|gm|there: one of the four
const os = require("os");
const path = require("path");
const { wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot, botFolder } = require("./fake_foundry");

process.env.PLAYWRIGHT_BROWSERS_PATH ||= path.join(process.env.XDG_CACHE_HOME || (process.platform === "win32" ? process.env.LOCALAPPDATA : path.join(os.homedir(), ".cache")), "ms-playwright");
const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], doors: [], spawn: [3, 2, 0] });
const stop = [];
process.on("exit", () => { for (const f of stop) f(); });

// A Foundry of its own, and a GM who has come as far as the join window.
async function world() {
  const F = new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(hall) });
  await F.start();
  const g = await startGame("gm", null, false, F.url);
  stop.push(() => g.quit());
  await g.ask({ size: [1280, 720] });
  await g.ask({ do: `m.bot.bot_dir = ${JSON.stringify(botFolder())}` });
  return { F, g };
}
async function toWindow({ F, g }, text) {
  await g.ask({ do: "m._show_only(m.start_panel)" });
  await g.press("Join as GM");
  await g.ask({ do: `m.url_edit.text = "${F.url}"` });
  await g.press("Connect");
  await until(() => g.see("m.gm_panel.visible"), text + ": Connect opens the join window", 10);
  check((await g.see("m.gm_go.text")) === "Launch bot and join" && (await g.see("m.gm_who")) === "both", text + ": both is chosen");
}
const inGame = (g) => g.see("m.joined and m.is_dm and m.rejoin.is_empty() and not m.lost_panel.visible");
const bots = (F) => F.logins.filter((u) => u === "bot").length;
const gms = (F) => F.logins.filter((u) => u === "gm").length;
async function player(F) {
  const p = await startGame("p1", null, false, F.url);
  stop.push(() => p.quit());
  await p.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("p1", "Mike", ""))` });
  return p;
}

const parts = {
  async both() {
    const w = await world(), { F, g } = w;
    await toWindow(w, "both");
    await g.shot("window");
    await wait(4000);
    check(!F.logins.length && !(await g.see("m.bot.busy()")), "both: nothing starts by itself");
    await g.press("Launch bot and join");
    await g.press("Launch bot and join"); // (twice does nothing more)
    await until(() => inGame(g), "both: the bot and the GM are in", 60);
    check(F.logins.join() === "bot,gm", "both: first the bot, then the GM, each once (" + F.logins + ")");
    // Everything is remembered now. It still waits.
    await g.ask({ do: "m._leave_game('')" });
    await toWindow(w, "again");
    await wait(4000);
    check(F.logins.length === 2 && (await g.see("m.gm_panel.visible")), "again: nothing starts by itself with everything remembered");
    await g.press("Launch bot and join");
    await until(() => inGame(g), "again: the GM is in, with the bot that was there", 30);
    check(bots(F) === 1 && gms(F) === 2, "again: that bot wasn't started a second time");
  },

  async bot() {
    const w = await world(), { F, g } = w;
    await toWindow(w, "bot only");
    await g.press("Bot only");
    await g.shot("bot only");
    await g.press("Launch bot");
    await until(() => g.see("m.bot.is_in() and 'players can join' in m.gm_status.text"), "bot only: it is in, and the window says so", 60);
    await g.shot("bot is in");
    const p = await player(F);
    await until(() => p.see("m.joined or m.making"), "bot only: a player comes in without a GM", 30);
    await wait(3000);
    check(!gms(F) && !(await g.see("m.joined")) && (await g.see("m.gm_panel.visible")), "bot only: the GM stays out");
    const pid = await g.see("m.bot._pid");
    await g.press("GM only");
    await g.press("Join");
    await until(() => inGame(g), "the GM after the bot: in", 30);
    check((await g.see("m.bot._pid")) === pid && bots(F) === 1, "the GM after the bot: it is the same bot");
    check(await p.see("(m.joined or m.making) and not m.lost_panel.visible"), "the GM after the bot: the player noticed nothing");
  },

  async gm() {
    const w = await world(), { F, g } = w;
    await toWindow(w, "GM only");
    await g.press("GM only");
    await g.shot("gm only");
    await g.press("Join");
    await until(() => g.see("m.joined and m.is_dm and m.dm.active and m.lost_panel.visible and 'Launch bot' in m.lost_label.text"), "GM only: in the GM view without a rules bot, which says so", 15);
    await wait(2000);
    await g.shot("gm alone");
    check(!bots(F) && !(await g.see("m.bot.busy()")), "GM only: no bot was started");
    check((await g.see("m.dm.edit_mode")) === true, "GM only: Scene mode is there");
    await g.ask({ do: "m.view.add_prop('table', 2, 2, 0.0, 1.0)" });
    await g.ask({ do: "m.dm._save_as_named('new-hall')" });
    // The connection breaks meanwhile: back in, still without a bot.
    F.cut("gm");
    await until(async () => F.active().includes("gm") && (await g.see("m.rejoin.get('in', false)")), "GM only: back in after a lost connection", 20);
    check(await g.see("true and m._bot_missing()"), "GM only: File > Launch bot can be clicked");
    await g.ask({ do: "m.dm._on_file_menu(9)" });
    await until(() => inGame(g), "the bot after the GM: they are together", 60);
    check(bots(F) === 1 && !(await g.see("true and m._bot_missing()")), "the bot after the GM: one bot, and Launch bot is grey");
    await until(() => g.see("m.dm.content.kinds.size() > 0 and m.can_attack"), "the bot after the GM: its answers are there", 15);
    check((await g.see("m.view.props.size()")) === 1, "the bot after the GM: what was made before is still there");
    await until(() => { const f = F.files.get("worlds/w/foundry3d-scenes/new-hall.json"); return f && JSON.parse(f).props?.length === 1; }, "the bot after the GM: what was saved before is in Foundry now", 15);
    await g.shot("bot came");
  },

  async there() {
    // The bot was started by somebody else: before the GM, and after.
    const w = await world(), { F, g } = w;
    await toWindow(w, "a bot of others");
    await g.press("GM only");
    await g.press("Join");
    await until(() => g.see("m.joined and m.lost_panel.visible"), "a bot of others: the GM is in first", 15);
    await g.ask({ do: "m.view.add_prop('table', 2, 2, 0.0, 1.0)" });
    await g.ask({ do: "m.dm._save_as_named('hall')" });
    const bot = startBot(F);
    stop.push(() => bot.p.kill());
    await until(() => inGame(g), "a bot of others: once it is there, the GM has it", 60);
    await until(() => g.see("m.dm.replace_dialog != null and m.dm.replace_dialog.visible"), "a bot of others: a name that is taken in Foundry asks before it replaces that scene", 15);
    const kept = JSON.parse(F.files.get("worlds/w/foundry3d-scenes/hall.json"));
    check(kept.rooms.length === 1 && !kept.props?.length, "a bot of others: that scene is as it was");
    await g.ask({ do: "m.dm.replace_dialog.hide(); m.dm.replace_dialog.canceled.emit()" });
    await g.ask({ do: "m._leave_game('')" });
    await toWindow(w, "a bot of others, again");
    check((await g.see("m.gm_bot_pick.get_item_text(m.gm_bot_pick.selected)")).includes("already logged in"), "a bot of others: the window shows that it is in");
    await g.press("GM only");
    await g.press("Join");
    await until(() => inGame(g), "a bot of others: the GM joins it", 30);
    check(bots(F) === 1 && !(await g.see("m.bot.busy()")), "a bot of others: none was started");
    // One Gamemaster user only.
    await g.ask({ do: "m._leave_game('')" });
    F.users = F.users.filter((u) => u.name !== "Bot");
    await toWindow(w, "one Gamemaster user");
    await g.press("Launch bot and join");
    await until(() => g.see("'different users' in m.gm_status.text"), "one Gamemaster user: both says what is missing", 10);
  },
};

(async () => {
  await Promise.all(Object.keys(parts).filter((k) => !process.env.ONLY || process.env.ONLY === k).map((k) => parts[k]()));
  console.log(problems() ? `GM JOIN CHECK: ${problems()} problem(s)` : "GM JOIN CHECK: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.error("PROBLEM  " + e.stack); process.exit(1); });
