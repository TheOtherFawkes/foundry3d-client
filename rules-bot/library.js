// Asset library delivery.
//
// The GM's copy of the game has the asset library (client/assets and
// client/assets-external, made by tools/import_assets.py); players' copies don't.
// Players download only the files a scene or a character look uses, from
// Foundry's own data folder, so no extra port or setting is needed:
//
//   <Foundry data>/foundry3d-library/<lib>/<path as in that library's index.json>
//   <Foundry data>/foundry3d-library/<lib>/index.json    (the library's list)
//   <Foundry data>/foundry3d-library/modular.json        (character file headers)
//
// One folder for all worlds. Clients ask for missing files with "asset-need"; the
// bot uploads them from the library next to it (only files the index lists),
// skipping files that are there already.
//
// Foundry only takes some file types (no .bin): a .gltf's own buffer files are
// written into it (base64 data URIs) before upload, so a .gltf on the server
// needs only its pictures.

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const FOLDER = "foundry3d-library";
const LIBS = ["assets", "assets-external"];
const MIME = {
  gltf: "model/gltf+json", glb: "model/gltf-binary", obj: "model/obj", mtl: "model/mtl", fbx: "application/octet-stream",
  png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", webp: "image/webp", json: "application/json",
};
const recordPath = path.join(__dirname, "library-uploaded.json");
const catalogCachePath = path.join(__dirname, "library-catalog-cache.json");

// The library folders next to the bot: in a game build rules-bot/ sits beside
// assets/; in the source folder beside client/. FOUNDRY3D_LIBRARY (set by the
// game when it starts the bot) names the folder that holds them.
function findRoots() {
  const roots = {};
  for (const lib of LIBS) {
    const cands = [];
    if (process.env.FOUNDRY3D_LIBRARY) cands.push(path.join(process.env.FOUNDRY3D_LIBRARY, lib));
    cands.push(path.join(__dirname, "..", lib), path.join(__dirname, "..", "client", lib));
    // The external library is never copied into a build; a build inside the
    // project folder ("Test Builds/<build>/rules-bot") uses the project's own.
    if (lib === "assets-external") cands.push(path.join(__dirname, "..", "..", "..", "client", lib));
    // (Git has only the list, not the files: any folder with files goes first)
    const lists = cands.filter((d) => fs.existsSync(path.join(d, "index.json")));
    const hit = lists.find((d) => listDirs(d).length) || lists[0];
    if (hit) roots[lib] = hit;
  }
  return roots;
}

// Pictures go to players shrunk to at most PICTURE_SIDE px a side, in the same
// format and name, so every .gltf and textures.gd read them unchanged (sharp).
// The GM's own library stays full size. Without sharp they go as they are.
const PICTURE_SIDE = 1024;
const PICTURE_TAG = "|s" + PICTURE_SIDE; // in the upload stamp: a new size uploads again
const PICTURE = /\.(png|jpe?g)$/i;
let sharpLib; // undefined = not tried yet, null = couldn't load

function loadSharp() {
  if (sharpLib === undefined) {
    try {
      sharpLib = require("sharp");
    } catch (e) {
      sharpLib = null;
      console.warn("Library: sharp could not load, pictures go to players at full size: " + e.message);
    }
  }
  return sharpLib;
}

// Players' games ask for WebP copies, "webp-<side>/<lib>/<path>.webp", about a tenth of that. Normal
// maps and the like, where a colour is a direction, get less loss. (The above is for older games, and
// for when there is no sharp.)
const SMALL = /^webp-(512|1024|2048)\/(.+)\.webp$/;
const SMALL_TAG = "|webp1"; // in the upload stamp: change it when the copies are made differently

async function smallPicture(buf, key, side, whole) {
  const data = /normal|_orm\b|roughness|metallic/i.test(path.basename(key));
  let img = loadSharp()(buf);
  if (!whole) img = img.resize({ width: side, height: side, fit: "inside", withoutEnlargement: true });
  // exact: the colour under see-through parts stays, or leaves get dark edges.
  return img.webp({ quality: data ? 95 : 90, smartSubsample: true, exact: true }).toBuffer();
}

async function shrinkPicture(buf, file) {
  const sharp = loadSharp();
  if (!sharp) return buf;
  try {
    const img = sharp(buf).resize({ width: PICTURE_SIDE, height: PICTURE_SIDE, fit: "inside", withoutEnlargement: true });
    const out = await (/\.png$/i.test(file) ? img.png({ compressionLevel: 9, palette: false }) : img.jpeg({ quality: 85 })).toBuffer();
    return out.length < buf.length ? out : buf;
  } catch (e) {
    console.warn("Library: could not shrink " + file + ", sending it at full size: " + e.message);
    return buf;
  }
}

function stamp(file) {
  try {
    const st = fs.statSync(file);
    return st.size + "|" + Math.round(st.mtimeMs);
  } catch {
    return "";
  }
}

class Library {
  // upload(dirs, dir, name, base64, mime): saves one file in Foundry (foundry.js uploadLibraryFile).
  constructor(baseUrl, upload) {
    this.baseUrl = baseUrl.replace(/\/+$/, "");
    this.upload = upload;
    this.roots = findRoots();
    this.allowed = new Map(); // "lib/rel" -> file on this computer
    this.dirsMade = new Set();
    this.whole = new Set(); // pictures that go all around the scene: never shrunk
    this.confirmed = new Set(); // keys seen on the server this run
    this.queue = Promise.resolve();
    this.waits = [1000, 3000]; // ms before a failed upload's second and third try
    let rec = {};
    try { rec = JSON.parse(fs.readFileSync(recordPath, "utf8")); } catch {}
    this.record = rec && typeof rec === "object" ? rec : {};
    if (!this.record[this.baseUrl]) this.record[this.baseUrl] = {};
    for (const lib of Object.keys(this.roots)) {
      const root = this.roots[lib];
      let index;
      try { index = JSON.parse(fs.readFileSync(path.join(root, "index.json"), "utf8")); } catch { continue; }
      this.allowed.set(lib + "/index.json", path.join(root, "index.json"));
      for (const e of index.entries || []) {
        for (const rel of [e.path, ...(e.files || [])]) {
          if (typeof rel !== "string" || rel.includes("..") || !/^[A-Za-z0-9_./ -]{1,250}$/.test(rel)) continue;
          this.allowed.set(lib + "/" + rel, path.join(root, rel));
          if (e.category === "sky" || e.category === "backdrop") this.whole.add(lib + "/" + rel);
        }
      }
    }
  }

  available() {
    return Object.keys(this.roots).length > 0;
  }

  // Every character / animation file's header (what client/modular_chars.gd
  // reads), in the order the game reads folders: players without the library
  // build the same characters from this.
  catalog() {
    let cache = {};
    try { cache = JSON.parse(fs.readFileSync(catalogCachePath, "utf8")) || {}; } catch {}
    const out = [];
    const keep = {};
    for (const lib of LIBS) {
      const root = this.roots[lib];
      if (!root) continue;
      for (const sub of ["characters", "animations"]) {
        const dir = path.join(root, sub);
        if (!fs.existsSync(dir)) continue;
        for (const pack of listDirs(dir)) {
          for (const file of modelFiles(path.join(dir, pack), 1)) {
            const rel = path.relative(root, file).split(path.sep).join("/");
            const key = lib + "/" + rel;
            const st = stamp(file);
            let h = cache[key] && cache[key].stamp === st ? cache[key].h : null;
            if (!h) h = header(file);
            keep[key] = { stamp: st, h };
            if (h) out.push({ lib, rel, pack, joints: h.joints, meshes: h.meshes, anims: h.anims });
          }
        }
      }
    }
    try { fs.writeFileSync(catalogCachePath, JSON.stringify(keep)); } catch {}
    return { v: 1, files: out };
  }

  // Bytes to upload for a library file (a .gltf with its buffers written in; pictures shrunk).
  async bytesFor(key) {
    const small = SMALL.exec(key);
    if (small) return smallPicture(fs.readFileSync(this.allowed.get(small[2])), small[2], Number(small[1]), this.whole.has(small[2]));
    const file = this.allowed.get(key);
    const buf = fs.readFileSync(file);
    if (PICTURE.test(file)) return this.whole.has(key) ? buf : shrinkPicture(buf, file);
    if (!file.toLowerCase().endsWith(".gltf")) return buf;
    const j = JSON.parse(buf.toString("utf8"));
    for (const b of j.buffers || []) {
      if (!b.uri || String(b.uri).startsWith("data:")) continue;
      const rel = decodeURIComponent(String(b.uri));
      if (rel.includes("..")) throw new Error("bad buffer path in " + key);
      const data = fs.readFileSync(path.join(path.dirname(file), rel));
      b.uri = "data:application/octet-stream;base64," + data.toString("base64");
    }
    return Buffer.from(JSON.stringify(j), "utf8");
  }

  // null: no clear answer.
  async onServer(key) {
    try {
      const r = await fetch(this.baseUrl + "/" + FOLDER + "/" + key.split("/").map(encodeURIComponent).join("/"), { method: "HEAD" });
      return r.ok || (r.status === 404 ? false : null);
    } catch {
      return null;
    }
  }

  saveRecord() {
    try { fs.writeFileSync(recordPath, JSON.stringify(this.record)); } catch {}
  }

  async put(key, buffer) {
    const parts = (FOLDER + "/" + key).split("/");
    const name = parts.pop();
    const dirs = [];
    for (let i = 1; i <= parts.length; i++) {
      const d = parts.slice(0, i).join("/");
      if (!this.dirsMade.has(d)) dirs.push(d);
    }
    const ext = name.split(".").pop().toLowerCase();
    await this.upload({ dirs, dir: parts.join("/"), name, base64: buffer.toString("base64"), mime: MIME[ext] || "application/octet-stream" });
    for (const d of dirs) this.dirsMade.add(d);
  }

  // As put, but a short hiccup doesn't cost players the file for the evening. left = tries over for all files of
  // this request: with Foundry gone for good, the others don't wait for each one. A try that took long isn't repeated.
  async putAgain(key, buffer, left) {
    for (let n = 0; ; n++) {
      const began = Date.now();
      try {
        return await this.put(key, buffer);
      } catch (e) {
        if (n >= this.waits.length || left.n <= 0 || Date.now() - began > 30000) throw e;
        left.n--;
        console.warn(`Library: upload of ${key} failed (${e.message}), trying again.`);
        await new Promise((r) => setTimeout(r, this.waits[n]));
      }
    }
  }

  // The libraries this computer doesn't have ("assets-external": only the GM's own packs).
  lacks() {
    return LIBS.filter((lib) => !this.allowed.has(lib + "/index.json"));
  }

  // Makes sure these files ("lib/rel") are on the server. Returns {ok, missing}.
  // Jobs run one at a time.
  ensure(keys, tries = 6) {
    const run = this.queue.then(() => this._ensure(keys, tries));
    this.queue = run.catch(() => {});
    return run;
  }

  async _ensure(keys, tries) {
    const rec = this.record[this.baseUrl];
    let ok = 0;
    const missing = [];
    let uploaded = 0;
    const left = { n: tries };
    for (const key of [...new Set(keys)]) {
      if (typeof key !== "string") continue;
      if (key.endsWith(".bin")) { ok++; continue; } // written into its .gltf
      if (key === "modular.json") {
        if (await this.syncCatalog(left).catch((e) => console.error("Could not upload the character list: " + e.message))) ok++;
        else missing.push(key);
        continue;
      }
      const small = SMALL.exec(key);
      const file = this.allowed.get(small ? small[2] : key);
      if (small && !(PICTURE.test(small[2]) && loadSharp())) { missing.push(key); continue; } // (they ask for the picture itself then)
      if (!file || !fs.existsSync(file)) { missing.push(key); continue; }
      // (a .gltf changes on the server when its own .bin changes too)
      const st = stamp(file) + (file.toLowerCase().endsWith(".gltf") ? "|" + stamp(file.slice(0, -5) + ".bin") : "") + (small ? SMALL_TAG : PICTURE.test(file) && loadSharp() ? PICTURE_TAG : "");
      if (this.confirmed.has(key) && rec[key] === st) { ok++; continue; }
      if (rec[key] === st && (await this.onServer(key))) { this.confirmed.add(key); ok++; continue; }
      // (a new build has no record yet: its lists always go up, they may name new files)
      if (!rec[key] && !key.endsWith("/index.json") && (await this.onServer(key))) { rec[key] = st; this.confirmed.add(key); ok++; continue; }
      try {
        await this.putAgain(key, await this.bytesFor(key), left);
        rec[key] = st;
        this.confirmed.add(key);
        ok++;
        uploaded++;
        if (uploaded % 20 === 0) this.saveRecord();
      } catch (e) {
        console.error("Could not upload library file " + key + ": " + e.message);
        missing.push(key);
      }
    }
    if (uploaded) {
      this.saveRecord();
      console.log(`Library: uploaded ${uploaded} file(s) to Foundry (${FOLDER}/).`);
    }
    for (const m of missing) console.warn("Library: not available for players: " + m);
    return { ok, missing };
  }

  // A library without characters: the list of a GM who has them stays. With none there, players get the empty one.
  async syncCatalog(left) {
    const list = this.catalog();
    if (!list.files.length) {
      const there = await this.onServer("modular.json");
      if (there !== false) return there;
      this.confirmed.delete("modular.json");
      left = { n: 0 }; // (no second try without asking again)
    }
    const text = JSON.stringify(list);
    const hash = crypto.createHash("sha256").update(text).digest("hex").slice(0, 16);
    const rec = this.record[this.baseUrl];
    if (rec["modular.json"] === hash && (this.confirmed.has("modular.json") || (await this.onServer("modular.json")))) {
      this.confirmed.add("modular.json");
      return true;
    }
    await this.putAgain("modular.json", Buffer.from(text, "utf8"), left);
    rec["modular.json"] = hash;
    this.confirmed.add("modular.json");
    this.saveRecord();
    return true;
  }

  // At start: the libraries' lists and the character catalog. The bot waits for this before it lets anybody in:
  // what fails is tried again after that.
  async syncIndexes() {
    const r = await this.ensure([...Object.keys(this.roots).map((lib) => lib + "/index.json"), "modular.json"], 0);
    if (r.missing.length) this.ensure(r.missing).catch((e) => console.error("Could not share the asset library list: " + e.message));
    return r;
  }
}

function listDirs(dir) {
  try {
    return fs.readdirSync(dir, { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name).sort(cmp);
  } catch {
    return [];
  }
}

function cmp(a, b) {
  return a < b ? -1 : a > b ? 1 : 0;
}

// Like modular_chars.gd _model_files: the pack's .gltf/.glb files; subfolders
// only when the pack folder has none of its own.
function modelFiles(dir, depth) {
  let out = [];
  let names = [];
  try { names = fs.readdirSync(dir, { withFileTypes: true }); } catch { return out; }
  for (const f of names.filter((d) => d.isFile()).map((d) => d.name).sort(cmp)) {
    if (/\.(gltf|glb)$/i.test(f)) out.push(path.join(dir, f));
  }
  if (depth > 0 && out.length === 0) {
    for (const d of listDirs(dir)) out = out.concat(modelFiles(path.join(dir, d), depth - 1));
  }
  return out;
}

// Like modular_chars.gd _header: skin bone names (sorted), skinned mesh names,
// animation count; null when the file has no skin.
function header(file) {
  try {
    const buf = fs.readFileSync(file);
    let j;
    if (file.toLowerCase().endsWith(".glb")) {
      if (buf.length < 20 || buf.toString("latin1", 0, 4) !== "glTF") return null;
      const n = buf.readUInt32LE(12);
      j = JSON.parse(buf.toString("utf8", 20, 20 + n));
    } else {
      j = JSON.parse(buf.toString("utf8"));
    }
    if (!Array.isArray(j.skins) || j.skins.length === 0) return null;
    const nodes = j.nodes || [];
    const joints = (j.skins[0].joints || []).filter((i) => i >= 0 && i < nodes.length).map((i) => String(nodes[i].name || "")).sort(cmp);
    const meshes = nodes.filter((n) => n && n.mesh !== undefined && n.skin !== undefined && n.name).map((n) => String(n.name));
    return { joints, meshes, anims: Array.isArray(j.animations) ? j.animations.length : 0 };
  } catch {
    return null;
  }
}

module.exports = { Library, FOLDER };
