// What the buttons of the character sheet, and the abilities in the GM's Selection, do. By itself a button does what the
// rules module says. Its owner or the GM can give it another name, or a script of its own (macros.js) that runs in its
// place; PRESS "its name" inside that script is what it does by itself.
//
// Kept in Foundry as JSON text in the flag foundry3d.buttons, { key: { n: name, s: script } }: on the item where the button
// belongs to one (it goes along when somebody else gets the item), else on the actor.
// A button's key: what it does, a colon and which one: "attack:<item id>", "use:<item id>", "test:agility", "hp::-1".
// client/sheet.gd key_of makes the same keys. Nothing in this file knows a game system.

const keyOf = (a, useKinds) => {
  const kind = useKinds.includes(String(a?.kind)) ? "use" : String(a?.kind || "");
  const delta = Math.trunc(Number(a?.delta) || 0);
  return `${kind}:${a?.itemId || a?.ability || ""}${delta ? ":" + delta : ""}`;
};

// As people write it: capitals, spaces and quotes don't count.
const plain = (t) => String(t ?? "").replace(/["“”]/g, "").replace(/\s+/g, " ").trim().toLowerCase();

// Everything one can press: [{ name, action, choices }]. choices = [[text, { field: value }]] of what is picked beside it.
// The second of two items with the same name is "Dagger (2)" here; its base is "Dagger".
function list(sheet, abilities) {
  const parts = [sheet, ...(sheet?.tabs || [])].flatMap((t) => [...(t?.left || []), ...(t?.right || []), ...(t?.items || []).flatMap((i) => [{ row: i.row || [] }, { row: i.more || [] }])]).flatMap((b) => b.row || []);
  const forms = new Map(); // the action of a form's button
  for (const p of parts) if (p.button && p.form && !forms.has(p.form)) forms.set(p.form, p.action);
  const picks = (form) => parts.filter((p) => p.form === form && !p.button).flatMap((p) => (p.choice
    ? p.choice.map(([value, text]) => [text, { [p.field]: value }]) : p.tick ? [[p.tick, { [p.field]: true }]] : []));
  const out = [{ name: "Torch", action: { kind: "torch" }, choices: [] }];
  const add = (b) => {
    const same = out.filter((o) => plain(o.base || o.name) === plain(b.name));
    const id = b.action.itemId;
    if (!same.length) out.push(b);
    else if (id && same.every((o) => o.action.itemId && o.action.itemId !== id)) out.push({ ...b, base: b.name, name: `${b.name} (${same.length + 1})` });
  };
  for (const p of parts) {
    if (p.button) add({ name: String(p.key || p.button), action: p.form ? forms.get(p.form) : p.action || {}, choices: p.form ? picks(p.form) : [] });
    else if (p.choice && p.action && p.key) add({ name: String(p.key), action: p.action, choices: p.choice.map(([value, text]) => [text, { [p.field]: value }]) });
  }
  for (const a of abilities || []) {
    const [, kind, id] = /^(\w+):(.*)$/.exec(a.id) || [];
    if (kind) add({ name: a.name, action: kind === "test" ? { kind, ability: id } : { kind, itemId: id } });
  }
  return out;
}

// The action of the button with this name. withs = the texts of what is picked beside it. mine(action) = it is a button whose
// own script presses it: of several with that name it is the one that is meant.
function find(buttons, name, withs = [], mine = () => false) {
  const bare = (n) => plain(n).replace(/ \(\d+\)$/, ""); // (its number changes when the other one is gone)
  const b = buttons.find((o) => bare(o.base || o.name) === bare(name) && mine(o.action)) || buttons.find((o) => plain(o.name) === plain(name));
  if (!b) throw new Error(`There is no button "${name}" on the sheet.`);
  const action = { ...b.action };
  for (const w of withs) {
    const c = (b.choices || []).find(([t]) => plain(t) === plain(w)) || (b.choices || []).find(([t]) => plain(t).startsWith(plain(w)));
    if (!c) throw new Error(`"${b.name}" has no choice "${w}".`);
    Object.assign(action, c[1]);
  }
  return { name: b.name, action };
}

// ---- In Foundry's page ----

// The changed buttons of an actor: { key: { n, s } }. set: { key, entry } changes one first (entry null = as it was).
// kind: also for the kind a creature was placed from, so that new ones have it.
async function kept({ actorId, sceneId, tokenId, set, kind }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const read = (doc) => { try { return JSON.parse(doc.getFlag("foundry3d", "buttons") || "{}") || {}; } catch { return {}; } };
  if (set) {
    const [, what, id, delta] = /^([\w-]+):([^:]*)(?::(-?\d+))?$/.exec(set.key) || [];
    if (!what) throw new Error("There is no such button.");
    const base = kind && actor.isToken ? game.actors.get(actor.id) : null;
    for (const one of base ? [base, actor] : [actor]) {
      const item = one.items.get(id);
      const all = read(item || one), key = item ? what + (delta ? ":" + delta : "") : set.key;
      if (set.entry) all[key] = set.entry;
      else delete all[key];
      await (item || one).update({ "flags.foundry3d.buttons": JSON.stringify(all) });
    }
  }
  const out = { ...read(actor) };
  for (const i of actor.items) {
    for (const [k, e] of Object.entries(read(i))) {
      const [what, delta] = k.split(":");
      out[`${what}:${i.id}${delta ? ":" + delta : ""}`] = e;
    }
  }
  return out;
}

// Gives (delta over 0) or takes hit points: [{ i: index in who, before, hp, maxHp, dead }].
async function hitPoints({ who, delta }) {
  const out = [];
  for (const [i, r] of who.entries()) {
    const actor = r.tokenId ? game.scenes.get(r.sceneId)?.tokens.get(r.tokenId)?.actor : game.actors.get(r.actorId);
    if (!actor || !foundry3dCore.hpPath(actor)) continue;
    const { value: before, max } = foundry3dCore.hp(actor);
    const low = globalThis.foundry3dRules?.lowestHp?.({ actor }) ?? 0;
    const hp = Math.max(Math.min(low, before), Math.min(before + delta, Math.max(max, before)));
    await actor.update(foundry3dCore.setHp(actor, hp));
    out.push({ i, before, hp, maxHp: max, dead: foundry3dCore.isDead(actor) });
  }
  return out;
}

module.exports = { keyOf, plain, list, find, kept, hitPoints };
