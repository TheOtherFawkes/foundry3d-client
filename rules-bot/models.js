// Imported 3D models (client/custom_models.gd) on their way into Foundry's data folder,
// foundry3d-models/<id>.glb (id = the first 16 hex digits of the file's SHA-256). They may be
// as big as they like, a whole scene say, but servers in front of a Foundry often take no more
// than 100 MB at once: bigger ones than PART lie there as <id>.000.glb, <id>.001.glb ... and
// <id>.json {bytes, parts}, which comes last. What is there already isn't sent again.
const fs = require("fs");
const os = require("os");
const path = require("path");
const crypto = require("crypto");

const PART = 16 * 1024 * 1024;
const valid = (id) => /^[0-9a-f]{16}$/.test(id);

class Models {
  // save({ name, base64 }) stores one file, list({ id }) says which files of a model are there.
  constructor(save, list) {
    this.save = save;
    this.list = list;
    this.jobs = new Map(); // id -> who waits for it: [progress, ...], and the promise
  }

  async has(id) {
    const names = await this.list({ id });
    return names.includes(id + ".glb") || names.includes(id + ".json");
  }

  // The model as a file on this computer: the GM's game beside the bot keeps them there. Else null.
  local(id) {
    const dir = process.env.FOUNDRY3D_MODELS;
    const file = dir && valid(id) ? path.join(dir, id + ".glb") : "";
    return file && fs.existsSync(file) ? file : null;
  }

  // One that comes in pieces is put together here.
  tempFile(id, from) {
    return path.join(os.tmpdir(), `foundry3d-${id}-${String(from).replace(/\W/g, "")}.glb`);
  }

  // Delete temp files of models, named foundry3d-<16 hex>-<user>.glb (as tempFile makes
  // them). With `from`, only those of that user. A file whose id is in this.jobs (it is
  // being stored) is kept. Files changed less than `age` milliseconds ago are kept.
  // Any error is ignored.
  clean(from = "", age = 0) {
    try {
      const user = String(from).replace(/\W/g, "");
      const re = /^foundry3d-([0-9a-f]{16})-([A-Za-z0-9_]+)\.glb$/;
      for (const n of fs.readdirSync(os.tmpdir())) {
        const m = re.exec(n);
        if (!m || (from && m[2] !== user) || this.jobs.has(m[1])) continue;
        try {
          if (Date.now() - fs.statSync(path.join(os.tmpdir(), n)).mtimeMs < age) continue;
          fs.unlinkSync(path.join(os.tmpdir(), n));
        } catch {}
      }
    } catch {}
  }

  // Checks it and stores it. onPart(0 to 1).
  store(id, file, onPart = () => {}) {
    const running = this.jobs.get(id);
    if (running) {
      running.tell.push(onPart);
      return running.done;
    }
    const tell = [onPart];
    const done = this._store(id, file, (v) => tell.forEach((f) => f(v))).finally(() => this.jobs.delete(id));
    this.jobs.set(id, { tell, done });
    return done;
  }

  async _store(id, file, onPart) {
    const size = fs.statSync(file).size;
    const hash = crypto.createHash("sha256");
    for await (const b of fs.createReadStream(file)) hash.update(b);
    if (hash.digest("hex").slice(0, 16) !== id) throw new Error("The model arrived damaged. Try again.");
    const f = await fs.promises.open(file);
    try {
      const read = async (at, n) => (await f.read(Buffer.alloc(n), 0, n, at)).buffer;
      if ((await read(0, 4)).toString("latin1") !== "glTF") throw new Error("That isn't a GLB model.");
      const there = await this.list({ id });
      if (there.includes(id + ".glb") || there.includes(id + ".json")) return size;
      const parts = Math.ceil(size / PART);
      for (let i = 0; i < parts; i++) {
        const name = parts === 1 ? id + ".glb" : `${id}.${String(i).padStart(3, "0")}.glb`;
        if (!there.includes(name)) await this._try({ name, base64: (await read(i * PART, Math.min(PART, size - i * PART))).toString("base64") });
        onPart((i + 1) / parts);
      }
      if (parts > 1) await this._try({ name: id + ".json", base64: Buffer.from(JSON.stringify({ bytes: size, parts })).toString("base64") });
      return size;
    } finally {
      await f.close();
    }
  }

  // Once more when the connection was lost in between.
  async _try(arg) {
    for (let n = 0; ; n++) {
      try {
        return await this.save(arg);
      } catch (e) {
        if (n >= 4) throw e;
        await new Promise((r) => setTimeout(r, 1000 * 2 ** n));
      }
    }
  }
}

module.exports = { Models, valid, PART };
