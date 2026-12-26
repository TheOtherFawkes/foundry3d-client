// Foundry's playlists and its data folder, for the checks of the music (check_music.js, check_playlist.js).
const path = require("path");
const { wait, newId, clone, List, Hooks, Doc, files } = require("./stand_in");

// slow: ms Foundry takes to answer a write; writes: how many there were; played: how many would have made it play.
const now = { slow: 0, writes: 0, played: 0 };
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
class Playlist extends Doc {
  documentName = "Playlist";
  constructor(d) { super({ mode: 0, playing: false, sorting: "a", channel: "music", fade: null, seed: null, ...d }); this.id = newId("list"); Object.defineProperty(this, "sounds", { value: new List() }); }
  static async create(d) { const p = new Playlist(d); game.playlists.push(p); Hooks.call("createPlaylist", p); return p; }
  async delete() { game.playlists.drop(this); Hooks.call("deletePlaylist", this); }
  async createEmbeddedDocuments(_t, l) { return l.map((d) => { const s = new PlaylistSound(d, this); this.sounds.push(s); Hooks.call("createPlaylistSound", s); return s; }); }
  async updateEmbeddedDocuments(_t, l) {
    if (now.slow) await wait(now.slow);
    now.writes++;
    if (l.some((c) => c.playing)) now.played++;
    for (const { _id, ...c } of l) mix(this.sounds.get(_id), spread(c));
    for (const { _id, ...c } of l) { const s = this.sounds.get(_id); s.sync(); Hooks.call("updatePlaylistSound", s, c); } // (the error comes before the hook, as there)
  }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) { const s = this.sounds.get(id); this.sounds.drop(s); Hooks.call("deletePlaylistSound", s); } }
  async update(c) {
    if (now.slow) await wait(now.slow);
    const { sounds, ...own } = c;
    mix(this, spread(own));
    if (sounds) await this.updateEmbeddedDocuments("PlaylistSound", sounds);
    Hooks.call("updatePlaylist", this, c);
    return this;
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

module.exports = { now, lengths, folders, Playlist, PlaylistSound };
