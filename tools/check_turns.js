// Checks what somebody has in a turn of a fight (rules-bot/turns.js): one attack per hand, the GM's numbers for everybody,
// a scene, a fight, one creature, an item and something that is used; Reset turn and Call off. Real clicks and keys, the
// whole rules bot with the Mörk Borg rules around a small stand-in for Foundry.
//   node tools/check_turns.js        (LOG=1: what they say, SHOTS=<folder>: pictures, needs a screen)
const { wait, check, until, newId, clone, List, Hooks, Doc, Actor, relay, newWorld, files, server, shots, startBot, startGame, problems } = require("./stand_in");

const hall = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [0, 0, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(hall)));
if (!process.env.LOG) console.warn = console.error = () => {};
if (process.env.LOG === "1") process.env.LOG = "";
let d20 = 2; // every attack misses
const rolled = [];
class Item extends Doc {
  documentName = "Item";
  getRollData() { return this.system; }
  async delete() { this.parent.items.drop(this); }
  toObject() { const { id, name, type, img, system, flags } = this; return clone({ _id: id, name, type, img, system, flags }); }
}
Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); Object.defineProperty(d, "parent", { value: this }); this.items.push(d); return d; };
Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };
globalThis.Combat = class extends Doc {
  documentName = "Combat";
  combatants = new List();
  round = 0; turn = null; started = false;
  static async create(d) { const c = new Combat({ id: newId("combat"), ...d }); c.combatants = new List(); game.combats.push(c); return c; }
  get turns() { return [...this.combatants].sort((a, b) => (b.initiative ?? -1) - (a.initiative ?? -1)); }
  get combatant() { return this.turn === null ? null : this.turns[this.turn]; }
  async createEmbeddedDocuments(_t, l) { return l.map((d) => { const token = game.scenes.get("sync").tokens.get(d.tokenId); const c = { id: newId("fighter"), name: token.name, token, initiative: null, ...d }; this.combatants.push(c); return c; }); }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) this.combatants.drop(this.combatants.get(id)); }
  async rollInitiative(l) { for (const id of l) { const c = this.combatants.get(id); c.initiative = { Gret: 6, Vark: 4 }[c.name] ?? 2; } }
  async rollAll() { await this.rollInitiative(this.combatants.map((c) => c.id)); }
  async startCombat() { this.started = true; this.round = 1; this.turn = 0; }
  async nextTurn() { if (++this.turn >= this.combatants.length) { this.turn = 0; this.round++; } }
  async delete() { game.combats.drop(this); Hooks.call("deleteCombat", this); }
};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    const { d } = relay[shown];
    if (d.to !== "all" && d.to !== id) continue;
    if (d.type === "error") { errors.push(d.message); if (process.env.LOG) console.log("error to " + id + ": " + d.message); }
    games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  Hooks.callAll = Hooks.call;
  Doc.prototype.getFlag = function (s, k) { return k.split(".").reduce((o, p) => o?.[p], this.flags?.[s]); };
  Object.assign(CONST, { CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 } });
  CONFIG.sounds = { dice: "dice.wav" };
  CONFIG.MB.itemEquipmentTypes = ["weapon"];
  globalThis.DOMParser = class { parseFromString(t) { return { body: { textContent: t.replace(/<[^>]*>/g, "") }, querySelector: () => null }; } };
  globalThis.Roll = class { // a d20 shows what is set here, any other die 3
    constructor(formula, data) { this.formula = formula.replace(/@([\w.]+)/g, (_, k) => k.split(".").reduce((o, p) => o?.[p], data) ?? 0); this.dice = []; this.terms = []; }
    async evaluate() {
      this.total = this.formula.split("+").map((p) => p.trim()).reduce((n, p) => {
        const [, count, faces] = p.match(/^(\d*)d(\d+)$/) || [];
        if (!faces) return n + Number(p);
        const results = Array.from({ length: Number(count) || 1 }, () => ({ result: faces === "20" ? d20 : 3, active: true }));
        this.dice.push({ faces: Number(faces), results });
        this.terms.push({ results });
        return n + results.reduce((m, r) => m + r.result, 0);
      }, 0);
      this.result = String(this.total);
      rolled.push(this.formula);
      return this;
    }
    toJSON() { return { formula: this.formula, total: this.total }; }
  };
  for (const u of game.users) u.isGM = u.role >= 3;
  globalThis.ChatMessage = class extends Doc {
    documentName = "ChatMessage";
    static getSpeaker({ actor }) { return { actor: actor?.id, alias: actor?.name }; }
    static async create(d) {
      const m = new ChatMessage({ id: newId("msg"), whisper: [], blind: false, style: 0, timestamp: Date.now(), content: "", ...d, rolls: [] });
      m.rolls = d.rolls || [];
      m.author = game.user;
      Hooks.call("preCreateChatMessage", m);
      game.messages.push(m);
      Hooks.call("createChatMessage", m);
      return m;
    }
  };
  const person = async (name, user, items = []) => {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 }, system: { hp: { value: 9, max: 9 }, powerUses: { value: 3, max: 3 }, abilities: { strength: { value: 0 }, agility: { value: 0 }, presence: { value: 0 } } }, items });
    a.getRollData = () => a.system;
    await game.users.get(user).update({ character: a.id });
    return a;
  };
  Actor.prototype.createEmbeddedDocuments = async function (_t, l) { return l.map((d) => { const e = this.addEffect(d); e.documentName = "ActiveEffect"; Hooks.call("createActiveEffect", e); return e; }); };
  Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
  Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) { for (const id of l) this.items.drop(this.items.get(id)); };
  const gret = await person("Gret", "p1", [
    { name: "Sword", type: "weapon", system: { equipped: true, weaponType: "melee", damageDie: "d6", handed: 1 } },
    { name: "Dagger", type: "weapon", system: { equipped: false, weaponType: "melee", damageDie: "d4", handed: 1 } },
    { name: "Zweihander", type: "weapon", system: { equipped: false, weaponType: "melee", damageDie: "d10", handed: 2 } },
    { name: "Speed potion", type: "misc", system: { quantity: 3, description: "You are quick." }, flags: { foundry3d: { turn: { on: "use", move: "+3", attacks: "+1", turns: 2 } } } }]);
  const gob = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 9, max: 9 }, attack: "Bite d6", special: "" } });
  gob.getRollData = () => gob.system;
  const tok = (await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: gob.id, width: 1, x: 5050, y: 4950, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, unknown: 1, type: "actor:" + gob.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]))[0];

  gret.addEffect({ id: "old", name: "Old potion", flags: { foundry3d: { turn: { attacks: "+1" }, turns: 2 } } }); // left from a fight that never ended

  const bot = startBot(`globalThis.foundry.applications = { handlebars: { renderTemplate: async (_f, d) => "<p>" + d.cardTitle + "</p>" } };
    Object.assign(globalThis.foundry.utils, { randomID: () => String(Math.random()), getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o), setProperty: (o, p, v) => { const k = p.split("."), l = k.pop(); k.reduce((x, n) => (x[n] ??= {}), o)[l] = v; } });
    window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls); await page.evaluate(F.installAreas, 1.5); initiative = await page.evaluate(F.initiativeMode, { mode: "individual" });`, { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1500, 900] }); await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm"), mike = await enter("p1");
  await until(() => mike.see("m.joined and m.load_state == '' and m.enemies.size() == 1"), "the player is in", 40);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == '' and m.others.size() == 1 and m.enemies.size() == 1"), "the GM sees the hall", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  errors.length = 0;
  const press = async (g, re, text) => {
    let at = null;
    await until(async () => { const l = await g.see("m.roll_prompt.choice_box.get_children().map(func(b): return [b.text, b.get_global_rect().get_center().x, b.get_global_rect().get_center().y]) if m.roll_prompt.panel.is_visible_in_tree() else []"); at = l.find((b) => re.test(b[0])); return !!at; }, text, 8);
    if (at) await g.ask({ mouse: { at: [[at[1], at[2]]] } });
  };
  const text = () => mike.see("m.hud.turn_label.text if 'turn_label' in m.hud else m.turn_counts");
  const have = async () => { const [n, c] = await mike.see("[m.turn_allowance * 1.5, m.turn_counts]"); return [Math.round(n * 100) / 100, ...c.map((o) => o.left + "/" + o.n + " " + o.id)].join(", "); };
  const has = (want, what) => until(async () => (await have()) === want, what + ": " + want, 6).then(async () => { if ((await have()) !== want) console.log("   it is " + await have()); });
  const item = (n) => gret.items.find((i) => i.name === n);
  const strike = async (n) => {
    errors.length = 0;
    await mike.ask({ do: "m.attack_wait = 0.0" });
    await mike.ask({ do: `m.my_targets = ["e:${tok.id}"]` });
    const r = rolled.length;
    await mike.ask({ do: `m._run_action({"kind": "attack", "itemId": "${n ? item(n).id : ""}"})` });
    for (let i = 0; i < 40 && rolled.length === r && !errors.length; i++) await wait(50);
    return rolled.length > r ? "rolled" : errors[0] || await mike.see("m.roll_label.text");
  };
  const setRule = async (place, kind, key, value) => { // as the GM does it: in the window
    await gm.ask({ do: `m.dm.turn_rules._where.select(${place})` });
    await gm.ask({ do: `m.dm.turn_rules._where.item_selected.emit(${place})` });
    await gm.ask({ do: `m.dm.turn_rules._fields["${kind}/${key}"].grab_focus()` });
    await gm.ask({ do: `m.dm.turn_rules._fields["${kind}/${key}"].text = "${value}"` });
    await gm.ask({ do: `m.dm.turn_rules._fields["${kind}/${key}"].release_focus()` });
    await wait(300);
  };

  await gm.ask({ do: `m.dm._set_selection(["${tok.id}"])` });
  await gm.ask({ key: "T" });
  await press(mike, /Roll initiative/, "initiative is asked for");
  await until(() => mike.see("m.my_turn"), "it is the player's turn", 10);
  await has("9, 2/2 attacks", "the usual: 9 m and one attack per hand");
  await mike.shot("turn_hud");

  // ---------- Hands ----------
  check(await strike("Sword") === "rolled", "the sword strikes");
  await has("9, 1/2 attacks", "one hand is left");
  const again = await strike("Sword");
  check(/has struck already/.test(again), "not twice with the same hand: " + again);
  check(await strike("Dagger") === "rolled", "the other hand with a dagger");
  await has("9, 0/2 attacks", "nothing left");
  check(/No attacks left/.test(await strike("")), "no fist after that");
  await mike.ask({ key: "Backspace", shift: true });
  await has("9, 2/2 attacks", "Reset turn gives them back");
  check(await strike("Zweihander") === "rolled", "a two-handed weapon");
  await has("9, 0/2 attacks", "takes both hands");
  await mike.ask({ key: "Backspace", shift: true });
  await has("9, 2/2 attacks", "Reset turn again");
  await item("Sword").update({ "system.equipped": false });
  await item("Zweihander").update({ "system.equipped": true });
  await has("9, 1/1 attacks", "with the two-handed weapon taken up: one attack");
  check(await strike("Zweihander") === "rolled", "it strikes");
  await item("Zweihander").update({ "system.equipped": false });
  await wait(1500);
  check(await have() === "9, 0/1 attacks", "putting it away gives no hand back: " + await have());
  await mike.ask({ key: "Backspace", shift: true });
  await has("9, 2/2 attacks", "Reset turn: the sword again");

  // ---------- The GM's numbers ----------
  await gm.press("Turn rules...");
  await until(() => gm.see("m.dm.turn_rules.visible and m.dm.turn_rules._fields.size() == 6"), "Combat > Turn rules... opens");
  const grey = () => gm.see(`["character/move", "character/attacks", "creature/attacks", "creature/actions"].map(func(k): return m.dm.turn_rules._fields[k].placeholder_text)`);
  check(String(await grey()) === "9,1 per hand,1,no limit", "it shows the usual in grey: " + await grey());
  await gm.shot("turn_rules");
  await setRule(0, "character", "actions", "1");
  await setRule(0, "character", "move", "12");
  await has("12, 2/2 attacks, 1/1 actions", "Everywhere: 12 m and one action, at once in the turn that is on");
  await setRule(1, "character", "attacks", "+1");
  await has("12, 3/3 attacks, 1/1 actions", "This scene: an attack more");
  await setRule(2, "character", "move", "x2");
  await has("24, 3/3 attacks, 1/1 actions", "This fight: twice as far");
  check(await gm.see(`m.dm.turn_rules._fields["character/move"].placeholder_text`) === "12", "grey is what counts without it");
  errors.length = 0;
  await setRule(2, "character", "move", "fast");
  check(/can't be read/.test(errors[0] || ""), "nonsense is refused: " + errors[0]);
  await setRule(2, "character", "move", "x2");
  check(await strike("Sword") === "rolled" && await strike("Sword") === "rolled", "with an attack more the sword strikes twice");
  await has("24, 1/3 attacks, 1/1 actions", "one left");

  // ---------- Something that is used, an item, one's own ----------
  await mike.ask({ do: `m.my_targets = []` });
  await mike.ask({ do: `m._run_action({"kind": "use", "itemId": "${item("Speed potion").id}"})` });
  await has("27, 2/4 attacks, 0/1 actions", "a potion: +3 m and an attack more, for one action");
  check(gret.effects.length === 1 && /Speed potion \(\+3 m, \+1 attacks\)/.test(gret.effects[0].name), "it is an effect in Foundry: " + gret.effects[0]?.name);
  errors.length = 0;
  await mike.ask({ do: `m._run_action({"kind": "use", "itemId": "${item("Speed potion").id}"})` });
  await until(() => /no actions left/.test(errors[0] || ""), "a second one is refused");
  check(item("Speed potion").system.quantity === 2, "... and not used up");
  await mike.ask({ key: "Backspace", shift: true });
  await has("24, 3/3 attacks, 1/1 actions", "Reset turn takes the potion back");
  check(gret.effects.length === 0, "the effect is gone");
  await gret.update({ "flags.foundry3d.turn": { attacks: "5" } });
  await item("Sword").update({ "flags.foundry3d.turn": { move: "-3" } });
  await has("21, 5/5 attacks, 1/1 actions", "its own number goes before the scene's, and a heavy sword in the hand slows down");
  await item("Sword").update({ "flags.foundry3d.turn": {} });
  await gret.update({ "flags.foundry3d.turn": {}, "flags.foundry3d.moveSquares": 4 });
  await has("6, 3/3 attacks, 1/1 actions", "the old flag moveSquares still counts");
  await gret.update({ "flags.foundry3d.moveSquares": null });

  // ---------- For more than one turn; the creature's turn ----------
  await item("Speed potion").update({ "system.quantity": 1 }); // the last one
  await mike.ask({ do: `m._run_action({"kind": "use", "itemId": "${item("Speed potion").id}"})` });
  await has("27, 4/4 attacks, 0/1 actions", "a potion again, for two turns");
  await mike.ask({ key: "Enter" });
  await until(() => gm.see(`str(m.turn_msg["current"].get("id", "")) == "${tok.id}"`), "the goblin's turn");
  check(gret.effects[0]?.flags.foundry3d.turns === 1, "one turn of the potion is over");
  const counts = () => gm.see(`m.turn_msg["counts"]`);
  check(JSON.stringify((await counts()).map((c) => [c.id, c.left])) === '[["attacks",1]]', "a creature has one attack: " + JSON.stringify(await counts()));
  // Another scene is opened while the window is: its numbers, not the last one's.
  await gm.ask({ do: "m.dm.loaded_scene = 'other'; m.dm._mark_saved()" });
  await until(() => gm.see("m.dm.turn_rules.rules.get('scene') == 'other' and not m.dm.turn_rules.rules['here'].has('character')"), "Turn rules follows the open scene");
  await gm.ask({ do: "m.dm.loaded_scene = 'hall'; m.dm._mark_saved()" });
  await until(() => gm.see("m.dm.turn_rules.rules.get('scene') == 'hall' and m.dm.turn_rules.rules['here'].has('character')"), "... and back");
  await setRule(0, "creature", "attacks", "2");
  await until(async () => (await counts())[0].left === 2, "Everywhere, creatures: 2 attacks");
  await gm.ask({ do: "m.dm.turn_rules.hide()" });
  await gm.ask({ key: "N" });
  await until(() => mike.see("m.my_turn"), "the player again", 10);
  await has("27, 4/4 attacks, 1/1 actions", "the potion still works");
  await gm.ask({ key: "T" });
  await until(() => mike.see("not m.turn_active"), "the fight is over");
  await until(() => gret.effects.length === 0, "and what was left of the potion with it");
  check(JSON.parse(game.user.flags.foundry3d.turnRules)["*"].character.move === "12", "Foundry keeps what counts everywhere");

  // ---------- Stats and items ----------
  await gm.ask({ do: `m.dm.send.call({"type": "stats-get", "who": [{"id": "${tok.id}"}], "all": false, "item": "", "scene": "hall"})` });
  await until(() => relay.some((r) => r.d.type === "stats"), "Stats and items answers");
  const fields = relay.findLast((r) => r.d.type === "stats").d.fields;
  check(["move", "attacks", "actions"].every((k) => fields.some((f) => f.p === "flags.foundry3d.turn." + k)), "it has a creature's distance, attacks and actions");
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `TURNS: ${problems()} problem(s)` : "TURNS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
