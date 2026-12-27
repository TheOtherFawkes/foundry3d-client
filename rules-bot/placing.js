// Items that characters put down in the world themselves: a torch on a wall, a rope on the floor. They lie in the
// same list as what the GM laid there (bot.js lootOf) and carry more:
//   k    a key that stays (the numbers of that list are new at every start). The GM's get one once a player moves them.
//   doc  the item itself, as it was on the character. Clients never get it.
//   by   the actor who put it down (who = their name): where it goes when the scene is deleted. Everybody within reach
//        may move it or take it.
//   lit  whether it shines (what it gives light like is the item's own light, core.js lightOf). Also on the GM's items.
// The upper half runs in Foundry's page, after trade.js: an item is always either on the character or in the scene,
// never both and never neither, whatever stops halfway.

const REACH = 5; // squares, from the character's body, unless the GM set another (Settings > Gameplay)
const LAG = 0.7; // squares a character may be further on than the bot knows

// ---------- In Foundry's page ----------

function install() {
  const T = globalThis.f3dTrade;
  const goodOf = (ref, itemId) => {
    const actor = T.actorOf(ref);
    if (!actor) throw new Error("Character not found in Foundry.");
    const e = T.goods(actor).items.find((x) => x.id === itemId), doc = e && actor.items.get(itemId);
    return { actor, e, doc };
  };
  const light = (o) => foundry3dCore.lightOf(o);

  // What the GM set for every item of a name: { look, act } (flag foundry3d.itemLooks of the bot's user, JSON: name in
  // lower case -> that), or null.
  const looksByName = () => { try { return JSON.parse(game.user?.flags?.foundry3d?.itemLooks || "{}") || {}; } catch { return {}; } };
  const lookSet = (item) => looksByName()[foundry3dCore.nameKey(item)] || null;
  const byRef = async (ref) => (ref.src === "world" ? game.items.get(ref.id) : game.packs.get(ref.src)?.getDocument(ref.id).catch(() => null));
  // The item meant ({ ref } or { doc }) and what is set for its name. set: that from now on; null: nothing any more.
  const look = async ({ ref, doc, set }) => {
    const item = doc || (ref && (await byRef(ref)));
    if (!item) throw new Error("That item is no longer in Foundry.");
    if (set !== undefined) {
      const { [foundry3dCore.nameKey(item)]: _, ...rest } = looksByName();
      await game.user.setFlag("foundry3d", "itemLooks", JSON.stringify(set ? { ...rest, [foundry3dCore.nameKey(item)]: set } : rest));
    }
    return { name: item.name, light: light(item), set: lookSet(item) };
  };

  // What they are about to put down. itemId "" = their torch (the one L takes in the hand). null: they have none.
  const info = ({ ref, itemId }) => {
    const actor = T.actorOf(ref);
    if (!actor) throw new Error("Character not found in Foundry.");
    let id = itemId;
    if (!id) {
      const torch = foundry3dCore.torchOf(actor)?.item;
      const all = T.goods(actor).items.filter((e) => light(actor.items.get(e.id)));
      id = (all.find((e) => e.id === torch?.id) || all[0])?.id;
    }
    const { e, doc } = goodOf(ref, id);
    if (!doc) return null;
    return { id, name: doc.name, count: e.stack ? T.count(doc) : 1, light: light(doc), set: lookSet(doc) };
  };

  // Off the character and into the scene. l = its entry without what only the item says. all: the whole stack.
  const place = async ({ ref, itemId, all, fileName, l }) => {
    await T.repair();
    const { actor, e, doc } = goodOf(ref, itemId);
    const have = doc ? T.count(doc) : 0;
    if (!doc || (e.stack && !(have > 0))) throw new Error("You no longer have that.");
    const n = all || !e.stack || have <= 1 ? have : 1, whole = n === have;
    const o = doc.toObject();
    for (const [p, v] of Object.entries(e.changes || {})) foundry.utils.setProperty(o, p, v);
    if (typeof o.system?.quantity === "number") o.system.quantity = n;
    const entry = { ...l, name: o.name, count: e.stack ? n : 1, doc: o };
    const log = [{ ref, gone: whole ? [doc.toObject()] : [], made: [], back: whole ? [] : [[itemId, have]], money: [] }, { laid: [fileName, l.k, null] }];
    await T.safely(log, async () => {
      await T.setLaid(fileName, l.k, entry);
      if (!whole) return actor.updateEmbeddedDocuments("Item", [{ _id: itemId, "system.quantity": have - n }]);
      if (e.changes && Object.keys(e.changes).length) await actor.updateEmbeddedDocuments("Item", [{ _id: itemId, ...e.changes }]); // (as in trade.js: out of its bag first)
      await actor.deleteEmbeddedDocuments("Item", [itemId]);
    });
    return { entry, light: light(o) };
  };

  // Out of the scene and onto a character. gone: that character isn't there any more.
  const take = async ({ ref, fileName, l }) => {
    await T.repair();
    const actor = T.actorOf(ref);
    if (!actor) return { gone: true };
    const o = foundry.utils.deepClone(l.doc);
    if (typeof o.system?.quantity === "number" && l.count > 0) o.system.quantity = Math.min(o.system.quantity, l.count) || o.system.quantity;
    // Onto a stack of the same, if there is one.
    const plain = (x) => JSON.stringify({ ...x.system, quantity: null });
    const good = new Set(T.goods(actor).items.filter((e) => e.stack).map((e) => e.id));
    const have = typeof o.system?.quantity === "number" ? actor.items.find((i) => good.has(i.id) && i.type === o.type && i.name === o.name && typeof i.system?.quantity === "number" && plain(i.toObject()) === plain(o)) : null;
    if (!have && (!o._id || actor.items.get(o._id))) o._id = foundry.utils.randomID();
    const log = [{ ref, gone: [], made: have ? [] : [o._id], back: have ? [[have.id, have.system.quantity]] : [], money: [] }, { laid: [fileName, l.k, l] }];
    await T.safely(log, async () => {
      if (have) await actor.updateEmbeddedDocuments("Item", [{ _id: have.id, "system.quantity": have.system.quantity + o.system.quantity }]);
      else await actor.createEmbeddedDocuments("Item", [o], { keepId: true });
      await T.setLaid(fileName, l.k, null);
    });
    return { name: o.name, count: l.count };
  };

  // What each of these is like: { doc } or { ref } (the GM's) -> { light: { bright, dim, color } in metres or null, set }.
  const about = async ({ list }) => {
    const out = [];
    for (const { doc, ref } of list) {
      const item = doc || (ref && (await byRef(ref)));
      out.push(item ? { light: light(item), set: lookSet(item) } : { light: null, set: null });
    }
    return out;
  };

  // The bot stops waiting for one that takes long, and it goes on here all the same: over = all of those are through.
  const going = new Set();
  const seenOut = (f) => (arg) => {
    const p = f(arg);
    going.add(p);
    p.catch(() => {}).then(() => going.delete(p));
    return p;
  };
  const over = async () => { await Promise.allSettled(going); };
  globalThis.f3dPlacing = { info, place: seenOut(place), take: seenOut(take), look, about, over };
}

const run = ({ what, arg }) => globalThis.f3dPlacing[what](arg);

// ---------- In the bot ----------

// What an item looks like as long as the GM hasn't said: the first of these words in its name, as models of the
// library that comes with the game. Something that gives light and has none of them is a torch, all else a chest.
const M = "asset:bundled/clutter/fantasy-props-megakit/", W = "asset:bundled/clutter/medieval-weapons-pack/";
const LOOKS = [
  [/lantern|lamp/, "lantern"], [/candle/, M + "CandleStick.gltf"], [/torch/, M + "Torch_Metal.gltf"],
  [/crossbow|bow\b/, W + "Bow_Wooden.obj"], [/dagger|knife|dirk/, W + "Dagger.obj"], [/zwei|great ?sword|two-hand/, W + "Sword_Big.obj"],
  [/sword|blade|sabre|scimitar|rapier|femur/, W + "Sword.obj"], [/pick ?axe/, M + "Pickaxe_Bronze.gltf"], [/axe|cleaver/, W + "Axe.obj"],
  [/hammer|mace|club|flail|maul/, W + "Hammer_Double.obj"], [/shield/, M + "Shield_Wooden.gltf"],
  [/rope|chain/, M + "Rope_1.gltf"], [/potion|elixir|poison|vial|antidote/, M + "Potion_1.gltf"], [/bottle|flask|wine|oil/, M + "Bottle_1.gltf"],
  [/scroll|map|letter|note\b|parchment/, M + "Scroll_1.gltf"], [/book|tome|grimoire|diary|bible/, M + "Book_5.gltf"],
  [/key\b/, M + "Key_Metal.gltf"], [/coin|silver|gold\b/, M + "Coin_Pile.gltf"], [/pouch|purse/, M + "Pouch_Large.gltf"],
  [/\bbag|sack|pack\b/, M + "Bag.gltf"], [/bucket|pail/, M + "Bucket_Wooden_1.gltf"], [/crate|box/, M + "Crate_Wooden.gltf"], [/barrel|keg/, "barrel"],
];
function usualLook(name, light) {
  const n = String(name).toLowerCase();
  return LOOKS.find(([re]) => re.test(n))?.[1] || (light ? M + "Torch_Metal.gltf" : "chest");
}

// How an item can move while it lies there: client/item_moves.gd says what the words mean, "clip:..." is an animation
// of its model.
const cleanAct = (a) => (typeof a === "string" && /^([a-z]{1,30}|clip:[^\u0000-\u001f]{1,100})$/.test(a) ? a : "");

const flat = (n) => Math.round(Number(n) * 100) / 100;
// How far a place is from a body that stands at p (its height counts from the feet up to the shoulders).
function far(p, at) {
  const y = (Number(at.y) || 0) + (Number(at.h) || 0), foot = Number(p.y) || 0;
  return Math.hypot(at.x - p.x, at.z - p.z, Math.max(0, y - foot - 1.2, foot - y));
}

// on = what this needs of bot.js: foundry, send, metres, body(from) -> who they act as { s, ref, key (of its player, ""), by },
//   may(from), turn(from) -> their turn or null, one(work) = one move of items at a time, list(scene), changed(scene),
//   doubt(scene, k, then, key): Foundry didn't answer whether this one came or went; then(lies there) once it is known.
//     key = the player whose character gives or takes it,
//   nextId(), lies(entry), gm(from), done(from, body) (sheets),
//   passing(scene, entries) tells everybody where they are just now, forget(k): it can't come back by undo
function placing(on) {
  const list = (scene) => on.list(scene);
  const page = (what, arg) => on.foundry(run, { what, arg });
  const sure = (what, arg, then, key) => page(what, arg).catch((e) => {
    if (e.cut) on.doubt(arg.fileName, arg.l.k, then, key); // (it may still be done there)
    throw e;
  });
  const squares = (l) => (l ? [flat(l.bright / on.metres), flat(l.dim / on.metres), l.color] : null);
  const reach = () => on.reach() ?? REACH;
  const put = (l, light) => {
    const lt = squares(light);
    if (lt) l.lt = lt;
    else delete l.lt;
  };
  const seen = (i) => ({ look: i.set?.look || usualLook(i.name, i.light), act: i.set?.act || "" });
  const spot = (msg) => {
    const at = { x: flat(msg.x), z: flat(msg.z), y: flat(msg.y || 0) };
    if (!Object.values(at).every(Number.isFinite)) throw new Error("Pick a spot.");
    return at;
  };
  const near = (from, b, l) => {
    if (!on.gm(from) && far(b.s.at || b.s.position, l) > reach() + LAG) throw new Error("That is out of your reach.");
  };
  // One of the items here, whoever laid it.
  const placedOne = async (from, b, id) => {
    const l = (await list(b.s.scene)).find((o) => o.id === String(id));
    if (!l) throw new Error("Somebody else has taken it already.");
    l.k ||= newKey(); // (what the GM laid has none yet: Reset turn finds it again by this)
    return l;
  };
  const newKey = () => "p" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  // (Older ones of the GM's have a wrong height: only games know the floor they lie on.)
  const asSeen = (b, l) => (l.doc ? l : { ...l, y: (b.s.at || b.s.position).y, h: 0 });
  const saves = new Map(); // scene -> timer: moves that came without a last one

  return {
    far, reach,
    // What one of their items is called and looks like.
    async seen(ref, itemId) {
      const i = await page("info", { ref, itemId });
      if (!i) throw new Error("You no longer have that.");
      return { name: i.name, count: i.count, ...seen(i), lt: squares(i.light) };
    },
    // P or a Place button: what the game shows at the crosshair until they click.
    async ask(from, msg) {
      const b = on.body(from);
      const i = await page("info", { ref: b.ref, itemId: String(msg.itemId || "") });
      if (!i) throw new Error(msg.itemId ? "You no longer have that." : "You have no torch.");
      on.send({ to: from, type: "place-ready", itemId: i.id, name: i.name, count: i.count, ...seen(i), lt: squares(i.light), reach: reach() });
    },
    async place(from, msg) {
      const b = on.body(from), scene = b.s.scene;
      if (msg.scene !== scene) return; // (they are in another one by now)
      if (!on.may(from)) throw new Error("Wait for your turn.");
      const to = { ...spot(msg), ...on.lies(msg) };
      near(from, b, to);
      if (!msg.itemId) throw new Error("You no longer have that.");
      await this.drop({ b, itemId: String(msg.itemId), all: msg.all === true, scene, spot: to, lit: msg.lit !== false, turn: on.turn(from) });
      await on.done(from, b);
    },
    // Off this character (b = as on.body) and into the scene, put down or thrown (throwing.js). turn: whose Reset turn takes it
    // back, or null. before: called with its entry before anybody sees it.
    async drop({ b, itemId, all, scene, spot: to, lit, turn, before }) {
      const l = { id: on.nextId(), k: newKey(), by: b.by, who: b.s.character.name, ...to };
      await on.one(async () => {
        const i = await page("info", { ref: b.ref, itemId });
        if (!i) throw new Error("You no longer have that.");
        l.look = usualLook(i.name, i.light);
        if (i.light) l.lit = lit ? 1 : 0;
        const ours = (there = true) => { if (there && turn) (turn.placed ||= []).push({ k: l.k, scene }); };
        const { entry, light } = await sure("place", { ref: b.ref, itemId: i.id, all, fileName: scene, l }, ours, b.key);
        put(entry, light);
        entry.as = i.set;
        (await list(scene)).push(entry);
        ours();
      });
      before?.(l);
      await on.changed(scene);
    },
    // live: on the way, about five times a second; the last one comes without it.
    async move(from, msg) {
      const b = on.body(from), scene = b.s.scene;
      if (msg.scene !== scene) return;
      const l = await placedOne(from, b, msg.id);
      if (!on.may(from)) throw new Error("Wait for your turn.");
      const was = Object.fromEntries(["x", "z", "y", "r", "h", "s", "m", "lit"].map((k) => [k, l[k]]));
      const to = { ...spot(msg), ...on.lies(msg) };
      near(from, b, asSeen(b, l));
      near(from, b, to);
      const turn = on.turn(from);
      if (turn && !(turn.placed || []).some((p) => p.k === l.k) && !(turn.lootMoved ||= []).some((p) => p.k === l.k)) turn.lootMoved.push({ k: l.k, scene, was });
      for (const k of ["r", "h", "s", "m"]) delete l[k];
      Object.assign(l, to);
      if (msg.live !== true) return this.settle(scene);
      this.passing(scene, [l]);
    },
    // Tells everybody where these are just now, and stores it a little later if nothing else does.
    passing(scene, moved) {
      on.passing(scene, moved);
      clearTimeout(saves.get(scene));
      saves.set(scene, setTimeout(() => this.settle(scene).catch(() => {}), 2000));
    },
    async settle(scene) {
      clearTimeout(saves.get(scene));
      saves.delete(scene);
      await on.changed(scene);
    },
    // Lights it or puts it out. scene: the GM's own view.
    async light(from, msg, scene) {
      const items = await list(scene), ids = (Array.isArray(msg.ids) ? msg.ids : [msg.id]).map(String);
      const b = on.gm(from) ? null : on.body(from);
      for (const id of ids) {
        const l = b ? await placedOne(from, b, id) : items.find((o) => o.id === id);
        if (!l) continue;
        if (b) {
          near(from, b, asSeen(b, l));
          if (!on.may(from)) throw new Error("Wait for your turn.");
          const turn = on.turn(from);
          if (turn && !(turn.placed || []).some((p) => p.k === l.k) && !(turn.lootMoved ||= []).some((p) => p.k === l.k)) {
            turn.lootMoved.push({ k: l.k, scene, was: Object.fromEntries(["x", "z", "y", "r", "h", "s", "m", "lit"].map((k) => [k, l[k]])) });
          }
        }
        l.lit = msg.lit ? 1 : 0;
      }
      await on.changed(scene);
    },
    // Back to whoever takes it. Returns false if it isn't there any more.
    async take(from, b, id) {
      const scene = b.s.scene;
      let l = null;
      await on.one(async () => {
        const items = await list(scene);
        l = items.find((o) => o.id === id);
        if (!l) return;
        near(from, b, l);
        const turn = on.turn(from);
        const { lt, as, ...entry } = l;
        const ours = (there = false) => { if (!there && turn) turn.lootTaken.push({ l, scene }); };
        if ((await sure("take", { ref: b.ref, fileName: scene, l: entry }, ours, b.key)).gone) throw new Error("Character not found in Foundry.");
        items.splice(items.indexOf(l), 1);
        ours();
      });
      if (!l) return false;
      await on.changed(scene);
      await on.done(from, b);
      on.send({ to: from, type: "away-notice", text: `You have ${l.count > 1 ? l.count + " x " : ""}${l.name} again.` });
      return true;
    },
    // Reset turn, once the character has everything again: what was placed is gone, what was moved lies as before.
    async back(p) {
      const scenes = new Set();
      for (const { k, scene } of (p.placed || []).splice(0)) {
        const items = await list(scene), i = items.findIndex((l) => l.k === k);
        if (i >= 0) items.splice(i, 1);
        on.forget(k);
        scenes.add(scene);
      }
      for (const { k, scene, was } of (p.lootMoved || []).splice(0)) {
        const l = (await list(scene)).find((o) => o.k === k);
        if (!l) continue;
        for (const [key, v] of Object.entries(was)) if (v === undefined || v === null) delete l[key]; else l[key] = v;
        scenes.add(scene);
      }
      return scenes;
    },
    // The scene is deleted: everybody has their things again.
    async giveBack(scene) {
      await on.one(async () => {
        const items = await list(scene);
        for (const { lt, as, ...l } of items.filter((o) => o.doc && o.by)) {
          const r = await sure("take", { ref: { actorId: l.by }, fileName: scene, l }).catch((e) => console.warn(`Could not give ${l.name} back: ${e.message}`));
          if (r && !r.gone) items.splice(items.findIndex((o) => o.k === l.k), 1);
        }
      });
    },
    // What the items of a scene give light like and look like, asked anew. as = what is set for everything of its name.
    async shine(items) {
      const all = await page("about", { list: items.map(({ doc, ref }) => ({ doc, ref })) });
      items.forEach((l, i) => { put(l, all[i].light); l.as = all[i].set; });
    },
    // The GM's "Looks like" and "Animation". l: the laid one that is meant, else ref. set: for every item of its name
    // (null: as usual again).
    async look({ l, ref, set }) {
      const i = await page("look", { ref: l ? l.ref : ref, doc: l?.doc, set });
      return { ...seen(i), ...(l ? this.shown(l) : {}), name: i.name, usual: seen(i), set: !!i.set };
    },
    // How a laid one is shown: as the GM made this very one, else as all of its name, else as it was put down.
    shown: (l) => ({ look: (!l.own && l.as?.look) || l.look, act: (l.own ? l.act : l.as?.act ?? l.act) || "" }),
  };
}

module.exports = { install, run, placing, usualLook, cleanAct, far, REACH };
