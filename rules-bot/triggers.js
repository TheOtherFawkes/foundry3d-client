// Trigger scripts: the DM paints a zone on the scene and writes a short script
// for it (by hand, or with the builder menus in the DM client). This file only
// reads and checks scripts; bot.js runs them.
//
// One statement per line, keywords in any case, # starts a comment:
//
//   WHEN player ENTERS          who: player | enemy | anyone | "Name"; ENTERS, LEAVES or USES
//                               (USES: a player presses E inside the zone, e.g. at a lever;
//                               the trigger's name is shown as the hint "E: Name")
//   WHEN player WITHIN 3 OF "Goblin"     someone comes that near to a creature, character, named object or
//                               checkpoint, wherever it is now; BEYOND 10 OF: gets farther than that from it.
//                               Straight lines from middle to middle, in squares. Needs no painted zone.
//   WHEN time 18:30             the world clock comes to that time of day (hours:minutes; also when the GM
//                               moves it forward past it), in the scenes players are in. Needs no painted zone.
//   ONCE                        optional: fire only the first time (ONCE EACH: once per character)
//   TEST agility DR 12          a forced ability test (the game system's abilities) for the player who triggered it
//   IF failed                   conditions: passed, failed, turn-based, player, enemy,
//     DAMAGE 1d6                            chance 30, named "Name"; IF NOT ... too
//     SAY "Spikes!"
//   ELSE
//     SAY "You leap clear."
//   END
//
// Actions: TURNS START [WITH ALL | WITH "Creature" "Creature" ...] | TURNS END | SOUND name-or-file [VOLUME 0-100] | EFFECT kind [AT x z] [FOR seconds]
//          SHOOT arrow|bullet|stone FROM x z | TEST ability [DR n] | DAMAGE dice | HEAL dice
//          TELEPORT "checkpoint" | SAY "text" | WAIT seconds | STOP
//          ACT ["Name"] move [FOR seconds] [KEEP]          an animation every body can do: ACT talk, ACT "Goblin" sleep KEEP
//          ACT ["Name"] STOP                               no name = whoever set it off; KEEP = until ACT STOP
// World changes (doors by the name the DM gave them with the Door tool):
//          OPEN "Door" | CLOSE "Door" | TOGGLE "Door" | LOCK "Door" | UNLOCK "Door"
//          SHOW "Sticker" | HIDE "Sticker"                 every sticker with that name (until the scene is shown again)
//          SPAWN enemy-type [COUNT n] [AT x z] [LEVEL y] [FOR player]   FOR player: they belong to whoever set it off, and follow; e.g. SPAWN warrior COUNT 3 AT 4 6
//          PLACE object-kind [AT x z] [LEVEL y] [SIZE s]   an object appears (until the scene is shown again)
//          GIVE "Item name" [COUNT n]                      to the player who set it off
// Weather, for everyone in the scene (until it is shown again); what isn't given stays as the scene has it:
//          WEATHER RAIN|SNOW|CLEAR [STRENGTH percent] [WIND m/s] [DIRECTION degrees] [FADE seconds]
//          WEATHER SCENE [FADE seconds]                    the scene's own weather again
// Music and ambience, for everyone (music.js parseMusic has the details):
//          MUSIC "Name" [FROM "Playlist"] [VOLUME n] [FADE s] | MUSIC STOP [FADE s]
//          AMBIENCE "Name" [FROM "Playlist"] [VOLUME n] [FADE s] | AMBIENCE STOP ["Name"] [FADE s]
//          MIX SCENE [FADE s] | MIX STOP [FADE s]          the scene's own mix | silence
// More conditions: IF open "Door", IF locked "Door", IF weather rain|snow|clear,
//          IF time 18:00 TO 6:00                           the world clock is between them, and
//          IF inside / IF outside                          whoever set it off is under a roof, or not
//          IF [player|enemy|anyone|"Name"] WITHIN 5 OF "Goblin" / IF ... BEYOND 5 OF "Goblin"
//                                          nobody given = whoever set it off; BEYOND = farther from all of that name
// Scripted movement (objects the DM named with the Object tool, or enemies/NPCs by name). "Goblin" is whoever
// is called exactly that, else every one with a number; "Goblin 2" only that one. THAT (without quotes)
// instead of a name = the one whose distance set it off (else whoever set it off); in ACT and WITHIN ... OF too:
//          MOVE "Name" TO x z [SPEED s] [STRAIGHT]      walk there once (s squares a second, default 1.5)
//          PATROL "Name" x z, x z[, x z ...] [SPEED s] [PINGPONG] [WAIT seconds] [STRAIGHT]
//                                                       walk the points over and over (PINGPONG: back and forth)
//          Creatures find their way round walls and through doors that aren't locked;
//          with STRAIGHT they go straight on through everything (ghosts), as objects do.
//          WANDER "Name" [WITHIN n] [OF x z] [SPEED s] [WAIT seconds] [STRAIGHT]
//                                                       creatures: to random places within n squares of that point
//                                                       (default 5 around where it is), with pauses of about that long
//          FLEE "Name" [FROM players|anyone|"Name"] [WITHIN n] [SPEED s] [SEEN]
//                                                       creatures: run from whoever comes that near (default players,
//                                                       5, 3.5 squares a second; SEEN: not through walls), then go on
//          FLEE "Name" STOP                             no longer
//          FOLLOW "Name" [player|"Whom"]                creatures: go along with whoever set it off, or with that one
//          HALT "Name"                                  stop it where it is; it does nothing more by itself
// Groups the GM made (Selection > Groups). Wherever player, enemy, anyone or a "Name" stands:
//          player|enemy|anyone IN "Rats"                only those of them in that group;  ... NOT IN "Rats" = all of
//                                                       them but those;  GROUP "Rats" = anyone IN "Rats"
//          IN "Rats" OR "Bats"                          several groups: in any of them (NOT IN: in none of them)
//          WHEN anyone NOT IN "Rats" WITHIN 3 OF GROUP "Rats"
//          FLEE GROUP "Rats" FROM anyone NOT IN "Rats" WITHIN 5 | HALT GROUP "Rats" | ACT GROUP "Rats" eat
//          IF [NOT] IN "Rats"                           whoever set it off;  IF enemy IN "Rats" WITHIN 5 OF "Goblin"
//          TURNS START WITH GROUP "Rats" "Goblin" | SPAWN rat COUNT 3 IN "Rats"
// WHEN scene STARTS runs when the DM shows the scene (needs no painted zone):
// the place to start patrols.

const Files = require("./files.js");
const { cleanJoins } = require("./joins.js");
const Ground = require("./ground.js");
const { parseMusic, MUSIC_WORDS } = require("./music.js");

let ABILITIES = []; // the ids of the game system's abilities, and the DR of a TEST that names none
let TEST_DR = 12;
const setRules = ({ abilities, dr }) => { ABILITIES = abilities; TEST_DR = dr; };
const SCENE_EFFECTS = ["fire", "smoke", "waterfall", "sparkles"];
const BURSTS = ["blood", "dust"];
const WEATHERS = ["rain", "snow", "clear"];
const PROJECTILES = ["arrow", "bullet", "stone"];
const BUILTIN_SOUNDS = ["bell", "chime", "thud", "alarm", "whoosh", "click"];
// The moves of client/whole_moves.gd MOVES, and which of them can go on and on; keep in step.
const ACTS = ["attack", "bite", "shoot", "throw", "cast", "hit", "block", "use", "talk", "nod", "shake", "wave", "bow", "look", "jump", "cheer", "dance",
  "tremble", "eat", "sit", "sleep"];
const ACT_LOOPS = ["talk", "cheer", "dance", "tremble", "eat", "sit", "sleep"];

// Splits a line into words, keeping "quoted text" as one word.
function words(line) {
  const out = [];
  const re = /"([^"]*)"|(\S+)/g;
  let m;
  while ((m = re.exec(line))) out.push(m[1] !== undefined ? { text: m[1], quoted: true } : { text: m[2], quoted: false });
  return out;
}

function num(text, min, max, what) {
  const n = Number(text);
  if (text === undefined || !Number.isFinite(n)) throw new Error(`${what} must be a number.`);
  if (n < min || n > max) throw new Error(`${what} must be between ${min} and ${max}.`);
  return n;
}

function dice(text) {
  const t = String(text || "").replace(/\s+/g, "");
  if (!/^(\d{0,3}d\d+|\d+)([+-](\d{0,3}d\d+|\d+))*$/i.test(t)) {
    throw new Error("Give dice like 1d6, 2d4+1 or 3.");
  }
  return t.toLowerCase();
}

function soundName(text) {
  const t = String(text || "").trim();
  if (BUILTIN_SOUNDS.includes(t.toLowerCase())) return t.toLowerCase();
  // A sound file in Foundry's data folder, e.g. worlds/myworld/sounds/door.ogg
  if (Files.isSound(t)) return t;
  throw new Error(`Unknown sound '${t}'. Built in: ${BUILTIN_SOUNDS.join(", ")}; or a .ogg/.mp3/.wav path in Foundry's data folder.`);
}

const NEAR = ["within", "beyond"];

// The one a line is about: a "Name", or THAT.
const isThat = (x) => !!x && !x.quoted && x.text.toLowerCase() === "that";
const target = (x) => (isThat(x) ? { that: true, name: "that" } : { name: x.text });

const word = (w, i) => (w[i] && !w[i].quoted ? w[i].text.toLowerCase() : "");
// Group names from word i on: "Rats" OR "Bats". Returns { groups, next }.
function groupNames(w, i, between = ["or", ","]) {
  const groups = [];
  while (w[i]?.quoted) {
    groups.push(w[i++].text);
    if (!between.includes(word(w, i)) || !w[i + 1]?.quoted) break;
    i++;
  }
  if (!groups.length) throw new Error('Write the group\'s name in quotes, such as IN "Rats".');
  return { groups, next: i };
}
// GROUP "Rats", or player|enemy|anyone [NOT] IN "Rats", from word i on: { sel: { kind, groups, not, name }, next }.
// null = no groups there. (name = how it reads, for messages.)
function subject(w, i) {
  let kind = "anyone", not = false, k = i;
  if (word(w, i) === "group") k = i + 1;
  else {
    if (["player", "players", "enemy", "anyone"].includes(word(w, k))) kind = word(w, k++).replace(/s$/, "");
    if (word(w, k) === "not") { not = true; k++; }
    if (word(w, k) !== "in") return null;
    k++;
  }
  const { groups, next } = groupNames(w, k);
  return { sel: { kind, groups, not, name: w.slice(i, next).map((x) => (x.quoted ? `"${x.text}"` : x.text)).join(" ") }, next };
}
// Whom an action is about, after its first word: a "Name", THAT or groups. The rest of the line then starts
// at word 2, as it does behind a name. null = nobody is named.
function actors(w) {
  const s = subject(w, 1);
  if (s) return { who: s.sel, w: [w[0], w[1], ...w.slice(s.next)] };
  return w[1] && (w[1].quoted || isThat(w[1])) ? { who: target(w[1]), w } : null;
}

// WITHIN 3 OF "Name", from word i on.
function distance(w, i, that) {
  const what = w[i].text.toUpperCase();
  const how = `Write ${what} 3 OF "Name".`;
  const d = num(w[i + 1]?.text, 0, 1e9, "The distance");
  const of = w[i + 3];
  const s = word(w, i + 2) === "of" ? subject(w, i + 3) : null;
  if (s && s.next === w.length) return { d, of: s.sel };
  if ((w[i + 2]?.text || "").toLowerCase() !== "of" || !of || w.length > i + 4 || !(of.quoted || (that && isThat(of)))) throw new Error(how);
  return { d, of: target(of) };
}

// "18:30" -> [18, 30]. (A world can have longer days than ours.)
function dayTime(w) {
  const m = /^(\d{1,3}):(\d{1,3})$/.exec(w?.text || "");
  if (!m) throw new Error("Write the time as hours:minutes, such as 18:30.");
  return [Number(m[1]), Number(m[2])];
}

function parseCondition(w) {
  let i = 0;
  let not = false;
  if (w[i] && !w[i].quoted && w[i].text.toLowerCase() === "not") {
    not = true;
    i++;
  }
  const k = (w[i]?.text || "").toLowerCase();
  const isNear = (n) => !!w[n] && !w[n].quoted && NEAR.includes(w[n].text.toLowerCase());
  let cond;
  const s = subject(w, i);
  if (s && isNear(s.next)) {
    cond = { kind: "near", who: s.sel, beyond: word(w, s.next) === "beyond", ...distance(w, s.next, true) };
  } else if (s) {
    if (s.next < w.length) throw new Error('Write IF IN "Group", or IF anyone IN "Group" WITHIN 3 OF "Name".');
    cond = { kind: "in", who: s.sel };
  } else if (isNear(i) || isNear(i + 1)) {
    const who = isNear(i) ? null : w[i].quoted ? { name: w[i].text } : ["player", "enemy", "anyone"].includes(k) ? { kind: k } : undefined;
    if (who === undefined) throw new Error('Write IF WITHIN 3 OF "Name", or with player, enemy, anyone or a "Name" in front of WITHIN.');
    const n = isNear(i) ? i : i + 1;
    cond = { kind: "near", who, beyond: w[n].text.toLowerCase() === "beyond", ...distance(w, n, true) };
  } else if (["passed", "failed", "turn-based", "player", "enemy", "inside", "outside"].includes(k)) cond = { kind: k };
  else if (k === "time") {
    if ((w[i + 2]?.text || "").toLowerCase() !== "to" || w.length > i + 4) throw new Error("Write IF time 18:00 TO 6:00.");
    cond = { kind: k, from: dayTime(w[i + 1]), to: dayTime(w[i + 3]) };
  } else if (k === "weather") {
    const weather = (w[i + 1]?.text || "").toLowerCase();
    if (!WEATHERS.includes(weather)) throw new Error("Write IF weather rain, IF weather snow or IF weather clear.");
    cond = { kind: k, weather };
  } else if (k === "chance") cond = { kind: "chance", percent: num(w[i + 1]?.text, 0, 100, "The chance") };
  else if (k === "open" || k === "locked") {
    if (!w[i + 1]) throw new Error(`Write IF ${k} "Door name".`);
    cond = { kind: k, door: w[i + 1].text };
  } else if (k === "named") {
    if (!w[i + 1]) throw new Error('Write IF named "Name".');
    cond = { kind: "named", name: w[i + 1].text };
  } else throw new Error("Unknown condition '" + (w[i]?.text || "") + "'. Use passed, failed, turn-based, player, enemy, inside, outside, in \"Group\", weather rain, time 18:00 to 6:00, chance N, named \"Name\", within 3 of \"Name\", open \"Door\" or locked \"Door\".");
  return { ...cond, not };
}

// ACT ["Name"] move|STOP [FOR seconds] [KEEP]; macros.js has it too, for the player's own character.
function parseAct(line) {
  const s = subject(line, 1);
  const w = s ? [line[0], line[1], ...line.slice(s.next)] : line;
  const low = (i) => (w[i]?.text || "").toLowerCase();
  const isMove = (i) => low(i) === "stop" || ACTS.includes(low(i));
  const named = !!s || !(isMove(1) && !isMove(2));
  let i = named ? 2 : 1;
  if (!isMove(i)) throw new Error(`Write ACT "Name" and one of: ${ACTS.join(", ")}, stop.`);
  const out = { op: "act", act: low(i) === "stop" ? "" : low(i), seconds: 0, keep: false };
  if (named) Object.assign(out, s ? s.sel : target(w[1]));
  for (i++; i < w.length; i++) {
    if (low(i) === "for") out.seconds = num(w[++i]?.text, 0.1, Infinity, "FOR");
    else if (low(i) === "keep") out.keep = true;
    else throw new Error(`After ACT ${out.act || "STOP"} comes FOR seconds or KEEP, not "${w[i].text}".`);
  }
  if ((out.keep || out.seconds) && !ACT_LOOPS.includes(out.act)) throw new Error(`FOR and KEEP work with ${ACT_LOOPS.join(", ")}: the others are done once.`);
  return out;
}

function parseAction(op, line) {
  const whom = ["move", "patrol", "wander", "follow", "flee", "halt"].includes(op) ? actors(line) : null;
  const w = whom ? whom.w : line;
  const a = (i) => w[i]?.text;
  const low = (i) => (w[i]?.text || "").toLowerCase();
  if (MUSIC_WORDS.includes(op)) return parseMusic(w);
  switch (op) {
    case "turns": {
      if (low(1) === "start") {
        if (w.length === 2) return { op: "turns-start" };
        if (low(2) !== "with" || w.length < 4) throw new Error('Write TURNS START, TURNS START WITH ALL or TURNS START WITH "Creature name".');
        const names = [], groups = [];
        for (let i = 3; i < w.length; ) {
          const s = subject(w, i);
          if (s) groups.push(s.sel);
          else names.push(w[i].text.replace(/,$/, "").toLowerCase());
          i = s ? s.next : i + 1;
        }
        if (groups.length) return { op: "turns-start", with: names.filter(Boolean), also: groups };
        return { op: "turns-start", with: names.length === 1 && names[0] === "all" ? "all" : names };
      }
      if (low(1) === "end") return { op: "turns-end" };
      throw new Error("Write TURNS START or TURNS END.");
    }
    case "sound":
      if (!w[1]) throw new Error("Write SOUND and a sound name.");
      if (w.length > 3 && low(w.length - 2) === "volume") {
        const n = Number(a(w.length - 1));
        if (!Number.isFinite(n) || n < 0 || n > 100) throw new Error("Write SOUND name VOLUME 0-100.");
        return { op: "sound", sound: soundName(w.slice(1, -2).map((x) => x.text).join(" ")), v: Math.pow(n / 100, 1.5) }; // the curve of Foundry's own sliders
      }
      return { op: "sound", sound: soundName(w.slice(1).map((x) => x.text).join(" ")) };
    case "effect": {
      const kind = low(1);
      if (!SCENE_EFFECTS.includes(kind) && !BURSTS.includes(kind)) {
        throw new Error(`Unknown effect '${a(1) || ""}'. Use ${SCENE_EFFECTS.concat(BURSTS).join(", ")}.`);
      }
      const out = { op: "effect", kind, at: null, seconds: 5 };
      for (let i = 2; i < w.length; ) {
        if (low(i) === "at") {
          out.at = { x: num(a(i + 1), -1e9, 1e9, "X"), z: num(a(i + 2), -1e9, 1e9, "Z") };
          i += 3;
        } else if (low(i) === "for") {
          out.seconds = num(a(i + 1), 0.05, 1e9, "The time");
          i += 2;
        } else throw new Error(`Write EFFECT ${kind} [AT x z] [FOR seconds].`);
      }
      return out;
    }
    case "weather": {
      const kind = low(1);
      if (kind !== "scene" && !WEATHERS.includes(kind)) throw new Error("Write WEATHER RAIN, WEATHER SNOW, WEATHER CLEAR or WEATHER SCENE.");
      const out = { op: "weather", kind: kind === "scene" ? "" : kind, set: {}, fade: 3 };
      for (let i = 2; i < w.length; i += 2) {
        if (low(i) === "fade") out.fade = num(a(i + 1), 0, 1e9, "The fade");
        else if (low(i) === "strength" && out.kind) out.set.a = num(a(i + 1), 0, 1e9, "The strength");
        else if (low(i) === "wind" && out.kind) out.set.w = num(a(i + 1), 0, 1e9, "The wind");
        else if (low(i) === "direction" && out.kind) out.set.dir = num(a(i + 1), -1e9, 1e9, "The direction");
        else throw new Error(out.kind ? `Write WEATHER ${kind.toUpperCase()} [STRENGTH percent] [WIND m/s] [DIRECTION degrees] [FADE seconds].` : "Write WEATHER SCENE [FADE seconds].");
      }
      return out;
    }
    case "shoot": {
      const kind = low(1);
      if (!PROJECTILES.includes(kind)) throw new Error("Write SHOOT arrow, bullet or stone FROM x z.");
      if (low(2) !== "from") throw new Error(`Write SHOOT ${kind} FROM x z.`);
      return { op: "shoot", kind, from: { x: num(a(3), -1e9, 1e9, "X"), z: num(a(4), -1e9, 1e9, "Z") } };
    }
    case "test": {
      const ability = ABILITIES.find((x) => x === low(1)) || ABILITIES.find((x) => x.startsWith(low(1)) && low(1).length >= 3);
      if (!ability) throw new Error(ABILITIES.length ? `Write TEST and an ability: ${ABILITIES.join(", ")}.` : "This game system has no abilities to test.");
      let dr = TEST_DR;
      if (w[2]) {
        if (low(2) !== "dr") throw new Error(`Write TEST ${ability} DR 12.`);
        dr = num(a(3), -1e9, 1e9, "The DR");
      }
      return { op: "test", ability, dr };
    }
    case "damage":
    case "heal":
      return { op, dice: dice(w.slice(1).map((x) => x.text).join("")) };
    case "teleport":
      if (!w[1]) throw new Error('Write TELEPORT "checkpoint name".');
      return { op: "teleport", checkpoint: w.slice(1).map((x) => x.text).join(" ") };
    case "act":
      return parseAct(w);
    case "say": {
      const text = w.slice(1).map((x) => x.text).join(" ").trim();
      if (!text) throw new Error('Write SAY "some text".');
      return { op: "say", text };
    }
    case "open":
    case "close":
    case "toggle":
    case "lock":
    case "unlock": {
      const door = w.slice(1).map((x) => x.text).join(" ").trim();
      if (!door) throw new Error(`Write ${op.toUpperCase()} "Door name".`);
      return { op: "door-" + op, door };
    }
    case "show":
    case "hide": {
      const name = w.slice(1).map((x) => x.text).join(" ").trim();
      if (!name) throw new Error(`Write ${op.toUpperCase()} "Sticker name".`);
      return { op: "sticker-" + op, name };
    }
    case "spawn":
    case "place": {
      const kind = low(1);
      if (!/^[a-z][a-z_-]{0,39}$/.test(kind)) throw new Error(op === "spawn" ? "Write SPAWN and an enemy type, e.g. SPAWN warrior." : "Write PLACE and an object, e.g. PLACE chest AT 3 4.");
      const out = { op, kind, at: null, y: null };
      if (op === "spawn") out.count = 1;
      else out.size = 1;
      for (let i = 2; i < w.length; ) {
        const k2 = low(i);
        if (k2 === "at") {
          out.at = { x: num(a(i + 1), -1e9, 1e9, "X"), z: num(a(i + 2), -1e9, 1e9, "Z") };
          i += 3;
        } else if (k2 === "level") {
          out.y = num(a(i + 1), 0, 1e9, "The level");
          i += 2;
        } else if (k2 === "count" && op === "spawn") {
          out.count = Math.round(num(a(i + 1), 1, 1e9, "The count"));
          i += 2;
        } else if (k2 === "for" && low(i + 1) === "player" && op === "spawn") {
          out.mine = true;
          i += 2;
        } else if (k2 === "in" && op === "spawn") {
          ({ groups: out.groups, next: i } = groupNames(w, i + 1, ["or", "and", ","]));
        } else if (k2 === "size" && op === "place") {
          out.size = num(a(i + 1), 0.01, 1e9, "The size");
          i += 2;
        } else throw new Error(op === "spawn" ? "Write SPAWN type [COUNT n] [AT x z] [LEVEL y] [FOR player] [IN \"Group\"]." : "Write PLACE object [AT x z] [LEVEL y] [SIZE s].");
      }
      return out;
    }
    case "move": {
      // MOVE "Name" TO x z [SPEED s] [STRAIGHT]
      const how = 'Write MOVE "Name" TO x z [SPEED s] [STRAIGHT].';
      if (!whom || low(2) !== "to") throw new Error(how);
      const out = { op, ...whom.who, points: [[num(a(3), -1e9, 1e9, "X"), num(a(4), -1e9, 1e9, "Z")]], speed: 1.5 };
      let i = 5;
      while (i < w.length) {
        if (low(i) === "speed") { out.speed = num(a(i + 1), 0.01, 1000, "The speed"); i += 2; }
        else if (low(i) === "straight") { out.straight = true; i += 1; }
        else throw new Error(how);
      }
      return out;
    }
    case "patrol": {
      // PATROL "Name" x z, x z, ... [SPEED s] [PINGPONG] [WAIT s] [STRAIGHT]
      if (!whom) throw new Error('Write PATROL "Name" x z, x z [SPEED s] [PINGPONG] [WAIT s] [STRAIGHT].');
      const out = { op, ...whom.who, points: [], speed: 1.5, pingpong: false, wait: 0 };
      const nums = [];
      let i = 2;
      for (; i < w.length; i++) {
        const t = w[i].text.replace(/,/g, " ").trim();
        if (!t) continue;
        if (/^[a-z]/i.test(t)) break;
        for (const part of t.split(/\s+/)) nums.push(num(part, -1e9, 1e9, "A point"));
      }
      if (nums.length < 4 || nums.length % 2) throw new Error("PATROL needs at least two points, each as x z.");
      for (let k = 0; k < nums.length; k += 2) out.points.push([nums[k], nums[k + 1]]);
      while (i < w.length) {
        const k2 = low(i);
        if (k2 === "speed") { out.speed = num(a(i + 1), 0.01, 1000, "The speed"); i += 2; }
        else if (k2 === "pingpong") { out.pingpong = true; i += 1; }
        else if (k2 === "straight") { out.straight = true; i += 1; }
        else if (k2 === "wait") { out.wait = num(a(i + 1), 0, 2147483, "The wait"); i += 2; }
        else throw new Error('Write PATROL "Name" x z, x z [SPEED s] [PINGPONG] [WAIT s] [STRAIGHT].');
      }
      return out;
    }
    case "wander": {
      const how = 'Write WANDER "Name" [WITHIN n] [OF x z] [SPEED s] [WAIT s] [STRAIGHT].';
      if (!whom) throw new Error(how);
      const out = { op, ...whom.who, within: 5, speed: 1, wait: 3 };
      for (let i = 2; i < w.length; i += 2) {
        if (low(i) === "within") out.within = num(a(i + 1), 0.1, 1e9, "The distance");
        else if (low(i) === "of") out.of = { x: num(a(i + 1), -1e9, 1e9, "X"), z: num(a(++i + 1), -1e9, 1e9, "Z") };
        else if (low(i) === "speed") out.speed = num(a(i + 1), 0.01, 1000, "The speed");
        else if (low(i) === "wait") out.wait = num(a(i + 1), 0, 2147483, "The wait");
        else if (low(i) === "straight") { out.straight = true; i--; }
        else throw new Error(how);
      }
      return out;
    }
    case "follow": {
      const how = 'Write FOLLOW "Name", FOLLOW "Name" player or FOLLOW "Name" "Whom".';
      if (!whom || w.length > 3 || (w[2] && !w[2].quoted && low(2) !== "player")) throw new Error(how);
      return { op, ...whom.who, whom: w[2]?.quoted ? w[2].text : "" };
    }
    case "flee": {
      const how = 'Write FLEE "Name" [FROM players | FROM anyone | FROM "Name"] [WITHIN n] [SPEED s] [SEEN], or FLEE "Name" STOP.';
      if (!whom) throw new Error(how);
      if (w.length === 3 && low(2) === "stop") return { op, ...whom.who, stop: true };
      const out = { op, ...whom.who, from: "players", within: 5, speed: 3.5, seen: false };
      for (let i = 2; i < w.length; i += 2) {
        const s = low(i) === "from" && subject(w, i + 1);
        if (s) {
          out.sel = s.sel;
          i = s.next - 2;
        } else if (low(i) === "from") {
          if (!w[i + 1] || !(w[i + 1].quoted || ["player", "players", "anyone"].includes(low(i + 1)))) throw new Error(how);
          out.from = w[i + 1].quoted ? a(i + 1) : low(i + 1) === "anyone" ? "anyone" : "players";
        } else if (low(i) === "within") out.within = num(a(i + 1), 0.1, 1e9, "The distance");
        else if (low(i) === "speed") out.speed = num(a(i + 1), 0.01, 1000, "The speed");
        else if (low(i) === "seen") { out.seen = true; i--; }
        else throw new Error(how);
      }
      return out;
    }
    case "halt": {
      if (!whom || w.length > 2) throw new Error('Write HALT "Name".');
      return { op, ...whom.who };
    }
    case "give": {
      const parts = w.slice(1);
      let count = 1;
      const ci = parts.findIndex((x) => !x.quoted && x.text.toLowerCase() === "count");
      if (ci >= 0) {
        count = Math.round(num(parts[ci + 1]?.text, 1, 1e9, "The count"));
        parts.splice(ci, 2);
      }
      const name = parts.map((x) => x.text).join(" ").trim();
      if (!name) throw new Error('Write GIVE "Item name" [COUNT n].');
      return { op: "give", name, count };
    }
    case "wait":
      return { op: "wait", seconds: num(a(1), 0, 2147483, "The wait") };
    case "stop":
      return { op: "stop" };
    default:
      throw new Error("Unknown command '" + (a(0) || "") + "'.");
  }
}

// Returns { who, on, once, onceEach, body } or throws "Line N: ...".
function parseScript(text) {
  const src = String(text || "");
  const lines = src.split(/\r?\n/);
  const root = { body: [] };
  const stack = [{ list: root.body, node: null }];
  let when = null;
  let once = false;
  let onceEach = false;
  lines.forEach((raw, idx) => {
    const line = raw.replace(/^((?:[^"#]|"[^"]*")*)#.*$/, "$1").trim(); // a # inside quotes is no comment
    if (!line) return;
    const at = (e) => new Error(`Line ${idx + 1}: ${e.message}`);
    try {
      const w = words(line);
      const op = w[0].text.toLowerCase();
      const top = stack[stack.length - 1];
      if (op === "when") {
        if (when) throw new Error("Only one WHEN per trigger.");
        if (stack.length > 1) throw new Error("WHEN can't go inside IF.");
        if (!w[1] || !w[2]) throw new Error("Write WHEN player ENTERS (or enemy, anyone, \"Name\"; ENTERS, LEAVES, USES or WITHIN 3 OF \"Name\"), WHEN scene STARTS, or WHEN time 18:30.");
        if (!w[1].quoted && w[1].text.toLowerCase() === "time") {
          if (w.length > 3) throw new Error("Write WHEN time 18:30.");
          when = { who: { kind: "scene" }, on: "time", at: dayTime(w[2]) };
          return;
        }
        if (!w[1].quoted && w[1].text.toLowerCase() === "scene") {
          if (w[2].text.toLowerCase() !== "starts" || w.length > 3) throw new Error("Write WHEN scene STARTS.");
          when = { who: { kind: "scene" }, on: "starts" };
          return;
        }
        const s = subject(w, 1);
        if (s) w.splice(1, s.next - 1, w[1]); // (the rest of the line as behind a name)
        const whoWord = w[1];
        const whoLow = whoWord.text.toLowerCase();
        const who = s ? s.sel : whoWord.quoted ? { name: whoWord.text } : ["player", "enemy", "anyone"].includes(whoLow) ? { kind: whoLow } : null;
        if (!who) throw new Error('WHEN who? Use player, enemy, anyone, a "Name" in quotes or GROUP "Name".');
        const on = word(w, 2);
        if (NEAR.includes(on)) {
          when = { who, on, near: distance(w, 2, false) };
          return;
        }
        if (on !== "enters" && on !== "leaves" && on !== "uses") throw new Error('Use ENTERS, LEAVES, USES, WITHIN 3 OF "Name" or BEYOND 3 OF "Name".');
        if (on === "uses" && who.kind === "enemy") throw new Error("Only players use things: WHEN player USES.");
        if (w.length > 3) throw new Error("Too many words after WHEN.");
        when = { who, on };
      } else if (op === "once") {
        if (stack.length > 1) throw new Error("ONCE can't go inside IF.");
        if (w[1] && w[1].text.toLowerCase() === "each") onceEach = true;
        else if (w[1]) throw new Error("Write ONCE or ONCE EACH.");
        else once = true;
      } else if (op === "if") {
        const node = { op: "if", cond: parseCondition(w.slice(1)), then: [], else: null, line: idx + 1 };
        top.list.push(node);
        stack.push({ list: node.then, node });
      } else if (op === "else") {
        if (!top.node) throw new Error("ELSE without IF.");
        if (top.node.else) throw new Error("Only one ELSE per IF.");
        top.node.else = [];
        top.list = top.node.else;
      } else if (op === "end") {
        if (!top.node) throw new Error("END without IF.");
        stack.pop();
      } else {
        top.list.push({ ...parseAction(op, w), line: idx + 1 });
      }
    } catch (e) {
      throw at(e);
    }
  });
  if (stack.length > 1) throw new Error(`Line ${stack[stack.length - 1].node.line}: this IF has no END.`);
  if (!when) throw new Error('Start the script with a WHEN line, e.g. WHEN player ENTERS.');
  return { who: when.who, on: when.on, near: when.near || null, at: when.at || null, once, onceEach, body: root.body };
}

// Checks the logic part of a scene (triggers and checkpoints) from the DM client.
// Returns { logic, errors }: logic keeps only well-formed parts; errors names
// each trigger whose script doesn't read.
// `known` (optional) = { enemies: [type ids], objects: [kinds], sound: (step) => is it there, groups: (name) => is it missing } to flag unknown names.
function cleanLogic(logic, known) {
  const src = logic && typeof logic === "object" ? logic : {};
  const isNum = (v) => typeof v === "number" && Number.isFinite(v);
  const errors = [];
  const checkpoints = [];
  const seenNames = new Set();
  for (const c of (Array.isArray(src.checkpoints) ? src.checkpoints : [])) {
    if (!c || typeof c !== "object" || !isNum(c.x) || !isNum(c.z)) continue;
    const name = String(c.name || "").trim();
    if (!name || seenNames.has(name.toLowerCase())) continue;
    seenNames.add(name.toLowerCase());
    const y = isNum(c.y) ? Math.max(0, Math.round(c.y * 100) / 100) : 0;
    checkpoints.push({ name, x: Math.round(c.x), z: Math.round(c.z), ...(y > 0 ? { y } : {}), ...(isNum(c.g) && c.g > 0 ? { g: Math.round(c.g) } : {}) });
  }
  const triggers = [];
  const seenIds = new Set();
  for (const t of (Array.isArray(src.triggers) ? src.triggers : [])) {
    if (!t || typeof t !== "object") continue;
    const id = String(t.id || "").replace(/[^A-Za-z0-9_-]/g, "").slice(0, 40);
    if (!id || seenIds.has(id)) continue;
    seenIds.add(id);
    const name = String(t.name || id).trim() || id;
    const cells = (Array.isArray(t.cells) ? t.cells : [])
      .filter((c) => Array.isArray(c) && isNum(c[0]) && isNum(c[1]))
      .map((c) => [Math.round(c[0]), Math.round(c[1]), ...(isNum(c[2]) ? [Math.round(c[2] * 100) / 100] : [])]); // height: in a carved cave
    const script = String(t.script || "");
    try {
      const p = parseScript(script);
      for (const name2 of teleportTargets(p.body)) {
        if (!seenNames.has(name2.toLowerCase())) throw new Error(`no checkpoint named "${name2}".`);
      }
      const nobody = known && known.groups ? groupsOf(p).find((g) => known.groups(g.name)) : null;
      if (nobody) throw new Error(`${nobody.line ? `line ${nobody.line}: ` : ""}no group named "${nobody.name}" (Selection > Groups).`);
      for (const st of allSteps(p.body)) {
        if (st.op === "spawn" && known && known.enemies && !resolveKind(st.kind, known.enemies)) {
          throw new Error(`line ${st.line}: no enemy type '${st.kind}'. Known: ${known.enemies.join(", ")}.`);
        }
        if (st.op === "place" && known && known.objects && !known.objects.includes(st.kind)) {
          throw new Error(`line ${st.line}: no object '${st.kind}'.`);
        }
        if (st.op === "music" && st.name && known && known.sound && !known.sound(st)) {
          throw new Error(`line ${st.line}: no sound named "${st.name}"${st.list ? ` in a playlist "${st.list}"` : ""} in Foundry's playlists.`);
        }
      }
    } catch (e) {
      errors.push(`Trigger '${name}': ${e.message}`);
    }
    triggers.push({ id, name, cells, script, ...(isNum(t.g) && t.g > 0 ? { g: Math.round(t.g) } : {}), ...(isNum(t.lo) && isNum(t.hi) && t.hi > t.lo ? { lo: Math.round(t.lo * 100) / 100, hi: Math.round(t.hi * 100) / 100 } : {}) }); // g: moves with its added scene (joins.js)
  }
  const joins = cleanJoins(src.joins);
  const ground = Ground.clean(src.ground);
  return { logic: { triggers, checkpoints, ...(ground.length ? { ground } : {}), ...(joins.length ? { joins } : {}) }, errors };
}

function allSteps(list) {
  const out = [];
  for (const s of list) {
    if (s.op === "if") out.push(...allSteps(s.then), ...allSteps(s.else || []));
    else out.push(s);
  }
  return out;
}

// Every group a script names: [{ name, line }].
function groupsOf(program) {
  const out = [];
  const look = (o, line) => {
    if (!o || typeof o !== "object") return;
    const at = o.line || line;
    if (Array.isArray(o.groups)) out.push(...o.groups.map((name) => ({ name, line: at })));
    for (const v of Object.values(o)) look(v, at);
  };
  look(program, 0);
  return out;
}

// "warrior" finds "skeleton-warrior"; an exact id always wins.
function resolveKind(kind, ids) {
  if (ids.includes(kind)) return kind;
  const hits = ids.filter((id) => id.endsWith("-" + kind) || id.startsWith(kind + "-"));
  return hits.length === 1 ? hits[0] : null;
}

function teleportTargets(list) {
  const out = [];
  for (const s of list) {
    if (s.op === "teleport") out.push(s.checkpoint);
    if (s.op === "if") out.push(...teleportTargets(s.then), ...teleportTargets(s.else || []));
  }
  return out;
}

module.exports = { ACTS, ACT_LOOPS, setRules, parseScript, parseAct, cleanLogic, resolveKind, BUILTIN_SOUNDS, SCENE_EFFECTS, BURSTS };
