// Checks walking and running: half as fast without Shift, and what other keys do while Shift is held to run.
// A real player's game with the whole rules bot around a small stand-in for Foundry:
//   node tools/check_walk.js        (LOG=1: what they say)
const { wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const hall = { format: 1, rooms: [{ p: [[-60, -60], [60, -60], [60, 60], [-60, 60]], h: 2.5 }], spawn: [0, 50, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(hall)));
if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  newWorld("morkborg");
  const gret = await Actor.create({ name: "Gret", type: "character", ownership: { default: 0, p1: 3 }, system: { hp: { value: 9, max: 9 } } });
  await game.users.get("p1").update({ character: gret.id });
  const bot = startBot();
  await wait(1500);
  game.users.get("p1").active = true;
  const mike = await startGame("p1", bot);
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) if (relay[shown].to.includes("p1")) mike.message(relay[shown].d); }, 10);
  await mike.ask({ join: 1 });
  await until(() => mike.see("m.joined and m.load_state == ''"), "the player is in", 40);
  const hold = (...keys) => mike.ask({ do: keys.map((k) => `Input.action_press("${k}")`).join("; ") });
  const letGo = () => mike.ask({ do: ["move_forward", "strafe_left", "run"].map((k) => `Input.action_release("${k}")`).join("; ") });
  // Squares a second while these keys are held, by the game's own clock.
  const speed = async (...keys) => {
    const at = () => mike.see("[m.token.position.x, m.token.position.z, Time.get_ticks_msec()]");
    await hold(...keys);
    await wait(300);
    const a = await at();
    await wait(2000);
    const b = await at();
    await letGo();
    return (Math.hypot(b[0] - a[0], b[1] - a[1]) / (b[2] - a[2])) * 1000;
  };
  const near = (v, to) => Math.abs(v - to) < 0.25;
  let v = await speed("move_forward");
  check(near(v, 2), "walking: " + v.toFixed(2));
  v = await speed("move_forward", "run");
  check(near(v, 4), "running with Shift, as fast as before: " + v.toFixed(2));
  v = await speed("move_forward", "strafe_left", "run");
  check(near(v, 4), "... not faster at an angle: " + v.toFixed(2));

  // ---------- Shift with other keys ----------
  // what the game asked of the bot after this key with Shift
  const sent = async (key, type) => { mike.sent.length = 0; await mike.ask({ key, shift: true }); await wait(200); return mike.sent.filter((d) => d.type === type); };
  await hold("run");
  check(!(await mike.see("m.running()")), "standing still, Shift isn't running");
  const measures = async () => { await mike.ask({ key: "U", shift: true }); return mike.see("m.pointer.on()"); };
  check(!(await measures()), "Shift + U standing isn't U");
  await hold("move_forward");
  check(await measures(), "while running it is: measuring");
  await mike.ask({ key: "C", shift: true });
  check(await mike.see("m.sheet.is_open()"), "C opens the character window while running");
  await letGo();
  await mike.ask({ do: "m.sheet.close()" });
  await mike.ask({ do: "m.turn_active = true; m.my_turn = true; m.turn_allowance = 50.0" });
  await hold("move_forward", "run");
  check((await sent("Backspace", "turn-reset")).length === 1, "Shift + Backspace resets the turn, running or not");
  await letGo();
  mike.quit();
  console.log(problems() ? `WALK: ${problems()} problem(s)` : "WALK: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
