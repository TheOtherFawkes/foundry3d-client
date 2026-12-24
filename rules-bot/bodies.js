// Bodies stay where somebody died, and what they carry can be taken. These functions run INSIDE the
// bot's Foundry page (see foundry.js): each can only use Foundry's globals and its one argument.
//
// A dead creature is its own body: its token stays. A player's dead character is its body for as long
// as it stands in the scene; when it leaves (its player goes on with another one, the players are shown
// another scene), a token of the same actor stays behind: flags.foundry3d { enemy, body, scene, rot, look }.
// Being the same actor, it has the same items. Nothing in this file knows a game system: what can be
// taken, the rules module says (`loot`, systems/README.md).

// Characters that leave their scene: list [{ actorId, tokenId, scene, x, z, y, rot, look }]. The dead ones
// leave a body, unless they have one or the GM took it away. Returns the actor ids of all that are dead.
async function leaveBodies({ sceneId, list }) {
  const rule = globalThis.foundry3dRules?.fallen;
  const isDead = (a) => (rule ? rule({ actor: a })?.state === "dead" : Number(a.system?.hp?.max ?? 0) > 0 && Number(a.system?.hp?.value ?? 0) <= 0);
  const scene = game.scenes.get(sceneId);
  const { size } = scene.grid, d = scene.dimensions;
  const dead = [];
  for (const c of list) {
    const actor = game.actors.get(c.actorId), token = scene.tokens.get(c.tokenId);
    if (!actor || !token || !isDead(actor)) continue;
    dead.push(actor.id);
    if (!c.scene || actor.getFlag("foundry3d", "bodyGone") || scene.tokens.some((t) => t.flags?.foundry3d?.body && t.actorId === actor.id)) continue;
    const o = token.toObject();
    delete o._id;
    const half = ((o.width || 1) * size) / 2;
    Object.assign(o, {
      actorLink: true, hidden: false,
      x: Math.round(d.sceneX + d.sceneWidth / 2 + c.x * size - half), y: Math.round(d.sceneY + d.sceneHeight / 2 + c.z * size - half),
      elevation: Math.round((c.y || 0) * (scene.grid.distance || 1) * 100) / 100,
    });
    o.flags = { ...o.flags, foundry3d: { enemy: true, body: true, type: "actor:" + actor.id, scene: c.scene, rot: c.rot || 0, model: "", look: c.look ? JSON.stringify(c.look) : "" } };
    await scene.createEmbeddedDocuments("Token", [o]);
  }
  return dead;
}

// The GM takes a player's dead character out of the scene: no body, until it lives again. False = it isn't dead.
async function removeBody({ actorId }) {
  const rule = globalThis.foundry3dRules?.fallen;
  const actor = game.actors.get(actorId);
  if (!actor || rule?.({ actor })?.state !== "dead") return false;
  await actor.setFlag("foundry3d", "bodyGone", true);
  return true;
}

// Bodies of characters that live again: [{ tokenId, actorId, scene, x, z, y }].
async function risen({ sceneId }) {
  const rule = globalThis.foundry3dRules?.fallen;
  const isDead = (a) => (rule ? rule({ actor: a })?.state === "dead" : Number(a.system?.hp?.max ?? 0) > 0 && Number(a.system?.hp?.value ?? 0) <= 0);
  const scene = game.scenes.get(sceneId);
  const { size } = scene.grid, d = scene.dimensions;
  return scene.tokens.filter((t) => t.flags?.foundry3d?.body && t.actor && !isDead(t.actor)).map((t) => ({
    tokenId: t.id, actorId: t.actorId, scene: t.flags.foundry3d.scene || "",
    x: (t.x + (t.width * size) / 2 - d.sceneX - d.sceneWidth / 2) / size,
    z: (t.y + (t.width * size) / 2 - d.sceneY - d.sceneHeight / 2) / size,
    y: (Number(t.elevation) || 0) / (scene.grid.distance || 1),
  }));
}

// What a body carries, and taking it. who: { tokenId } or { actorId, at } (a player's character that lies in
// its scene). taker: { actorId } or { sceneId, tokenId }; near: where they stand, { scene, x, z, y }.
// take: null (only look), or { all: true } or { items: [ids], money: [paths] }.
// Returns { name, items, money, note, taken }; taken = what putBack needs, or null.
async function body({ sceneId, who, taker, near, take }) {
  const rules = globalThis.foundry3dRules || {};
  const get = foundry.utils.getProperty;
  const isDead = (a) => (rules.fallen ? rules.fallen({ actor: a })?.state === "dead" : Number(a.system?.hp?.max ?? 0) > 0 && Number(a.system?.hp?.value ?? 0) <= 0);
  if (take) await globalThis.f3dTrade.repair(); // (trade.js)
  const scene = game.scenes.get(sceneId);
  const token = who.tokenId ? scene.tokens.get(who.tokenId) : null;
  const actor = who.tokenId ? token?.actor : game.actors.get(who.actorId);
  if (!actor || (token && (token.flags?.foundry3d?.scene || "") !== near.scene)) throw new Error("That body is gone.");
  const name = token?.name || actor.name;
  // (as getPositions counts a creature: no hit points left)
  if (!(token && !token.flags.foundry3d.body ? Number(actor.system?.hp?.max ?? 0) > 0 && Number(actor.system?.hp?.value ?? 0) <= 0 : isDead(actor))) throw new Error(`${name} isn't dead.`);
  const { size } = scene.grid, d = scene.dimensions;
  const at = token ? {
    x: (token.x + (token.width * size) / 2 - d.sceneX - d.sceneWidth / 2) / size,
    z: (token.y + (token.width * size) / 2 - d.sceneY - d.sceneHeight / 2) / size,
    y: (Number(token.elevation) || 0) / (scene.grid.distance || 1),
  } : who.at;
  if (Math.hypot(at.x - near.x, at.z - near.z) > 3 || Math.abs((at.y || 0) - (near.y || 0)) > 1.5) throw new Error(`${name} is too far away.`);

  // Without the rule: every item that has a number, a weight or a price.
  const loot = () => {
    const r = rules.loot?.({ actor }) || {
      items: actor.items.contents.filter((i) => ["quantity", "weight", "price"].some((k) => i.system?.[k] !== undefined)).map((i) => ({ id: i.id, stack: true })),
    };
    return { items: r.items || [], money: (r.money || []).filter((m) => Number(m.n) > 0) };
  };
  let note = "", taken = null;
  if (take) {
    const to = taker.tokenId ? game.scenes.get(taker.sceneId)?.tokens.get(taker.tokenId)?.actor : game.actors.get(taker.actorId);
    if (!to) throw new Error("Character not found in Foundry.");
    if (to === actor) throw new Error("That is your own body.");
    if (rules.fallen?.({ actor: to })) throw new Error("You can't do that now.");
    const now = loot();
    const items = now.items.filter((e) => take.all || (take.items || []).includes(e.id)).filter((e) => actor.items.get(e.id));
    const money = now.money.filter((m) => (take.all || (take.money || []).includes(m.path)) && get(to, m.path) !== undefined);
    const got = [];
    if (items.length || money.length) {
      taken = { items: items.map((e) => actor.items.get(e.id).toObject()), money: money.map((m) => [m.path, Number(m.n)]) };
      const alike = (a, b) => {
        const plain = (o, e) => {
          const s = foundry.utils.deepClone(o);
          for (const p of ["system.quantity", ...Object.keys(e.changes || {})]) foundry.utils.setProperty(s, p, null);
          return JSON.stringify(s.system);
        };
        return (e) => plain(a, e) === plain(b, e);
      };
      const make = [], more = [];
      for (const e of items) {
        const o = actor.items.get(e.id).toObject();
        for (const [p, v] of Object.entries(e.changes || {})) foundry.utils.setProperty(o, p, v); // as it is once taken, such as in nobody's hand
        const n = o.system?.quantity;
        got.push((typeof n === "number" && n !== 1 ? n + " x " : "") + o.name);
        const have = e.stack && typeof n === "number" ? to.items.find((i) => i.type === o.type && i.name === o.name && typeof i.system?.quantity === "number" && alike(i.toObject(), o)(e)) : null;
        if (have) more.push([have, n]);
        else {
          o._id = foundry.utils.randomID();
          make.push(o);
        }
      }
      const of = (a) => Number(a) || 0;
      // Never lost and never twice, wherever this is cut off (trade.js).
      const log = [
        { ref: who.tokenId ? { sceneId, tokenId: who.tokenId } : { actorId: who.actorId }, gone: taken.items, made: [], back: [], money: money.map((m) => [m.path, of(get(actor, m.path))]) },
        { ref: taker, gone: [], made: make.map((o) => o._id), back: [...new Map(more.map(([have]) => [have.id, have.system.quantity]))], money: money.map((m) => [m.path, of(get(to, m.path))]) },
      ];
      await globalThis.f3dTrade.safely(log, async () => {
        if (make.length) await to.createEmbeddedDocuments("Item", make, { keepId: true });
        const changes = items.filter((e) => e.changes).map((e) => ({ _id: e.id, ...e.changes }));
        if (changes.length) await actor.updateEmbeddedDocuments("Item", changes); // (the system may delete what is in a bag along with it)
        if (items.length) await actor.deleteEmbeddedDocuments("Item", items.map((e) => e.id));
        for (const [have, n] of more) await have.update({ "system.quantity": have.system.quantity + n });
        for (const m of money) {
          await actor.update({ [m.path]: 0 });
          await to.update({ [m.path]: of(get(to, m.path)) + Number(m.n) });
          got.push(`${m.n} ${m.label}`);
        }
      });
      note = "You took " + got.join(", ") + ".";
      const esc = (t) => String(t).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
      await ChatMessage.create({ speaker: ChatMessage.getSpeaker({ actor: to }), content: `<p>${esc(to.name)} takes ${esc(got.join(", "))} from the body of ${esc(name)}.</p>` })
        .catch((e) => console.warn("No chat line", e)); // (it is theirs all the same)
    } else {
      note = take.all ? "There is nothing left to take." : "That is gone: somebody was quicker.";
    }
  }

  const strip = (html) => String(html || "").replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").trim();
  const label = (type) => {
    const t = game.i18n.localize(CONFIG.Item?.typeLabels?.[type] || "");
    return t && !/^[A-Z]\w*\.\S+$/.test(t) ? t : type.replace(/^./, (c) => c.toUpperCase());
  };
  const left = loot();
  return {
    name, note, taken,
    items: left.items.map((e) => actor.items.get(e.id)).filter(Boolean)
      .map((i) => ({ id: i.id, name: i.name, type: label(i.type), n: typeof i.system?.quantity === "number" ? i.system.quantity : 1, text: strip(i.system?.description?.value ?? i.system?.description) }))
      .sort((a, b) => a.type.localeCompare(b.type) || a.name.localeCompare(b.name)),
    money: left.money.map((m) => ({ path: m.path, label: m.label, n: Number(m.n) })),
  };
}

// What was taken goes back on the body (a turn that is reset). who as in body().
async function putBack({ sceneId, who, taken }) {
  const actor = who.tokenId ? game.scenes.get(sceneId)?.tokens.get(who.tokenId)?.actor : game.actors.get(who.actorId);
  if (!actor) return false; // the GM removed it meanwhile
  const items = taken.items.filter((i) => !actor.items.get(i._id));
  if (items.length) await actor.createEmbeddedDocuments("Item", items, { keepId: true });
  for (const [path, n] of taken.money) await actor.update({ [path]: (Number(foundry.utils.getProperty(actor, path)) || 0) + n });
  return true;
}

// Which bodies in a scene are new or changed since the last call, and which are gone; seen: Map id -> text,
// brought up to date. (Runs in the bot, not in the page.)
function changes(seen, list) {
  const ids = new Set(list.map((b) => b.id));
  const gone = [...seen.keys()].filter((id) => !ids.has(id));
  for (const id of gone) seen.delete(id);
  const fresh = list.filter((b) => {
    const text = JSON.stringify(b);
    if (seen.get(b.id) === text) return false;
    seen.set(b.id, text);
    return true;
  });
  return { fresh, gone };
}

// A list in parts that each fit into one message.
function parts(list, max) {
  const out = [[]];
  let size = 0;
  for (const one of list) {
    const n = Buffer.byteLength(JSON.stringify(one)) + 1;
    if (size + n > max && out.at(-1).length) {
      out.push([]);
      size = 0;
    }
    size += n;
    out.at(-1).push(one);
  }
  return out;
}

module.exports = { leaveBodies, removeBody, risen, body, putBack, changes, parts };
