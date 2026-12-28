// Checks that nobody can speak for somebody else: a user with a changed client poses as the GM and as
// the rules bot. The real bot in its browser and a real game over their real connections, around the
// small Foundry server of fake_foundry.js, which names the sender of each message as Foundry does;
// then once more with a server that doesn't. No real Foundry is ever touched:
//   node tools/check_sender.js     (LOG=1: what they say)
const { wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, startBot } = require("./fake_foundry");

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], doors: [], spawn: [3, 2, 0] });
let F, bot;
const games = [];
const end = () => { bot?.p.kill(); for (const g of games.splice(0)) g.quit(); };
process.on("exit", end);

// The user with the changed client: hears all their connection gets, says what they like.
async function cheat(user) {
  const sid = "cheat-" + user;
  F.sessions.set(sid, user);
  const ws = new WebSocket(F.url.replace("http", "ws") + "/socket.io/?EIO=4&transport=websocket", { headers: { Cookie: "session=" + sid } });
  const c = { heard: [], say: (...a) => ws.send("42" + JSON.stringify(["module.foundry3d", ...a])) };
  await new Promise((r) => { ws.onmessage = ({ data }) => { if (data[0] === "0") ws.send("40"); else if (data === "2") ws.send("3"); else if (data.startsWith("40")) r(); else if (data.startsWith('42["module')) c.heard.push(JSON.parse(data.slice(2))[1]); }; });
  return c;
}

async function world(set) {
  F = Object.assign(new FakeFoundry({ "worlds/w/foundry3d-scenes/hall.json": Buffer.from(hall) }), set);
  await F.start();
  bot = startBot(F);
  await until(() => bot.says("Waiting for players") || bot.ended !== undefined, "the rules bot is in", 60);
  await F.run(`(async () => { for (const [name, id] of [["Mike", "p1"], ["Ann", "p2"]]) {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [id]: 3 }, system: { hp: { value: 5, max: 5 } } }); await game.users.get(id).update({ character: a.id }); } })()`);
  const enter = async (id, name) => {
    const g = await startGame(id, null, false, F.url);
    games.push(g);
    // (Mike's was read before the bot's user was made a Gamemaster: his game has to find out by itself.)
    // Through the join page's user list, as in the game: it says who is a Gamemaster.
    await g.ask({ do: `m.link._on_join_data([{"users": [{"_id": "bot", "name": "Bot", "role": ${id === "p1" ? 1 : 4}}, {"_id": "gm", "name": "GM", "role": 4}, {"_id": "p1", "name": "Mike", "role": 1}, {"_id": "p2", "name": "Ann", "role": 1}]}])` });
    await g.ask({ do: `m.link.base_url = "${F.url}"; m.link._get_join(func(): m.link.login("${id}", "${name}", ""))` });
    return g;
  };
  const gm = await enter("gm", "GM"), mike = await enter("p1", "Mike");
  await until(() => gm.see("m.joined and m.is_dm and m.load_state == ''"), "the GM is in", 40);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 40);
  return { gm, mike, ann: await cheat("p2") };
}
const time = () => F.run("game.time.worldTime");
const says = (g, t) => g.see(`m.find_children('*', 'Label', true, false).any(func(l): return l.text == "${t}")`);

(async () => {
  let { gm, mike, ann } = await world({});
  ann.say({ to: "bot", from: "p2", type: "join" });
  await until(() => ann.heard.some((d) => d.type === "joined"), "the cheat joins as themselves", 20);
  // As the GM, in three ways.
  const t = await time();
  ann.say({ to: "bot", from: "gm", type: "clock-set", add: 3600 });
  ann.say({ to: "bot", from: "gm", type: "clock-set", add: 3600 }, "gm");
  ann.say({ to: "bot", from: "gm", type: "clock-set", add: 3600 }, { recipients: ["bot"] });
  await until(() => bot.says("Foundry user p2 sent a message in the name of gm"), "the log says who posed as the GM");
  await wait(800);
  check((await time()) === t, "and nothing came of it");
  // An upload in pieces: a piece in the GM's name doesn't get into the GM's file.
  const part = (index, text) => ({ to: "bot", from: "gm", type: "asset-chunk", kind: "sound", name: "a.ogg", uploadId: "u", index, total: 2, data: Buffer.from(text).toString("base64") });
  const up = (o) => gm.ask({ do: `m._send(JSON.parse_string('${JSON.stringify(o)}'))` });
  await up(part(0, "OggS-first-"));
  await wait(300);
  ann.say(part(1, "FORGED"));
  await wait(300);
  await up(part(1, "second"));
  await until(() => [...F.files].some(([k, b]) => k.endsWith("a.ogg") && String(b) === "OggS-first-second"), "the GM's upload stays the GM's");
  await gm.ask({ do: "m._send({'type': 'clock-set', 'add': 3600})" });
  await until(async () => (await time()) === t + 3600, "the GM's own messages count");
  // As the rules bot, to a player.
  ann.say({ to: "p1", type: "trigger-say", text: "I am the bot", scene: "hall" });
  ann.say({ to: "all", type: "trigger-say", text: "I am the bot", scene: "hall" }, "bot");
  await wait(800);
  check(!(await says(mike, "I am the bot")) && !(await says(gm, "I am the bot")), "a player can't pose as the rules bot");
  // What is for one person goes only there.
  ann.heard.length = 0;
  await mike.ask({ do: "m._send({'type': 'chat-say', 'text': 'psst', 'whom': 'gm'})" });
  await gm.ask({ do: "m._send({'type': 'dice-roll', 'formula': '1d6', 'show': 'gm'})" });
  await until(() => gm.see("str(m.roll_log.entries).contains('psst') and m.roll_log.entries.size() >= 2"), "the GM has the whisper and the roll");
  check(!ann.heard.some((d) => /psst|1d6/.test(JSON.stringify(d))), "a third one's connection never got them");
  check(!bot.says("hands every message to everyone") && !bot.says("doesn't say who sent"), "no notes in the log about this server");
  // Dropping and coming back.
  F.cut("p1");
  F.cut("bot");
  await until(() => bot.says("Back in Foundry"), "the bot is back after a drop", 45);
  await until(() => mike.see("m.rejoin.is_empty() and m.joined and not m.lost_panel.visible"), "the player too", 45);
  await mike.ask({ do: "m._send({'type': 'chat-say', 'text': 'here again', 'whom': ''})" });
  await until(() => gm.see("str(m.roll_log.entries).contains('here again')"), "and is heard", 20);
  // A user who isn't in the client's list yet: a plain player can't pose as the bot.
  F.users.push({ _id: "p3", name: "Bob", role: 1 });
  const bob = await cheat("p3");
  bob.say({ to: "p1", type: "trigger-say", text: "I am the new bot" });
  bob.say({ to: "all", type: "trigger-say", text: "I am the new bot" }, "bot");
  await wait(800);
  check(!(await mike.see("m.say_label.text.contains('I am the new bot')")) && !(await gm.see("m.say_label.text.contains('I am the new bot')")), "an unknown player can't pose as the rules bot");
  // A brand new Assistant user who isn't in the list yet: all their messages arrive, in order.
  F.users.push({ _id: "a2", name: "Helper", role: 3 });
  const helper = await cheat("a2");
  for (const text of ["first", "second", "third"]) helper.say({ to: "all", type: "trigger-say", text });
  await until(async () => (await says(mike, "first\\nsecond\\nthird")) && (await says(gm, "first\\nsecond\\nthird")), "a new Assistant's messages all arrive in order");
  end();
  await F.stop();

  // A server that names no senders and hands everything to everyone: all goes on, and the log says so.
  ({ gm, mike, ann } = await world({ names: false, keeps: false }));
  const t2 = await time();
  await gm.ask({ do: "m._send({'type': 'clock-set', 'add': 3600})" });
  await until(async () => (await time()) === t2 + 3600, "without senders the GM is still heard");
  check(bot.says("doesn't say who sent"), "and the log says that nobody is checked");
  await until(() => bot.says("hands every message to everyone"), "and that everybody gets everything");
  ann.say({ to: "p1", type: "trigger-say", text: "I am the bot", scene: "hall" });
  await until(() => says(mike, "I am the bot"), "(the forged message above would have been read)");
  console.log(problems() ? `${problems()} PROBLEMS` : "all fine");
  if (problems()) console.log(bot.log.slice(-2500));
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.error("PROBLEM  " + e.stack); process.exit(1); });
