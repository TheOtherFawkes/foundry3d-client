// Checks what somebody carries (Mörk Borg): the character window says how much, why and what it costs them, a player and the
// GM change what a thing weighs, and the GM switches the penalty off. Real players' and GM's games with clicks and typing,
// with the whole rules bot around a small stand-in for Foundry:
//   node tools/check_weight.js [gm]     (gm: without the player's own changes; LOG=1: what they say; SHOTS=<folder> under xvfb-run: pictures;
//                                   MB=<source of the Foundry system>: with its own code for the weights)
const fs = require("fs");
const path = require("path");
const { wait, check, until, newId, clone, Hooks, Doc, Actor, relay, newWorld, server, startBot, startGame, problems } = require("./stand_in");
if (!process.env.LOG) console.warn = console.error = () => {};
const part = process.argv[2] || "";
let track = true; // the Foundry system's own setting

class Item extends Doc {
  documentName = "Item";
  prepareDerivedData() {}
  getRollData() { return this.system; }
  toObject() { const { id, name, type, img, system, flags } = this; const { totalCarryWeight, hasContainer, ...own } = system; return clone({ _id: id, name, type, img, system: own, flags }); }
}
globalThis.Item = Item;
// As the system counts: rounded up for each item, what is in a bag with the bag, a bag that weighs 0 not at all.
const own = {
  item: {
    get carried() { return this.system.carried === undefined || (this.system.carryWeight === 0 ? false : this.system.carried); },
    get totalCarryWeight() { return this.system.totalCarryWeight || 0; },
    prepareActorItemDerivedData(actor) {
      const all = (i) => Math.ceil((i.system.carryWeight || 0) * (i.system.quantity || 1));
      this.container = actor.items.find((i) => i.type === "container" && i.system.items.includes(this.id)) || null;
      this.system.totalCarryWeight = this.type === "container" ? this.system.items.reduce((n, id) => n + all(actor.items.get(id)), 0) + this.system.carryWeight : all(this);
    },
  },
  actor: {
    normalCarryingCapacity() { return this.system.abilities.strength.value + 8; },
    carryingWeight() { return this.items.filter((i) => CONFIG.MB.itemEquipmentTypes.includes(i.type) && i.carried && !i.container).reduce((n, i) => n + i.totalCarryWeight, 0); },
    isEncumbered() { return track && this.carryingWeight() > this.normalCarryingCapacity(); },
  },
};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    const { d } = relay[shown];
    if (d.to !== "all" && d.to !== id) continue;
    // The stand-in has no playlists: what the Music window asks for fails there.
    if (d.type === "error" && !/^Foundry couldn't do that\. What it said/.test(d.message)) errors.push(d.message);
    games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  Doc.prototype.getFlag = function (s, k) { return k.split(".").reduce((o, p) => o?.[p], this.flags?.[s]); };
  Hooks.callAll = Hooks.call;
  Object.assign(CONFIG.MB, { systemName: "morkborg", itemEquipmentTypes: ["ammo", "armor", "container", "misc", "scroll", "shield", "weapon"], equippableItemTypes: [], droppableItemTypes: [], plusMinusItemTypes: [],
    allowedContainerItemTypes: [], itemTypes: { container: "container", armor: "armor", class: "class" } });
  globalThis.DOMParser = class { parseFromString(t) { return { body: { nodeType: 1, tagName: "BODY", childNodes: [{ nodeType: 3, textContent: t.replace(/<[^>]*>/g, "") }], textContent: t.replace(/<[^>]*>/g, ""), getAttribute: () => null, classList: { contains: () => false } }, querySelector: () => null }; } };
  game.settings.settings.set("morkborg.trackCarryingCapacity", { default: true });
  const get = game.settings.get;
  game.settings.get = (m, k) => (k === "trackCarryingCapacity" ? track : get(m, k));
  game.settings.set = async (_m, k, v) => { if (k === "trackCarryingCapacity") track = v; };
  let from = own;
  if (process.env.MB) {
    const source = (f) => new Function("Actor", "Item", "trackCarryingCapacity", fs.readFileSync(path.join(process.env.MB, "module", f), "utf8")
      .replace(/^import [^;]*;/gm, "").replace("export class", "return class"))(class {}, class {}, () => track).prototype;
    from = { actor: source("actor/actor.js"), item: source("item/item.js") };
  }
  const lend = (to, src, names) => { for (const n of names) if (Object.getOwnPropertyDescriptor(src, n)) Object.defineProperty(to, n, Object.getOwnPropertyDescriptor(src, n)); };
  lend(Item.prototype, from.item, ["carried", "totalCarryWeight", "prepareActorItemDerivedData", "isEquipment", "isContainer", "hasContainer", "carryWeight", "quantity", "items", "containerSpace",
    "_getTotalCarryWeight", "_getItemContainer", "_getItemsData", "_getTotalContainerSpace"]);
  lend(Actor.prototype, from.actor, ["normalCarryingCapacity", "carryingWeight", "isEncumbered"]);
  // Foundry works these out anew after every change.
  const count = Actor.prototype.carryingWeight;
  Actor.prototype.carryingWeight = function () { this.items.forEach((i) => i.prepareActorItemDerivedData(this)); return count.call(this); };
  Actor.prototype.addItem = function (i) { const d = new Item({ type: "misc", ...clone(i), system: { quantity: 1, carryWeight: 1, carried: true, description: "", ...(i.type === "container" ? { items: [] } : {}), ...clone(i.system) }, id: newId("item") });
    for (const k of ["parent", "container"]) Object.defineProperty(d, k, { value: k === "parent" ? this : null, writable: true }); this.items.push(d); return d; };
  Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };

  const gret = await Actor.create({ name: "Gret", type: "character", ownership: { default: 0, p1: 3 }, items: [
    { type: "weapon", name: "Flail", system: { equipped: true, weaponType: "melee", damageDie: "d8", handed: 1 } },
    { type: "ammo", name: "Arrow", system: { quantity: 20, carryWeight: 0.5 } },
    { name: "Rope" }, { type: "container", name: "Sack" }, { name: "Lard", system: { quantity: 2 } }],
    system: { hp: { value: 5, max: 5 }, silver: 3, abilities: { strength: { value: 1 }, agility: { value: 0 }, presence: { value: 0 }, toughness: { value: 0 } } } });
  const item = (n) => gret.items.find((i) => i.name === n);
  await item("Sack").update({ "system.items": [item("Lard").id] });
  await game.users.get("p1").update({ character: gret.id });
  const bot = startBot("Object.assign(globalThis.foundry.utils, { getProperty: (o, p) => p.split('.').reduce((x, k) => x?.[k], o), setProperty: (o, p, v) => { const ks = p.split('.'), l = ks.pop(); ks.reduce((x, k) => (x[k] ??= {}), o)[l] = v; } }); await page.exposeFunction('__f3dJournal', () => {}); await page.evaluate(Journal.install); window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls);", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1600, 900] }); await games[id].ask({ join: 1 }); return games[id]; };
  const [gm, mike] = await Promise.all(["gm", "p1"].map(enter));
  await until(() => gm.see("m.joined"), "the GM is in", 40);
  await until(() => mike.see("m.joined and m.load_state == ''"), "the player is in", 40);
  const words = (g) => g.see(`m.sheet.panel.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)`);
  const has = async (g, ...l) => { const w = await words(g); return l.every((t) => w.some((x) => (t instanceof RegExp ? t.test(x) : x === t))); };
  const click = async (g, code) => { const [x, y, w, h] = await g.see(code); await g.ask({ mouse: { at: [[x + Math.min(w / 2, 60), y + h / 2]] } }); };
  const penalty = () => bot.run(`foundry(({ id }) => foundry3dRules.testPenalty({ actor: game.actors.get(id), ability: "strength" }), { id: "${gret.id}" })`);

  // ---------- How much, and why ----------
  await mike.ask({ key: "C" });
  await until(() => has(mike, "Carrying 15 of 9", "6 too much: Strength and Agility tests DR +2"), "the tab Character says how much and what it costs");
  check((await penalty()) === 2, "and that is what counts");
  await wait(500);
  await mike.shot("weight character");
  await mike.press("Items");
  await until(() => has(mike, "Carrying 15 of 9", "6 too much: Strength and Agility tests DR +2", "d8, right hand, weight 1", "x20, weight 10 (20 x 0.5)", "x1, weight 3 with what is in it", "x2, weight 2 (2 x 1), in Sack"),
    "the tab Items says it for each thing: " + (await words(mike)).filter((t) => /weight|Carry/i.test(t)).join(" | "));
  const list = `m.sheet.lists["items"]`, field = `${list}._buttons.find_children("*", "LineEdit", true, false)[0]`;
  const row = (name) => `(func(): var r = ${list}._list.get_children().filter(func(c): return c.has_meta("item") and c.get_meta("item")["name"] == "${name}")[0]; return r.get_global_rect()).call()`;
  const type = async (g, code, text) => { await click(g, `${code}.get_global_rect()`); await g.ask({ do: `${code}.select_all()` }); await g.ask({ type: text }); };
  // ---------- The player changes one ----------
  if (part !== "gm") {
  await click(mike, row("Arrow"));
  await until(() => has(mike, "Weight of one"), "a click on the arrows shows what one weighs, to change");
  await mike.shot("weight items");
  check(await mike.see(`${field}.text == "0.5"`), "as it is now");
  await type(mike, field, "0.1");
  await bot.run(`sendSheets("p1")`); await wait(400);
  check(item("Arrow").system.carryWeight === 0.5 && await mike.see(`${field}.text == "0.1" and ${field}.has_focus()`), "a fresh sheet leaves what is being typed alone, and doesn't save it");
  await mike.ask({ key: "Escape" }); await wait(300);
  check(item("Arrow").system.carryWeight === 0.5 && await mike.see(`${field}.text == "0.5" and m.sheet.is_open()`), "Esc puts back what it was: " + item("Arrow").system.carryWeight);
  await type(mike, field, "0,1");
  await mike.ask({ key: "Enter" });
  await until(() => item("Arrow").system.carryWeight === 0.1, "typed and Enter: it is in Foundry, 0,1 is 0.1");
  await until(() => has(mike, "Carrying 7 of 9", "x20, weight 2 (20 x 0.1)"), "and counts at once");
  check(!(await has(mike, /too much/)) && (await penalty()) === 0, "nothing is too much any more");
  await mike.shot("weight changed");
  await type(mike, field, "a lot");
  await mike.ask({ key: "Enter" });
  await until(() => mike.see(`m.sheet.status.text.contains("as a number") and ${field}.text == "0.1"`), "words are no weight, and it says so: " + (await mike.see("m.sheet.status.text")));
  errors.length = 0;
  await click(mike, row("Sack"));
  await until(() => mike.see(`${field}.text == "1"`), "the sack");
  await type(mike, field, "0");
  await click(mike, row("Rope"));
  await until(() => item("Sack").system.carryWeight === 0, "a click elsewhere saves it too");
  await until(() => has(mike, "Carrying 4 of 9", "x1, weight 0 with all in it", "x2, weight 0, in Sack"), "a bag that weighs 0 counts for nothing, and it says so: " + (await words(mike)).filter((t) => /weight|Carry/i.test(t)).join(" | "));
  // Whose turn it is doesn't matter for that. (The bot is told that it is somebody else's, without a whole fight.)
  await bot.run("globalThis.f3dMay = mayAct; mayAct = () => false");
  await mike.ask({ do: "m.turn_active = true; m.my_turn = false" });
  await until(() => mike.see(`${field}.text == "1"`), "the rope");
  await type(mike, field, "7");
  await mike.ask({ key: "Enter" });
  await until(() => item("Rope").system.carryWeight === 7, "also while somebody else has their turn");
  await bot.run("mayAct = globalThis.f3dMay");
  await mike.ask({ do: "m.turn_active = false" });
  await until(() => has(mike, "Carrying 10 of 9", "1 too much: Strength and Agility tests DR +2"), "too much again");
  } else {
    await item("Arrow").update({ "system.carryWeight": 0.1 }); await item("Sack").update({ "system.carryWeight": 0 }); await item("Rope").update({ "system.carryWeight": 7 });
    await bot.run(`sendSheets("p1")`);
    await until(() => has(mike, "Carrying 10 of 9"), "changed in Foundry, the sheet says so");
  }

  // ---------- The GM ----------
  await gm.ask({ do: `m.sheet.edit.open([{"userId": "p1"}], "${item("Rope").id}")` });
  const gmField = `m.sheet.edit._fields["${item("Rope").id}|system.carryWeight"]["control"]`;
  await until(() => gm.see(`m.sheet.edit._fields.has("${item("Rope").id}|system.carryWeight") and ${gmField}.text == "7"`), "Stats and items has it too");
  check(await has(gm, "Weight of one"), "under the same name");
  await wait(300);
  await gm.shot("weight gm");
  await type(gm, gmField, "6.5");
  await gm.ask({ key: "Enter" });
  await until(() => item("Rope").system.carryWeight === 6.5, "the GM changes it");
  await gm.ask({ do: "m.sheet.edit.close()" });
  await gm.ask({ do: "m.settings.open()" });
  const tick = `m.settings._switches.get_children().filter(func(c): return c is CheckBox and c.tooltip_text.contains("Strength + 8"))[0]`;
  await until(() => gm.see(`m.settings._switches.get_children().any(func(c): return c is Label and c.text == "Penalty for carrying too much") and ${tick}.button_pressed`), "Settings > Gameplay has the penalty, on", 5);
  await gm.ask({ do: 'm.settings._tabs.current_tab = range(m.settings._tabs.get_tab_count()).filter(func(i): return m.settings._tabs.get_tab_title(i) == "Gameplay")[0]' });
  await wait(300);
  await gm.ask({ do: `m.settings.find_children("*", "ScrollContainer", true, false).filter(func(s): return s.is_ancestor_of(${tick}))[0].ensure_control_visible(${tick})` });
  await wait(300);
  await gm.shot("weight setting");
  await click(gm, `${tick}.get_global_rect()`);
  await until(() => !track, "a click switches it off: Foundry's own setting is off", 5);
  await until(() => has(mike, "Carrying 10 of 9", "1 too much: no penalty, the GM switched it off"), "the player reads it at once: " + (await words(mike)).filter((t) => /Carry|much/i.test(t)).join(" | "), 5);
  check((await penalty()) === 0, "and it costs nothing");
  await mike.shot("weight no penalty");
  await gm.ask({ do: "m._send({'type': 'gameplay-set', 'set': null})" });
  await until(() => track && gm.see(tick + ".button_pressed"), "back to the usual: on", 5);
  await mike.ask({ size: [1152, 648] });
  await wait(400);
  await mike.shot("weight small");
  check(!errors.length, "no errors: " + errors.join(" | "));
  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `WEIGHT: ${problems()} problem(s)` : "WEIGHT: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
