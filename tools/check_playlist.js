// Checks that the game itself plays the music: Foundry never does, the next track follows without a gap and
// without the rules bot, the same soundtrack goes on when the scene changes, and what every volume does,
// with a GM who has their own sound off and a player at full volume (as on one computer).
// The whole rules bot and real games around the stand-in for Foundry's playlists:
//   node tools/check_playlist.js        (LOG=1: what they say)
const fs = require("fs");
const path = require("path");
const { tmp, root, wait, check, until, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");
const { now: foundryIs, folders, Playlist } = require("./stand_in_music");

const own = (f) => fs.readFileSync(path.join(root, "client/sounds", f + ".ogg"));
for (const [n, f] of [["Tune", "crowd_loop"], ["Other", "wind_loop"], ["Drip", "drip_loop"], ["S1", "whoosh"], ["S2", "whoosh"], ["S3", "bell"], ["S4", "hum_loop"]]) files.set(`music/${n}.ogg`, own(f));
folders.add("worlds/w/foundry3d-scenes");
const room = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] };
const save = (name, mix) => { for (const f of [name + ".json", `worlds/w/foundry3d-scenes/${name}.json`]) files.set(f, Buffer.from(JSON.stringify({ ...room, ...(mix ? { mix } : {}) }))); };

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, deaf = new Set(); // deaf = nothing of the rules bot reaches them
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) if (!deaf.has(id)) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  game.audio = { locked: true };
  for (const [n, u] of [["Mike", "p1"], ["Ann", "p2"]]) {
    const a = await Actor.create({ name: n, type: "hero", ownership: { default: 0, [u]: 3 }, system: { hp: { value: 5, max: 5 } } });
    await game.users.get(u).update({ character: a.id });
  }
  const make = async (name, layer, mode, tracks) => {
    const channel = layer === "music" ? "music" : "environment", p = await Playlist.create({ name, channel, mode, sorting: "m" });
    await p.createEmbeddedDocuments("PlaylistSound", tracks.map((n, i) => ({ name: n, path: `music/${n}.ogg`, channel, volume: 1, repeat: mode === 2, fade: 0, sort: i })));
    return p;
  };
  const inn = await make("Inn", "music", 0, ["Tune", "Other"]), road = await make("Road", "music", 0, ["Other", "Tune"]);
  const cave = await make("Cave", "ambience", 2, ["Drip"]), mine = await make("Mine", "ambience", 2, ["Drip"]);
  const short = await make("Short", "music", 0, ["S1", "S2", "S3", "S4"]);
  // A world from before: Foundry was playing this, by itself.
  const old = await make("Old", "ambience", 2, ["Drip"]);
  Object.assign(old, { playing: true });
  Object.assign(old.sounds[0], { playing: true });
  const whole = (p, l) => ({ p: p.id, n: p.name, l }), one = (p, n, l) => { const s = p.sounds.find((x) => x.name === n); return { id: `${p.id}.${s.id}`, s: s.path, n, l, v: 1, loop: 1 }; };
  save("hall", [whole(inn, "music"), whole(cave, "ambience")]);
  save("cellar", [whole(inn, "music"), whole(cave, "ambience")]); // the same playlists
  save("attic", [whole(road, "music"), whole(mine, "ambience")]); // others with the same files
  save("loft", [one(road, "Tune", "music"), one(cave, "Drip", "ambience")]); // single tracks

  const bot = startBot("\nawait music.start(page); combatMusic();", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1200);
  const plays = async () => (await bot.run("music.state")).on.map(([id]) => id);
  check((await plays()).join() === `${old.id}.${old.sounds[0].id}`, "what Foundry was playing is taken over by the game");
  check(!old.playing && !old.sounds[0].playing, "... and Foundry is silent");
  const gm = await enter("gm", bot), mike = await enter("p1", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  const all = async (g = mike) => Object.fromEntries((await g.see("m.mix_player._on.values().map(func(c): return [c['e']['name'], c['p'].get_instance_id(), c['p'].playing, c['p'].get_playback_position(), c['v'], c['e'].get('id')])")).map(([n, node, on, at, v, id]) => [n, { node: String(node), on, at, v, id }]));
  const hears = async (g = mike) => Object.entries(await all(g)).filter(([, e]) => e.on).map(([n]) => n).sort().join();
  await until(async () => (await hears()) === "Drip", "the player hears it", 10);
  old.playing = old.sounds[0].playing = true; // somebody presses play in Foundry
  globalThis.Hooks.call("updatePlaylist", old, {});
  await until(() => !old.playing && !old.sounds[0].playing, "music started in Foundry is switched off there", 3);
  const gmSays = (d) => bot.message({ from: "gm", to: "bot", ...d }, "gm");
  const show = async (name) => {
    gmSays({ type: "scene-show", name });
    await until(() => mike.see(`m.load_name == '${name}' and m.load_state == ''`), `(the scene ${name})`, 20);
    await wait(500);
  };

  // ---------- The same soundtrack in the next scene ----------
  await show("hall");
  await until(async () => (await hears()) === "Drip,Tune", "the hall's music and ambience", 6);
  await wait(1500);
  let was = await all(), then = Date.now();
  for (const [name, text] of [["cellar", "the same playlists"], ["attic", "other playlists with the same files"], ["hall", "the first ones again"], ["loft", "single tracks"]]) {
    await show(name);
    const is = await all(), passed = (Date.now() - then) / 1000;
    for (const [n, what, len] of [["Tune", "music", 25], ["Drip", "ambience", 18]]) {
      const off = is[n] ? Math.abs(((is[n].at - was[n].at - passed) % len + len * 1.5) % len - len / 2) : 99;
      check(is[n]?.on && is[n].node === was[n].node && off < 0.6, `${text}: the ${what} plays on without a cut (${off.toFixed(2)} s off)`);
    }
    check((await hears()) === "Drip,Tune", "... and nothing else plays: " + (await hears()));
    const mix = await bot.run("music.mix({}, '')");
    check(mix.list.length === 2 && mix.list.every((e) => is[e.name]?.id === e.id), "... both know which playlist it is in now");
  }
  const late = await enter("p2", bot);
  await until(() => late.see("m.joined and m.load_state == ''"), "a player who joins late", 30);
  await until(async () => (await hears(late)) === "Drip,Tune", "... hears it too", 10);
  { const [a, b] = await Promise.all([all(), all(late)]);
    check(["Tune", "Drip"].every((n) => Math.abs(a[n].at - b[n].at) < 0.4), `... at the same place (${a.Tune.at.toFixed(2)} / ${b.Tune.at.toFixed(2)} s, ${a.Drip.at.toFixed(2)} / ${b.Drip.at.toFixed(2)} s)`); }

  // ---------- Volumes: the GM's own sound is off, the player's is at full ----------
  await gm.ask({ do: "m.settings.set_value('vol_master', 0.0)" });
  await gm.ask({ do: "m._open_scene('loft')" });
  await until(() => gm.see("m.dm.loaded_scene == 'loft' and m.load_state == ''"), "the GM has the scene open", 20);
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  await wait(300);
  const M = "m.dm.mixer.";
  const db = (g, b) => g.see(`-200.0 if AudioServer.is_bus_mute(AudioServer.get_bus_index("${b}")) else AudioServer.get_bus_volume_db(AudioServer.get_bus_index("${b}"))`);
  // What leaves the game of a sound: its own loudness and that of the buses it goes through.
  const loud = async (n, b, g = mike) => { const e = (await all(g))[n]; return e?.on ? e.v * 10 ** (((await db(g, b)) + (await db(g, "Master"))) / 20) : 0; };
  const near = (a, b) => Math.abs(a - b) < 0.02;
  await until(async () => near(await loud("Tune", "Music"), 1) && near(await loud("Drip", "Ambient"), 1), "with everything at 100 the player hears both at full loudness, though the GM hears nothing", 5);
  check((await hears(gm)) === "", "(the GM hears nothing)");
  const at = (n) => bot.run("music.mix({}, '')").list.find((e) => e.name === n).id;
  const kinds = {
    music: { n: "Tune", bus: "Music", list: road }, ambience: { n: "Drip", bus: "Ambient", list: cave },
  };
  for (const [kind, k] of Object.entries(kinds)) {
    const id = await at(k.n), other = Object.values(kinds).find((o) => o !== k);
    const levels = {
      "the track's": (v) => gm.ask({ do: `${M}_volume("track", "${id}", pow(${v}, 1.5))` }),
      "the playlist's": (v) => gm.ask({ do: `${M}_rows["list:${k.list.id}"]["slider"].value = ${v * 100}` }),
      "the scene's": (v) => gm.ask({ do: `${M}_scene_sliders["${kind}"].value = ${v * 100}` }),
      "everyone's": (v) => gm.ask({ do: `${M}_level_sliders["${kind}"].value = ${v * 100}` }),
      "the Master": (v) => gm.ask({ do: `${M}_level_sliders["master"].value = ${v * 100}` }),
    };
    for (const [what, set] of Object.entries(levels)) {
      await set(0.5);
      await until(async () => near(await loud(k.n, k.bus), 0.5 ** 1.5), `${kind}, ${what} volume at 50: softer`, 3);
      check(near(await loud(other.n, other.bus), what === "the Master" ? 0.5 ** 1.5 : 1), "... " + (what === "the Master" ? "and everything else with it" : "and only that"));
      await set(0);
      await until(async () => (await loud(k.n, k.bus)) === 0, "... at 0: silent", 3);
      await set(1);
      await until(async () => near(await loud(k.n, k.bus), 1), "... at 100 again: full loudness", 3);
    }
    // All of them down: every single one makes it louder again.
    for (const set of Object.values(levels)) await set(0.7);
    await until(async () => near(await loud(k.n, k.bus), 0.7 ** 7.5), "all five at 70: they multiply", 3);
    let left = 5;
    for (const [what, set] of Object.entries(levels)) {
      await set(1);
      left--;
      await until(async () => near(await loud(k.n, k.bus), 0.7 ** (1.5 * left)), `... ${what} back up: louder`, 3);
    }
  }
  check((await gm.see("m.settings.value('vol_master')")) === 0, "the GM's own volume stayed off all the time");
  // Kept: the Master in Foundry, for whoever joins and after a restart.
  await gm.ask({ do: M + '_level_sliders["master"].value = 60' });
  await until(() => near(game.user.getFlag("foundry3d", "levels")?.master, 0.6 ** 1.5), "the Master is kept in Foundry", 5);
  late.quit();
  delete games.p2;
  const again = await enter("p2", bot);
  await until(() => again.see("m.joined and m.load_state == ''"), "somebody who joins now", 30);
  await until(async () => near(await loud("Drip", "Ambient", again), 0.6 ** 1.5), "... has it too", 8);
  await gm.ask({ do: M + '_level_sliders["master"].value = 100' });

  // ---------- The next track, while nothing is heard of the rules bot ----------
  gmSays({ type: "music-do", what: "stopAll" });
  await until(async () => (await hears()) === "", "(silence)", 5);
  gmSays({ type: "music-do", what: "list-play", id: short.id });
  await until(async () => (await hears()) === "S1", "a playlist of short tracks", 5);
  await until(() => mike.see("m.mix_player._on.values().any(func(c): return c.has('ahead') and c['ahead']['s'] != null)"), "... the next one is read before it is due", 2);
  deaf.add("p1");
  const heard = [], from = Date.now();
  let silent = 0, last = Date.now(), gap = 0;
  while (Date.now() - from < 9000 && heard.at(-1) !== "S4") {
    const h = await hears();
    if (h) { gap = Math.max(gap, silent); silent = 0; if (heard.at(-1) !== h) heard.push(h); } else silent += Date.now() - last;
    last = Date.now();
    await wait(10);
  }
  check(heard.join() === "S1,S2,S3,S4", "without the rules bot the player goes through the playlist: " + heard);
  check(gap < 60, `... without a gap (${gap} ms)`);
  await wait(400);
  const before = (await all()).S4;
  deaf.delete("p1");
  gmSays({ type: "music-level", list: short.id, v: 0.5 }); // the next news of the rules bot
  await until(async () => near((await all()).S4?.v, 0.5), "the rules bot is heard again", 3);
  { const [a, b] = await Promise.all([all(), all(again)]);
    check(a.S4.node === before.node && Math.abs(a.S4.at - b.S4.at) < 0.4, `... it plays on, where the others are (${a.S4.at.toFixed(2)} / ${b.S4.at.toFixed(2)} s)`); }
  await until(async () => (await hears()) === "S1", "after the last one the first comes again", 9);

  check(!foundryIs.played && !game.playlists.some((p) => p.playing || p.sounds.some((s) => s.playing)), "Foundry was never told to play anything");
  for (const g of Object.values(games)) g.quit();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(problems() ? `PLAYLIST CHECK: ${problems()} problem(s)` : "PLAYLIST CHECK: all right");
  process.exit(problems() ? 1 : 0);
})();
