// Counts what the rules bot sends on a big map: 8 players walking about and 150 wandering creatures, and whether
// every player got the ways of all creatures that they can see. No real games: the players only send steps.
//   node tools/check_traffic.js [draw distance, 60] [map size, 400] [seconds, 30]
const path = require("path");
const { root, wait, check, until, Actor, relay, newWorld, files, server, startBot, problems } = require("./stand_in");
const [D, SIZE, SECS] = [60, 400, 30].map((d, i) => Number(process.argv[2 + i]) || d);
const h = SIZE / 2;
const map = { format: 1, rooms: [], spawn: [0, 0, 0], base: { t: "grass" }, sky: { k: "day" }, distance: { on: 1, d: D } };
for (const f of ["big.json", "worlds/w/foundry3d-scenes/big.json"]) files.set(f, Buffer.from(JSON.stringify(map)));
if (!process.env.LOG) console.warn = console.error = () => {};
let seed = 7;
const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  newWorld("other");
  const sync = game.scenes.get("sync"), ids = ["p1", "p2"];
  for (let i = 3; i <= 8; i++) {
    const u = Object.assign(Object.create(Object.getPrototypeOf(game.users.get("p1"))), game.users.get("p1"), { id: "p" + i, name: "Player" + i, flags: {} });
    game.users.push(u);
    ids.push(u.id);
  }
  for (const id of ids) game.users.get(id).character = await Actor.create({ name: "Hero " + id, type: "hero", ownership: { default: 0, [id]: 3 }, system: { hp: { value: 5, max: 5 } } });
  const kind = await Actor.create({ id: "A".repeat(16), name: "Rat", type: "monster", ownership: { default: 0 }, system: { hp: { value: 4, max: 4 } } });
  const rats = (await sync.createEmbeddedDocuments("Token", Array.from({ length: 150 }, () => ({ name: "Rat", actorId: kind.id, width: 1, x: 4950 + (rnd() - 0.5) * SIZE * 100, y: 4950 + (rnd() - 0.5) * SIZE * 100, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + kind.id, model: "skeleton-minion", scene: "big", rot: 0, behave: JSON.stringify({ move: "wander", radius: 12 }) } } })))).map((t) => t.id);
  require(path.join(root, "rules-bot/core.js")).install({});
  globalThis.foundry3dRolls = { job: (_how, f) => f(), now: null };
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const say = (from, d) => bot.message({ from, to: "bot", ...d }, from);
  for (const id of ["gm", ...ids]) { game.users.get(id).active = true; bot.user(id, true); say(id, { type: "join" }); }
  await until(async () => (await bot.run("sessions.size")) === 8, "8 players are in", 20);
  say("gm", { type: "scene-show", name: "big" });
  await until(() => bot.run('[...sessions.values()].every((s) => s.scene === "big")'), "on a big map", 10);
  say("gm", { type: "scene-view", name: "" });

  // The players walk about, five messages a second; whoever is asked for ways answers.
  const at = Object.fromEntries(ids.map((id) => [id, [(rnd() - 0.5) * SIZE * 0.8, (rnd() - 0.5) * SIZE * 0.8, rnd() * 6.28]]));
  const knows = {}; // user -> creature -> where the last way they were told of ends
  let shown = relay.length, on = false;
  const count = {}, bytes = {};
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { d } = relay[shown], to = d.to === "all" && !d.only && !d.not ? ["gm", ...ids] : relay[shown].to;
    if (d.type === "route-get") say(to[0], { type: "route", req: d.req, list: d.list.map((l) => {
      const p = bot.run(`behave.where(stateNow("big").beings.get("${l.id}"))`), a = rnd() * 6.28;
      return { id: l.id, start: [p.x, p.z, 0], points: [[p.x + Math.cos(a) * 8, p.z + Math.sin(a) * 8, 0]] };
    }) });
    const n = to.filter((u) => u !== "bot").length;
    if (on) { count[d.type] = (count[d.type] || 0) + n; bytes[d.type] = (bytes[d.type] || 0) + n * JSON.stringify(d).length; }
    if (d.type === "enemy-path") for (const u of to) (knows[u] ??= {})[d.id] = d.points.at(-1).join();
  } }, 10);
  setInterval(() => { for (const id of ids) {
    const p = at[id];
    if (Math.abs(p[0]) > h * 0.9 || Math.abs(p[1]) > h * 0.9) p[2] = Math.atan2(-p[1], -p[0]);
    const pts = [1, 2].map((k) => [p[0] + Math.cos(p[2]) * 0.4 * k, p[1] + Math.sin(p[2]) * 0.4 * k, 0]);
    [p[0], p[1]] = pts[1];
    say(id, { type: "move", scene: "big", x: p[0], z: p[1], y: 0, path: pts });
  } }, 200);
  await wait(5000);
  on = true;
  let seen = 0, missed = 0;
  for (let i = 0; i < SECS; i++) {
    await wait(1000);
    const ways = await bot.run('[...stateNow("big").beings.values()].filter((b) => behave.rest?.(b) ?? b.walk).map((b) => ({ id: b.id, at: behave.where(b), end: b.walk.path.at(-1).join() }))');
    for (const id of ids) for (const w of ways) if (Math.hypot(w.at.x - at[id][0], w.at.z - at[id][1]) < D) { seen++; missed += knows[id]?.[w.id] !== w.end; }
  }
  on = false;
  const sum = (o) => Object.values(o).reduce((a, b) => a + b, 0) / SECS;
  console.log(`draw distance ${D}, map ${SIZE} x ${SIZE}: ${sum(count).toFixed(0)} messages/s to 8 players and the GM, ${(sum(bytes) / 1024).toFixed(0)} KB/s`);
  for (const [k, n] of Object.entries(count).sort((a, b) => b[1] - a[1]).slice(0, 6)) console.log(`  ${k}: ${(n / SECS).toFixed(1)}/s, ${(bytes[k] / SECS / 1024).toFixed(1)} KB/s`);
  check(seen > 50 && missed <= seen * 0.01, `they know the way of every creature they can see: ${seen} looked at, ${missed} missed`);
  console.log(problems() ? `TRAFFIC: ${problems()} problem(s)` : "TRAFFIC: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
