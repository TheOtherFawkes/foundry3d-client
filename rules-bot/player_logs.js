// The logs that players' games send (client/log_sender.gd), written on this computer: one folder per
// player in FOUNDRY3D_LOGS (the game that started us says where: logs/from players/ beside it),
// else player-logs/ here. Nothing of them is kept in Foundry, and nobody else gets them.
//   <date_time>.log          a whole session, from when the player's window closed (or their next start)
//   <date_time> error 1.log  the last lines before something went wrong, as soon as it did
const fs = require("fs");
const path = require("path");
const zlib = require("zlib");

const MOST = 20 * 1024 * 1024; // bytes of one log as it is sent (gzip)
const MOST_TEXT = 200 * 1024 * 1024;
const KEEP = 60; // files per player
const PIECE = 30000;

const ASK = 1024 * 1024 * 1024; // bytes over which the logs of one folder ask before the oldest are deleted

class PlayerLogs {
  // send(message); people() -> [{ id, name }]; need(key, q) -> Promise of true/false; ask = the byte limit to compare with
  constructor(folder, { send, people, need, ask }) {
    Object.assign(this, { folder, send, people, need, ask: ask || ASK });
    this.coming = new Map(); // user id -> the log on its way from them
    this.yes = new Set(); // folders the GM said yes to keep more than ASK
    this.asked = new Set(); // folders whose need has already been called
  }

  // True: the message was one of ours.
  message(from, msg) {
    if (msg.type === "log-hello") this.send({ to: from, type: "log-ready" });
    else if (msg.type === "log-part") this.part(from, msg);
    else return false;
    return true;
  }

  part(from, msg) {
    const id = String(msg.id || ""), i = Number(msg.i), of = Number(msg.of);
    const session = String(msg.session || ""), n = Number(msg.n) || 0, full = msg.kind === "full";
    if (!/^\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d(_\d+)?$/.test(session) || !Number.isInteger(i) || !Number.isInteger(of) || !(i >= 0 && i < of && of <= MOST / PIECE)
      || !(Number.isInteger(n) && n >= 0 && n < 1000)) return;
    if (i === 0) this.coming.set(from, { id, of, parts: [] });
    const c = this.coming.get(from);
    if (!c || c.id !== id) return void (i === of - 1 && this.send({ to: from, type: "log-again", id }));
    if (c.of !== of || c.parts.length !== i) {
      this.coming.delete(from);
      return void this.send({ to: from, type: "log-again", id });
    }
    c.parts.push(Buffer.from(String(msg.data || ""), "base64").subarray(0, PIECE));
    if (c.parts.length < of) return;
    this.coming.delete(from);
    this.write(from, session + (full ? "" : ` error ${n}`) + ".log", Buffer.concat(c.parts))
      .then(() => this.send({ to: from, type: "log-got", id }))
      .catch((e) => console.warn("Could not keep a player's log: " + e.message));
  }

  async write(from, file, data) {
    const text = zlib.gunzipSync(data, { maxOutputLength: MOST_TEXT });
    const dir = path.join(this.folder, folderName(from, await this.people()));
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, file), text);
    const all = fs.readdirSync(dir).filter((f) => f.endsWith(".log")).sort();
    for (const f of all.slice(0, Math.max(0, all.length - KEEP))) if (f !== file) fs.unlinkSync(path.join(dir, f));
    console.log("A player's log came in: " + path.join(path.basename(dir), file));
    this.sizeRule(dir, file);
  }

  // After the new file: if the folder's logs are over ask and it has not said yes, ask, then delete the oldest (never the new file) until they fit.
  sizeRule(dir, file) {
    if (this.total(dir) <= this.ask || this.yes.has(path.basename(dir))) return;
    const name = path.basename(dir);
    if (this.need && !this.asked.has(name)) {
      this.asked.add(name);
      this.need(`logs ${name}`, { name: name, title: "Many logs?", text: `The logs of ${name} take more than 1024 MB on this computer. Keep more? Otherwise the oldest are deleted.` }).then((ok) => { if (ok) this.yes.add(name); });
    }
    while (this.total(dir) > this.ask && !this.yes.has(name)) {
      const victim = fs.readdirSync(dir).filter((f) => f.endsWith(".log") && f !== file).sort()[0];
      if (!victim) break;
      fs.unlinkSync(path.join(dir, victim));
    }
  }

  // The bytes the folder's .log files take.
  total(dir) {
    let t = 0;
    for (const f of fs.readdirSync(dir).filter((f) => f.endsWith(".log"))) t += fs.statSync(path.join(dir, f)).size;
    return t;
  }
}

// The player's name in Foundry as a folder; with their id where another one would get the same.
function folderName(id, people) {
  const plain = (name) => String(name || "").replace(/[^\p{L}\p{N} ._-]/gu, "_").replace(/^[. ]+|[. ]+$/g, "").slice(0, 60);
  const me = plain(people.find((p) => p.id === id)?.name);
  const same = people.some((p) => p.id !== id && plain(p.name).toLowerCase() === me.toLowerCase());
  const free = me && !same && !/^(con|prn|aux|nul|com\d|lpt\d)(\.|$)/i.test(me);
  return free ? me : `${me || "player"} ${String(id).replace(/[^\w-]/g, "")}`;
}

module.exports = { PlayerLogs, folderName };
