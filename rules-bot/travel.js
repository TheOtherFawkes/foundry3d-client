// The party walks along the road of a travel scene (client/road.gd: along x = 0, towards -Z).
//
// The bot only says where the middle of the group is: at z = -s, s growing by v a second. Every
// client walks its own character there and lets it drift within the group; here the ones nobody
// is in are taken along, and the friendly creatures that stood near the party when it set off.
// Whatever else stands beside the road stays where it is.
//
// sc.trip = { on, s, at: when the middle was at s, v, base: the scene's own speed, told,
//   pets: creature id -> { x, z (from the middle), puts }, spots: character key -> last place written }

const TELL = 5000;    // ms between two messages about where the middle is
const BESIDE = 0.5;   // squares beside the path that still count as on it (client/road.gd)
const NEAR = 12;      // squares: friendly creatures this near to the middle come along
const LEG = 20;       // seconds a creature is sent ahead at a time
const r2 = (n) => Math.round(n * 100) / 100;

// The road of a scene file, made safe (pal, num as in bot.js cleanScene). Without one: undefined.
function clean(t, pal, num, kind) {
  if (!t || typeof t !== "object" || Array.isArray(t)) return undefined;
  const least = (v, or) => (num(v) ? Math.max(0, r2(v)) : or);
  const often = (v) => Math.max(0, Math.round(v * 1000) / 1000);
  return {
    on: t.on ? 1 : 0, path: pal(t.path), w: least(t.w, 3), v: least(t.v, 1.2), spread: least(t.spread, 4),
    dens: least(t.dens, 5), reach: least(t.reach, 25), seed: num(t.seed) ? Math.trunc(t.seed) : 1,
    clutter: (Array.isArray(t.clutter) ? t.clutter : [])
      .filter((e) => Array.isArray(e) && typeof e[0] === "string" && num(e[1]) && Array.isArray(e[2]))
      .map((e) => [e[0].slice(0, 300), often(e[1]), e[2].filter((k) => Array.isArray(k) && typeof k[0] === "string" && kind(k[0]) && num(k[1])).map((k) => [k[0], often(k[1])])]),
  };
}

// Runs in Foundry's page: whether players may set off as well, for the whole world (on the bot's user).
async function playersMay({ set }) {
  if (typeof set === "boolean") await game.user.setFlag("foundry3d", "playersSetOff", set);
  return !!game.user.getFlag("foundry3d", "playersSetOff");
}

// on = what this needs from bot.js: send(data), foundry(fn, arg), scenes() (all that are open), walkers(sc) [{ key, s, alone: nobody is in it }] (alive, in the scene),
//   follows(sc, b): it goes with a player, or one plays it, put(sc, key or null, creature id or null, at) puts them there at once,
//   step(sc, key, s, points, write), playedAt(b), behave, walk(sc, id, from, path, speed), write(list)
module.exports = (on) => {
  const road = (sc) => (sc.scene?.travel?.on ? sc.scene.travel : null);
  const middle = (sc) => (sc.trip ? sc.trip.s + (sc.trip.on ? (sc.trip.v * (Date.now() - sc.trip.at)) / 1000 : 0) : 0);
  let may = false; // players too
  const message = (to, sc) => ({ to, type: "travel", scene: sc.name, p: may ? 1 : 0, on: !!sc.trip?.on, s: r2(middle(sc)), v: sc.trip?.v ?? road(sc)?.v ?? 0 });

  // Place number i in the group, two abreast from its front on: [x, z from the middle].
  function place(sc, i) {
    const t = road(sc) || { w: 3, spread: 4 };
    const row = i >> 1, rows = Math.max(1, Math.floor((2 * t.spread) / 1.2) + 1);
    return [(i % 2 ? 1 : -1) * Math.min(t.w / 4, 1), Math.min(t.spread, 0.6) * -1 + (row % rows) * 1.2 - (row >= rows ? 0.6 : 0)];
  }
  // Where somebody who comes to the scene joins the group, or null (it has never set off).
  function beside(sc, i) {
    if (!sc.trip || !road(sc)) return null;
    const [x, z] = place(sc, i);
    return { x: r2(x), z: r2(z - middle(sc)), y: 0 };
  }

  function rebase(sc) {
    sc.trip.s = middle(sc);
    sc.trip.at = Date.now();
  }

  // Brings everybody to the group, wherever they ran: whoever is with it already stays where they are, the others
  // get a free place on the road beside them. It is where those on the road are, or else where most are.
  function gather(sc) {
    const t = road(sc), trip = sc.trip, half = t.w / 2 + BESIDE;
    const list = on.walkers(sc).map(({ key, s }) => ({ key, at: s.at || s.position }));
    const onIt = list.filter((o) => Math.abs(o.at.x) <= half);
    // (the one in the middle: a straggler doesn't pull everybody back)
    const z = (onIt.length ? onIt : list).map((o) => o.at.z).sort((a, b) => a - b);
    if (z.length) trip.s = -z[z.length >> 1];
    for (const b of sc.beings.values()) if (on.follows(sc, b)) list.push({ id: b.id, at: on.behave.where(b), far: !on.playedAt(b) }); // (one that follows may be beside the road)
    const with_ = (o) => (o.far ? Math.hypot(o.at.x, o.at.z + trip.s) <= NEAR : Math.abs(o.at.x) <= half && Math.abs(o.at.z + trip.s) <= t.spread + 0.5);
    const taken = list.filter(with_).map((o) => [o.at.x, o.at.z + trip.s]);
    let i = 0;
    const done = list.filter((o) => !with_(o)).map((o) => {
      let to = place(sc, i++);
      const last = i + 2 * list.length;
      while (i < last && taken.some((p) => Math.hypot(p[0] - to[0], p[1] - to[1]) < 0.8)) to = place(sc, i++);
      taken.push(to);
      return on.put(sc, o.key || null, o.id || null, { x: r2(to[0]), z: r2(to[1] - trip.s), y: 0 });
    });
    return Promise.all(done).catch((e) => console.warn("Not everybody could be brought to the road: " + e.message));
  }

  // The party sets off (everybody comes to the road first), goes at another speed, or stops.
  async function set(sc, want, v) {
    const t = road(sc);
    if (want && !t) throw new Error("This scene has no road: tick Travel scene in the World window first.");
    if (!sc.trip) sc.trip = { on: false, s: 0, at: Date.now(), v: t?.v ?? 0, base: t?.v ?? 0, told: 0, pets: new Map(), spots: new Map() };
    const trip = sc.trip, was = trip.on;
    let here = null;
    rebase(sc);
    if (Number.isFinite(v) && v >= 0) trip.v = v;
    trip.on = !!want;
    if (trip.on && !was) {
      here = gather(sc);
      trip.pets = new Map();
      for (const b of sc.beings.values()) join(sc, b);
    }
    tell(sc);
    if (!trip.on && was) await halt(sc);
    else legs(sc, true);
    await here;
  }

  function join(sc, b) {
    if (b.dead || b.body || !(b.friendly || b.owners?.length) || on.behave.taken(b) || on.playedAt(b)) return sc.trip.pets.delete(b.id);
    const at = on.behave.where(b), z = at.z + middle(sc);
    if (Math.hypot(at.x, z) > NEAR) return sc.trip.pets.delete(b.id);
    sc.trip.pets.set(b.id, { x: at.x, z, puts: b.puts });
  }

  function tell(sc) {
    sc.trip.told = Date.now();
    on.send(message("all", sc));
  }

  // Everybody the bot walks stops where they are.
  async function halt(sc) {
    const list = [...sc.trip.pets.keys()].map((id) => sc.beings.get(id)).filter((b) => b && !on.behave.taken(b));
    for (const { key, s, alone } of on.walkers(sc)) if (alone && sc.trip.spots.has(key)) on.step(sc, key, s, [], true);
    sc.trip.spots.clear();
    await on.behave.halt(sc, list);
  }

  // Sends the creatures on; anew: also those still on their way.
  function legs(sc, anew = false) {
    const trip = sc.trip;
    if (!trip.on || !(trip.v > 0)) return anew ? on.behave.halt(sc, [...trip.pets.keys()].map((id) => sc.beings.get(id)).filter(Boolean)).catch(() => {}) : undefined;
    const now = Date.now(), off = [];
    for (const [id, p] of [...trip.pets]) {
      const b = sc.beings.get(id);
      if (!b || b.dead || on.behave.taken(b) || on.playedAt(b)) { trip.pets.delete(id); continue; }
      if (b.puts !== p.puts) { join(sc, b); continue; } // the GM put it elsewhere: its new place in the group, or it stays there
      if (!anew && b.walk && b.walk.ends - now > 4000) continue;
      const at = on.behave.where(b);
      const to = [r2(p.x), r2(p.z - middle(sc) - trip.v * LEG), 0];
      const speed = Math.hypot(to[0] - at.x, to[1] - at.z) / LEG;
      if (speed < 0.01) continue;
      off.push({ b, from: [r2(at.x), r2(at.z), r2(at.y || 0)], to, speed: Math.min(speed, 4 * trip.v + 4) });
    }
    if (!off.length) return;
    for (const o of off) on.walk(sc, o.b.id, o.from, [o.to], o.speed);
    on.write(off.map((o) => ({ id: o.b.id, x: o.to[0], z: o.to[1], y: 0, rot: 0 }))).catch((e) => console.warn("Creatures could not go along: " + e.message));
  }

  function tick(sc) {
    const trip = sc.trip, t = road(sc);
    if (!!t !== !!sc.hadRoad) {
      sc.hadRoad = !!t;
      if (t) on.send(message("all", sc));
    }
    if (!trip) return;
    if (t && t.v !== trip.base) { // the GM changed the scene's own speed
      rebase(sc);
      trip.v = trip.base = t.v;
      tell(sc);
      if (trip.on) legs(sc, true);
    }
    if (!trip.on) return;
    if (!t) { // no road any more
      set(sc, false).catch((e) => console.warn("Could not stop the trip: " + e.message));
      return;
    }
    const now = Date.now();
    if (now - trip.told >= TELL) tell(sc);
    legs(sc);
    // Characters nobody is in.
    const dt = Math.min(1, (now - (trip.ticked || now)) / 1000);
    trip.ticked = now;
    if (dt <= 0) return;
    on.walkers(sc).forEach(({ key, s, alone }, i) => {
      if (!alone) return trip.spots.delete(key);
      const at = s.at || s.position, [px, pz] = place(sc, i);
      let had = trip.spots.get(key);
      if (!had) trip.spots.set(key, (had = { wrote: 0 }));
      // To its place, which has moved on; one that fell behind catches up, one ahead waits.
      const gap = at.z - (pz - middle(sc)), side = px - at.x;
      const go = gap > 80 ? gap : Math.max(0, Math.min(gap, (trip.v + Math.max(3, gap / 8)) * dt));
      const over = Math.sign(side) * Math.min(Math.abs(side), 0.6 * dt);
      const n = Math.max(1, Math.round(dt * 10)), points = [];
      for (let k = 1; k <= n; k++) points.push([r2(at.x + (over * k) / n), r2(at.z - (go * k) / n), 0, r2(at.y || 0)]);
      const write = now - had.wrote >= 1000;
      if (write) had.wrote = now;
      on.step(sc, key, s, points, write);
    });
  }

  // The GM lets players set off as well, or not any more. Without a value: as it was kept.
  async function players(set) {
    may = await on.foundry(playersMay, { set });
    for (const sc of on.scenes()) if (road(sc)) on.send(message("all", sc));
  }

  return { players, playersMay: () => may, set, tick, message, beside, place, road, middle };
};
module.exports.clean = clean;
