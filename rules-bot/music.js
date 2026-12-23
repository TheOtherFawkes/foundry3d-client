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
  let fades = {};            // id -> how fast the changes not yet reported go, in seconds (null = the sound's own time)

  const sounds = () => game.playlists.contents.flatMap((p) => p.sounds.contents);
  const find = (id) => {
    const [p, s] = String(id || "").split(".");
    return game.playlists.get(p)?.sounds.get(s) || null;
  };
  const entry = (s) => {
    const id = idOf(s);
    return { id, path: s.path || "", name: s.name || "", list: s.parent.name || "", layer: layerOf(s),
      v: Number(s.volume) || 0, loop: !!s.repeat, playing: !!s.playing, t0: s.playing ? started.get(id) : 0,
      f: seconds(s.fade), lf: seconds(s.parent.fade) || null };
  };
  const seconds = (ms) => (Number.isFinite(ms) ? ms / 1000 : null); // null = not set in Foundry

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
    if (changed.length || gone.length) window.__f3dMusic({ changed, gone, fades });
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
    const all = sounds().filter((s) => low(s.name) === low(name) && (!list || low(s.parent.name) === low(list)));
    const best = all.filter((s) => layerOf(s) === layer);
    return best.length ? best : all;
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
      await need(id).update(u);
    },
    add: async (o) => {
      const s = await add(o);
      if (o.play) await start(s);
      look();
      return entry(s);
    },
    // A scene's mix takes the place of everything that plays. Sounds in both go on.
    mix: async ({ list, fade }) => {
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
      await write(changes, fade);
      return failed;
    },
  };
  window.f3dMusic = { list: () => sounds().map(entry) };
  for (const k of Object.keys(does)) window.f3dMusic[k] = inLine(does[k]);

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
    this.all = new Map();     // the same for every sound in Foundry's playlists
    this.usual = USUAL_FADE;
  }

  async start(page) {
    await page.exposeFunction("__f3dMusic", (d) => this.changes(d));
    this.all.clear(); // Foundry's page is new, and reports everything
    await page.evaluate(install);
    this.usual = (await this.run("usual").catch(() => null)) ?? USUAL_FADE;
  }

  changes({ changed, gone, fades = {} }) {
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
    return { list, out };
  }

  // Is there a sound a script line means (its name can also be a file)?
  knows(a) {
    const low = (x) => String(x || "").trim().toLowerCase();
    return /\.(ogg|mp3|wav)$/i.test(a.name) || [...this.all.values()].some((e) => low(e.name) === low(a.name) && (!a.list || low(e.list) === low(a.list)));
  }

  // play, stop, set {id}, stopAll, add {path, name, layer, play}, mix {list}, script, list: see f3dMusic above.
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

module.exports = { Music, cleanMix, parseMusic, MUSIC_WORDS };
