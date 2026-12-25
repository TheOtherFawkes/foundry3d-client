// Music and ambience for everyone, built on Foundry's own playlists: what plays
// in Foundry is what plays in the game, whoever started it. The rules bot's
// Foundry tab watches the playlists (install, below) and tells this script what
// changed; clients get the sounds that play now ("mix") and play them
// themselves (client/mix_player.gd). The GM's mixer is client/sound_mixer.gd.
//
// Playlists are Foundry's, with its own ways of playing them (WAYS): any number play at once.
// In an "order" or "shuffle" list one track plays at a time; Foundry goes on to the next.
//
// A sound's layer is Foundry's audio channel: "music" is music, everything else
// is ambience. Fade times: a sound's own one in Foundry, else its playlist's, else
// the GM's usual one (kept in Foundry with the rules bot's user); the fading itself is
// done by mix_player.gd. Trigger scripts and macros: parseMusic, below.
//
// Volumes: a track's own (Foundry's), times its playlist's (flag "level" of the playlist), times the
// GM's volume for everyone per layer (levels: flag of the rules bot's user), times what each player
// sets on their own computer. While the GM moves a slider, players get it straight from
// here (level); Foundry gets it when the slider rests: a write takes far longer than a step of a slider.
//
// Combat music: a list of tracks {mode, list: [{id, s, n, v}]} (cleanCombat), one for the world
// (kept as a flag of the playlist "3D Combat", with on: the GM's switch) and scenes can have
// their own (scene key "combat"). bot.js says when a fight is on (does.fight); steer and next
// play it. The tracks play from copies in "3D Combat", so that no other playlist's own order
// gets in the way. Anyone who changes the music meanwhile has it their way until the fight ends.
//
// Groups in different scenes: a sound that plays can be for some scenes only (`w`: their names, none =
// everybody hears it). A change made for one scene (arg.where = { here, others: the other scenes that
// players are on }) leaves alone what the others hear. Foundry knows nothing of it: there it just plays.

const USUAL_FADE = 2; // seconds, until the GM sets another
const REST = 400;     // ms without a step of a volume slider, then Foundry gets it

// Runs inside the Foundry tab: window.f3dMusic does the work there. __f3dMusic
// (exposed by start) gets {changed: [entry], gone: [id]} after every change.
function install() {
  // This tab makes no sound, so Foundry's own player has nothing to do here. Left alone it fails: a
  // page nobody has clicked in may not play, and Foundry's error (_createSound) comes in the middle of an
  // update, so neither the hooks below nor the changes after it would come.
  Object.assign(CONFIG.PlaylistSound.documentClass.prototype, { sync() {}, _createSound() { return null; }, async load() {} });
  const say = (text) => new Error("F3D: " + text); // for the GM to read (Music.run)
  const layerOf = (s) => ((s.channel || s.parent.channel) === "music" ? "music" : "ambience");
  const idOf = (s) => s.parent.id + "." + s.id;
  const plain = (p) => {
    let out = String(p || "");
    try { out = decodeURI(out); } catch { /* not encoded */ }
    return out.replace(/^\/+/, "");
  };
  const started = new Map(); // id -> when it would have begun to be where it is now (ms)
  const timers = new Map();  // id -> timer at the end of a sound that doesn't loop
  let known = new Map();     // id -> [entry as text, entry]
  let busy = 0;              // changes still being written: one report afterwards
  let wait = null;
  let told = "";             // the world's combat music as last reported, as text
  let toldLists = "";        // the same for the playlists
  const heard = new Map();   // id -> the scenes it plays for (missing = everywhere)
  let fades = {};            // id -> how fast the changes not yet reported go, in seconds (null = the sound's own time)

  const sounds = () => game.playlists.contents.flatMap((p) => p.sounds.contents);
  const find = (id) => {
    const [p, s] = String(id || "").split(".");
    return game.playlists.get(p)?.sounds.get(s) || null;
  };
  const combatList = () => game.playlists.find((p) => p.getFlag("foundry3d", "combat")) || null;
  const isCombat = (s) => !!s.parent.getFlag("foundry3d", "combat");
  const world = () => combatList()?.getFlag("foundry3d", "combat") || { on: true, mode: "shuffle", list: [] };
  const entry = (s) => {
    const id = idOf(s);
    return { id, p: s.parent.id, path: s.path || "", name: s.name || "", list: s.parent.name || "", layer: layerOf(s), c: isCombat(s),
      v: Number(s.volume) || 0, loop: !!s.repeat, playing: !!s.playing, t0: s.playing ? started.get(id) : 0,
      w: (s.playing && heard.get(id)) || null, f: seconds(s.fade), lf: seconds(s.parent.fade) || null };
  };
  const seconds = (ms) => (Number.isFinite(ms) ? ms / 1000 : null); // null = not set in Foundry

  // ---- For one of several groups (where; without it, or with no other group, everybody is meant)
  const split = (where) => !!where?.here && where.others.length > 0;
  const hears = (s, where) => !split(where) || !heard.get(idOf(s)) || heard.get(idOf(s)).includes(where.here);
  // What to change so that `where` no longer hears a sound: it goes on if others still do.
  const less = (s, where, stop = STOP) => {
    const rest = split(where) ? (heard.get(idOf(s)) || [where.here, ...where.others]).filter((n) => n !== where.here && where.others.includes(n)) : [];
    return rest.length ? { w: rest } : stop;
  };
  // ... and so that it does. u = what else changes when it starts; one that plays for others stays as it is.
  const more = (s, where, u) => {
    if (!split(where)) return s.playing && heard.has(idOf(s)) ? { ...u, w: null } : u;
    if (!s.playing) return { ...u, w: [where.here] };
    const w = heard.get(idOf(s));
    return !w ? {} : w.includes(where.here) ? (w.length === 1 ? u : {}) : { w: [...w, where.here] };
  };

  // ---- Playlists
  const WAYS = { hand: -1, order: 0, shuffle: 1, all: 2 }; // CONST.PLAYLIST_MODES
  const wayOf = (p) => Object.keys(WAYS).find((k) => WAYS[k] === p.mode) || "order";
  const oneByOne = (p) => p.mode === 0 || p.mode === 1;
  const channelOf = (layer) => (layer === "music" ? "music" : "environment");
  // Its tracks in the order Foundry shows them.
  const tracksOf = (p) => [...p.sounds.contents].sort(p.sorting === "m" ? (a, b) => (a.sort || 0) - (b.sort || 0) : (a, b) => a.name.localeCompare(b.name, game.i18n?.lang));
  const lists = () => game.playlists.contents.filter((p) => !p.getFlag("foundry3d", "combat"));
  const list = (p) => {
    const layers = new Set(p.sounds.contents.map(layerOf));
    return { id: p.id, name: p.name || "", way: wayOf(p), ids: tracksOf(p).map(idOf), v: p.getFlag("foundry3d", "level") ?? 1,
      layer: layers.size > 1 ? "mixed" : [...layers][0] || (p.channel === "music" ? "music" : "ambience") };
  };
  const needList = (id) => {
    const p = game.playlists.get(id);
    if (!p) throw say("That playlist is no longer in Foundry.");
    return p;
  };
  // What to change for a playlist to play; from = the tracks to begin with (none: its first).
  const begin = async (p, from = [], where = null) => {
    const all = tracksOf(p), way = wayOf(p), changes = new Map();
    if (!all.length) throw say(`The playlist "${p.name}" is empty.`);
    if (way === "shuffle") await p.update({ seed: Math.floor(Math.random() * 1000) }); // another order each time
    const first = way === "shuffle" && !from.length ? p.sounds.get(p.playbackOrder[0]) || all[0] : all[0];
    const on = way === "all" ? all : way === "hand" && from.length ? from : [from[0] || first];
    for (const s of all) {
      const u = on.includes(s) ? { ...more(s, where, s.playing ? {} : START) } : s.playing && oneByOne(p) ? { ...STOP } : {};
      const loop = s.getFlag("foundry3d", "loop"); // as it was before a scene's mix changed it
      if (oneByOne(p) && typeof loop === "boolean") Object.assign(u, { repeat: loop, flags: { foundry3d: { loop: null } } });
      if (Object.keys(u).length) changes.set(s, u);
    }
    return changes;
  };
  // The files that come next, so that clients have them in time.
  const nexts = () => lists().filter(oneByOne).flatMap((p) => {
    const s = p.sounds.contents.find((o) => o.playing && !o.repeat);
    if (!s) return [];
    const ids = p.mode === 1 ? p.playbackOrder : tracksOf(p).map((o) => o.id);
    const n = p.sounds.get(ids[(ids.indexOf(s.id) + 1) % ids.length]);
    return n && n !== s ? [n.path] : [];
  });

  // How long a sound file is, in seconds (0 = unknown or endless, -1 = it can't be played).
  const lengthOf = (path) => new Promise((done) => {
    const a = new Audio();
    const stop = (v) => { a.removeAttribute("src"); done(v); };
    a.preload = "metadata";
    a.muted = true;
    a.onloadedmetadata = () => stop(Number.isFinite(a.duration) ? a.duration : 0);
    a.onerror = () => done(-1);
    a.src = /^[a-z]+:/i.test(path) ? path : foundry.utils.getRoute(path);
  });

  // A sound that doesn't loop ends: Foundry's playlist goes on to its next one.
  // Foundry does that where the sound is heard, and this tab plays nothing. A
  // moment late, so a GM's open Foundry window comes first.
  const watchEnd = async (s, looped) => {
    const id = idOf(s), t0 = started.get(id);
    const len = await lengthOf(s.path);
    const current = () => find(id) === s && s.playing && started.get(id) === t0;
    if (!current()) return;
    if (st && st.cur === id) { watchTrack(s, len, looped); return; }
    if (len <= 0) return;
    const at = (Date.now() - t0) / 1000;
    const left = len - (looped ? at % len : at); // a loop that was switched off plays to its end
    clearTimeout(timers.get(id));
    timers.set(id, setTimeout(() => inLine(async () => { // in line: a Stop that comes meanwhile stops the next one too
      if (!current() || s.repeat) return;
      busy++;
      try {
        if (typeof s.parent._onSoundEnd === "function") await s.parent._onSoundEnd(s);
        else await write(new Map([[s, { playing: false, pausedTime: null }]]));
        if (current()) started.set(id, Date.now()); // the playlist plays the same one again
      } catch (e) {
        console.warn("foundry3d | a sound's end failed", e);
      } finally {
        busy--;
        look();
      }
    })(), Math.max(0, left * 1000) + 1500));
  };

  // Compares the playlists with what was last reported.
  const scan = () => {
    wait = null;
    if (busy) return;
    const now = new Map(), changed = [];
    // The next track of a playlist is for whoever heard the one before.
    for (const s of sounds()) {
      if (!s.playing || known.get(idOf(s))?.[1].playing || heard.has(idOf(s)) || !oneByOne(s.parent)) continue;
      const was = s.parent.sounds.contents.map((o) => (o.playing ? null : known.get(idOf(o))?.[1])).find((e) => e?.playing && e.w);
      if (was) heard.set(idOf(s), was.w);
    }
    for (const s of sounds()) {
      const id = idOf(s);
      if (!s.playing) {
        started.delete(id);
        heard.delete(id);
      } else if (!started.has(id)) started.set(id, Date.now() - (Number(s.pausedTime) || 0) * 1000);
      const e = entry(s), text = JSON.stringify(e), was = known.get(id);
      now.set(id, [text, e]);
      if (was && was[0] === text) continue;
      changed.push(e);
      const old = was ? was[1] : {};
      if (e.playing && !e.loop && (old.t0 !== e.t0 || old.loop || old.path !== e.path)) watchEnd(s, !!old.playing && old.loop);
    }
    judge();
    const gone = [...known.keys()].filter((id) => !now.has(id));
    for (const id of gone) started.delete(id);
    known = now;
    const combat = JSON.stringify(world()), soon = [st && st.soon, ...nexts()].filter(Boolean);
    const all = lists().map(list), text = JSON.stringify(all);
    if (changed.length || gone.length || combat !== told || text !== toldLists) window.__f3dMusic({ changed, gone, fades, combat: world(), soon, lists: all });
    told = combat;
    toldLists = text;
    fades = {};
  };
  const look = () => { if (!wait && !busy) wait = setTimeout(scan, 20); };

  // Writes changes ({sound: fields}), one update per playlist. fade: see fades.
  const write = async (changes, fade = null) => {
    const lists = new Map();
    if (st && !moving && changes.get(find(st.cur))?.playing === false) st.stopped = true; // however near its end it was (judge)
    for (const [s, { w, ...u }] of changes) {
      fades[idOf(s)] = fade;
      if (w) heard.set(idOf(s), w);
      else if (w === null || u.playing) heard.delete(idOf(s));
      if (w !== undefined && !Object.keys(u).length) continue;
      if (!lists.has(s.parent)) lists.set(s.parent, []);
      lists.get(s.parent).push({ _id: s.id, ...u });
    }
    busy++;
    let wrong = null; // one that fails doesn't keep the others from starting
    for (const [p, list] of lists) {
      const playing = p.sounds.contents.some((s) => changes.get(s)?.playing ?? s.playing);
      await p.update({ playing, sounds: list }).catch((e) => { wrong = e; });
    }
    busy--;
    look();
    if (wrong) throw wrong;
  };

  const LISTS = { music: ["3D Music", "music"], ambience: ["3D Ambience", "environment"] };
  // A sound file in Foundry's playlists: the one that is there, else a new one in the game's own playlist.
  // list = the playlist it goes in, whatever others have it.
  const add = async ({ path, name, layer, v, list: into }) => {
    const want = plain(path);
    if (!want) throw say("No sound file given.");
    if (into) {
      const p = needList(into), there = p.sounds.contents.find((s) => plain(s.path) === want);
      return there || (await put(p, [{ name: String(name || want.split("/").pop().replace(/\.\w+$/, "")), path: want, volume: Number.isFinite(v) ? v : 0.35 }]))[0];
    }
    const kind = layer === "music" ? "music" : "ambience";
    const all = sounds().filter((s) => plain(s.path) === want && !isCombat(s));
    const there = all.find((s) => layerOf(s) === kind) || all[0];
    if (there) return there;
    const [title, channel] = LISTS[kind];
    let p = game.playlists.find((q) => q.getFlag("foundry3d", "layer") === kind);
    if (!p) {
      p = await Playlist.create({ name: title, channel, mode: CONST.PLAYLIST_MODES.DISABLED, flags: { foundry3d: { layer: kind } } });
    }
    const [s] = await p.createEmbeddedDocuments("PlaylistSound", [{
      name: String(name || want.split("/").pop().replace(/\.\w+$/, "")), path: want, channel, repeat: true,
      volume: Number.isFinite(v) ? v : 0.35,
    }]);
    if (!s) throw say("Foundry didn't take that sound file.");
    return s;
  };

  // New tracks at the end of a playlist. They loop unless the next one is to follow.
  const put = async (p, tracks) => {
    const layer = list(p).layer, last = Math.max(0, ...p.sounds.contents.map((s) => s.sort || 0));
    const made = await p.createEmbeddedDocuments("PlaylistSound", tracks.map((o, i) => ({ repeat: !oneByOne(p),
      channel: layer === "mixed" ? p.channel : channelOf(layer), sort: last + (i + 1) * 100000, ...o })));
    if (made.length < tracks.length) throw say("Foundry didn't take that sound file.");
    return made;
  };

  const START = { playing: true, pausedTime: null }, STOP = { playing: false, pausedTime: null };
  // For scripts: starting a music track stops the other music; ambience adds up.
  const start = async (s, { fade, v, where } = {}) => {
    const changes = oneByOne(s.parent) && !s.playing ? await begin(s.parent, [s], where) : new Map();
    if (layerOf(s) === "music") for (const o of sounds()) if (o !== s && o.playing && hears(o, where) && layerOf(o) === "music") changes.set(o, less(o, where));
    const u = { ...changes.get(s), ...more(s, where, { ...(s.playing ? {} : START), ...(Number.isFinite(v) && v !== s.volume ? { volume: v } : {}) }) };
    if (Object.keys(u).length) changes.set(s, u);
    await write(changes, fade);
  };

  // The sounds a script means by a name; those of the layer it asked for if there are any.
  const named = ({ name, list, layer }) => {
    const low = (x) => String(x || "").trim().toLowerCase();
    const all = sounds().filter((s) => low(s.name) === low(name) && (list || !isCombat(s)) && (!list || low(s.parent.name) === low(list)));
    const best = all.filter((s) => layerOf(s) === layer);
    return best.length ? best : all;
  };
  const namedList = ({ name, list }) => (list ? null : lists().find((p) => p.name.trim().toLowerCase() === String(name || "").trim().toLowerCase()) || null);

  // ---- Combat music
  let war = null; // a fight is on: {own: the scene's own list or null}
  let st = null;  // while the soundtrack has the music: {back: ids of the music it took the place of, cur: id
                  // of the track, order: paths still to come, last, soon, begun, seen, fails, len,
                  // done: played through once, stopped: somebody stopped its track here, gone: who chose other music, "script" or "someone"}
  let moving = false; // it is changing the music itself
  let endTimer = null;
  const LEAD = 0.05;
  const setNow = () => (war && war.own) || world();
  const tracks = () => setNow().list.filter((m) => /\.(ogg|mp3|wav)([?#].*)?$/i.test(m.s)); // what the game can play
  const keepBack = (back) => combatList()?.setFlag("foundry3d", "fight", back);

  // Somebody started or stopped music during the fight: they have it their way.
  const judge = () => {
    if (!st || st.gone || moving) return;
    const s = find(st.cur);
    const other = sounds().some((o) => o !== s && o.playing && layerOf(o) === "music" && hears(o, war?.where));
    if (!other && (st.done || (s && s.playing))) return;
    if (!other && !st.stopped && s && !s.repeat && st.len > 0 && (Date.now() - st.t0) / 1000 > st.len - 2) { goOn(); return; } // it ended in the GM's Foundry window
    st.gone = st.scripted ? "script" : "someone";
    st.cur = null;
    st.soon = "";
    clearTimeout(endTimer);
    inLine(async () => {
      await keepBack(null);
      if (s && s.playing) await write(new Map([[s, STOP]]));
    })();
  };

  // The end of a track: the next one comes in while it fades out.
  const watchTrack = (s, len, looped) => {
    const t0 = started.get(idOf(s));
    st.len = len;
    st.t0 = t0;
    if (len > 0) st.fails = 0;
    clearTimeout(endTimer);
    if (!len) return;
    const own = s.fade ?? s.parent.fade;
    const last = setNow().mode === "once" && !st.order.length; // it may end by itself
    const lead = len < 0 || last ? 0 : Math.min((own ?? usual() * 1000) / 1000, len / 2) + LEAD;
    const at = (Date.now() - t0) / 1000;
    const wait = len < 0 ? 1000 : Math.max(0, len - lead - (looped ? at % len : at)) * 1000;
    if (len < 0) st.fails++;
    endTimer = setTimeout(() => { if (st && st.cur === idOf(s) && started.get(st.cur) === t0 && !s.repeat) goOn(); }, wait);
  };
  const goOn = () => inLine(next)().catch((e) => console.warn("foundry3d | combat music", e));
  const usual = () => game.user.getFlag("foundry3d", "fade") ?? window.f3dUsualFade;

  const fill = (first) => {
    const all = tracks().map((m) => plain(m.s)), mode = setNow().mode;
    if (mode === "one") return all.slice(0, 1);
    if (mode === "once" && !first) return [];
    if (mode === "shuffle") {
      for (let i = all.length - 1; i > 0; i--) {
        const k = Math.floor(Math.random() * (i + 1));
        [all[i], all[k]] = [all[k], all[i]];
      }
      if (all.length > 1 && all[0] === st.last) all.push(all.shift()); // not the same one twice in a row
    }
    return all;
  };

  // The copy of a track in "3D Combat" that plays.
  const copyOf = async (m) => {
    const p = combatList() || await makeCombatList();
    const there = p.sounds.contents.find((s) => plain(s.path) === plain(m.s));
    if (there) return there;
    return (await p.createEmbeddedDocuments("PlaylistSound", [{ name: m.n || plain(m.s).split("/").pop().replace(/\.\w+$/, ""),
      path: m.s, channel: "music", repeat: false, volume: Math.min(1, m.v) }]))[0];
  };
  const makeCombatList = () => Playlist.create({ name: "3D Combat", channel: "music", mode: CONST.PLAYLIST_MODES.DISABLED,
    description: "Made by the 3D game, which plays its combat music from here. Choose the tracks in the game's Music window.",
    flags: { foundry3d: { combat: { on: true, mode: "shuffle", list: [] } } } });

  // The next track, in place of whatever music plays.
  const next = async () => {
    if (!war || !st || st.gone) return;
    moving = true;
    try {
      const known = new Map(tracks().map((m) => [plain(m.s), m]));
      const take = () => {
        st.order = st.order.filter((k) => known.has(k));
        if (!st.order.length) st.order = fill();
        return st.order.shift();
      };
      const key = st.fails >= known.size && st.fails ? undefined : take(); // none of them can be played
      const old = find(st.cur);
      const changes = new Map();
      if (key === undefined) {
        st.cur = null;
        st.done = true;
        st.soon = "";
        if (old && old.playing) changes.set(old, STOP);
        await write(changes);
        return;
      }
      const m = known.get(key), s = await copyOf(m), id = idOf(s);
      const u = { ...START, repeat: setNow().mode === "one" || (setNow().mode !== "once" && known.size === 1) };
      if (!st.seen.has(key)) {
        const from = find(m.id);
        Object.assign(u, { volume: Math.max(0, Math.min(1, m.v)), fade: from ? from.fade ?? from.parent.fade ?? null : null });
        st.seen.add(key);
      }
      for (const o of sounds()) {
        if (o === s || !o.playing || layerOf(o) !== "music" || !hears(o, war.where)) continue;
        if (st.begun) { changes.set(o, less(o, war.where)); continue; }
        // The first track: the music it takes the place of goes on from here afterwards.
        const len = await lengthOf(o.path), at = Math.max(0, (Date.now() - started.get(idOf(o))) / 1000);
        changes.set(o, less(o, war.where, { playing: false, pausedTime: len > 0 ? at % len : at }));
        st.back.push(idOf(o));
      }
      if (!st.begun) await keepBack(st.back);
      if (s.playing) started.set(id, Date.now()); // the same one again, from its beginning
      changes.set(s, { ...u, w: split(war.where) ? [war.where.here] : null });
      st.begun = true;
      st.done = false;
      st.cur = id;
      st.len = 0;
      st.last = key;
      if (!st.order.length) st.order = fill();
      st.soon = known.get(st.order[0])?.s || "";
      await write(changes);
    } finally {
      moving = false;
      look();
    }
  };

  // The fight, or the soundtrack in it, is over: the music from before comes back.
  const finish = async (ids) => {
    clearTimeout(endTimer);
    const back = st ? (st.gone ? null : st.back) : ids, where = st?.where;
    st = null;
    if (!back) return;
    const changes = new Map();
    for (const s of combatList()?.sounds.contents || []) if (s.playing) changes.set(s, STOP);
    for (const s of back.map(find)) if (s) changes.set(s, more(s, where, s.playing ? {} : { playing: true }));
    await write(changes);
    await keepBack(null);
  };

  const fresh = () => ({ back: [], cur: null, last: "", begun: false, fails: 0, seen: new Set() });
  const remember = () => {
    st.mode = setNow().mode;
    st.paths = tracks().map((m) => plain(m.s));
    st.text = JSON.stringify([st.mode, st.paths]);
  };

  // Brings the soundtrack in line with the fight and the lists.
  const steer = async (anew) => {
    if (!war || !world().on || !tracks().length) return finish();
    if (st) st.where = war.where; // others may have come or gone
    if (st && st.gone) return;
    if (!st || anew) {
      st = st || fresh();
      st.where = war.where;
      st.order = fill(true);
      st.fails = 0;
      remember();
      return next();
    }
    st.seen.clear(); // the volumes of the list count again
    const mode = setNow().mode, paths = tracks().map((m) => plain(m.s)), text = JSON.stringify([mode, paths]);
    if (text !== st.text) { // what comes after this track
      const after = paths.slice(paths.indexOf(st.last) + 1);
      if (mode === "loop") st.order = [...after, ...paths.slice(0, paths.length - after.length)];
      else if (mode === "once") st.order = after;
      else if (mode === "shuffle" && st.mode === mode) st.order = [...st.order, ...paths.filter((k) => !st.paths.includes(k))];
      else st.order = fill();
      remember();
      st.soon = tracks().find((m) => plain(m.s) === st.order[0])?.s || "";
      if (mode === "one" && st.last !== paths[0]) return next();
    }
    if (st.done) return mode === "once" ? undefined : next();
    const s = find(st.cur), m = s && tracks().find((k) => plain(k.s) === plain(s.path));
    if (!m) return; // taken off the list: it plays to its end
    const repeat = setNow().mode === "one" || (setNow().mode !== "once" && tracks().length === 1), volume = Math.min(1, m.v);
    if (!!s.repeat !== repeat || s.volume !== volume) await write(new Map([[s, { repeat, volume }]]));
  };

  const need = (id) => {
    const s = find(id);
    if (!s) throw say("That sound is no longer in Foundry's playlists.");
    return s;
  };

  // One after the other: two changes at once would both go by what played before.
  let line = Promise.resolve();
  const inLine = (f) => (arg) => (line = line.catch(() => {}).then(() => f(arg)).finally(look));

  // A script changes the music of a fight: resetting the triggers brings the soundtrack back.
  const byScript = (layer) => { if (layer === "music" && st && !st.gone) st.scripted = true; };

  const does = {
    // One track. In a playlist that plays one by one it takes the place of the one that plays there.
    play: async ({ id, where }) => {
      const s = need(id);
      await write(oneByOne(s.parent) ? await begin(s.parent, [s], where) : new Map([[s, more(s, where, s.playing ? {} : START)]]));
    },
    stop: ({ id }) => write(new Map([[need(id), STOP]])),
    stopAll: () => write(new Map(sounds().filter((s) => s.playing).map((s) => [s, STOP])), 0.3),
    // Whole playlists.
    "list-play": async ({ id, with: picked = [], where }) => {
      const p = needList(id);
      await write(await begin(p, picked.map(find).filter((s) => s && s.parent === p), where));
    },
    "list-stop": ({ id }) => write(new Map(needList(id).sounds.contents.filter((s) => s.playing).map((s) => [s, STOP]))),
    "list-new": async ({ name, layer }) => {
      const p = await Playlist.create({ name: String(name || "").trim() || "New playlist", channel: channelOf(layer), sorting: "m",
        mode: layer === "music" ? WAYS.order : WAYS.all });
      look();
      return p.id;
    },
    // {name, layer, way}: those that change.
    "list-set": async ({ id, name, layer, way }) => {
      const p = needList(id), u = {}, all = p.sounds.contents, each = {};
      if (typeof name === "string" && name.trim()) u.name = name.trim();
      if (layer) u.channel = each.channel = channelOf(layer);
      if (way in WAYS && WAYS[way] !== p.mode) {
        u.mode = WAYS[way];
        // Tracks that loop would keep the next one from coming; all at once, they are meant to go on.
        if (way === "order" || way === "shuffle") each.repeat = false;
        else if (oneByOne(p) && !all.some((s) => s.repeat)) each.repeat = true;
        if ("repeat" in each) each.flags = { foundry3d: { loop: null } };
      }
      if (Object.keys(each).length) u.sounds = all.map((s) => ({ _id: s.id, ...each }));
      await p.update(u);
    },
    "list-delete": ({ id }) => needList(id).delete(),
    "list-order": ({ id, ids }) => {
      const p = needList(id), own = ids.map(find).filter((s) => s && s.parent === p);
      const all = [...own, ...tracksOf(p).filter((s) => !own.includes(s))];
      return p.update({ sorting: "m", sounds: all.map((s, i) => ({ _id: s.id, sort: (i + 1) * 100000 })) });
    },
    // The same tracks in another playlist too.
    "list-copy": async ({ id, ids }) => {
      const p = needList(id), have = new Set(p.sounds.contents.map((s) => plain(s.path)));
      const fresh = ids.map(find).filter((s) => s && !have.has(plain(s.path)) && have.add(plain(s.path)));
      if (fresh.length) await put(p, fresh.map((s) => ({ name: s.name, path: s.path, volume: s.volume, fade: s.fade ?? null })));
    },
    // Sound files that lie in Foundry, whether a playlist has them or not: [{path, name}].
    "list-add": async ({ id, files }) => {
      const p = needList(id), have = new Set(p.sounds.contents.map((s) => plain(s.path)));
      const fresh = files.map((f) => ({ name: String(f.name), path: plain(f.path), volume: 0.35 })).filter((f) => f.path && !have.has(f.path) && have.add(f.path));
      if (fresh.length) await put(p, fresh);
    },
    // Volumes that have come to rest: {tracks: {id: v}, lists: {id: v}, all: {music, ambience, effects}}.
    // Gives back those for everyone.
    levels: async ({ tracks = {}, lists: own = {}, all } = {}) => {
      for (const [id, v] of Object.entries(tracks)) if (find(id)) await does.set({ id, v });
      for (const [id, v] of Object.entries(own)) await game.playlists.get(id)?.setFlag("foundry3d", "level", v);
      if (all) await game.user.setFlag("foundry3d", "levels", all);
      return game.user.getFlag("foundry3d", "levels") || null;
    },
    remove: async ({ ids }) => {
      const from = new Map();
      for (const s of ids.map(find)) if (s) from.set(s.parent, [...(from.get(s.parent) || []), s.id]);
      for (const [p, own] of from) await p.deleteEmbeddedDocuments("PlaylistSound", own);
    },
    // A line of a script (parseMusic).
    script: async (a) => {
      const p = a.name && !named(a).length ? namedList(a) : null;
      byScript(a.layer);
      if (a.what === "stop") {
        const on = (p ? p.sounds.contents : a.name ? named(a) : sounds().filter((s) => layerOf(s) === a.layer)).filter((s) => s.playing && hears(s, a.where));
        return write(new Map(on.map((s) => [s, less(s, a.where)])), a.fade);
      }
      if (p) { // a whole playlist
        const changes = await begin(p, [], a.where);
        if (a.layer === "music") for (const o of sounds()) if (o.parent !== p && o.playing && layerOf(o) === "music" && hears(o, a.where)) changes.set(o, less(o, a.where));
        if (Number.isFinite(a.v)) for (const s of p.sounds.contents) changes.set(s, { ...changes.get(s), volume: a.v });
        return write(changes, a.fade);
      }
      let s = named(a)[0];
      if (!s && /\.(ogg|mp3|wav)$/i.test(a.name)) s = await add({ path: a.name, layer: a.layer, v: a.v });
      if (!s) throw say(`No sound or playlist named "${a.name}" in Foundry's playlists${a.list ? ` "${a.list}"` : ""}.`);
      await start(s, a);
    },
    // Where players are has changed: names = the scenes they are on. here = the only one (they are together
    // again) or the one some have just gone to, from = where from: what they heard there goes on for them
    // (its own mix comes after this).
    groups: async ({ names, here, from }) => {
      const changes = new Map();
      for (const s of sounds()) {
        if (!s.playing) continue;
        const was = heard.get(idOf(s)) || (names.length > 1 && isCombat(s) && war?.where ? [war.where.here, ...names] : null);
        if (!was) continue;
        const now = isCombat(s) && war?.where ? names.filter((n) => n === war.where.here) : names.filter((n) => was.includes(n) || (n === here && was.includes(from)));
        if (names.length < 2 && now.length) changes.set(s, { w: null });
        else if (!now.length) changes.set(s, STOP);
        else if (now.join() !== was.join()) changes.set(s, { w: now });
      }
      if (changes.size) await write(changes);
    },
    // The usual fade time; v = change it. Gives it back.
    usual: async ({ v } = {}) => {
      if (Number.isFinite(v)) await game.user.setFlag("foundry3d", "fade", Math.max(0, v));
      return game.user.getFlag("foundry3d", "fade");
    },
    set: async ({ id, v, loop, layer, fade }) => {
      const u = {};
      if (Number.isFinite(v)) u.volume = Math.max(0, Math.min(1, v)); // Foundry keeps 0 to 1
      if (typeof loop === "boolean") Object.assign(u, { repeat: loop, "flags.foundry3d.loop": null });
      if (layer) u.channel = layer === "music" ? "music" : "environment";
      if (fade !== undefined) u.fade = Number.isFinite(fade) ? Math.max(0, Math.round(fade * 1000)) : null;
      const s = need(id);
      await s.update(u);
      // The volume of the world's combat track is kept in its list.
      if (u.volume !== undefined && isCombat(s) && st && !war.own) {
        const c = world();
        await s.parent.setFlag("foundry3d", "combat", { ...c, list: c.list.map((m) => (plain(m.s) === plain(s.path) ? { ...m, v: u.volume } : m)) });
      }
    },
    add: async (o) => {
      const s = await add(o);
      if (o.play) await start(s, { where: o.where });
      look();
      return entry(s);
    },
    // The world's combat music: {on, mode, list}, those that change.
    combat: async (c) => {
      const p = combatList() || await makeCombatList();
      await p.setFlag("foundry3d", "combat", { ...world(), ...c });
      await steer();
    },
    // A fight begins, ends (on = false) or goes on in a scene (own = its own combat music); same = the lists changed.
    fight: async ({ on, own, same, where }) => {
      war = on ? { own, where } : null;
      await steer(!same);
    },
    // What plays, for a mix that brings it back later. In a fight: the music from before it, and
    // fight = combat music is on.
    now: ({ where } = {}) => {
      const fight = !!st && !st.gone && (!split(where) || st.where?.here === where.here);
      const on = sounds().filter((s) => (s.playing && !isCombat(s) && hears(s, where)) || (fight && st.back.includes(idOf(s))));
      return { fight, list: on.map((s) => ({ id: idOf(s), s: s.path || "", n: s.name || "", l: layerOf(s), v: Number(s.volume) || 0, loop: !!s.repeat })) };
    },
    // A scene's mix takes the place of everything that plays. Sounds in both go on.
    // shown = the scene was just shown: combat music goes on, and the mix's music comes after it.
    // again = combat music also comes back if other music had taken its place in this fight.
    // An entry {p, n} is a whole playlist. script = a trigger or macro asked for it.
    // where = the scene it is for, as with everything here.
    mix: async ({ list, fade, shown, again, script, where }) => {
      const mine = !split(where) || war?.where?.here === where.here; // the fight is in that scene
      if (script && mine) byScript("music");
      again = !!(again && mine && war && st && st.gone === "script" && world().on && tracks().length);
      if (again) {
        st = { ...fresh(), begun: true };
        moving = true; // until its track plays (next)
      }
      const changes = new Map(), failed = [], battle = shown && mine && st && !st.gone ? st : null, back = [];
      for (const m of list) {
        try {
          if (m.p) {
            const p = game.playlists.get(m.p) || lists().find((o) => o.name === m.n);
            if (!p) throw say("that playlist is no longer in Foundry.");
            const on = p.sounds.contents.filter((s) => s.playing);
            for (const s of on) changes.set(s, more(s, where, {}));
            if (!on.length || wayOf(p) === "all") for (const [s, u] of await begin(p, [], where)) changes.set(s, u);
            if (battle) for (const s of p.sounds.contents) {
              if (layerOf(s) !== "music" || !(changes.get(s)?.playing ?? (s.playing && changes.has(s)))) continue;
              back.push(idOf(s));
              changes.set(s, { ...changes.get(s), ...STOP });
            }
            continue;
          }
          let s = find(m.id);
          if (!s || isCombat(s) || plain(s.path) !== plain(m.s)) s = await add({ path: m.s, name: m.n, layer: m.l, v: m.v });
          const u = { volume: Math.max(0, Math.min(1, m.v)), repeat: !!m.loop };
          if (oneByOne(s.parent) && u.repeat !== s.repeat && typeof s.getFlag("foundry3d", "loop") !== "boolean") u.flags = { foundry3d: { loop: !!s.repeat } }; // its playlist has it back later (begin)
          const after = battle && layerOf(s) === "music";
          if (after) back.push(idOf(s));
          changes.set(s, after ? { ...STOP, ...u } : more(s, where, { ...(s.playing ? {} : START), ...u }));
        } catch (e) {
          console.error("foundry3d | " + e.message);
          failed.push(`${m.n || m.s}: ${e.message.startsWith("F3D: ") ? e.message.slice(5) : "Foundry couldn't start it."}`);
        }
      }
      for (const s of sounds()) if (s.playing && !changes.has(s) && hears(s, where) && !(battle && battle.cur === idOf(s))) changes.set(s, less(s, where));
      if (battle) {
        battle.back = back;
        await keepBack(back);
      }
      try {
        await write(changes, fade);
        if (again) await steer(true);
      } finally {
        moving = false;
      }
      return failed;
    },
  };
  window.f3dMusic = { list: () => ({ list: sounds().map(entry), lists: lists().map(list) }) };
  for (const k of Object.keys(does)) window.f3dMusic[k] = inLine(does[k]);

  for (const doc of ["Playlist", "PlaylistSound"]) for (const what of ["create", "update", "delete"]) Hooks.on(what + doc, look);
  // The connection to Foundry was lost and this page is a new one: everything plays on from where it is.
  const before = window.f3dBefore || {};
  const left = combatList()?.getFlag("foundry3d", "fight");
  for (const [id, w] of before.heard || []) if (find(id)?.playing) heard.set(id, w);
  for (const [id, t0] of before.started || []) if (find(id)?.playing) started.set(id, t0);
  if (before.war) {
    war = before.war;
    const s = combatList()?.sounds.contents.find((o) => o.playing);
    st = { ...fresh(), begun: true };
    if (!Array.isArray(left)) st.gone = "someone"; // somebody else's music had its way, or the fight has none
    else {
      Object.assign(st, { back: left, cur: s ? idOf(s) : null, last: s ? plain(s.path) : "", done: !s, seen: new Set(s ? [plain(s.path)] : []) });
      remember();
      const after = st.paths.slice(st.paths.indexOf(st.last) + 1);
      st.order = st.mode === "once" ? after : st.mode === "loop" ? [...after, ...st.paths.slice(0, st.paths.length - after.length)] : fill();
      st.soon = tracks().find((m) => plain(m.s) === st.order[0])?.s || "";
    }
  }
  scan();
  // The rules bot was stopped in the middle of a fight, which is over now.
  if (Array.isArray(left) && !before.war) inLine(() => finish(left))().catch((e) => console.warn("foundry3d | combat music", e));
}

class Music {
  // tell(entries, gone): something in the playlists changed; mix(): what plays changed.
  // onLevels(): the volumes for everyone changed.
  constructor({ foundry, onChange, onMix, onLevels }) {
    this.foundry = foundry;
    this.onChange = onChange;
    this.onMix = onMix;
    this.onLevels = onLevels;
    this.levels = { music: 1, ambience: 1, effects: 1 }; // for everyone, 0 to 1
    this.moving = { tracks: {}, lists: {}, all: false }; // volumes Foundry doesn't have yet
    this.rest = null;
    this.playing = new Map(); // id -> entry
    this.war = null;          // the fight there is music for: { own }, as last asked for
    this.all = new Map();     // the same for every sound in Foundry's playlists
    this.usual = USUAL_FADE;
    this.combat = { on: true, mode: "shuffle", list: [] }; // the world's combat music
    this.soon = [];           // the tracks that come next: clients fetch them ahead
    this.lists = [];          // Foundry's playlists: {id, name, layer, way, ids: its tracks in order}
  }

  // Again for every new page of Foundry's (the connection was lost): what plays goes on.
  async start(page) {
    if (this.page !== page) await page.exposeFunction("__f3dMusic", (d) => this.changes(d));
    this.page = page;
    const before = this.before = { started: [...(this.before?.started || []), ...[...this.playing.values()].map((e) => [e.id, e.t0])], war: this.war }; // (kept until one start has worked)
    before.heard = this.playing.size ? [...this.playing.values()].filter((e) => e.w).map((e) => [e.id, e.w]) : this.heard || before.heard; // (heard: from before the bot was started, bot.js)
    this.all.clear(); // Foundry's page is new, and reports everything
    this.playing.clear();
    await page.evaluate(({ v, before }) => { window.f3dUsualFade = v; window.f3dBefore = before; }, { v: USUAL_FADE, before });
    await page.evaluate(install);
    this.usual = (await this.run("usual").catch(() => null)) ?? USUAL_FADE;
    const levels = await this.run("levels").catch(() => null);
    Object.assign(this.levels, levels);
    if (levels) this.before = this.heard = null;
  }

  // A step of one of the GM's volume sliders: {track: id} or {list: id} or {all: "music" | "ambience" | "effects"}, v.
  level({ track, list, all, v }) {
    if (!Number.isFinite(v)) return;
    v = Math.max(0, Math.min(1, v)); // Foundry keeps 0 to 1
    if (all in this.levels) {
      this.levels[all] = v;
      this.moving.all = true;
      this.onLevels();
    } else if (this.all.has(track)) {
      this.moving.tracks[track] = v;
      this.all.get(track).v = v;
      if (this.playing.has(track)) this.onMix({});
    } else if (this.lists.some((l) => l.id === list)) {
      this.moving.lists[list] = v;
      this.lists.find((l) => l.id === list).v = v;
      if ([...this.playing.values()].some((e) => e.p === list)) this.onMix({});
    } else return;
    clearTimeout(this.rest);
    this.rest = setTimeout(() => this.keep(), REST);
  }

  // The sliders rest: Foundry gets what they were left at.
  async keep() {
    const { tracks, lists, all } = this.moving, was = { tracks: { ...tracks }, lists: { ...lists } };
    this.moving.all = false;
    await this.run("levels", { ...was, all: all ? { ...this.levels } : null }).catch((e) => console.warn("A volume wasn't kept: " + e.message));
    for (const k of ["tracks", "lists"]) for (const [id, v] of Object.entries(was[k])) if (this.moving[k][id] === v) delete this.moving[k][id];
  }

  changes({ changed, gone, fades = {}, combat, soon = [], lists }) {
    if (combat) this.combat = combat;
    let mix = false;
    const { tracks, lists: own } = this.moving; // the GM is just changing these
    if (lists) {
      const was = new Map(this.lists.map((l) => [l.id, l.v]));
      for (const l of lists) if (l.id in own) l.v = own[l.id];
      this.lists = lists;
      mix = [...this.playing.values()].some((e) => this.listLevel(e.p) !== (was.get(e.p) ?? 1));
    }
    this.soon = soon;
    for (const e of changed) {
      if (e.id in tracks) e.v = tracks[e.id];
      this.all.set(e.id, e);
      if (e.playing || this.playing.has(e.id)) mix = true;
      if (e.playing) this.playing.set(e.id, e);
      else this.playing.delete(e.id);
    }
    for (const id of gone) {
      this.all.delete(id);
      mix = this.playing.delete(id) || mix;
    }
    this.onChange(changed, gone);
    if (mix) this.onMix(fades);
  }

  listLevel(id) {
    return this.lists.find((l) => l.id === id)?.v ?? 1;
  }

  // The fade time the GM wants for sounds that have none in Foundry.
  async setUsual(v) {
    this.usual = (await this.run("usual", { v })) ?? USUAL_FADE;
    this.onChange([], []);
    this.onMix({});
  }

  // How a sound fades, in seconds: when it starts, when it is stopped, and into its own
  // end. The usual time leaves alone how a recording begins and ends by itself: a
  // thunderclap (ambience that plays once) starts at once, and no ending is faded.
  fadeOf({ layer, loop, f, lf }) {
    const own = f ?? lf;
    if (own !== null) return { in: own, out: own, end: own };
    return { in: loop || layer === "music" ? this.usual : 0, out: this.usual, end: 0 };
  }

  // What plays now, for the clients: at = seconds since it began. fades = how fast this
  // change goes (g: the seconds until it is as it should be; out: the same for what stops).
  // scene = where they are ("" = no scene).
  mix(fades = {}, scene = "") {
    const here = [...this.playing.values()].filter((e) => !e.w || e.w.includes(scene));
    const list = here.map((e) => {
      const { id, path, name, layer, loop, t0 } = e, v = e.v * this.listLevel(e.p);
      const fade = this.fadeOf(e);
      const m = { id, path, name, layer, v, loop, k: t0, at: Math.max(0, (Date.now() - t0) / 1000), ...fade };
      if (id in fades) {
        m.g = fades[id] ?? fade.out;
        if (fades[id] !== null) m.in = fades[id];
      }
      return m;
    });
    const out = Object.fromEntries(Object.entries(fades).filter(([id, s]) => s !== null && !here.some((e) => e.id === id)));
    return { list, out, soon: this.soon };
  }

  // Is there a sound a script line means (its name can also be a file)?
  knows(a) {
    const low = (x) => String(x || "").trim().toLowerCase();
    return /\.(ogg|mp3|wav)$/i.test(a.name) || (!a.list && this.lists.some((p) => low(p.name) === low(a.name))) || [...this.all.values()].some((e) => low(e.name) === low(a.name) && (a.list || !e.c) && (!a.list || low(e.list) === low(a.list)));
  }

  // play, stop, set {id}, list-play, list-stop, list-set {id}, stopAll and so on: see "does" above.
  // What goes wrong comes as a sentence for the GM; Foundry's own errors go to the log.
  async run(what, arg = {}) {
    try {
      const r = await this.foundry(([w, a]) => window.f3dMusic[w](a), [what, arg]);
      if (what === "fight") this.war = arg.on ? { own: arg.own, where: arg.where } : null;
      return r;
    } catch (e) {
      const own = /F3D: ([^\n]*)/.exec(e.message);
      if (own) throw new Error(own[1]);
      if (/^(Foundry did not|The rules bot|The connection)/.test(e.message)) throw e;
      console.error(`Music (${what}): ${e.message}`);
      throw new Error("Foundry couldn't do that. What it said is in rules-bot.log.");
    }
  }
}

// The lines of trigger scripts (triggers.js) and macros (macros.js) for music and ambience.
// w = the line's words [{text, quoted}].
//   MUSIC "Name" [FROM "Playlist"] [VOLUME n] [FADE s]      this track in place of the music that plays
//   AMBIENCE "Name" [FROM "Playlist"] [VOLUME n] [FADE s]   this sound as well
//   MUSIC STOP [FADE s] | AMBIENCE STOP ["Name"] [FADE s]
//   MIX SCENE [FADE s] | MIX STOP [FADE s]                  the scene's own mix | silence
// Name = a sound in Foundry's playlists, a whole playlist, or a sound file in Foundry's data folder.
// VOLUME 0 to 100, as in the Music window. Already playing: only the volume changes.
const MUSIC_WORDS = ["music", "ambience", "mix"];
function parseMusic(w) {
  const op = w[0].text.toLowerCase(), up = op.toUpperCase();
  const word = (i) => (w[i] && !w[i].quoted ? w[i].text.toLowerCase() : "");
  const how = op === "mix" ? "Write MIX SCENE or MIX STOP, then FADE seconds if you like."
    : `Write ${up} "Name" [FROM "Playlist"] [VOLUME 0-100] [FADE seconds] or ${up} STOP.`;
  const out = { op: "music", what: "play", layer: op };
  let i = 1;
  if (op === "mix") {
    if (word(1) !== "scene" && word(1) !== "stop") throw new Error(how);
    out.what = word(1) === "scene" ? "scene" : "silence";
    i = 2;
  } else if (word(1) === "stop") {
    out.what = "stop";
    i = 2;
  }
  if (op !== "mix") {
    const name = [];
    for (; i < w.length && !["from", "volume", "fade"].includes(word(i)); i++) name.push(w[i].text);
    if (name.length) out.name = name.join(" ").trim();
    if (out.what === "play" && !out.name) throw new Error(how);
  }
  const number = (k, lo, hi) => {
    const n = Number(w[k]?.text);
    if (!w[k] || !Number.isFinite(n) || n < lo || n > hi) throw new Error(how);
    return n;
  };
  for (; i < w.length; i += 2) {
    if (word(i) === "fade") out.fade = number(i + 1, 0, Infinity);
    else if (word(i) === "volume" && out.what === "play") out.v = Math.pow(number(i + 1, 0, 100) / 100, 1.5); // the curve of Foundry's own sliders
    else if (word(i) === "from" && out.name && w[i + 1]) out.list = w[i + 1].text;
    else throw new Error(how);
  }
  return out;
}

// A scene file's own mix (key "mix"; missing = the scene has none), checked.
function cleanMix(mix) {
  return mix.filter((m) => m && typeof m === "object" && ((typeof m.s === "string" && m.s) || (typeof m.p === "string" && m.p))).map((m) => (m.p ? {
    p: String(m.p), n: String(m.n || ""), l: m.l === "music" ? "music" : "ambience",
  } : {
    id: String(m.id || ""), s: m.s, n: String(m.n || ""), l: m.l === "music" ? "music" : "ambience",
    v: Number.isFinite(m.v) ? Math.max(0, Math.round(m.v * 1e4) / 1e4) : 0.35, loop: m.loop === 0 || m.loop === false ? 0 : 1,
  }));
}

// Combat music, checked: {mode, list: [{id, s, n, v}]}. mode = how the list is played: shuffle,
// loop (in order, over and over), once (in order, then silence), one (the first track, over and over).
const COMBAT_MODES = ["shuffle", "loop", "once", "one"];
function cleanCombat(c) {
  return { mode: COMBAT_MODES.includes(c.mode) ? c.mode : "shuffle",
    list: cleanMix(Array.isArray(c.list) ? c.list : []).filter((m) => m.s).map(({ id, s, n, v }) => ({ id, s, n, v })) };
}

module.exports = { Music, cleanMix, cleanCombat, parseMusic, MUSIC_WORDS };
