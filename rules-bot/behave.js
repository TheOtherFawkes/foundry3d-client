// Creatures that move by themselves (wander, patrol, flee; set on the creature by the GM or by a
// script), and the distances that triggers watch (WHEN player WITHIN 3 OF "Goblin").
//
// A creature's own behaviour is JSON in its token's flag foundry3d.behave, made by clean():
//   { move: "" | "stay" | "follow" | "wander" | "patrol", whom: "" = its owner, or a name, centre: [x, z, y], radius, points: [[x, z, y], ...], back: 0/1,
//     speed, pause, through: 0/1, doors: 0/1 (0 = it opens none: a shut door is a wall to it),
//     flee: { on: 0/1, from: "players" | "anyone" | "groups" | a name, within, speed, seen: 0/1,
//       groups: [ids or names, groups.js], except: 0/1 (from "groups": only from those in them, or from all but those) } }
// One that belongs to a player (Foundry's ownership) follows them unless it was told otherwise: "" is
// "follow" for those, "stay" keeps it where it is.
// Distances are straight lines from middle to middle, in squares (1 = the side of one), height included.
//
// One tick five times a second looks at every creature that has something to do. Only the clients
// know the walls, so the ways they need are asked in lists (client/roam.gd picks the places), and
// all tokens are written to Foundry together: a crowd costs a message, not one per creature.

const Groups = require("./groups.js");

const ASK_AT_ONCE = 10;   // creatures per question to a client
const CALM = 2000;        // ms without anyone near until one that fled goes on
const REPLAN = 500;       // ms between two looks for a better place while it flees
const KEEP = 1.3;         // squares a follower stays behind whom it follows
const SLACK = 0.7;        // and how much farther that one has to be before it goes on
const JUMP = 5;           // whoever is that much farther between two looks was put there: followers go along
const JUMP_NEAR = 12;     // those that were this near
const r2 = (n) => Math.round(n * 100) / 100;
const isNum = (v) => typeof v === "number" && Number.isFinite(v);
const lower = (s) => String(s ?? "").toLowerCase();
const dist = (a, b) => Math.hypot(a.x - b.x, a.z - b.z, (a.y || 0) - (b.y || 0));
const facing = (dx, dz) => r2(Math.atan2(-dx, -dz));

// "Goblin 2" is that one; "Goblin" is whoever is called exactly that, else every "Goblin" with a number.
const base = (name) => lower(name).replace(/ \d+$/, "");
function named(list, name) {
  const low = lower(name);
  const exact = list.filter((o) => lower(o.name) === low);
  return exact.length ? exact : list.filter((o) => base(o.name) === low);
}

// Follows its owner (one that nobody told anything else).
const OWNER = { move: "follow", whom: "" };

// What somebody who follows does now, for creatures (below) and characters nobody is in (bot.js).
// f = what is remembered of it: { led: where the other one was, looked, goal, short }.
// "jump" = it is put there too, "go" = it needs a new way, "" = it goes on as it does.
function follows(f, at, lead, now, walking, keep = KEEP) {
  const was = f.led;
  f.led = { key: lead.key, x: lead.x, y: lead.y || 0, z: lead.z, t: now };
  if (was && was.key === lead.key && now - was.t < 2000 && dist(was, lead) > JUMP && dist(was, at) < JUMP_NEAR) {
    f.goal = null;
    return "jump";
  }
  const far = dist(at, lead);
  if (far <= keep + SLACK || now - (f.looked || 0) < REPLAN) return "";
  const moved = !f.goal || dist(f.goal, lead) > 0.4;
  if (!moved && (walking || now - f.looked < 4 * REPLAN)) return "";
  f.looked = now;
  f.goal = { x: lead.x, y: lead.y || 0, z: lead.z };
  return "go";
}
// How far behind the leader each one stays: a file, so that no two make for the same spot.
function place(sc, leadKey, id) {
  const files = (sc.files ??= new Map());
  for (const [k, l] of files) if (k !== leadKey && l.includes(id)) l[l.indexOf(id)] = "";
  if (!files.has(leadKey)) files.set(leadKey, []);
  const l = files.get(leadKey);
  if (!l.includes(id)) l.includes("") ? (l[l.indexOf("")] = id) : l.push(id);
  return r2(KEEP + 0.7 * l.indexOf(id));
}
// It hurries the more the farther it is behind (squares a second for a way that long).
const pace = (far) => Math.min(8, Math.max(1.2, far * 2));
const wayLength = (from, path) => path.reduce((sum, q, i) => sum + Math.hypot(q[0] - (i ? path[i - 1] : from)[0], q[1] - (i ? path[i - 1] : from)[1]), 0);

const DEFAULTS = { move: "", whom: "", centre: null, radius: 5, points: [], back: 0, speed: 1, pause: 3, through: 0, doors: 1,
  flee: { on: 0, from: "players", within: 5, speed: 3.5, seen: 0, groups: [], except: 0 } };

// What the GM's client sent (all of it, or changes on `was`), made safe. null = does nothing by itself.
function clean(raw, was = null) {
  const src = raw && typeof raw === "object" ? raw : {};
  const old = was || DEFAULTS;
  const n = (v, or, least) => (isNum(v) && v >= least ? v : or);
  const point = (p) => (Array.isArray(p) && isNum(p[0]) && isNum(p[1]) ? [r2(p[0]), r2(p[1]), r2(Math.max(0, isNum(p[2]) ? p[2] : 0))] : null);
  const bit = (v, or) => (v === undefined ? or : v ? 1 : 0);
  const f = src.flee && typeof src.flee === "object" ? src.flee : {};
  return {
    move: ["", "stay", "follow", "wander", "patrol"].includes(src.move) ? src.move : old.move,
    whom: typeof src.whom === "string" ? src.whom.trim() : old.whom || "",
    centre: src.centre === undefined ? old.centre : point(src.centre),
    radius: n(src.radius, old.radius, 0.1),
    points: Array.isArray(src.points) ? src.points.map(point).filter(Boolean) : old.points,
    back: bit(src.back, old.back),
    speed: n(src.speed, old.speed, 0.01),
    pause: n(src.pause, old.pause, 0),
    through: bit(src.through, old.through),
    doors: bit(src.doors, old.doors),
    flee: {
      on: bit(f.on, old.flee.on),
      from: typeof f.from === "string" && f.from.trim() ? f.from.trim() : old.flee.from,
      within: n(f.within, old.flee.within, 0.1),
      speed: n(f.speed, old.flee.speed, 0.01),
      seen: bit(f.seen, old.flee.seen),
      groups: Array.isArray(f.groups) ? f.groups.filter((g) => typeof g === "string" && g) : old.flee.groups,
      except: bit(f.except, old.flee.except),
    },
  };
}
const parse = (text) => {
  try {
    return text ? clean(JSON.parse(text)) : null;
  } catch {
    return null;
  }
};
const opensNone = (text) => typeof text === "string" && text.includes('"doors":0');
const does = (o) => !!o && (!["", "stay"].includes(o.move) || !!o.flee.on);

// on = what this needs from bot.js:
//   isLive(name), inFight(name), playedAt(b) (where whoever plays that creature has it, else null),
//   people(sc) [{ key, userId, name, groups, x, z, y }], groups() (all there are, { id: name }),
//   leader(sc, users, last, of) (where the player among these is whom it follows, { key, x, z, y }, or null;
//   of = which character of theirs it belongs to, followers.js),
//   bring(sc, b, at) (puts it beside there at once), askRoutes(sc, list), write(list) (returns ids that are gone),
//   walk(sc, id, from, path, speed), lockedAt(sc, b, from, path) (index of the point behind the first door it can't go through, else -1),
//   zone(sc, b, x, z), near(sc, trigger, who, that) (a distance trigger goes off), noteSpot(sc, e), tell(sc)
module.exports = (on) => {
  // ---------- Who is where ----------

  // The creatures of a scene as Foundry has them (once a second and after every change).
  function learn(sc, enemies) {
    const here = new Set();
    for (const e of enemies) {
      here.add(e.id);
      let b = sc.beings.get(e.id);
      if (!b) sc.beings.set(e.id, (b = { id: e.id, script: null, flee: null, held: false, why: "", next: 0, i: 0, walk: null }));
      if (e.dead && !b.dead && walking(b)) { // killed on its way: it falls where it is seen, not where it was going
        const at = where(b);
        Object.assign(e, { x: at.x, z: at.z, y: at.y });
      }
      Object.assign(b, { name: e.name, friendly: e.dp === 1, dead: !!e.dead, body: !!e.body, groups: e.gr || [], owners: e.ow || [], of: e.of || "", stuck: e.mv === 0, pace: e.mv || 1, ownTurn: !!e.ot, at: { x: e.x, z: e.z, y: e.y || 0 }, rot: e.rot || 0 });
      if (b.text !== e.bh) {
        b.text = e.bh;
        b.own = parse(e.bh);
      }
    }
    for (const id of [...sc.beings.keys()]) if (!here.has(id)) sc.beings.delete(id);
  }

  // Where a creature is right now: on its way somewhere, where whoever plays it has it, or where it stands.
  function where(b) {
    const played = on.playedAt(b);
    if (played) return played;
    const w = b.walk;
    if (!w) return b.at;
    let left = ((Date.now() - w.began) / 1000) * w.speed;
    let [px, pz, py] = w.from;
    for (const [x, z, y] of w.path) {
      const l = Math.hypot(x - px, z - pz);
      if (left < l) {
        const t = left / l;
        return { x: px + (x - px) * t, z: pz + (z - pz) * t, y: py + ((y || 0) - py) * t, rot: facing(x - px, z - pz) };
      }
      left -= l;
      [px, pz, py] = [x, z, y || 0];
    }
    // (there; Foundry's own word counts again once it can't be from before the walk)
    if (left / w.speed > 2.5) b.walk = null;
    return { x: px, z: pz, y: py };
  }
  // The rest of its way: { from, points, speed }, or null.
  function rest(b) {
    if (!b.walk || Date.now() >= b.walk.ends) return null;
    const at = where(b), w = b.walk;
    let left = ((Date.now() - w.began) / 1000) * w.speed, [px, pz] = w.from, i = 0;
    for (; i < w.path.length - 1; i++) {
      const l = Math.hypot(w.path[i][0] - px, w.path[i][1] - pz);
      if (left < l) break;
      left -= l;
      [px, pz] = w.path[i];
    }
    return { from: [at.x, at.z, at.y || 0], points: w.path.slice(i), speed: w.speed };
  }
  const walking = (b) => !!b.walk && Date.now() < b.walk.ends;

  // A creature was sent along a way, by whomever (bot.js walkEnemy).
  function walks(sc, id, from, path, speed) {
    const b = sc.beings.get(id);
    if (!b) return;
    let far = 0, [px, pz] = from;
    for (const [x, z] of path) { far += Math.hypot(x - px, z - pz); [px, pz] = [x, z]; }
    const now = Date.now();
    b.mine = false;
    b.walk = { from: [from[0], from[1], from[2] || 0], path, speed, began: now, ends: now + (far / speed) * 1000 };
  }

  // It stops where it is.
  async function halt(sc, list) {
    const moved = [];
    for (const b of list) {
      b.job = null;
      b.arrive = null;
      if (!walking(b)) continue;
      const at = where(b);
      const p = [r2(at.x), r2(at.z), r2(at.y)];
      moved.push({ b, p, speed: b.walk.speed, rot: at.rot ?? b.rot });
      b.walk = null;
      b.at = { x: p[0], z: p[1], y: p[2] };
    }
    if (!moved.length) return;
    await on.write(moved.map(({ b, p, rot }) => ({ id: b.id, x: p[0], z: p[1], y: p[2], rot })));
    for (const { b, p, speed } of moved) {
      on.walk(sc, b.id, p, [p], speed);
      b.walk = null;
    }
  }

  // ---------- Commands ----------

  const all = (sc) => [...sc.beings.values()].filter((b) => !b.body);
  const find = (sc, name) => named(all(sc).filter((b) => !b.dead), name);
  // The creatures of a group, or not of it (`sel`: groups.js means).
  const members = (sc, sel) => all(sc).filter((b) => !b.dead && Groups.means(on.groups(), sel, { kind: "enemy", groups: b.groups }));

  // A script line for these creatures: move, patrol, wander or flee (triggers.js).
  function command(sc, list, a) {
    for (const b of list) {
      on.noteSpot(sc, { id: b.id, rot: b.rot, ...where(b) });
      b.held = false;
      b.job = null;
      if (a.op === "flee") {
        b.flee = a.stop ? { on: 0 } : { on: 1, from: a.from, within: a.within, speed: a.speed, seen: a.seen ? 1 : 0, ...(a.sel ? { sel: a.sel } : {}) };
        continue;
      }
      const at = where(b);
      b.script = {
        move: a.op, whom: a.whom || "", points: (a.points || []).map((p) => [p[0], p[1], null]), back: a.pingpong ? 1 : 0, speed: a.speed, pause: a.wait || 0,
        through: a.straight ? 1 : 0, centre: a.of ? [a.of.x, a.of.z, at.y] : [at.x, at.z, at.y], radius: a.within, crowd: list.length > 1,
      };
      b.i = 0;
      b.dir = 1;
      b.arrive = null;
      b.back = null;
      b.next = 0;
      b.again = true; // it leaves the way it is on
    }
    on.tell(sc);
  }

  // HALT: no more of what scripts told them, and they stay until told otherwise.
  function stop(sc, list) {
    for (const b of list) {
      b.script = b.flee = null;
      if (busy(b)) hold(b);
    }
    on.tell(sc);
    return halt(sc, list);
  }

  // It stays where it is put (the GM moved it, or said so) until release().
  function hold(b) {
    b.held = true;
    b.job = b.arrive = b.back = null;
    b.fleeing = false;
  }
  function held(sc, id) {
    const b = sc.beings.get(id);
    if (!b) return false;
    b.walk = null;
    b.job = null;
    // (in a fight the GM leads everybody: afterwards they go on by themselves)
    if (!busy(b) || on.inFight(sc.name)) return false;
    hold(b);
    on.tell(sc);
    return true;
  }
  function release(sc, list) {
    for (const b of list) {
      b.held = false;
      b.next = 0;
    }
    on.tell(sc);
  }

  // The GM gave it another behaviour: what scripts told it no longer counts.
  function changed(sc, list) {
    for (const b of list) {
      b.script = b.flee = b.back = null;
      b.fleeing = false;
      b.i = -1; // the nearest point of its route first
      b.next = 0;
      b.again = true;
    }
    release(sc, list);
    return halt(sc, list.filter((b) => !b.own?.move || b.own.move === "stay"));
  }
  // Whether it opens doors: all else it does goes on, by another way if it has to.
  const opens = (b) => b.own?.doors !== 0;
  function doors(sc, list) {
    for (const b of list) {
      b.again = true;
      b.next = 0;
    }
    on.tell(sc);
    return shut(sc);
  }
  // A door was shut: whoever can't open it and has it before them stops, and looks for another way.
  function shut(sc) {
    const list = [...sc.beings.values()].filter((b) => {
      const r = !opens(b) && !on.playedAt(b) && rest(b);
      return r && !(b.mine && mainOf(b)?.through) && on.lockedAt(sc, b, r.from, r.points) >= 0;
    });
    for (const b of list) {
      b.again = true;
      b.next = 0;
    }
    return halt(sc, list);
  }

  // The GM put it somewhere else: the area it wanders in goes along. Returns what to keep of it.
  function moved(sc, id, at) {
    const b = sc.beings.get(id);
    if (!b) return null;
    if (b.own && !on.inFight(sc.name)) b.own = { ...b.own, centre: [r2(at.x), r2(at.z), r2(at.y || 0)] };
    held(sc, id);
    put(sc, id, at);
    return b.own;
  }

  // It was put somewhere else at once (teleported, put back).
  function put(sc, id, at) {
    const b = sc.beings.get(id);
    if (!b) return;
    b.walk = b.job = b.arrive = b.back = null;
    b.fleeing = false;
    b.next = 0;
    b.at = b.putAt = { x: at.x, z: at.z, y: at.y || 0 };
    b.puts = (b.puts || 0) + 1;
  }

  // The scene starts anew: only what the creatures have of their own goes on.
  function reset(sc) {
    const sent = [...sc.beings.values()].filter((b) => b.script || b.flee || b.back);
    for (const b of sc.beings.values()) {
      Object.assign(b, { script: null, flee: null, held: false, job: null, arrive: null, back: null, fleeing: false, next: 0, i: -1, why: "" });
    }
    sc.near.clear();
    return halt(sc, sent).catch(() => {});
  }

  // Everybody stops where they are, for a fight (`ready` = the fight is on, or isn't after all).
  async function pause(sc) {
    sc.pausing = true;
    await halt(sc, [...sc.beings.values()].filter((b) => busy(b)));
  }

  const ownsUp = (b) => !b.idle && b.owners?.length > 0 && !b.own?.move; // a player's: it follows
  const busy = (b) => !!b.script || !b.idle && (!!b.flee?.on || does(b.own)) || ownsUp(b);
  const mainOf = (b) => {
    if (b.script || b.idle) return b.script;
    if (!b.own?.move) return ownsUp(b) ? OWNER : null;
    if (b.own.move === "stay") return null;
    if (!b.own.centre) b.own.centre = [b.at.x, b.at.z, b.at.y];
    return b.own;
  };
  const fleeOf = (b) => { const f = b.flee || (!b.idle && b.own?.flee); return f?.on ? f : null; };

  // It follows somebody now (not one that was told to stay, or that somebody plays).
  const isFollowing = (b) => !b.dead && !b.body && !b.held && mainOf(b)?.move === "follow" && !on.playedAt(b);
  // Whom it follows: { key, x, z, y }, or null (not here).
  function leaderOf(sc, b, whom, people) {
    if (!whom) return on.leader(sc, b.owners || [], b.lead, b.of);
    const at = where(b);
    const list = named(people.concat(all(sc).filter((o) => o !== b && !o.dead).map((o) => ({ key: "e:" + o.id, id: o.id, name: o.name, ...where(o) }))), whom);
    return list.sort((x, y) => dist(x, at) - dist(y, at))[0] || null;
  }
  // Whoever it follows is the party's affair on a road (travel.js).
  const taken = (b) => !!b.idle || busy(b) && !(isFollowing(b) && !fleeOf(b));

  // ---------- The tick ----------

  function tick(sc) {
    if (!on.isLive(sc.name)) return;
    const now = Date.now();
    if (on.inFight(sc.name)) sc.pausing = false;
    const people = on.people(sc);
    watch(sc, people);
    if ((sc.calm || 0) > now) return; // a scene was just added or moved (joins.js): the clients, who find the ways, build it first
    const fight = on.inFight(sc.name) || sc.pausing;
    const asks = [];
    let told = false;
    for (const b of sc.beings.values()) {
      b.idle = on.idle(sc, b); // it does nothing by itself, only what a script tells it
      if (b.mine) {
        step(sc, b);
        b.mine = walking(b);
      }
      if (!busy(b) && !b.back) {
        if (b.doing) { b.doing = b.why = ""; told = true; }
        continue;
      }
      const was = b.doing;
      think(sc, b, now, fight, people, asks);
      const main = mainOf(b);
      b.doing = b.why || (b.fleeing ? (b.cornered ? "cornered" : "flee") : b.back ? "back" : main?.move === "follow" ? (b.lone ? "alone" : b.short ? "cut off" : "follow") : main ? main.move : "ready");
      if (b.doing !== was) told = true;
    }
    for (let i = 0; i < asks.length; i += ASK_AT_ONCE) {
      go(sc, asks.slice(i, i + ASK_AT_ONCE)).catch((e) => console.warn("Creatures could not go on: " + e.message));
    }
    if (told) on.tell(sc);
  }

  // Zones it walks through, every quarter of a square.
  function step(sc, b) {
    const at = where(b), last = b.zoneAt || at;
    const n = Math.min(400, Math.max(1, Math.ceil(Math.hypot(at.x - last.x, at.z - last.z) / 0.25)));
    for (let k = 1; k <= n; k++) on.zone(sc, b, last.x + ((at.x - last.x) * k) / n, last.z + ((at.z - last.z) * k) / n, last.y + ((at.y - last.y) * k) / n);
    b.zoneAt = at;
  }

  function think(sc, b, now, fight, people, asks) {
    const main = mainOf(b), flee = fleeOf(b);
    const cutscene = b.script?.move === "move"; // MOVE goes on in a fight, and whoever is near
    const why = b.dead ? "dead" : on.playedAt(b) ? "played" : b.held ? "held" : fight && !cutscene ? "fight" : b.stuck && !cutscene ? "stuck" : "";
    if (why) {
      if (b.why !== why && ["fight", "dead", "stuck"].includes(why)) halt(sc, [b]).catch(() => {});
      b.why = why;
      b.job = b.arrive = null;
      b.fleeing = false;
      return;
    }
    if (b.why) {
      b.why = "";
      b.next = now;
    }
    if (b.job) return; // its way is being worked out
    const threats = flee && !cutscene ? near(sc, b, flee, people) : [];
    const ask = (what) => {
      b.job = {};
      asks.push({ b, job: b.job, ...what });
    };
    if (threats.length && !(flee.seen && b.unseen > now)) {
      const end = walking(b) && b.runs && b.walk.path.at(-1);
      const good = end && threats.every((t) => dist(t, { x: end[0], z: end[1], y: end[2] }) > flee.within);
      if (now - (b.looked || 0) < (good && b.fleeing ? 3 * REPLAN : REPLAN)) return;
      b.looked = now;
      return ask({ flee, threats });
    }
    if (b.fleeing) {
      if (walking(b)) return;
      b.calm = b.calm || now;
      if (now - b.calm < CALM) return;
      b.fleeing = b.cornered = false;
      b.next = now;
    }
    const keep = (p) => !!flee && near(sc, { ...b, at: p, walk: null, id: "" }, { ...flee, within: flee.within + 0.5 }, people, b).length > 0;
    if (main?.move === "follow") {
      if (b.again && walking(b)) halt(sc, [b]).catch(() => {});
      b.again = false;
      b.arrive = b.back = null;
      if (sc.trip?.on && sc.trip.pets.has(b.id)) return;
      const lead = leaderOf(sc, b, main.whom, people);
      b.lone = !lead;
      if (!lead || now < b.next || keep(lead)) return;
      const f = (b.after = b.after || {});
      b.keep = place(sc, lead.key, b.id);
      const what = follows(f, where(b), lead, now, walking(b), b.keep);
      if (what === "jump") on.bring(sc, b, lead);
      if (what === "go") ask({ follow: [r2(lead.x), r2(lead.z), r2(lead.y || 0)], lead: lead.key, what: "follow", pause: 0, through: main.through });
      return;
    }
    if (b.again) {
      b.again = false;
      b.arrive = null;
    } else if (walking(b)) return;
    if (b.arrive) { // there
      const done = b.arrive;
      b.arrive = null;
      b.next = now + done.pause * 1000;
      if (done.what === "move") {
        b.script = null;
        b.i = -1;
      }
      if (done.what === "back") b.back = null;
      if (done.what === "patrol" && main) {
        const n = main.points.length;
        if (main.back) {
          if (b.i + (b.dir || 1) >= n || b.i + (b.dir || 1) < 0) b.dir = -(b.dir || 1);
          b.i += b.dir || 1;
        } else b.i = (b.i + 1) % n;
      }
      return;
    }
    if (now < b.next) return;
    if (!main) {
      if (b.back && !keep(b.back)) ask({ to: [b.back.x, b.back.z, b.back.y], what: "back", speed: b.own?.speed || 1.5, pause: 0 });
      return;
    }
    if (main.move === "wander") return ask({ wander: main.centre, radius: main.radius, away: flee ? near(sc, b, { ...flee, within: flee.within + 2 * main.radius + dist(where(b), { x: main.centre[0], z: main.centre[1], y: main.centre[2] }) }, people) : [],
      within: flee ? flee.within : 0, what: "wander", speed: main.speed, pause: main.pause * (0.5 + Math.random()), through: main.through });
    if (!main.points.length) return;
    if (b.i < 0 || b.i >= main.points.length) {
      const at = where(b);
      const far = main.points.map((p) => dist(at, { x: p[0], z: p[1], y: p[2] ?? at.y }));
      b.i = far.indexOf(Math.min(...far));
    }
    const p = main.points[b.i];
    if (keep({ x: p[0], z: p[1], y: p[2] ?? b.at.y })) return; // it waits until they are gone
    ask({ to: p, what: main.move, speed: main.speed, pause: main.pause, through: main.through, crowd: main.crowd });
  }

  // Whom it runs from, of those within that distance of it.
  function near(sc, b, flee, people, self = b) {
    const at = where(b);
    const from = lower(flee.from);
    let list = people;
    // (no group picked yet: from nobody)
    const sel = flee.sel || (from === "groups" ? { groups: flee.groups, not: !!flee.except } : null);
    if (sel) list = Groups.ids(on.groups(), sel.groups).length ? pick(movers(sc, people).filter((o) => o.id !== self.id), sel) : [];
    else if (!["players", "player"].includes(from)) {
      const others = all(sc).filter((o) => o.id !== self.id && !o.dead).map((o) => ({ name: o.name, ...where(o) }));
      // (anyone: not its own kind, or a herd would run apart)
      list = from === "anyone" ? people.concat(others.filter((o) => base(o.name) !== base(self.name))) : named(people.concat(others), flee.from);
    }
    return list.filter((o) => dist(o, at) <= flee.within);
  }

  // Asks for the ways and sends them off.
  async function go(sc, asks) {
    const answers = new Map();
    const pt = (o) => [r2(o.x), r2(o.z), r2(o.y || 0)];
    const list = [];
    for (const a of asks) {
      const run = a.flee ? { flee: a.threats.map(pt), within: a.flee.within, seen: a.flee.seen } : null;
      if (mainOf(a.b)?.through || a.through) answers.set(a.b.id, straight(a));
      else list.push({ id: a.b.id, ...(opens(a.b) ? {} : { nd: 1 }), ...(run || (a.follow ? { follow: a.follow, lead: a.lead, keep: a.b.keep } : a.wander ? { wander: a.wander, radius: a.radius, away: a.away.map(pt), within: a.within } : { to: a.to, crowd: a.crowd ? 1 : 0 })) });
    }
    if (list.length) for (const r of (await on.askRoutes(sc, list)) || []) answers.set(String(r.id), r);
    const now = Date.now();
    const off = [];
    for (const a of asks) {
      const { b, job } = a;
      if (b.job !== job) continue; // something else came up meanwhile
      const r = answers.get(b.id);
      if (!r || r.dead || !r.start) { // nobody shows the scene, or it is gone
        b.job = null;
        b.next = now + 1000;
        continue;
      }
      if (a.flee && r.unseen) {
        b.job = null;
        b.unseen = now + REPLAN;
        continue;
      }
      if (a.flee) {
        if (!mainOf(b) && !b.back) b.back = { ...where(b) };
        b.fleeing = true;
        b.calm = 0;
        b.arrive = null;
      }
      let path = r.points;
      if (!a.through) {
        const cut = on.lockedAt(sc, b, r.start, path);
        if (cut >= 0) path = path.slice(0, cut);
      }
      b.cornered = !!a.flee && !path.length;
      if (a.follow) {
        b.short = !!r.short || (!path.length && dist(where(b), { x: a.follow[0], z: a.follow[1], y: a.follow[2] }) > 2 * b.keep);
        a.speed = pace(wayLength(r.start, path));
        if (wayLength(r.start, path) < 0.2) path = [];
      }
      if (!path.length) {
        b.job = null;
        if (!a.flee && !a.follow) b.arrive = { what: a.what, pause: Math.max(0.5, a.pause) };
        continue;
      }
      off.push({ a, b, job, path, from: r.start, puts: b.puts });
    }
    if (!off.length) return;
    let gone = [];
    try {
      const ends = (list) => list.map(({ b, path, from }) => {
        const [x, z, y] = path.at(-1), [px, pz] = path.at(-2) || from;
        return { id: b.id, x, z, y, rot: facing(x - px, z - pz) };
      });
      on.writeSoon(ends(off.filter((o) => o.a.follow))); // (theirs changes twice a second)
      const rest = ends(off.filter((o) => !o.a.follow));
      if (rest.length) gone = await on.write(rest);
    } catch (e) {
      for (const { b, job } of off) if (b.job === job) { b.job = null; b.next = Date.now() + 1000; }
      throw e;
    }
    for (const { a, b, job, path, from, puts } of off) {
      if (gone.includes(b.id)) { sc.beings.delete(b.id); continue; }
      if (b.job !== job) { // stopped while Foundry was writing: it stays where it is seen
        const p = b.puts !== puts ? b.putAt : { x: from[0], z: from[1], y: from[2] || 0 };
        if (!b.walk) on.write([{ id: b.id, ...p, rot: b.rot }]).catch(() => {});
        continue;
      }
      b.job = null;
      const [x, z, y] = path.at(-1);
      b.at = { x, z, y };
      on.walk(sc, b.id, from, path, (a.flee ? a.flee.speed : a.speed) * (b.pace || 1));
      b.mine = true;
      b.runs = !!a.flee;
      b.zoneAt = { x: from[0], z: from[1], y: from[2] ?? y };
      b.arrive = a.flee || a.follow ? null : { what: a.what, pause: a.pause };
    }
  }

  // Through everything: nobody has to be asked.
  function straight(a) {
    const at = where(a.b);
    const start = [r2(at.x), r2(at.z), r2(at.y || 0)];
    let to;
    if (a.flee) {
      let dx = 0, dz = 0;
      for (const t of a.threats) {
        const d = Math.max(0.1, dist(t, at));
        dx += (at.x - t.x) / d / d;
        dz += (at.z - t.z) / d / d;
      }
      const l = Math.hypot(dx, dz), turn = Math.random() * 2 * Math.PI, far = a.flee.within + 1;
      to = l > 0.001 ? [at.x + (dx / l) * far, at.z + (dz / l) * far, at.y] : [at.x + Math.cos(turn) * far, at.z + Math.sin(turn) * far, at.y];
    } else if (a.follow) {
      const d = Math.hypot(a.follow[0] - at.x, a.follow[1] - at.z), t = d > a.b.keep ? 1 - a.b.keep / d : 0;
      to = [at.x + (a.follow[0] - at.x) * t, at.z + (a.follow[1] - at.z) * t, a.follow[2]];
    } else if (a.wander) {
      const turn = Math.random() * 2 * Math.PI, far = Math.sqrt(Math.random()) * a.radius;
      to = [a.wander[0] + Math.cos(turn) * far, a.wander[1] + Math.sin(turn) * far, a.wander[2]];
      if (a.away.some((t) => dist(t, { x: to[0], z: to[1], y: to[2] }) < a.within)) return { start, points: [] };
    } else to = a.to;
    return { start, points: [[r2(to[0]), r2(to[1]), r2(to[2] ?? at.y ?? 0)]] };
  }

  // ---------- Distances ----------

  const pick = (list, who) => (who.groups ? list.filter((o) => Groups.means(on.groups(), who, o)) : who.name ? named(list, who.name) : who.kind === "player" ? list.filter((o) => o.kind === "player")
    : who.kind === "enemy" ? list.filter((o) => o.kind === "enemy") : list);

  // Everybody and everything a distance can be measured to: characters and creatures that aren't
  // dead, named objects, checkpoints.
  const movers = (sc, people) => people.map((p) => ({ ...p, kind: "player" }))
    .concat(all(sc).filter((b) => !b.dead).map((b) => ({ key: "e:" + b.id, id: b.id, name: b.name, groups: b.groups, kind: "enemy", ...where(b) })));
  const targets = (sc, list, of) => {
    if (of.groups) return pick(list, of);
    const out = named(list, of.name);
    return out.length ? out : named(on.places(sc), of.name);
  };

  // WHEN ... WITHIN / BEYOND: looks who crossed the line since the last time. Whoever is seen
  // for the first time (they joined, were placed or teleported) doesn't set anything off yet.
  function watch(sc, people) {
    const list = sc.logic.triggers.filter((t) => t.program.near);
    if (!list.length) return;
    const everybody = movers(sc, people);
    for (const t of list) {
      const { d, of } = t.program.near;
      const beyond = t.program.on === "beyond";
      const before = sc.near.get(t.id) || new Map(), now = new Map();
      const to = targets(sc, everybody, of);
      const hits = [];
      for (const w of pick(everybody, t.program.who)) {
        const far = to.filter((o) => o.key !== w.key).map((o) => ({ o, d: dist(o, w) }));
        if (!far.length) continue;
        if (beyond) { // farther than that from all of them; that = the nearest
          const least = far.reduce((a, b) => (b.d < a.d ? b : a));
          now.set(w.key, least.d <= d);
          if (before.get(w.key) === true && least.d > d) hits.push([w, least.o]);
        } else {
          for (const { o, d: f } of far) {
            const pair = w.key + "|" + o.key;
            now.set(pair, f <= d);
            if (before.get(pair) === false && f <= d) hits.push([w, o]);
          }
        }
      }
      sc.near.set(t.id, now);
      for (const [w, o] of hits) on.near(sc, t, w, o);
    }
  }

  // They were put somewhere else: that sets nothing off.
  function forget(sc, key) {
    for (const m of sc.near.values()) for (const k of [...m.keys()]) if (k.split("|").includes(key)) m.delete(k);
  }

  // IF [who] WITHIN / BEYOND d OF target; null = there is nobody to measure.
  function check(sc, c, who, that) {
    const everybody = movers(sc, on.people(sc));
    const from = c.who ? pick(everybody, c.who) : everybody.filter((o) => o.key === who);
    const to = c.of.that ? everybody.concat(on.places(sc)).filter((o) => o.key === that?.key) : targets(sc, everybody, c.of);
    const far = from.map((w) => Math.min(...to.filter((o) => o.key !== w.key).map((o) => dist(o, w)))).filter(Number.isFinite);
    return far.length ? far.some((f) => (c.beyond ? f > c.d : f <= c.d)) : null;
  }

  // For the GM's Selection window.
  const state = (b) => ({ ...(b.owners?.length ? { owned: 1 } : {}), id: b.id, own: b.own, doing: busy(b) || b.back ? b.doing || b.why || "" : "", script: !!b.script || !!b.flee });

  return { learn, where, rest, walks, put, halt, command, stop, held, release, changed, moved, reset, pause, tick, forget, check, find, members, opens, doors, shut, state, busy, taken, isFollowing };
};
Object.assign(module.exports, { clean, opensNone, does, named, follows, pace, wayLength, place });
