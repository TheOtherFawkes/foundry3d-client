// Checks safer login (Build A: https first + http warning + section takeover; Build B: remember passwords + 0600).
//   node tools/check_safer_login.js     (SHOTS=<folder> under xvfb-run: screenshots of GM & player screens)
const { execFileSync } = require("child_process");
const fs = require("fs");
const http = require("http");
const https = require("https");
const net = require("net");
const os = require("os");
const path = require("path");
const { tmp, shots, wait, check, until, startGame, problems } = require("./stand_in");
const { FakeFoundry, botFolder } = require("./fake_foundry");
const { wsServer: WebSocketServer } = require(path.join(__dirname, "../rules-bot/node_modules/playwright-core/lib/utilsBundle"));

process.env.PLAYWRIGHT_BROWSERS_PATH ||= path.join(
  process.env.XDG_CACHE_HOME || (process.platform === "win32" ? process.env.LOCALAPPDATA : path.join(os.homedir(), ".cache")),
  "ms-playwright"
);

const stop = [];
process.on("exit", () => { for (const f of stop) try { f(); } catch {} });

function launchCfgPath(home) {
  return path.join(home, "godot", "app_userdata", "3D Foundry Client", "launch.cfg");
}

function readCfgText(home) {
  const p = launchCfgPath(home);
  return fs.existsSync(p) ? fs.readFileSync(p, "utf8") : "";
}

function cfgMode(home) {
  const p = launchCfgPath(home);
  return fs.existsSync(p) ? fs.statSync(p).mode & 0o777 : -1;
}

// A TCP listener that splits TLS (first byte 0x16) from plain HTTP and records the order of attempts.
function startSpyServer({ answerHttp = true, hangTls = false, tlsServer = null } = {}) {
  const seen = [];
  const server = net.createServer((sock) => {
    sock.once("data", (chunk) => {
      const isTls = chunk[0] === 0x16;
      seen.push(isTls ? "tls" : "http");
      if (isTls) {
        if (tlsServer) {
          tlsServer.emit("connection", sock);
          sock.unshift(chunk);
        } else if (hangTls) {
          // Hold the socket open so the client hits its timeout.
          sock.on("error", () => {});
        } else {
          sock.destroy();
        }
        return;
      }
      if (!answerHttp) {
        sock.destroy();
        return;
      }
      const req = String(chunk);
      if (req.startsWith("GET /join")) {
        sock.write(
          "HTTP/1.1 200 OK\r\n" +
          "Content-Type: text/html\r\n" +
          "Set-Cookie: session=spy1; Path=/\r\n" +
          "Connection: close\r\n" +
          "Content-Length: 2\r\n\r\nok"
        );
        sock.end();
      } else {
        sock.write("HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n");
        sock.end();
      }
    });
    sock.on("error", () => {});
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const port = server.address().port;
      stop.push(() => server.close());
      resolve({ server, port, seen, reset: () => { seen.length = 0; } });
    });
  });
}

// Makes a temporary self-signed cert for 127.0.0.1 (never committed).
function makeTestCert() {
  const dir = fs.mkdtempSync(path.join(tmp, "cert-"));
  const key = path.join(dir, "key.pem");
  const cert = path.join(dir, "cert.pem");
  execFileSync("openssl", [
    "req", "-x509", "-newkey", "rsa:2048", "-nodes",
    "-keyout", key, "-out", cert, "-days", "1",
    "-subj", "/CN=127.0.0.1",
    "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
  ], { stdio: "ignore" });
  return { key: fs.readFileSync(key), cert: fs.readFileSync(cert), certPath: cert };
}

function startHttpsFoundry(certOpts, { mode = "ok" } = {}) {
  const wss = new WebSocketServer({ noServer: true });
  const server = https.createServer({ key: certOpts.key, cert: certOpts.cert }, (req, res) => {
    if (req.url === "/join") {
      if (mode === "302") {
        res.writeHead(302, { Location: "/setup" }).end();
      } else if (mode === "nosession") {
        res.writeHead(200, { "Content-Type": "text/html" }).end("not foundry");
      } else if (mode === "500") {
        res.writeHead(500, { "Content-Type": "text/plain" }).end("boom");
      } else {
        res.writeHead(200, { "Content-Type": "text/html", "Set-Cookie": "session=tlssess; Path=/" }).end("ok");
      }
      return;
    }
    res.writeHead(404).end();
  });
  server.on("upgrade", (req, sock, head) => {
    wss.handleUpgrade(req, sock, head, (ws) => {
      ws.send('0{"sid":"x","upgrades":[],"pingInterval":25000,"pingTimeout":20000}');
      ws.on("message", (b) => {
        const t = String(b);
        if (t === "40") ws.send('40{"sid":"x"}');
        const ask = /^42(\d+)\["getJoinData"/.exec(t);
        if (ask) ws.send(`43${ask[1]}` + JSON.stringify([{ users: [{ _id: "gm", name: "GM", role: 4 }, { _id: "p1", name: "Mike", role: 1 }], activeUsers: [] }]));
      });
    });
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const port = server.address().port;
      stop.push(() => { server.close(); });
      resolve({ server, port });
    });
  });
}

function startDeadPort() {
  return new Promise((resolve) => {
    const s = net.createServer();
    s.listen(0, "127.0.0.1", () => {
      const port = s.address().port;
      s.close(() => resolve(port));
    });
  });
}

async function testBuildB() {
  const F = new FakeFoundry();
  await F.start();
  stop.push(() => F.stop());
  const g = await startGame("gm", null, false, F.url);
  stop.push(() => g.quit());
  await g.ask({ size: [1280, 720] });
  await g.ask({ do: `m.bot.bot_dir = ${JSON.stringify(botFolder())}` });

  const gmPw = "fake-gm-secret-11";
  const botPw = "fake-bot-secret-22";
  const botPw2 = "fake-bot-secret-33";

  // 1. Go to GM login screen, verify tick defaults on, old text gone, tooltip mentions plain text & path.
  await g.ask({ do: "m._show_only(m.start_panel)" });
  await g.press("Join as GM");
  await g.ask({ do: `m.url_edit.text = "${F.url}"` });
  await g.press("Connect");
  await until(() => g.see("m.gm_panel.visible"), "B: GM login screen opens", 10);

  check((await g.see("m.gm_remember.button_pressed")) === true, "B: remember tick is on by default");
  check((await g.see("m.gm_status.text")) === "", "B: old 'Passwords are remembered' status text is gone");
  check(!(await g.see("m.gm_go.tooltip_text")).includes("remembered"), "B: old tooltip text on Join button is gone");
  const tip = await g.see("m.gm_remember.tooltip_text");
  check(tip.toLowerCase().includes("plain text") && tip.includes("launch.cfg"), "B: checkbox tooltip says plain text file and where");

  // 2. Tick ON: passwords saved and file permissions 0600 on Linux.
  await g.ask({ do: `m.gm_password.text = "${gmPw}"; m.gm_bot_password.text = "${botPw}"` });
  await g.press("Launch bot and join");
  await until(() => g.see("m.joined and m.is_dm and m.rejoin.is_empty()"), "B: joined with tick on", 60);
  const cfgOn = readCfgText(g.home);
  check(cfgOn.includes(gmPw) && cfgOn.includes(botPw), "B: tick on saves both passwords");
  check(cfgOn.includes("remember_passwords=true"), "B: tick on saves remember_passwords=true");
  if (process.platform !== "win32") {
    check(cfgMode(g.home) === 0o600, `B: launch.cfg mode is 0600 (got ${cfgMode(g.home).toString(8)})`);
  }

  // 3. Leave, reconnect, untick remember, type new bot password, press Launch bot and join.
  await g.ask({ do: "m._leave_game('')" });
  await g.ask({ do: "m._show_only(m.start_panel)" });
  await g.press("Join as GM");
  await g.ask({ do: `m.url_edit.text = "${F.url}"` });
  await g.press("Connect");
  await until(() => g.see("m.gm_panel.visible"), "B: GM login screen reopens", 10);
  check((await g.see("m.gm_remember.button_pressed")) === true, "B: tick remembered as on");
  await g.ask({ do: `m.gm_remember.button_pressed = false; m.gm_bot_password.text = "${botPw2}"; m.gm_password.text = "${gmPw}"` });
  await g.press("GM only");
  await g.press("Join");
  await until(() => g.see("m.joined and m.is_dm"), "B: joined GM only with tick off", 20);
  const cfgOff = readCfgText(g.home);
  check(!cfgOff.includes("bot_password") && !cfgOff.includes("gm_password"), "B: tick off removes old password keys");
  check(!cfgOff.includes(gmPw) && !cfgOff.includes(botPw) && !cfgOff.includes(botPw2), "B: tick off keeps no password values in launch.cfg");
  check(cfgOff.includes('bot_user="Bot"') && cfgOff.includes('gm_user="GM"'), "B: tick off still remembers user names");
  check(cfgOff.includes("remember_passwords=false"), "B: tick off saves remember_passwords=false");
  if (process.platform !== "win32") {
    check(cfgMode(g.home) === 0o600, `B: launch.cfg mode stays 0600 (got ${cfgMode(g.home).toString(8)})`);
  }

  // 4. Leave, reconnect: tick is remembered as off, fields are empty. Type a bot password in Bot only,
  //    then verify _launch_bot_later gets it from memory even though launch.cfg has no password.
  await g.ask({ do: "m._leave_game('')" });
  await g.ask({ do: "m._show_only(m.start_panel)" });
  await g.press("Join as GM");
  await g.ask({ do: `m.url_edit.text = "${F.url}"` });
  await g.press("Connect");
  await until(() => g.see("m.gm_panel.visible"), "B: GM login screen opens again", 10);
  check((await g.see("m.gm_remember.button_pressed")) === false, "B: tick remembered as off per server");
  check((await g.see("m.gm_bot_password.text")) === "" && (await g.see("m.gm_password.text")) === "", "B: password fields start empty when tick off");

  await g.ask({ do: `m.bot.stop(); m.gm_bot_password.text = "${botPw2}"` });
  await until(() => F.active().includes("bot") === false, "B: old bot left Foundry", 10);
  await g.press("Bot only");
  await g.press("Launch bot");
  await until(() => g.see("m.bot.is_in()"), "B: bot launched with tick off", 60);
  const cfgAfterBot = readCfgText(g.home);
  check(!cfgAfterBot.includes(botPw2) && !cfgAfterBot.includes("bot_password"), "B: bot password still not in launch.cfg");
  // Stop the bot and run _launch_bot_later(): it should launch with the in-memory botPw2.
  await g.ask({ do: "m.bot.stop(); m._launch_bot_later()" });
  const gotPw = await g.see("m.bot._login[2] if m.bot._login.size() > 2 else ''");
  check(gotPw === botPw2, `B: _launch_bot_later still gets the bot password from memory (got=${JSON.stringify(gotPw)})`);

  // Verify gm_http_warn / user_http_warn visibility on local vs remote http URLs.
  await g.ask({ do: `m.join_role = "gm"; m.link.base_url = "http://127.0.0.1:30000"; m._show_gm_login([{"id":"gm","name":"GM","gm":true,"active":false},{"id":"bot","name":"Bot","gm":true,"active":false}])` });
  check((await g.see("m.gm_http_warn.visible")) === false, "A: gm_http_warn hidden for localhost/127.0.0.1");
  await g.ask({ do: `m.link.base_url = "http://example.invalid:30000"; m._show_gm_login([{"id":"gm","name":"GM","gm":true,"active":false},{"id":"bot","name":"Bot","gm":true,"active":false}])` });
  check((await g.see("m.gm_http_warn.visible")) === true, "A: gm_http_warn shown for remote http");
  await g.ask({ do: `m.link.base_url = "https://example.invalid:30000"; m._show_gm_login([{"id":"gm","name":"GM","gm":true,"active":false},{"id":"bot","name":"Bot","gm":true,"active":false}])` });
  check((await g.see("m.gm_http_warn.visible")) === false, "A: gm_http_warn hidden for https");
  await g.ask({ do: `m.join_role = "player"; m.link.base_url = "http://127.0.0.1:30000"; m._on_users_received([{"id":"p1","name":"Mike","gm":false,"active":false}])` });
  check((await g.see("m.user_http_warn.visible")) === false, "A: user_http_warn hidden for localhost/127.0.0.1");
  await g.ask({ do: `m.join_role = "player"; m.link.base_url = "http://example.invalid:30000"; m._on_users_received([{"id":"p1","name":"Mike","gm":false,"active":false}])` });
  check((await g.see("m.user_http_warn.visible")) === true, "A: user_http_warn shown for remote http");

  // 5. Screenshot of GM screen with tick + unencrypted http warning (visual check only; fake host).
  if (shots) {
    await g.ask({ do: `m.join_role = "gm"; m.link.base_url = "http://example.invalid:30000"; m._show_gm_login([{"id":"gm","name":"GM","gm":true,"active":false},{"id":"bot","name":"Bot","gm":true,"active":false}]); m.gm_remember.button_pressed = false; m.gm_bot_password.text = "${botPw2}"` });
    await wait(200);
    await g.shot("gm_login_warn_and_tick");
    await g.ask({ do: `m.join_role = "player"; m.link.base_url = "http://example.invalid:30000"; m._on_users_received([{"id":"p1","name":"Mike","gm":false,"active":false},{"id":"p2","name":"Ann","gm":false,"active":false}])` });
    await wait(200);
    await g.shot("player_login_warn");
  }
}

async function testBuildA() {
  const g = await startGame("p1", null, false, "http://127.0.0.1:9");
  stop.push(() => g.quit());
  await g.ask({ size: [1280, 720] });

  // Unit checks for is_remote_http
  const cases = [
    ["http://localhost:30000", false],
    ["http://LOCALHOST:30000/join", false],
    ["http://127.0.0.1:30000", false],
    ["http://[::1]:30000", false],
    ["https://example.com:30000", false],
    ["https://127.0.0.1:30000", false],
    ["http://example.com:30000", true],
    ["http://192.168.1.25:30000", true],
    ["http://[2001:db8::1]:30000", true],
    ["http://localhost.example.com", true],
    ["http://localhost@example.com", true],
  ];
  for (const [u, exp] of cases) {
    const got = await g.see(`m.FoundryLink.is_remote_http(${JSON.stringify(u)})`);
    check(got === exp, `A: is_remote_http(${u}) === ${exp}`);
  }

  // Only http answering (no scheme typed): tries https first, then http succeeds and base_url is http://...
  const spy = await startSpyServer({ answerHttp: true });
  await g.ask({ do: "var _a = []; m.link.failed.connect(func(msg): m.set_meta('a_fails', m.get_meta('a_fails', 0) + 1)); m.link.base_url = ''" });
  await g.ask({ do: `m.set_meta('a_fails', 0); m.link.fetch_users("127.0.0.1:${spy.port}")` });
  await until(() => g.see(`m.link.base_url == "http://127.0.0.1:${spy.port}" and m.link.session == "spy1"`), "A: no scheme falls back to http and gets session", 10);
  check(spy.seen[0] === "tls" && spy.seen[1] === "http", `A: tried tls before http (${spy.seen.join(",")})`);
  check((await g.see("m.get_meta('a_fails', 0)")) === 0, "A: no error emitted when fallback succeeds");

  // Explicit http:// NEVER tries https (spy sees http for /join and then http for WebSocket upgrade)
  spy.reset();
  await g.ask({ do: `m.set_meta('a_fails', 0); m.link.fetch_users("http://127.0.0.1:${spy.port}")` });
  await until(() => g.see(`m.link.session == "spy1"`), "A: explicit http connects", 10);
  check(!spy.seen.includes("tls") && spy.seen[0] === "http", `A: explicit http never tries tls (${spy.seen.join(",")})`);

  // Hanging TLS times out around 6s and falls back to http
  const hang = await startSpyServer({ answerHttp: true, hangTls: true });
  const t0 = Date.now();
  await g.ask({ do: `m.set_meta('a_fails', 0); m.link.fetch_users("127.0.0.1:${hang.port}")` });
  await until(() => g.see(`m.link.base_url == "http://127.0.0.1:${hang.port}" and m.link.session == "spy1"`), "A: hanging tls falls back to http", 15);
  const elapsed = (Date.now() - t0) / 1000;
  check(elapsed >= 5.0 && elapsed <= 12.0 && hang.seen[0] === "tls" && hang.seen[1] === "http", `A: first tls try timed out in ~6s (${elapsed.toFixed(1)}s, ${hang.seen.join(",")})`);

  // Nothing answering (no scheme typed): failed emitted ONCE
  const deadPort = await startDeadPort();
  await g.ask({ do: `m.set_meta('a_fails', 0); m.link.fetch_users("127.0.0.1:${deadPort}")` });
  await until(() => g.see("m.get_meta('a_fails', 0) >= 1"), "A: nothing answering emits failed", 15);
  await wait(1500);
  check((await g.see("m.get_meta('a_fails', 0)")) === 1, "A: nothing answering emits failed exactly once");

  // Empty field stays http://localhost:30000
  await g.ask({ do: `m.link.fetch_users(""); m.link.close()` });
  check((await g.see("m.link.base_url")) === "http://localhost:30000", "A: empty field stays http://localhost:30000");

  // URL field keeps what was typed (no scheme)
  await g.ask({ do: `m.url_edit.text = "127.0.0.1:${spy.port}"; m._on_connect_pressed(); m.link.close()` });
  check((await g.see("m.url_edit.text")) === `127.0.0.1:${spy.port}`, "A: url_edit keeps typed address without scheme");
  check(readCfgText(g.home).includes(`url="127.0.0.1:${spy.port}"`), "A: launch.cfg saves typed address without scheme");

  // HTTP section taken over when now https://
  await g.ask({ do: `m.launch.set_value("server http://127.0.0.1:44444", "bot_user", "OldBot"); m.launch.set_value("server http://127.0.0.1:44444", "bot_password", "old-b-pw"); m.launch.set_value("server http://127.0.0.1:44444", "gm_user", "OldGM"); m.launch.set_value("server http://127.0.0.1:44444", "gm_password", "old-g-pw"); m.launch.set_value("server http://127.0.0.1:44444", "player", "OldPlayer"); m.launch.set_value("server http://127.0.0.1:44444", "remember_passwords", false); m.link.base_url = "https://127.0.0.1:44444"` });
  const sec = await g.see("str(m._launch_section())");
  check(sec === "server https://127.0.0.1:44444", "A: _launch_section returns https section");
  check((await g.see(`m.launch.get_value("${sec}", "bot_user", "")`)) === "OldBot", "A: took over bot_user from http section");
  check((await g.see(`m.launch.get_value("${sec}", "bot_password", "")`)) === "old-b-pw", "A: took over bot_password from http section");
  check((await g.see(`m.launch.get_value("${sec}", "gm_user", "")`)) === "OldGM", "A: took over gm_user from http section");
  check((await g.see(`m.launch.get_value("${sec}", "gm_password", "")`)) === "old-g-pw", "A: took over gm_password from http section");
  check((await g.see(`m.launch.get_value("${sec}", "player", "")`)) === "OldPlayer", "A: took over player from http section");
  check((await g.see(`m.launch.get_value("${sec}", "remember_passwords", true)`)) === false, "A: took over remember_passwords from http section");
  // Existing https section is NOT overwritten by http section
  await g.ask({ do: `m.launch.set_value("server https://127.0.0.1:44444", "gm_user", "NewGM"); m.launch.set_value("server http://127.0.0.1:44444", "gm_user", "StaleGM")` });
  await g.see("str(m._launch_section())");
  check((await g.see(`m.launch.get_value("${sec}", "gm_user", "")`)) === "NewGM", "A: existing https section is not overwritten by http section");

  // HTTPS with runtime self-signed cert (check whether Godot accepts or refuses it)
  const cert = makeTestCert();
  const tlsOk = await startHttpsFoundry(cert, { mode: "ok" });
  await g.ask({ do: `m.set_meta('a_fails', 0); m.set_meta('a_users', 0); m.link.users_received.connect(func(_u): m.set_meta('a_users', m.get_meta('a_users', 0) + 1)); m.link.fetch_users("https://127.0.0.1:${tlsOk.port}")` });
  await wait(2000);
  const selfSignedAccepted = (await g.see("m.get_meta('a_users', 0)")) > 0;
  console.log("INFO     Godot self-signed TLS accepted:", selfSignedAccepted);
  if (selfSignedAccepted) {
    // Also test no-scheme -> https succeeds directly and keeps base_url as https://
    await g.ask({ do: `m.set_meta('a_users', 0); m.link.fetch_users("127.0.0.1:${tlsOk.port}")` });
    await until(() => g.see(`m.get_meta('a_users', 0) > 0 and m.link.base_url == "https://127.0.0.1:${tlsOk.port}"`), "A: no scheme succeeds over https", 10);
    // And 302 over https reports no world running (no fallback)
    const tls302 = await startHttpsFoundry(cert, { mode: "302" });
    await g.ask({ do: `m.set_meta('a_fails', 0); m.set_meta('a_last_err', ''); m.link.failed.connect(func(msg): m.set_meta('a_last_err', msg)); m.link.fetch_users("127.0.0.1:${tls302.port}")` });
    await until(() => g.see("m.get_meta('a_fails', 0) >= 1"), "A: 302 over https fails", 10);
    check((await g.see("m.get_meta('a_last_err', '')")).includes("No game world"), "A: 302 over https says no game world");
    check((await g.see("m.link.base_url")) === `https://127.0.0.1:${tls302.port}`, "A: 302 over https does not fall back to http");
  }
}

(async () => {
  await testBuildA();
  await testBuildB();
  console.log(problems() ? `SAFER LOGIN CHECK: ${problems()} problem(s)` : "SAFER LOGIN CHECK: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.error("PROBLEM  " + e.stack); process.exit(1); });
