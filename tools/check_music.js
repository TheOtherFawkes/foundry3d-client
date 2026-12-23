// Plays with every control of the GM's Music window and listens on a player's screen whether it does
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
}
class Playlist extends Doc {
  documentName = "Playlist";
  constructor(d) { super({ mode: 0, playing: false, sorting: "a", channel: "music", fade: null, seed: null, ...d }); this.id = newId("list"); Object.defineProperty(this, "sounds", { value: new List() }); }
  static async create(d) { const p = new Playlist(d); game.playlists.push(p); Hooks.call("createPlaylist", p); return p; }
  async delete() { game.playlists.drop(this); Hooks.call("deletePlaylist", this); }
  async createEmbeddedDocuments(_t, l) { return l.map((d) => { const s = new PlaylistSound(d, this); this.sounds.push(s); Hooks.call("createPlaylistSound", s); return s; }); }
  async updateEmbeddedDocuments(_t, l) { for (const { _id, ...c } of l) { const s = this.sounds.get(_id); mix(s, spread(c)); Hooks.call("updatePlaylistSound", s, c); } }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) { const s = this.sounds.get(id); this.sounds.drop(s); Hooks.call("deletePlaylistSound", s); } }
  async update(c) {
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
    if (this.mode === 0 || this.mode === 1) {
      const o = this.playbackOrder, next = o[(o.indexOf(s.id) + 1) % o.length];
      return this.update({ sounds: this.sounds.map((x) => ({ _id: x.id, playing: x.id === next, pausedTime: null })) });
    }
    return this.update({ playing: this.sounds.some((x) => x !== s && x.playing), sounds: [{ _id: s.id, playing: false, pausedTime: null }] });
  }
}
const lengths = {}; // file name -> seconds
class Audio { set src(p) { setTimeout(() => { this.duration = lengths[decodeURIComponent(p.split("/").pop())] || 600; this.onloadedmetadata(); }, 5); } removeAttribute() {} }
const folders = new Set(["foundry3d-textures"]);
class FilePicker {
  static async browse(_s, dir) {
    if (!folders.has(dir)) throw new Error("no such folder");
    return { files: [...files.keys()].filter((f) => path.posix.dirname(f) === dir).map((f) => encodeURI(f)), dirs: [] };
  }
  static async createDirectory(_s, dir) { folders.add(dir); }
  static async upload(_s, dir, file) { await wait(80); files.set(dir + "/" + file.name, Buffer.from(await file.arrayBuffer())); return { path: dir + "/" + file.name }; }
}
Object.assign(globalThis, { Playlist, Audio, foundry: { applications: { apps: { FilePicker: { implementation: FilePicker } } } } });
globalThis.JournalEntry = class extends Doc { static async create(d) { const j = new JournalEntry({ id: newId("journal"), ...d }); game.journal.push(j); return j; } };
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

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) games[id]?.message(relay[shown].d); }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] ??= await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };
  newWorld("other");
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
  const pick = async (tree, id, o = {}) => { await gm.ask({ mouse: { at: [await row(tree, id, 1)], ...o } }); await wait(150); };
  const play = async (tree, id) => { await gm.ask({ mouse: { at: [await row(tree, id, 0)] } }); };
  // Without a screen Godot doesn't know where the mouse is while something is dragged.
  const drop = async (what, tree, at, names) => { const r = await rect(M + tree); await gm.ask({ do: `${M}${what}(Vector2(${at[0] - r[0]}, ${at[1] - r[1]}), {"tracks": ${JSON.stringify(names.map((n) => tid(n, "Tavern")))}, "list": "${key(list("Tavern"))}"})` }); };
  const key = (l) => `${l.id}`, tid = (name, l) => { const s = track(name, l); return `${s.parent.id}.${s.id}`; };
  const drag = async (expr, from, to, o = {}) => { const r = await rect(expr); const y = r[1] + r[3] / 2; await gm.ask({ mouse: { at: [[r[0] + r[2] * from, y], [r[0] + r[2] * to, y]], ...o } }); };
  const quiet = async () => { for (const p of game.playlists) for (const s of p.sounds) if (s.playing) await s.update({ playing: false }); await wait(300); };
  const near = (a, b, d = 0.03) => Math.abs(a - b) < d;
  const said = () => gm.see(M + "_said.text");

  await gm.ask({ size: [1500, 1900] });
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == ''"), "the GM has the scene open", 20);
  await gm.ask({ do: "m.panels.open_all(false)" });
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  await wait(400);
  check(await gm.see(M + "_track_tree.is_visible_in_tree()"), "the Music window is open");
  await until(async () => (await placed())[0] === true && (await rain()), "the player hears the fire in the scene and the rain");

  for (const mode of ["scene", "play"]) {
    await gm.ask({ do: `m.dm._set_edit_mode(${mode === "scene"})` });
    await gm.ask({ do: "m.panels.open_window('dm.music')" });
    await wait(300);
    const T = mode === "scene" ? "Scene mode: " : "Play mode: ";
    // ---- A new playlist
    await gm.press("New playlist");
    await until(() => !!list("New playlist"), T + "New playlist makes one in Foundry", 5);
    await until(() => gm.see(M + "_list_name.has_focus()"), "... and its name can be typed at once", 5);
    const name = mode === "scene" ? "Tavern" : "Battle";
    await gm.ask({ type: name });
    await gm.ask({ key: "Enter" });
    await until(() => !!list(name), "... which renames it", 5);
    check(list(name).mode === 0 && list(name).channel === "music", "it is music and plays in order");
    // ---- Files
    if (mode === "scene") {
      await gm.press("▶ Play Tavern");
      await until(async () => (await said()).includes("empty"), "playing an empty playlist says so", 3);
      await gm.ask({ do: `m.dm.mixer._on_dropped(PackedStringArray(["${disk}"]))` });
      await until(async () => (await gm.see(M + "_upload_lines[0]['label'].text")).startsWith("Uploading"), "a folder dropped on the window begins to upload, and the window says how far it is", 5);
      check(await gm.see(M + "_upload_lines[0]['box'].is_visible_in_tree()"), "... where the GM sees it");
      await until(() => gm.see("not m.dm.uploader.busy()"), "all of it is through", 60);
      await wait(500);
      check(order("Tavern") === "01 Drums,02 Flute,10 Harp,Drone,Ünïque Crowd" , "the good files are in the picked playlist, in order: " + order("Tavern"));
      const report = await gm.see("m.dm.uploader.report()");
      check(report.includes("03 Broken.ogg") && report.includes("5 of 6"), "the broken one is named: " + report.replace(/\n/g, " / "));
      await gm.press("OK");
      check(!(await gm.see(M + "_upload_lines[0]['box'].visible")), "OK takes the note away");
      const n = files.size;
      await gm.ask({ do: `m.dm.uploader.add("sound", ["${disk}/01 Drums.ogg", "${disk}/notes.txt"], {"list": "${key(list("Tavern"))}"})` });
      await until(() => gm.see("not m.dm.uploader.busy()"), "the same file once more, and one that is no sound", 20);
      await wait(300);
      check(files.size === n && list("Tavern").sounds.length === 5, "the same file isn't stored or listed twice");
      check((await gm.see("m.dm.uploader.report()")).includes("notes.txt"), "a file of another kind is named too");
      await gm.press("OK");
      await gm.ask({ do: "m.dm.mixer._add_files()" });
      await wait(300);
      check((await gm.see("[m.dm.uploader._dialog.file_mode, m.dm.uploader._dialog.visible]"))[0] === 1, "Add files... lets one pick many files");
      await gm.ask({ do: "m.dm.uploader._dialog.hide()" });
    } else {
      await pick("_list_tree", key(list("Tavern")));
      await pick("_track_tree", tid("02 Flute", "Tavern"));
      await pick("_track_tree", tid("10 Harp", "Tavern"), { ctrl: true });
      const at = await row("_list_tree", key(list("Battle")), 1);
      if (shots) await gm.ask({ mouse: { at: [await row("_track_tree", tid("10 Harp", "Tavern"), 1), at] } });
      else await drop("_drop_on_list", "_list_tree", at, ["02 Flute", "10 Harp"]);
      await until(() => list("Battle").sounds.length === 2, "two tracks dragged onto another playlist are in there too: " + order("Battle"), 5);
      check(list("Tavern").sounds.length === 5, "... and still where they were");
      await gm.ask({ do: `m.dm.mixer._pick_list("${key(list("Battle"))}")` });
      await wait(300);
    }
    // ---- Play and stop
    await gm.press("▶ Play " + name);
    const first = order(name).split(",")[0];
    await until(async () => (await heard()) === first, T + "Play begins with the first track, on the player's side too: " + first, 8);
    await until(() => gm.see(`${M}_live_rows.get_child_count() == 2 and ${M}_play_button.text == '■ Stop ${name}'`), "... it stands under Playing now, and the button stops it", 5);
    await gm.press("■ Stop " + name);
    await until(async () => (await heard()) === "", "... it does", 5);
    await gm.shot(`music-${mode}`);
  }

  // ---------- Several at once; Music or Ambience ----------
  await gm.press("New playlist");
  await until(() => gm.see(M + "_list_name.has_focus()"), "a third playlist", 5);
  await gm.ask({ type: "Woods" });
  await gm.ask({ key: "Enter" });
  await until(() => !!list("Woods"), "... with its name", 5);
  await gm.press("Ambience");
  await until(() => list("Woods").channel === "environment", "the Ambience switch makes it ambience", 5);
  await pick("_list_tree", key(list("Tavern")));
  await pick("_track_tree", tid("Drone", "Tavern"));
  await pick("_track_tree", tid("Ünïque Crowd", "Tavern"), { ctrl: true });
  await click(M + "_copy_button");
  await wait(200);
  const item = await gm.see(`range(${M}_copy_button.get_popup().item_count).filter(func(i): return ${M}_copy_button.get_popup().get_item_text(i) == 'Woods')`);
  await gm.ask({ do: `m.dm.mixer._copy_button.get_popup().index_pressed.emit(${item[0]})` });
  await gm.ask({ do: "m.dm.mixer._copy_button.get_popup().hide()" });
  await until(() => list("Woods").sounds.length === 2, "Copy to... puts the picked tracks in it", 5);
  check(list("Woods").sounds.every((s) => s.channel === "environment"), "... as ambience");
  await pick("_list_tree", key(list("Woods")));
  await gm.ask({ do: "m.dm.mixer._way.item_selected.emit(2)" });
  await until(() => list("Woods").mode === 2 && list("Woods").sounds.every((s) => s.repeat), "All at once: its tracks loop", 5);
  await play("_list_tree", key(list("Woods")));
  await play("_list_tree", key(list("Tavern")));
  await play("_list_tree", key(list("Battle")));
  await until(async () => (await heard()) === "01 Drums,02 Flute,Drone,Ünïque Crowd", "three playlists play at once, two of music and one of ambience: " + (await heard()), 8);
  await pick("_list_tree", key(list("Tavern")));
  await play("_track_tree", tid("10 Harp", "Tavern"));
  await until(async () => (await heard()) === "02 Flute,10 Harp,Drone,Ünïque Crowd", "the ▶ of a track takes the place of its own playlist's track only", 5);
  await gm.shot("music-many");

  // ---------- Volumes ----------
  const vol = (n, g = mike) => g.see(`m.mix_player._on.values().filter(func(c): return c['e']['name'] == '${n}')[0]['v']`);
  await pick("_track_tree", tid("10 Harp", "Tavern"));
  const before = await vol("10 Harp");
  await drag(M + "_track_slider", 0.5, 0.9, { up: false });
  await until(async () => (await vol("10 Harp")) > before + 0.2, "a volume is heard by the player while the GM still holds the slider", 3);
  const held = await vol("10 Harp");
  { const r = await rect(M + "_track_slider"); const y = r[1] + r[3] / 2; await gm.ask({ mouse: { at: [[r[0] + r[2] * 0.9, y], [r[0] + r[2] * 0.2, y]], held: true } }); }
  await until(async () => (await vol("10 Harp")) < held - 0.3, "... and further, until it is let go", 3);
  await wait(900);
  check(near(track("10 Harp", "Tavern").volume, await vol("10 Harp")), "... and Foundry keeps it");
  check(near(await vol("10 Harp", gm), await vol("10 Harp")), "... the GM hears the same loudness");
  const liveKey = `${M}_rows["live:${tid("Drone", "Woods")}"]["slider"]`;
  await drag(liveKey, 0.5, 0.95);
  await until(async () => (await vol("Drone")) > 0.75, "the sliders under Playing now do the same", 3);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.dm.builder.show_pick({'t': 'sound', 'i': 0})" });
  await gm.ask({ do: "m.dm.view.sounds[0]['v'] = 0.1" });
  await gm.ask({ do: "m.dm.mixer.sound_level(0)" });
  await until(async () => near((await mike.see("m.view.sounds[0]['v']")), 0.1) && (await mike.see("m.view.fx._players[0]['node'].volume_db")) < -15, "the volume of a sound placed in the scene reaches the player at once", 3);
  check((await placed())[0], "... and it plays on without a break");

  // ---------- Stop all ----------
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  await mike.message({ type: "trigger-sound", to: "all", from: "bot", sound: "alarm", scene: "hall" });
  await wait(100);
  const shots1 = "m.sounds.get_children().any(func(c): return c is AudioStreamPlayer and c.playing and not c.is_queued_for_deletion())";
  check(await mike.see(shots1), "a trigger's sound plays");
  await gm.press("■ Stop all");
  for (const [g, who] of [[mike, "the player"], [gm, "the GM"]])
    await until(async () => (await heard(g)) === "" && !(await placed(g)).includes(true) && !(await rain(g)) && !(await g.see(shots1)), `Stop all: ${who} hears nothing any more, no playlist, fire, rain or trigger`, 4);
  check(game.playlists.every((p) => p.sounds.every((s) => !s.playing)), "... and nothing plays in Foundry");
  const ann = await enter("p2", bot);
  await until(() => ann.see("m.joined and m.load_state == ''"), "somebody who joins now", 30);
  await wait(800);
  check(!(await placed(ann)).includes(true) && !(await rain(ann)), "... hears nothing either");
  await play("_list_tree", key(list("Tavern")));
  await until(async () => (await heard()) !== "", "a playlist can be played again right after", 5);
  check(!(await placed()).includes(true), "... while the scene stays silent");
  await gm.press("Scene sounds back on");
  await until(async () => (await placed())[0] && (await rain()) && (await placed(ann))[0], "Scene sounds back on brings the fire and the rain back for everybody", 4);
  await until(() => gm.see(`not ${M}_hush_button.visible`), "... and the button goes away", 3);
  await gm.press("■ Stop all");
  await until(async () => !(await placed()).includes(true), "silent again", 3);
  bot.message({ type: "scene-show", from: "gm", to: "bot", name: "hall" });
  await until(async () => (await placed())[0] === true, "showing a scene brings them back too", 10);
  await quiet();

  // ---------- Order, end of a track ----------
  await pick("_list_tree", key(list("Tavern")));
  { const a = await row("_track_tree", tid("10 Harp", "Tavern"), 1), b = await row("_track_tree", tid("01 Drums", "Tavern"), 1);
    if (shots) await gm.ask({ mouse: { at: [a, [b[0], b[1] - 9]] } });
    else await drop("_drop_on_tracks", "_track_tree", [b[0], b[1] - 9], ["10 Harp"]); }
  await until(() => order("Tavern").startsWith("10 Harp,01 Drums,02 Flute"), "a track dragged up comes first", 4);
  check(order("Tavern").startsWith("10 Harp,01 Drums,02 Flute"), "order now: " + order("Tavern"));
  lengths["10 Harp.ogg"] = 1.2;
  await play("_list_tree", key(list("Tavern")));
  await until(async () => (await heard()) === "10 Harp", "the playlist begins with it", 4);
  await until(async () => (await heard()).split(",").includes("01 Drums"), "at its end the next one follows by itself", 8);
  await pick("_track_tree", tid("01 Drums", "Tavern"));
  await click(M + "_track_loop");
  await until(() => track("01 Drums", "Tavern").repeat === true, "Loop is kept", 3);
  await click(M + "_track_loop");
  await until(() => track("01 Drums", "Tavern").repeat === false, "... and taken off", 3);
  await gm.ask({ do: "m.dm.mixer._way.item_selected.emit(1)" });
  await until(() => list("Tavern").mode === 1, "Shuffled is kept in Foundry", 3);
  await quiet();
  await play("_list_tree", key(list("Tavern")));
  await until(async () => (await heard()) !== "", "a shuffled playlist plays", 4);
  await quiet();
  await gm.ask({ do: "m.dm.mixer._way.item_selected.emit(3)" });
  await until(() => list("Tavern").mode === -1, "Each on its own", 3);
  await pick("_track_tree", tid("02 Flute", "Tavern"));
  await gm.press("▶ Play Tavern");
  await until(async () => (await heard()) === "02 Flute", "... plays the picked track", 4);
  await play("_track_tree", tid("01 Drums", "Tavern"));
  await until(async () => (await heard()) === "01 Drums,02 Flute", "... and others add up", 4);
  await quiet();
  await gm.ask({ do: "m.dm.mixer._way.item_selected.emit(0)" });
  await wait(300);

  // ---------- Search, Listen, Fades ----------
  await click(M + "_search");
  await gm.ask({ type: "flu" });
  await wait(200);
  check((await gm.see(M + "_track_tree.get_root().get_child_count()")) === 1, "Search finds a track by part of its name");
  await gm.ask({ do: `${M}_search.clear()` });
  await gm.ask({ do: `${M}_search.release_focus()` });
  await gm.ask({ do: `${M}_dirty = true` });
  await pick("_track_tree", tid("02 Flute", "Tavern"));
  await gm.press("Listen");
  await until(() => gm.see(M + "ear._on.size() == 1"), "Listen plays it for the GM", 4);
  check((await heard()) === "", "... and not for the player");
  await gm.press("Stop listening");
  check(await gm.see(M + "ear._on.is_empty()"), "Stop listening");
  await gm.ask({ do: "for f in m.dm.mixer._track_tree.get_parent().get_parent().find_children('*', 'FoldableContainer', true, false): f.folded = false" });
  await wait(200);
  await click(M + "_own_fade");
  await until(() => typeof track("02 Flute", "Tavern").fade === "number", "an own fade time is kept", 3);
  await gm.ask({ do: M + "_fade.value = 0" });
  await until(() => track("02 Flute", "Tavern").fade === 0, "... with its seconds", 3);
  await click(M + "_own_fade");
  await until(() => track("02 Flute", "Tavern").fade === null, "... and taken off again", 3);
  await gm.ask({ do: M + "_usual.value = 0.5" });
  await until(() => game.users[0].getFlag("foundry3d", "fade") === 0.5, "the usual fade time too", 3);

  // ---------- What starts with the scene ----------
  await click(M + "_own_mix");
  await wait(200);
  check(JSON.stringify(await gm.see("m.dm.view.mix")) === "[]", "this scene has its own mix, empty for now");
  await gm.press("Add picked playlist");
  await pick("_list_tree", key(list("Woods")));
  await pick("_track_tree", tid("Drone", "Woods"));
  await gm.press("Add picked tracks");
  await wait(200);
  check((await gm.see("m.dm.view.mix.size()")) === 2, "a playlist and a track are in it");
  await gm.press("Listen to the mix");
  await until(() => gm.see(M + "ear._on.size() == 2"), "Listen to the mix", 4);
  await gm.press("Stop listening");
  await gm.shot("music-scene-mix");
  await gm.ask({ do: "m.dm._on_show_to_players()" });
  await until(async () => (await heard()) === "10 Harp,Drone", "showing the scene starts them for the player", 15);
  const before2 = await vol("Drone");
  await gm.ask({ do: `${M}_rows["scene:1"]["slider"].value = 20` });
  await until(async () => (await vol("Drone")) < Math.min(before2, 0.15), "the mix's slider is heard while the scene is shown", 4);
  await play("_list_tree", key(list("Battle")));
  await until(async () => (await heard()).includes("02 Flute"), "something else as well", 4);
  await gm.press("Take over what plays now");
  await wait(200);
  check((await gm.see("m.dm.view.mix.size()")) === 3, "Take over what plays now has all three: " + JSON.stringify(await gm.see("m.dm.view.mix.map(func(e): return e['n'])")));
  await gm.ask({ do: M + "_scene_remove(2)" });
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await gm.ask({ do: "m.panels.open_window('dm.music')" });
  await until(() => gm.see("m.dm.save_pending == '' and not m.dm.unsaved"), "the scene is saved", 15);
  await quiet();
  await gm.press("Play the scene's mix");
  await until(async () => (await heard()).split(",").length === 2, "Play the scene's mix: " + (await heard()), 6);

  // ---------- Combat music ----------
  await quiet();
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await pick("_list_tree", key(list("Battle")));
  await gm.press("Add playlist to combat");
  await until(() => list("3D Combat")?.getFlag("foundry3d", "combat").list.length === 2, "the playlist is the world's combat music", 5);
  await pick("_list_tree", key(list("Tavern")));
  await play("_track_tree", tid("01 Drums", "Tavern"));
  await play("_list_tree", key(list("Woods")));
  await until(async () => (await heard()) === "01 Drums,Drone,Ünïque Crowd", "music and ambience before the fight", 5);
  const fight = (on) => bot.run(`battle = ${on ? '"hall"' : null}; music.run("fight", { on: ${on}, own: null, same: false })`);
  const script = (a) => bot.run(`stateNow("hall").musicBefore ??= music.run("now"); scriptMusic(${JSON.stringify(a)}, "hall")`);
  await fight(true);
  await until(async () => { const h = (await heard()).split(","); return h.length === 3 && !h.includes("01 Drums") && h.includes("Drone"); }, "a fight: combat music in place of the music, the ambience goes on", 6);
  await fight(false);
  await until(async () => (await heard()) === "01 Drums,Drone,Ünïque Crowd", "after it the music from before is back", 6);
  // A script changes the music in a fight; then the triggers are reset.
  await fight(true);
  await wait(800);
  await script({ what: "play", layer: "music", name: "01 Drums" });
  await until(async () => (await heard()).split(",").includes("01 Drums"), "a script plays its own music in the fight", 5);
  const sc = await bot.run(`resetTriggers(stateNow("hall"))`);
  await until(async () => { const h = (await heard()).split(","); return h.length === 2 && h.includes("Drone") && !h.includes("01 Drums") && (h.includes("02 Flute") || h.includes("10 Harp")); }, "Reset all triggers brings the combat music back", 6);
  if (process.env.LOG) console.log("DEBUG", await heard(), sc);
  await fight(false);
  await script({ what: "play", layer: "music", name: "Battle" });
  await until(async () => (await heard()).split(",").includes("02 Flute"), "a script can play a whole playlist", 5);
  await quiet();

  // ---------- Remove, delete ----------
  await pick("_list_tree", key(list("Tavern")));
  await pick("_track_tree", tid("Drone", "Tavern"));
  await gm.press("Remove");
  await until(() => list("Tavern").sounds.length === 4 && list("Woods").sounds.length === 2, "Remove takes a track out of this playlist only", 4);
  await gm.press("Delete...");
  await wait(300);
  check(await gm.see(M + "_ask.visible"), "Delete... asks first");
  await gm.ask({ do: M + "_ask.confirmed.emit()" });
  await gm.ask({ do: M + "_ask.hide()" });
  await until(() => !list("Tavern"), "... and then deletes it", 4);
  check(files.has("foundry3d-sounds/01 Drums.ogg"), "the files stay");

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
    await gm.ask({ do: `for i in m.dm.TRIGGER_TEMPLATES.size(): if m.dm.TRIGGER_TEMPLATES[i].begins_with("${kind} ") and not m.dm.TRIGGER_TEMPLATES[i].contains("STOP"): m.dm.template_list.select(i); m.dm._on_template(i)` });
    if (kind === "SOUND") {
      await gm.ask({ do: `m.dm._on_template(m.dm.template_list.selected, "foundry3d-sounds/01 Drums.ogg")` });
      check(await gm.see("m.dm.template_sound.visible and m.dm.template_upload.visible"), "a SOUND line offers the sounds and to send more");
    }
    const line = await gm.see("m.dm.template_line.text");
    check(line.startsWith(want), `a ${kind} line names one: ${line}`);
    await gm.ask({ do: `m.dm.send.call({"type": "logic-check", "logic": {"triggers": [{"id": "t", "name": "T", "cells": [[0, 0]], "script": "WHEN player ENTERS\\n" + m.dm.template_line.text}], "checkpoints": []}})` });
    await until(() => relay.some((r) => r.d.type === "logic-checked" && !r.d.seen && (r.d.seen = 1) && !(r.d.errors || []).length), "... which the rules bot understands", 4);
  }
  if (process.env.LOG) console.log("DEBUG", JSON.stringify(relay.filter((r) => r.d.type === "logic-checked" || r.d.type === "error").map((r) => r.d)), JSON.stringify(gm.sent.filter((d) => d.type === "logic-check")));
  for (const [w, h] of [[1280, 720], [1024, 600]]) {
    await gm.ask({ size: [w, h] });
    await gm.ask({ do: "m.panels.open_window('dm.music')" });
    await wait(400);
    await gm.shot(`music-${w}`);
    await rect(M + "_play_button");
    await gm.shot(`music-${w}-b`);
  }

  for (const g of Object.values(games)) g.quit();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(problems() ? `MUSIC CHECK: ${problems()} problem(s)` : "MUSIC CHECK: all right");
  process.exit(problems() ? 1 : 0);
})();
