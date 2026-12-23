// Music and ambience for everyone, built on Foundry's own playlists: what plays
// in Foundry is what plays in the game, whoever started it. The rules bot's
// Foundry tab watches the playlists (install, below) and tells this script what
// changed; clients get the sounds that play now ("mix") and play them
// themselves (client/mix_player.gd). The GM's mixer is client/sound_mixer.gd.
//
// A sound's layer is Foundry's audio channel: "music" is music, everything else
// is ambience. Fade times: a sound's own one in Foundry, else its playlist's, else
// the GM's usual one (kept in Foundry with the rules bot's user); the fading itself is
// done by mix_player.gd. Trigger scripts and macros: parseMusic, below.
//
// Combat music: a list of tracks {mode, list: [{id, s, n, v}]} (cleanCombat), one for the world
// (kept as a flag of the playlist "3D Combat", with on: the GM's switch) and scenes can have
// their own (scene key "combat"). bot.js says when a fight is on (does.fight); steer and next
// play it. The tracks play from copies in "3D Combat", so that no other playlist's own order
// gets in the way. Anyone who changes the music meanwhile has it their way until the fight ends.

const USUAL_FADE = 2; // seconds, until the GM sets another

// Runs inside the Foundry tab: window.f3dMusic does the work there. __f3dMusic
// (exposed by start) gets {changed: [entry], gone: [id]} after every change.
function install() {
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
    return { id, path: s.path || "", name: s.name || "", list: s.parent.name || "", layer: layerOf(s), c: isCombat(s),
      v: Number(s.volume) || 0, loop: !!s.repeat, playing: !!s.playing, t0: s.playing ? started.get(id) : 0,
      f: seconds(s.fade), lf: seconds(s.parent.fade) || null };
  };
  const seconds = (ms) => (Number.isFinite(ms) ? ms / 1000 : null); // null = not set in Foundry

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
    timers.set(id, setTimeout(async () => {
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
    }, Math.max(0, left * 1000) + 1500));
  };

  // Compares the playlists with what was last reported.
  const scan = () => {
    wait = null;
    if (busy) return;
    const now = new Map(), changed = [];
    for (const s of sounds()) {
      const id = idOf(s);
      if (!s.playing) started.delete(id);
      else if (!started.has(id)) started.set(id, Date.now() - (Number(s.pausedTime) || 0) * 1000);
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
    const combat = JSON.stringify(world()), soon = (st && st.soon) || "";
    if (changed.length || gone.length || combat !== told) window.__f3dMusic({ changed, gone, fades, combat: world(), soon });
    told = combat;
    fades = {};
  };
  const look = () => { if (!wait && !busy) wait = setTimeout(scan, 20); };

  // Writes changes ({sound: fields}), one update per playlist. fade: see fades.
  const write = async (changes, fade = null) => {
    const lists = new Map();
    for (const [s, u] of changes) {
      fades[idOf(s)] = fade;
      if (!lists.has(s.parent)) lists.set(s.parent, []);
      lists.get(s.parent).push({ _id: s.id, ...u });
    }
    busy++;
    try {
      for (const [p, list] of lists) {
        const playing = p.sounds.contents.some((s) => changes.get(s)?.playing ?? s.playing);
        await p.update({ playing, sounds: list });
      }
    } finally {
      busy--;
      look();
    }
  };

  const LISTS = { music: ["3D Music", "music"], ambience: ["3D Ambience", "environment"] };
  // A sound file in Foundry's playlists: the one that is there, else a new one in the game's own playlist.
  const add = async ({ path, name, layer, v }) => {
    const want = plain(path);
    if (!want) throw new Error("No sound file given.");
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
    if (!s) throw new Error("Foundry didn't take that sound file.");
    return s;
  };

  const START = { playing: true, pausedTime: null }, STOP = { playing: false, pausedTime: null };
  // Starting a music track stops the other music; ambience adds up.
  const start = async (s, { fade, v } = {}) => {
    const changes = new Map();
    if (layerOf(s) === "music") for (const o of sounds()) if (o !== s && o.playing && layerOf(o) === "music") changes.set(o, STOP);
    const u = { ...(s.playing ? {} : START), ...(Number.isFinite(v) && v !== s.volume ? { volume: v } : {}) };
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

  // ---- Combat music
  let war = null; // a fight is on: {own: the scene's own list or null}
  let st = null;  // while the soundtrack has the music: {back: ids of the music it took the place of, cur: id
                  // of the track, order: paths still to come, last, soon, begun, seen, fails, len,
                  // done: played through once, gone: somebody chose other music}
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
    const other = sounds().some((o) => o !== s && o.playing && layerOf(o) === "music");
    if (!other && (st.done || (s && s.playing))) return;
    if (!other && s && !s.repeat && st.len > 0 && (Date.now() - st.t0) / 1000 > st.len - 2) { goOn(); return; } // it ended in the GM's Foundry window
    st.gone = true;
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
        if (o === s || !o.playing || layerOf(o) !== "music") continue;
        if (st.begun) { changes.set(o, STOP); continue; }
        // The first track: the music it takes the place of goes on from here afterwards.
        const len = await lengthOf(o.path), at = Math.max(0, (Date.now() - started.get(idOf(o))) / 1000);
        changes.set(o, { playing: false, pausedTime: len > 0 ? at % len : at });
        st.back.push(idOf(o));
      }
      if (!st.begun) await keepBack(st.back);
      if (s.playing) started.set(id, Date.now()); // the same one again, from its beginning
      changes.set(s, u);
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
    const back = st ? (st.gone ? null : st.back) : ids;
    st = null;
    if (!back) return;
    const changes = new Map();
    for (const s of combatList()?.sounds.contents || []) if (s.playing) changes.set(s, STOP);
    for (const s of back.map(find)) if (s && !s.playing) changes.set(s, { playing: true });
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
    if (st && st.gone) return;
    if (!st || anew) {
      st = st || fresh();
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
    if (!s) throw new Error("That sound is no longer in Foundry's playlists.");
    return s;
  };

  // One after the other: two changes at once would both go by what played before.
  let line = Promise.resolve();
  const inLine = (f) => (arg) => (line = line.catch(() => {}).then(() => f(arg)));

  const does = {
    play: ({ id }) => start(need(id)),
    stop: ({ id }) => write(new Map([[need(id), STOP]])),
    stopAll: () => write(new Map(sounds().filter((s) => s.playing).map((s) => [s, STOP]))),
    // A line of a script (parseMusic).
    script: async (a) => {
      if (a.what === "stop") {
        const on = (a.name ? named(a) : sounds().filter((s) => layerOf(s) === a.layer)).filter((s) => s.playing);
        return write(new Map(on.map((s) => [s, STOP])), a.fade);
      }
      let s = named(a)[0];
      if (!s && /\.(ogg|mp3|wav)$/i.test(a.name)) s = await add({ path: a.name, layer: a.layer, v: a.v });
      if (!s) throw new Error(`No sound named "${a.name}" in Foundry's playlists${a.list ? ` "${a.list}"` : ""}.`);
      await start(s, a);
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
      if (o.play) await start(s);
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
    fight: async ({ on, own, same }) => {
      war = on ? { own } : null;
      await steer(!same);
    },
    // What plays, for a mix that brings it back later. In a fight: the music from before it, and
    // fight = combat music is on.
    now: () => {
      const fight = !!st && !st.gone;
      const on = sounds().filter((s) => (s.playing && !isCombat(s)) || (fight && st.back.includes(idOf(s))));
      return { fight, list: on.map((s) => ({ id: idOf(s), s: s.path || "", n: s.name || "", l: layerOf(s), v: Number(s.volume) || 0, loop: !!s.repeat })) };
    },
    // A scene's mix takes the place of everything that plays. Sounds in both go on.
    // shown = the scene was just shown: combat music goes on, and the mix's music comes after it.
    // again = combat music also comes back if other music had taken its place in this fight.
    mix: async ({ list, fade, shown, again }) => {
      again = !!(again && war && st && st.gone && world().on && tracks().length);
      if (again) {
        st = { ...fresh(), begun: true };
        moving = true; // until its track plays (next)
      }
      const changes = new Map(), failed = [], battle = shown && st && !st.gone ? st : null, back = [];
      for (const m of list) {
        try {
          let s = find(m.id);
          if (!s || isCombat(s) || plain(s.path) !== plain(m.s)) s = await add({ path: m.s, name: m.n, layer: m.l, v: m.v });
          const u = { volume: Math.max(0, Math.min(1, m.v)), repeat: !!m.loop };
          const after = battle && layerOf(s) === "music";
          if (after) back.push(idOf(s));
          changes.set(s, { ...(after ? STOP : s.playing ? {} : START), ...u });
        } catch (e) {
          failed.push(`${m.n || m.s}: ${e.message}`);
        }
      }
      for (const s of sounds()) if (s.playing && !changes.has(s) && !(battle && battle.cur === idOf(s))) changes.set(s, STOP);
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
  window.f3dMusic = { list: () => sounds().map(entry) };
  for (const k of Object.keys(does)) window.f3dMusic[k] = inLine(does[k]);

  for (const doc of ["Playlist", "PlaylistSound"]) for (const what of ["create", "update", "delete"]) Hooks.on(what + doc, look);
  scan();
  // The rules bot was stopped in the middle of a fight, which is over now.
  const left = combatList()?.getFlag("foundry3d", "fight");
  if (Array.isArray(left)) inLine(() => finish(left))().catch((e) => console.warn("foundry3d | combat music", e));
}

class Music {
  // tell(entries, gone): something in the playlists changed; mix(): what plays changed.
  constructor({ foundry, onChange, onMix }) {
    this.foundry = foundry;
    this.onChange = onChange;
    this.onMix = onMix;
    this.playing = new Map(); // id -> entry
    this.all = new Map();     // the same for every sound in Foundry's playlists
    this.usual = USUAL_FADE;
    this.combat = { on: true, mode: "shuffle", list: [] }; // the world's combat music
    this.soon = "";           // the track that comes next: clients fetch it ahead
  }

  async start(page) {
    await page.exposeFunction("__f3dMusic", (d) => this.changes(d));
    this.all.clear(); // Foundry's page is new, and reports everything
    await page.evaluate((v) => { window.f3dUsualFade = v; }, USUAL_FADE);
    await page.evaluate(install);
    this.usual = (await this.run("usual").catch(() => null)) ?? USUAL_FADE;
  }

  changes({ changed, gone, fades = {}, combat, soon = "" }) {
    if (combat) this.combat = combat;
    this.soon = soon;
    let mix = false;
    for (const e of changed) {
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
  mix(fades = {}) {
    const list = [...this.playing.values()].map((e) => {
      const { id, path, name, layer, v, loop, t0 } = e;
      const fade = this.fadeOf(e);
      const m = { id, path, name, layer, v, loop, k: t0, at: Math.max(0, (Date.now() - t0) / 1000), ...fade };
      if (id in fades) {
        m.g = fades[id] ?? fade.out;
        if (fades[id] !== null) m.in = fades[id];
      }
      return m;
    });
    const out = Object.fromEntries(Object.entries(fades).filter(([id, s]) => s !== null && !this.playing.has(id)));
    return { list, out, soon: this.soon };
  }

  // Is there a sound a script line means (its name can also be a file)?
  knows(a) {
    const low = (x) => String(x || "").trim().toLowerCase();
    return /\.(ogg|mp3|wav)$/i.test(a.name) || [...this.all.values()].some((e) => low(e.name) === low(a.name) && (a.list || !e.c) && (!a.list || low(e.list) === low(a.list)));
  }

  // play, stop, set {id}, stopAll, add {path, name, layer, play}, now, mix {list}, script, combat, fight, list: see f3dMusic above.
  run(what, arg = {}) {
    return this.foundry(([w, a]) => window.f3dMusic[w](a), [what, arg]);
  }
}

// The lines of trigger scripts (triggers.js) and macros (macros.js) for music and ambience.
// w = the line's words [{text, quoted}].
//   MUSIC "Name" [FROM "Playlist"] [VOLUME n] [FADE s]      this track in place of the music that plays
//   AMBIENCE "Name" [FROM "Playlist"] [VOLUME n] [FADE s]   this sound as well
//   MUSIC STOP [FADE s] | AMBIENCE STOP ["Name"] [FADE s]
//   MIX SCENE [FADE s] | MIX STOP [FADE s]                  the scene's own mix | silence
// Name = a sound in Foundry's playlists, or a sound file in Foundry's data folder.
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
  return mix.filter((m) => m && typeof m === "object" && typeof m.s === "string" && m.s).map((m) => ({
    id: String(m.id || ""), s: m.s, n: String(m.n || ""), l: m.l === "music" ? "music" : "ambience",
    v: Number.isFinite(m.v) ? Math.max(0, Math.round(m.v * 1e4) / 1e4) : 0.35, loop: m.loop === 0 || m.loop === false ? 0 : 1,
  }));
}

// Combat music, checked: {mode, list: [{id, s, n, v}]}. mode = how the list is played: shuffle,
// loop (in order, over and over), once (in order, then silence), one (the first track, over and over).
const COMBAT_MODES = ["shuffle", "loop", "once", "one"];
function cleanCombat(c) {
  return { mode: COMBAT_MODES.includes(c.mode) ? c.mode : "shuffle",
    list: cleanMix(Array.isArray(c.list) ? c.list : []).map(({ id, s, n, v }) => ({ id, s, n, v })) };
}

module.exports = { Music, cleanMix, cleanCombat, parseMusic, MUSIC_WORDS };
