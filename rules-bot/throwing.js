// Throwing things: how far each goes, where it comes down, and what happens there.
//
// How far: every item is light, medium or heavy, or can't be thrown. The GM says so for all items of a name (flag
// foundry3d.itemWeights of the bot's user, JSON: name in lower case -> "light" | "medium" | "heavy" | "none"), else the
// rules module does from the item's weight (rule "throwable"); one without a weight is medium. Each has its distance
// (Settings > Gameplay, squares). Or, if the GM switched that on, the thrower's Strength and the item's weight decide.
// With "ask" the GM is asked, and the answer is kept for all items of that name: yes = it counts by its weight again, no = "none".
// Where: the rules module's roll ("throwing") says how well it was aimed: right there, up to 1 square off, or up to 2 on a
// fumble, in any direction, but never through a wall: only clients know those (message place-get with "land").
// Then: whoever stands where it comes down is hit ("struck"), whether it was meant for them or not, unless they were to
// catch it and it came right to them: then it is theirs. Otherwise it lies there like something that was put down (placing.js).

const Trade = require("./trade.js");

const FAR = { light: 12, medium: 6, heavy: 3 }; // squares
const SIZES = ["light", "medium", "heavy", "none", "ask"];
const OFF = { miss: 1, fumble: 2 };             // squares from where it was aimed, at most
const SPEED = 14;                               // squares a second
const LAG = 0.7;                                // as in placing.js

// ---------- In Foundry's page, after placing.js ----------

function install() {
  const T = globalThis.f3dTrade;
  const byName = () => { try { return JSON.parse(game.user?.flags?.foundry3d?.itemWeights || "{}") || {}; } catch { return {}; } };
  const rule = (actor, item) => globalThis.foundry3dRules?.throwable?.({ actor, item }) || {};
  // set: what counts for its name (null = by its weight again).
  // say({ key, set }): stores set for that key in the flag itemWeights, or removes the key when set is "".
  const say = async ({ key, set }) => {
    if (set !== undefined) {
      const { [key]: _, ...rest } = byName();
      await game.user.setFlag("foundry3d", "itemWeights", JSON.stringify(set ? { ...rest, [key]: set } : rest));
    }
  };
  const size = async ({ ref, doc, set }) => {
    const item = doc || (ref.src === "world" ? game.items.get(ref.id) : await game.packs.get(ref.src)?.getDocument(ref.id).catch(() => null));
    if (!item) throw new Error("That item is no longer in Foundry.");
    const key = foundry3dCore.nameKey(item);
    await say({ key, set });
    return { name: key, set: byName()[key] || "", usual: rule(null, item).size || "medium" };
  };
  // never = the keys of byName() whose value is "none".
  const never = () => { const m = byName(); return Object.keys(m).filter((k) => m[k] === "none"); };
  // What they are about to throw. far: { light, medium, heavy, strong }.
  const info = ({ ref, itemId, far }) => {
    const actor = T.actorOf(ref);
    if (!actor) throw new Error("Character not found in Foundry.");
    const e = T.goods(actor).items.find((x) => x.id === itemId), doc = e && actor.items.get(itemId);
    if (!doc) return null;
    const r = rule(actor, doc), own = byName()[foundry3dCore.nameKey(doc)], weight = own && own !== "ask" ? own : null, kind = weight || r.size || "medium";
    let to = kind === "none" ? 0 : far[kind];
    if (kind !== "none" && far.strong) to = (weight || !r.load ? far[kind] : far.medium / r.load) * (r.strong ?? 1);
    const i = { name: doc.name, key: foundry3dCore.nameKey(doc), n: e.stack ? 1 : T.count(doc), far: Math.round(to * 10) / 10, none: own === "none",
      lit: !!globalThis.foundry3dRules?.lights?.({ actor })?.some((l) => l.on && l.item.id === itemId) };
    if (own === "ask") i.ask = true;
    return i;
  };
  globalThis.f3dThrowing = { size, info, say, never };
}

const run = ({ what, arg }) => globalThis.f3dThrowing[what](arg);

// ---------- In the bot ----------

// on = what this needs of bot.js, besides what placing.js has (on.placed = that):
//   far() -> { light, medium, heavy, strong }, can() -> the rules have it, target(scene, {userId | id}) -> ref,
//   start({...}) begins the roll and pays for it, strike({...}) goes on with whoever was hit,
//   land(scene, question) -> what a client says, or null, whose(ref) -> body as placing.js "body", turnOf(scene, ref),
//   side(scene, ref) -> as in trade.js, traded(sides, result)
//   askGm(from, item) asks the GMs once (item = { name, key }), gm(from) is a GM.
function throwing(on) {
  const page = (what, arg) => on.foundry(run, { what, arg });
  const flat = (n) => Math.round(Number(n) * 100) / 100;
  const spot = (a) => {
    const p = Array.isArray(a) ? a.slice(0, 3).map(flat) : [];
    if (p.length < 3 || !p.every(Number.isFinite)) throw new Error("Pick a spot.");
    return p;
  };
  const look = async (b, itemId, asker = "") => {
    if (!on.can()) throw new Error("The rules for this game system know no throwing.");
    const i = await page("info", { ref: b.ref, itemId, far: on.far() });
    if (!i) throw new Error("You no longer have that.");
    if (!(i.far > 0)) throw new Error(i.none ? `${i.name} can't be thrown.` : `${i.name} is too heavy to throw.`);
    if (i.ask && asker && !on.gm(asker)) { on.askGm(asker, i); throw new Error(`The GM is asked whether ${i.name} can be thrown.`); }
    return i;
  };

  return {
    size: (arg) => page("size", arg),
    say: (key, set) => page("say", { key, set }),
    never: () => page("never"),
    async ask(from, msg) {
      const b = on.body(from), i = await look(b, String(msg.itemId || ""), from);
      on.send({ to: from, type: "throw-ready", itemId: String(msg.itemId), far: i.far, ...(await on.placed.seen(b.ref, String(msg.itemId))) });
    },
    // msg: { itemId, at: [x, y, z], who: { userId | id } or null, what: "hurt" | "pass" | "", light, scene }
    async go(from, msg) {
      const b = on.body(from), scene = b.s.scene, itemId = String(msg.itemId || "");
      if (msg.scene !== scene) return;
      if (!on.may(from)) throw new Error("Wait for your turn.");
      const i = await look(b, itemId, from), at = spot(msg.at);
      const who = msg.who ? await on.target(scene, msg.who) : null;
      if (msg.light?.los === false) throw new Error("Something is in the way.");
      const me = b.s.at || b.s.position;
      if (Math.hypot(at[0] - me.x, at[1] - (Number(me.y) || 0), at[2] - me.z) > i.far + LAG) throw new Error(`${i.name} doesn't fly that far.`);
      const hurt = !!who && msg.what === "hurt";
      // (plain data: it is kept with the fight, keep.js)
      await on.start(from, { scene, b, itemId, target: hurt && who.enemy ? who : null, on: who?.name || "", light: msg.light, hurt,
        thrown: { itemId, at, from: [me.x, Number(me.y) || 0, me.z].map(flat), who, hurt, by: b.by, light: hurt ? msg.light : null } });
    },
    // The roll is made: r = { ok, crit, fumble, hit, w } of the rules module.
    async land(flow, r) {
      const t = flow.extra.thrown, scene = flow.scene, attacker = flow.refs.attacker, b = on.whose(attacker, t.by);
      const way = Math.random() * 2 * Math.PI, off = r.ok ? 0 : OFF[r.fumble ? "fumble" : "miss"] * Math.sqrt(Math.random());
      const i = await look(b, t.itemId), meant = t.who && { userId: t.who.userId || "", id: t.who.enemy ? t.who.tokenId : "" };
      const info = await on.placed.seen(b.ref, t.itemId);
      const down = (await on.land(scene, { at: t.at, off: [flat(off * Math.cos(way)), flat(off * Math.sin(way))], who: meant, look: info.look,
        by: { userId: attacker.userId || "", id: attacker.enemy ? attacker.tokenId : "" } })) || { at: t.at, who: r.ok ? meant : null };
      const to = spot(down.at);
      const other = down.who ? await on.target(scene, down.who).catch(() => null) : null;
      const caught = r.ok && !t.hurt && t.who && other?.key === t.who.key;
      const ms = Math.max(250, Math.round(1000 * Math.hypot(to[0] - t.from[0], to[1] - t.from[1], to[2] - t.from[2]) / SPEED));
      const fly = (id) => on.send({ to: "all", type: "thrown", scene, by: { userId: attacker.userId || "", id: attacker.enemy ? attacker.tokenId : "" },
        look: info.look, lt: i.lit ? info.lt : null, down: to, id, ms, ...(caught ? { caught: { userId: other.userId || "", id: other.enemy ? other.tokenId : "" } } : {}),
        ...(!r.ok && t.hurt ? { missed: meant } : {}) });
      if (caught) {
        const sides = [on.side(scene, attacker), on.side(scene, other)];
        await on.one(async () => {
          const give = (items) => ({ items, money: [] });
          const result = await on.foundry(Trade.run, { what: "move", arg: { sides: [{ ref: sides[0].ref, name: sides[0].name, gives: give([[t.itemId, i.n]]) }, { ref: sides[1].ref, name: sides[1].name, gives: give([]) }] } });
          await on.traded(sides, result);
        });
        fly("");
        return;
      }
      await on.placed.drop({ b, itemId: t.itemId, all: false, scene, turn: on.turnOf(scene, attacker), lit: i.lit,
        spot: { x: to[0], y: to[1], z: to[2], ...on.lies(down) }, before: (l) => fly(l.id) });
      if (!other || (!r.w.die && !t.hurt)) return;
      await new Promise((done) => setTimeout(done, ms)); // it is on its way
      const aimed = r.ok && t.hurt && other.key === t.who.key;
      await on.strike(flow, other, { w: r.w, ...(aimed ? { crit: r.crit, ...(other.enemy ? { hit: r.hit } : {}) } : {}) }, aimed ? t.light : down.light);
    },
  };
}

module.exports = { install, run, throwing, FAR, SIZES };
