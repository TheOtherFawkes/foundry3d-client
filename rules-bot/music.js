// Music and ambience for everyone, built on Foundry's own playlists: what plays
// in Foundry is what plays in the game, whoever started it. The rules bot's
// Foundry tab watches the playlists (install, below) and tells this script what
// changed; clients get the sounds that play now ("mix") and play them
// themselves (client/mix_player.gd). The GM's mixer is client/sound_mixer.gd.
//
// A sound's layer is Foundry's audio channel: "music" is music, everything else
// is ambience. Nothing here fades yet; a crossfade belongs in mix_player.gd,
// and triggers can start and stop sounds with run().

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

  const sounds = () => game.playlists.contents.flatMap((p) => p.sounds.contents);
  const find = (id) => {
    const [p, s] = String(id || "").split(".");
    return game.playlists.get(p)?.sounds.get(s) || null;
  };
  const entry = (s) => {
    const id = idOf(s);
    return { id, path: s.path || "", name: s.name || "", list: s.parent.name || "", layer: layerOf(s),
      v: Number(s.volume) || 0, loop: !!s.repeat, playing: !!s.playing, t0: s.playing ? started.get(id) : 0 };
  };

  // How long a sound file is, in seconds (0 = unknown or endless).
  const lengthOf = (path) => new Promise((done) => {
    const a = new Audio();
    const stop = (v) => { a.removeAttribute("src"); done(v); };
    a.preload = "metadata";
    a.muted = true;
    a.onloadedmetadata = () => stop(Number.isFinite(a.duration) ? a.duration : 0);
    a.onerror = () => done(0);
    a.src = /^[a-z]+:/i.test(path) ? path : foundry.utils.getRoute(path);
  });

  // A sound that doesn't loop ends: Foundry's playlist goes on to its next one.
  // Foundry does that where the sound is heard, and this tab plays nothing. A
  // moment late, so a GM's open Foundry window comes first.
  const watchEnd = async (s, looped) => {
    const id = idOf(s), t0 = started.get(id);
    const len = await lengthOf(s.path);
    const current = () => find(id) === s && s.playing && started.get(id) === t0;
    if (!len || !current()) return;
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
    const gone = [...known.keys()].filter((id) => !now.has(id));
    for (const id of gone) started.delete(id);
    known = now;
    if (changed.length || gone.length) window.__f3dMusic({ changed, gone });
  };
  const look = () => { if (!wait && !busy) wait = setTimeout(scan, 20); };

  // Writes changes ({sound: fields}), one update per playlist.
  const write = async (changes) => {
    const lists = new Map();
    for (const [s, u] of changes) {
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
    const all = sounds().filter((s) => plain(s.path) === want);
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
  const start = async (s) => {
    const changes = new Map();
    if (layerOf(s) === "music") for (const o of sounds()) if (o !== s && o.playing && layerOf(o) === "music") changes.set(o, STOP);
    if (!s.playing) changes.set(s, START);
    await write(changes);
  };

  const need = (id) => {
    const s = find(id);
    if (!s) throw new Error("That sound is no longer in Foundry's playlists.");
    return s;
  };

  window.f3dMusic = {
    list: () => sounds().map(entry),
    play: ({ id }) => start(need(id)),
    stop: ({ id }) => write(new Map([[need(id), STOP]])),
    stopAll: () => write(new Map(sounds().filter((s) => s.playing).map((s) => [s, STOP]))),
    set: async ({ id, v, loop, layer }) => {
      const u = {};
      if (Number.isFinite(v)) u.volume = Math.max(0, Math.min(1, v)); // Foundry keeps 0 to 1
      if (typeof loop === "boolean") u.repeat = loop;
      if (layer) u.channel = layer === "music" ? "music" : "environment";
      await need(id).update(u);
    },
    add: async (o) => {
      const s = await add(o);
      if (o.play) await start(s);
      look();
      return entry(s);
    },
    // A scene's mix takes the place of everything that plays. Sounds in both go on.
    mix: async ({ list }) => {
      const changes = new Map(), failed = [];
      for (const m of list) {
        try {
          let s = find(m.id);
          if (!s || plain(s.path) !== plain(m.s)) s = await add({ path: m.s, name: m.n, layer: m.l, v: m.v });
          changes.set(s, { ...(s.playing ? {} : START), volume: Math.max(0, Math.min(1, m.v)), repeat: !!m.loop });
        } catch (e) {
          failed.push(`${m.n || m.s}: ${e.message}`);
        }
      }
      for (const s of sounds()) if (s.playing && !changes.has(s)) changes.set(s, STOP);
      await write(changes);
      return failed;
    },
  };

  for (const doc of ["Playlist", "PlaylistSound"]) for (const what of ["create", "update", "delete"]) Hooks.on(what + doc, look);
  scan();
}

class Music {
  // tell(entries, gone): something in the playlists changed; mix(): what plays changed.
  constructor({ foundry, onChange, onMix }) {
    this.foundry = foundry;
    this.onChange = onChange;
    this.onMix = onMix;
    this.playing = new Map(); // id -> entry
  }

  async start(page) {
    await page.exposeFunction("__f3dMusic", (d) => this.changes(d));
    await page.evaluate(install);
  }

  changes({ changed, gone }) {
    let mix = false;
    for (const e of changed) {
      if (e.playing || this.playing.has(e.id)) mix = true;
      if (e.playing) this.playing.set(e.id, e);
      else this.playing.delete(e.id);
    }
    for (const id of gone) mix = this.playing.delete(id) || mix;
    this.onChange(changed, gone);
    if (mix) this.onMix();
  }

  // What plays now, for the clients: at = seconds since it began.
  mix() {
    return [...this.playing.values()].map(({ id, path, name, layer, v, loop, t0 }) =>
      ({ id, path, name, layer, v, loop, k: t0, at: Math.max(0, (Date.now() - t0) / 1000) }));
  }

  // play, stop, set {id}, stopAll, add {path, name, layer, play}, mix {list}, list: see f3dMusic above.
  run(what, arg = {}) {
    return this.foundry(([w, a]) => window.f3dMusic[w](a), [what, arg]);
  }
}

// A scene file's own mix (key "mix"; missing = the scene has none), checked.
function cleanMix(mix) {
  return mix.filter((m) => m && typeof m === "object" && typeof m.s === "string" && m.s).map((m) => ({
    id: String(m.id || ""), s: m.s, n: String(m.n || ""), l: m.l === "music" ? "music" : "ambience",
    v: Number.isFinite(m.v) ? Math.max(0, Math.round(m.v * 1e4) / 1e4) : 0.35, loop: m.loop === 0 || m.loop === false ? 0 : 1,
  }));
}

module.exports = { Music, cleanMix };
