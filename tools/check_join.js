// Checks that a player's game always learns the look of its screen (the skin) before it starts,
// also when the player was waiting while the rules bot started. Needs no Foundry:
//   node tools/check_join.js [another bot.js]
// Runs the bot's own restorePlayers (with greet and settle) with stand-ins for the rest.
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..");
const Systems = require("../rules-bot/systems.js");
const source = fs.readFileSync(process.argv[2] || path.join(root, "rules-bot/bot.js"), "utf8").replace(/\r\n/g, "\n");
let bad = 0;
const check = (ok, text) => { console.log((ok ? "ok       " : "PROBLEM  ") + text); if (!ok) bad++; };

// A top-level function of the bot, as text ("" = there is none).
const cut = (name) => (source.match(new RegExp(`^(async )?function ${name}\\(.*?^}$`, "ms")) || [""])[0];

// Every game system: its skin is there, with everything the skin names.
const systems = fs.readdirSync(path.join(root, "rules-bot/systems"), { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name);
for (const id of systems) {
  const name = Systems.read(id).data.hud?.skin;
  if (!name) continue;
  const dir = path.join(root, "client/skins", name);
  if (!fs.existsSync(path.join(dir, "skin.json"))) { check(false, `${id}: the skin "${name}" is missing`); continue; }
  const files = fs.readFileSync(path.join(dir, "skin.json"), "utf8").match(/"[^"]+\.(png|otf|ttf)"/g) || [];
  const gone = files.map((f) => f.slice(1, -1)).filter((f) => !fs.existsSync(path.join(dir, f)));
  check(!gone.length, `${id}: the skin "${name}" is complete${gone.length ? ", missing: " + gone.join(", ") : ""}`);
}

(async () => {
  const sent = [];
  const sessions = new Map();
  const world = {
    BOOT: "b", sessions, joining: new Set(), syncSceneId: "s", initiative: "party", hideRolls: false, hushed: false, partySent: new Map(),
    gameSystem: { id: "test", title: "Test", can: ["attack"], data: { hud: { skin: "test" } }, importer: null }, abilities: [{ id: "a", name: "A" }], useKinds: () => ["use"],
    isRecord: (v) => !!v && typeof v === "object", F: {},
    send: (m) => sent.push(m),
    foundry: async () => [{ userId: "here", active: true, actors: [] }, { userId: "new", active: true, actors: [] }, { userId: "gone", active: false, actors: [] }],
    ownCharacter: async (id) => ({ actorId: id === "new" ? "" : "a" + id, blank: "" }),
    joinPlayer: async (id, type) => { sessions.set(id, { actorId: "a" + id, away: false }); sent.push({ to: id, type }); },
    learnSystem: async () => {}, page: null, bringIn: async () => {}, refreshParties: async () => {}, playCharacter: async () => {}, sendEyes: async () => {}, torchesOut: async () => {},
    partyOf: () => [], isHere: (id) => !!sessions.get(id) && !sessions.get(id).away,
    mixMessage: (to) => ({ to, type: "mix" }), levelsMessage: (to) => ({ to, type: "levels" }), clock: { ready: true, message: (to) => ({ to, type: "clock" }) }, sendRollLog: (to) => sent.push({ to, type: "roll-log" }), console,
  };
  const code = ["systemMessage", "greet", "settle", "restorePlayers"].map(cut).join("\n");
  await new Function(...Object.keys(world), code + "\nreturn restorePlayers();")(...Object.values(world));
  const got = sent.filter((m) => m.to === "here");
  const at = (type) => got.findIndex((m) => m.type === type);
  check(at("joined") >= 0, "a player who waited for the bot to start gets in");
  check(at("system") >= 0 && at("system") < at("joined") && got[at("system")].hud?.skin === "test", "... and gets the look of the screen and the rules before that");
  check(["levels", "mix", "clock", "hush", "roll-log"].every((t) => at(t) > at("joined")), "... and the volumes, the music, the time and the dice log after it");
  check(!sessions.has("new"), "a player without a character isn't put into the scene when the bot starts");
  const join = source.slice(source.indexOf('case "join": {'), source.indexOf('case "move": {'));
  check(join.indexOf("greet(from)") >= 0 && join.indexOf("greet(from)") < join.indexOf('"joined"'), "a player who joins later gets the look first too");
  console.log(bad ? `JOIN CHECK: ${bad} problem(s)` : "JOIN CHECK: all right");
  process.exit(bad ? 1 : 0);
})();
