// Vehicles and mounts: a creature with the token flag foundry3d.ride = { m "haul" (it has to be pulled) or
// "self" (it goes by itself), r 1 = rideable, n seats, s squares a second, h height of the seats,
// c what it can carry (0 = by the rules module; more only shows a warning),
// f 1 = a character needs both hands free to pull it }.
// Riders (flag foundry3d.riders = their keys "p:<user or actor id>" / "e:<token id>", in the order they got
// on): the first one that somebody plays drives, and the vehicle is then wherever they walk, with everybody
// else on it. Without a driver it is a creature like any other (behave.js, the GM's orders), with its riders.
// One that has to be pulled does nothing by itself and nobody drives it. Anybody can pull it, however heavy
// (flag foundry3d.hauler = { k: their key, g: squares from them to its middle }), a vehicle that others pull
// too. It follows in their tracks, so it gets through every door they get through. Clients work out the same
// for what they show (riding.gd).
const SPEED = 6; // squares a second with a driver, unless the GM says otherwise
const GONE = 5000; // ms a rider may be nowhere to be found (on the way to the next scene) before the seat is free
const GAP = 1.2, JUMP = 4; // squares behind whoever pulls it; further than JUMP at once = they were put elsewhere
const r2 = (n) => Math.round(n * 100) / 100;
const flat = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);

// raw = what changes ({ off: true } = no vehicle any more).
function clean(raw, was = null) {
  if (!raw || typeof raw !== "object" || raw.off) return null;
  const o = { ...was, ...raw };
  const num = (v, least, or) => (Number.isFinite(Number(v)) && Number(v) >= least ? r2(Number(v)) : or);
  const n = Math.floor(num(o.n, 0, 0));
  if (o.m === undefined && o.r === undefined && !n) return null;
  const haul = o.m === "haul";
  return {
    m: haul ? "haul" : "self", r: (o.r === undefined ? n > 0 : o.r) ? 1 : 0, n: Math.max(1, n),
    s: num(o.s, haul ? 0 : 0.01, haul ? 0 : SPEED), // pulled: 0 = as fast as whoever pulls it
    h: num(o.h, 0, 0), // 0 = worked out from the model
    c: num(o.c, 0, 0),
    f: o.f === undefined || o.f ? 1 : 0,
  };
}

// One step of a vehicle in the tracks of whoever pulls it, who is at `to` now. v: { at, trail, gap }.
function tow(v, to) {
  const trail = (v.trail ??= []), end = trail.at(-1) || v.at;
  if (flat(end, to) > JUMP || flat(v.at, to) > v.gap + 3 * JUMP) {
    const a = to.rot || 0;
    trail.length = 0;
    v.at = { x: to.x + Math.sin(a) * v.gap, z: to.z + Math.cos(a) * v.gap, y: to.y || 0, rot: a };
    return true;
  }
  // Back over their own tracks: what lies between is not walked twice.
  const again = trail.findIndex((p) => flat(p, to) < 0.3 && Math.abs(p.y - (to.y || 0)) < 0.5);
  if (again >= 0) trail.length = again + 1;
  if (flat(trail.at(-1) || v.at, to) >= 0.1) trail.push({ x: to.x, z: to.z, y: to.y || 0 });
  let { x, z, y, rot } = v.at;
  while (trail.length && Math.hypot(to.x - x, to.z - z) > v.gap) {
    const p = trail[0], l = Math.hypot(p.x - x, p.z - z), step = Math.min(0.05, l);
    if (l > 0.02) rot = Math.atan2(x - p.x, z - p.z);
    y += (p.y - y) * (l > 0.001 ? step / l : 1);
    x += l > 0.001 ? ((p.x - x) * step) / l : 0;
    z += l > 0.001 ? ((p.z - z) * step) / l : 0;
    if (l - step < 0.001) trail.shift();
  }
  v.at = { x, z, y, rot };
}

// on = { place(sc, key) (where that one is, { x, z, y, rot }, or null = not here or dead), playedBy(sc, key) (user id or ""),
//   set(sc, key, at) (its place from now on; nothing is sent), write(list) (tokens), save(id, keys), hook(id, { k, g } or null) (who pulls it, for Foundry), changed(sc), zone(sc, key, x, z, y),
//   who(sc, key) (what stays the same of them: their actor's or token's id), seats(id, seats) (for Foundry) }
module.exports = (on) => {
  const all = (sc) => (sc.rides ??= new Map()); // vehicle id -> { id, m, r, n, s, h, f, keys, gone: Map, driver, at, by, gap, trail }

  // The vehicles as Foundry has them; who is on them is ours once we have read it.
  function learn(sc, enemies) {
    const seen = new Set();
    for (const e of enemies) {
      const ride = e.dead ? null : clean(e.ride);
      const v = all(sc).get(e.id);
      if (ride) {
        seen.add(e.id);
        if (v) Object.assign(v, ride);
        else all(sc).set(e.id, { id: e.id, ...ride, keys: Array.isArray(e.on) ? e.on.map(String) : [], gone: new Map(), driver: "", at: null, text: "",
          by: String(e.hl?.k || ""), gap: Number(e.hl?.g) || GAP, trail: [], seats: { ...e.seats } });
        const now = all(sc).get(e.id);
        if (now.by && now.m !== "haul") unhook(sc, e.id);
        if (!now.r) for (const k of [...now.keys]) getOff(sc, k);
      } else if (v) {
        if (v.keys.length) on.save(e.id, []);
        if (v.by) on.hook(e.id, null);
      }
      delete e.ride;
      delete e.on;
      delete e.hl;
      delete e.seats;
    }
    for (const id of [...all(sc).keys()]) if (!seen.has(id)) all(sc).delete(id);
  }

  const vehicleOf = (sc, key) => [...all(sc).values()].find((v) => v.keys.includes(key)) || null;
  // Goes along with somebody else (a passenger, or a driver nobody is in).
  const carried = (sc, key) => { const v = vehicleOf(sc, key); return !!v && v.driver !== key; };
  const drives = (sc, key) => { const v = vehicleOf(sc, key); return v && v.driver === key ? v : null; };
  const driverOf = (sc, id) => all(sc).get(id)?.driver || "";

  // Whether that works, else it says why not.
  function check(sc, id, key) {
    const v = all(sc).get(id);
    if (!v || !v.r) throw new Error("Nobody can ride that.");
    if (key === "e:" + id) throw new Error("That's yourself.");
    if (all(sc).get(key.slice(2))?.keys.length) throw new Error("Not with somebody on your own back.");
    if (vehicleOf(sc, key)) throw new Error("You are already on something.");
    if (v.keys.length >= v.n) throw new Error("There is no free seat.");
    return v;
  }
  function getOn(sc, id, key) {
    const v = check(sc, id, key);
    v.keys.push(key);
    on.save(id, v.keys);
  }
  function getOff(sc, key) {
    const v = vehicleOf(sc, key);
    if (!v) return null;
    v.keys = v.keys.filter((k) => k !== key);
    if (v.driver === key) {
      v.driver = "";
      if (v.at) on.write(sc, ["e:" + v.id], v.at); // it stays where they left it
    }
    on.save(v.id, v.keys);
    return v;
  }

  // How somebody sits on what they ride, from the usual seat: [right, up, back, turn], squares. Kept on the
  // vehicle's token by who they are (on.who), so they sit like that again next time.
  function setSeat(sc, key, at) {
    const v = vehicleOf(sc, key), who = on.who(sc, key);
    if (!v || !who) throw new Error("You are on nothing.");
    if (!Array.isArray(at) || at.length !== 4 || !at.every((n) => Number.isFinite(n))) throw new Error("That is no seat.");
    v.seats[who] = at.map((n) => Math.round(n * 1000) / 1000);
    on.seats(v.id, v.seats);
  }
  function ownSeats(sc, v) {
    const p = Object.fromEntries(v.keys.map((k) => [k, v.seats[on.who(sc, k)]]).filter(([, at]) => Array.isArray(at) && at.some((n) => n)));
    return Object.keys(p).length ? { p } : {};
  }

  // ---------- Pulling ----------

  // What this one pulls, and what they pull all in all, one behind the other.
  const hauls = (sc, key) => [...all(sc).values()].find((v) => v.by === key) || null;
  function train(sc, key) {
    const out = [];
    for (let v = hauls(sc, key); v && !out.includes(v); v = hauls(sc, "e:" + v.id)) out.push(v);
    return out;
  }
  // Does nothing by itself.
  const isHauled = (sc, id) => all(sc).get(id)?.m === "haul";
  // No faster than this (squares a second) with what they pull.
  const slowed = (sc, key, speed) => Math.min(speed, ...train(sc, key).map((v) => v.s || Infinity));

  function checkHook(sc, id, key) {
    const v = all(sc).get(id);
    if (v?.m !== "haul") throw new Error("That can't be pulled.");
    if (key === "e:" + id || train(sc, "e:" + id).some((o) => "e:" + o.id === key)) throw new Error("It can't pull itself.");
    if (vehicleOf(sc, key)) throw new Error("Not while sitting on something.");
    return v;
  }
  // Whoever pulls something already takes it behind that.
  function hook(sc, id, key, gap, at) {
    const v = checkHook(sc, id, key);
    v.left = null;
    v.by = ""; // (from whoever pulled it so far)
    const last = train(sc, key).at(-1);
    Object.assign(v, { by: last ? "e:" + last.id : key, gap: gap > 0.2 && gap < 20 ? r2(gap) : GAP, trail: [], at: { y: 0, rot: 0, ...at } });
    v.gone.clear();
    on.hook(id, { k: v.by, g: v.gap });
  }
  // It stays where it is. at: where they saw it, if that is about there; false = it is put elsewhere right now.
  function unhook(sc, id, at = null) {
    const v = all(sc).get(id);
    if (v) v.left = null;
    if (!v?.by) return null;
    v.by = "";
    v.trail = [];
    if (at && v.at && flat(at, v.at) < 2) v.at = { ...v.at, ...at };
    if (v.at && at !== false) {
      on.set(sc, "e:" + id, v.at);
      // Until Foundry has it, everybody goes on hearing this place from us, not the one it had before.
      const left = (v.left = v.at);
      Promise.resolve(on.write(sc, ["e:" + id], v.at)).finally(() => setTimeout(() => { if (v.left === left) v.left = null; }, 300));
    }
    on.hook(id, null);
    return v;
  }

  // Where they sit, and the same seat again (Reset turn).
  const seatOf = (sc, key) => { const v = vehicleOf(sc, key); return v && { id: v.id, i: v.keys.indexOf(key) }; };
  function sitBack(sc, key, { id, i }) {
    const v = all(sc).get(id);
    if (!v || v.keys.length >= v.n) return;
    v.keys.splice(i, 0, key);
    v.driver = "";
    on.save(id, v.keys);
  }

  // Pulled ones go where whoever pulls them has gone, the first of a row first.
  function pull(sc, v, done) {
    if (done.has(v) || !v.by) return;
    done.add(v);
    const front = v.by[0] === "e" && all(sc).get(v.by.slice(2));
    if (front) pull(sc, front, done);
    const to = on.place(sc, v.by), now = Date.now();
    if (!to) { // dead: it stands. Nowhere: maybe on the way to the next scene
      v.lost ??= now;
      if (to === false || now - v.lost > GONE) {
        unhook(sc, v.id);
        on.changed(sc);
      }
      return;
    }
    v.lost = null;
    const was = (v.at ??= on.place(sc, "e:" + v.id));
    if (!was) return;
    if (tow(v, to) && on.spot) {
      const guess = v.at;
      on.spot(sc, to, guess).then((p) => {
        if (v.by && flat(v.at, guess) < 0.01) v.at = { ...v.at, x: p.x, z: p.z, y: p.y };
        v.fresh = true;
      }).catch(() => {});
    }
    if (flat(was, v.at) < 0.005 && Math.abs(was.y - v.at.y) < 0.01) return;
    on.set(sc, "e:" + v.id, v.at);
    on.zone(sc, "e:" + v.id, v.at.x, v.at.z, v.at.y);
    v.fresh = true;
  }

  // Five times a second: who drives, where the vehicle is, and its riders with it.
  function tick(sc) {
    const pulled = new Set();
    for (const v of all(sc).values()) if (v.by) pull(sc, v, pulled);
    for (const v of all(sc).values()) {
      if (!v.keys.length) continue;
      const now = Date.now(), was = v.driver;
      for (const k of [...v.keys]) {
        if (on.place(sc, k)) v.gone.delete(k);
        else if (!v.gone.has(k)) v.gone.set(k, now);
        else if (now - v.gone.get(k) > GONE) getOff(sc, k);
      }
      // Whoever drives goes on, else the first one that somebody plays.
      const may = (k) => k && v.keys.includes(k) && !v.gone.has(k) && on.playedBy(sc, k);
      v.driver = v.m === "haul" || on.playedBy(sc, "e:" + v.id) ? "" : may(v.driver) ? v.driver : v.keys.find(may) || "";
      const at = v.driver ? on.place(sc, v.driver) : on.place(sc, "e:" + v.id);
      if (!at) continue;
      const last = v.at;
      const moved = !last || Math.hypot(at.x - last.x, at.z - last.z) > 0.01 || Math.abs((at.y || 0) - (last.y || 0)) > 0.05;
      const rot = moved || !last || !v.driver ? at.rot || 0 : last.rot; // (a driver who only looks around doesn't turn it)
      v.at = { x: at.x, z: at.z, y: at.y || 0, rot };
      if (v.driver && (moved || was !== v.driver)) on.set(sc, "e:" + v.id, v.at);
      for (const k of v.keys) {
        if (k === v.driver || v.gone.has(k)) continue;
        const p = on.place(sc, k);
        if (moved || Math.hypot(p.x - at.x, p.z - at.z) > 0.01) {
          on.set(sc, k, v.at);
          on.zone(sc, k, at.x, at.z, at.y);
        }
      }
      if (v.driver && moved) on.zone(sc, "e:" + v.id, at.x, at.z, at.y);
      const text = JSON.stringify([v.keys, v.at]);
      if (text !== v.text && now - (v.wrote || 0) >= 1000) { // Foundry has it once a second, all together
        v.text = text;
        v.wrote = now;
        on.write(sc, v.keys.filter((k) => k !== v.driver && !v.gone.has(k)).concat(v.driver ? ["e:" + v.id] : []), v.at);
      }
      if (was !== v.driver) on.changed(sc);
    }
    for (const v of pulled) {
      if (!v.fresh || Date.now() - (v.told || 0) < 1000) continue;
      v.fresh = false;
      v.told = Date.now();
      on.write(sc, ["e:" + v.id], v.at);
    }
  }

  // What clients get with the vehicle's entry in "positions".
  function entry(sc, e) {
    const v = all(sc).get(e.id);
    if (!v) return {};
    const at = (v.driver || v.by || v.left) && v.at ? { x: v.at.x, z: v.at.z, y: v.at.y, rot: v.at.rot } : {};
    return { ...at, rv: { m: v.m, r: v.r, n: v.n, s: v.s, h: v.h, f: v.f, c: v.c, k: v.keys, d: v.driver, ...ownSeats(sc, v), ...(v.by ? { by: v.by, g: v.gap } : {}) } };
  }

  // It is in another scene now, with whoever is on it (Foundry's token knows).
  const forget = (sc, id) => all(sc).delete(id);

  // The same character under another key.
  function rekey(sc, from, to) {
    for (const v of all(sc).values()) {
      if (v.keys.includes(from)) on.save(v.id, (v.keys = v.keys.map((k) => (k === from ? to : k))));
      if (v.driver === from) v.driver = to;
      if (v.by === from) on.hook(v.id, { k: (v.by = to), g: v.gap });
    }
  }

  return { setSeat, hauls, train, isHauled, slowed, checkHook, hook, unhook, rekey, learn, forget, tick, check, getOn, getOff, seatOf, sitBack, vehicleOf, carried, drives, driverOf, entry, get: (sc, id) => all(sc).get(id), list: all };
};
module.exports.clean = clean;
module.exports.SPEED = SPEED;
