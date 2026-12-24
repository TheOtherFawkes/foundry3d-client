// Loads the rules of the Foundry world's game system. Each game system is one
// folder, systems/<Foundry system id>/ (see systems/README.md). Nothing in this
// file knows a game system.

const fs = require("fs");
const path = require("path");
const Core = require("./core.js");
const Import = require("./sheet_import.js");

const METRES = 1.5; // one grid square, as client/models.gd SQUARE
const INTERFACE = 2; // goes up when a rules module written for an older bot would no longer work
const SHIPPED = path.join(__dirname, "systems");
const LOCAL = path.join(__dirname, "systems-local"); // the GM's own numbers: updates never touch them

const isObject = (v) => !!v && typeof v === "object" && !Array.isArray(v);

// b over a: objects are merged, everything else (numbers, texts, lists) is replaced.
function merge(a, b) {
  if (!isObject(a) || !isObject(b)) return b === undefined ? a : b;
  const out = { ...a };
  for (const k of Object.keys(b)) out[k] = merge(a[k], b[k]);
  return out;
}

const readJson = (file) => JSON.parse(fs.readFileSync(file, "utf8"));

// Every .json file of a folder: { file name without .json: its content }.
function readData(dir) {
  const out = {};
  if (!fs.existsSync(dir)) return out;
  for (const f of fs.readdirSync(dir).filter((n) => n.endsWith(".json"))) {
    try {
      out[f.slice(0, -5)] = readJson(path.join(dir, f));
    } catch (e) {
      throw new Error(`${path.join(dir, f)} could not be read: ${e.message}`);
    }
  }
  return out;
}

// A system's folder as { id, title, data, source }, or null if there is none.
// extra: more of the GM's own numbers, shaped like the data.
function read(id, extra = {}) {
  if (!/^[\w-]+$/.test(String(id || ""))) return null;
  const dir = path.join(SHIPPED, id);
  if (!fs.existsSync(path.join(dir, "manifest.json"))) return null;
  const manifest = readJson(path.join(dir, "manifest.json"));
  if (manifest.id !== id) throw new Error(`its manifest.json says "${manifest.id}", but the folder is called "${id}"`);
  if (manifest.interface !== INTERFACE) throw new Error(`it is written for interface ${manifest.interface}, this bot has ${INTERFACE}`);
  return {
    id, title: String(manifest.title || id),
    data: merge(merge(readData(path.join(dir, "data")), extra), readData(path.join(LOCAL, id))),
    source: fs.readFileSync(path.join(dir, "rules.js"), "utf8"),
    importer: fs.existsSync(path.join(dir, "import.js")) ? path.join(dir, "import.js") : "",
  };
}

// Puts the rules into the bot's Foundry page, as globalThis.foundry3dRules (and core.js, which every
// game system needs, as foundry3dCore).
// Returns { id, title, can, data, importer }: can = the names of the rules it has, data = its data/*.json,
// importer = its import.js, or null. Without a
// folder for this system, or with a broken one, can and data are empty and the game runs on.
async function start(page, id, extra) {
  const none = { id, title: "", can: [], data: {}, importer: null };
  try {
    const m = read(id, extra);
    if (!m) {
      await page.evaluate(Core.install, {});
      console.warn(`No rules module for the game system '${id}': scenes, movement, hit points and ability tests work, attacks are off.`);
      return none;
    }
    const importer = m.importer ? require(m.importer)(m.data, Import.tools) : null;
    await page.evaluate(Core.install, m.data.system || {});
    const can = await page.evaluate(`(() => {
const module = { exports: null };
${m.source}
;globalThis.foundry3dRules = module.exports(${JSON.stringify({ ...m.data, metresPerSquare: METRES })});
return Object.keys(globalThis.foundry3dRules);
})()`);
    console.log(`Rules module: ${m.title} (${can.join(", ")}).`);
    return { id, title: m.title, can, data: m.data, importer };
  } catch (e) {
    console.error(`The rules module for '${id}' could not be loaded, attacks are off: ${e.message}`);
    await page.evaluate(Core.install, {});
    return none;
  }
}

// The module's picture behind the log-in screens, or null.
function splash(id) {
  if (!/^[\w-]+$/.test(String(id || ""))) return null;
  return ["jpg", "png", "webp"].map((e) => path.join(SHIPPED, id, "splash." + e)).find((f) => fs.existsSync(f)) || null;
}

module.exports = { METRES, start, read, merge, splash };
