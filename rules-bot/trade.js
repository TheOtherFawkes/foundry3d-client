// Trading: two characters put things in, both agree, and everything changes hands in one go.
// The upper half runs in Foundry's page and moves the things; the lower half keeps the open trades.
//
// Never lost and never doubled: a trade moves things only once both have agreed, all of it in the
// bot, so it doesn't matter who disconnects meanwhile. Before the first change, what everything
// looked like is written down in Foundry (flag "trade" of the bot's user). If anything fails on the
// way, or the bot itself is stopped, it is all put back from there: at once, or at the next start.

// ---------- In Foundry's page ----------

function install() {
  const rulesOf = () => globalThis.foundry3dRules || {};
  // ref: { actorId } or { sceneId, tokenId } (a creature: its own copy)
  const actorOf = (ref) => (ref.tokenId ? game.scenes.get(ref.sceneId)?.tokens.get(ref.tokenId)?.actor : game.actors.get(ref.actorId));
  // What can change hands is the same as on a body (the module's rule "loot").
  const goods = (actor) => {
    const r = foundry3dCore.loot(actor);
    return { items: r.items, money: r.money.filter((m) => m.n > 0) };
  };
  const count = (o) => (typeof o.system?.quantity === "number" ? o.system.quantity : 1);

  const things = (ref) => {
    const actor = actorOf(ref);
    if (!actor) throw new Error("Character not found in Foundry.");
    // Without what only the GM is to read (Foundry's secret blocks).
    const strip = (html) => String(html || "").replace(/<section\b[^>]*\bclass="(?![^"]*\brevealed\b)[^"]*\bsecret\b[^"]*"[^>]*>[\s\S]*?<\/section>/gi, " ").replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").trim();
    const label = (type) => {
      const t = game.i18n.localize(CONFIG.Item?.typeLabels?.[type] || "");
      return t && !/^[A-Z]\w*\.\S+$/.test(t) ? t : type.replace(/^./, (c) => c.toUpperCase());
    };
    const g = goods(actor);
    return {
      down: !!rulesOf().fallen?.({ actor }),
      items: g.items.map((e) => [actor.items.get(e.id), e.stack])
        // part: some of it can be given, not only all
        .map(([i, stack]) => ({ id: i.id, name: i.name, type: label(i.type), n: count(i), part: !!stack && Number.isInteger(count(i)) && count(i) > 1, text: strip(i.system?.description?.value ?? i.system?.description) }))
        .sort((a, b) => a.type.localeCompare(b.type) || a.name.localeCompare(b.name)),
      money: g.money.map((m) => ({ path: m.path, label: m.label, n: Number(m.n) })),
      name: ref.tokenId ? game.scenes.get(ref.sceneId).tokens.get(ref.tokenId).name : actor.name,
      // Money it could have.
      purse: foundry3dCore.loot(actor).money.map((m) => m.path),
    };
  };

  // One item in the list of those that lie in a scene (foundry.js saveLoot), found by its key k: l = its entry, null = none.
  const setLaid = async (fileName, k, l) => {
    let entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
    if (!entry && !l) return;
    entry ||= await JournalEntry.create({ name: "3D triggers: " + fileName, ownership: { default: 0 }, flags: { foundry3d: { logicFor: fileName } } });
    let list = [];
    try { list = JSON.parse(entry.getFlag("foundry3d", "loot") || "[]"); } catch { /* damaged: none */ }
    list = (Array.isArray(list) ? list : []).filter((o) => o?.k !== k);
    await entry.update({ "flags.foundry3d.loot": JSON.stringify(l ? [...list, l] : list) });
  };

  // Puts everything back as it is written down in log. Can be done twice.
  // A part of it is what one character had, or { laid: [scene, key, entry or null] } (setLaid).
  const putBack = async (log) => {
    for (const s of log) {
      if (s.laid) {
        await setLaid(...s.laid);
        continue;
      }
      const actor = actorOf(s.ref);
      if (!actor) continue;
      const made = s.made.filter((id) => actor.items.get(id));
      if (made.length) await actor.deleteEmbeddedDocuments("Item", made);
      const gone = s.gone.filter((o) => !actor.items.get(o._id));
      if (gone.length) await actor.createEmbeddedDocuments("Item", gone, { keepId: true });
      const there = [
        ...s.gone.filter((o) => !gone.includes(o)).map((o) => ({ _id: o._id, system: o.system })),
        ...s.back.filter(([id]) => actor.items.get(id)).map(([id, n]) => ({ _id: id, "system.quantity": n })),
      ];
      if (there.length) await actor.updateEmbeddedDocuments("Item", there);
      if (s.money.length) await actor.update(Object.fromEntries(s.money));
    }
  };
  // A trade that was cut off in the middle.
  const repair = async () => {
    const text = game.user.getFlag("foundry3d", "trade");
    if (!text) return false;
    await putBack(JSON.parse(text));
    await game.user.unsetFlag("foundry3d", "trade");
    return true;
  };

  // Does work, which changes things as log says: all of it or, if it is cut off anywhere, nothing.
  const safely = async (log, work) => {
    await game.user.setFlag("foundry3d", "trade", JSON.stringify(log));
    try {
      await work();
    } catch (e) {
      await repair(); // (if this fails too, the next trade or the next start does it)
      throw e;
    }
    await game.user.unsetFlag("foundry3d", "trade");
  };

  // sides: two of { ref, name, gives: { items: [[id, n]], money: [[path, n]] }, bank, endless }. quiet: no line in chat.
  // For a shop (fill.js): bank = has all the money it needs, and none is counted; endless = its things never run out,
  // and it doesn't get more of what it has; back = this undoes a trade, so it does lose what it got then.
  // Of a pile that isn't a stack (three swords) a shop takes and gives one at a time.
  // Returns for each side { gave: [[id, n, { name, type }]], got: [[id, n, item]], money: [[path, n]] } (n below 0 = given).
  const move = async ({ sides, quiet }) => {
    await repair();
    const who = sides.map((s) => actorOf(s.ref));
    if (!who[0] || !who[1]) throw new Error("Character not found in Foundry.");
    if (who[0] === who[1]) throw new Error("That is the same character.");
    const log = sides.map((s) => ({ ref: s.ref, gone: [], made: [], back: [], money: [] }));
    const done = sides.map(() => ({ gave: [], got: [], money: [] }));
    const texts = [[], []];
    const shop = sides.some((s) => s.bank), keeps = (s) => s.endless && !s.back;
    const plan = who.map(() => ({ changes: [], make: [], quantity: new Map(), money: new Map() }));
    // First everything is worked out, nothing is changed yet.
    const parcels = [];
    sides.forEach((s, i) => {
      const actor = who[i], mine = goods(actor);
      for (const [id, n] of s.gives.items) {
        const e = mine.items.find((x) => x.id === id), doc = actor.items.get(id);
        const have = doc ? count(doc) : 0;
        if (!e || (n > have && !(keeps(s) && e.stack)) || !(n > 0 || n === have) || (n !== have && !((e.stack || shop) && Number.isInteger(n)))) throw new Error(`${s.name} no longer has all of that.`);
        const o = doc.toObject();
        const all = n === have;
        if (keeps(s)) { /* it keeps them */ } else if (all) {
          log[i].gone.push(doc.toObject());
          if (e.changes) plan[i].changes.push({ _id: id, ...e.changes });
        } else plan[i].quantity.set(id, have - n);
        for (const [p, v] of Object.entries(e.changes || {})) foundry.utils.setProperty(o, p, v);
        if (typeof o.system?.quantity === "number") o.system.quantity = n;
        done[i].gave.push([id, n, { name: o.name, type: o.type }]);
        texts[i].push((n !== 1 ? n + " x " : "") + o.name);
        parcels.push({ to: 1 - i, o, n, e });
      }
      for (const [path, n] of s.gives.money) {
        const m = mine.money.find((x) => x.path === path);
        if (!(n > 0) || (!s.bank && (!m || n > Number(m.n)))) throw new Error(`${s.name} no longer has all of that.`);
        for (const [k, by] of [[i, -n], [1 - i, n]]) {
          if (sides[k].bank) {
            done[k].money.push([path, by]);
            continue;
          }
          const was = foundry3dCore.moneyOf(who[k], path), at = foundry3dCore.moneyAt(who[k], path);
          plan[k].money.set(at, (plan[k].money.get(at) ?? was) + by);
          if (!log[k].money.some(([p]) => p === at)) log[k].money.push([at, was]);
          done[k].money.push([path, by]);
        }
        texts[i].push(`${n} ${m?.label || ""}`);
      }
    });
    const same = (a, b, e) => {
      const plain = (o) => {
        const s = foundry.utils.deepClone(o);
        for (const p of ["system.quantity", ...Object.keys(e.changes || {})]) foundry.utils.setProperty(s, p, null);
        return JSON.stringify(s.system);
      };
      return plain(a) === plain(b);
    };
    for (const { to, o, n, e } of parcels) {
      if (sides[to].endless && who[to].items.some((i) => i.type === o.type && i.name === o.name)) continue;
      const leaves = new Set(log[to].gone.map((x) => x._id));
      const alike = (i) => e.stack || (sides[to].bank && JSON.stringify(i.toObject().flags || {}) === JSON.stringify(o.flags || {}));
      const have = (e.stack || sides[to].bank) && typeof o.system?.quantity === "number"
        ? who[to].items.find((i) => alike(i) && !leaves.has(i.id) && i.type === o.type && i.name === o.name && typeof i.system?.quantity === "number" && same(i.toObject(), o, e)) : null;
      if (have) {
        plan[to].quantity.set(have.id, (plan[to].quantity.get(have.id) ?? have.system.quantity) + n);
        done[to].got.push([have.id, n, null]);
      } else {
        o._id = foundry.utils.randomID();
        plan[to].make.push(o);
        log[to].made.push(o._id);
        done[to].got.push([o._id, n, o]);
      }
    }
    plan.forEach((p, i) => { log[i].back = [...p.quantity.keys()].map((id) => [id, who[i].items.get(id).system.quantity]); });

    await safely(log, async () => {
      for (const [i, p] of plan.entries()) if (p.make.length) await who[i].createEmbeddedDocuments("Item", p.make, { keepId: true });
      for (const [i, p] of plan.entries()) {
        // As it is once given, before it goes: the system deletes what is in a bag along with it.
        const set = [...p.changes, ...[...p.quantity].map(([id, n]) => ({ _id: id, "system.quantity": n }))];
        if (set.length) await who[i].updateEmbeddedDocuments("Item", set);
        if (log[i].gone.length) await who[i].deleteEmbeddedDocuments("Item", log[i].gone.map((o) => o._id));
        if (p.money.size) await who[i].update(Object.fromEntries(p.money));
      }
    }).catch((e) => { throw new Error("The trade failed, everybody has their things back: " + e.message); });
    if (!quiet) {
      const esc = (t) => String(t).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
      const lines = texts.map((t, i) => (t.length ? `${esc(sides[i].name)} gives ${esc(sides[1 - i].name)} ${esc(t.join(", "))}.` : "")).filter(Boolean);
      await ChatMessage.create({ content: `<p>${lines.join("<br>")}</p>` }).catch(() => {}); // (it is done, whatever the chat says)
    }
    return done;
  };
  // One after the other: the bot stops waiting for one that takes long, and it goes on here all the same.
  let last = Promise.resolve();
  const inLine = (f) => (...a) => {
    const mine = last.then(() => f(...a));
    last = mine.catch(() => {});
    return mine;
  };
  globalThis.f3dTrade = { actorOf, goods, count, setLaid, things, move: inLine(move), repair: inLine(repair), safely: inLine(safely) };
}

const run = ({ what, arg }) => globalThis.f3dTrade[what](arg);

// ---------- In the bot ----------

// A trade that stays although its turn is reset: the character as it was at the start of the
// turn (foundry.js actorSnapshot), with what the trade gave and took. Returns what it gave that they
// didn't have at the start: { items: [{ name, type, n }], money: [[path, n]] }.
function keepIn(snap, side) {
  const put = (o, path, v) => {
    const keys = path.split("."), last = keys.pop();
    keys.reduce((x, k) => (x[k] ??= {}), o)[last] = v;
  };
  const read = (o, path) => path.split(".").reduce((x, k) => x?.[k], o);
  const more = { items: [], money: [] };
  for (const [id, n, what] of side.gave) {
    const o = snap.items.find((i) => i._id === id);
    const had = !o ? 0 : typeof o.system?.quantity === "number" ? o.system.quantity : n;
    if (n > had) more.items.push({ ...what, n: n - had });
    if (!o) continue;
    if (had > n) o.system.quantity -= n;
    else snap.items.splice(snap.items.indexOf(o), 1);
  }
  for (const [id, n, item] of side.got) {
    const o = snap.items.find((i) => i._id === id);
    if (o) o.system.quantity += n;
    else if (item) snap.items.push(structuredClone(item));
  }
  for (const [path, n] of side.money) {
    const now = (Number(read(snap, path)) || 0) + n;
    if (now < 0) more.money.push([path, -now]);
    put(snap, path, Math.max(0, now));
  }
  return more;
}

// What they gave away for good (more: keepIn) came from what they took this turn, so it can't also go
// back where it lay. taken: from bodies, [{ taken: { items, money } }]; loot: from the floor, [{ l }].
function stayGone(more, taken, loot) {
  for (const { name, type, n } of more.items) {
    let left = n;
    for (const { taken: t } of taken) {
      for (const o of [...t.items]) {
        if (!left || o.name !== name || o.type !== type) continue;
        const has = typeof o.system?.quantity === "number" ? o.system.quantity : 1, gone = Math.min(left, has);
        left -= gone;
        if (gone < has) o.system.quantity -= gone;
        else t.items.splice(t.items.indexOf(o), 1);
      }
    }
    for (const one of [...loot]) {
      if (!left || one.l.name !== name) continue;
      const gone = Math.min(left, one.l.count);
      left -= gone;
      if (gone < one.l.count) one.l = { ...one.l, count: one.l.count - gone };
      else loot.splice(loot.indexOf(one), 1);
    }
  }
  for (const [path, n] of more.money) {
    let left = n;
    for (const { taken: t } of taken) {
      for (const m of t.money) {
        if (m[0] !== path) continue;
        const gone = Math.min(left, m[1]);
        left -= gone;
        m[1] -= gone;
      }
    }
    for (const one of [...loot]) {
      if (!left || one.l.money !== path) continue;
      const gone = Math.min(left, one.l.count);
      left -= gone;
      if (gone < one.l.count) one.l = { ...one.l, count: one.l.count - gone };
      else loot.splice(loot.indexOf(one), 1);
    }
  }
}

// The open trades. d: what it needs of the bot:
//   send(message), foundry(function, argument), max (bytes of one message), alone(user, work) (while
//   that user's messages wait), side(user) -> who they play now, or null, find(user, who) -> the
//   side a character they point at belongs to, gms() -> the GMs who are here, idle(side) -> nobody
//   plays that character, mayTrade(a, b), done(sides, result).
// A side: { user ("" = nobody, one of the other's own characters), gm, ref, name, tag, tokenId, scene }.
// gm: nobody plays that character. All GMs are asked, and user is the one who said yes.
function trades(d) {
  const open = new Map(); // id -> { id, sides, gives, ok, v, seq, asked }
  let last = 0;
  const of = (user) => [...open.values()].find((t) => t.sides.some((s) => s.user === user));
  const isStill = (s, t) => s.gm ? d.idle(s) && (t.asked ? d.gms().length > 0 : d.gms().includes(s.user)) : !s.user ? d.idle(s) : d.side(s.user)?.tag === s.tag && d.side(s.user).scene === s.scene;

  function end(t, texts) {
    if (!open.delete(t.id)) return;
    if (t.asked && t.sides[1].gm) for (const g of d.gms()) d.send({ to: g, type: "prompt-done", id: t.id, step: 1 });
    t.sides.forEach((s, i) => {
      if (!s.user) return;
      if (t.asked && i === 1) d.send({ to: s.user, type: "prompt-done", id: t.id, step: 1 });
      if (!t.asked || i === 0) d.send({ to: s.user, type: "trade-closed", text: texts[i] });
    });
  }
  const gone = (t) => {
    const i = t.sides.findIndex((s) => !isStill(s, t));
    if (i < 0) return false;
    const text = t.sides[i].gm ? `The GM no longer answers for ${t.sides[i].name}: nothing was traded.` : `${t.sides[i].name} is no longer here: nothing was traded.`;
    end(t, [text, text]);
    return true;
  };

  // Brings the offers up to date with what they really have, and tells both.
  async function tell(t, note = "") {
    const have = [];
    for (const s of t.sides) have.push(await d.foundry(run, { what: "things", arg: s.ref }));
    if (!open.has(t.id) || t.moving || gone(t)) return;
    const down = have.findIndex((h) => h.down);
    if (down >= 0) return end(t, t.sides.map((_s, i) => (i === down ? "You can't do that now." : `${t.sides[down].name} can't trade now.`)));
    t.gives.forEach((g, i) => {
      for (const [list, key, all] of [[g.items, "id", have[i].items], [g.money, "path", have[i].money]]) {
        for (const [id, n] of list) {
          const e = all.find((x) => x[key] === id);
          const now = !e ? 0 : key === "id" && !e.part ? e.n : Math.min(n, e.n);
          if (now === n && e) continue;
          if (e && now > 0) list.set(id, now);
          else list.delete(id);
          t.v++;
          t.ok = [false, false];
        }
      }
    });
    t.sides.forEach((s, i) => {
      if (!s.user) return;
      const o = 1 - i, other = t.sides[o];
      const given = (g, h) => ({
        items: h.items.filter((e) => g.items.has(e.id)).map((e) => ({ name: e.name, type: e.type, text: e.text, n: g.items.get(e.id) })),
        money: h.money.filter((m) => g.money.has(m.path)).map((m) => ({ label: m.label, n: g.money.get(m.path) })),
      });
      const msg = {
        to: s.user, type: "trade", id: t.id, ...(s.gm ? { as: s.name } : {}), v: t.v, seq: t.seq[i], note, ok: t.ok[i],
        with: { ...(other.tokenId ? { id: other.tokenId } : { userId: other.tag }), name: other.name, ok: !other.user || t.ok[o], own: !other.user },
        mine: {
          items: have[i].items.map((e) => ({ ...e, give: t.gives[i].items.get(e.id) || 0 })),
          money: have[i].money.map((m) => ({ ...m, give: t.gives[i].money.get(m.path) || 0 })),
        },
        theirs: given(t.gives[o], have[o]),
      };
      // One message has to stay small: then without the texts.
      if (Buffer.byteLength(JSON.stringify(msg)) > d.max) for (const e of [...msg.mine.items, ...msg.theirs.items]) e.text = "";
      d.send(msg);
    });
  }

  // The question once more, for GMs who didn't have it: to one of them, or to all.
  function again(t, to = "") {
    if (t.sides[1].gm) for (const g of to ? [to] : d.gms()) d.send({ ...t.prompt, to: g });
  }

  async function ask(user, who) {
    const me = d.side(user);
    if (!me) throw new Error("Join first.");
    const other = d.find(user, who);
    if (!other || other.scene !== me.scene) throw new Error("They aren't here.");
    if (other.tag === me.tag) throw new Error("That is you.");
    if (!d.mayTrade(me, other)) throw new Error("Wait for your turn.");
    const theirs = (other.user && of(other.user)) || [...open.values()].find((t) => t.sides.some((s) => s.tag === other.tag));
    // They have asked us already.
    if (theirs?.asked && theirs.sides[0].tag === other.tag && theirs.sides[1].user === user) return answer(user, theirs.id, "yes");
    const mine = of(user);
    if (mine && mine === theirs) return void (mine.asked && again(mine)); // asked already
    if (theirs) throw new Error(`${other.name} is trading already.`);
    if (mine?.moving) return;
    if (mine) cancel(user);
    const t = { id: --last, sides: [me, other], gives: [0, 1].map(() => ({ items: new Map(), money: new Map() })), ok: [false, false], v: 1, seq: [0, 0], asked: !!other.user || !!other.gm };
    open.set(t.id, t);
    if (!t.asked) return tell(t);
    const text = other.gm ? `${me.name} wants to trade with ${other.name}. Nobody plays ${other.name} right now, so you answer.` : `${me.name} wants to trade with you.`;
    t.prompt = { type: "prompt", id: t.id, step: 1, scene: other.scene, name: other.name, title: "Trade", text, note: "", hidden: false,
      choices: [{ id: "yes", label: "Trade" }, { id: "no", label: "No" }] };
    for (const to of other.gm ? d.gms() : [other.user]) d.send({ ...t.prompt, to });
    d.send({ to: user, type: "trade-asked", text: other.gm ? `You asked to trade with ${other.name}. Nobody plays them right now: the GM answers.` : `You asked ${other.name} to trade.` });
  }

  async function answer(user, id, choice) {
    const t = open.get(id);
    const other = t?.sides[1];
    if (!t || !t.asked || (other.gm ? !d.gms().includes(user) : other.user !== user)) return d.send({ to: user, type: "prompt-done", id, step: 1 });
    if (gone(t)) return;
    if (choice !== "yes") return end(t, [`${other.name} doesn't want to trade now.`, ""]);
    if (other.gm) {
      const own = of(user);
      if (own?.asked) cancel(user); // their own question, which nobody has answered
      else if (own) { // one at a time: the question stays
        d.send({ to: user, type: "error", message: "Finish the trade you have open first." });
        return d.send({ ...t.prompt, to: user });
      }
      other.user = user;
    }
    t.asked = false;
    for (const to of other.gm ? d.gms() : [user]) d.send({ to, type: "prompt-done", id, step: 1 });
    await tell(t);
  }

  function cancel(user) {
    const t = of(user);
    if (!t || t.moving) return;
    const by = t.sides.find((s) => s.user === user).name;
    end(t, t.sides.map((s) => (s.user === user ? "Nothing was traded." : `${by} ended the trade: nothing was traded.`)));
  }

  const mine = (user, id) => {
    const t = open.get(id);
    if (!t) d.send({ to: user, type: "trade-closed", id: Number(id) || 0, text: "" }); // it ended while they were away
    const i = t && !t.asked ? t.sides.findIndex((s) => s.user === user) : -1;
    return i < 0 || t.moving || gone(t) ? [null, -1] : [t, i];
  };

  // items: { id: how many }, money: { path: how much }: everything this side gives now.
  async function offer(user, { id, seq, items, money }) {
    const [t, i] = mine(user, id);
    if (!t) return;
    const read = (o) => new Map(Object.entries(o && typeof o === "object" ? o : {}).map(([k, n]) => [k, Number(n)]).filter(([, n]) => Number.isFinite(n) && n > 0));
    const g = { items: read(items), money: read(money) };
    t.seq[i] = Number(seq) || 0;
    if (JSON.stringify([...g.items, ...g.money].sort()) !== JSON.stringify([...t.gives[i].items, ...t.gives[i].money].sort())) {
      t.gives[i] = g;
      t.v++;
      t.ok = [false, false]; // nobody has agreed to this yet
    }
    await tell(t);
  }

  // v: the state they saw. Once both have agreed to the same one, it is done.
  async function agree(user, { id, v, on }) {
    const [t, i] = mine(user, id);
    if (!t) return;
    if (Number(v) !== t.v) return tell(t, "Something changed: look again.");
    if (on && !t.gives.some((g) => g.items.size || g.money.size)) return;
    t.ok[i] = !!on;
    const o = t.sides[1 - i];
    if (!t.ok[i] || (o.user && !t.ok[1 - i])) return tell(t);
    if (t.busy) return; // it is on its way already
    t.busy = true;
    await d.alone(o.user, () => finish(t, i, Number(v))).finally(() => { t.busy = false; });
  }

  async function finish(t, i, v) {
    const o = t.sides[1 - i];
    if (!open.has(t.id) || v !== t.v || !t.ok[i] || (o.user && !t.ok[1 - i]) || gone(t)) return;
    if (!d.mayTrade(...t.sides)) {
      t.ok = [false, false];
      return tell(t, "It is somebody else's turn.");
    }
    await tell(t); // what they have may have changed since: then both have to look again
    if (!open.has(t.id) || v !== t.v) return;
    const sides = t.sides.map((s, k) => ({ ref: s.ref, name: s.name, gives: { items: [...t.gives[k].items], money: [...t.gives[k].money] } }));
    let result;
    t.moving = true; // from here on it doesn't matter who disconnects
    try {
      result = await d.foundry(run, { what: "move", arg: { sides } });
    } catch (e) {
      t.moving = false;
      t.ok = [false, false];
      t.v++;
      await tell(t, String(e.message).replace(/^page\.evaluate: (Error: )?/, "").split("\n")[0]);
      return;
    }
    end(t, t.sides.map(() => "Traded."));
    await d.done(t.sides, result);
  }

  return {
    // A GM came (back): the questions that wait for one.
    gmHere: (user) => { for (const t of open.values()) if (t.asked) again(t, user); },
    ask, answer, cancel, offer, agree, has: (id) => open.has(id),
    // Once a second: whoever left, or plays somebody else now, trades no more.
    check: () => { for (const t of [...open.values()]) if (!t.moving) gone(t); },
    // Their scene has another name now.
    renamed: (was, to) => { for (const t of open.values()) for (const s of t.sides) if (s.scene === was) s.scene = to; },
    // These characters changed in Foundry (ids of actors and tokens).
    async changed(ids) {
      for (const t of [...open.values()]) if (!t.asked && !t.moving && t.sides.some((s) => ids.has(s.ref.tokenId || s.ref.actorId))) await tell(t);
    },
    // Takes a trade back (a turn that is reset): the same trade the other way round.
    back: (sides, result) => d.foundry(run, { what: "move", arg: { quiet: true, sides: sides.map((s, i) => ({ ref: s.ref, name: s.name, bank: s.bank, endless: s.endless, back: true, gives: {
      items: result[i].got.map(([id, n]) => [id, n]), money: result[i].money.filter(([, n]) => n > 0) } })) } }),
  };
}

module.exports = { install, run, keepIn, stayGone, trades };
