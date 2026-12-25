// Works with the GM's Music window the way a GM does (a playlist from sounds that are in Foundry already,
// music and ambience for the scene, players brought there) and listens on a player's screen whether it does
// what it says: the whole rules bot and two real games around a small stand-in for Foundry's playlists.
//   node tools/check_music.js        (SHOTS=<folder>: in a window, with pictures and real dragging; LOG=1: what they say)
const fs = require("fs");
const path = require("path");
const { tmp, root, shots, wait, check, until, newId, clone, List, Hooks, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

// ---------- Foundry's playlists ----------
const mix = (o, set) => { for (const [k, v] of Object.entries(set)) { if (v && v.constructor === Object && o[k] && o[k].constructor === Object) mix(o[k], v); else o[k] = clone(v); } };
const spread = (c) => { const out = {}; for (const [k, v] of Object.entries(c)) { const ks = k.split("."), last = ks.pop(); const at = ks.reduce((x, p) => (x[p] ??= {}), out); if (at[last]?.constructor === Object && v?.constructor === Object) mix(at[last], v); else at[last] = clone(v); } return out; };
class PlaylistSound extends Doc {
  documentName = "PlaylistSound";
  constructor(d, parent) { super({ playing: false, pausedTime: null, repeat: false, volume: 0.5, fade: null, sort: 0, channel: "", ...d }); this.id = newId("sound"); Object.defineProperty(this, "parent", { value: parent }); }
  async update(c) { await this.parent.updateEmbeddedDocuments("PlaylistSound", [{ _id: this.id, ...c }]); return this; }
  // As in Foundry: a page nobody has clicked in has its audio locked, and the bot's is such a page.
  _createSound() { if (game.audio.locked) throw new Error("You may not call PlaylistSound#_createSound until after game audio is unlocked."); return null; }
  sync() { if (this.playing) this.sound ||= this._createSound(); }
}
let writes = 0;
let slow = 0; // ms Foundry takes to answer a write
class Playlist extends Doc {
  documentName = "Playlist";
  constructor(d) { super({ mode: 0, playing: false, sorting: "a", channel: "music", fade: null, seed: null, ...d }); this.id = newId("list"); Object.defineProperty(this, "sounds", { value: new List() }); }
  static async create(d) { const p = new Playlist(d); game.playlists.push(p); Hooks.call("createPlaylist", p); return p; }
  async delete() { game.playlists.drop(this); Hooks.call("deletePlaylist", this); }
  async createEmbeddedDocuments(_t, l) { return l.map((d) => { const s = new PlaylistSound(d, this); this.sounds.push(s); Hooks.call("createPlaylistSound", s); return s; }); }
  async updateEmbeddedDocuments(_t, l) {
    if (slow) await wait(slow);
    writes++;
    for (const { _id, ...c } of l) mix(this.sounds.get(_id), spread(c));
    for (const { _id, ...c } of l) { const s = this.sounds.get(_id); s.sync(); Hooks.call("updatePlaylistSound", s, c); } // (the error comes before the hook, as there)
  }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) { const s = this.sounds.get(id); this.sounds.drop(s); Hooks.call("deletePlaylistSound", s); } }
  async update(c) {
    if (slow) await wait(slow);
    const { sounds, ...own } = c;
    mix(this, spread(own));
    if (sounds) await this.updateEmbeddedDocuments("PlaylistSound", sounds);
    Hooks.call("updatePlaylist", this, c);
    return this;
  }
  get playbackOrder() { // Foundry's own is random by the seed as well
    const ids = [...this.sounds].sort(this.sorting === "m" ? (a, b) => a.sort - b.sort : (a, b) => a.name.localeCompare(b.name)).map((s) => s.id);
    if (this.mode === 1) for (let i = ids.length - 1, r = this.seed || 1; i > 0; i--) { r = (r * 1103515245 + 12345) % 2147483648; const k = r % (i + 1); [ids[i], ids[k]] = [ids[k], ids[i]]; }
    return ids;
  }
  async _onSoundEnd(s) {
    this.busy = true;
    setTimeout(() => (this.busy = false), slow);
    if (this.mode === 0 || this.mode === 1) {
      const o = this.playbackOrder, next = o[(o.indexOf(s.id) + 1) % o.length];
      return this.update({ sounds: this.sounds.map((x) => ({ _id: x.id, playing: x.id === next, pausedTime: null })) });
    }
    return this.update({ playing: this.sounds.some((x) => x !== s && x.playing), sounds: [{ _id: s.id, playing: false, pausedTime: null }] });
  }
}
const lengths = {}; // file name -> seconds, for a file that is to end sooner than it does
// How long an .ogg file really is, as a browser finds out: a playlist that goes on later than its songs
// end would leave silence that the game never has.
const oggLength = (b) => (b && b.lastIndexOf("OggS") >= 0 ? Number(b.readBigInt64LE(b.lastIndexOf("OggS") + 6)) / b.readUInt32LE(b.indexOf("\x01vorbis", 0, "latin1") + 12) : NaN);
class Audio {
  set src(p) {
    const file = decodeURIComponent(new URL(p).pathname.slice(1));
    setTimeout(() => { this.duration = lengths[file.split("/").pop()] || oggLength(files.get(file)); if (this.duration) this.onloadedmetadata(); else this.onerror(); }, 5);
  }
  removeAttribute() {}
}
const folders = new Set(["foundry3d-textures"]);
class FilePicker {
  static async browse(_s, dir) {
    const all = [...files.keys()], up = (f) => (path.posix.dirname(f) === "." ? "" : path.posix.dirname(f));
    const dirs = new Set([...folders, ...all.map(up)].flatMap((d) => d.split("/").map((_x, i, a) => a.slice(0, i + 1).join("/"))));
    if (dir && !dirs.has(dir)) throw new Error("no such folder");
    return { files: all.filter((f) => up(f) === dir).map((f) => encodeURI(f)), dirs: [...dirs].filter((d) => d && up(d) === dir).map((d) => encodeURI(d)) };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, file) { await wait(80); files.set(dir + "/" + file.name, Buffer.from(await file.arrayBuffer())); return { path: dir + "/" + file.name }; }
}
Object.assign(globalThis, { Playlist, Audio, foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } } });
globalThis.JournalEntry = class extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); game.journal.push(j); return j; } };
CONFIG.PlaylistSound = { documentClass: PlaylistSound };
CONST.PLAYLIST_MODES = { DISABLED: -1, SEQUENTIAL: 0, SHUFFLE: 1, SIMULTANEOUS: 2 };

// ---------- Files on the GM's computer: the game's own recordings under other names ----------
const own = (f) => path.join(root, "client/sounds", f);
const disk = path.join(tmp, "my sounds");
fs.mkdirSync(path.join(disk, "deeper"), { recursive: true });
fs.copyFileSync(own("wind_loop.ogg"), path.join(disk, "01 Drums.ogg"));
fs.copyFileSync(own("fire_loop.ogg"), path.join(disk, "02 Flute.ogg"));
fs.copyFileSync(own("water_loop.ogg"), path.join(disk, "10 Harp.ogg"));
fs.writeFileSync(path.join(disk, "03 Broken.ogg"), "this is no sound");
fs.writeFileSync(path.join(disk, "notes.txt"), "not a sound either");
fs.copyFileSync(own("hum_loop.ogg"), path.join(disk, "deeper", "Drone.ogg"));
fs.copyFileSync(own("crowd_loop.ogg"), path.join(disk, "deeper", "Ünïque Crowd.ogg"));

const scene = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0],
  sounds: [{ x: 3, z: 1, y: 0, s: "fire", r: 20, v: 0.8 }], weather: { k: "rain", a: 1 } };
files.set("hall.json", Buffer.from(JSON.stringify(scene)));
files.set("worlds/w/foundry3d-scenes/hall.json", Buffer.from(JSON.stringify(scene)));
folders.add("worlds/w/foundry3d-scenes");
// Sounds that are in Foundry already, in no playlist: sent earlier from the game, and put there by hand.
for (const [f, from] of [["foundry3d-sounds/Tavern song.ogg", "crowd_loop"], ["foundry3d-sounds/Lute.ogg", "wind_loop"], ["music/caves/Dripping cave.ogg", "drip_loop"], ["music/caves/Low hum.ogg", "hum_loop"]])
  files.set(f, fs.readFileSync(own(from + ".ogg")));
files.set("music/cover.png", Buffer.from("x"));

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
  game.audio = { locked: true };
  for (const [n, u] of [["Mike", "p1"], ["Ann", "p2"]]) {
    const a = await Actor.create({ name: n, type: "hero", ownership: { default: 0, [u]: 3 }, system: { hp: { value: 5, max: 5 } } });
    await game.users.get(u).update({ character: a.id });
  }
  const bot = startBot("\nawait music.start(page); combatMusic();", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);

  // ---------- Hands and ears ----------
  const M = "m.dm.mixer.";
  const heard = async (g = mike) => (await g.see("m.mix_player._on.values().filter(func(c): return c['p'].playing).map(func(c): return c['e']['name'])")).sort().join();
  const placed = (g = mike) => g.see("m.view.fx._players.map(func(e): return e['node'].playing)");
  const rain = (g = mike) => g.see("m.view.fx.weather._layers.values().any(func(l): return l['sound'] != null and l['sound'].playing)");
  const list = (name) => game.playlists.find((p) => p.name === name);
  const track = (name, l) => (l ? list(l) : game.playlists.contents.find((p) => p.sounds.some((s) => s.name === name)))?.sounds.find((s) => s.name === name);
  const order = (l) => [...list(l).sounds].sort((a, b) => a.sort - b.sort).map((s) => s.name).join();
  const rect = async (expr) => {
    await gm.ask({ do: `for s in [${expr}]: for p in m.find_children("*", "ScrollContainer", true, false): if p.is_ancestor_of(s): p.ensure_control_visible(s)` }).catch(() => {});
    await wait(80);
    return gm.see(`${expr}.get_global_rect()`);
  };
  const mid = (r) => [r[0] + r[2] / 2, r[1] + r[3] / 2];
  const click = async (expr, o = {}) => gm.ask({ mouse: { at: [mid(await rect(expr))], ...o } });
  const row = async (tree, id, col) => {
    const it = `${M}${tree}.get_root().get_children().filter(func(i): return i.get_metadata(1) == '${id}')[0]`;
    const t = await rect(M + tree), r = await gm.see(`${M}${tree}.get_item_area_rect(${it}, ${col})`), y = await gm.see(`${M}${tree}.get_scroll().y`);
    return [t[0] + r[0] + r[2] / 2, t[1] + r[1] + r[3] / 2 - y];
  };
  const key = (l) => l.id, tid = (name, l) => { const s = track(name, l); return `${s.parent.id}.${s.id}`; };
  const of = (l, what) => `${M}_rows["list:${key(list(l))}"]["${what}"]`;
  const play = (l) => click(of(l, "play")), open = async (l) => { await click(of(l, "name")); await wait(200); };
  const pick = async (name, l, o = {}) => { await gm.ask({ mouse: { at: [await row("_track_tree", tid(name, l), 1)], ...o } }); await wait(150); };
  const playTrack = async (name, l) => { await gm.ask({ mouse: { at: [await row("_track_tree", tid(name, l), 0)] } }); };
  const drag = async (expr, from, to, o = {}) => { const r = await rect(expr); const y = r[1] + r[3] / 2; await gm.ask({ mouse: { at: [[r[0] + r[2] * from, y], [r[0] + r[2] * to, y]], ...o } }); };
  const quiet = async () => { for (const p of game.playlists) for (const s of p.sounds) if (s.playing) await bot.run(`music.run("stop", { id: "${p.id}.${s.id}" })`); await wait(300); };
  const near = (a, b, d = 0.03) => Math.abs(a - b) < d;
  const said = () => gm.see(M + "_said.text");
  const vol = (n, g = mike) => g.see(`m.mix_player._on.values().filter(func(c): return c['e']['name'] == '${n}')[0]['v']`);
  const bus = (b, g = mike) => g.see(`AudioServer.get_bus_volume_db(AudioServer.get_bus_index("${b}"))`);
  const unfold = async (on = true) => { await gm.ask({ do: `for f in m.find_children("*", "FoldableContainer", true, false): f.folded = ${!on}` }); await wait(200); };
  const newList = async (kind, name) => {
    await click(`${M}_new_buttons["${kind}"]`);
    await until(() => gm.see(M + "_list_name.has_focus()"), `+ New (${kind}): its name can be typed at once`, 5);
    await gm.ask({ type: name });
    await gm.ask({ key: "Enter" });
    await until(() => !!list(name), "... and it is in Foundry: " + name, 5);
  };
  const addSounds = async (names) => {
    await gm.press("Add sounds...");
    await until(() => gm.see(`${M}picker.visible and not ${M}picker._looking`), "Add sounds... opens and has looked through Foundry", 8);
    await gm.see(`${M}picker._fill()`);
    for (const n of names) await gm.ask({ do: `for i in ${M}picker._tree.get_root().get_children(): if i.get_text(1) == "${n}": i.set_checked(1, true); ${M}picker._tick(i, true)` });
    await gm.shot("music-add-" + names[0].replace(/ /g, "-"));
    await gm.ask({ do: M + "picker.confirmed.emit()" });
    await wait(300);
  };
  const errors = () => relay.filter((r) => r.d.type === "error").map((r) => r.d.message);

  await gm.ask({ size: [1500, 950] });
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  await gm.ask({ do: "m.panels.open_all(false)" });
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  await wait(400);
  check((await rect("m.panels.float_frames['dm.music']['frame']"))[2] >= 640 && (await gm.see("m.panels.float_frames.has('dm.music')")), "the Music window opens by itself, as a wide window");
  await until(async () => (await placed())[0] === true && (await rain()), "the player hears the fire in the scene and the rain");

  // ---------- The volumes of what isn't in a playlist, measured where it leaves the player's game ----------
  const peak = async (b, g = mike) => {
    let top = -200;
    await wait(400); // what was playing before is out of the way
    for (let i = 0; i < 25; i++) { top = Math.max(top, await g.see(`AudioServer.get_bus_peak_volume_left_db(AudioServer.get_bus_index("${b}"), 0)`)); await wait(80); }
    return top;
  };
  const softer = (what, was, now, least) => check(now < was - least, `${what}: ${was.toFixed(1)} dB, then ${now.toFixed(1)} dB`);
  const soundTo = async (v) => { await gm.ask({ do: `m.dm.view.sounds[0]['v'] = ${v}` }); await gm.ask({ do: "m.dm.mixer.sound_level(0)" }); await until(async () => near(await mike.see("m.view.sounds[0]['v']"), v, 0.001), "(the fire is at " + v + ")", 5); };
  await gm.ask({ do: "m.dm._on_show_to_players()" }); // from the bot's own file from now on
  await until(() => relay.some((r) => r.d.type === "load-scene" && String(r.d.path).startsWith("worlds/")), "(the scene is shown)", 8);
  await until(() => mike.see("m.load_state == '' and m.view.sounds.size() == 1"), "(and loaded)", 15);
  const dry = () => mike.ask({ do: "m.view.set_weather_over({'k': 'clear'})" }); // here only, to measure the fire alone
  await mike.ask({ do: "m.token.position = Vector3(3, 0, 1.6)" });
  await soundTo(1);
  await dry();
  const fire = await peak("Ambient");
  await soundTo(0.1);
  await dry();
  softer("a fire right beside the player, its volume from 1 to 0.1", fire, await peak("Ambient"), 14);
  await soundTo(0);
  await mike.ask({ do: "m.view.set_weather_over({'k': 'rain', 'a': 100})" });
  const rains = await peak("Ambient");
  await mike.ask({ do: "m.view.set_weather_over(null)" });
  await gm.ask({ do: "m.dm._set_edit_mode(true); m.dm.builder.weather_ui['a'].value = 100" });
  await until(() => mike.see("m.view.weather['a'] == 100"), "(the scene has real rain)", 8);
  await gm.ask({ do: "m.dm.mixer._rain_slider.value = 20" });
  await until(async () => near(await mike.see("m.view.weather['v']"), 0.2 ** 1.5, 0.001), "the rain's own volume (Music window, AMBIENCE) reaches the player", 1);
  softer("the rain, its volume from 100 to 20 %", rains, await peak("Ambient"), 14);
  await gm.ask({ do: "m.dm.mixer._rain_slider.value = 0" });
  await wait(600);
  check((await peak("Ambient")) < -70, "... at 0 it is silent");
  // The volumes of the scene, for all kinds, with the real sliders.
  const inScene = (k) => `${M}_scene_sliders["${k}"]`;
  await soundTo(1);
  await mike.ask({ do: "m.token.position = Vector3(3, 0, 1.6)" });
  const all = await peak("Ambient");
  let at = Date.now();
  await drag(inScene("ambience"), 0.9, 0.2);
  await until(() => mike.see("m.view.vol.get('ambience', 1.0) < 0.2"), "the scene's ambience volume reaches the player", 1);
  console.log(`         after ${Date.now() - at} ms`);
  softer("fire and rain with the scene's ambience turned down", all, await peak("Ambient"), 12);
  await gm.shot("music-scene-volumes");
  await gm.ask({ do: inScene("effects") + ".value = 50" });
  await until(async () => near(await mike.see("AudioServer.get_bus_volume_db(AudioServer.get_bus_index('Effects'))"), 20 * Math.log10(0.5 ** 1.5), 0.3), "... its effects volume too", 2);
  await gm.ask({ do: inScene("music") + ".value = 50" });
  await until(async () => near(await mike.see("AudioServer.get_bus_volume_db(AudioServer.get_bus_index('Music'))"), 20 * Math.log10(0.5 ** 1.5), 0.3), "... and its music volume", 2);
  const amb = await mike.see("m.view.vol['ambience']");
  await wait(3000); // it is saved
  const late = await enter("p2", bot);
  await until(() => late.see("m.joined and m.load_state == ''"), "a player who joins late", 30);
  check(near(await late.see("m.view.vol.get('ambience', 1.0)"), amb, 0.001) && near(await late.see("AudioServer.get_bus_volume_db(AudioServer.get_bus_index('Ambient'))"), 20 * Math.log10(amb), 0.3) && near(await late.see("m.view.weather['v']"), 0, 0.001), "... has the scene's volumes and the rain's");
  late.quit();
  delete games.p2;
  game.users.get("p2").active = false;
  // An undo right after a change, before it is saved.
  await gm.ask({ do: inScene("ambience") + ".value = 90" });
  await until(() => mike.see("m.view.vol.get('ambience', 1.0) > 0.8"), "turned up again", 2);
  await gm.ask({ do: "m.dm.undo_step(false)" });
  const undone = await gm.see("m.view.vol.get('ambience', 1.0)");
  await until(async () => near(await mike.see("m.view.vol.get('ambience', 1.0)"), undone, 0.001) && !near(undone, 0.9 ** 1.5), "... and undone at once: the player hears it too (" + undone + ")", 2);
  await gm.ask({ do: "for k in ['music', 'ambience', 'effects']: " + M + "_scene_sliders[k].value = 100" });
  await gm.ask({ do: "m.dm.mixer._rain_slider.value = 100; m.dm.builder.weather_ui['a'].value = 1" });
  await until(() => mike.see("m.view.vol.is_empty() and m.view.weather['v'] == 1 and m.view.weather['a'] == 1"), "at 100 % everything is as it was", 8);
  await soundTo(0.8);

  // ---------- The GM's way: playlists from sounds that are there, the scene's music and ambience, players arrive ----------
  slow = 300; // a Foundry server somewhere else
  await newList("music", "Tavern");
  check(list("Tavern").mode === 0 && list("Tavern").channel === "music", "it is music and plays in order");
  await play("Tavern");
  await until(async () => (await said()).includes("empty"), "playing an empty playlist says so", 3);
  await addSounds(["Tavern song", "Lute"]);
  await until(() => list("Tavern").sounds.length === 2, "sounds uploaded earlier are in the playlist: " + order("Tavern"), 5);
  await newList("ambience", "Cave");
  await addSounds(["Dripping cave", "Low hum"]);
  await until(() => list("Cave").sounds.length === 2 && list("Cave").sounds.every((s) => s.repeat && s.channel === "environment"), "sounds from another folder too, as ambience that goes on and on", 5);
  check(list("Cave").sounds.map((s) => s.path).sort().join() === "music/caves/Dripping cave.ogg,music/caves/Low hum.ogg", "... with the right files");
  for (const [kind, name] of [["music", "Tavern"], ["ambience", "Cave"]])
    await gm.ask({ do: `var o = ${M}_choice["${kind}"]; for i in o.item_count: if o.get_item_text(i) == "${name}": o.select(i); o.item_selected.emit(i)` });
  check(JSON.stringify(await gm.see("m.dm.view.mix.map(func(e): return e['n'])")) === '["Tavern","Cave"]', "the scene has its music and its ambience");
  await wait(300);
  await gm.shot("music-scene");
  await gm.ask({ do: "m.dm._on_show_to_players()" });
  await until(async () => (await heard()) === "Dripping cave,Low hum,Tavern song" || (await heard()) === "Dripping cave,Low hum,Lute", "the players come to the scene and hear both", 20);
  check(!errors().length, "no error came up " + errors().join(" / "));
  const db = () => mike.see("[AudioServer.get_bus_peak_volume_left_db(AudioServer.get_bus_index('Music'), 0), AudioServer.get_bus_peak_volume_left_db(AudioServer.get_bus_index('Ambient'), 0)]");
  const loudest = [-200, -200]; // over three seconds: a tavern has its quiet moments
  for (let i = 0; i < 30; i++) { (await db()).forEach((v, k) => (loudest[k] = Math.max(loudest[k], v))); await wait(100); }
  check(loudest.every((v) => v > -50), "... it really comes out of the player's game: music " + Math.round(loudest[0]) + " dB, ambience " + Math.round(loudest[1]) + " dB");
  let song = (await heard()).split(",")[2];

  // ---------- Volumes: how long until the player hears them ----------
  slow = 700; // slower still
  const step = async (what, slider, value, ear, near0) => {
    const from = Date.now();
    for (let v = 100; v > value; v -= 4) { await gm.ask({ do: `${slider}.value = ${v}` }); await wait(60); } // dragged
    await gm.ask({ do: `${slider}.value = ${value}` });
    const let_go = Date.now();
    await until(async () => near0(await ear()), what, 3);
    console.log(`         ${Date.now() - let_go} ms after the GM let go (dragged for ${let_go - from} ms, Foundry takes ${slow} ms for each write)`);
    check(Date.now() - let_go < 700, "... at once");
  };
  await step("the volume of a playlist reaches the player", of("Tavern", "slider"), 20, async () => (await vol(song)) / track(song, "Tavern").volume, (v) => near(v, 0.2 ** 1.5));
  check((await heard()).split(",").length === 3, "... and everything plays on");
  await step("Music for everyone", M + '_level_sliders["music"]', 40, () => bus("Music"), (v) => near(v, 20 * Math.log10(0.4 ** 1.5), 0.3));
  await step("Ambience for everyone", M + '_level_sliders["ambience"]', 40, () => bus("Ambient"), (v) => near(v, 20 * Math.log10(0.4 ** 1.5), 0.3));
  await step("Effects for everyone", M + '_level_sliders["effects"]', 40, () => bus("Effects"), (v) => near(v, 20 * Math.log10(0.4 ** 1.5), 0.3));
  await mike.ask({ do: "m.settings.set_value('vol_music', 50.0)" });
  check(near(await bus("Music"), 20 * Math.log10(0.5 * 0.4 ** 1.5), 0.3), "the player's own volume counts on top");
  await gm.ask({ do: M + '_level_sliders["music"].value = 100' });
  await until(async () => near(await bus("Music"), 20 * Math.log10(0.5), 0.3), "... and stays what it was when the GM changes theirs", 3);
  check((await mike.see("m.settings.value('vol_music')")) === 50, "... in their settings too");
  await wait(3500);
  check(near(list("Tavern").getFlag("foundry3d", "level"), 0.2 ** 1.5) && near(game.user.getFlag("foundry3d", "levels").ambience, 0.4 ** 1.5), "Foundry keeps them");
  const ann = await enter("p2", bot);
  await until(() => ann.see("m.joined and m.load_state == ''"), "somebody who joins now", 30);
  await until(async () => near(await bus("Ambient", ann), 20 * Math.log10(0.4 ** 1.5), 0.3) && (await heard(ann)).split(",").length === 3, "... hears it all, as loud as the others", 15);
  await gm.ask({ do: `for k in ${M}_level_sliders: ${M}_level_sliders[k].value = 100` });
  await gm.ask({ do: of("Tavern", "slider") + ".value = 100" });
  await mike.ask({ do: "m.settings.set_value('vol_music', 100.0)" });
  await wait(300);
  await open("Tavern");
  await unfold();
  await play("Tavern"); // stopped and begun anew, so that its song doesn't end meanwhile
  await until(async () => (await heard()).split(",").length === 2, "(the playlist is stopped)", 6);
  await play("Tavern");
  await until(async () => (await heard()).split(",").length === 3, "(and begins anew)", 6);
  song = (await heard()).split(",")[2];
  await pick(song, "Tavern");
  writes = 0;
  // Its slider is drawn in the list: dragged with the mouse.
  const slide = async (name, l, from, to) => { const y = (await row("_track_tree", tid(name, l), 2))[1], t = await rect(M + "_track_tree");
    const c = await gm.see(`${M}_level_rect(${M}_track_tree.get_item_area_rect(${M}_track_tree.get_root().get_first_child(), 2))`);
    await gm.ask({ mouse: { at: [[t[0] + c[0] + c[2] * from, y], [t[0] + c[0] + c[2] * to, y]] } }); };
  const other = list("Tavern").sounds.find((s) => s.name !== song).name, had = track(other, "Tavern").volume;
  await slide(song, "Tavern", 0.9, 0.3);
  await until(async () => near(await vol(song), 0.3 ** 1.5), "a single track's volume, dragged in the list, reaches the player", 1);
  await wait(2500);
  check(near(track(song, "Tavern").volume, 0.3 ** 1.5) && writes <= 3, `... Foundry keeps it, written ${writes} time(s)`);
  check(track(other, "Tavern").volume === had && order("Tavern").split(",").length === 2, "... the other track keeps its own, and nothing was moved");
  await gm.shot("music-track-volumes");
  await pick(other, "Tavern", { ctrl: true });
  check((await gm.see(M + "_tracks.size()")) === 2, "(both tracks are picked)");
  await slide(song, "Tavern", 0.3, 0.6);
  await until(() => near(track(song, "Tavern").volume, 0.6 ** 1.5) && near(track(other, "Tavern").volume, 0.6 ** 1.5), "with both picked, both get it", 4);
  // All of them together: global x scene x playlist x track x the player's own.
  await gm.ask({ do: M + '_level_sliders["music"].value = 80; ' + M + '_scene_sliders["music"].value = 70; ' + of("Tavern", "slider") + ".value = 50" });
  await mike.ask({ do: "m.settings.set_value('vol_music', 90.0)" });
  await until(async () => near((await vol(song)) * 10 ** ((await bus("Music")) / 20), 0.9 * (0.8 * 0.7 * 0.5 * 0.6) ** 1.5, 0.002), "the player hears global x scene x playlist x track x their own volume", 3);
  await gm.ask({ do: M + '_level_sliders["music"].value = 100; ' + M + '_scene_sliders["music"].value = 100; ' + of("Tavern", "slider") + ".value = 100" });
  await mike.ask({ do: "m.settings.set_value('vol_music', 100.0)" });
  slow = 0;
  await gm.ask({ do: "m.dm.builder.show_pick({'t': 'sound', 'i': 0})" });
  await gm.ask({ do: "m.dm.view.sounds[0]['v'] = 0.1" });
  await gm.ask({ do: "m.dm.mixer.sound_level(0)" });
  await until(async () => near((await mike.see("m.view.sounds[0]['v']")), 0.1) && (await mike.see("m.view.fx._players[0]['node'].volume_db")) < -15, "a sound placed in the scene as well", 3);

  // ---------- The GM's own sound is off ----------
  await gm.ask({ do: "m.settings.set_value('vol_music', 0.0)" });
  await until(() => gm.see(M + "_off_row.is_visible_in_tree()"), "the window says that the GM's own music is off", 3);
  await gm.shot("music-off");
  await gm.press("Turn it on");
  check((await gm.see("m.settings.value('vol_music')")) === 100 && !(await gm.see(M + "_off_row.visible")), "... and one click turns it on");
  await ann.ask({ do: "m.settings.set_value('vol_ambient', 0.0)" });

  // ---------- Stop all ----------
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  await wait(300);
  await unfold(false);
  await gm.shot("music-play");
  // The same window in both modes, for the scene the GM is viewing.
  const inWindow = () => gm.see("m.dm.mixer._scene_title.get_parent().get_parent().find_children('*', 'Control', true, false).filter(func(c): return c.is_visible_in_tree() and (c is Button or c is Label or c is Range or c is Tree or c is LineEdit)).map(func(c): return c.get_class() + ' ' + str(c.get('text')))");
  const inPlay = await inWindow();
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await wait(700);
  const sceneHas = await inWindow();
  check(inPlay.length > 20 && JSON.stringify(inPlay) === JSON.stringify(sceneHas), `the Music window is the same in both modes: ${inPlay.length} / ${sceneHas.length} ` + inPlay.filter((t) => !sceneHas.includes(t)).concat(sceneHas.filter((t) => !inPlay.includes(t))));
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  check((await gm.see("m.dm.mixer._scene_title.text")).includes("(hall)"), "it says which scene is meant");
  // Play mode has the volumes of the scene and of its rain too, and they are kept.
  await drag(`${M}_scene_sliders["ambience"]`, 0.95, 0.4);
  await until(() => mike.see("m.view.vol.get('ambience', 1.0) < 0.4"), "in Play mode the scene's ambience volume reaches the player", 1);
  { const want = await gm.see("m.dm.view.vol['ambience']");
    await until(() => [...files].some(([f, b]) => f.endsWith("hall.json") && near(JSON.parse(b).vol?.ambience, want, 0.001)), "... and is saved with the scene in Foundry", 15); }
  await gm.ask({ do: M + '_scene_sliders["ambience"].value = 100' });
  check(await gm.see(M + "_rain_row.is_visible_in_tree()"), "the scene's rain stands among the ambience");
  await drag(M + "_rain_slider", 0.95, 0.3);
  await until(() => mike.see("m.view.weather['v'] < 0.3 and m.view.weather_over == null"), "its volume reaches the player", 1);
  await gm.ask({ do: "m.dm.builder.weather_ui['a'].value = 60" }); // Play mode: other weather for now
  await until(() => mike.see("m.view.weather_over != null and m.view.weather_over['v'] < 0.3"), "rain that the GM makes in Play mode is as loud", 3);
  const sceneRain = await mike.see("m.view.weather['v']");
  await gm.ask({ do: M + "_rain_slider.value = 80" });
  await until(async () => near(await mike.see("m.view.weather_over['v']"), 0.8 ** 1.5, 0.001), "... and has its volume here", 1);
  check((await mike.see("m.view.weather['v']")) === sceneRain, "... while the scene's own keeps its");
  await gm.ask({ do: "m.dm.builder.weather_back.pressed.emit()" });
  await until(() => mike.see("m.view.weather_over == null"), "(the scene's own weather)", 3);
  // Above 100 %, typed; and it stays when the scene is loaded anew.
  await click(M + "_rain_pct.get_line_edit()", { double: true });
  await gm.ask({ do: M + "_rain_pct.get_line_edit().select_all()" });
  await gm.ask({ type: "150" });
  await gm.ask({ key: "Enter" });
  await until(async () => near(await mike.see("m.view.weather['v']"), 1.5 ** 1.5, 0.001), "150 % can be typed for the rain, and the player hears it", 2);
  await until(() => [...files].some(([f, b]) => f.endsWith("hall.json") && near(JSON.parse(b).weather?.v, 1.5 ** 1.5, 0.001)), "... it is saved like that", 15);
  await wait(1500);
  check((await gm.see(`[${M}_rain_slider.value, ${M}_rain_pct.value]`)).join() === "150,150" && near(await gm.see("m.dm.view.weather['v']"), 1.5 ** 1.5, 0.001), "... and the window shows it and leaves it alone");
  await gm.shot("music-rain-150");
  await gm.ask({ do: M + "_rain_slider.value = 100" });
  const shots1 = "m.sounds.get_children().any(func(c): return c is AudioStreamPlayer and c.playing and not c.is_queued_for_deletion())";
  await mike.message({ type: "trigger-sound", to: "all", from: "bot", sound: "alarm", scene: "hall" });
  await until(() => mike.see(shots1), "a trigger's sound plays", 2);
  await gm.press("■ Stop all");
  for (const [g, who] of [[mike, "the player"], [gm, "the GM"]])
    await until(async () => (await heard(g)) === "" && !(await placed(g)).includes(true) && !(await rain(g)) && !(await g.see(shots1)), `Stop all: ${who} hears nothing any more, no playlist, fire, rain or trigger`, 4);
  await play("Cave");
  await until(async () => (await heard()) === "Dripping cave,Low hum", "▶ plays a playlist right after", 5);
  await until(() => ann.see("m.roll_label.text.contains('volume is at 0')"), "a player whose own volume is at 0 is told", 3);
  if (shots) await ann.shot("music-player-muted");
  check(!(await placed()).includes(true), "... while the scene stays silent");
  await mike.message({ type: "trigger-sound", to: "all", from: "bot", sound: "alarm", scene: "hall" });
  await bot.run(`scriptMusic({ what: "play", layer: "music", name: "Lute" }, "hall")`);
  await wait(1200);
  check(!(await mike.see(shots1)) && (await heard()) === "Dripping cave,Low hum", "... and no trigger starts a sound or music: " + (await heard()));
  await gm.press("Scene and trigger sounds back on");
  await until(async () => (await placed())[0] && (await rain()), "Scene sounds back on brings the fire and the rain back", 4);
  await mike.message({ type: "trigger-sound", to: "all", from: "bot", sound: "alarm", scene: "hall" });
  await until(() => mike.see(shots1), "... and triggers' sounds", 2);
  await play("Tavern");
  await until(async () => (await heard()).split(",").length === 3, "several playlists play at once", 5);

  // ---------- A volume at 0: nothing starts, and it is in step with the others when it comes back ----------
  const where = (n, g) => g.see(`m.mix_player._on.values().filter(func(c): return c['e']['name'] == '${n}')[0]['p'].get_playback_position()`);
  await mike.ask({ do: "m.settings.set_value('vol_ambient', 0.0)" });
  await until(async () => !/cave|hum/.test(await heard()) && !(await placed()).includes(true) && !(await rain()), "ambience at 0 on a player's computer: no ambience, fire or rain plays there", 3);
  check((await heard()) !== "", "... the music does");
  await play("Cave");
  await until(async () => !(await gm.see("m.mix_player._on.values().any(func(c): return c['e']['name'] == 'Low hum')")), "(the ambience is stopped)", 5);
  await play("Cave");
  await until(async () => (await heard(gm)).includes("Low hum"), "(and started again)", 5);
  await wait(1000);
  check(!/cave|hum/.test(await heard()), "... nothing new starts there either");
  await mike.ask({ do: "m.settings.set_value('vol_ambient', 100.0)" });
  await until(async () => /cave.*hum/.test(await heard()) && (await placed())[0] && (await rain()), "volume up again: all of it is back", 3);
  { const [a, b] = await Promise.all([where("Dripping cave", mike), where("Dripping cave", gm)]);
    check(Math.abs(a - b) < 0.4, `... at the same place as for the others (${a.toFixed(2)} and ${b.toFixed(2)} s)`); }
  await gm.ask({ do: `for k in ["music", "effects"]: ${M}_level_sliders[k].value = 0` });
  await until(async () => (await heard()) === "Dripping cave,Low hum", "Music for everyone at 0: no music plays", 4);
  await mike.message({ type: "trigger-sound", to: "all", from: "bot", sound: "thud", scene: "hall" });
  await wait(200);
  check(!(await mike.see("m.sounds.get_children().any(func(c): return c is AudioStreamPlayer and c.playing and c.stream == m.sounds.cache.get('thud'))")), "Effects for everyone at 0: a trigger's sound doesn't start");
  await gm.ask({ do: `for k in ["music", "effects"]: ${M}_level_sliders[k].value = 100` });
  await until(async () => (await heard()).split(",").length === 3, "... and up again: the music is back", 4);
  await play("Cave");
  await until(async () => (await heard()).split(",").length === 1, "■ stops one of them", 5);
  await quiet();
  await unfold();
  await gm.press("Start now");
  await until(async () => (await heard()).split(",").length === 3, "the scene's sound can be started again", 5);

  // ---------- Files from this computer ----------
  await open("Tavern");
  await gm.ask({ do: `${M}_on_dropped(PackedStringArray(["${disk}"]))` });
  await until(async () => (await gm.see(M + "_upload_lines[1]['label'].text")).startsWith("Uploading"), "a folder dropped on the window begins to upload, and the window says how far it is", 5);
  await until(() => gm.see("not m.dm.uploader.busy()"), "all of it is through", 60);
  await until(() => list("Tavern").sounds.length === 7, "the good files are in the picked playlist: " + order("Tavern"), 5);
  const report = await gm.see("m.dm.uploader.report()");
  check(report.includes("03 Broken.ogg") && report.includes("5 of 6"), "the broken one is named: " + report.replace(/\n/g, " / "));
  await gm.press("OK");
  const n = files.size;
  await gm.ask({ do: `m.dm.uploader.add("sound", ["${disk}/01 Drums.ogg", "${disk}/notes.txt"], {"list": "${key(list("Tavern"))}"})` });
  await until(() => gm.see("not m.dm.uploader.busy()"), "the same file once more, and one that is no sound", 20);
  await wait(300);
  check(files.size === n && list("Tavern").sounds.length === 7 && (await gm.see("m.dm.uploader.report()")).includes("notes.txt"), "... are neither stored nor listed twice, and named");
  await gm.press("OK");
  await quiet();

  // ---------- Tracks: order, end, loop, listen, fade ----------
  const now = order("Tavern").split(",").filter((x) => x !== "10 Harp");
  { const a = await row("_track_tree", tid("10 Harp", "Tavern"), 1), b = await row("_track_tree", tid(now[0], "Tavern"), 1), r = await rect(M + "_track_tree");
    if (shots) await gm.ask({ mouse: { at: [a, [b[0], b[1] - 9]] } });
    else await gm.ask({ do: `${M}_drop_on_tracks(Vector2(${b[0] - r[0]}, ${b[1] - 9 - r[1]}), {"tracks": ["${tid("10 Harp", "Tavern")}"], "list": "${key(list("Tavern"))}"})` }); }
  await until(() => order("Tavern").startsWith("10 Harp," + now[0]), "a track dragged up comes first", 4);
  lengths["10 Harp.ogg"] = 1.2;
  await play("Tavern");
  await until(async () => (await heard()) === "10 Harp", "the playlist begins with it", 4);
  await until(async () => (await heard()).split(",").includes(now[0]), "at its end the next one follows by itself", 8);
  await playTrack("02 Flute", "Tavern");
  await until(async () => (await heard()) === "02 Flute", "the ▶ of a track takes the place of its playlist's track", 5);
  await pick("01 Drums", "Tavern");
  await click(M + "_track_loop");
  await until(() => track("01 Drums", "Tavern").repeat === true, "Loop is kept", 3);
  await click(M + "_track_loop");
  await click(M + "_own_fade");
  await until(() => typeof track("01 Drums", "Tavern").fade === "number", "an own fade time too", 3);
  await click(M + "_own_fade");
  await until(() => track("01 Drums", "Tavern").fade === null, "... and taken off again", 3);
  await quiet();
  await gm.press("Listen");
  await until(() => gm.see(M + "ear._on.size() == 1"), "Listen plays it for the GM", 4);
  check((await heard()) === "", "... and not for the player");
  await gm.press("Stop listening");
  check(await gm.see(M + "ear._on.is_empty()"), "Stop listening");
  await gm.ask({ do: M + "picker._listen('music/caves/Low hum.ogg')" });
  await until(() => gm.see(M + "ear._on.values().any(func(c): return c['p'].playing)"), "a file in Foundry that is in no playlist can be listened to", 4);
  await gm.ask({ do: M + "picker._listen('')" });
  await gm.ask({ do: M + "_usual.value = 0.5" });
  await until(() => game.users[0].getFlag("foundry3d", "fade") === 0.5, "the usual fade time is kept", 3);
  await gm.ask({ do: `${M}_do("list-copy", {"id": "${key(list("Cave"))}", "ids": ["${tid("Drone", "Tavern")}"]})` });
  await until(() => list("Cave").sounds.length === 3, "a track copied to another playlist", 4);
  await pick("Drone", "Tavern");
  await click(M + "_remove_button");
  await until(() => list("Tavern").sounds.length === 6 && list("Cave").sounds.length === 3, "Remove takes a track out of this playlist only", 4);
  for (const [i, mode, what] of [[1, 1, "Shuffled"], [3, -1, "Each on its own"], [0, 0, "In order"]]) {
    await gm.ask({ do: M + `_way.item_selected.emit(${i})` });
    await until(() => list("Tavern").mode === mode, what + " is kept in Foundry", 3);
  }

  // ---------- More for this scene ----------
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  await unfold();
  await pick("02 Flute", "Tavern");
  await gm.press("Add picked tracks");
  await wait(200);
  check((await gm.see("m.dm.view.mix.size()")) === 3 && (await gm.see(`${M}_choice["music"].text`)).startsWith("Several"), "a track on top of the two playlists: the choice says Several");
  await gm.shot("music-scene-more");
  await gm.press("Listen to all of it");
  await until(() => gm.see(M + "ear._on.size() >= 4"), "Listen to all of it", 4);
  await gm.press("Stop listening");
  await gm.press("Start now");
  await until(async () => (await heard()).split(",").includes("02 Flute") && (await heard()).split(",").length >= 4, "Start now plays it for the players who are there already", 6);
  await gm.ask({ do: `${M}_choose("music", "")` });
  await gm.ask({ do: `${M}_choose("ambience", "")` });
  check((await gm.see("m.dm.view.mix == null")), "None twice: what plays goes on");
  await click(M + "_silence");
  check(JSON.stringify(await gm.see("m.dm.view.mix")) === "[]", "... or silence");
  await gm.press("Take over what plays now");
  await wait(200);
  check((await gm.see("m.dm.view.mix.size()")) >= 2, "Take over what plays now");
  await until(() => gm.see("m.dm.save_pending == '' and not m.dm.unsaved"), "the scene is saved", 15);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  { const mix = await gm.see("m.dm.view.mix");
    const saved = () => [...files].filter(([f]) => f.endsWith("hall.json")).map(([, b]) => JSON.stringify(JSON.parse(b).mix)).join();
    await gm.ask({ do: `${M}_choose("music", ${M}lists.filter(func(l): return l["name"] == "Tavern")[0]["id"])` });
    await until(() => saved().includes('"Tavern"'), "a playlist chosen for the scene in Play mode is saved with it", 15);
    await gm.ask({ do: `m.dm.view.mix = ${JSON.stringify(mix)}; ${M}sync_scene()` }); }

  // ---------- Combat music ----------
  await quiet();
  await newList("music", "Battle");
  await addSounds(["02 Flute", "10 Harp"]);
  await until(() => list("Battle").sounds.length === 2, "sounds of one playlist in another too", 5);
  await gm.press("Add picked playlist to all fights");
  await until(() => list("3D Combat")?.getFlag("foundry3d", "combat").list.length === 2, "the playlist is the music for fights", 5);
  await open("Tavern");
  await playTrack("01 Drums", "Tavern");
  await play("Cave");
  await until(async () => (await heard()) === "01 Drums,Dripping cave,Drone,Low hum", "music and ambience before the fight", 5);
  const fight = (on) => bot.run(`battle = ${on ? '"hall"' : null}; music.run("fight", { on: ${on}, own: null, same: false })`);
  const script = (a) => bot.run(`stateNow("hall").musicBefore ??= music.run("now"); scriptMusic(${JSON.stringify(a)}, "hall")`);
  await fight(true);
  await until(async () => { const h = (await heard()).split(","); return h.length === 4 && !h.includes("01 Drums") && h.includes("Drone"); }, "a fight: its music in place of the music, the ambience goes on", 6);
  await fight(false);
  await until(async () => (await heard()) === "01 Drums,Dripping cave,Drone,Low hum", "after it the music from before is back", 6);
  await fight(true);
  await wait(800);
  await script({ what: "play", layer: "music", name: "01 Drums" });
  await until(async () => (await heard()).split(",").includes("01 Drums"), "a script plays its own music in the fight", 5);
  await bot.run(`resetTriggers(stateNow("hall"))`);
  await until(async () => { const h = (await heard()).split(","); return !h.includes("01 Drums") && (h.includes("02 Flute") || h.includes("10 Harp")); }, "Reset all triggers brings the music for fights back", 6);
  await fight(false);
  // Stop all just before the end of a track, and while a playlist goes on to its next one.
  Object.assign(lengths, { "10 Harp.ogg": 5, "02 Flute.ogg": 5 });
  await quiet();
  await fight(true);
  await until(async () => (await heard()) !== "", "a fight's music", 5);
  await wait(3300);
  await gm.press("■ Stop all");
  await wait(3000);
  check((await heard()) === "" && !game.playlists.some((p) => p.sounds.some((s) => s.playing)), "Stop all in the last seconds of a fight's track: no next one comes " + (await heard()));
  await fight(false);
  await wait(500);
  check((await heard()) === "", "... nor after the fight " + (await heard()));
  await bot.run(`fights.set("hall", { scene: "hall", order: [], out: new Set(), asking: new Set(), waiting: [] }); combatMusic()`);
  await wait(1200);
  check((await heard()) === "", "a new fight starts no music either " + (await heard()));
  await gm.press("Scene and trigger sounds back on");
  await until(async () => /Flute|Harp/.test(await heard()), "... until the sounds are back on", 4);
  await bot.run(`fights.delete("hall"); combatMusic()`);
  await quiet();
  lengths["10 Harp.ogg"] = 1.5;
  slow = 700;
  await play("Battle");
  await until(() => list("Battle").sounds.some((s) => s.playing), "(a playlist plays)", 5);
  await until(() => list("Battle").busy, "(it goes on to its next track)", 9);
  await gm.press("■ Stop all");
  await wait(5000);
  check(!list("Battle").sounds.some((s) => s.playing) && (await heard()) === "", "Stop all while a playlist goes on to its next track: that one doesn't come " + (await heard()));
  slow = 0;
  await gm.press("Scene and trigger sounds back on");
  await script({ what: "play", layer: "music", name: "Battle" });
  await until(async () => (await heard()).split(",").some((h) => h === "02 Flute" || h === "10 Harp"), "a script can play a whole playlist", 5);
  await quiet();

  // ---------- Players in two scenes ----------
  files.set("attic.json", files.get("hall.json"));
  files.set("worlds/w/foundry3d-scenes/attic.json", files.get("hall.json"));
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "attic", who: ["p2"] }, "gm");
  await until(() => ann.see("m.load_name == 'attic' and m.load_state == ''"), "Ann alone is sent to the attic", 20);
  await ann.ask({ do: "m.settings.set_value('vol_ambient', 100.0)" });
  Object.assign(lengths, { "10 Harp.ogg": 90, "02 Flute.ogg": 90 });
  bot.message({ from: "gm", to: "bot", type: "music-do", what: "play", id: tid("10 Harp", "Tavern") }, "gm");
  await until(async () => (await heard()).includes("10 Harp"), "what the GM plays while looking at the hall is heard there", 5);
  await wait(500);
  check(!(await heard(ann)).includes("10 Harp"), "... and not in the attic: " + (await heard(ann)));
  await bot.run(`scriptMusic({ what: "play", layer: "ambience", name: "Dripping cave" }, "attic")`);
  await until(async () => (await heard(ann)).includes("Dripping cave"), "a script in the attic plays there", 5);
  check((await heard()) === "10 Harp", "... and the harp goes on in the hall: " + (await heard()));
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "attic" }, "gm");
  await until(async () => (await mike.see("m.load_name")) === "attic" && (await heard()) === (await heard(ann)), "together again they hear the same", 20);
  bot.message({ from: "gm", to: "bot", type: "scene-show", name: "hall" }, "gm");
  await until(async () => (await mike.see("m.load_name == 'hall' and m.load_state == ''")), "back in the hall", 20);
  await quiet();

  // ---------- Delete; errors ----------
  await open("Battle");
  await gm.press("Delete this playlist...");
  await wait(300);
  check(await gm.see(M + "_ask.visible"), "Delete asks first");
  await gm.ask({ do: M + "_ask.confirmed.emit()" });
  await gm.ask({ do: M + "_ask.hide()" });
  await until(() => !list("Battle"), "... and then deletes it", 4);
  check(files.has("foundry3d-sounds/02 Flute.ogg"), "the files stay");
  check(!errors().length, "still no error " + errors().join(" / "));
  const real = Playlist.prototype.update;
  Playlist.prototype.update = async () => { throw new Error("TypeError: Cannot read properties of undefined\n    at foundry.mjs:1"); };
  await play("Tavern");
  await until(async () => (await said()).startsWith("Error: Foundry couldn't do that"), "an error of Foundry's own is a plain sentence for the GM", 4);
  check(!(await said()).includes("TypeError"), "... and nothing else: " + (await said()));
  Playlist.prototype.update = real;

  // ---------- Sounds for the scene and for triggers ----------
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.dm._set_tool('sound')" });
  await wait(300);
  const choices = await gm.see("range(m.dm.fx_panel.sound.item_count).map(func(i): return m.dm.fx_panel.sound.get_item_metadata(i))");
  check(choices.includes("foundry3d-sounds/01 Drums.ogg") && choices.includes("wind"), "the Sound tool lists the uploaded files beside the game's own");
  fs.copyFileSync(own("bell.ogg"), path.join(tmp, "Gong.ogg"));
  fs.copyFileSync(own("chime.ogg"), path.join(tmp, "Tink.ogg"));
  await gm.ask({ do: `m.dm.uploader.add("sound", ["${tmp}/Gong.ogg", "${tmp}/Tink.ogg"], {"tool": true})` });
  await until(() => gm.see("m.dm.fx_panel._sound() == 'foundry3d-sounds/Gong.ogg' and not m.dm.uploader.busy()"), "several sent from the Sound tool: the first is picked", 20);
  await gm.ask({ do: "m.dm._set_tool('trigger')" });
  for (const [kind, want] of [["SOUND", "SOUND foundry3d-sounds/"], ["MUSIC", "MUSIC \""], ["AMBIENCE", "AMBIENCE \""]]) {
    await gm.ask({ do: `for i in m.dm.trigger_templates.size(): if m.dm.trigger_templates[i].begins_with("${kind} ") and not m.dm.trigger_templates[i].contains("STOP"): m.dm.template_list.select(i); m.dm._on_template(i)` });
    if (kind === "SOUND") {
      await gm.ask({ do: `m.dm._on_template(m.dm.template_list.selected, "foundry3d-sounds/01 Drums.ogg")` });
      check(await gm.see("m.dm.template_sound.visible and m.dm.template_upload.visible"), "a SOUND line offers the sounds and to send more");
    }
    const line = await gm.see("m.dm.template_line.text");
    check(line.startsWith(want), `a ${kind} line names one: ${line}`);
    await gm.ask({ do: `m.dm.send.call({"type": "logic-check", "checkpoints": [], "name": "T", "script": "WHEN player ENTERS\\n" + m.dm.template_line.text})` });
    await until(() => relay.some((r) => r.d.type === "logic-checked" && !r.d.seen && (r.d.seen = 1) && !(r.d.errors || []).length), "... which the rules bot understands", 4);
  }
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  for (const [w, h] of [[1280, 720], [1024, 600]]) {
    await unfold(false);
    await gm.ask({ size: [w, h] });
    await gm.ask({ do: "m.panels.open_window('dm.music')" });
    await wait(400);
    await gm.shot(`music-${w}`);
    await unfold();
    await gm.shot(`music-${w}-b`);
  }

  for (const g of Object.values(games)) g.quit();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(problems() ? `MUSIC CHECK: ${problems()} problem(s)` : "MUSIC CHECK: all right");
  process.exit(problems() ? 1 : 0);
})();
