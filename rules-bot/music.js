// Music and ambience for everyone. The game plays it, not Foundry: every client has the files on its own
// computer and plays them itself (client/mix_player.gd). Foundry only stores the sound files and the
// playlists. What plays is known here alone (install: on) and never written to Foundry, so an open Foundry
// window stays silent; whatever is set to play there is switched off again (still). It is kept in a file
// beside the rules bot (bot.js, music.json), so it goes on after a restart. The code that works with the
// playlists runs in the bot's Foundry tab (install) and reports every change; clients then get what plays
// now and what follows it ("mix"). The GM's window is client/sound_mixer.gd.
//
// Playlists keep Foundry's ways of playing them (WAYS): any number play at once. In an "order" or "shuffle"
// list one track plays at a time and the next follows at its end ; clients go on to it by themselves.
//
// A sound's layer is Foundry's audio channel: "music" is music, everything else
// is ambience. Fade times: a sound's own one in Foundry, else its playlist's, else
// the GM's usual one (kept in Foundry with the rules bot's user); the fading itself is
// done by mix_player.gd. Trigger scripts and macros: parseMusic, below.
//
// Volumes: client/volumes.gd says how they work together. Kept here: a track's own (Foundry's), its playlist's
// (flag "level" of the playlist), and the GM's for everyone (levels: flag of the rules bot's user). A scene's
// mix or a script can give a sound another volume or loop; that lasts while it plays and leaves its own alone. While the GM moves a slider, players get it straight from
// here (level); Foundry gets it when the slider rests: a write takes far longer than a step of a slider.
//
// Combat music: a list of tracks {mode, list: [{id, s, n, v}]} (cleanCombat), one for the world
// (kept as a flag of the playlist "3D Combat", with on: the GM's switch) and scenes can have
// their own (scene key "combat"). bot.js says when a fight is on (does.fight); steer and next
// play it. The tracks play from copies in "3D Combat", so that no other playlist's own order
// gets in the way. Anyone who changes the music meanwhile has it their way until the fight ends.
//
// The same file in the scene before and the one shown now plays on from where it is, whatever playlists
// they have it in (mix: goes; the clients too know it by its file).
//
// Groups in different scenes: a sound that plays can be for some scenes only (`w`: their names, none =
// everybody hears it). A change made for one scene (arg.where = { here, others: the other scenes that
// players are on }) leaves alone what the others hear.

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
  const kept = window.f3dBefore?.state || null;   // what played when this page, or the rules bot, was last there
  // What plays: id -> {t0: when it would have begun to be where it is now (ms), w: the scenes it plays for (none =
  // everywhere), v, loop: in place of its own ones}.
  const on = new Map(kept?.on);
  const paused = new Map(kept?.paused); // id -> seconds: where the music before a fight goes on
  const orders = new Map(kept?.orders); // shuffled playlist -> ids of its sounds in the order they come
  const lengths = new Map();            // path -> seconds, once known
  const timers = new Map();  // id -> timer at the end of a sound that doesn't loop
  let known = new Map();     // id -> [entry as text, entry]
  let wait = null;
  let told = "";             // the world's combat music as last reported, as text
  let toldLists = "";        // the same for the playlists
  let toldState = "";        // and for what plays
  let fades = {};            // id -> how fast the changes not yet reported go, in seconds (null = the sound's own time)

  const sounds = () => game.playlists.contents.flatMap((p) => p.sounds.contents);
  const find = (id) => {
    const [p, s] = String(id || "").split(".");
    return game.playlists.get(p)?.sounds.get(s) || null;
  };
  const combatList = () => game.playlists.find((p) => p.getFlag("foundry3d", "combat")) || null;
  const isCombat = (s) => !!s.parent.getFlag("foundry3d", "combat");
  const world = () => combatList()?.getFlag("foundry3d", "combat") || { on: true, mode: "shuffle", list: [] };
  const plays = (s) => on.has(idOf(s));
  const loops = (s) => on.get(idOf(s))?.loop ?? !!s.repeat;
  const loud = (s) => on.get(idOf(s))?.v ?? (Number(s.volume) || 0);
  const entry = (s) => {
    const id = idOf(s), o = on.get(id);
    return { id, p: s.parent.id, path: s.path || "", name: s.name || "", list: s.parent.name || "", layer: layerOf(s), c: isCombat(s),
      v: loud(s), loop: loops(s), playing: !!o, t0: o ? o.t0 : 0, next: o ? after(s).map(idOf) : [],
      w: o?.w || null, f: seconds(s.fade), lf: seconds(s.parent.fade) || null };
  };
  const seconds = (ms) => (Number.isFinite(ms) ? ms / 1000 : null); // null = not set in Foundry

  // ---- For one of several groups (where; without it, or with no other group, everybody is meant)
  const split = (where) => !!where?.here && where.others.length > 0;
  const hears = (s, where) => !split(where) || !on.get(idOf(s))?.w || on.get(idOf(s)).w.includes(where.here);
  // What to change so that `where` no longer hears a sound: it goes on if others still do.
  const less = (s, where, stop = STOP) => {
    const rest = split(where) ? (on.get(idOf(s))?.w || [where.here, ...where.others]).filter((n) => n !== where.here && where.others.includes(n)) : [];
    return rest.length ? { w: rest } : stop;
  };
  // ... and so that it does. u = what else changes when it starts; one that plays for others stays as it is.
  const more = (s, where, u) => {
    if (!split(where)) return on.get(idOf(s))?.w ? { ...u, w: null } : u;
    if (!plays(s)) return { ...u, w: [where.here] };
    const w = on.get(idOf(s)).w;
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
    if (way === "shuffle") orders.set(p.id, shuffled(all.map((s) => s.id))); // another order each time
    const these = way === "all" ? all : way === "hand" && from.length ? from : [from[0] || inOrder(p)[0]];
    for (const s of all) {
      const u = these.includes(s) ? { ...more(s, where, plays(s) ? {} : START) } : plays(s) && oneByOne(p) ? { ...STOP } : {};
      if (oneByOne(p) && these.includes(s) && plays(s)) u.loop = null; // a scene's mix may have made it loop
      if (Object.keys(u).length) changes.set(s, u);
    }
    return changes;
  };
  const shuffled = (ids) => {
    for (let i = ids.length - 1; i > 0; i--) {
      const k = Math.floor(Math.random() * (i + 1));
      [ids[i], ids[k]] = [ids[k], ids[i]];
    }
    return ids;
  };
  // A playlist's tracks as they come one after the other.
  const inOrder = (p) => {
    const all = tracksOf(p);
    if (wayOf(p) !== "shuffle") return all;
    if (!orders.has(p.id)) orders.set(p.id, shuffled(all.map((s) => s.id)));
    const ids = orders.get(p.id).filter((id) => p.sounds.get(id));
    ids.push(...shuffled(all.map((s) => s.id).filter((id) => !ids.includes(id)))); // added meanwhile
    orders.set(p.id, ids);
    return ids.map((id) => p.sounds.get(id));
  };
  // What follows a track by itself: as many as clients may need while the connection is gone.
  const after = (s) => {
    if (!oneByOne(s.parent) || loops(s)) return [];
    const all = inOrder(s.parent), at = all.indexOf(s), out = [];
    while (at >= 0 && out.length < 5) {
      out.push(all[(at + 1 + out.length) % all.length]);
      if (loops(out.at(-1))) break;
    }
    return out;
  };
  // The files that come next, so that clients have them in time.
  const nexts = () => sounds().filter((s) => plays(s) && !isCombat(s)).flatMap((s) => after(s).slice(0, 1).map((n) => n.path));

  // How long a sound file is, in seconds (0 = unknown or endless, -1 = it can't be played).
  const lengthOf = (path) => lengths.get(path) ?? new Promise((done) => {
    const a = new Audio();
    const stop = (v) => {
      if (v > 0) lengths.set(path, v);
      a.removeAttribute("src");
      done(v);
    };
    a.preload = "metadata";
    a.muted = true;
    a.onloadedmetadata = () => stop(Number.isFinite(a.duration) ? a.duration : 0);
    a.onerror = () => done(-1);
    a.src = /^[a-z]+:/i.test(path) ? path : foundry.utils.getRoute(path);
  });

  // A sound that doesn't loop ends, and in a playlist that plays one by one the next one follows, for
  // whoever heard this one. looped: it was a loop until now, and plays to its end.
  const watchEnd = async (s, looped) => {
    const id = idOf(s), t0 = on.get(id).t0;
    const len = await lengthOf(s.path);
    const current = () => find(id) === s && on.get(id)?.t0 === t0;
    if (!current()) return;
    const at = (Date.now() - t0) / 1000;
    if (looped && len > 0 && at > len) { // as if it had begun this time round; then here again
      on.get(id).t0 += Math.floor(at / len) * len * 1000;
      look();
      return;
    }
    if (st && st.cur === id) { watchTrack(s, len); return; }
    clearTimeout(timers.get(id));
    if (len < 0) timers.set(id, setTimeout(() => current() && watchEnd(s), 30000)); // Foundry may only be away for a moment
    if (len <= 0) return;
    timers.set(id, setTimeout(() => inLine(() => { // in line: a Stop that comes meanwhile stops the next one too
      if (!current() || loops(s)) return;
      const next = after(s)[0], { w } = on.get(id), end = t0 + len * 1000;
      on.delete(id);
      // Without a gap; from its beginning if the last one ended long ago, while the rules bot was stopped.
      if (next) on.set(idOf(next), { t0: Date.now() - end < 5000 ? end : Date.now(), ...(w ? { w } : {}) });
    })(), Math.min(Math.max(0, (len - at) * 1000), 2 ** 31 - 1)));
  };

  // Compares the playlists with what was last reported.
  const scan = () => {
    wait = null;
    still();
    const now = new Map(), changed = [];
    for (const m of [on, paused]) for (const id of [...m.keys()]) if (!find(id)) m.delete(id);
    for (const id of [...orders.keys()]) if (!game.playlists.get(id)) orders.delete(id);
    for (const s of sounds()) {
      const id = idOf(s);
      const e = entry(s), text = JSON.stringify(e), was = known.get(id);
      now.set(id, [text, e]);
      if (was && was[0] === text) continue;
      changed.push(e);
      const old = was ? was[1] : {};
      if (e.playing && !e.loop && (old.t0 !== e.t0 || old.loop || old.path !== e.path)) watchEnd(s, !!old.playing && old.loop);
    }
    judge();
    const gone = [...known.keys()].filter((id) => !now.has(id));
    known = now;
    const combat = JSON.stringify(world()), soon = [st && st.soon, ...nexts()].filter(Boolean), state = { on: [...on], paused: [...paused], orders: [...orders], back: st && !st.gone ? st.back : null }, stateText = JSON.stringify(state);
    const all = lists().map(list), text = JSON.stringify(all);
    if (changed.length || gone.length || combat !== told || text !== toldLists || stateText !== toldState) window.__f3dMusic({ changed, gone, fades, combat: world(), soon, lists: all, state });
    told = combat;
    toldLists = text;
    toldState = stateText;
    fades = {};
  };
  const look = () => { if (!wait) wait = setTimeout(scan, 20); };

  // Foundry itself plays nothing: any Foundry window would play along, out of reach of the game's volumes.
  const silencing = new Set();
  const still = () => {
    for (const p of game.playlists.contents) {
      const own = p.sounds.contents.filter((s) => s.playing);
      if (silencing.has(p) || (!own.length && !p.playing)) continue;
      silencing.add(p);
      p.update({ playing: false, sounds: own.map((s) => ({ _id: s.id, playing: false, pausedTime: null })) })
        .catch((e) => console.warn("foundry3d | could not silence a playlist", e)).finally(() => silencing.delete(p));
    }
  };

  // Makes changes {sound: {playing, t0 (from there on, missing = from its beginning or where it was paused), pausedTime:
  // where it is to go on later, w, v, loop (null = its own again)}}. Other fields are the sound's in Foundry, one update
  // per playlist. fade: see fades.
  const write = async (changes, fade = null) => {
    const lists = new Map();
    for (const [s, { playing, t0, pausedTime, w, v, loop, ...own }] of changes) {
      const id = idOf(s);
      fades[id] = fade;
      if (playing === false) on.delete(id);
      else if (playing && !on.has(id)) on.set(id, { t0: t0 ?? Date.now() - (pausedTime === null ? 0 : paused.get(id) || 0) * 1000 });
      if (playing !== undefined) paused.delete(id);
      if (playing === false && pausedTime) paused.set(id, pausedTime);
      const o = on.get(id);
      if (o) for (const [k, x] of Object.entries({ w, v, loop })) {
        if (x === null) delete o[k];
        else if (x !== undefined) o[k] = x;
      }
      if (!Object.keys(own).length) continue;
      if (!lists.has(s.parent)) lists.set(s.parent, []);
      lists.get(s.parent).push({ _id: s.id, ...own });
    }
    look(); // what plays is heard at once, however long Foundry takes for the rest
    let wrong = null; // one that fails doesn't keep the others from being written
    for (const [p, list] of lists) await p.update({ sounds: list }).catch((e) => { wrong = e; });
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
    const changes = oneByOne(s.parent) && !plays(s) ? await begin(s.parent, [s], where) : new Map();
    if (layerOf(s) === "music") for (const o of sounds()) if (o !== s && plays(o) && hears(o, where) && layerOf(o) === "music") changes.set(o, less(o, where));
    const u = { ...changes.get(s), ...more(s, where, { ...(plays(s) ? {} : START), ...(Number.isFinite(v) ? { v } : {}) }) };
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
                  // of the track, order: paths still to come, last, soon, begun, fails, len,
                  // done: played through once, gone: who chose other music, "script" or "someone"}
  let moving = false; // it is changing the music itself
  let endTimer = null;
  const LEAD = 0.05;
  const setNow = () => (war && war.own) || world();
  const tracks = () => setNow().list.filter((m) => /\.(ogg|mp3|wav)([?#].*)?$/i.test(m.s)); // what the game can play

  // Somebody started or stopped music during the fight: they have it their way.
  const judge = () => {
    if (!st || st.gone || moving) return;
    const s = find(st.cur);
    const other = sounds().some((o) => o !== s && plays(o) && layerOf(o) === "music" && hears(o, war?.where));
    if (!other && (st.done || (s && plays(s)))) return;
    st.gone = st.scripted ? "script" : "someone";
    st.cur = null;
    st.soon = "";
    clearTimeout(endTimer);
    if (s && plays(s)) inLine(() => write(new Map([[s, STOP]])))();
  };

  // The end of a track: the next one comes in while it fades out.
  const watchTrack = (s, len) => {
    const t0 = on.get(idOf(s)).t0;
    st.len = len;
    if (len > 0) st.fails = 0;
    clearTimeout(endTimer);
    if (!len) return;
    const own = s.fade ?? s.parent.fade;
    const last = setNow().mode === "once" && !st.order.length; // it may end by itself
    const lead = len < 0 || last ? 0 : Math.min((own ?? usual() * 1000) / 1000, len / 2) + LEAD;
    const at = (Date.now() - t0) / 1000;
    const wait = len < 0 ? 1000 : Math.max(0, len - lead - at) * 1000;
    if (len < 0) st.fails++;
    endTimer = setTimeout(() => { if (st && st.cur === idOf(s) && on.get(st.cur)?.t0 === t0 && !loops(s)) goOn(); }, wait);
  };
  const goOn = () => inLine(next)().catch((e) => console.warn("foundry3d | combat music", e));
  const usual = () => game.user.getFlag("foundry3d", "fade") ?? window.f3dUsualFade;

  const fill = (first) => {
    const all = tracks().map((m) => plain(m.s)), mode = setNow().mode;
    if (mode === "one") return all.slice(0, 1);
    if (mode === "once" && !first) return [];
    if (mode === "shuffle") {
      shuffled(all);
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
        if (old && plays(old)) changes.set(old, STOP);
        await write(changes);
        return;
      }
      const m = known.get(key), s = await copyOf(m), id = idOf(s);
      const u = { ...START, v: Math.max(0, Math.min(1, m.v)), loop: setNow().mode === "one" || (setNow().mode !== "once" && known.size === 1) };
      const from = find(m.id), fade = from ? from.fade ?? from.parent.fade ?? null : null;
      if (fade !== (s.fade ?? null)) u.fade = fade;
      for (const o of sounds()) {
        if (o === s || !plays(o) || layerOf(o) !== "music" || !hears(o, war.where)) continue;
        if (st.begun) { changes.set(o, less(o, war.where)); continue; }
        // The first track: the music it takes the place of goes on from here afterwards.
        const len = await lengthOf(o.path), at = Math.max(0, (Date.now() - on.get(idOf(o)).t0) / 1000);
        changes.set(o, less(o, war.where, { playing: false, pausedTime: len > 0 ? at % len : at }));
        st.back.push(idOf(o));
      }
      on.delete(id); // the same one again, from its beginning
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
    for (const s of combatList()?.sounds.contents || []) if (plays(s)) changes.set(s, STOP);
    for (const s of back.map(find)) if (s) changes.set(s, more(s, where, plays(s) ? {} : { playing: true }));
    await write(changes);
  };

  const fresh = () => ({ back: [], cur: null, last: "", begun: false, fails: 0 });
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
    const loop = setNow().mode === "one" || (setNow().mode !== "once" && tracks().length === 1), v = Math.min(1, m.v);
    if (loops(s) !== loop || loud(s) !== v) await write(new Map([[s, { loop, v }]]));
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
      await write(oneByOne(s.parent) ? await begin(s.parent, [s], where) : new Map([[s, more(s, where, plays(s) ? {} : START)]]));
    },
    stop: ({ id }) => write(new Map([[need(id), STOP]])),
    stopAll: () => write(new Map(sounds().filter(plays).map((s) => [s, STOP])), 0.3),
    // Whole playlists.
    "list-play": async ({ id, with: picked = [], where }) => {
      const p = needList(id);
      await write(await begin(p, picked.map(find).filter((s) => s && s.parent === p), where));
    },
    "list-stop": ({ id }) => write(new Map(needList(id).sounds.contents.filter(plays).map((s) => [s, STOP]))),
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
        if ("repeat" in each) for (const s of all) if (plays(s)) on.get(idOf(s)).loop = each.repeat;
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
    // Volumes that have come to rest: {tracks: {id: v}, here: {id: v} (only while it plays), lists: {id: v},
    // all: {master, music, ambience, effects}}. Gives back those for everyone.
    levels: async ({ tracks = {}, here = {}, lists: own = {}, all } = {}) => {
      for (const [id, v] of Object.entries(here)) if (on.has(id)) on.get(id).v = v;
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
        const which = (p ? p.sounds.contents : a.name ? named(a) : sounds().filter((s) => layerOf(s) === a.layer)).filter((s) => plays(s) && hears(s, a.where));
        return write(new Map(which.map((s) => [s, less(s, a.where)])), a.fade);
      }
      if (p) { // a whole playlist
        const changes = await begin(p, [], a.where);
        if (a.layer === "music") for (const o of sounds()) if (o.parent !== p && plays(o) && layerOf(o) === "music" && hears(o, a.where)) changes.set(o, less(o, a.where));
        if (Number.isFinite(a.v)) for (const s of p.sounds.contents) if (plays(s) || changes.get(s)?.playing) changes.set(s, { ...changes.get(s), v: a.v });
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
        if (!plays(s)) continue;
        const was = on.get(idOf(s)).w || (names.length > 1 && isCombat(s) && war?.where ? [war.where.here, ...names] : null);
        if (!was) continue;
        const now = isCombat(s) && war?.where ? names.filter((n) => n === war.where.here) : names.filter((n) => was.includes(n) || (n === here && was.includes(from)));
        if (names.length < 2 && now.length) changes.set(s, { w: null });
        else if (!now.length) changes.set(s, STOP);
        else if (now.join() !== was.join()) changes.set(s, { w: now });
      }
      if (changes.size) await write(changes);
    },
    // A scene has another name now.
    renamed: async ({ was, to }) => {
      const other = (n) => (n === was ? to : n);
      for (const o of on.values()) if (o.w) o.w = o.w.map(other);
      for (const o of [war?.where, st?.where]) if (o) Object.assign(o, { here: other(o.here), others: o.others.map(other) });
      look();
    },
    // The usual fade time; v = change it. Gives it back.
    usual: async ({ v } = {}) => {
      if (Number.isFinite(v)) await game.user.setFlag("foundry3d", "fade", Math.max(0, v));
      return game.user.getFlag("foundry3d", "fade");
    },
    set: async ({ id, v, loop, layer, fade }) => {
      const u = {};
      if (Number.isFinite(v)) u.volume = Math.max(0, Math.min(1, v)); // Foundry keeps 0 to 1
      if (typeof loop === "boolean") u.repeat = loop;
      if (layer) u.channel = layer === "music" ? "music" : "environment";
      if (fade !== undefined) u.fade = Number.isFinite(fade) ? Math.max(0, Math.round(fade * 1000)) : null;
      const s = need(id), o = on.get(id) || {};
      if ("volume" in u) o.v = u.volume; // also in place of a scene's or a script's
      if ("repeat" in u) o.loop = u.repeat;
      look();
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
      const all = sounds().filter((s) => (plays(s) && !isCombat(s) && hears(s, where)) || (fight && st.back.includes(idOf(s))));
      return { fight, list: all.map((s) => ({ id: idOf(s), s: s.path || "", n: s.name || "", l: layerOf(s), v: loud(s), loop: loops(s) })) };
    },
    // A scene's mix takes the place of everything that plays. Sounds in both go on,
    // also when they are in another playlist now.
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
      // The files they hear now, or will again after the fight -> how far they are, in seconds.
      const goes = new Map();
      for (const s of sounds()) if (plays(s) && !isCombat(s) && hears(s, where)) {
        const at = (Date.now() - on.get(idOf(s)).t0) / 1000, len = loops(s) ? await lengthOf(s.path) : 0;
        goes.set(plain(s.path), len > 0 ? at % len : at);
      }
      for (const s of battle ? battle.back.map(find) : []) if (s) goes.set(plain(s.path), paused.get(idOf(s)) || 0);
      const heardNow = (s) => plays(s) || !!battle?.back.includes(idOf(s));
      const begins = (s) => (goes.has(plain(s.path)) ? { playing: true, t0: Date.now() - goes.get(plain(s.path)) * 1000 } : START);
      const later = (s) => ({ playing: false, pausedTime: goes.get(plain(s.path)) || null }); // after the fight
      for (const m of list) {
        try {
          if (m.p) {
            const p = game.playlists.get(m.p) || lists().find((o) => o.name === m.n);
            if (!p) throw say("that playlist is no longer in Foundry.");
            const now = p.sounds.contents.filter(heardNow);
            for (const s of now) changes.set(s, more(s, where, plays(s) ? { v: null, loop: null } : begins(s)));
            if (!now.length || wayOf(p) === "all") for (const [s, u] of await begin(p, now.length ? [] : tracksOf(p).filter((s) => goes.has(plain(s.path))), where)) {
              if (!changes.has(s) || u.playing === false) changes.set(s, u.playing ? { ...u, ...begins(s) } : u);
            }
            if (battle) for (const s of p.sounds.contents) {
              if (layerOf(s) !== "music" || !(changes.get(s)?.playing ?? (plays(s) && changes.has(s)))) continue;
              back.push(idOf(s));
              changes.set(s, later(s));
            }
            continue;
          }
          let s = find(m.id);
          if (!s || isCombat(s) || plain(s.path) !== plain(m.s)) s = await add({ path: m.s, name: m.n, layer: m.l, v: m.v });
          const u = { v: Math.max(0, Math.min(1, m.v)), loop: !!m.loop }; // here only: its own stay as they are
          const after = battle && layerOf(s) === "music";
          if (after) back.push(idOf(s));
          changes.set(s, after ? later(s) : more(s, where, { ...(plays(s) ? {} : begins(s)), ...u }));
        } catch (e) {
          console.error("foundry3d | " + e.message);
          failed.push(`${m.n || m.s}: ${e.message.startsWith("F3D: ") ? e.message.slice(5) : "Foundry couldn't start it."}`);
        }
      }
      for (const s of sounds()) if (plays(s) && !changes.has(s) && hears(s, where) && !(battle && battle.cur === idOf(s))) changes.set(s, less(s, where));
      if (battle) battle.back = back;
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
  // A world where Foundry played the music until now: the game takes it over, with the loops a scene had changed.
  if (!kept) for (const s of sounds()) {
    if (s.playing) on.set(idOf(s), { t0: Date.now() });
    const loop = s.getFlag("foundry3d", "loop");
    if (typeof loop === "boolean") s.update({ repeat: loop, flags: { foundry3d: { loop: null } } }).catch(() => {});
  }
  // The page is a new one, or the rules bot: everything plays on from where it is (on), fights too.
  const before = window.f3dBefore || {}, left = kept?.back;
  if (before.war) {
    war = before.war;
    const s = combatList()?.sounds.contents.find(plays);
    st = { ...fresh(), begun: true };
    if (!Array.isArray(left)) st.gone = "someone"; // somebody else's music had its way, or the fight has none
    else {
      Object.assign(st, { back: left, cur: s ? idOf(s) : null, last: s ? plain(s.path) : "", done: !s });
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
  // onState(state): what plays, to be kept for a restart (state: what was kept, set before the first start).
  constructor({ foundry, onChange, onMix, onLevels, onState }) {
    this.foundry = foundry;
    this.onChange = onChange;
    this.onMix = onMix;
    this.onLevels = onLevels;
    this.onState = onState;
    this.state = null;
    this.levels = { master: 1, music: 1, ambience: 1, effects: 1 }; // for everyone, 0 to 1
    this.moving = { tracks: {}, here: {}, lists: {}, all: false }; // volumes Foundry doesn't have yet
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
    this.all.clear(); // Foundry's page is new, and reports everything
    this.playing.clear();
    await page.evaluate(({ v, before }) => { window.f3dUsualFade = v; window.f3dBefore = before; }, { v: USUAL_FADE, before: { state: this.state, war: this.war } });
    await page.evaluate(install);
    this.usual = (await this.run("usual").catch(() => null)) ?? USUAL_FADE;
    const levels = await this.run("levels").catch(() => null);
    Object.assign(this.levels, levels);
  }

  // A step of one of the GM's volume sliders: {track: id} or {list: id} or {all: "master" | "music" | "ambience" | "effects"}, v.
  // here: only for this time it plays, as a scene's mix has it.
  level({ track, list, all, v, here }) {
    if (!Number.isFinite(v)) return;
    v = Math.max(0, Math.min(1, v)); // Foundry keeps 0 to 1
    if (all in this.levels) {
      this.levels[all] = v;
      this.moving.all = true;
      this.onLevels();
    } else if (this.all.has(track)) {
      if (here && !this.playing.has(track)) return;
      this.moving[here ? "here" : "tracks"][track] = v;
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
    const { tracks, here, lists, all } = this.moving, was = { tracks: { ...tracks }, here: { ...here }, lists: { ...lists } };
    this.moving.all = false;
    await this.run("levels", { ...was, all: all ? { ...this.levels } : null }).catch((e) => console.warn("A volume wasn't kept: " + e.message));
    for (const k of ["tracks", "here", "lists"]) for (const [id, v] of Object.entries(was[k])) if (this.moving[k][id] === v) delete this.moving[k][id];
  }

  changes({ changed, gone, fades = {}, combat, soon = [], lists, state }) {
    this.state = state;
    this.onState(state);
    if (combat) this.combat = combat;
    let mix = false;
    const { lists: own } = this.moving, tracks = { ...this.moving.here, ...this.moving.tracks }; // the GM is just changing these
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

  // A scene has another name now: called() here, at once, renamed() in Foundry's page.
  called(was, to) {
    const other = (n) => (n === was ? to : n);
    for (const e of this.all.values()) if (e.w) e.w = e.w.map(other); // (playing has the same entries)
    const o = this.war?.where;
    if (o) this.war.where = { here: other(o.here), others: o.others.map(other) };
  }
  renamed(was, to) {
    return this.run("renamed", { was, to });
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
  // scene = where they are ("" = no scene). v and lv: the track's volume and its playlist's (client/volumes.gd).
  // next: the tracks that follow it, one after the other, which clients go on to by themselves.
  mix(fades = {}, scene = "") {
    const here = [...this.playing.values()].filter((e) => !e.w || e.w.includes(scene));
    const sound = (e) => ({ id: e.id, path: e.path, name: e.name, layer: e.layer, v: e.v, lv: this.listLevel(e.p), loop: e.loop, ...this.fadeOf(e) });
    const list = here.map((e) => {
      const { id, t0 } = e, fade = this.fadeOf(e), next = (e.next || []).map((n) => this.all.get(n)).filter(Boolean).map(sound);
      const m = { ...sound(e), k: t0, at: Math.max(0, (Date.now() - t0) / 1000), ...(next.length ? { next } : {}) };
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
