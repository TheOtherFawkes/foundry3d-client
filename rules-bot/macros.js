// Macros: a player's own short scripts that chain dice rolls and print only
// the outcome. They run in the rules bot with Foundry's dice; the result goes to Foundry's chat
// (with the rolls listed underneath, folded away) and to every player's screen.
//
// One statement per line, keywords in any case, # starts a comment:
//
//   ROLL kind d6                     roll dice into a name (2d6+1, d20+presence,
//                                    {count}d4: names in braces are filled in)
//   TEST control presence DR 12      d20 + ability against a DR: "passed"/"failed"
//                                    (also control_roll = the total)
//   PICK who kind 1-3 "skeletons" 4-6 "zombies"
//                                    a value from a little table (ranges or numbers,
//                                    5+ means 5 and up; no match = the last entry)
//   SET ctl "You dominate them completely."   or a number: SET bonus 2
//   IF control failed                conditions: name = value, name <= 3, name > 2 ...,
//     SET ctl "You have no control over them."   "name passed" / "name failed",
//   ELSE                                          joined with AND / OR, NOT in front
//   END
//   ACT talk FOR 5               your character does it, for everyone to see (triggers.js ACTS), or ACT STOP
//   SAY "You read the foul psychopomp and summon ({count}) ({who}). ({ctl})"
//   PRESS "Sword"                    a button of the character's sheet (or an ability of a creature), by its name on
//                                    the hotkeys: Sword, HP -1, Equip Sword, Use Rope, Test STR, Rest ... Targets and
//                                    areas as always. The script waits until its rolls are over.
//   PRESS "Rest" WITH "Long rest" "Infected"   what is picked beside the button
//   PRESS blow "Sword"               also: IF blow passed (it hit, it worked; a test: at least the DR of a TEST that
//                                    names none), {blow_damage} = hit points it changed
//   DAMAGE 2d6    HEAL d4 ME         hit points of the picked targets (heal with no target: your own), ME = your own;
//                                    nobody defends: PRESS an attack for that
//   GET coins "Silver"               what the sheet's Edit... window shows, by its name there; GET n "Quantity" OF "Rope"
//   CHANGE "Silver" BY -5            and changes it: BY a number, or TO a value; also OF "Rope". {names} work.
//   MUSIC "Battle" FADE 5            music and ambience for everyone, the same lines as in
//   AMBIENCE STOP "Rain"             trigger scripts (music.js parseMusic); {names} work in the name
//   MIX SCENE
//
// Where the character is, to read only: IF outside, IF inside, IF weather rain (snow, clear);
// {place} and {weather} give the same words in texts. {target} = who is picked (the first), {targets} = how many are.
//
// Abilities: the game system's, such as strength or presence (the character's scores).

const { parseMusic, MUSIC_WORDS } = require("./music.js");
const { parseAct } = require("./triggers.js");

let ABILITIES = []; // the ids of the game system's abilities, and the DR of a TEST that names none
let TEST_DR = 12;
const setRules = ({ abilities, dr }) => { ABILITIES = abilities; TEST_DR = dr; };
const MAX_LINES = 5000;
const MAX_SCRIPT = 100000;
const MAX_ROLLS = 1000;
const MAX_DICE = 20000; // of one macro, all together: Foundry keeps every one of them in its chat message
const MAX_SAY = 20000;
const MAX_MACROS = 1000;
const MAX_TOTAL = 800000; // all of one character's scripts together (they go in one message)
const MAX_VALUE = 300;  // longest text one variable can hold
const MAX_DETAILS = 4000;
const NAME = /^[a-z_][a-z0-9_]{0,23}$/i;

function words(line) {
  const out = [];
  const re = /"([^"]*)"|(\S+)/g;
  let m;
  while ((m = re.exec(line))) out.push(m[1] !== undefined ? { text: m[1], quoted: true } : { text: m[2], quoted: false });
  return out;
}

function varName(w, what) {
  if (!w || w.quoted || !NAME.test(w.text)) throw new Error(`${what} needs a name (letters, digits, _).`);
  return w.text.toLowerCase();
}

// A dice formula, checked now and filled in when run: dice, numbers, + - *,
// ability names and {names}.
function formula(parts) {
  const t = parts.map((w) => w.text).join("").toLowerCase();
  if (!t || t.length > 60) throw new Error("Give dice like d6, 2d4+1 or d20+presence.");
  const term = `(\\d{0,2}d(\\d{1,3}|\\{[a-z_][a-z0-9_]*\\})|\\d{1,3}|\\{[a-z_][a-z0-9_]*\\}d\\d{1,3}|\\{[a-z_][a-z0-9_]*\\}${ABILITIES.map((a) => "|" + a).join("")})`;
  if (!new RegExp(`^[+-]?${term}([+*-]${term})*$`).test(t)) throw new Error(`"${t}" isn't a dice formula I know (try 2d6+1 or d20+presence).`);
  return t;
}

function parseCond(ws) {
  // name op value | name passed|failed, joined by AND/OR, optional NOT.
  const parts = [];
  let cur = [];
  for (const w of ws) {
    const up = w.quoted ? "" : w.text.toUpperCase();
    if (up === "AND" || up === "OR") {
      parts.push(cur, up);
      cur = [];
    } else cur.push(w);
  }
  parts.push(cur);
  const one = (c) => {
    let not = false;
    if (c[0] && !c[0].quoted && c[0].text.toUpperCase() === "NOT") { not = true; c = c.slice(1); }
    if (c.length === 2 && !c[1].quoted && /^(passed|failed)$/i.test(c[1].text)) {
      return { not, name: varName(c[0], "IF"), op: "=", value: c[1].text.toLowerCase() };
    }
    if (c.length === 1 && !c[0].quoted && /^(inside|outside)$/i.test(c[0].text)) return { not, name: "place", op: "=", value: c[0].text.toLowerCase() };
    if (c.length === 2 && !c[0].quoted && /^weather$/i.test(c[0].text) && /^(rain|snow|clear)$/i.test(c[1].text)) {
      return { not, name: "weather", op: "=", value: c[1].text.toLowerCase() };
    }
    if (c.length !== 3) throw new Error('IF needs a condition like: kind <= 3, control passed, who = "zombies".');
    const op = c[1].text;
    if (!["=", "==", "!=", "<", "<=", ">", ">="].includes(op)) throw new Error(`"${op}" isn't a comparison (use = != < <= > >=).`);
    return { not, name: varName(c[0], "IF"), op: op === "==" ? "=" : op, value: c[2].text };
  };
  const out = [];
  for (const p of parts) out.push(typeof p === "string" ? p : one(p));
  return out;
}

// Reads a script into a list of statements. Returns { ok, errors, prog }.
function parseMacro(script) {
  const errors = [];
  const text = String(script || "");
  if (text.length > MAX_SCRIPT) return { ok: false, errors: [`A macro can be at most ${MAX_SCRIPT} characters.`], prog: [] };
  const lines = text.split(/\r?\n/);
  if (lines.length > MAX_LINES) return { ok: false, errors: [`A macro can be at most ${MAX_LINES} lines.`], prog: [] };
  const root = [];
  const stack = [{ list: root }];
  const assigned = new Set(["weather", "place", "target", "targets"]); // runMacro fills these in
  const used = [];
  const uses = (t, i) => { for (const m of String(t ?? "").matchAll(/\{([a-z0-9_]+)\}/gi)) used.push([m[1].toLowerCase(), i]); };
  lines.forEach((raw, i) => {
    // A # starts a note, except inside quotes.
    const line = raw.replace(/^((?:[^"#]|"[^"]*")*)#.*$/, "$1").trim();
    if (!line) return;
    const ws = words(line);
    const kw = ws[0].text.toUpperCase();
    const top = stack[stack.length - 1];
    try {
      if (MUSIC_WORDS.includes(kw.toLowerCase())) {
        const step = parseMusic(ws);
        for (const m of (step.name || "").matchAll(/\{([a-z0-9_]+)\}/gi)) used.push([m[1].toLowerCase(), i]);
        top.list.push({ ...step, line: i + 1 });
        return;
      }
      switch (kw) {
        case "ROLL": {
          const name = varName(ws[1], "ROLL");
          const f = formula(ws.slice(2));
          for (const m of f.matchAll(/\{([a-z0-9_]+)\}/g)) used.push([m[1], i]);
          assigned.add(name);
          top.list.push({ op: "roll", name, formula: f, line: i + 1 });
          break;
        }
        case "TEST": {
          const name = varName(ws[1], "TEST");
          const ability = String(ws[2]?.text || "").toLowerCase();
          if (!ABILITIES.includes(ability)) throw new Error("TEST needs an ability: " + ABILITIES.join(", ") + ".");
          let dr = TEST_DR;
          if (ws[3]) {
            if (ws[3].text.toUpperCase() !== "DR" || !Number.isInteger(Number(ws[4]?.text))) throw new Error("Write the DR like: DR 12.");
            dr = Number(ws[4].text);
          }
          assigned.add(name);
          assigned.add(name + "_roll");
          top.list.push({ op: "test", name, ability, dr, line: i + 1 });
          break;
        }
        case "PICK": {
          const name = varName(ws[1], "PICK");
          const from = varName(ws[2], "PICK (the value to look up)");
          used.push([from, i]);
          const rows = [];
          for (let k = 3; k < ws.length; k += 2) {
            const r = ws[k].text;
            const m = /^(-?\d+)(?:-(-?\d+)|(\+))?$/.exec(r);
            if (!m || ws[k + 1] === undefined) throw new Error('PICK rows look like: 1-3 "skeletons" 4-6 "zombies".');
            const lo = Number(m[1]);
            const hi = m[3] ? Infinity : m[2] !== undefined ? Number(m[2]) : lo;
            rows.push({ lo, hi, text: ws[k + 1].text });
          }
          if (!rows.length) throw new Error('PICK needs rows, like: 1-3 "skeletons" 4-6 "zombies".');
          assigned.add(name);
          top.list.push({ op: "pick", name, from, rows, line: i + 1 });
          break;
        }
        case "SET": {
          const name = varName(ws[1], "SET");
          if (ws.length !== 3) throw new Error('SET needs one value: SET who "zombies" or SET bonus 2.');
          for (const m of ws[2].text.matchAll(/\{([a-z0-9_]+)\}/gi)) used.push([m[1].toLowerCase(), i]);
          assigned.add(name);
          top.list.push({ op: "set", name, value: ws[2].text, line: i + 1 });
          break;
        }
        case "SAY": {
          if (ws.length !== 2 || !ws[1].quoted) throw new Error('SAY needs text in quotes: SAY "You summon ({count}) ({who})."');
          for (const m of ws[1].text.matchAll(/\{([a-z0-9_]+)\}/gi)) used.push([m[1].toLowerCase(), i]);
          top.list.push({ op: "say", text: ws[1].text, line: i + 1 });
          break;
        }
        case "ACT": {
          const act = parseAct(ws);
          if (act.name || act.keep) throw new Error("ACT is only for your own character here: ACT wave, or ACT talk FOR 5.");
          top.list.push({ ...act, line: i + 1 });
          break;
        }
        case "PRESS": {
          const name = ws[1] && !ws[1].quoted ? varName(ws[1], "PRESS") : "";
          const at = name ? 2 : 1;
          const more = ws.slice(at + 1);
          if (!ws[at]?.quoted || (more.length && (more[0].quoted || more[0].text.toUpperCase() !== "WITH" || more.length < 2 || !more.slice(1).every((w) => w.quoted)))) {
            throw new Error('PRESS needs a button of the sheet in quotes: PRESS "Sword", or PRESS "Rest" WITH "Long rest".');
          }
          uses(ws[at].text, i);
          if (name) { assigned.add(name); assigned.add(name + "_damage"); }
          top.list.push({ op: "press", name, button: ws[at].text, withs: more.slice(1).map((w) => w.text), line: i + 1 });
          break;
        }
        case "DAMAGE":
        case "HEAL": {
          const last = ws[ws.length - 1].text.toUpperCase();
          const me = last === "ME";
          const f = formula(ws.slice(1, me || /^TARGETS?$/.test(last) ? -1 : undefined));
          uses(f, i);
          top.list.push({ op: "hp", sign: kw === "HEAL" ? 1 : -1, me, formula: f, line: i + 1 });
          break;
        }
        case "GET":
        case "CHANGE": {
          const get = kw === "GET";
          const name = get ? varName(ws[1], "GET") : "";
          const rest = ws.slice(get ? 2 : 1);
          const is = (w, t) => w && !w.quoted && w.text.toUpperCase() === t;
          const field = rest.shift();
          let of = "", how = "", value = "", ok = !!field?.quoted;
          while (rest.length && ok) {
            const w = rest.shift(), v = rest.shift();
            if (is(w, "OF") && v?.quoted && !of) of = v.text;
            else if (!get && (is(w, "BY") || is(w, "TO")) && v && !how) { how = w.text.toLowerCase(); value = v.text; } else ok = false;
          }
          if (!ok || (!get && !how)) throw new Error(get ? 'GET looks like: GET coins "Silver", or GET n "Quantity" OF "Rope".' : 'CHANGE looks like: CHANGE "Silver" BY -5, CHANGE "Quantity" OF "Rope" TO 2.');
          if (how === "by" && !/^([+-]?\d+(\.\d+)?|[+-]?\{\w+\})$/.test(value)) throw new Error("BY needs a number, such as BY -5 or BY {n}.");
          for (const t of [field.text, of, value]) uses(t, i);
          if (get) assigned.add(name);
          top.list.push({ op: get ? "get" : "change", name, field: field.text, of, how, value, line: i + 1 });
          break;
        }
        case "IF": {
          const cond = parseCond(ws.slice(1));
          for (const c of cond) if (typeof c !== "string") used.push([c.name, i]);
          const node = { op: "if", cond, then: [], else: [], line: i + 1 };
          top.list.push(node);
          stack.push({ list: node.then, node });
          break;
        }
        case "ELSE": {
          if (!top.node || top.inElse) throw new Error("ELSE without an IF.");
          top.list = top.node.else;
          top.inElse = true;
          break;
        }
        case "END": {
          if (stack.length < 2) throw new Error("END without an IF.");
          stack.pop();
          break;
        }
        default:
          throw new Error(`Unknown word "${ws[0].text}" (use ROLL, TEST, PICK, SET, IF, ELSE, END, SAY, ACT, PRESS, DAMAGE, HEAL, GET, CHANGE, MUSIC, AMBIENCE, MIX).`);
      }
    } catch (e) {
      errors.push(`Line ${i + 1}: ${e.message}`);
    }
  });
  if (stack.length > 1) errors.push("An IF is missing its END.");
  for (const [name, i] of used) {
    if (!assigned.has(name)) errors.push(`Line ${i + 1}: "${name}" is never set (ROLL, TEST, PICK, GET or SET it first).`);
  }
  if (!errors.length && !root.some(function hasSay(s) { return ["say", "act", "music", "press", "hp", "change"].includes(s.op) || (s.op === "if" && (s.then.some(hasSay) || s.else.some(hasSay))); })) {
    errors.push("It never SAYs, does or plays anything.");
  }
  return { ok: errors.length === 0, errors, prog: root };
}

function fill(text, vars) {
  return String(text).replace(/\{([a-z0-9_]+)\}/gi, (_, n) => {
    const v = vars[n.toLowerCase()];
    return v === undefined ? "?" : String(v);
  }).slice(0, MAX_VALUE);
}

// Rolls a checked formula. Returns { total, shown } where shown lists the dice.
// dice(count, sides) rolls them and gives each die's result.
async function rollFormula(f, vars, abilities, dice) {
  const filled = f.replace(/\{([a-z0-9_]+)\}/g, (_, n) => {
    const v = Number(vars[n]);
    return Number.isFinite(v) ? String(Math.max(0, Math.min(100, Math.round(v)))) : "0";
  });
  const tokens = filled.match(/[+*-]|[^+*-]+/g) || [];
  let total = 0, sign = 1, mul = false, pending = null;
  const shown = [];
  const apply = (v) => {
    if (mul) { pending *= v; mul = false; } else { if (pending !== null) total += pending; pending = sign * v; }
  };
  for (const t of tokens) {
    if (t === "+" || t === "-") { sign = t === "-" ? -1 : 1; continue; }
    if (t === "*") { mul = true; continue; }
    let v;
    const d = /^(\d*)d(\d+)$/.exec(t);
    if (d) {
      const n = Number(d[1] || 1);
      if (n > 1000) throw new Error(`${n}d${d[2]}: at most 1000 dice at once.`);
      const sides = Number(d[2]);
      const faces = n > 0 && sides > 0 ? await dice(n, sides) : [];
      v = faces.reduce((a, b) => a + b, 0);
      shown.push(n > 10 ? `${n}d${sides} [sum ${v}]` : `${n}d${sides} [${faces.join(", ")}]`);
    } else if (ABILITIES.includes(t)) {
      v = Number(abilities[t]) || 0;
      shown.push(`${t} ${v}`);
    } else v = Number(t) || 0;
    apply(v);
  }
  if (pending !== null) total += pending;
  return { total, shown: shown.join(" ") };
}

function compare(a, op, b) {
  const na = Number(a), nb = Number(b);
  const numeric = Number.isFinite(na) && Number.isFinite(nb) && String(a).trim() !== "" && String(b).trim() !== "";
  if (op === "=" || op === "!=") {
    const eq = numeric ? na === nb : String(a).toLowerCase() === String(b).toLowerCase();
    return op === "=" ? eq : !eq;
  }
  if (!numeric) return false;
  return op === "<" ? na < nb : op === "<=" ? na <= nb : op === ">" ? na > nb : na >= nb;
}

function check(cond, vars) {
  let result = null, joiner = null;
  for (const c of cond) {
    if (typeof c === "string") { joiner = c; continue; }
    let v = compare(vars[c.name] ?? "", c.op, fill(c.value, vars));
    if (c.not) v = !v;
    result = result === null ? v : joiner === "AND" ? result && v : result || v;
  }
  return !!result;
}

// Runs a parsed macro. abilities = {strength: n, ..., penalty: {strength: n, ...}},
// dice as in rollFormula, music(step) does a MUSIC, AMBIENCE or MIX line, place = {weather: {kind}, inside}.
// can = what the character does: { targets: [names], press(button, withs) -> {ok, damage}, hp(amount, me),
// get(field, of), change(field, of, how, value), post(lines, details) }.
// Returns { lines, details } that weren't posted yet.
async function runMacro(prog, abilities, dice, music, place, can = {}) {
  const vars = Object.create(null);
  vars.weather = place?.weather?.kind || "clear";
  vars.place = place?.inside === true ? "inside" : place?.inside === false ? "outside" : "unknown";
  vars.targets = can.targets?.length || 0;
  vars.target = can.targets?.[0] || "nobody";
  const lines = [];
  const details = [];
  let rolls = 0;
  let thrown = 0;
  const throwDice = dice;
  dice = (count, sides) => {
    if ((thrown += count) > MAX_DICE) throw new Error(`Too many dice in one macro (at most ${MAX_DICE} together).`);
    return throwDice(count, sides);
  };
  let detailSize = 0;
  const detail = (t) => {
    detailSize += t.length;
    if (detailSize <= MAX_DETAILS) details.push(t);
    else if (details[details.length - 1] !== "...") details.push("...");
  };
  const run = async (list) => {
    for (const s of list) {
      switch (s.op) {
        case "roll": {
          if (++rolls > MAX_ROLLS) throw new Error("Too many rolls in one macro.");
          const r = await rollFormula(s.formula, vars, abilities, dice);
          vars[s.name] = r.total;
          detail(`${s.name}: ${s.formula} = ${r.shown} → ${r.total}`);
          break;
        }
        case "test": {
          if (++rolls > MAX_ROLLS) throw new Error("Too many rolls in one macro.");
          const [d20] = await dice(1, 20);
          const dr = s.dr + (Number(abilities.penalty?.[s.ability]) || 0); // armor, a heavy load
          const total = d20 + (Number(abilities[s.ability]) || 0);
          vars[s.name] = total >= dr ? "passed" : "failed";
          vars[s.name + "_roll"] = total;
          detail(`${s.name}: d20 [${d20}] + ${s.ability} ${Number(abilities[s.ability]) || 0} = ${total} vs DR ${dr} → ${vars[s.name]}`);
          break;
        }
        case "pick": {
          const v = Number(vars[s.from]);
          const row = s.rows.find((r) => v >= r.lo && v <= r.hi) || s.rows[s.rows.length - 1];
          vars[s.name] = fill(row.text, vars);
          break;
        }
        case "set":
          vars[s.name] = fill(s.value, vars);
          break;
        case "say": {
          const t = fill(s.text, vars);
          if (lines.join(" ").length + t.length > MAX_SAY) throw new Error("The macro says too much.");
          lines.push(t);
          break;
        }
        case "press": {
          if (++rolls > MAX_ROLLS) throw new Error("Too many rolls in one macro.");
          if (lines.length || details.length) await can.post(lines.splice(0), details.splice(0)); // (what was said comes before it)
          detailSize = 0;
          const r = await can.press(fill(s.button, vars), s.withs);
          if (s.name) {
            vars[s.name] = r.ok ? "passed" : "failed";
            vars[s.name + "_damage"] = r.damage || 0;
          }
          break;
        }
        case "hp": {
          if (++rolls > MAX_ROLLS) throw new Error("Too many rolls in one macro.");
          const r = await rollFormula(s.formula, vars, abilities, dice);
          detail(`${s.sign > 0 ? "heal" : "damage"}: ${s.formula} = ${r.shown} → ${r.total}`);
          await can.hp(s.sign * Math.max(0, Math.round(r.total)), s.me);
          break;
        }
        case "get":
          vars[s.name] = String(await can.get(fill(s.field, vars), fill(s.of, vars))).slice(0, MAX_VALUE);
          break;
        case "change":
          await can.change(fill(s.field, vars), fill(s.of, vars), s.how,
            s.how === "by" ? fill(s.value, vars).replace(/^--/, "").replace(/^-\+/, "-").replace(/^\+/, "") : fill(s.value, vars)); // ("+3" TO a field can mean 3 more)
          break;
        case "act":
          await music(s); // (the bot does both)
          break;
        case "music":
          await music(s.name ? { ...s, name: fill(s.name, vars) } : s);
          break;
        case "if":
          await run(check(s.cond, vars) ? s.then : s.else);
          break;
      }
    }
  };
  await run(prog);
  return { lines, details };
}

// The buttons a script presses by a fixed name.
const pressed = (prog) => prog.flatMap((s) => (s.op === "if" ? [...pressed(s.then), ...pressed(s.else)] : s.op === "press" && !s.button.includes("{") ? [s.button] : []));

// A player's saved macros: [{id, name, script}], checked when saved.
function cleanMacros(list) {
  if (!Array.isArray(list)) return [];
  const out = [];
  const ids = new Set();
  let total = 0;
  for (const m of list.slice(0, MAX_MACROS)) {
    if (!m || typeof m !== "object") continue;
    const id = String(m.id || "").replace(/[^\w-]/g, "").slice(0, 20);
    const name = String(m.name || "").trim().slice(0, 40);
    const script = String(m.script || "").slice(0, MAX_SCRIPT);
    if (!id || !name || ids.has(id)) continue;
    total += script.length;
    if (total > MAX_TOTAL) break;
    ids.add(id);
    out.push({ id, name, script });
  }
  return out;
}

// What "Example" writes, if the rules module has none (data/system.json "macroExample").
const EXAMPLE = `# Who is at the door (an example: change anything)
ROLL kind d6
PICK who kind 1-3 "merchants" 4-6 "robbers"
ROLL count d4
IF count >= 3
  SET mood "They look sure of themselves."
ELSE
  SET mood "They look tired."
END
SAY "You open the door: {count} {who}. {mood}"`;

module.exports = { MAX_SCRIPT, pressed, parseMacro, runMacro, cleanMacros, EXAMPLE, setRules, MAX_MACROS, MAX_TOTAL };
