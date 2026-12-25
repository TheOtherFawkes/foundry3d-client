// Difficult ground: areas in which every metre uses up more of a turn's movement (x2, x3 ...). The GM paints them
// in squares; they are kept with the scene's triggers, never in the scene file, as players only learn of those that
// are shown. area = { id, name, y (storey), f (how many metres one metre uses up), show, cells: [[x, z, height?]] }.
// Only counts here, for turns of a fight; bot.js asks.
const NEAR = 1.2; // squares up or down from the painted ground that still count as on it
const r2 = (n) => Math.round(n * 100) / 100;

function clean(list) {
  const out = [], ids = new Set();
  for (const a of Array.isArray(list) ? list : []) {
    if (!a || typeof a !== "object") continue;
    const id = String(a.id || "").replace(/[^\w-]/g, "").slice(0, 24), f = Number(a.f), y = Math.max(0, Number(a.y) || 0);
    if (!id || ids.has(id) || !(f > 0) || !Number.isFinite(f)) continue;
    ids.add(id);
    const cells = new Map();
    for (const c of Array.isArray(a.cells) ? a.cells : []) {
      const x = Math.round(Number(c?.[0])), z = Math.round(Number(c?.[1])), h = r2(Number(c?.[2]));
      if (Number.isFinite(x) && Number.isFinite(z)) cells.set(x + "," + z, Number.isFinite(h) && h !== r2(y) ? [x, z, h] : [x, z]);
    }
    out.push({ id, name: String(a.name || "").slice(0, 60), y: r2(y), f: r2(f), show: !!a.show, cells: [...cells.values()], ...(Number(a.g) > 0 ? { g: Math.round(a.g) } : {}) }); // g: moves with its added scene (joins.js)
  }
  return out;
}

// By square, for factor(). Where areas overlap, the most difficult one counts.
function index(areas) {
  const map = new Map();
  for (const a of areas) {
    for (const [x, z, h] of a.cells) {
      const k = x + "," + z;
      if (!map.has(k)) map.set(k, []);
      map.get(k).push({ f: a.f, h: h ?? a.y, show: a.show });
    }
  }
  return map;
}
function factor(map, x, z, y = 0, shown = false) {
  let f = null;
  for (const c of (map && map.get(Math.round(x) + "," + Math.round(z))) || []) if ((!shown || c.show) && Math.abs(c.h - (y || 0)) <= NEAR) f = Math.max(f ?? 0, c.f);
  return f ?? 1;
}

// A way (from and path are [x, z, y]) in pieces that each lie in one square: [{ p, len, cost, corner }], corner = the
// end of a piece of the path. most = no piece longer than that.
function pieces(map, from, path, most = Infinity) {
  const out = [];
  let a = [from[0], from[1], from[2] || 0];
  for (const q of path) {
    const b = [q[0], q[1], q[2] ?? a[2]], len = Math.hypot(b[0] - a[0], b[1] - a[1]);
    const cuts = new Set([1]);
    if (map?.size) {
      for (const i of [0, 1]) {
        const d = b[i] - a[i];
        for (let e = Math.ceil(Math.min(a[i], b[i]) + 0.5) - 0.5; d && e < Math.max(a[i], b[i]); e++) if (e !== a[i] && e !== b[i]) cuts.add((e - a[i]) / d);
      }
    }
    for (let k = 1; most < Infinity && k * most < len; k++) cuts.add((k * most) / len);
    let t = 0;
    for (const u of [...cuts].sort((m, n) => m - n)) {
      const at = (v) => a.map((n, i) => n + (b[i] - n) * v), mid = at((t + u) / 2), l = len * (u - t);
      out.push({ p: u === 1 ? b : at(u), len: l, cost: l * factor(map, mid[0], mid[1], mid[2]), corner: u === 1 });
      t = u;
    }
    a = b;
  }
  return out;
}

module.exports = { clean, index, factor, pieces };
