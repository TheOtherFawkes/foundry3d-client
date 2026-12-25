// What somebody has in a turn of a fight: how far they may walk, and how often they may do each thing
// that is counted (attacks, actions ...). The usual numbers come from the rules module (`turn` and
// `cost`, systems/README.md "Turns"); the GM, items and effects change them. Nothing in this file
// knows a game system.
//
// Who can move in several ways (walk, fly: the module's `speeds`) has a distance for each; the first is the usual
// one. A change of `move` that adds, takes or multiplies is for all of them, a plain number for the usual one, and
// move_<id> is for one of the others.
//
// A change is { move, <count id> }, each a text or number: "12" = that much, "+3", "-3", "x2",
// "no limit"; empty = nothing. Distances are in metres. In this order, each on what the ones before made:
//   1. the rules module's own numbers for this character or creature
//   2. turnMoveSquares in config.json, everybody in the world, this scene, this fight (what the GM sets in the
//      Combat window: { character: change, creature: change })
//   3. its own: flag foundry3d.turn of the actor (else foundry3d.moveSquares, from before there was more)
//   4. what it has on it: flag foundry3d.turn of its items (while held or worn, if the item can be) and of
//      Foundry's active effects, and what the rules module adds. First those that set a number, then x, then + and -.
// An item whose change says { on: "use", turns: n } works when it is used instead: on whoever it is used on
// (nobody = on its user) for n of their turns. That is an active effect in Foundry, so everybody sees it.

// Runs inside the bot's Foundry page.
function install(metres) {
  const rules = () => globalThis.foundry3dRules || {};
  const parse = (v) => {
    const t = String(v ?? "").trim().toLowerCase().replace(",", ".").replace(/\s*m$/, "");
    if (!t) return null;
    if (/^(no limit|unlimited)$/.test(t)) return { op: "set", n: null };
    const m = /^([+\-x*]?)\s*(\d+(?:\.\d+)?)$/.exec(t);
    return m ? { op: { "+": "add", "-": "sub", x: "mul", "*": "mul" }[m[1]] || "set", n: Number(m[2]) } : undefined;
  };
  // n: a number, null = no limit.
  const apply = (n, c) => (c.op === "set" ? c.n : n === null ? null : Math.max(0, c.op === "add" ? n + c.n : c.op === "sub" ? n - c.n : n * c.n));
  const own = (doc) => doc?.flags?.foundry3d?.turn;
  // Whether they are inside, and the weather there (bot.js notePlaces); null = not known.
  const placeOf = (actor) => (actor?.token?.flags || [...game.scenes].flatMap((s) => [...s.tokens]).find((t) => t.actorId === actor?.id && t.flags?.foundry3d?.place)?.flags)?.foundry3d?.place || null;
  const actorOf = (r) => (r.enemy ? game.scenes.get(r.sceneId)?.tokens.get(r.tokenId)?.actor : game.actors.get(r.actorId));
  const kindOf = (r) => (r.enemy ? "creature" : "character");

  // The rules module's numbers: { move (metres), counts: [{ id, name, n, hint, text }] }. actor null = the usual
  // for any of that kind; text = said in place of n where it depends on the character.
  function usual(actor, kind, used = []) {
    const r = rules().turn?.({ actor, kind, used, place: placeOf(actor) }) || {};
    const several = (Array.isArray(r.speeds) ? r.speeds : []).filter((s) => s && /^[\w-]{1,30}$/.test(s.id));
    const speeds = (several.length ? several : [{ id: "move", move: r.move }]).map((s, i) => ({ id: s.id, name: String(s.name || ""), key: i ? "move_" + s.id : "move", n: s.move === null ? null : s.move ?? 9 }));
    return { move: speeds[0].n, speeds, moveText: r.moveText, changes: r.changes || [],
      counts: (r.counts || [{ id: "attacks", name: "Attacks", n: 1 }, { id: "actions", name: "Actions", n: null, hint: "Using powers, abilities and items." }]).map((c) => ({ ...c })) };
  }

  function budget(actor, kind, layers, used, speed = "") {
    const out = usual(actor, kind, used);
    const vals = { ...Object.fromEntries(out.speeds.map((s) => [s.key, s.n])), ...Object.fromEntries(out.counts.map((c) => [c.id, c.n ?? null])) };
    const base = { ...vals };
    const put = (change) => {
      const all = parse(change?.move);
      for (const k of Object.keys(vals)) {
        const c = parse(change?.[k]);
        if (k.startsWith("move_") && all && (all.op !== "set" || !all.n)) vals[k] = apply(vals[k], all);
        if (c) vals[k] = apply(vals[k], c);
      }
    };
    for (const l of layers || []) put(l?.[kind]);
    const mine = own(actor) || {}, squares = Number(actor?.flags?.foundry3d?.moveSquares);
    put(parse(mine.move) || !(squares > 0) ? mine : { ...mine, move: squares * metres });
    const more = [...out.changes, ...[rules().effects && actor?.statuses?.size ? rules().effects({ actor })?.turn : null].flat().filter(Boolean)];
    for (const i of actor?.items?.contents || []) {
      const c = own(i);
      if (c && c.on !== "use" && i.system?.equipped !== false) more.push(c);
    }
    for (const e of actor?.allApplicableEffects?.() || []) if (own(e) && !e.disabled && !e.isSuppressed) more.push(own(e));
    for (const ops of [["set"], ["mul"], ["add", "sub"]]) {
      for (const c of more) put(Object.fromEntries(Object.entries(c).filter(([, v]) => ops.includes(parse(v)?.op))));
    }
    const now = out.speeds.find((s) => s.id === speed) || out.speeds[0];
    return { move: vals[now.key], speed: now.id, speeds: out.speeds.map((s) => ({ id: s.id, name: s.name, move: vals[s.key] })), counts: out.counts.map((c) => ({ id: c.id, name: c.name, n: vals[c.id], base: base[c.id] })) };
  }

  const left = (b, used) => b.counts.map((c) => ({ ...c, left: c.n === null ? null : Math.max(0, c.n - used.reduce((sum, u) => sum + (Number(u.cost[c.id]) || 0), 0)) }));

  globalThis.foundry3dTurns = { parse, usual, budget, left, actorOf, kindOf, placeOf };
}

// What they have now: { move, counts: [{ id, name, n, base }] }.
function read({ ref, layers, used, speed }) {
  const T = globalThis.foundry3dTurns;
  return T.budget(T.actorOf(ref), T.kindOf(ref), layers, used, speed);
}

// How far these ways count, for a module that counts its own way: parts = [[[x, z, y] ...] ...] in metres, one for each
// time they set off anew. Returns metres. tail = points that would follow on the last part: then a list, one for each.
function measure({ ref, parts, speed, tail }) {
  const T = globalThis.foundry3dTurns, actor = T.actorOf(ref), kind = T.kindOf(ref);
  const of = (points) => (points.length < 2 ? 0 : Math.max(0, Number(globalThis.foundry3dRules.distance({ actor, kind, points, speed })) || 0));
  const sum = (list) => list.reduce((n, p) => n + of(p), 0);
  if (!tail) return sum(parts);
  const before = sum(parts.slice(0, -1)), last = parts.at(-1) || [];
  return tail.map((_, i) => before + of([...last, ...tail.slice(0, i + 1)]));
}

// They want to do something (what = "attack", "use" or, for any other button of the sheet, "button"; itemId as in the
// rules, action = the button: { kind, itemId, ... }). used: [{ what, itemId, action, cost }]
// = what they did this turn. Returns { budget, cost }; throws if it isn't possible any more.
function spend({ ref, what, itemId, action, used, layers, speed }) {
  const T = globalThis.foundry3dTurns;
  const actor = T.actorOf(ref);
  const budget = T.budget(actor, T.kindOf(ref), layers, used, speed);
  const counts = Object.fromEntries(T.left(budget, used).map((c) => [c.id, c]));
  const cost = globalThis.foundry3dRules?.cost?.({ actor, what, itemId, action, used, counts, place: T.placeOf(actor) }) || { attack: { attacks: 1 }, use: { actions: 1 } }[what] || {};
  for (const [id, n] of Object.entries(cost)) {
    const c = counts[id];
    if (!c || c.left === null || !(n > c.left)) continue;
    throw new Error(`${ref.name}: ${c.left > 0 ? "not enough" : "no"} ${c.name.toLowerCase()} left this turn.`);
  }
  return { budget, cost };
}

// What an item changes about turns when it is used: { name, img, turns, what }, or null. Read before it is
// used, as the last one is gone afterwards.
function gift({ from, itemId }) {
  const T = globalThis.foundry3dTurns;
  const item = T.actorOf(from)?.items.get(itemId);
  const change = item?.flags?.foundry3d?.turn;
  if (change?.on !== "use") return null;
  const { on, turns, ...rest } = change;
  const what = Object.fromEntries(Object.entries(rest).filter(([, v]) => T.parse(v)));
  if (!Object.keys(what).length) return null;
  return { name: item.name, img: item.img, turns: Math.max(1, Math.round(Number(turns)) || 1), what };
}

// It worked on these characters: that starts. Returns [{ ref, id }], the effects that were made.
async function give({ gift: { name, img, turns, what }, to }) {
  const T = globalThis.foundry3dTurns;
  const out = [];
  for (const ref of to) {
    const actor = T.actorOf(ref);
    if (!actor) continue;
    const names = Object.fromEntries(T.usual(actor, T.kindOf(ref)).counts.map((c) => [c.id, c.name.toLowerCase()]));
    const text = Object.entries(what).map(([k, v]) => (k === "move" ? `${v} m` : `${v} ${names[k] || k}`)).join(", ");
    const [e] = await actor.createEmbeddedDocuments("ActiveEffect", [{ name: `${name} (${text})`, img, statuses: ["foundry3d-turn"],
      flags: { foundry3d: { turn: what, turns } } }]);
    if (e) out.push({ ref, id: e.id });
  }
  return out;
}

// A turn of theirs is over (ids null), or the fight is (all true), or these effects are taken back (ids).
async function fade({ refs, all = false, ids = null }) {
  const T = globalThis.foundry3dTurns;
  for (const ref of refs) {
    for (const e of [...(T.actorOf(ref)?.effects || [])]) {
      const n = Number(e.flags?.foundry3d?.turns);
      if (!n || (ids && !ids.includes(e.id))) continue;
      if (all || ids || n <= 1) await e.delete();
      else await e.update({ "flags.foundry3d.turns": n - 1 });
    }
  }
}

// No fight is on: whatever one of an earlier evening left behind (the game was closed in it) ends.
async function sweep() {
  const actors = [...game.actors, ...[...game.scenes].flatMap((s) => [...s.tokens].filter((t) => !t.actorLink).map((t) => t.actor))];
  for (const a of actors) for (const e of [...(a?.effects || [])]) if (Number(e.flags?.foundry3d?.turns)) await e.delete();
}

// What the GM set for everybody ("*") and for single scenes, as JSON text in a flag of the bot's user. set: text to keep.
async function rulesKept({ set }) {
  if (set !== undefined) await game.user.setFlag("foundry3d", "turnRules", set);
  return game.user.getFlag("foundry3d", "turnRules") || "{}";
}

// For the GM's window: what is counted, and the usual numbers in words for "character" and "creature".
function usualWords() {
  const T = globalThis.foundry3dTurns;
  const word = (n, text) => text || (n === null || n === undefined ? "no limit" : String(n));
  const of = (kind) => { const u = T.usual(null, kind); return { ...Object.fromEntries(u.speeds.map((s) => [s.key, word(s.n, s.key === "move" ? u.moveText : "")])), ...Object.fromEntries(u.counts.map((c) => [c.id, word(c.n, c.text)])) }; };
  const more = new Map(["character", "creature"].flatMap((k) => T.usual(null, k).speeds.slice(1)).map((s) => [s.key, { id: s.key, name: `${s.name || s.id} (m)`, hint: "How far they get in a turn this way." }]));
  return { counts: [...more.values(), ...T.usual(null, "character").counts.map(({ id, name, hint }) => ({ id, name, hint: hint || "" }))], character: of("character"), creature: of("creature") };
}

// A value the GM typed, or null if it can't be read. Also used outside the page.
const readable = (v) => /^\s*$|^\s*(no limit|unlimited)\s*$|^\s*[+\-x*]?\s*\d+([.,]\d+)?\s*m?\s*$/i.test(String(v ?? ""));

module.exports = { install, read, measure, spend, gift, give, fade, sweep, rulesKept, usualWords, readable };
