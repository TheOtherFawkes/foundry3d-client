// Fights: a turn that is interrupted ("Act now"), and the order the GM makes. Nothing in this file knows a
// game system.
//
// While somebody acts in between, the interrupted turn waits with its snapshot for "Reset turn" (bot.js
// goBack). What the others did meanwhile must stay when that turn is reset later, so going back changes the
// snapshot by the difference between how things were when it was interrupted and how they are now.

const same = (a, b) => a === b || JSON.stringify(a) === JSON.stringify(b);
const record = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const copy = (v) => (v === undefined ? undefined : structuredClone(v));

// s, with what happened between a and b: numbers by as much as they changed, anything else as it is in b.
function shift(s, a, b) {
  if (same(a, b)) return s;
  if (typeof s === "number" && typeof a === "number" && typeof b === "number") return Math.round((s + b - a) * 1e6) / 1e6;
  if (!record(a) || !record(b) || !record(s)) return copy(b);
  const out = { ...s };
  for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
    const v = shift(s[k], a[k], b[k]);
    if (v === undefined) delete out[k];
    else out[k] = v;
  }
  // (healed meanwhile by more than they lack at the start of the turn)
  if (typeof out.value === "number" && typeof out.max === "number" && out.max > 0 && b.value <= b.max && out.value > out.max) out.value = out.max;
  return out;
}

const amount = (i) => (typeof i?.system?.quantity === "number" ? i.system.quantity : 1);

// The same for an actor { system, items } (foundry.js actorSnapshot). Also returns what is gone for good though it
// wasn't there when the turn began, as trade.js stayGone wants it: it came from what they took this turn.
// money: paths of the numbers that are money.
function shiftActor(s, a, b, money = []) {
  const more = { items: [], money: [] }, items = [];
  const at = (list) => new Map(list.map((i) => [i._id, i]));
  const was = at(a.items), now = at(b.items), had = at(s.items);
  for (const i of s.items) {
    const x = was.get(i._id), y = now.get(i._id);
    if (!x) items.push(i); // used up on their own turn: Reset turn brings it back
    else if (y) {
      const o = shift(i, x, y);
      if (typeof o.system?.quantity === "number" && o.system.quantity < 0) {
        more.items.push({ name: x.name, type: x.type, n: -o.system.quantity });
        o.system.quantity = 0;
      }
      items.push(o);
    } else {
      const rest = amount(i) - amount(x);
      if (rest > 0) items.push({ ...copy(i), system: { ...copy(i.system), quantity: rest } });
      else if (rest < 0) more.items.push({ name: x.name, type: x.type, n: -rest });
    }
  }
  for (const y of b.items) if (!was.has(y._id) && !had.has(y._id)) items.push(copy(y)); // got meanwhile
  for (const x of a.items) { // got this turn, and (some of) it is gone again
    const n = had.has(x._id) ? 0 : amount(x) - (now.has(x._id) ? amount(now.get(x._id)) : 0);
    if (n > 0) more.items.push({ name: x.name, type: x.type, n });
  }
  const system = shift(s.system, a.system, b.system);
  for (const path of new Set(money)) {
    const keys = path.replace(/^system\./, "").split("."), last = keys.pop();
    const o = keys.reduce((x, k) => x?.[k], system);
    if (!(o?.[last] < 0)) continue;
    more.money.push([path, -o[last]]);
    o[last] = 0;
  }
  return { snap: { ...s, system, items, ...(s.counts ? { counts: shift(s.counts, a.counts || {}, b.counts || {}) } : {}) }, more };
}

// The same for creatures' hit points, { id: hp }. One that was killed meanwhile stays dead. most: { id: the most it has }.
function shiftHp(s, a, b, most = {}) {
  const out = { ...s };
  for (const id of Object.keys(s)) {
    if (!(id in a) || !(id in b) || a[id] === b[id]) continue;
    out[id] = b[id] <= 0 && a[id] > 0 ? b[id] : Math.min(shift(s[id], a[id], b[id]), Math.max(most[id] ?? Infinity, s[id], b[id]));
  }
  return out;
}

// ---------- The order (in the bot's Foundry page) ----------
// Foundry's Combat is the state. Somebody who is in it more than once has more than one Combatant. Where they
// stand is their initiative; if the game system sorts in another way as well (Mörk Borg: by sides), the flag
// foundry3d.order of the Combat says it: ids of its Combatants. It counts until the sides are rolled anew.

function install() {
  const order = (combat) => { const o = combat.flags?.foundry3d?.order; return Array.isArray(o) && o.length ? o : null; };
  const held = new WeakSet();
  // From now on this combat's turns are in the GM's order, if there is one.
  function hold(combat) {
    if (!combat || typeof combat.setupTurns !== "function" || held.has(combat)) return combat;
    const setup = combat.setupTurns;
    held.add(combat);
    Object.defineProperty(combat, "setupTurns", { configurable: true, writable: true, value() {
      setup.call(this);
      const ids = order(this);
      if (!ids) return this.turns;
      const list = ids.map((id) => this.turns.find((c) => c.id === id)).filter(Boolean);
      this.turns.forEach((c, i) => { // whoever came since goes after whom Foundry puts them
        if (!list.includes(c)) list.splice(i ? list.indexOf(this.turns[i - 1]) + 1 : 0, 0, c);
      });
      this.turns.splice(0, this.turns.length, ...list);
      if (this._getCurrentState) this.current = this._getCurrentState(this.turns[this.turn]);
      return this.turns;
    } });
    combat.setupTurns();
    return combat;
  }

  // Runs a change to who is in it; whoever has the turn keeps it (Foundry works that out by its own order).
  async function keep(combat, work) {
    hold(combat);
    const at = combat?.started ? combat.combatant?.id : null;
    const r = await work();
    if (at) {
      combat.setupTurns?.();
      const turn = combat.turns.findIndex((c) => c.id === at);
      if (turn >= 0 && turn !== combat.turn) await combat.update({ turn }, { turnEvents: false });
    }
    return r;
  }

  // Puts the combat in this order (ids of all its Combatants); whoever has the turn keeps it.
  async function put(combat, ids) {
    const at = combat.started ? combat.combatant?.id : null;
    const list = ids.map((id) => combat.combatants.get(id));
    // Their numbers, changed as little as possible, so that each is below the one before.
    const nums = list.map((c) => (Number.isFinite(c.initiative) ? c.initiative : null));
    const known = nums.filter((n) => n !== null);
    const low = known.length ? Math.min(...known) : 0;
    const changes = [];
    const was = [...combat.turns].map((c) => c.id);
    // Whoever hasn't rolled yet and stays at the end goes on without a number.
    let end = ids.length;
    while (end && nums[end - 1] === null && was[end - 1] === ids[end - 1] && !list[end - 1].flags?.foundry3d?.again) end--;
    // One that stands out of line (it was moved) takes the middle between its neighbours.
    ids.slice(0, end).forEach((id, i) => {
      if (nums[i] === null) nums[i] = low - 1;
      else if (was[i] !== id && (i && nums[i] > nums[i - 1] || i + 1 < ids.length && nums[i + 1] !== null && nums[i] < nums[i + 1])) {
        const up = i ? nums[i - 1] : null, down = i + 1 < ids.length ? nums[i + 1] : null;
        if (up !== null && down !== null && up > down) nums[i] = (up + down) / 2;
      }
    });
    for (let i = 1; i < end; i++) if (nums[i] >= nums[i - 1]) nums[i] = Math.round((nums[i - 1] - 0.01) * 1000) / 1000;
    list.forEach((c, i) => { if (c.initiative !== nums[i]) changes.push({ _id: c.id, initiative: nums[i] }); });
    if (changes.length) await combat.updateEmbeddedDocuments("Combatant", changes, { turnEvents: false });
    await combat.update({ "flags.foundry3d.order": null }, { turnEvents: false });
    combat.setupTurns?.();
    if (combat.turns.some((c, i) => c.id !== ids[i])) {
      await combat.update({ "flags.foundry3d.order": ids }, { turnEvents: false });
      combat.setupTurns?.();
    }
    const turn = at ? combat.turns.findIndex((c) => c.id === at) : -1;
    if (turn >= 0 && combat.turn !== turn) await combat.update({ turn }, { turnEvents: false });
  }

  // The sides are rolled anew: the GM's order counts only within each.
  async function free(combat) {
    if (order(combat)) await combat.update({ "flags.foundry3d.order": null }, { turnEvents: false });
  }

  // The order within each side, where only the d6 for the sides counts as a roll: the same numbers as Foundry's
  // rollInitiative, without its line in the chat for everybody.
  async function quiet(combat, ids) {
    const updates = [];
    for (const id of ids) {
      const roll = combat.combatants.get(id).getInitiativeRoll();
      await roll.evaluate();
      updates.push({ _id: id, initiative: roll.total });
    }
    if (updates.length) await combat.updateEmbeddedDocuments("Combatant", updates, { turnEvents: false });
  }
  globalThis.foundry3dOrder = { hold, keep, put, free, quiet };
}

// The GM changes the order. how: "up" or "down" one place, "again" = one more turn in every round, at its end.
async function change({ combatId, id, how }) {
  const combat = globalThis.foundry3dOrder.hold(game.combats.get(combatId));
  if (!combat) throw new Error("Turn-based mode has ended in Foundry.");
  const ids = combat.turns.map((c) => c.id), i = ids.indexOf(id);
  if (i < 0) throw new Error("They aren't in the fight any more.");
  if (how === "again") {
    const c = combat.combatants.get(id);
    const [made] = await globalThis.foundry3dOrder.keep(combat, () => combat.createEmbeddedDocuments("Combatant", [{ tokenId: c.tokenId, sceneId: c.sceneId, actorId: c.actorId, hidden: false, flags: { foundry3d: { again: true } } }], { turnEvents: false }));
    return globalThis.foundry3dOrder.put(combat, [...ids, made.id]);
  }
  const j = how === "up" ? i - 1 : i + 1;
  if (j < 0 || j >= ids.length) return;
  [ids[i], ids[j]] = [ids[j], ids[i]];
  await globalThis.foundry3dOrder.put(combat, ids);
}

module.exports = { shift, shiftActor, shiftHp, install, change };
