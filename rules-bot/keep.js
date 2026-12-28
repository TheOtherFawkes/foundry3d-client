// Keeps running fights in a file beside the rules bot (fights.json), so they go on where they were when the
// bot is started anew: after it broke down, or when the game is opened again another evening. The music that plays
// is kept the same way (music.json).
// What a fight is made of is bot.js's; here it only becomes text and comes back.
const fs = require("fs");

// Belongs to the running program only: open questions (kept by flows.js), promises, what clients just said.
const PASSING = new Set(["asking", "paying", "measuring", "seen", "hold", "cut"]);

const pack = (v) => {
  if (v instanceof Map) return { $map: [...v].map(pack) };
  if (v instanceof Set) return { $set: [...v].map(pack) };
  if (Array.isArray(v)) return v.map(pack);
  if (v && typeof v === "object") return Object.fromEntries(Object.entries(v).filter(([k, x]) => !PASSING.has(k) && typeof x !== "function").map(([k, x]) => [k, pack(x)]));
  return v;
};
const unpack = (v) => {
  if (Array.isArray(v)) return v.map(unpack);
  if (!v || typeof v !== "object") return v;
  if (Array.isArray(v.$map)) return new Map(v.$map.map(unpack));
  if (Array.isArray(v.$set)) return new Set(v.$set.map(unpack));
  return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, unpack(x)]));
};

// One file for all worlds: { world id: what is kept of it }.
class Keep {
  constructor(file) {
    this.file = file;
    this.texts = {};
    try {
      for (const [world, o] of Object.entries(JSON.parse(fs.readFileSync(file, "utf8")))) this.texts[world] = JSON.stringify(o);
    } catch (e) {
      if (e.code !== "ENOENT") {
        console.warn("What was kept can't be read (" + file + "): " + e.message);
        this.unread = true;
      }
    }
  }
  read(world) {
    return this.texts[world] ? unpack(JSON.parse(this.texts[world])) : null;
  }
  // data = null: nothing to keep. The file is replaced in one go: being stopped halfway leaves the old one.
  write(world, data) {
    const text = data ? JSON.stringify(pack(data)) : undefined;
    if (text === this.texts[world] && !this.unwritten) return;
    if (text) this.texts[world] = text;
    else delete this.texts[world];
    try {
      if (this.unread) fs.copyFileSync(this.file, this.file + ".unreadable"); // kept aside before it is replaced
      this.unread = false;
      fs.writeFileSync(this.file + ".new", "{" + Object.entries(this.texts).map(([w, t]) => JSON.stringify(w) + ":" + t).join(",") + "}");
      fs.renameSync(this.file + ".new", this.file);
      this.told = this.unwritten = false;
    } catch (e) {
      this.unwritten = true; // again next time
      if (!this.told) console.warn("Could not keep this for a restart (" + this.file + "): " + e.message);
      this.told = true;
    }
  }
}

module.exports = { Keep };
