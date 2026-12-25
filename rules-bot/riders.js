// Vehicles and mounts: a creature with seats (token flag foundry3d.ride = { n seats, s squares a second,
// h height of the seats }) carries riders (flag foundry3d.riders = their keys "p:<user or actor id>" /
// "e:<token id>", in the order they got on). The first one that somebody plays drives: the vehicle is
// then wherever they walk, and everybody else on it goes along. Without a driver it is a creature like any
// other (behave.js, the GM's orders), with its riders. Clients put the bodies on their seats (riding.gd).
const SPEED = 6; // squares a second with a driver, unless the GM says otherwise
const GONE = 5000; // ms a rider may be nowhere to be found (on the way to the next scene) before the seat is free
const r2 = (n) => Math.round(n * 100) / 100;

function clean(raw, was = null) {
  const o = { ...was, ...(raw && typeof raw === "object" ? raw : {}) };
  const num = (v, least, or) => (Number.isFinite(Number(v)) && Number(v) >= least ? r2(Number(v)) : or);
  const n = Math.floor(num(o.n, 0, 0));
  return n > 0 ? { n, s: num(o.s, 0.01, SPEED), h: num(o.h, 0, 0) } : null; // h 0 = worked out from the model
}

// on = { place(sc, key) (where that one is, { x, z, y, rot }, or null = not here or dead), playedBy(sc, key) (user id or ""),
//   set(sc, key, at) (its place from now on; nothing is sent), write(list) (tokens), save(id, keys), changed(sc), zone(sc, key, x, z) }
module.exports = (on) => {
  const all = (sc) => (sc.rides ??= new Map()); // vehicle id -> { id, n, s, h, keys, gone: Map, driver, at }

  // The vehicles as Foundry has them; who is on them is ours once we have read it.
  function learn(sc, enemies) {
    const seen = new Set();
    for (const e of enemies) {
      const ride = e.dead ? null : clean(e.ride);
      const v = all(sc).get(e.id);
      if (ride) {
        seen.add(e.id);
        if (v) Object.assign(v, ride);
        else all(sc).set(e.id, { id: e.id, ...ride, keys: Array.isArray(e.on) ? e.on.map(String) : [], gone: new Map(), driver: "", at: null, text: "" });
      } else if (v?.keys.length) on.save(e.id, []);
      delete e.ride;
      delete e.on;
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
    if (!v) throw new Error("Nobody can ride that.");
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

  // Where they sit, and the same seat again (Reset turn).
  const seatOf = (sc, key) => { const v = vehicleOf(sc, key); return v && { id: v.id, i: v.keys.indexOf(key) }; };
  function sitBack(sc, key, { id, i }) {
    const v = all(sc).get(id);
    if (!v || v.keys.length >= v.n) return;
    v.keys.splice(i, 0, key);
    v.driver = "";
    on.save(id, v.keys);
  }

  // Five times a second: who drives, where the vehicle is, and its riders with it.
  function tick(sc) {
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
      v.driver = on.playedBy(sc, "e:" + v.id) ? "" : may(v.driver) ? v.driver : v.keys.find(may) || "";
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
          on.zone(sc, k, at.x, at.z);
        }
      }
      if (v.driver && moved) on.zone(sc, "e:" + v.id, at.x, at.z);
      const text = JSON.stringify([v.keys, v.at]);
      if (text !== v.text && now - (v.wrote || 0) >= 1000) { // Foundry has it once a second, all together
        v.text = text;
        v.wrote = now;
        on.write(sc, v.keys.filter((k) => k !== v.driver && !v.gone.has(k)).concat(v.driver ? ["e:" + v.id] : []), v.at);
      }
      if (was !== v.driver) on.changed(sc);
    }
  }

  // What clients get with the vehicle's entry in "positions".
  function entry(sc, e) {
    const v = all(sc).get(e.id);
    if (!v) return {};
    const at = v.driver && v.at ? { x: v.at.x, z: v.at.z, y: v.at.y, rot: v.at.rot } : {};
    return { ...at, rv: { n: v.n, s: v.s, h: v.h, k: v.keys, d: v.driver } };
  }

  // It is in another scene now, with whoever is on it (Foundry's token knows).
  const forget = (sc, id) => all(sc).delete(id);

  return { learn, forget, tick, check, getOn, getOff, seatOf, sitBack, vehicleOf, carried, drives, driverOf, entry, get: (sc, id) => all(sc).get(id), list: all };
};
module.exports.clean = clean;
module.exports.SPEED = SPEED;
