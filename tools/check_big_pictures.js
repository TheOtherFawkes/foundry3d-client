// Checks the picture rule against the Foundry flag and message stand-in.
const check = (ok, text) => console.log((ok ? "ok       " : "PROBLEM  ") + text);
let bad = 0;
const verify = (ok, text) => { if (!ok) bad++; check(ok, text); };
const http = require("http");
const { spawn } = require("child_process");
const fs = require("fs");
const path = require("path");
const BigPictures = require("../rules-bot/big_pictures.js");
const sent = [];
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
const allowedRule = (path) => sent.findLast((m) => m.type === "pictures-rule" && m.allowed.includes(path));

async function checkClientCache() {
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
  verify(code === 0 && result.includes('"ok":true'), "the client downloads a small picture and stops an unknown-size large one without a cache error");
}

(async () => {
  let pictures = BigPictures(d);
  await pictures.load();
  pictures.remember("small.png");
  pictures.remember("large.png");
  pictures.remember("refused.png");
  await pictures.report("p1", "small.png", 2 * 1024 * 1024);
  verify(prompts().length === 0, "a picture under the limit needs no GM question");
  pictures.remember("unknown-size.png");
  await pictures.report("p1", "unknown-size.png", 0);
  verify(prompts().length === 1 && prompts()[0].text.includes("an unknown size"), "an unknown server size still asks the GM");
  await pictures.answer(prompts()[0].id, "no");
  sent.length = 0;

  await pictures.report("p1", "large.png", 34 * 1024 * 1024);
  await pictures.report("p2", "large.png", 34 * 1024 * 1024);
  verify(prompts().length === 1, "two games create one question for the same picture");
  const yes = prompts()[0];
  verify(yes.text.includes("Mike's picture is 34 MB") && yes.choices.map((x) => x.label).join("/") === "Show it/Don't show it", "the GM sees the size and two choices");
  await pictures.answer(yes.id, "yes");
  verify(!!allowedRule("large.png"), "yes allows the picture for everyone");
  sent.length = 0;

  gms = [];
  await pictures.report("p2", "refused.png", 34 * 1024 * 1024);
  verify(prompts().length === 0, "with no GM, the question waits");
  gms = ["gm"];
  pictures.here("gm");
  verify(prompts().length === 1, "a GM who comes later gets the waiting question");
  const no = prompts()[0];
  await pictures.answer(no.id, "no");
  verify(sent.some((m) => m.type === "picture-refused" && m.to === "p2"), "no tells the player whose picture it was");
  verify(!sent.some((m) => m.type === "picture-refused" && m.to === "p1"), "no doesn't tell the other player");
  sent.length = 0;

  pictures = BigPictures(d);
  await pictures.load();
  pictures.remember("large.png");
  pictures.remember("refused.png");
  const before = prompts().length;
  await pictures.report("p1", "large.png", 34 * 1024 * 1024);
  verify(prompts().length === before, "the yes is remembered after restart");
  await pictures.report("p1", "unused.png", 44 * 1024 * 1024);
  verify(prompts().length === before, "a path nobody uses creates no question");
  await pictures.gm("gm", { pictureLimit: 40 });
  verify(!!allowedRule("refused.png"), "raising the limit allows pictures that now fit");
  verify(prompts().length === before, "raising the limit asks no new question");

  sessions.set("p2", { name: "Annika", art: "again.png" });
  pictures.remember("again.png");
  await pictures.report("p2", "again.png", 50 * 1024 * 1024);
  await pictures.answer(prompts().at(-1).id, "no");
  await pictures.gm("gm", { resetPictures: true });
  verify(sent.findLast((m) => m.type === "pictures-rule")?.retry.includes("again.png"), "forgetting refusals lets those pictures ask again");

  await checkClientCache();

  console.log("check_big_pictures done");
  if (bad) process.exitCode = 1;
})().catch((e) => { console.error(e); process.exitCode = 1; });
