// Rules bot: logs into Foundry as its own GM user in a headless browser and
// does everything for the players. Godot clients talk to it through Foundry's
// own connection (the "foundry3d" module's messages), so no extra port is needed.
//
//   node bot.js     (needs Foundry running, the world launched, and the foundry3d module enabled)

const fs = require("fs");
const path = require("path");
const F = require("./foundry.js");
const T = require("./triggers.js");
const Mac = require("./macros.js");
const Imp = require("./sheet_import.js");
const { Library } = require("./library.js");

const MODULE_EVENT = "module.foundry3d";
const configPath = path.join(__dirname, "config.json");

// The game client can start this bot itself (Join as GM). It then passes the
// server and the bot's login in FOUNDRY3D_* environment variables, which win over
// config.json; config.json is only needed when the bot is started by hand.
function loadConfig() {
  const defaults = JSON.parse(
    fs.readFileSync(path.join(__dirname, "config.example.json"), "utf8")
  );
  const file = fs.existsSync(configPath) ? JSON.parse(fs.readFileSync(configPath, "utf8")) : null;
  const env = {};
  if (process.env.FOUNDRY3D_URL) env.foundryUrl = process.env.FOUNDRY3D_URL;
  if (process.env.FOUNDRY3D_BOT_USER) env.botUser = process.env.FOUNDRY3D_BOT_USER;
  if (process.env.FOUNDRY3D_BOT_PASSWORD !== undefined) env.botPassword = process.env.FOUNDRY3D_BOT_PASSWORD;
  if (!file && !env.foundryUrl) {
    console.error(
      "Missing config.json. Copy config.example.json to config.json and fill in the bot's Foundry user and password."
    );
    process.exit(1);
  }
  return { ...defaults, ...(file || {}), ...env };
}

const config = loadConfig();

// Started by the game client: stop when the client closes (its pipe to us ends).
if (process.env.FOUNDRY3D_CHILD) {
  process.stdin.on("end", () => process.exit(0));
  process.stdin.on("error", () => process.exit(0));
  process.stdin.resume();
}

// ---------- Foundry side ----------

let page = null;

async function startFoundry() {
  const { chromium } = require("playwright");
  const profileDir = path.join(__dirname, ".browser-profile");
  const context = await chromium.launchPersistentContext(profileDir, {
    headless: !config.showBrowser,
  });
  page = context.pages()[0] || (await context.newPage());

  // Messages and connection changes inside the Foundry tab are passed to this script.
  await page.exposeFunction("__f3dIncoming", (data) => onMessage(data));
  await page.exposeFunction("__f3dUser", (userId, connected) => onUserConnection(userId, connected));

  const base = config.foundryUrl.replace(/\/+$/, "");
  console.log("Opening Foundry at " + base);
  // Foundry can be slow to answer right after it starts (or while it is busy),
  // so the join page gets a long wait and a few more tries.
  await gotoWithRetry(base + "/join");

  if (!page.url().includes("/join") && !page.url().includes("/game")) {
    throw new Error(
      "Foundry did not show its join page (it showed " +
        page.url() +
        "). Launch your world in Foundry first."
    );
  }

  if (page.url().includes("/join")) {
    // Foundry v14 builds the join form with JavaScript after the page loads, and
    // the user field has changed between builds: a text box on some (e.g. 14.367),
    // a dropdown on others. Wait for it, then handle whichever is there.
    const USER_FIELD =
      '#join-username, select[name="userId"], select[name="userid"], input[name="username"]';
    let field;
    try {
      field = page.locator(USER_FIELD).first();
      await field.waitFor({ state: "visible", timeout: 30000 });
    } catch {
      throw new Error(
        "Foundry's join form did not appear within 30 seconds. Check that the world is launched and that " +
          base + "/join shows the join form in a normal browser."
      );
    }

    const tag = await field.evaluate((el) => el.tagName.toLowerCase());
    if (tag === "select") {
      // Dropdown builds: wait until it has users, then pick ours by name.
      await page.waitForFunction(
        (sel) => {
          const s = document.querySelector(sel);
          return !!s && [...s.options].some((o) => o.value);
        },
        USER_FIELD,
        { timeout: 30000 }
      ).catch(() => {});
      const users = await field.evaluate((s) =>
        [...s.options]
          .filter((o) => o.value)
          .map((o) => ({ value: o.value, name: o.textContent.trim(), disabled: o.disabled }))
      );
      const wanted = String(config.botUser || "").trim().toLowerCase();
      const match = users.find((u) => u.name.toLowerCase() === wanted);
      if (!match) {
        throw new Error(
          "Foundry has no user named '" + config.botUser + "'. Users found: " +
            (users.map((u) => u.name).join(", ") || "none") +
            ". Create it (Gamemaster role) or fix botUser in config.json."
        );
      }
      if (match.disabled) {
        throw new Error(
          "'" + match.name + "' is already logged into Foundry somewhere else. Log that session out, then start the bot again."
        );
      }
      await field.selectOption(match.value);
    } else {
      // Text-box builds: type the name.
      await field.fill(String(config.botUser || ""));
    }

    const form = field.locator("xpath=ancestor::form");
    await form.locator('input[type="password"]').first().fill(config.botPassword || "");
    await form.locator('button[name="join"], button[type="submit"]').first().click();
    await page.waitForURL(/\/game/, { timeout: 30000 }).catch(() => {
      throw new Error(
        "Could not log in as '" + config.botUser + "'. Check the name and password in config.json, and that this user isn't already logged in somewhere else."
      );
    });
  }

  await waitForGame();
  let s = await page.evaluate(F.checkSession);
  if (!s.isGM) throw new Error("'" + config.botUser + "' must be a Gamemaster user in Foundry.");
  if (!s.noCanvas) {
    await page.evaluate(F.disableCanvas);
    await page.reload({ waitUntil: "domcontentloaded", timeout: 90000 });
    await waitForGame();
    s = await page.evaluate(F.checkSession);
  }
  if (!s.moduleActive) {
    throw new Error(
      "The 'foundry3d' module is not enabled in this world. Install it (see README) and enable it under Manage Modules."
    );
  }
  if (s.systemId !== "morkborg") {
    console.warn("Warning: this world uses '" + s.systemId + "', not Mörk Borg (morkborg).");
  }

  // Listen for the clients' messages and for players connecting or leaving.
  await page.evaluate((event) => {
    game.socket.on(event, (data) => window.__f3dIncoming(data));
    Hooks.on("userConnected", (user, connected) => window.__f3dUser(user.id, connected));
  }, MODULE_EVENT);

  worldName = s.world;

  page.on("close", () => {
    console.error("The Foundry tab closed. Restart the bot.");
    page = null;
  });
}

// Opens a page, trying again (up to 4 times, waiting longer each time) when
// Foundry doesn't answer in time.
async function gotoWithRetry(url) {
  let last;
  for (let attempt = 1; attempt <= 4; attempt++) {
    try {
      await page.goto(url, { waitUntil: "domcontentloaded", timeout: 60000 });
      return;
    } catch (e) {
      last = e;
      console.warn(`Foundry didn't open in time (try ${attempt} of 4): ${e.message.split("\n")[0]}`);
      await new Promise((r) => setTimeout(r, 3000 * attempt));
    }
  }
  throw new Error("Foundry did not answer at " + url + " (" + (last ? last.message.split("\n")[0] : "no answer") + "). Is it running?");
}

async function waitForGame() {
  await page.waitForFunction(() => window.game && window.game.ready, null, {
    timeout: 90000,
  });
}

async function foundry(fn, arg) {
  if (!page) throw new Error("The rules bot is not connected to Foundry.");
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error("Foundry did not answer in time.")), 20000);
  });
  try {
    return await Promise.race([page.evaluate(fn, arg), timeout]);
  } finally {
    clearTimeout(timer);
  }
}

// Uploads can take a while (big model files): their own, longer time limit.
async function foundryLong(fn, arg, ms) {
  if (!page) throw new Error("The rules bot is not connected to Foundry.");
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error("Foundry did not answer in time.")), ms);
  });
  try {
    return await Promise.race([page.evaluate(fn, arg), timeout]);
  } finally {
    clearTimeout(timer);
  }
}

// The asset library players download from (library.js).
const library = new Library(config.foundryUrl, (arg) => foundryLong(F.uploadLibraryFile, arg, 300000));

// Send a message to the clients through Foundry. `to` is a user id, or "all".
function send(data) {
  if (!page) return;
  page
    .evaluate(([event, d]) => game.socket.emit(event, d), [MODULE_EVENT, data])
    .catch((e) => console.error("Could not send to clients: " + e.message));
}

// ---------- Players ----------

const sessions = new Map(); // Foundry user id -> { actorId, sceneId, tokenId, character }
// "Play as": GM user id -> the token they play, shaped like a session plus
// { enemy, ownerId } (ownerId = the joined player whose character it is, else null).
const possessed = new Map();
let syncSceneId = null; // the blank Foundry scene that holds every token

// Enemy kinds the DM can place. Each becomes a Mörk Borg creature actor in Foundry
// (folder "3D Enemies") the first time it is used; change the stats there.
// The client picks the 3D model by the kind's id.
const ENEMY_TYPES = {
  "skeleton-minion": { name: "Skeleton Minion", hp: 4, armor: "", attack: "Claws d4", morale: 12 },
  "skeleton-warrior": { name: "Skeleton Warrior", hp: 8, armor: "-d2", attack: "Rusty sword d6", morale: 12 },
  "skeleton-rogue": { name: "Skeleton Rogue", hp: 6, armor: "", attack: "Dagger d4", morale: 12 },
  "skeleton-mage": { name: "Skeleton Mage", hp: 5, armor: "", attack: "Grave bolt d6", morale: 12 },
};
const ATTACK_DR = 12; // Mörk Borg's default difficulty for attacks

// The torch players light and douse themselves: radii in grid squares. Editable data:
// put "torch": {...} in config.json to change it. A light set on a token in Foundry
// is that character's own torch: dousing remembers it, lighting brings it back.
const TORCH = (() => {
  const t = config.torch && typeof config.torch === "object" ? config.torch : {};
  const radius = (v, or) => (Number.isFinite(Number(v)) && Number(v) >= 0 ? Number(v) : or);
  const bright = radius(t.bright, 2);
  const color = String(t.color || "").replace("#", "");
  return { bright, dim: Math.max(bright, radius(t.dim, 4), 0.5), color: "#" + (/^[0-9a-f]{6}$/i.test(color) ? color : "ffa04a") };
})();

// Light rules: DR changes for attacks, by who can see whom. Editable data:
// put "lightRules": {...} in config.json to change them (0 turns one off).
// Modules can also change the result in Foundry's "foundry3d.lightCheck" hook.
const LIGHT_RULES = {
  targetUnseen: 2,    // the attacker can't see the target (it's dark there, no darkvision): harder
  attackerUnseen: -2, // the target can't see the attacker: easier
  attackerInDark: 0,  // the attacker stands in darkness
  targetInDark: 0,    // the target stands in darkness
  ...(config.lightRules && typeof config.lightRules === "object" ? config.lightRules : {}),
};
const LIGHT_NAMES = ["dark", "dim", "bright"];

// Who is lit and who sees whom. raw comes from the client that saw the scene:
// {a: attacker's light 0-2, b: target's, los: no wall between, dist: squares}.
// Vision is Foundry's (token sight / detection modes, see foundry.js visionOf).
function lightInfo(raw, attackerVision, targetVision) {
  const r = raw && typeof raw === "object" ? raw : {};
  const lvl = (v) => (shownLighting ? Math.max(0, Math.min(2, Math.round(Number(v)))) || 0 : 2);
  const a = lvl(r.a), b = lvl(r.b);
  const los = r.los !== false;
  const dist = Number.isFinite(Number(r.dist)) ? Math.max(0, Number(r.dist)) : 1;
  const sees = (v, other) => {
    if (v && Number(v.senses) >= dist) return true; // tremorsense, blindsight and the like
    if (!los) return false;
    if (other > 0) return true;
    return !!(v && v.mode === "darkvision" && Number(v.range) >= dist);
  };
  const aSees = sees(attackerVision, b);
  const bSees = sees(targetVision, a);
  let drMod = 0;
  const notes = [];
  const add = (key, text) => {
    const m = Number(LIGHT_RULES[key]) || 0;
    if (m) { drMod += m; notes.push(`${text} (DR ${m > 0 ? "+" : ""}${m})`); }
  };
  if (!aSees) add("targetUnseen", "can't see the target");
  if (!bSees) add("attackerUnseen", "unseen by the target");
  if (a === 0) add("attackerInDark", "attacker in darkness");
  if (b === 0) add("targetInDark", "target in darkness");
  return {
    lighting: shownLighting, los, distance: Math.round(dist * 100) / 100,
    attacker: { light: LIGHT_NAMES[a], sees: aSees }, target: { light: LIGHT_NAMES[b], sees: bSees },
    drMod, note: notes.length ? "Light: " + notes.join(", ") : "",
  };
}
const MAX_ENEMIES_PER_REQUEST = 50;
const attackLog = new Map(); // attack id -> { targetId, hpBefore, attacker, targetName }
let nextAttackId = 1;

// Players send their path 5 times a second; their token in Foundry is written at
// most once a second (each write is a database write).
const pendingMoves = new Map(); // user id -> { x, z }
const dms = new Map(); // Foundry user id -> { name } for Gamemaster users using the DM client

// Scenes are saved in Foundry's data folder (worlds/<world>/foundry3d-scenes/) and
// copied to rules-bot/scenes/ on the host.
const localScenesDir = path.join(__dirname, "scenes");
const MAX_SCENE_BYTES = 256 * 1024 * 1024; // a safety limit only (client/scene_upload.gd MAX_BYTES)
const MAX_MODEL_BYTES = 8 * 1024 * 1024; // imported character models (client/custom_models.gd MAX_BYTES)
const MAX_ASSET_BYTES = 10 * 1024 * 1024; // the DM's own textures and sounds (client/asset_upload.gd MAX_BYTES)
// What each kind of file must start with (a renamed file of another kind is refused).
const ASSET_TYPES = {
  png: { kind: "texture", mime: "image/png", ok: (b) => b.toString("latin1", 0, 4) === "\x89PNG" },
  jpg: { kind: "texture", mime: "image/jpeg", ok: (b) => b[0] === 0xff && b[1] === 0xd8 },
  jpeg: { kind: "texture", mime: "image/jpeg", ok: (b) => b[0] === 0xff && b[1] === 0xd8 },
  webp: { kind: "texture", mime: "image/webp", ok: (b) => b.toString("latin1", 0, 4) === "RIFF" && b.toString("latin1", 8, 12) === "WEBP" },
  ogg: { kind: "sound", mime: "audio/ogg", ok: (b) => b.toString("latin1", 0, 4) === "OggS" },
  wav: { kind: "sound", mime: "audio/wav", ok: (b) => b.toString("latin1", 0, 4) === "RIFF" && b.toString("latin1", 8, 12) === "WAVE" },
  mp3: { kind: "sound", mime: "audio/mpeg", ok: (b) => b.toString("latin1", 0, 3) === "ID3" || (b[0] === 0xff && (b[1] & 0xe0) === 0xe0) },
};

// The scene the DM is showing to players: { name, path, version }. Kept in
// current-scene.json so a bot restart doesn't forget it.
const currentScenePath = path.join(__dirname, "current-scene.json");
let currentScene = null;
try {
  const c = JSON.parse(fs.readFileSync(currentScenePath, "utf8"));
  if (c && typeof c.name === "string" && typeof c.path === "string") currentScene = c;
} catch {
  // no scene shown yet
}

// Doors of the shown scene: key "x,z" -> { kind, lock, name }; open ones in doorOpen.
// The key matches the clients' (two decimals).
let shownDoors = new Map();
const doorOpen = new Set();
// "x,z,y" with two decimals, the level included so doors stacked on levels differ.
const doorKey = (x, z, y) => (x + 0).toFixed(2) + "," + (z + 0).toFixed(2) + "," + ((y || 0) + 0).toFixed(2);

const lockChanged = new Map(); // door key -> locked, as scripts left it (until another scene is shown)

let shownSpawn = null; // the shown scene's spawn point [x, z, level], or null
const shownName = () => (currentScene ? currentScene.name : "");

let shownLighting = false; // the shown scene uses lighting (else everything counts as bright)
let shownProps = [];        // the shown scene's objects (names for MOVE / PATROL)

function setShownDoors(scene) {
  shownSpawn = scene && Array.isArray(scene.spawn) ? scene.spawn : null;
  shownLighting = !!(scene && scene.lighting && scene.lighting.on);
  shownProps = scene && Array.isArray(scene.props) ? scene.props : [];
  shownDoors = new Map();
  for (const d of (scene && scene.doors) || []) {
    const key = doorKey(d[0], d[1], d[5]);
    shownDoors.set(key, { kind: d[2] || 0, lock: lockChanged.has(key) ? lockChanged.get(key) : !!d[3], name: d[4] || "", x: d[0], z: d[1], y: d[5] || 0 });
  }
  for (const k of [...doorOpen]) if (!shownDoors.has(k)) doorOpen.delete(k);
}

// Every real door (not a doorway) with that name; doors may share a name (double doors).
function doorsNamed(name) {
  const n = String(name || "").toLowerCase();
  return [...shownDoors].filter(([, d]) => d.kind > 0 && d.name.toLowerCase() === n).map(([key, d]) => ({ key, d }));
}

// Objects that scripts placed in the shown scene (PLACE): gone when another scene is shown.
let worldProps = [];
let spawnedCount = 0; // enemies SPAWNed by scripts in the shown scene
const MAX_SPAWNED = 200;
const usesRunning = new Set(); // "triggerId|userId" while a USES trigger runs for that player
const MAX_WORLD_PROPS = 300;
// Object kinds the clients know (client/props.gd KINDS); keep in step when adding objects.
const PROP_KINDS = ["table", "chair", "stool", "bench", "bed", "chest", "barrel", "crate", "bookshelf", "cupboard", "door", "doorway",
  "pillar", "statue", "altar", "coffin", "gravestone", "well", "fence", "brazier", "rug", "rock", "boulder", "tree", "pine",
  "dead_tree", "tree_gen", "bush_gen", "bush", "mushrooms", "grass", "flowers", "fern",
  "torch", "candles", "lantern", "campfire"];
const knownKinds = () => ({ enemies: Object.keys(ENEMY_TYPES), objects: PROP_KINDS });

function doorStatesMessage(to) {
  return { to, type: "door-states", open: [...doorOpen] };
}

function setDoor(key, open) {
  if (open) doorOpen.add(key);
  else doorOpen.delete(key);
  send({ to: "all", type: "door-state", key, open });
}

function loadSceneMessage(to) {
  const { name, path: scenePath, version } = currentScene;
  return { to, type: "load-scene", name, path: scenePath, version };
}

function rememberCurrentScene() {
  try {
    fs.writeFileSync(currentScenePath, JSON.stringify(currentScene));
  } catch (e) {
    console.warn("Could not remember the current scene: " + e.message);
  }
}

// Scene names become file names: letters, numbers, - and _ only; spaces become -.
function sceneFileName(name) {
  const clean = String(name || "")
    .trim()
    .replace(/\s+/g, "-")
    .replace(/[^A-Za-z0-9_-]/g, "")
    .slice(0, 60);
  if (!clean) throw new Error("Give the scene a name made of letters, numbers, - or _.");
  return clean;
}

// A character's look (client/character_parts.gd): only the expected keys, short
// part ids, colours as hex, numbers in range. Unknown part ids are fine: a client
// without that pack just leaves the part off.
const LOOK_SLOTS = ["head", "body", "arms", "legs", "hat", "back", "right", "left"];
// Modular characters (client/modular_chars.gd): slots of a look that has a "base".
const MODULAR_SLOTS = ["head", "body", "arms", "legs", "feet", "headwear", "hair", "beard", "brows", "right", "left"];
const LOOK_ID = /^[\w .-]{1,40}\/[\w .-]{1,60}$/;
function cleanLook(look) {
  if (!look || typeof look !== "object") return null;
  const out = { v: 1, parts: {}, tint: {}, size: 1, width: 1 };
  const parts = look.parts && typeof look.parts === "object" ? look.parts : {};
  const tint = look.tint && typeof look.tint === "object" ? look.tint : {};
  const modular = typeof look.base === "string" && LOOK_ID.test(look.base);
  if (modular) {
    out.base = look.base;
    out.extras = (Array.isArray(look.extras) ? look.extras : []).filter((e) => typeof e === "string" && LOOK_ID.test(e)).slice(0, 12);
  }
  for (const slot of modular ? MODULAR_SLOTS : LOOK_SLOTS) {
    const id = String(parts[slot] || "");
    out.parts[slot] = LOOK_ID.test(id) ? id : "";
  }
  for (const slot of modular ? [...MODULAR_SLOTS, "skin", "extras"] : LOOK_SLOTS) {
    const c = String(tint[slot] || "").toLowerCase();
    if (/^[0-9a-f]{6}$/.test(c)) out.tint[slot] = c;
  }
  const clamp = (v, lo, hi) => (Number.isFinite(Number(v)) ? Math.min(hi, Math.max(lo, Number(v))) : 1);
  // Body proportions and the custom face: short keys, numbers or short words/colours.
  // The client checks each value's range itself.
  const small = (obj, max, ok) => {
    const res = {};
    if (!obj || typeof obj !== "object") return res;
    for (const [k, v] of Object.entries(obj).slice(0, max)) {
      if (!/^[a-z_]{1,20}$/.test(k)) continue;
      if (typeof v === "number" && Number.isFinite(v)) res[k] = Math.round(Math.max(-5, Math.min(5, v)) * 100) / 100;
      else if (ok && typeof v === "string" && /^[a-z0-9_-]{1,20}$/.test(v)) res[k] = v;
    }
    return res;
  };
  out.shape = small(look.shape, 20, false);
  out.face = small(look.face, 80, true);
  // An imported, auto-rigged model (client/custom_models.gd): file id = 16 hex digits.
  if (typeof look.model === "string" && /^[0-9a-f]{16}$/.test(look.model)) out.model = look.model;
  out.size = Math.round(clamp(look.size, 0.75, 1.3) * 100) / 100;
  out.width = Math.round(clamp(look.width, 0.8, 1.25) * 100) / 100;
  // Height 1-100 (50 = normal); also kept in actor flag foundry3d.height (foundry.js setLook).
  out.height = Number.isFinite(Number(look.height)) ? Math.round(Math.min(100, Math.max(1, Number(look.height)))) : 50;
  // Eye level tweak (client avatar.gd eye_point): -0.4 to 0.6, 0 = automatic.
  out.eye = Number.isFinite(Number(look.eye)) ? Math.round(Math.min(0.6, Math.max(-0.4, Number(look.eye))) * 100) / 100 : 0;
  return out;
}

// Effect kinds the client can draw (client/effects.gd SCENE_EFFECTS).
const SCENE_EFFECTS = ["fire", "smoke", "waterfall", "sparkles"];

// Keep only well-formed floors, walls and effects, so a bad message can't store junk.
function cleanScene(scene) {
  if (!scene || typeof scene !== "object") throw new Error("No scene data.");
  const num = (v) => typeof v === "number" && Number.isFinite(v);
  const r2 = (v) => Math.round(v * 100) / 100;
  // Texture palette (step 9): [{t, s, r, c}]. Ids are checked again by the clients.
  const texId = /^(file:[\w .()-]{1,80}\.(png|jpe?g|webp)|_?[a-z_]{1,20})$/i;
  const textures = (Array.isArray(scene.textures) ? scene.textures : []).slice(0, 64).map((t) =>
    t && typeof t === "object" && typeof t.t === "string" && texId.test(t.t) && !t.t.includes("..")
      ? {
          t: t.t,
          s: num(t.s) ? Math.min(16, Math.max(0.1, r2(t.s))) : 1,
          r: num(t.r) ? ((Math.round(t.r) % 4) + 4) % 4 : 0,
          c: typeof t.c === "string" && /^[0-9a-f]{6}$/i.test(t.c) ? t.c.toLowerCase() : "ffffff",
        }
      : { t: "stone", s: 1, r: 0, c: "ffffff" }
  );
  const pal = (v) => {
    const i = num(v) ? Math.round(v) : -1;
    return i >= 0 && i < textures.length ? i : -1;
  };
  const withTex = (arr, v) => (pal(v) >= 0 ? [...arr, pal(v)] : arr);
  const group = (v) => (num(v) ? Math.max(0, Math.min(100000, Math.round(v))) : 0);
  const floors = (Array.isArray(scene.floors) ? scene.floors : [])
    .filter((f) => Array.isArray(f) && num(f[0]) && num(f[1]))
    .map((f) => withTex([Math.round(f[0]), Math.round(f[1])], f[2]));
  const walls = (Array.isArray(scene.walls) ? scene.walls : [])
    .filter((w) => Array.isArray(w) && num(w[0]) && num(w[1]) && (w[2] === "x" || w[2] === "z"))
    .map((w) => withTex([Math.round(w[0] * 2) / 2, Math.round(w[1] * 2) / 2, w[2]], w[3]));
  // Effects on squares: [x, z, kind, facing]. Unknown kinds are dropped.
  const effects = (Array.isArray(scene.effects) ? scene.effects : [])
    .filter((e) => Array.isArray(e) && num(e[0]) && num(e[1]) && SCENE_EFFECTS.includes(e[2]))
    .map((e) => [Math.round(e[0]), Math.round(e[1]), e[2], num(e[3]) ? Math.round(e[3] * 100) / 100 : 0]);
  // Objects anywhere on the map: [kind, x, z, facing, size, texture or -1].
  // Level heights (builder update 2): 0 = ground, up to 40 squares up.
  const lvl = (v) => (num(v) ? Math.max(0, Math.min(40, Math.round(v * 20) / 20)) : 0);
  // A model from the asset library (client/models.gd): "asset:<library>/<path>".
  const assetKind = (k) => /^asset:(bundled|external)\/[A-Za-z0-9_.\/-]{1,200}\.(gltf|glb|obj|fbx)$/i.test(k) && !k.includes("..");
  const props = (Array.isArray(scene.props) ? scene.props : [])
    .filter((o) => Array.isArray(o) && typeof o[0] === "string" && (/^[a-z_]{1,24}$/.test(o[0]) || assetKind(o[0])) && num(o[1]) && num(o[2]))
    .slice(0, 3000)
    .map((o) => {
      const out = [o[0], r2(o[1]), r2(o[2]), num(o[3]) ? r2(o[3]) : 0, num(o[4]) ? Math.min(4, Math.max(0.25, r2(o[4]))) : 1, pal(o[5]),
        group(o[6]), num(o[7]) && o[7] >= 0 ? Math.min(2147483647, Math.round(o[7])) : -1];
      const name = typeof o[9] === "string" ? o[9].replace(/[\u0000-\u001f"]/g, "").trim().slice(0, 40) : "";
      const blk = o[10] === 0 || o[10] === 1 ? o[10] : -1; // the DM's "Blocks movement" (missing = the kind's own)
      // Free place (client scene_view.gd "h"): height above the object's floor.
      const hh = num(o[11]) ? Math.max(-40, Math.min(40, Math.round(o[11] * 20) / 20)) : 0;
      // -1 = sits on the ground and follows the terrain; lvl() alone would make it 0.
      const oy = num(o[8]) && o[8] < 0 ? -1 : lvl(o[8]);
      // Tilt (client "rx", "rz", radians): objects placed against walls and ceilings.
      const ang = (v) => (num(v) ? Math.max(-7, Math.min(7, Math.round(v * 1000) / 1000)) : 0);
      const tx = ang(o[12]), tz = ang(o[13]);
      const tilt = tx !== 0 || tz !== 0;
      // Attachment (client "u" persistent id, "p" the parent's id): kept only for linked objects.
      const uid = Number.isInteger(o[14]) && o[14] > 0 ? Math.min(2147483647, o[14]) : 0;
      const par = Number.isInteger(o[15]) && o[15] > 0 ? Math.min(2147483647, o[15]) : 0;
      // Mount side (client "m"): kept only when the DM overrode the kind's own.
      const mnt = ["base", "back", "top"].includes(o[16]) ? o[16] : "";
      const link = uid > 0 || mnt !== "";
      if (oy !== 0 || name || blk >= 0 || hh || tilt || link) out.push(oy);
      if (name || blk >= 0 || hh || tilt || link) out.push(name); // a name scripts use (MOVE, PATROL) and lights/sounds attach to
      if (blk >= 0 || hh || tilt || link) out.push(blk);
      if (hh || tilt || link) out.push(hh);
      if (tilt || link) out.push(tx, tz);
      if (link) out.push(uid, par);
      if (mnt) out.push(mnt);
      return out;
    });
  // Shape rooms (step 7): polygons drawn in order; they merge in the clients.
  const coord = (v) => Math.max(-2000, Math.min(2000, r2(v)));
  const height = (v) => (num(v) ? Math.max(0.5, Math.min(8, r2(v))) : 2);
  const bump = (v) => (Array.isArray(v) && num(v[0]) && num(v[1]) ? [Math.max(0, Math.min(1, r2(v[0]))), Math.max(0.2, Math.min(6, r2(v[1])))] : [0, 1]);
  const pt = (q) => Array.isArray(q) && num(q[0]) && num(q[1]);
  // Wall styles (client scene_view.gd WALL_STYLES); "plain" is left out.
  const WALL_STYLES = ["arch", "framed", "battlement", "pillars", "kit_plaster", "kit_plaster_arch", "kit_brick", "kit_brick_arch"];
  const style = (o, v) => (WALL_STYLES.includes(v) || (typeof v === "string" && /^kit:[a-z0-9.]{1,80}$/.test(v)) ? { ...o, st: v } : o);
  const lines = (Array.isArray(scene.lines) ? scene.lines : [])
    .filter((l) => l && typeof l === "object" && pt(l.a) && pt(l.b))
    .slice(0, 2000)
    .map((l) => style({ a: [coord(l.a[0]), coord(l.a[1])], b: [coord(l.b[0]), coord(l.b[1])], h: height(l.h), w: pal(l.w), bump: bump(l.bump), g: group(l.g), y: lvl(l.y) }, l.st));
  const rooms = (Array.isArray(scene.rooms) ? scene.rooms : [])
    .filter((r) => r && typeof r === "object" && Array.isArray(r.p))
    .slice(0, 400)
    .map((r) => style({
      p: r.p.filter((q) => Array.isArray(q) && num(q[0]) && num(q[1])).slice(0, 64).map((q) => [coord(q[0]), coord(q[1])]),
      cut: r.cut ? 1 : 0,
      roof: r.roof ? 1 : 0,
      f: pal(r.f), w: pal(r.w), r: pal(r.r),
      h: height(r.h), b: bump(r.b), g: group(r.g), y: lvl(r.y),
    }, r.st))
    .filter((r) => r.p.length >= 3);
  // Doors: [x, z] (an open doorway) or [x, z, kind 0-2, locked 0/1, "name", level].
  const doors = (Array.isArray(scene.doors) ? scene.doors : [])
    .filter((q) => Array.isArray(q) && num(q[0]) && num(q[1])).slice(0, 400)
    .map((q) => {
      const kind = num(q[2]) ? Math.max(0, Math.min(2, Math.round(q[2]))) : 0;
      const lock = q[3] ? 1 : 0;
      const name = typeof q[4] === "string" ? q[4].replace(/[\u0000-\u001f]/g, "").trim().slice(0, 40) : "";
      const y = lvl(q[5]);
      // A kit door's own look (client models.gd door_style): "shape.frame.leaf".
      const kd = typeof q[6] === "string" && /^[a-z0-9]{1,12}\.[a-z0-9]{1,12}\.[a-z0-9]{1,12}$/.test(q[6]) ? q[6] : "";
      if (kd) return [coord(q[0]), coord(q[1]), kind, lock, name, y, kd];
      return kind === 0 && !lock && !name && !y ? [coord(q[0]), coord(q[1])] : [coord(q[0]), coord(q[1]), kind, lock, name, y];
    });
  // Wall pieces: a whole edge of a room or line wall with its own type and face textures.
  const WALL_TYPES = ["wall", "none", "window", "glass", "force", "phantom", "invisible"];
  const pieces = (Array.isArray(scene.pieces) ? scene.pieces : [])
    .filter((v) => v && typeof v === "object" && pt(v.a) && pt(v.b) && WALL_TYPES.includes(v.t))
    .slice(0, 2000)
    .map((v) => ({
      a: [coord(v.a[0]), coord(v.a[1])], b: [coord(v.b[0]), coord(v.b[1])], t: v.t,
      f: [0, 1, 2, 3, 4, 5].map((i) => (Array.isArray(v.f) ? pal(v.f[i]) : -1)),
      y: lvl(v.y),
      // Light / sound blocked (1) or passing (0); missing = the wall type's own default.
      ...(v.lb === 0 || v.lb === 1 ? { lb: v.lb } : {}),
      ...(v.sb === 0 || v.sb === 1 ? { sb: v.sb } : {}),
      // A window's own kit style ("window.shutters").
      ...(v.t === "window" && typeof v.ws === "string" && /^[a-z0-9]{1,16}\.[a-z0-9]{1,16}$/.test(v.ws) ? { ws: v.ws } : {}),
    }));
  // Ramps and stairs: from a (level y0) to b (level y1), w wide.
  const ramps = (Array.isArray(scene.ramps) ? scene.ramps : [])
    .filter((v) => v && typeof v === "object" && pt(v.a) && pt(v.b))
    .slice(0, 400)
    .map((v) => ({
      a: [coord(v.a[0]), coord(v.a[1])], b: [coord(v.b[0]), coord(v.b[1])],
      w: num(v.w) ? Math.max(0.5, Math.min(8, Math.round(v.w * 20) / 20)) : 1, y0: lvl(v.y0), y1: lvl(v.y1),
      k: ["stairs", "spiral"].includes(v.k) ? v.k : "ramp", s: pal(v.s),
    }));
  const roofs = (Array.isArray(scene.roofs) ? scene.roofs : [])
    .filter((f) => Array.isArray(f) && num(f[0]) && num(f[1])).slice(0, 20000)
    .map((f) => withTex([Math.round(f[0]), Math.round(f[1])], f[2]));
  const skyIn = scene.sky && typeof scene.sky === "object" ? scene.sky : {};
  const SKIES = ["dark", "day", "dusk", "night", "overcast"];
  const sky = skyIn.k === "image" && typeof skyIn.t === "string" && texId.test(skyIn.t) && skyIn.t.startsWith("file:") && !skyIn.t.includes("..")
    ? { k: "image", t: skyIn.t }
    : { k: SKIES.includes(skyIn.k) ? skyIn.k : "dark" };
  // Time of day (hour 0-24); missing = the sky's own fixed light.
  if (num(skyIn.h) && skyIn.h >= 0 && skyIn.h <= 24) sky.h = Math.round(skyIn.h * 4) / 4;
  // Lighting (off = evenly lit, as before). amb = the light where no lamp shines.
  const li = scene.lighting && typeof scene.lighting === "object" ? scene.lighting : {};
  // In percent; older scenes have a word (client/scene_fx.gd BASE_WORDS).
  const amb = num(li.amb) ? Math.max(0, Math.min(100, Math.round(li.amb))) : { dark: 0, dim: 27, bright: 100 }[li.amb] || 0;
  const lighting = { on: li.on ? 1 : 0, amb };
  const attach = (v) => (typeof v === "string" ? v.replace(/[\u0000-\u001f"]/g, "").trim() : "");
  const colour = (v) => (typeof v === "string" && /^[0-9a-f]{6}$/i.test(v) ? v.toLowerCase() : "ffcc88");
  // Lights: bright and dim radius in squares; neg = darkness; on = an object's name (follows it).
  const lights = (Array.isArray(scene.lights) ? scene.lights : [])
    .filter((l) => l && typeof l === "object" && num(l.x) && num(l.z)).slice(0, 300)
    .map((l) => {
      const b = num(l.b) ? Math.max(0, r2(l.b)) : 2;
      const out = { x: r2(l.x), z: r2(l.z), y: lvl(l.y), b, d: num(l.d) ? Math.max(b, r2(l.d)) : b * 2, c: colour(l.c), neg: l.neg ? 1 : 0 };
      if (attach(l.on)) out.on = attach(l.on);
      if (num(l.h)) out.h = r2(l.h); // own height above its level (default 1.5)
      if (num(l.e)) out.e = Math.max(0, r2(l.e)); // brightness in percent (default 100)
      if (l.sh === 0) out.sh = 0; // objects cast no shadow in it
      if (l.off) out.off = 1; // switched off
      return out;
    });
  // Sounds: built-in loop or a sound file in Foundry's data folder; r = how far it carries.
  const SOUND_LOOPS = ["fire", "wind", "drip", "water", "hum", "crowd"];
  const sounds = (Array.isArray(scene.sounds) ? scene.sounds : [])
    .filter((v) => v && typeof v === "object" && num(v.x) && num(v.z) && typeof v.s === "string").slice(0, 100)
    .filter((v) => SOUND_LOOPS.includes(v.s) || (/^[\w\-./ ]{1,200}\.(ogg|mp3|wav)$/i.test(v.s) && !v.s.includes("..") && !v.s.startsWith("/")))
    .map((v) => {
      const out = { x: coord(v.x), z: coord(v.z), y: lvl(v.y), s: v.s, r: num(v.r) ? Math.max(1, Math.min(100, r2(v.r))) : 8, v: num(v.v) ? Math.max(0, Math.min(1, r2(v.v))) : 0.8 };
      if (attach(v.on)) out.on = attach(v.on);
      if (num(v.h)) out.h = Math.max(-40, Math.min(40, Math.round(v.h * 20) / 20)); // own height above its level (default 1.0)
      return out;
    });
  // Ground areas (floor without walls): outline p, holes h, texture f, level y,
  // u = 1 under rooms only (grass), 0 laid over floors too (paths, painted patches).
  const ring = (list) => (Array.isArray(list) ? list.filter(pt).slice(0, 4000).map((q) => [coord(q[0]), coord(q[1])]) : []);
  let groundPoints = 0;
  const grounds = (Array.isArray(scene.grounds) ? scene.grounds : [])
    .filter((v) => v && typeof v === "object" && Array.isArray(v.p))
    .slice(0, 1000)
    .map((v) => {
      const out = { p: ring(v.p), f: pal(v.f), y: lvl(v.y), u: v.u ? 1 : 0 };
      const holes = (Array.isArray(v.h) ? v.h : []).map(ring).filter((h) => h.length >= 3).slice(0, 200);
      if (holes.length) out.h = holes;
      return out;
    })
    .filter((v) => {
      const n = v.p.length + (v.h || []).reduce((a, h) => a + h.length, 0);
      groundPoints += n;
      return v.p.length >= 3 && n <= 4000 && groundPoints <= 60000;
    });
  // Where players start (DM's Spawn point tool): [x, z, level].
  const sp = scene.spawn;
  const spawn = pt(sp) ? [coord(sp[0]), coord(sp[1]), lvl(sp[2])] : null;
  const out = { format: 1, floors, walls, effects, props, textures, rooms, lines, doors, roofs, sky, pieces, ramps, lighting, lights, sounds };
  // Kit windows placed one per wall section: [x, z, level, "window.shutters"].
  const windows = (Array.isArray(scene.windows) ? scene.windows : [])
    .filter((v) => Array.isArray(v) && v.length >= 4 && num(v[0]) && num(v[1]) && typeof v[3] === "string" && /^[a-z0-9]{1,16}\.[a-z0-9]{1,16}$/.test(v[3]))
    .slice(0, 2000)
    .map((v) => [coord(v[0]), coord(v[1]), lvl(v[2]), v[3]]);
  if (windows.length) out.windows = windows;
  if (spawn) out.spawn = spawn;
  if (grounds.length) out.grounds = grounds;
  // Terrain: heights under storey 0, checked as the clients read it (client
  // terrain.gd load_dict): {origin: [x, z], cell, w, h, heights: base64 of
  // w * h little-endian 32-bit floats, x fastest}. MAX_SAMPLES 512 per side and
  // MAX_HEIGHT 40 are terrain.gd's. A bad terrain is dropped, as the clients would.
  const tr = scene.terrain;
  if (tr && typeof tr === "object" && Array.isArray(tr.origin) && num(tr.origin[0]) && num(tr.origin[1])
      && num(tr.cell) && num(tr.w) && num(tr.h) && typeof tr.heights === "string") {
    const tw = Math.trunc(tr.w);
    const th = Math.trunc(tr.h);
    const raw = Buffer.from(tr.heights, "base64");
    if (tw >= 2 && th >= 2 && tw <= 512 && th <= 512 && raw.length === tw * th * 4) {
      const heights = Buffer.alloc(tw * th * 4);
      for (let k = 0; k < tw * th; k++) {
        const v = raw.readFloatLE(k * 4);
        heights.writeFloatLE(Number.isFinite(v) ? Math.max(-40, Math.min(40, v)) : 0, k * 4);
      }
      out.terrain = {
        origin: [coord(tr.origin[0]), coord(tr.origin[1])],
        cell: Math.max(0.25, Math.min(10, tr.cell)),
        w: tw,
        h: th,
        heights: heights.toString("base64"),
      };
    }
  }
  return out;
}

// Places enemies in the shown scene (DM's Place tool or a SPAWN script line);
// mid-fight they join the turn order.
async function placeEnemies(list) {
  const newIds = (await contentLocked(() => foundry(F.enemyPlace, { sceneId: syncSceneId, list, types: ENEMY_TYPES }))) || [];
  newIds.forEach((id, i) => list[i] && zoneUpdate(enemyKey(id), list[i].x, list[i].z, null));
  if (turn) {
    await withTurnLock(async () => {
      if (!turn) return;
      for (const tokenId of newIds) {
        await foundry(F.combatAdd, { combatId: turn.combatId, sceneId: syncSceneId, tokenId });
      }
      const st = await foundry(F.combatState, { combatId: turn.combatId });
      if (st) turn.order = st.order;
    }).catch((e) => console.warn("Could not add enemies to the turn order: " + e.message));
    broadcastTurn();
  }
  await broadcastPositions();
  return newIds;
}

// ---------- Content browser helpers ----------
const ACTOR_TYPE = /^actor:[A-Za-z0-9]{16}$/;
const MAX_LOOT = 200;
const MAX_MESSAGE = 50000; // bytes; Godot reads at most 64 KB per message
let sceneLoot = []; // items lying in the shown scene: {id, ref, name, count, x, z, y, look}
let nextLootId = 1;

// Imports and folder creation run one at a time (two GMs at once would duplicate them).
let contentLock = Promise.resolve();
function contentLocked(fn) {
  const run = contentLock.then(fn);
  contentLock = run.catch(() => {});
  return run;
}

// { src: "world" | compendium id, id } from a client, or null.
function cleanRef(r) {
  if (!r || typeof r !== "object") return null;
  const src = String(r.src || ""), id = String(r.id || "");
  if (!(src === "world" || /^[\w.-]{1,80}$/.test(src)) || !/^[A-Za-z0-9]{16}$/.test(id)) return null;
  return { src, id };
}

// A 3D model id for an enemy (client/avatar.gd MODEL_CHOICES); unknown ids fall back in the client.
function cleanModel(m) {
  return typeof m === "string" && /^[a-z0-9_-]{1,30}$/.test(m) ? m : "";
}

function cleanText(t, max, multiline) {
  const re = multiline ? /[\u0000-\u0009\u000b-\u001f]/g : /[\u0000-\u001f]/g;
  return typeof t === "string" ? t.replace(re, "").trim().slice(0, max) : "";
}

function lootMessage(to) {
  return { to, type: "loot", items: sceneLoot.map(({ id, name, count, x, z, y, look }) => ({ id, name, count, x, z, y, look })) };
}

async function lootChanged() {
  send(lootMessage("all"));
  if (currentScene) {
    await foundry(F.saveLoot, { fileName: currentScene.name, loot: sceneLoot }).catch((e) => console.warn("Could not save the scene's items: " + e.message));
  }
}

async function loadLoot() {
  sceneLoot = [];
  if (!currentScene) return;
  const raw = await foundry(F.loadLoot, { fileName: currentScene.name }).catch(() => []);
  for (const l of (Array.isArray(raw) ? raw : []).slice(0, MAX_LOOT)) {
    const ref = cleanRef(l && l.ref);
    if (!ref || !Number.isFinite(l.x) || !Number.isFinite(l.z)) continue;
    sceneLoot.push({ id: String(nextLootId++), ref, name: cleanText(l.name, 40) || "Item", count: Math.max(1, Math.min(99, Math.round(Number(l.count) || 1))),
      x: l.x, z: l.z, y: Number.isFinite(l.y) ? l.y : 0, look: PROP_KINDS.includes(l.look) ? l.look : "chest" });
  }
}

// Gives a player an item (content browser ref) and tells them.
async function giveTo(userId, s, ref, count, label) {
  const r = await foundry(F.giveItem, { actorId: s.actorId, ref, count, label: escapeHtml(label) });
  send({ to: userId, type: "trigger-say", text: `You got ${count > 1 ? count + " x " : ""}${r.name}.` });
  const sheet = await foundry(F.sheetData, { actorId: s.actorId }).catch(() => null);
  if (sheet) send({ to: userId, type: "sheet", sheet });
  return r;
}

// Where a joining player starts in the shown scene: the exact spot they last
// stood on (kept by the client, which checks walls every step), else the last
// checkpoint they reached, else the scene's spawn point, else their token.
// fallbacks: the later choices, for the client to use if the spot turns out
// to be inside a wall or off the floor once the scene has loaded.
function startSpot(j) {
  const name = shownName();
  const mine = (p) => name && p && typeof p === "object" && p.scene === name && Number.isFinite(p.x) && Number.isFinite(p.z)
    ? { x: p.x, z: p.z, y: Number.isFinite(p.y) ? p.y : 0 } : null;
  const spot = mine(j.spot);
  const cp = mine(j.checkpoint);
  const spawn = shownSpawn ? { x: shownSpawn[0], z: shownSpawn[1], y: shownSpawn[2] || 0 } : null;
  const order = [spot, cp, spawn].filter(Boolean);
  const checkpointName = cp && j.checkpoint ? String(j.checkpoint.name || "") : "";
  if (order.length === 0) return { pos: { ...j.position, y: 0 }, fallbacks: [], moved: false, checkpointName };
  return { pos: order[0], fallbacks: order.slice(1), moved: !spot, checkpointName };
}

// The checkpoint (fast-travel point) within a square of p, if any.
function checkpointAt(x, z, y) {
  for (const c of logic.checkpoints.values()) {
    if (Math.hypot(c.x - x, c.z - z) <= 1 && Math.abs((c.y || 0) - (y || 0)) < 1.5) return c;
  }
  return null;
}

// Remembers the last checkpoint a player reached (walked onto or was teleported to).
function reachCheckpoint(s, c) {
  if (!c || s.checkpointName === c.name) return;
  s.checkpointName = c.name;
  foundry(F.setCheckpoint, { actorId: s.actorId, cp: { x: c.x, z: c.z, y: c.y || 0, scene: shownName(), name: c.name } })
    .catch((e) => console.warn("Could not store the checkpoint: " + e.message));
}

function requireDm(from) {
  if (!dms.has(from)) throw new Error("Only a DM (Gamemaster user) can do that.");
}

// Joins run one at a time, so two quick joins can't create the same character twice.
let joinLock = Promise.resolve();
function lockedJoin(userId) {
  const run = joinLock.then(() =>
    foundry(F.joinCharacter, { userId, sceneName: config.syncSceneName })
  );
  joinLock = run.catch(() => {});
  return run;
}

// Each player's messages are handled in the order they arrive.
const queues = new Map(); // user id -> Promise
const joining = new Set(); // users whose join is queued or running (clients ask again while they wait)
function onMessage(data) {
  if (!data || typeof data !== "object" || data.to !== "bot") return;
  const from = String(data.from || "");
  if (!from) return;
  if (data.type === "join") {
    if (joining.has(from)) return; // already on its way
    joining.add(from);
  }
  const prev = queues.get(from) || Promise.resolve();
  const next = prev.then(() => handle(from, data)).catch(() => {}).finally(() => {
    if (data.type === "join") joining.delete(from);
  });
  queues.set(from, next);
}

// A player's character comes into the game: token placed and shown, start spot,
// looks, scene and turn order. replyType: "joined" (first join) or
// "character-changed" (they made or picked another character in the game).
async function joinPlayer(from, replyType) {
  const j = await lockedJoin(from);
  const start = startSpot(j);
  if (start.moved) {
    await foundry(F.moveToken, { scene: shownName(), sceneId: j.sceneId, tokenId: j.tokenId, x: start.pos.x, z: start.pos.z, y: start.pos.y })
      .catch((e) => console.warn("Could not move the token to its start: " + e.message));
  }
  j.position = start.pos;
  j.at = start.pos;
  j.checkpointName = start.checkpointName;
  if (!j.vision) j.vision = { mode: "basic", range: 0, senses: 0 };
  j.look = cleanLook(await foundry(F.getLook, { actorId: j.actorId }).catch(() => null));
  sessions.set(from, j);
  zoneUpdate(playerKey(from), j.position ? j.position.x : 0, j.position ? j.position.z : 0, null);
  console.log("Player joined as " + j.character.name);
  send({ to: from, type: replyType, character: j.character, position: j.position, fallbacks: start.fallbacks,
    vision: j.vision || null, light: j.light || null });
  send({ to: from, type: "prop-moves", list: propMoveList() });
  // Everyone sees how the newcomer looks; the newcomer gets everyone else's looks.
  send({ to: "all", type: "look", userId: from, look: j.look });
  send({ to: from, type: "looks", list: [...sessions].filter(([id]) => id !== from).map(([userId, s]) => ({ userId, look: s.look || null })) });
  if (currentScene) {
    send(loadSceneMessage(from));
    send(doorStatesMessage(from));
    send({ to: from, type: "world-props", props: worldProps });
    send(useSpotsMessage(from));
    send(lootMessage(from));
  }
  if (turn) {
    // Joining mid-fight: add them to the order.
    await withTurnLock(async () => {
      if (!turn) return;
      await foundry(F.combatAdd, { combatId: turn.combatId, sceneId: j.sceneId, tokenId: j.tokenId });
      const st = await foundry(F.combatState, { combatId: turn.combatId });
      if (st) turn.order = st.order;
    }).catch(() => {});
    broadcastTurn();
  } else {
    send(turnStateMessage(from));
  }
}

// Makes or picks a character for a player in the game: the old one leaves the
// sync scene (token hidden, last steps written) and the new one joins.
async function switchCharacter(from, change) {
  if (turn) throw new Error("Characters can't be switched during turn-based mode.");
  for (const p of possessed.values()) {
    if (p.ownerId === from) throw new Error("The GM is playing your character right now.");
  }
  const result = await lockedChar(change);
  const old = sessions.get(from);
  if (old) {
    await flushMoves();
    sessions.delete(from);
    zoneState.delete(playerKey(from));
    teleportedAt.delete(from);
    if (old.actorId !== result.id) await foundry(F.hideToken, { sceneId: old.sceneId, tokenId: old.tokenId }).catch(() => {});
  }
  await joinPlayer(from, "character-changed");
  return result;
}

// Character changes run one at a time with joins, so they can't race each other.
function lockedChar(fn) {
  const run = joinLock.then(fn);
  joinLock = run.catch(() => {});
  return run;
}

// rules-bot/characters.json: how new characters are made per game system
// (editable data; read on each use, so edits apply without a restart).
function characterRules() {
  try {
    return JSON.parse(fs.readFileSync(path.join(__dirname, "characters.json"), "utf8"));
  } catch (e) {
    console.warn("characters.json could not be read: " + e.message);
    return {};
  }
}

const charMade = new Map(); // user id -> time of their last new character (1 per 10 s)

async function handle(from, msg) {
  try {
    switch (msg.type) {
      case "join": {
        const info = await foundry(F.userInfo, { userId: from });
        if (info.isGM) {
          // Gamemaster users get the DM layer: no character or token.
          dms.set(from, { name: info.name });
          console.log("DM joined: " + info.name);
          send({ to: from, type: "joined", role: "dm", name: info.name });
          if (currentScene) {
            send(doorStatesMessage(from));
            send({ to: from, type: "world-props", props: worldProps });
            send(useSpotsMessage(from));
            send(lootMessage(from));
          }
          send({ to: from, type: "looks", list: [...sessions].map(([userId, s]) => ({ userId, look: s.look || null })) });
          send(turnStateMessage(from));
          send({ to: from, type: "prop-moves", list: propMoveList() });
          break;
        }
        await joinPlayer(from, "joined");
        break;
      }
      case "move": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const x = Number(msg.x), z = Number(msg.z);
        if (!Number.isFinite(x) || !Number.isFinite(z)) throw new Error("Bad position.");
        if (!mayMove(from)) break; // not their turn: their character stays put
        if (teleportedAt.has(from) && Date.now() - teleportedAt.get(from) < 600) break; // steps from before a jump
        // The client records its path 10 times a second and sends it 5 times a second.
        // Pass it straight on so other clients can replay the exact movement; only
        // the latest position is written to Foundry, at most once a second.
        const points = (Array.isArray(msg.path) ? msg.path : [])
          .slice(-30)
          .map((p) => (Array.isArray(p) ? [Number(p[0]), Number(p[1]), Number(p[2]), Number(p[3])] : null))
          .filter((p) => p && Number.isFinite(p[0]) && Number.isFinite(p[1]))
          // [x, z] plus, when the client sends them, the way the character
          // faces and their height (levels, ramps).
          .map((p) => (Number.isFinite(p[3]) ? [p[0], p[1], Number.isFinite(p[2]) ? p[2] : 0, Math.max(0, Math.min(40, p[3]))]
            : Number.isFinite(p[2]) ? p.slice(0, 3) : p.slice(0, 2)).map((n) => Math.round(n * 100) / 100));
        if (points.length > 0) {
          // A possessed enemy walks the enemy way; a character the player way.
          if (s.enemy) send({ to: "all", type: "enemy-path", id: s.tokenId, points: points.map((p) => [p[0], p[1]]) });
          else send({ to: "all", type: "path", userId: s.ownerId || from, points });
        }
        const y = Number.isFinite(Number(msg.y)) ? Math.max(0, Math.min(40, Number(msg.y))) : undefined;
        const last = points.length > 0 ? points[points.length - 1] : null;
        if (last && last.length >= 3) s.rot = last[2]; // which way a possessed enemy faces
        pendingMoves.set(from, { x, z, y });
        s.at = { x, z, y }; // last known spot, for USES triggers and SPAWN/PLACE at the player
        const owner = s.ownerId ? sessions.get(s.ownerId) : null;
        if (owner) owner.at = s.at; // the GM walks a joined player's character
        if (!s.enemy) reachCheckpoint(owner || s, checkpointAt(x, z, y));
        // Every recorded step counts, so a quick dash can't skip over a trigger.
        const who = whoOf(from, s);
        const key = actorKey(from, s);
        // A trigger that teleports them stops the rest of this batch counting.
        const jumped = teleportedAt.get(from);
        for (const p of points.concat([[x, z]])) {
          if (teleportedAt.get(from) !== jumped) break;
          zoneUpdate(key, p[0], p[1], who);
        }
        break;
      }
      case "roll": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        const lt = msg.light && typeof msg.light === "object" ? lightInfo({ a: msg.light.a, b: msg.light.a, los: true, dist: 0 }, s.vision, s.vision) : null;
        const r = await foundry(F.rollAbility, { ...actorRef(s), ability: String(msg.ability),
          light: lt ? { lighting: lt.lighting, self: { light: lt.attacker.light } } : null });
        send({ to: from, type: "roll", ...r });
        break;
      }
      case "scene-list": {
        requireDm(from);
        await runImports();
        const scenes = await foundry(F.listScenes);
        send({ to: from, type: "scene-list", scenes });
        break;
      }
      case "texture-list": {
        requireDm(from);
        const textures = await foundry(F.listTextures);
        send({ to: from, type: "texture-list", textures });
        break;
      }
      case "scene-save": {
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        const json = JSON.stringify(cleanScene(msg.scene));
        if (json.length > MAX_SCENE_BYTES) throw new Error(`That scene is too big to save (${MAX_SCENE_BYTES / 1048576} MB at most).`);
        // Triggers and checkpoints are stored apart from the scene, where players can't read them.
        const { logic, errors } = T.cleanLogic(msg.logic, knownKinds());
        if (JSON.stringify(logic).length > MAX_SCENE_BYTES) throw new Error("That scene's triggers are too big to save.");
        // A big scene takes a while to store: the longer time limit that uploads use.
        await foundryLong(F.saveScene, { fileName, json }, 300000);
        await foundry(F.saveLogic, { fileName, logic });
        try {
          fs.mkdirSync(localScenesDir, { recursive: true });
          fs.writeFileSync(path.join(localScenesDir, fileName + ".json"), json);
        } catch (e) {
          console.warn("Saved in Foundry, but the local copy failed: " + e.message);
        }
        // Re-saving the shown scene gives it a new version, so players who join
        // later never mix up the old and new layout under one version.
        if (currentScene && currentScene.name === fileName) {
          currentScene.version = String(Date.now());
          rememberCurrentScene();
          setLogic(logic);
          lockChanged.clear(); // the DM's saved locks win over what scripts did
          setShownDoors(JSON.parse(json)); // open doors stay open where they still exist
        }
        console.log("Scene saved: " + fileName);
        send({ to: from, type: "scene-saved", name: fileName, errors, uploadId: String(msg.uploadId || "") });
        break;
      }
      case "logic-check": {
        // The DM's "Check script" button: read one script, with the scene's checkpoints.
        requireDm(from);
        const { errors } = T.cleanLogic({
          checkpoints: msg.checkpoints,
          triggers: [{ id: "check", name: String(msg.name || "trigger"), cells: [], script: String(msg.script || "") }],
        }, knownKinds());
        send({ to: from, type: "logic-checked", errors });
        break;
      }
      case "scene-show": {
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        // Make sure Foundry really has the file before telling players to fetch it.
        const shownScene = cleanScene(await foundry(F.loadScene, { fileName }));
        doorOpen.clear(); // a newly shown scene starts with every door shut
        lockChanged.clear();
        worldProps = [];
        spawnedCount = 0;
        setShownDoors(shownScene);
        const logic = T.cleanLogic(await foundry(F.loadLogic, { fileName })).logic;
        const scenePath = await foundry(F.scenePath, { fileName });
        const worldId = await foundry(() => game.world.id);
        const sceneChanged = shownName() !== fileName;
        if (sceneChanged) propPos.clear();
        currentScene = { name: fileName, path: scenePath, version: String(Date.now()), worldId };
        rememberCurrentScene();
        setLogic(logic);
        console.log("Showing scene to players: " + fileName);
        send(loadSceneMessage("all"));
        send(doorStatesMessage("all"));
        send({ to: "all", type: "world-props", props: worldProps });
        await loadLoot();
        send(lootMessage("all"));
        if (sceneChanged && shownSpawn) await sendAllToSpawn();
        if (sceneChanged) for (const gm of [...possessed.keys()]) endPossession(gm, "The players were shown another scene.");
        send({ to: from, type: "scene-shown", name: fileName });
        break;
      }
      case "door-use": {
        // A player (or the DM) opens or closes a door; locked ones only for the DM.
        const key = String(msg.key || "").slice(0, 30);
        const d = shownDoors.get(key);
        if (!d || d.kind === 0) throw new Error("There is no door there.");
        // A GM playing a character opens doors by that character's rules.
        const isDm = dms.has(from) && !possessed.has(from);
        if (!isDm && !actingSession(from)) break;
        if (!isDm) {
          // Players must stand near the door (and on its level).
          const s = actingSession(from);
          const at = s.at || s.position;
          if (!at || Math.hypot(at.x - d.x, at.z - d.z) > 2.5 || Math.abs((at.y || 0) - d.y) > 1.5) break;
        }
        if (d.lock && !isDm) {
          send({ to: from, type: "door-locked", key });
          break;
        }
        setDoor(key, typeof msg.open === "boolean" ? msg.open : !doorOpen.has(key));
        break;
      }
      case "use": {
        // A player pressed E inside a zone that has a WHEN ... USES trigger.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const inside = zoneState.get(actorKey(from, s));
        if (!inside) break;
        const at = s.at || s.position || null;
        if (!at) break;
        const x = Number(at.x), z = Number(at.z);
        if (!Number.isFinite(x) || !Number.isFinite(z)) break;
        // One use per player every 0.7 s, and never while the same trigger still runs for them.
        if (Date.now() - (s.lastUse || 0) < 700) break;
        s.lastUse = Date.now();
        const who = whoOf(from, s);
        for (const t of logic.triggers) {
          if (t.program.on !== "uses" || !inside.has(t.id)) continue;
          const runKey = t.id + "|" + from;
          if (usesRunning.has(runKey)) continue;
          usesRunning.add(runKey);
          fireTrigger(t, actorKey(from, s), { ...who }, x, z)
            .catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`))
            .finally(() => usesRunning.delete(runKey));
        }
        break;
      }
      case "scene-load": {
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        const scene = cleanScene(await foundry(F.loadScene, { fileName }));
        const logic = T.cleanLogic(await foundry(F.loadLogic, { fileName })).logic;
        send({ to: from, type: "scene", name: fileName, scene, logic });
        break;
      }
      case "scene-delete": {
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        if (shownName() === fileName) throw new Error("That scene is shown to the players. Show another scene before deleting it.");
        await foundry(F.deleteScene, { fileName });
        try {
          fs.rmSync(path.join(localScenesDir, fileName + ".json"), { force: true });
        } catch (e) {
          console.warn("Deleted in Foundry, but the local copy stayed: " + e.message);
        }
        console.log("Scene deleted: " + fileName);
        send({ to: from, type: "scene-deleted", name: fileName });
        break;
      }
      case "attack": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (s.enemy) {
          // A possessed enemy attacks a player the enemy way (the player defends).
          if (!mayAct(from)) throw new Error("Wait for your turn.");
          const notes = [];
          const at = s.at || { x: 0, z: 0 };
          await enemyAttack(s.tokenId, s.character.name, { x: Math.round(at.x), z: Math.round(at.z) },
            String(msg.targetUserId || ""), notes, msg.light);
          if (notes.length) send({ to: from, type: "error", message: notes.join(" ") });
          await broadcastPositions();
          break;
        }
        const targetId = String(msg.targetId || "");
        const facing = Number(msg.facing);
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        const turnPlayer = turn ? turn.player : null;
        if (turnPlayer && turnPlayer.attacked) throw new Error("You already attacked this turn.");
        if (turnPlayer) turnPlayer.attacked = true; // set first, so a second click can't slip in
        let r;
        try {
          r = await foundry(F.attack, {
            sceneId: s.sceneId,
            actorId: s.actorId,
            targetId,
            dr: ATTACK_DR,
            facing: Number.isFinite(facing) ? Math.round(facing * 100) / 100 : null,
            light: lightInfo(msg.light, s.vision, await foundry(F.tokenVision, { sceneId: syncSceneId, tokenId: targetId }).catch(() => null)),
          });
        } catch (e) {
          if (turnPlayer) turnPlayer.attacked = false; // no roll was made: keep the attack
          throw e;
        }
        const attackId = String(nextAttackId++);
        attackLog.set(attackId, {
          targetId, damage: r.hpBefore - r.hp, attacker: s.character.name, targetName: r.targetName,
          userId: s.ownerId || from, // whose character attacked (Play as: its player) turnId: turn ? turn.turnId : null,
        });
        if (attackLog.size > 50) attackLog.delete(attackLog.keys().next().value);
        console.log(`${s.character.name} attacks ${r.targetName}: ${r.hit ? "hit for " + r.damage : "miss"}`);
        send({ to: "all", type: "attack-result", attackId, attackerId: s.ownerId || from, attackerName: s.character.name, ...r });
        break;
      }
      case "torch": {
        // Lights or douses the torch of whoever they play (any time, even off-turn).
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        s.light = await foundry(F.toggleTorch, { sceneId: s.sceneId, tokenId: s.tokenId, torch: TORCH });
        const owner = s.ownerId ? sessions.get(s.ownerId) : null;
        if (owner) owner.light = s.light;
        send({ to: from, type: "torch", light: s.light });
        await broadcastPositions();
        break;
      }
      case "look-set": {
        // A player saved their look in the character editor (any time, even off-turn);
        // the GM playing a token ("Play as") saves the look of the character played.
        const pz = possessed.get(from);
        if (pz && pz.enemy) {
          const elook = cleanLook(msg.look);
          if (!elook) throw new Error("That look is damaged.");
          await foundry(F.enemySetLook, { sceneId: pz.sceneId, id: pz.tokenId, look: elook });
          await broadcastPositions();
          break;
        }
        const ownerId = pz ? pz.ownerId : from;
        const s = sessions.get(ownerId);
        if (!s) throw new Error("Join first.");
        const look = cleanLook(msg.look);
        if (!look) throw new Error("That look is damaged.");
        if (Date.now() - (s.lookSavedAt || 0) < 2000) throw new Error("Wait a moment before saving again.");
        s.lookSavedAt = Date.now();
        if (JSON.stringify(look) === JSON.stringify(s.look)) {
          send({ to: from, type: "look", userId: ownerId, look }); // nothing changed: just confirm
          break;
        }
        await foundry(F.setLook, { actorId: s.actorId, look });
        s.look = look;
        send({ to: "all", type: "look", userId: ownerId, look });
        break;
      }
      case "sheet-get": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, actorRef(s)) });
        break;
      }
      case "sheet-action": {
        // A button on the character sheet (or the hotbar). Locked off-turn.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        const a = msg.action && typeof msg.action === "object" ? msg.action : {};
        const action = {
          kind: String(a.kind || ""),
          itemId: a.itemId ? String(a.itemId) : null,
          delta: Number(a.delta) || 0,
        };
        let result;
        try {
          result = await foundry(F.sheetAction, { ...actorRef(s), action });
        } finally {
          // The sheet changes either way (or shows why not): send it fresh.
          const sheet = await foundry(F.sheetData, actorRef(s)).catch(() => null);
          if (sheet) send({ to: from, type: "sheet", sheet });
        }
        send({ to: from, type: "sheet-result", text: result.text });
        break;
      }
      case "turn-start": {
        requireDm(from);
        await startTurnMode("DM");
        break;
      }
      case "turn-stop": {
        requireDm(from);
        await stopTurnMode();
        break;
      }
      case "turn-next": {
        // The DM moves on at any time (also ends enemies' turns).
        requireDm(from);
        await nextTurn(null);
        break;
      }
      case "turn-end": {
        // A player ends their own turn (or the GM the turn of what they play).
        const p = possessed.get(from);
        if (p && p.enemy) {
          if (!turn || !turn.enemy || turn.enemy.id !== p.tokenId) throw new Error("It isn't your turn.");
          await nextTurn(null, p.tokenId);
          break;
        }
        const uid = p ? p.ownerId : from;
        if (!turn || !turn.player || turn.player.userId !== uid) throw new Error("It isn't your turn.");
        await nextTurn(uid);
        break;
      }
      case "turn-reset": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (s.enemy) throw new Error("An enemy's turn can't be reset.");
        const uid = s.ownerId || from; // whose character it is
        const start = await withTurnLock(async () => {
          if (!turn || !turn.player || turn.player.userId !== uid) throw new Error("It isn't your turn.");
          const p = turn.player;
          // Their character: HP, items, everything as at the start of the turn.
          await foundry(F.actorRestore, { actorId: s.actorId, snap: p.snap });
          // Enemies whose HP changed this turn get it back.
          const r = await foundry(F.getPositions, { sceneId: syncSceneId, tokens: [], sceneTag: currentScene ? currentScene.name : "" });
          for (const e of r.enemies) {
            if (e.id in p.enemyHp && e.hp !== p.enemyHp[e.id]) {
              await foundry(F.enemySetHp, { sceneId: syncSceneId, id: e.id, hp: p.enemyHp[e.id] });
            }
          }
          // Back to where they stood.
          pendingMoves.delete(from);
          pendingMoves.delete(uid);
          await foundry(F.moveToken, { scene: shownName(), sceneId: s.sceneId, tokenId: s.tokenId, x: p.start.x, z: p.start.z, y: p.start.y });
          p.attacked = false;
          // Items picked up this turn go back on the floor (the restore took them away again).
          let back = false;
          for (const { l, scene } of p.lootTaken || []) {
            if (currentScene && scene === currentScene.name && sceneLoot.length < MAX_LOOT) {
              sceneLoot.push(l);
              back = true;
            }
          }
          p.lootTaken = [];
          if (back) await lootChanged();
          // Attacks of this turn are undone already: the DM can't undo them again.
          for (const [id, a] of [...attackLog]) {
            if (a.userId === uid && a.turnId === turn.turnId) attackLog.delete(id);
          }
          await foundry(
            ({ text }) => ChatMessage.create({ content: `<p>${text}</p>` }),
            { text: `${s.character.name} reset their turn.` }
          );
          return p.start;
        });
        zoneUpdate(playerKey(uid), start.x, start.z, null);
        teleportedAt.set(from, Date.now());
        teleportedAt.set(uid, Date.now());
        send({ to: "all", type: "teleport", userId: uid, x: start.x, z: start.z, y: start.y || 0 });
        send({ to: from, type: "turn-reset", x: start.x, z: start.z, y: start.y || 0 });
        broadcastTurn();
        await broadcastPositions();
        break;
      }

      case "possess": {
        // "Play as": the GM takes over one token of the shown scene (an enemy or
        // a joined player's character) and plays it by the usual rules.
        requireDm(from);
        if (!currentScene) throw new Error("Show a scene to the players first.");
        // A player character is picked by its player (the GM client knows them by user id).
        const byUser = sessions.get(String(msg.userId || ""));
        const tokenId = byUser ? byUser.tokenId : String(msg.tokenId || "");
        await flushMoves(); // a token played until now keeps its last steps
        possessed.delete(from);
        const [ownerId, owner] = sessionByToken(tokenId);
        let p;
        if (owner) {
          p = {
            actorId: owner.actorId, sceneId: owner.sceneId, tokenId, character: owner.character,
            enemy: false, ownerId, at: owner.at || owner.position, vision: owner.vision, light: owner.light || null,
            look: owner.look || null, model: "", kind: "",
          };
        } else {
          const e = (await shownEnemies()).find((en) => en.id === tokenId);
          if (!e) throw new Error("That character isn't in the scene the players see.");
          if (e.dead) throw new Error(e.name + " is dead.");
          const info = await foundry(F.possessInfo, { sceneId: syncSceneId, tokenId });
          p = {
            actorId: info.actorId, sceneId: syncSceneId, tokenId, character: info.character,
            enemy: true, ownerId: null, at: { x: e.x, z: e.z, y: e.y }, rot: Number(e.rot) || 0,
            vision: (await foundry(F.tokenVision, { sceneId: syncSceneId, tokenId }).catch(() => null)) || { mode: "basic", range: 0, senses: 0 },
            light: info.light, look: null, model: e.model || "", kind: e.type || "",
          };
        }
        possessed.set(from, p);
        console.log("DM plays as " + p.character.name);
        send({
          to: from, type: "possessed", tokenId, enemy: p.enemy, ownerId: p.ownerId || "",
          character: p.character, position: p.at || { x: 0, z: 0, y: 0 }, rot: p.rot || 0,
          vision: p.vision, light: p.light, look: p.look, model: p.model, kind: p.kind,
          hotbar: "actor_" + p.actorId,
          // The scene the players see: the GM's client shows it while playing (not the GM's working copy).
          scene: currentScene.name, scenePath: currentScene.path, sceneVersion: currentScene.version,
          warning: owner ? `${p.character.name}'s player is in the game too: both of you control this character.` : "",
        });
        send(turnStateMessage(from));
        break;
      }
      case "unpossess": {
        requireDm(from);
        await flushMoves(); // the last steps land before the GM lets go
        endPossession(from, "");
        break;
      }
      case "char-options": {
        // The "Characters" window (players) or the Content panel's New NPC (GM).
        const npc = !!msg.npc;
        if (npc) requireDm(from);
        const r = await foundry(F.charOptions, { userId: from, rules: characterRules(), npc });
        send({ to: from, type: "char-options", ...r });
        break;
      }
      case "char-new": {
        if (dms.has(from)) throw new Error("The GM makes NPCs in the Content panel (Creatures).");
        const last = charMade.get(from) || 0;
        if (Date.now() - last < 10000) throw new Error("Wait a few seconds before making another character.");
        charMade.set(from, Date.now());
        const name = cleanText(msg.name, 60);
        const r = await switchCharacter(from, () => foundry(F.charCreate, {
          userId: from, name, type: String(msg.actorType || ""), choice: String(msg.choice || "").slice(0, 200),
          rules: characterRules(), npc: false,
        }));
        console.log(`Player made a new character: ${r.name}`);
        send({ to: from, type: "char-result", text: `You now play ${r.name}.${r.note ? " " + r.note : ""}` });
        break;
      }
      case "char-select": {
        if (dms.has(from)) throw new Error("The GM plays characters with Play as.");
        const actorId = String(msg.actorId || "");
        if (!/^[A-Za-z0-9]{16}$/.test(actorId)) throw new Error("Pick a character first.");
        if (sessions.get(from)?.actorId === actorId) throw new Error("You already play that character.");
        const r = await switchCharacter(from, () => foundry(F.charSelect, { userId: from, actorId }));
        send({ to: from, type: "char-result", text: `You now play ${r.name}.` });
        break;
      }
      case "npc-new": {
        // A non-monster NPC (friendly or neutral) for the GM to place and dress.
        requireDm(from);
        const name = cleanText(msg.name, 60);
        if (!name) throw new Error("Give the NPC a name.");
        const r = await contentLocked(() => foundry(F.charCreate, {
          userId: from, name, type: String(msg.actorType || ""), rules: characterRules(), npc: true,
          attitude: ["neutral", "enemy"].includes(msg.attitude) ? msg.attitude : "friendly",
        }));
        send({ to: from, type: "npc-created", item: { src: r.src, id: r.id, name: r.name, type: r.type } });
        break;
      }
      case "enemy-types": {
        requireDm(from);
        send({
          to: from,
          type: "enemy-types",
          types: Object.entries(ENEMY_TYPES).map(([id, t]) => ({ id, name: t.name })),
        });
        break;
      }
      case "enemy-place": {
        requireDm(from);
        const list = (Array.isArray(msg.enemies) ? msg.enemies : [])
          .slice(0, MAX_ENEMIES_PER_REQUEST)
          .map((e) => ({
            type: String(e?.type || ""),
            ref: cleanRef(e?.ref),
            model: cleanModel(e?.model),
            attitude: ["enemy", "neutral", "friendly"].includes(e?.attitude) ? e.attitude : "",
            look: e?.look && cleanLook(e.look) ? JSON.stringify(cleanLook(e.look)) : "",
            x: Math.round(Number(e?.x) * 100) / 100,
            z: Math.round(Number(e?.z) * 100) / 100,
            rot: Math.round((Number(e?.rot) || 0) * 100) / 100,
            y: Math.max(0, Math.min(40, Math.round((Number(e?.y) || 0) * 100) / 100)),
            scene: currentScene ? currentScene.name : "",
          }))
          .filter((e) => (ENEMY_TYPES[e.type] || ACTOR_TYPE.test(e.type) || e.ref) && Number.isFinite(e.x) && Number.isFinite(e.z));
        if (!currentScene) throw new Error("Show a scene to the players first; enemies belong to the shown scene.");
        if (list.length === 0) throw new Error("Nothing to place.");
        // Creatures from the content browser: a compendium one is copied into the world once.
        const resolved = new Map();
        for (const e of list) {
          if (!e.ref) continue;
          const k = e.ref.src + "|" + e.ref.id;
          if (!resolved.has(k)) resolved.set(k, (await contentLocked(() => foundry(F.contentEnemy, e.ref))).id);
          e.type = "actor:" + resolved.get(k);
        }
        for (const e of list) delete e.ref;
        const ids = await placeEnemies(list);
        send({ to: from, type: "enemy-placed", ids: ids.slice(0, 50) }); // the DM's New NPC opens the new one
        break;
      }
      case "content-list": {
        // The DM's content browser: items or creatures from the world and the compendiums.
        requireDm(from);
        const kind = msg.kind === "enemies" ? "enemies" : "items";
        const source = ["world", "packs"].includes(msg.source) ? msg.source : "all";
        const r = await foundry(F.listContent, { kind, query: String(msg.query || "").slice(0, 40), source, limit: 150 });
        const out = { to: from, type: "content-list", ...r };
        while (out.list.length > 1 && Buffer.byteLength(JSON.stringify(out)) > MAX_MESSAGE) out.list = out.list.slice(0, Math.floor(out.list.length * 0.8));
        send(out);
        break;
      }
      case "item-create": {
        requireDm(from);
        const name = cleanText(msg.name, 60);
        if (!name) throw new Error("Give the item a name.");
        const item = await contentLocked(() => foundry(F.createItem, { name, type: String(msg.itemType || ""), description: cleanText(msg.description, 2000, true) }));
        send({ to: from, type: "content-created", item });
        break;
      }
      case "item-give": {
        requireDm(from);
        const ref = cleanRef(msg.ref);
        if (!ref) throw new Error("Pick an item first.");
        const target = sessions.get(String(msg.userId || ""));
        if (!target) throw new Error("That player isn't in the game.");
        const count = Math.max(1, Math.min(99, Math.round(Number(msg.count) || 1)));
        const r = await giveTo(String(msg.userId), target, ref, count, "Gift from the DM");
        send({ to: from, type: "content-result", text: `Gave ${count > 1 ? count + " x " : ""}${r.name} to ${target.character.name}.` });
        break;
      }
      case "loot-place": {
        requireDm(from);
        if (!currentScene) throw new Error("Show a scene to the players first; items lie in the shown scene.");
        const ref = cleanRef(msg.ref);
        const x = Number(msg.x), z = Number(msg.z);
        if (!ref || !Number.isFinite(x) || !Number.isFinite(z)) throw new Error("Pick an item and a spot.");
        if (sceneLoot.length >= MAX_LOOT || Buffer.byteLength(JSON.stringify(lootMessage("all"))) > MAX_MESSAGE - 400) {
          throw new Error(`At most ${MAX_LOOT} items can lie in one scene.`);
        }
        sceneLoot.push({
          id: String(nextLootId++), ref, name: cleanText(msg.name, 40) || "Item",
          count: Math.max(1, Math.min(99, Math.round(Number(msg.count) || 1))),
          x: Math.round(x * 100) / 100, z: Math.round(z * 100) / 100,
          y: Math.max(0, Math.min(40, Math.round((Number(msg.y) || 0) * 20) / 20)),
          look: PROP_KINDS.includes(msg.look) ? msg.look : "chest",
        });
        await lootChanged();
        break;
      }
      case "loot-remove": {
        requireDm(from);
        const i = sceneLoot.findIndex((l) => l.id === String(msg.id));
        if (i >= 0) {
          sceneLoot.splice(i, 1);
          await lootChanged();
        }
        break;
      }
      case "loot-take": {
        // A player presses E next to an item lying in the scene.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (s.enemy) throw new Error("Enemies don't pick up items.");
        const i = sceneLoot.findIndex((l) => l.id === String(msg.id));
        if (i < 0) break; // someone was quicker
        const l = sceneLoot[i];
        const at = s.at || s.position;
        if (!at || Math.hypot(at.x - l.x, at.z - l.z) > 2.0 || Math.abs((at.y || 0) - l.y) > 1.5) break;
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        // Off the floor before anything slow, so two players can't both take it.
        // Once the give has started it never goes back (a slow Foundry could
        // otherwise hand it out and leave it lying too).
        sceneLoot.splice(i, 1);
        await lootChanged();
        if (turn && turn.player && turn.player.userId === (s.ownerId || from)) turn.player.lootTaken.push({ l, scene: currentScene ? currentScene.name : "" });
        await giveTo(from, s, l.ref, l.count, "Picked up");
        break;
      }
      case "enemy-move": {
        requireDm(from);
        const x = Number(msg.x), z = Number(msg.z), rot = Number(msg.rot) || 0;
        if (!Number.isFinite(x) || !Number.isFinite(z)) throw new Error("Bad position.");
        const y = Number.isFinite(Number(msg.y)) ? Math.max(0, Math.min(40, Number(msg.y))) : undefined;
        await foundry(F.enemyMove, { sceneId: syncSceneId, id: String(msg.id || ""), x, z, rot, y });
        await broadcastPositions();
        zoneUpdate(enemyKey(String(msg.id || "")), x, z, { kind: "enemy", id: String(msg.id || ""), name: null });
        break;
      }
      case "enemy-delete": {
        requireDm(from);
        // ids missing: remove every enemy of the scene the players see.
        const ids = Array.isArray(msg.ids) ? msg.ids.map(String) : null;
        for (const k of [...zoneState.keys()]) {
          if (k.startsWith("e:") && (!ids || ids.includes(k.slice(2)))) zoneState.delete(k);
        }
        await foundry(F.enemyDelete, {
          sceneId: syncSceneId,
          ids,
          sceneTag: currentScene ? currentScene.name : "",
        });
        for (const [gm, p] of [...possessed]) {
          if (p.enemy && (!ids || ids.includes(p.tokenId))) endPossession(gm, "That enemy was removed.");
        }
        await broadcastPositions();
        break;
      }
      case "enemy-hp": {
        requireDm(from);
        const hp = Number(msg.hp);
        if (!Number.isFinite(hp)) throw new Error("Give a number of HP.");
        await foundry(F.enemySetHp, { sceneId: syncSceneId, id: String(msg.id || ""), hp });
        await broadcastPositions();
        break;
      }
      case "enemy-look": {
        // The GM dresses an NPC / enemy in the character editor (null = back to its model).
        requireDm(from);
        const look = msg.look ? cleanLook(msg.look) : null;
        if (msg.look && !look) throw new Error("That look is damaged.");
        await foundry(F.enemySetLook, { sceneId: syncSceneId, id: String(msg.id || ""), look });
        await broadcastPositions();
        break;
      }
      case "enemy-looks-get": {
        // A client saw a look key (positions "lk") it doesn't have yet.
        if (!sessions.has(from) && !dms.has(from)) throw new Error("Join first.");
        const ids = (Array.isArray(msg.ids) ? msg.ids : []).map(String).filter((id) => /^[A-Za-z0-9]{1,32}$/.test(id)).slice(0, 40);
        if (ids.length === 0) break;
        const list = (await foundry(F.enemyLooks, { sceneId: syncSceneId, ids }))
          .map((e) => {
            const look = e.look ? cleanLook(e.look) : null;
            return { id: e.id, lk: look ? e.lk : "", look }; // a damaged flag = no look (no re-asking)
          });
        const out = { to: from, type: "enemy-looks", list };
        while (out.list.length > 1 && Buffer.byteLength(JSON.stringify(out)) > MAX_MESSAGE) out.list = out.list.slice(0, Math.ceil(out.list.length / 2));
        send(out); // the client asks again for any left out
        break;
      }
      case "enemy-height": {
        requireDm(from);
        const h = Number(msg.h);
        if (!Number.isFinite(h)) throw new Error("Give a height from 1 to 100.");
        await foundry(F.enemySetHeight, { sceneId: syncSceneId, id: String(msg.id || ""), h });
        await broadcastPositions();
        break;
      }
      case "macro-list": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const macros = Mac.cleanMacros(await foundry(F.getMacros, actorRef(s)));
        send({ to: from, type: "macro-list", macros, example: Mac.EXAMPLE });
        break;
      }
      case "macro-check": {
        const r = Mac.parseMacro(String(msg.script || ""));
        send({ to: from, type: "macro-checked", errors: r.errors });
        break;
      }
      case "macro-save": {
        // Saves one macro (new or changed) or, with delete, removes it.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (Date.now() - (s.macroSavedAt || 0) < 1000) throw new Error("Wait a moment before saving again.");
        s.macroSavedAt = Date.now();
        let macros = Mac.cleanMacros(await foundry(F.getMacros, actorRef(s)));
        const m = Mac.cleanMacros([msg.macro])[0];
        if (!m) throw new Error("A macro needs a name.");
        const errors = msg.delete ? [] : Mac.parseMacro(m.script).errors;
        if (msg.delete) macros = macros.filter((x) => x.id !== m.id);
        else {
          const i = macros.findIndex((x) => x.id === m.id);
          if (i >= 0) macros[i] = m;
          else if (macros.length >= Mac.MAX_MACROS) throw new Error(`At most ${Mac.MAX_MACROS} macros.`);
          else macros.push(m);
          if (macros.reduce((n, x) => n + x.script.length, 0) > Mac.MAX_TOTAL) {
            throw new Error(`All your macros together can be at most ${Mac.MAX_TOTAL} characters.`);
          }
        }
        await foundry(F.setMacros, { ...actorRef(s), macros });
        send({ to: from, type: "macro-list", macros, example: Mac.EXAMPLE, saved: msg.delete ? "" : m.id, deleted: !!msg.delete, errors });
        break;
      }
      case "macro-run": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        if (Date.now() - (s.macroRanAt || 0) < 1000) throw new Error("Wait a moment before the next macro.");
        s.macroRanAt = Date.now();
        const macros = Mac.cleanMacros(await foundry(F.getMacros, actorRef(s)));
        const m = macros.find((x) => x.id === String(msg.id || ""));
        if (!m) throw new Error("That macro no longer exists.");
        const p = Mac.parseMacro(m.script);
        if (!p.ok) throw new Error(`Macro "${m.name}" has errors: ${p.errors[0]}`);
        const abilities = await foundry(F.actorAbilities, actorRef(s));
        const r = Mac.runMacro(p.prog, abilities);
        await foundry(F.macroChat, { ...actorRef(s), title: `${s.character.name}: ${m.name}`, lines: r.lines, details: r.details });
        send({ to: "all", type: "macro-result", userId: from, name: s.character.name, macro: m.name, lines: r.lines });
        break;
      }
      case "asset-need": {
        // A client lacks asset library files (a scene's objects, textures, wall
        // kits, a character's body): upload them to Foundry if they aren't there.
        // Runs on its own, so this client's moves don't wait for the uploads.
        // (Also before the join is answered: clients fetch the library lists at login.
        // Only files the library's index lists are ever uploaded.)
        const req = String(msg.req || "").slice(0, 40);
        const files = (Array.isArray(msg.files) ? msg.files : []).slice(0, 400).map(String).filter((k) => k.length < 300);
        if (!library.available()) {
          send({ to: from, type: "asset-ready", req, ok: 0, missing: files.slice(0, 50), missingCount: files.length,
            note: "The rules bot has no asset library next to it (start it from the GM's game folder)." });
          break;
        }
        library.ensure(files)
          .then((r) => send({ to: from, type: "asset-ready", req, ok: r.ok, missing: r.missing.slice(0, 50), missingCount: r.missing.length }))
          .catch((e) => send({ to: from, type: "asset-ready", req, ok: 0, missing: [], missingCount: files.length, note: e.message }));
        break;
      }
      case "model-chunk": {
        // An imported character model (rigged GLB) arrives in 30 KB pieces; it is
        // saved in Foundry's data folder (foundry3d-models/<id>.glb), where every
        // client downloads it from. id = first 16 hex digits of its SHA-256.
        const s = sessions.get(from);
        if (!s) throw new Error("Join first.");
        const total = Math.round(Number(msg.total));
        const index = Math.round(Number(msg.index));
        const id = String(msg.id || "");
        if (!/^[0-9a-f]{16}$/.test(id)) throw new Error("That model has a bad name.");
        if (!(total >= 1 && total <= Math.ceil(MAX_MODEL_BYTES / 30000) && index >= 0 && index < total)) throw new Error("That model is too big.");
        if (index === 0) s.modelUpload = { id: String(msg.uploadId || ""), model: id, total, parts: [], bytes: 0 };
        const up = s.modelUpload;
        if (!up || up.id !== String(msg.uploadId || "") || up.model !== id || index !== up.parts.length) {
          s.modelUpload = null;
          throw new Error("Part of the model got lost. Try saving again.");
        }
        const part = Buffer.from(String(msg.data || ""), "base64");
        up.bytes += part.length;
        if (up.bytes > MAX_MODEL_BYTES) { s.modelUpload = null; throw new Error("That model is too big (8 MB at most)."); }
        up.parts.push(part);
        if (up.parts.length < up.total) break;
        s.modelUpload = null;
        const buffer = Buffer.concat(up.parts);
        const hash = require("crypto").createHash("sha256").update(buffer).digest("hex").slice(0, 16);
        if (hash !== id) throw new Error("The model arrived damaged. Try saving again.");
        if (buffer.toString("latin1", 0, 4) !== "glTF") throw new Error("That isn't a GLB model.");
        await foundry(F.saveModel, { id, base64: buffer.toString("base64") });
        console.log(`${s.character.name} shared an imported model (${id}, ${Math.round(buffer.length / 1024)} KB)`);
        send({ to: from, type: "model-saved", id });
        break;
      }
      case "scene-chunk": {
        // File > Save sends the scene in 30 KB pieces (client/scene_upload.gd): Godot
        // sends at most 64 KB per message, so a big scene sent in one message never
        // arrived. Put together, it is saved exactly like "scene-save".
        requireDm(from);
        const s = dms.get(from); // the DM's own entry holds the upload in progress
        const total = Math.round(Number(msg.total));
        const index = Math.round(Number(msg.index));
        const id = String(msg.uploadId || "");
        const tooBig = `That scene is too big to save (${MAX_SCENE_BYTES / 1048576} MB at most).`;
        if (!(total >= 1 && total <= Math.ceil(MAX_SCENE_BYTES / 30000) && index >= 0 && index < total)) throw new Error(tooBig);
        if (index === 0) s.sceneUpload = { id, name: String(msg.name || ""), total, parts: [], bytes: 0 };
        const up = s.sceneUpload;
        if (!up || up.id !== id || up.total !== total || index !== up.parts.length) {
          s.sceneUpload = null;
          throw new Error("Part of the scene got lost on the way. Try saving again.");
        }
        const part = Buffer.from(String(msg.data || ""), "base64");
        up.bytes += part.length;
        if (up.bytes > MAX_SCENE_BYTES) { s.sceneUpload = null; throw new Error(tooBig); }
        up.parts.push(part);
        if (up.parts.length < up.total) break;
        s.sceneUpload = null;
        let data = null;
        try { data = JSON.parse(Buffer.concat(up.parts).toString("utf8")); } catch { data = null; }
        if (!data || typeof data !== "object") throw new Error("The scene arrived damaged. Try saving again.");
        send({ to: from, type: "scene-received", uploadId: id, name: up.name });
        await handle(from, { type: "scene-save", name: up.name, scene: data.scene, logic: data.logic, uploadId: id });
        break;
      }
      case "asset-chunk": {
        // A picture or sound from the DM's computer, in 30 KB pieces, saved in
        // Foundry's data folder (foundry3d-textures/ or foundry3d-sounds/).
        requireDm(from);
        const s = dms.get(from); // the DM's own entry holds the upload in progress
        const name = String(msg.name || "");
        const ext = name.split(".").pop().toLowerCase();
        const type = ASSET_TYPES[ext];
        if (!type || type.kind !== msg.kind || !/^[\w .()-]{1,80}$/.test(name) || name.includes(".."))
          throw new Error("That file can't be used (pictures: png, jpg, webp; sounds: ogg, mp3, wav).");
        const total = Math.round(Number(msg.total));
        const index = Math.round(Number(msg.index));
        if (!(total >= 1 && total <= Math.ceil(MAX_ASSET_BYTES / 30000) && index >= 0 && index < total)) throw new Error("That file is too big (10 MB at most).");
        if (index === 0) s.assetUpload = { id: String(msg.uploadId || ""), name, total, parts: [], bytes: 0 };
        const up = s.assetUpload;
        if (!up || up.id !== String(msg.uploadId || "") || up.name !== name || index !== up.parts.length) {
          s.assetUpload = null;
          throw new Error("Part of the file got lost. Try again.");
        }
        const part = Buffer.from(String(msg.data || ""), "base64");
        up.bytes += part.length;
        if (up.bytes > MAX_ASSET_BYTES) { s.assetUpload = null; throw new Error("That file is too big (10 MB at most)."); }
        up.parts.push(part);
        if (up.parts.length < up.total) break;
        s.assetUpload = null;
        const buffer = Buffer.concat(up.parts);
        if (!type.ok(buffer)) throw new Error(`That file isn't really a .${ext} file.`);
        const folder = type.kind === "texture" ? "foundry3d-textures" : "foundry3d-sounds";
        const where = await foundry(F.saveAsset, { folder, name, base64: buffer.toString("base64"), mime: type.mime });
        console.log(`The DM saved ${where} (${Math.round(buffer.length / 1024)} KB)`);
        send({ to: from, type: "asset-saved", kind: type.kind, name, path: where });
        break;
      }
      case "import-chunk": {
        // A sheet file (PDF or JSON) arrives in pieces of 40 KB (every Foundry
        // client sees each piece, and Godot clients read at most 64 KB at once).
        const s = sessions.get(from);
        if (!s) throw new Error("Join first.");
        const kind = msg.kind === "json" ? "json" : "pdf";
        const total = Math.round(Number(msg.total));
        const index = Math.round(Number(msg.index));
        const max = kind === "json" ? Imp.MAX_JSON_BYTES : Imp.MAX_PDF_BYTES;
        if (!(total >= 1 && total <= Math.ceil(max / 30000) && index >= 0 && index < total)) throw new Error("That file is too big.");
        if (index === 0) s.upload = { id: String(msg.uploadId || ""), kind, total, parts: [], bytes: 0 };
        const up = s.upload;
        if (!up || up.id !== String(msg.uploadId || "") || index !== up.parts.length) {
          s.upload = null;
          throw new Error("Part of the file got lost. Try again.");
        }
        const part = Buffer.from(String(msg.data || ""), "base64");
        up.bytes += part.length;
        if (up.bytes > max) { s.upload = null; throw new Error(`That file is too big (${max / 1048576} MB at most).`); }
        up.parts.push(part);
        if (up.parts.length < up.total) break;
        s.upload = null;
        const buffer = Buffer.concat(up.parts);
        const result = kind === "json" ? Imp.mapJson(buffer) : Imp.mapMorkBorg(await Imp.extractSafely(buffer));
        s.importPreview = result;
        const preview = { ...result };
        delete preview.items;
        preview.exactItems = Array.isArray(result.items) ? result.items.length : 0;
        preview.character = s.character.name;
        if (JSON.stringify(preview).length > 50000) throw new Error("That sheet holds too much text to import.");
        send({ to: from, type: "import-preview", result: preview });
        break;
      }
      case "import-apply": {
        const s = sessions.get(from);
        if (!s) throw new Error("Join first.");
        if (turn) throw new Error("Import a sheet outside turn-based mode.");
        if (!s.importPreview) throw new Error("Open a sheet file first.");
        const data = Imp.cleanImport(msg.data);
        const items = data.replaceItems && msg.data?.exactItems !== false && Array.isArray(s.importPreview.items) ? s.importPreview.items : null;
        const snap = await foundry(F.actorSnapshot, { actorId: s.actorId });
        let r;
        try {
          r = await foundry(F.importApply, { actorId: s.actorId, data, items });
        } catch (e) {
          // Put back whatever was half written.
          await foundry(F.actorRestore, { actorId: s.actorId, snap }).catch(() => {});
          throw new Error("The import failed, nothing was changed: " + e.message);
        }
        // Undo is for fixing a bad import straight away, not for healing later.
        s.importSnap = { snap, until: Date.now() + 120000 };
        s.importPreview = null;
        send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, { actorId: s.actorId }) });
        send({ to: from, type: "import-done", undo: true, text: `Sheet imported onto ${s.character.name}` + (data.replaceItems ? ` (${r.items} items).` : ".") });
        break;
      }
      case "import-undo": {
        const s = sessions.get(from);
        if (!s) throw new Error("Join first.");
        if (turn) throw new Error("Undo the import outside turn-based mode.");
        if (!s.importSnap || Date.now() > s.importSnap.until) {
          s.importSnap = null;
          throw new Error("There is no import to undo (undo works for 2 minutes after an import).");
        }
        await foundry(F.actorRestore, { actorId: s.actorId, snap: s.importSnap.snap });
        s.importSnap = null;
        send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, { actorId: s.actorId }) });
        send({ to: from, type: "import-done", undo: false, text: "Import undone: your character is back as it was." });
        break;
      }
      case "enemy-orders": {
        requireDm(from);
        const orders = Array.isArray(msg.orders) ? msg.orders.slice(0, 50) : [];
        const positions = await foundry(F.getPositions, {
          sceneId: syncSceneId, tokens: [], sceneTag: currentScene ? currentScene.name : "",
        });
        const notes = [];
        await withTurnLock(async () => {
          for (const o of orders) {
            if (o && typeof o === "object") await runEnemyOrder(o, positions, notes);
          }
        });
        await broadcastPositions();
        if (turn) broadcastTurn();
        if (notes.length) console.log("Enemy orders: " + notes.join(" "));
        send({ to: from, type: "orders-done", notes });
        break;
      }
      case "enemy-sheet": {
        requireDm(from);
        const sheet = await foundry(F.enemySheet, { sceneId: syncSceneId, id: String(msg.id || "") });
        send({ to: from, type: "enemy-sheet", sheet });
        break;
      }
      case "enemy-morale": {
        requireDm(from);
        const r = await foundry(F.enemyMorale, { sceneId: syncSceneId, id: String(msg.id || "") });
        send({ to: from, type: "orders-done", notes: [r.text] });
        break;
      }
      case "attack-undo": {
        // The DM overrides a roll: the target gets back the HP that attack took
        // (other attacks and HP the DM set since then stay).
        requireDm(from);
        const a = attackLog.get(String(msg.attackId || ""));
        if (!a) throw new Error("That attack is too old to undo.");
        if (a.kind === "player") {
          await foundry(F.actorAdjustHp, { actorId: a.actorId, delta: a.damage });
          for (const [uid, s] of sessions) {
            if (s.actorId !== a.actorId) continue;
            const sheet = await foundry(F.sheetData, { actorId: s.actorId }).catch(() => null);
            if (sheet) send({ to: uid, type: "sheet", sheet });
          }
        } else await foundry(F.enemyAdjustHp, { sceneId: syncSceneId, id: a.targetId, delta: a.damage });
        attackLog.delete(String(msg.attackId));
        await foundry(
          ({ text }) => ChatMessage.create({ content: `<p>${text}</p>` }),
          { text: `DM undid ${a.attacker}'s attack on ${a.targetName}.` }
        );
        send({ to: "all", type: "attack-undone", attackId: String(msg.attackId) });
        await broadcastPositions();
        break;
      }
      default:
        throw new Error("Unknown request: " + msg.type);
    }
  } catch (e) {
    console.error("Error handling '" + msg.type + "': " + e.message);
    send({ to: from, type: "error", message: e.message });
  }
}

// ---------- Turn-based mode ----------
// Started by the DM's hotkey (and, later, by triggers: call startTurnMode()).
// Foundry's combat tracker keeps the order (the system's initiative roll).
// On a player's turn they may move up to their allowance and attack once; the
// rest of the game is locked for them. "Reset turn" puts back their position,
// their character (HP, items) and the HP of enemies changed during that turn.

let turn = null; // { combatId, turnId, round, current, order, player }
// player: { userId, start: {x, z}, snap, enemyHp: {id: hp}, attacked, allowance }
let turnLock = Promise.resolve();
function withTurnLock(fn) {
  const run = turnLock.then(fn);
  turnLock = run.catch(() => {});
  return run;
}

function turnStateMessage(to) {
  if (!turn || !turn.current) return { to, type: "turn-state", active: false };
  const p = turn.player;
  return {
    to,
    type: "turn-state",
    active: true,
    turnId: turn.turnId,
    round: turn.round,
    current: turn.current,
    order: (turn.order || []).map((o) => o.name),
    allowance: p ? p.allowance : turn.enemy ? Math.max(0, turn.enemy.allowance - turn.enemy.moved) : 0,
    attacked: p ? p.attacked : turn.enemy ? turn.enemy.attacked : false,
  };
}

function broadcastTurn() {
  send(turnStateMessage("all"));
}

function sessionByToken(tokenId) {
  for (const [userId, s] of sessions) if (s.tokenId === tokenId) return [userId, s];
  return [null, null];
}

// "Play as": what a user acts as. The GM's possessed token, else their own character.
function actingSession(userId) {
  return possessed.get(userId) || sessions.get(userId);
}

// The actor for Foundry calls. A possessed enemy is an unlinked token: its own copy.
function actorRef(s) {
  return s.enemy ? { actorId: s.actorId, sceneId: s.sceneId, tokenId: s.tokenId } : { actorId: s.actorId };
}

// Trigger zones: a possessed enemy stands in them as that enemy, a possessed
// character as its own player.
function actorKey(userId, s) {
  return s.enemy ? enemyKey(s.tokenId) : playerKey(s.ownerId || userId);
}

function whoOf(userId, s) {
  return s.enemy ? { kind: "enemy", id: s.tokenId, name: null }
    : { kind: "player", userId: s.ownerId || userId, name: s.character.name };
}

// The GM stops playing a token (asked, or it went away); their client goes back to the GM view.
function endPossession(gm, reason) {
  possessed.delete(gm);
  pendingMoves.delete(gm);
  send({ to: gm, type: "unpossessed", reason });
}

function shownEnemies() {
  return foundry(F.getPositions, {
    sceneId: syncSceneId,
    tokens: [],
    sceneTag: currentScene ? currentScene.name : "",
  }).then((r) => r.enemies);
}

// Squares a character may move per turn: the actor's foundry3d.moveSquares flag
// if set in Foundry, otherwise turnMoveSquares from config.json (default 6).
async function moveAllowance(s) {
  const flag = await foundry(
    ({ actorId }) => Number(game.actors.get(actorId)?.getFlag("foundry3d", "moveSquares")),
    { actorId: s.actorId }
  ).catch(() => NaN);
  if (Number.isFinite(flag) && flag > 0) return flag;
  const c = Number(config.turnMoveSquares);
  return Number.isFinite(c) && c > 0 ? c : 6;
}

// Squares an enemy may move per turn: its actor's foundry3d.moveSquares flag,
// otherwise turnMoveSquares from config.json (default 6).
async function enemyAllowance(tokenId) {
  const flag = await foundry(
    ({ sceneId, tokenId }) => Number(game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor?.getFlag("foundry3d", "moveSquares")),
    { sceneId: syncSceneId, tokenId }
  ).catch(() => NaN);
  if (Number.isFinite(flag) && flag > 0) return flag;
  const c = Number(config.turnMoveSquares);
  return Number.isFinite(c) && c > 0 ? c : 6;
}

// ---------- Enemy orders (the DM's RTS controls) ----------
// The DM's client finds each path (around walls and solid objects); here we check
// it is a chain of neighbouring squares, cut it at the enemy's turn distance in
// turn-based mode, move the token, and run any attack at the end of it.
const MAX_ORDER_STEPS = 300;

function cleanPath(from, path) {
  const out = [];
  let px = Math.round(from.x), pz = Math.round(from.z);
  for (const p of Array.isArray(path) ? path.slice(0, MAX_ORDER_STEPS) : []) {
    if (!Array.isArray(p)) break;
    const x = Number(p[0]), z = Number(p[1]);
    if (!Number.isInteger(x) || !Number.isInteger(z)) break;
    if (Math.abs(x - px) > 1 || Math.abs(z - pz) > 1 || (x === px && z === pz)) break; // not a neighbour
    out.push([x, z]);
    px = x;
    pz = z;
  }
  return out;
}

async function runEnemyOrder(order, positions, notes) {
  const id = String(order.id || "");
  const e = positions.enemies.find((en) => en.id === id);
  if (!e) { notes.push("That creature isn't in the shown scene."); return; }
  if (e.dead) { notes.push(e.name + " is dead."); return; }
  if (turn && !(turn.enemy && turn.enemy.id === id)) {
    notes.push("It isn't " + e.name + "'s turn.");
    return;
  }
  let path = cleanPath(e, order.path);
  if (!path.length && !order.attack) {
    notes.push(e.name + " got no usable path (it must start next to its square).");
    return;
  }
  let spent = 0;
  if (turn && turn.enemy) {
    // Pay for each step (diagonals cost more) until the turn's distance runs out.
    let left = turn.enemy.allowance - turn.enemy.moved;
    let px = Math.round(e.x), pz = Math.round(e.z), n = 0;
    for (const [x, z] of path) {
      const cost = Math.hypot(x - px, z - pz);
      if (cost > left + 0.01) break;
      left -= cost;
      px = x; pz = z; n++;
    }
    spent = turn.enemy.allowance - turn.enemy.moved - left;
    if (n < path.length) notes.push(e.name + " stopped: no movement left this turn.");
    path = path.slice(0, n);
  }
  let x = Math.round(e.x), z = Math.round(e.z), rot = Number(e.rot) || 0;
  if (path.length) {
    const last = path[path.length - 1];
    const prev = path.length > 1 ? path[path.length - 2] : [x, z];
    rot = Math.atan2(-(last[0] - prev[0]), -(last[1] - prev[1]));
    [x, z] = last;
    try {
      await foundry(F.enemyMove, { sceneId: syncSceneId, id, x, z, rot });
    } catch (err) {
      notes.push(e.name + " couldn't move: " + err.message);
      return;
    }
    if (turn && turn.enemy && spent) turn.enemy.moved += spent; // paid once the move worked
    send({ to: "all", type: "enemy-path", id, points: path });
    for (const [px, pz] of path) zoneUpdate(enemyKey(id), px, pz, { kind: "enemy", id, name: null });
  }
  if (order.attack) await enemyAttack(id, e.name, { x, z }, String(order.attack), notes, order.light);
}

async function enemyAttack(id, name, at, targetUserId, notes, rawLight) {
  const s = sessions.get(targetUserId);
  if (!s) { notes.push("That player has left."); return; }
  if (turn && turn.enemy && turn.enemy.id === id && turn.enemy.attacked) {
    notes.push(name + " already attacked this turn.");
    return;
  }
  await flushMoves(); // the player's latest steps
  const pos = await foundry(F.tokenPosition, { sceneId: s.sceneId, tokenId: s.tokenId });
  // Next to them: their square (rounded) touches the enemy's, diagonals too.
  if (!pos || Math.max(Math.abs(Math.round(pos.x) - at.x), Math.abs(Math.round(pos.z) - at.z)) > 1) {
    notes.push(name + " is too far away to attack " + s.character.name + ".");
    return;
  }
  const mine = turn && turn.enemy && turn.enemy.id === id ? turn.enemy : null;
  if (mine) mine.attacked = true; // set first, so a second order can't slip in
  const facing = Math.round(Math.atan2(-(pos.x - at.x), -(pos.z - at.z)) * 100) / 100;
  let r;
  try {
    // Light from the attacker's side; the player's defence gets the opposite change.
    const info = lightInfo(rawLight, await foundry(F.tokenVision, { sceneId: syncSceneId, tokenId: id }).catch(() => null), s.vision);
    info.drMod = -info.drMod;
    r = await foundry(F.enemyAttack, { sceneId: syncSceneId, enemyId: id, actorId: s.actorId, facing, light: info });
  } catch (e) {
    if (mine) mine.attacked = false; // no roll was made
    notes.push(name + " couldn't attack: " + e.message);
    return;
  }
  const attackId = String(nextAttackId++);
  attackLog.set(attackId, {
    kind: "player", actorId: s.actorId, damage: r.hpBefore - r.hp, attacker: r.attackerName,
    targetName: r.targetName, turnId: turn ? turn.turnId : null,
  });
  if (attackLog.size > 50) attackLog.delete(attackLog.keys().next().value);
  console.log(`${r.attackerName} attacks ${r.targetName}: ${r.hit ? "hit for " + r.damage : "defended"}`);
  send({ to: "all", type: "enemy-attack-result", attackId, enemyId: id, targetUserId, ...r });
  const sheet = await foundry(F.sheetData, { actorId: s.actorId }).catch(() => null);
  if (sheet) send({ to: targetUserId, type: "sheet", sheet });
}

// Read whose turn it is from Foundry and set it up. Skips dead enemies and
// players who have left.
async function beginTurn() {
  for (let guard = 0; guard < 100; guard++) {
    const st = await foundry(F.combatState, { combatId: turn.combatId });
    if (!st || !st.current) throw new Error("Turn-based mode has ended in Foundry.");
    turn.round = st.round;
    turn.order = st.order;
    turn.turnId = (turn.turnId || 0) + 1;
    const [userId, s] = sessionByToken(st.current.tokenId);
    let skip = false;
    if (userId) {
      await flushMoves();
      const start = (await foundry(F.tokenPosition, { sceneId: s.sceneId, tokenId: s.tokenId })) || { x: 0, z: 0 };
      const snap = await foundry(F.actorSnapshot, { actorId: s.actorId });
      const enemyHp = {};
      for (const e of await shownEnemies()) enemyHp[e.id] = e.hp;
      turn.current = { kind: "player", userId, name: s.character.name };
      turn.enemy = null;
      turn.player = { userId, start, snap, enemyHp, attacked: false, lootTaken: [], allowance: await moveAllowance(s) };
    } else {
      turn.player = null;
      const e = (await shownEnemies()).find((en) => en.id === st.current.tokenId);
      if (!e || e.dead) skip = true; // dead, removed, or a player who left
      else {
        turn.current = { kind: "enemy", id: e.id, name: e.name };
        turn.enemy = { id: e.id, allowance: await enemyAllowance(e.id), moved: 0, attacked: false };
      }
    }
    if (!skip) {
      console.log(`Round ${turn.round}: ${turn.current.name}'s turn.`);
      broadcastTurn();
      return;
    }
    await foundry(F.combatNext, { combatId: turn.combatId });
  }
  throw new Error("Nobody left who can take a turn.");
}

// After a failure mid-turn-change, end the mode cleanly instead of hanging.
async function abortTurnMode(e) {
  const combatId = turn && turn.combatId;
  turn = null;
  if (combatId) await foundry(F.combatEnd, { combatId }).catch(() => {});
  broadcastTurn();
  throw e;
}

// The entry point for starting turn-based mode (DM hotkey now, triggers later).
async function startTurnMode(reason) {
  return withTurnLock(async () => {
    if (turn) throw new Error("Turn-based mode is already on.");
    if (!syncSceneId) throw new Error("The rules bot isn't ready yet.");
    await flushMoves();
    for (const s of sessions.values()) s.importSnap = null; // no undoing an import mid-fight
    const tokenIds = [...sessions.values()].map((s) => s.tokenId)
      .concat((await shownEnemies()).filter((e) => !e.dead).map((e) => e.id));
    const combatId = await foundry(F.combatStart, { sceneId: syncSceneId, tokenIds });
    turn = { combatId, turnId: 0 };
    console.log("Turn-based mode started (" + reason + ").");
    await beginTurn().catch(abortTurnMode);
  });
}

async function stopTurnMode() {
  return withTurnLock(async () => {
    if (!turn) return;
    const { combatId } = turn;
    turn = null;
    await foundry(F.combatEnd, { combatId }).catch((e) => console.warn("Could not end the combat: " + e.message));
    console.log("Turn-based mode ended.");
    broadcastTurn();
  });
}

// Move on to the next turn. With `userId`, only if it is still that player's
// turn (checked inside the lock), so a late "end turn" can't skip the next one.
async function nextTurn(userId, enemyId) {
  return withTurnLock(async () => {
    if (!turn) throw new Error("Turn-based mode is off.");
    if (userId != null && !(turn.player && turn.player.userId === userId)) return;
    if (enemyId != null && !(turn.enemy && turn.enemy.id === enemyId)) return;
    // Nobody may act while the turn changes. The player whose turn ends still
    // gets their last movement (already on its way) stored for a moment.
    if (turn.player) moveGrace = { userId: turn.player.userId, until: Date.now() + 1500 };
    turn.player = null;
    turn.current = null;
    turn.enemy = null;
    await foundry(F.combatNext, { combatId: turn.combatId }).catch(abortTurnMode);
    await beginTurn().catch(abortTurnMode);
  });
}

// Is it this player's turn (or is turn-based mode off)?
function mayAct(userId) {
  if (!turn) return true;
  // The GM playing a token acts on that token's turn: an enemy's, or its player's.
  const p = possessed.get(userId);
  if (p) return p.enemy ? !!(turn.enemy && turn.enemy.id === p.tokenId) : !!(turn.player && turn.player.userId === p.ownerId);
  return !!(turn.player && turn.player.userId === userId);
}

// Movement also counts briefly after a player's turn ended (see nextTurn).
let moveGrace = null;
function mayMove(userId) {
  const uid = possessed.get(userId)?.ownerId || userId;
  return mayAct(userId) || !!(moveGrace && moveGrace.userId === uid && Date.now() < moveGrace.until);
}

// ---------- Triggers ----------
// The shown scene's trigger zones (painted squares) and checkpoints. The bot
// watches every player's steps and the enemies the DM moves; when someone walks
// into (or out of) a zone, that trigger's script runs here. See triggers.js.

let logic = { triggers: [], checkpoints: new Map() }; // runtime form of the shown scene's logic
const zoneState = new Map(); // entity key -> Set of trigger ids it stands in
const firedOnce = new Set(); // "triggerId" or "triggerId|entityKey" for ONCE / ONCE EACH
const teleportedAt = new Map(); // user id -> time of the last jump (late steps are ignored)
const playerKey = (userId) => "p:" + userId;
const enemyKey = (id) => "e:" + id;

let logicScene = null; // which scene the logic belongs to

function setLogic(clean) {
  const triggers = [];
  for (const t of clean.triggers || []) {
    let program;
    try {
      program = T.parseScript(t.script);
    } catch (e) {
      console.warn(`Trigger '${t.name}' is off: ${e.message}`);
      continue;
    }
    triggers.push({ id: t.id, name: t.name, cells: new Set(t.cells.map((c) => c[0] + "," + c[1])), program });
  }
  const checkpoints = new Map();
  for (const c of clean.checkpoints || []) checkpoints.set(c.name.toLowerCase(), { x: c.x, z: c.z, y: c.y || 0, name: c.name });
  logic = { triggers, checkpoints };
  stopMovers();
  // WHEN scene STARTS: run once the rest of the scene (doors, objects) is set up.
  const starts = triggers.filter((t) => t.program.on === "starts");
  if (starts.length) {
    const mine = logic;
    setTimeout(() => {
      if (logic !== mine) return;
      for (const t of starts) fireTrigger(t, "scene", { kind: "scene", name: "scene" }, 0, 0).catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`));
    }, 300);
  }
  const name = currentScene ? currentScene.name : null;
  if (name !== logicScene) {
    // A new scene: everyone's "inside" state starts over, silently.
    logicScene = name;
    zoneState.clear();
    firedOnce.clear();
  } else {
    // The DM re-saved the shown scene: sprung ONCE traps stay sprung.
    const ids = new Set(triggers.map((t) => t.id));
    for (const k of [...firedOnce]) if (!ids.has(k.split("|")[0])) firedOnce.delete(k);
  }
  if (triggers.length) console.log(`Triggers on: ${triggers.map((t) => t.name).join(", ")}`);
  send(useSpotsMessage("all"));
}

// Squares where a player can press E (WHEN ... USES triggers), with the hint text.
// Names are listed once; each spot is [x, z, index into names]. At most 2000
// spots (about 30 KB), so the message stays well under the clients' 64 KB limit.
function useSpotsMessage(to) {
  const names = [];
  const spots = [];
  for (const t of logic.triggers) {
    if (t.program.on !== "uses") continue;
    names.push(t.name);
    for (const c of t.cells) {
      if (spots.length >= 2000) break;
      const [x, z] = c.split(",").map(Number);
      spots.push([x, z, names.length - 1]);
    }
  }
  return { to, type: "use-spots", names, spots };
}

async function loadShownLogic() {
  if (!currentScene) return;
  try {
    setLogic(T.cleanLogic(await foundry(F.loadLogic, { fileName: currentScene.name })).logic);
  } catch (e) {
    console.warn("Could not load the shown scene's triggers: " + e.message);
  }
  try {
    setShownDoors(cleanScene(await foundry(F.loadScene, { fileName: currentScene.name })));
  } catch (e) {
    console.warn("Could not load the shown scene's doors: " + e.message);
  }
  await loadLoot();
}

// Someone stands at (x, z). `who` = { kind: "player"|"enemy", userId|id, name }, or
// null to update silently (joining, being placed, jumping): no trigger fires.
function zoneUpdate(key, x, z, who) {
  if (!Number.isFinite(x) || !Number.isFinite(z)) return;
  const cell = Math.round(x) + "," + Math.round(z);
  const now = new Set(logic.triggers.filter((t) => t.cells.has(cell)).map((t) => t.id));
  const before = zoneState.get(key);
  zoneState.set(key, now);
  if (!who || !before) return;
  for (const t of logic.triggers) {
    const entered = now.has(t.id) && !before.has(t.id);
    const left = !now.has(t.id) && before.has(t.id);
    const fire = t.program.on === "enters" ? entered : t.program.on === "leaves" ? left : false; // USES fires on E only
    if (!fire) continue;
    fireTrigger(t, key, who, x, z).catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`));
  }
}

async function fireTrigger(t, key, who, x, z) {
  const p = t.program;
  if ((p.who.kind === "scene") !== (who.kind === "scene")) return;
  if (p.who.kind === "player" && who.kind !== "player") return;
  if (p.who.kind === "enemy" && who.kind !== "enemy") return;
  if (who.kind === "enemy" && who.name == null) {
    const e = (await shownEnemies()).find((en) => en.id === who.id);
    if (!e || e.dead) return; // the dead don't spring traps
    who.name = e.name;
  }
  if (p.who.name && p.who.name.toLowerCase() !== String(who.name || "").toLowerCase()) return;
  if (p.once) {
    if (firedOnce.has(t.id)) return;
    firedOnce.add(t.id);
  }
  if (p.onceEach) {
    if (firedOnce.has(t.id + "|" + key)) return;
    firedOnce.add(t.id + "|" + key);
  }
  console.log(`Trigger '${t.name}' fired by ${who.name}.`);
  const at = who.kind === "player" ? sessions.get(who.userId)?.at : null;
  const ctx = { trigger: t, key, who, x, z, y: at && Number.isFinite(at.y) ? at.y : 0, test: null, stopped: false, logic };
  await runBlock(p.body, ctx);
}

async function runBlock(list, ctx) {
  for (const st of list) {
    if (ctx.stopped || ctx.logic !== logic) return; // STOP, or the DM showed another scene
    try {
      if (st.op === "if") {
        await runBlock(checkCondition(st.cond, ctx) ? st.then : st.else || [], ctx);
      } else {
        await runAction(st, ctx);
      }
    } catch (e) {
      // One failed step (say, a player who left) doesn't stop the rest.
      console.warn(`Trigger '${ctx.trigger.name}' line ${st.line}: ${e.message}`);
    }
  }
}

function checkCondition(c, ctx) {
  let r;
  switch (c.kind) {
    case "passed": r = ctx.test === true; break;
    case "failed": r = ctx.test === false; break;
    case "turn-based": r = !!turn; break;
    case "player": r = ctx.who.kind === "player"; break;
    case "enemy": r = ctx.who.kind === "enemy"; break;
    case "chance": r = Math.random() * 100 < c.percent; break;
    case "named": r = String(ctx.who.name || "").toLowerCase() === c.name.toLowerCase(); break;
    case "open": r = doorsNamed(c.door).some(({ key }) => doorOpen.has(key)); break;
    case "locked": r = doorsNamed(c.door).some(({ d }) => d.lock); break;
    default: r = false;
  }
  return c.not ? !r : r;
}

// Where the one who set it off stands now (they may have been moved since).
function whereNow(ctx) {
  if (ctx.who.kind === "player") {
    const p = pendingMoves.get(ctx.who.userId);
    if (p) return { x: p.x, z: p.z };
  }
  return { x: ctx.x, z: ctx.z };
}

const chat = (text) =>
  foundry(({ text }) => ChatMessage.create({ content: `<p>${text}</p>` }), { text }).catch(() => {});
const escapeHtml = (t) => String(t).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

async function runAction(a, ctx) {
  const who = ctx.who;
  const label = escapeHtml(ctx.trigger.name);
  switch (a.op) {
    case "turns-start":
      if (!turn) await startTurnMode("trigger " + ctx.trigger.name).catch((e) => {
        if (!turn) throw e; // "already on" from a race is fine
      });
      break;
    case "turns-end":
      await stopTurnMode();
      break;
    case "sound": {
      const at = whereNow(ctx);
      send({ to: "all", type: "trigger-sound", sound: a.sound, x: at.x, z: at.z });
      break;
    }
    case "effect": {
      const at = a.at || whereNow(ctx);
      send({ to: "all", type: "trigger-effect", kind: a.kind, x: at.x, z: at.z, seconds: a.seconds });
      break;
    }
    case "shoot": {
      const at = whereNow(ctx);
      send({ to: "all", type: "trigger-shoot", kind: a.kind, fromX: a.from.x, fromZ: a.from.z, x: at.x, z: at.z });
      break;
    }
    case "test": {
      if (who.kind !== "player") {
        ctx.test = null; // enemies have no abilities: neither IF passed nor IF failed
        break;
      }
      const s = sessions.get(who.userId);
      if (!s) throw new Error("that player left.");
      const r = await foundry(F.triggerTest, { actorId: s.actorId, ability: a.ability, dr: a.dr, label });
      ctx.test = r.passed;
      send({ to: who.userId, type: "roll", ability: a.ability, total: r.total, formula: `${r.formula} vs DR ${r.dr}: ${r.passed ? "passed" : "failed"}` });
      break;
    }
    case "damage":
    case "heal": {
      const sign = a.op === "damage" ? -1 : 1;
      let r;
      if (who.kind === "player") {
        const s = sessions.get(who.userId);
        if (!s) throw new Error("that player left.");
        r = await foundry(F.triggerHp, { actorId: s.actorId, dice: a.dice, sign, label });
        const sheet = await foundry(F.sheetData, { actorId: s.actorId }).catch(() => null);
        if (sheet) send({ to: who.userId, type: "sheet", sheet });
      } else {
        r = await foundry(F.triggerHp, { sceneId: syncSceneId, tokenId: who.id, dice: a.dice, sign, label });
      }
      const at = whereNow(ctx);
      send({ to: "all", type: "trigger-hp", userId: who.userId || "", id: who.id || "", x: at.x, z: at.z, amount: sign * r.amount, hp: r.hp, maxHp: r.maxHp });
      await broadcastPositions();
      break;
    }
    case "teleport": {
      const c = ctx.logic.checkpoints.get(a.checkpoint.toLowerCase());
      if (!c) throw new Error(`no checkpoint named "${a.checkpoint}".`);
      if (who.kind === "player") {
        const s = sessions.get(who.userId);
        if (!s) throw new Error("that player left.");
        pendingMoves.delete(who.userId);
        teleportedAt.set(who.userId, Date.now());
        s.at = { x: c.x, z: c.z, y: c.y || 0 };
        reachCheckpoint(s, c);
        zoneUpdate(ctx.key, c.x, c.z, null);
        await foundry(F.moveToken, { scene: shownName(), sceneId: s.sceneId, tokenId: s.tokenId, x: c.x, z: c.z, y: c.y || 0 });
        send({ to: "all", type: "teleport", userId: who.userId, x: c.x, z: c.z, y: c.y || 0 });
      } else {
        const e = (await shownEnemies()).find((en) => en.id === who.id);
        if (!e) throw new Error("that enemy is gone.");
        zoneUpdate(ctx.key, c.x, c.z, null);
        await foundry(F.enemyMove, { sceneId: syncSceneId, id: who.id, x: c.x, z: c.z, rot: e.rot || 0 });
        await broadcastPositions();
      }
      ctx.x = c.x;
      ctx.z = c.z;
      break;
    }
    case "say":
      send({ to: "all", type: "trigger-say", text: a.text });
      await chat(`<b>${label}:</b> ${escapeHtml(a.text)}`);
      break;
    case "door-open":
    case "door-close":
    case "door-toggle":
    case "door-lock":
    case "door-unlock": {
      const found = doorsNamed(a.door);
      if (!found.length) throw new Error(`no door named "${a.door}" (name it with the Door tool).`);
      for (const { key, d } of found) {
        if (a.op === "door-lock" || a.op === "door-unlock") {
          d.lock = a.op === "door-lock";
          lockChanged.set(key, d.lock);
        } else {
          setDoor(key, a.op === "door-open" ? true : a.op === "door-close" ? false : !doorOpen.has(key));
        }
      }
      break;
    }
    case "spawn": {
      const type = T.resolveKind(a.kind, Object.keys(ENEMY_TYPES));
      if (!type) throw new Error(`no enemy type '${a.kind}'.`);
      if (!currentScene) throw new Error("no scene is shown.");
      const at = a.at || whereNow(ctx);
      const y = a.y != null ? a.y : ctx.y || 0;
      if (spawnedCount + a.count > MAX_SPAWNED) throw new Error(`scripts may spawn at most ${MAX_SPAWNED} enemies per shown scene.`);
      spawnedCount += a.count;
      const list = [];
      for (let i = 0; i < a.count; i++) {
        // The first on the spot, the rest in a ring around it.
        const ang = (i / Math.max(1, a.count - 1)) * Math.PI * 2;
        const r = i === 0 ? 0 : 1 + Math.floor((i - 1) / 8) * 0.8;
        list.push({ type, x: Math.round((at.x + Math.cos(ang) * r) * 100) / 100, z: Math.round((at.z + Math.sin(ang) * r) * 100) / 100,
          rot: 0, y, scene: currentScene.name });
      }
      await placeEnemies(list);
      break;
    }
    case "place": {
      if (!PROP_KINDS.includes(a.kind)) throw new Error(`no object '${a.kind}'.`);
      if (worldProps.length >= MAX_WORLD_PROPS) throw new Error("too many placed objects in this scene.");
      const at = a.at || whereNow(ctx);
      const y = a.y != null ? a.y : ctx.y || 0;
      const o = [a.kind, Math.round(at.x * 100) / 100, Math.round(at.z * 100) / 100, 0, a.size, -1, 0, -1, y];
      worldProps.push(o);
      send({ to: "all", type: "world-prop", prop: o });
      break;
    }
    case "give": {
      if (who.kind !== "player") throw new Error("only players get items.");
      const s = sessions.get(who.userId);
      if (!s) throw new Error("that player left.");
      const r = await foundry(F.giveItem, { actorId: s.actorId, name: a.name, count: a.count, label });
      send({ to: who.userId, type: "trigger-say", text: `You got ${a.count > 1 ? a.count + " x " : ""}${r.name}.` });
      const sheet = await foundry(F.sheetData, { actorId: s.actorId }).catch(() => null);
      if (sheet) send({ to: who.userId, type: "sheet", sheet });
      break;
    }
    case "wait":
      await new Promise((r) => setTimeout(r, a.seconds * 1000));
      break;
    case "move":
    case "patrol":
      await startMover(a);
      break;
    case "halt":
      movers.delete(a.name.toLowerCase());
      break;
    case "stop":
      ctx.stopped = true;
      break;
  }
}

// ---------- Scripted movement (MOVE, PATROL, HALT) ----------
// Named objects glide (clients animate "prop-move"); named enemies/NPCs walk
// (their Foundry token moves, clients replay "enemy-path"). One mover per name.
const movers = new Map();      // name (lower case) -> token object of the running loop
const propPos = new Map();     // object name (lower case) -> [x, z, facing] after scripted moves
let moverGen = 0;

function stopMovers() {
  moverGen++;
  movers.clear();
}

function propMoveList() {
  return [...propPos].map(([, v]) => v);
}

async function findMovable(name) {
  const low = name.toLowerCase();
  const p = shownProps.find((o) => typeof o[9] === "string" && o[9].toLowerCase() === low);
  if (p) {
    const at = propPos.get(low);
    return { kind: "prop", name: p[9], x: at ? at[1] : p[1], z: at ? at[2] : p[2], rot: at ? at[3] : p[3] };
  }
  const e = (await shownEnemies()).find((en) => !en.dead && String(en.name).toLowerCase() === low);
  if (e) return { kind: "enemy", id: e.id, name: e.name, x: e.x, z: e.z, rot: e.rot || 0 };
  return null;
}

async function startMover(a) {
  const target = await findMovable(a.name);
  if (!target) throw new Error(`nothing named "${a.name}" to move (name an object with the Object tool, or use an enemy's name).`);
  const key = a.name.toLowerCase();
  const me = {};
  movers.set(key, me);
  const gen = moverGen;
  const alive = () => movers.get(key) === me && gen === moverGen;
  const sleep = (sec) => new Promise((r) => setTimeout(r, Math.max(0, sec) * 1000));
  (async () => {
    let x = target.x, z = target.z, i = 0, dir = 1;
    const pts = a.points;
    while (alive()) {
      const [tx, tz] = pts[i];
      const dur = Math.max(0.1, Math.hypot(tx - x, tz - z) / a.speed);
      const rot = Math.round(Math.atan2(-(tx - x), -(tz - z)) * 100) / 100;
      if (target.kind === "prop") {
        propPos.set(key, [target.name, tx, tz, rot]);
        send({ to: "all", type: "prop-move", name: target.name, x: tx, z: tz, rot, dur: Math.round(dur * 100) / 100 });
      } else {
        await foundry(F.enemyMove, { sceneId: syncSceneId, id: target.id, x: tx, z: tz, rot });
        send({ to: "all", type: "enemy-path", id: target.id, points: [[tx, tz]] });
      }
      x = tx; z = tz;
      await sleep(dur);
      if (a.op === "move" || !alive()) break;
      if (a.wait) await sleep(a.wait);
      if (a.pingpong) {
        if (i + dir >= pts.length || i + dir < 0) dir = -dir;
        i += dir;
      } else i = (i + 1) % pts.length;
    }
    if (movers.get(key) === me) movers.delete(key);
  })().catch((e) => console.warn(`Moving "${a.name}" stopped: ${e.message}`));
}

// ---------- Import folder (for maps written by people or AI, see LLM.md) ----------
// rules-bot/import/*.json: a whole scene ({name, scene, logic}) is saved into the
// world as if the DM pressed Save; {name, generate: {...}} asks the DM's client to
// run the dungeon generator with those settings and save the result.
const importDir = path.join(__dirname, "import");
let pendingGenerate = [];

async function runImports() {
  try {
    fs.mkdirSync(importDir, { recursive: true });
  } catch {
    return;
  }
  const move = (f, sub, note) => {
    try {
      fs.mkdirSync(path.join(importDir, sub), { recursive: true });
      fs.renameSync(path.join(importDir, f), path.join(importDir, sub, f));
      if (note) fs.writeFileSync(path.join(importDir, sub, f + ".error.txt"), note);
    } catch (e) {
      console.warn("Could not move " + f + ": " + e.message);
    }
  };
  for (const f of fs.readdirSync(importDir).filter((n) => n.toLowerCase().endsWith(".json")).slice(0, 50)) {
    try {
      const raw = JSON.parse(fs.readFileSync(path.join(importDir, f), "utf8"));
      const fileName = sceneFileName(raw.name || f.replace(/\.json$/i, ""));
      if (raw.generate && typeof raw.generate === "object") {
        pendingGenerate.push({ name: fileName, settings: raw.generate });
        console.log("Import: " + fileName + " will be generated by the next DM client.");
      } else {
        const json = JSON.stringify(cleanScene(raw.scene && typeof raw.scene === "object" ? raw.scene : raw));
        if (json.length > MAX_SCENE_BYTES) throw new Error("too big");
        const { logic, errors } = T.cleanLogic(raw.logic, knownKinds());
        await foundry(F.saveScene, { fileName, json });
        await foundry(F.saveLogic, { fileName, logic });
        console.log("Import: saved scene " + fileName + (errors.length ? " (" + errors.join("; ") + ")" : ""));
      }
      move(f, "done");
    } catch (e) {
      console.warn("Import of " + f + " failed: " + e.message);
      move(f, "failed", e.message);
    }
  }
  if (pendingGenerate.length) {
    const dm = [...dms.keys()][0];
    if (dm) {
      send({ to: dm, type: "generate-request", list: pendingGenerate.slice(0, 20) });
      pendingGenerate = pendingGenerate.slice(20);
    }
  }
}

// A newly shown scene: every joined player starts at its spawn point.
async function sendAllToSpawn() {
  const [x, z, y] = shownSpawn;
  for (const [userId, s] of sessions) {
    pendingMoves.delete(userId);
    teleportedAt.set(userId, Date.now());
    s.at = { x, z, y };
    s.checkpointName = "";
    zoneState.delete(playerKey(userId));
    await foundry(F.moveToken, { scene: shownName(), sceneId: s.sceneId, tokenId: s.tokenId, x, z, y }).catch(() => {});
    send({ to: "all", type: "teleport", userId, x, z, y });
  }
}

// Disconnected characters are hidden until their player rejoins.
function onUserConnection(userId, connected) {
  if (connected) return;
  if (dms.delete(userId)) queues.delete(userId);
  possessed.delete(userId);
  // A GM playing this player's character goes back to the GM view.
  for (const [gm, p] of [...possessed]) {
    if (p.ownerId === userId) endPossession(gm, "That character's player left the game.");
  }
  const s = sessions.get(userId);
  if (!s) return;
  sessions.delete(userId);
  queues.delete(userId);
  zoneState.delete(playerKey(userId)); // rejoining where they stood doesn't fire anything
  teleportedAt.delete(userId);
  const last = pendingMoves.get(userId);
  pendingMoves.delete(userId);
  console.log(s.character.name + " disconnected.");
  if (turn && turn.player && turn.player.userId === userId) {
    nextTurn(userId).catch((e) => console.error("Could not move on to the next turn: " + e.message));
  }
  // Store where they last stood (not yet written), then hide the token.
  (last ? foundry(F.moveToken, { scene: shownName(), sceneId: s.sceneId, tokenId: s.tokenId, x: last.x, z: last.z, y: last.y }) : Promise.resolve())
    .catch(() => {})
    .then(() => foundry(F.hideToken, { sceneId: s.sceneId, tokenId: s.tokenId }))
    .catch(() => {});
}

// Once a second, tell every client where all the joined players' tokens and the
// shown scene's enemies are. Also called right after the DM changes enemies.
let broadcasting = false;
async function broadcastPositions() {
  if (broadcasting || !page || !syncSceneId) return;
  if (sessions.size === 0 && dms.size === 0) return;
  broadcasting = true;
  try {
    const list = [...sessions.entries()];
    const r = await foundry(F.getPositions, {
      sceneId: syncSceneId,
      tokens: list.map(([userId, s]) => ({ userId, tokenId: s.tokenId })),
      sceneTag: currentScene ? currentScene.name : "",
    });
    send({
      to: "all",
      type: "positions",
      players: r.players,
      enemies: r.enemies,
      scene: currentScene ? currentScene.name : "",
    });
  } catch (e) {
    console.error("Could not read token positions: " + e.message);
  } finally {
    broadcasting = false;
  }
}

// Write each moving player's latest position to their Foundry token.
async function flushMoves() {
  for (const [userId, pos] of [...pendingMoves.entries()]) {
    pendingMoves.delete(userId);
    const s = actingSession(userId);
    if (!s) continue;
    try {
      if (s.enemy) await foundry(F.enemyMove, { sceneId: s.sceneId, id: s.tokenId, x: pos.x, z: pos.z, rot: Number(s.rot) || 0, y: pos.y });
      else await foundry(F.moveToken, { scene: shownName(), sceneId: s.sceneId, tokenId: s.tokenId, x: pos.x, z: pos.z, y: pos.y });
    } catch (e) {
      send({ to: userId, type: "error", message: e.message });
    }
  }
}

let ticking = false;
setInterval(async () => {
  if (ticking) return;
  ticking = true;
  try {
    await flushMoves();
    await broadcastPositions();
  } finally {
    ticking = false;
  }
}, 1000);

let worldName = "";

(async () => {
  // The whole start is tried up to 3 times: a slow or busy Foundry (page load
  // or join form timing out) usually works on the next try.
  for (let attempt = 1; ; attempt++) {
    try {
      await startFoundry();
      break;
    } catch (e) {
      if (attempt >= 3 || /no user named|already logged into|must be a Gamemaster|not enabled in this world|Could not log in/.test(e.message)) {
        console.error("Rules bot could not start: " + e.message);
        process.exit(1);
      }
      console.warn(`Start failed (try ${attempt} of 3): ${e.message} Trying again ...`);
      if (page) await page.context().close().catch(() => {});
      page = null;
      await new Promise((r) => setTimeout(r, 4000));
    }
  }
  try {
    syncSceneId = await foundry(F.syncScene, { sceneName: config.syncSceneName });
    // A remembered scene from another world would only give players a 404.
    if (currentScene && currentScene.worldId !== (await foundry(() => game.world.id))) {
      currentScene = null;
    }
    await loadShownLogic();
    // The asset library's lists, for players without the library (library.js).
    if (library.available()) {
      await library.syncIndexes().catch((e) => console.error("Could not share the asset library list: " + e.message));
    } else {
      console.warn("No asset library next to the rules bot: players will see placeholders for library objects.");
    }
    // Only now can players join (the game waits for this line before the GM logs in).
    console.log("Logged into world '" + worldName + "' as " + config.botUser + ". Waiting for players.");
  } catch (e) {
    console.error("Rules bot could not start: " + e.message);
    process.exit(1);
  }
})();
