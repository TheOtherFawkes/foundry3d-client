// Checks picture questions with a Foundry flag stand-in and the Godot cache.
const BigPictures = require("../rules-bot/big_pictures.js");
const { wait, until, Actor, Doc, newId, relay, newWorld, files, server, startBot, startGame } = require("./stand_in");
const sent = [];
let bad = 0;
const check = (ok, text) => { if (!ok) bad++; console.log((ok ? "ok       " : "PROBLEM  ") + text); };
const flags = {};
globalThis.game = { user: {
  getFlag: (scope, key) => flags[scope + "." + key],
  async setFlag(scope, key, value) { flags[scope + "." + key] = value; },
} };
let gms = ["gm"];
const sessions = new Map([["p1", { name: "Gret", art: "large.png" }], ["p2", { name: "Annika", art: "refused.png" }]]);
const d = {
  foundry: async (fn, arg) => fn(arg),
  send: (msg) => sent.push(msg),
  gms: () => gms,
  sessions: () => sessions,
  who: (id) => id === "p1" ? "Mike" : "Ann",
};
const prompts = () => sent.filter((m) => m.type === "prompt" && m.title === "A large picture?");
const rules = () => sent.filter((m) => m.type === "pictures-rule");
const lastRule = () => rules().at(-1);

async function checkClientCache() {
  const http = require("http");
  const { spawn } = require("child_process");
  const fs = require("fs");
  const path = require("path");
  const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jZ1sAAAAASUVORK5CYII=", "base64");
  const huge = Buffer.concat([png, Buffer.alloc(11 * 1024 * 1024 - png.length)]);
  const web = http.createServer((req, res) => {
    if (req.url === "/small.png") return res.end(png);
    if (req.url !== "/large.png") return res.writeHead(404).end();
    res.writeHead(200, { "Content-Type": "image/png", "Transfer-Encoding": "chunked" });
    let at = 0;
    const timer = setInterval(() => {
      const end = Math.min(huge.length, at + 256 * 1024);
      res.write(huge.subarray(at, end));
      at = end;
      if (at >= huge.length) { clearInterval(timer); res.end(); }
    }, 2);
  });
  await new Promise((resolve) => web.listen(0, "127.0.0.1", resolve));
  const root = path.join(__dirname, "..");
  const binDir = path.join(root, "Godot");
  const godot = process.env.GODOT || path.join(binDir, fs.readdirSync(binDir).find((f) => /^Godot_v.*linux\.x86_64$/.test(f)));
  const run = spawn(godot, ["--headless", "--audio-driver", "Dummy", "--path", path.join(root, "client"), "res://tests/big_picture_cache_check.tscn", "--", "--url=http://127.0.0.1:" + web.address().port]);
  let output = "";
  run.stdout.on("data", (b) => { output += b; });
  run.stderr.on("data", (b) => { output += b; });
  const code = await new Promise((resolve) => run.on("close", resolve));
  web.close();
  const result = output.split("\n").find((line) => line.startsWith("BIG_PICTURE_CACHE ")) || "";
  check(code === 0 && result.includes('"ok":true'), "the client downloads a small picture and stops an unknown-size large one without a cache error");
}

async function checkLiveGames() {
  if (!server.listening) await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  newWorld("morkborg");
  const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jZ1sAAAAASUVORK5CYII=", "base64");
  const large = (tail) => Buffer.concat([png, Buffer.alloc(11 * 1024 * 1024 - png.length, tail)]);
  const yesPath = "foundry3d-pictures/p1/large.png";
  const noPath = "foundry3d-pictures/p1/refused.png";
  const previewPath = "foundry3d-pictures/p1/preview.png";
  files.set(yesPath, large(0x41));
  files.set(noPath, large(0x42));
  files.set(previewPath, large(0x43));
  const actor = await Actor.create({ name: "Gret", type: "character", img: yesPath,
    flags: { foundry3d: { look: JSON.stringify({ flat: 1 }) } }, ownership: { default: 0, p1: 3 },
    system: { hp: { value: 5, max: 5 } } });
  await game.users.get("p1").update({ character: actor.id });
  const creature = await Actor.create({ name: "Ogre", type: "creature", img: yesPath,
    system: { hp: { value: 5, max: 5 } } });
  await game.scenes[0].createEmbeddedDocuments("Token", [{ name: "Ogre", actorId: creature.id, width: 1, x: 5100, y: 5000,
    flags: { foundry3d: { enemy: true, type: "actor:" + creature.id, model: "skeleton-minion", scene: "hall", rot: 0,
      look: JSON.stringify({ flat: 1, pic: yesPath }) } } }]);
  const games = {}, problems = [];
  let shown = 0;
  const pump = setInterval(() => {
    for (; shown < relay.length; shown++) {
      const { to, d: msg } = relay[shown];
      if (msg.type === "error") problems.push(msg.message);
      for (const id of to) games[id]?.message(msg);
    }
  }, 10);
  let bot = startBot();
  await wait(1800);
  const enter = async (id) => {
    game.users.get(id).active = true;
    const g = games[id] ??= await startGame(id, bot);
    g.bot = bot;
    await g.ask({ size: [1280, 720] });
    await g.ask({ join: 1 });
    return g;
  };
  const gm = await enter("gm");
  await until(() => gm.see("m.joined and not m.making and m.load_state == ''"), "the GM's game joins");
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM opens the hall");
  const player = await enter("p1");
  await until(() => player.see("m.joined and not m.making and m.load_state == ''"), "the player's game joins");
  const flatCount = (g) => g.see("m.get_tree().get_nodes_in_group('avatars').filter(func(a): return a.model != null and a.model.has_method('_face')).size()");
  await until(async () => await player.see("m.token != null and m.enemies.size() == 1") && await gm.see("m.others.size() == 1 and m.enemies.size() == 1"), "both games build the character and creature stand-ins", 60);
  await until(() => gm.see("m.roll_prompt.panel.is_visible_in_tree()"), "the GM sees one size question");
  check(await player.see("not FileAccess.file_exists(m.assets.local_path('files/" + yesPath + "'))") && await gm.see("not FileAccess.file_exists(m.assets.local_path('files/" + yesPath + "'))"), "both games keep the 3D stand-in before permission");
  check((await flatCount(player)) === 0 && (await flatCount(gm)) === 0, "neither game shows the large picture before permission");
  const questions = await gm.see("m.roll_prompt.panel.is_visible_in_tree()");
  check(questions, "the GM has the one question for the character and creature picture");
  await gm.press("Show it");
  await until(async () => await player.see("m.assets._big_allowed.has('" + yesPath + "')") && await gm.see("m.assets._big_allowed.has('" + yesPath + "')"), "both games receive the GM's allowed rule");
  await until(async () => (await flatCount(player)) >= 2 && (await flatCount(gm)) >= 2, "yes shows the picture on both games", 60);
  await until(async () => await player.see("FileAccess.file_exists(m.assets.local_path('files/" + yesPath + "'))") && await gm.see("FileAccess.file_exists(m.assets.local_path('files/" + yesPath + "'))"), "yes downloads the picture in both games", 60);

  await player.see(`m._send(${JSON.stringify({ type: "look-set", look: { flat: 1, pic: noPath } })})`);
  await until(() => gm.see("m.roll_prompt.panel.is_visible_in_tree()"), "the GM is asked about the second picture");
  await gm.press("Don't show it");
  await until(() => player.see("m.roll_label.text == \"The GM didn't allow this picture.\""), "the player sees the refusal line");
  check(!(await player.see("FileAccess.file_exists(m.assets.local_path('files/" + noPath + "'))")), "no leaves the character as a 3D stand-in");

  player.see(`m._send(${JSON.stringify({ type: "picture-big", path: previewPath, bytes: 11 * 1024 * 1024 })})`);
  await player.see(`m._send(${JSON.stringify({ type: "look-set", look: { flat: 1, pic: previewPath } })})`);
  await until(() => gm.see("m.roll_prompt.panel.is_visible_in_tree()"), "a preview picture is asked about after save");
  check(!problems.some((e) => /picture|permission/i.test(e)), "the picture flow has no bot errors");

  for (const g of Object.values(games)) g.quit();
  clearInterval(pump);
  clearInterval(bot.timer);
  if (server.listening) await new Promise((resolve) => server.close(resolve));
}

(async () => {
  let pictures = BigPictures(d);
  await pictures.load();
  pictures.remember("small.png", "p1");
  pictures.remember("large.png", "p1");
  pictures.remember("refused.png", "p2");
  await pictures.report("p1", "small.png", 2 * 1024 * 1024);
  check(prompts().length === 0 && lastRule().retry[0] === "small.png" && lastRule().allowed.length === 0, "a stale low-size report only retries on that game and never allows the picture");
  await pictures.report("p1", "large.png", 1);
  check(prompts().length === 0 && !lastRule().allowed.includes("large.png"), "a false one-byte report cannot allow a large picture");
  await pictures.report("p1", "large.png", 34 * 1024 * 1024);
  await pictures.report("p2", "large.png", 34 * 1024 * 1024);
  check(prompts().length === 1, "two games create one question for the same picture");
  const yes = prompts()[0];
  check(yes.text.includes("Mike's picture is 34 MB") && yes.choices.map((x) => x.label).join("/") === "Show it/Don't show it", "the GM sees the size and two choices");
  await pictures.answer(yes.id, "yes");
  check(lastRule().allowed.includes("large.png"), "yes allows the picture for everyone");

  gms = [];
  const beforeWaiting = prompts().length;
  await pictures.report("p2", "refused.png", 34 * 1024 * 1024);
  check(prompts().length === beforeWaiting, "with no GM, the question waits without losing it");
  gms = ["gm"];
  pictures.here("gm");
  check(prompts().length === beforeWaiting + 1, "a GM who comes later gets the waiting question");
  const no = prompts().at(-1);
  await pictures.answer(no.id, "no");
  check(sent.some((m) => m.type === "picture-refused" && m.to === "p2"), "no tells the player whose picture it was");
  check(!sent.some((m) => m.type === "picture-refused" && m.to === "p1"), "no doesn't tell the other player");
  await pictures.report("p1", "refused.png", 1);
  check(lastRule().allowed.includes("large.png") && !lastRule().allowed.includes("refused.png"), "a later low-size report keeps a refusal in force");

  pictures.remember("editor-choice.png");
  const pendingCount = prompts().length;
  await pictures.report("p1", "not-sent-yet.png", 34 * 1024 * 1024);
  check(prompts().length === pendingCount, "a preview report waits until the bot sends that picture in a look");
  pictures.remember("not-sent-yet.png", "p1");
  check(prompts().length === pendingCount + 1, "a preview picture is asked about after it is saved and sent");

  await pictures.gm("gm", { pictureLimit: 5 });
  check(sent.some((m) => m.type === "prompt-done") && lastRule().retry.includes("not-sent-yet.png"), "changing the limit closes questions and retries reported pictures on each game");
  const before = prompts().length;
  pictures = BigPictures(d);
  await pictures.load();
  pictures.remember("large.png", "p1");
  pictures.remember("refused.png", "p2");
  await pictures.report("p1", "large.png", 34 * 1024 * 1024);
  await pictures.report("p1", "refused.png", 34 * 1024 * 1024);
  check(prompts().length === before, "the yes is remembered after restart");
  check(!flags["foundry3d.bigPictureSizes"], "the bot doesn't persist player-reported sizes");
  await pictures.gm("gm", { resetPictures: true });
  check(lastRule().retry.includes("refused.png"), "forgetting refusals lets those pictures ask again");
  await checkClientCache();
  await checkLiveGames();
  console.log("check_big_pictures done");
  if (bad) process.exitCode = 1;
})().catch((e) => { console.error(e); process.exitCode = 1; });
