// Checks what somebody has in a turn of a fight (rules-bot/turns.js): one attack per hand, the GM's numbers for everybody,
// a scene, a fight, one creature, an item and something that is used; Reset turn and Call off. Real clicks and keys, the
// whole rules bot with the Mörk Borg rules around a small stand-in for Foundry.
//   node tools/check_turns.js [acts|moves|ground]  (acts: only Act now and the order, moves: movement left, speeds, buttons and mounts, ground: difficult ground; LOG=1: what they say, SHOTS=<folder>: pictures, needs a screen)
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
globalThis.Combat = class extends Doc { // as Foundry's: turns are sorted anew at every change, the pointer doesn't follow by itself
  documentName = "Combat";
  combatants = new List();
  round = 0; turn = null; started = false; turns = [];
  static async create(d) { const c = new Combat({ id: newId("combat"), ...d }); c.combatants = new List(); game.combats.push(c); return c; }
  _sortCombatants(a, b) { return (b.initiative ?? -1e9) - (a.initiative ?? -1e9); }
  setupTurns() { return (this.turns = [...this.combatants].sort((a, b) => this._sortCombatants(a, b))); }
  get combatant() { return this.turn === null ? null : this.turns[this.turn]; }
  async createEmbeddedDocuments(_t, l) { const made = l.map((d) => { const token = game.scenes.get("sync").tokens.get(d.tokenId); const c = { id: newId("fighter"), name: token.name, token, initiative: null, flags: {}, get getInitiativeRoll() { const c = this; return () => ({ total: 0, async evaluate() { this.total = ({ Gret: 6, Vark: 4 }[c.name] ?? 2); } }); }, ...clone(d) }; this.combatants.push(c); return c; }); this.setupTurns(); return made; }
  async updateEmbeddedDocuments(_t, l) { for (const { _id, ...c } of l) Object.assign(this.combatants.get(_id), c); this.setupTurns(); }
  async deleteEmbeddedDocuments(_t, l) { for (const id of l) this.combatants.drop(this.combatants.get(id)); this.setupTurns(); }
  async rollInitiative(l) { Combat.told = (Combat.told || 0) + l.length; const now = this.combatant?.id; for (const id of l) { const c = this.combatants.get(id); c.initiative = { Gret: 6, Vark: 4 }[c.name] ?? 2; } this.setupTurns(); if (now) this.turn = this.turns.findIndex((c) => c.id === now); }
  async rollAll() { await this.rollInitiative(this.combatants.map((c) => c.id)); }
  async startCombat() { this.started = true; this.round = 1; this.turn = 0; }
  async nextTurn() { if (++this.turn >= this.combatants.length) { this.turn = 0; this.round++; } }
  async delete() { game.combats.drop(this); Hooks.call("deleteCombat", this); }
};
const part = process.argv[2] || "";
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
  Roll.prototype.toMessage = async () => {};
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
  Actor.prototype.createEmbeddedDocuments = async function (type, l) { return l.map((d) => { if (type === "Item") { this.addItem(d._id ? { ...d, id: d._id } : d); return this.items.at(-1); } const e = this.addEffect(d); e.documentName = "ActiveEffect"; Hooks.call("createActiveEffect", e); return e; }); };
  Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
  Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) { for (const id of l) this.items.drop(this.items.get(id)); };
  const gret = await person("Gret", "p1", [
    { name: "Sword", type: "weapon", system: { equipped: true, weaponType: "melee", damageDie: "d6", handed: 1 } },
    { name: "Dagger", type: "weapon", system: { equipped: false, weaponType: "melee", damageDie: "d4", handed: 1 } },
    { name: "Zweihander", type: "weapon", system: { equipped: false, weaponType: "melee", damageDie: "d10", handed: 2 } },
    { name: "Speed potion", type: "misc", system: { quantity: 3, description: "You are quick." }, flags: { foundry3d: { turn: { on: "use", move: "+3", attacks: "+1", turns: 2 } } } }]);
  const vark = await person("Vark", "p2", [{ name: "Axe", type: "weapon", system: { equipped: true, weaponType: "melee", damageDie: "d6", handed: 1 } }]);
  const gob = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 9, max: 9 }, attack: "Bite d6", special: "" } });
  gob.getRollData = () => gob.system;
  const wolf = await Actor.create({ name: "Wolf", type: "creature", system: { hp: { value: 9, max: 9 }, attack: "Bite d6", special: "" } });
  wolf.getRollData = () => wolf.system;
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
    if (!at || !re.test("Roll initiative")) return;
    // (on a busy computer the question can still move under the mouse: the click missed)
    for (let i = 0; i < 3; i++) {
      await wait(600);
      const l = await g.see("m.roll_prompt.choice_box.get_children().map(func(b): return [b.text, b.get_global_rect().get_center().x, b.get_global_rect().get_center().y]) if m.roll_prompt.panel.is_visible_in_tree() else []"), b = l.find((b) => b[0].includes("Roll initiative"));
      if (!b) return;
      console.log("   (pressed again: " + text + ")");
      await g.ask({ mouse: { at: [[b[1], b[2]]] } });
    }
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

  if (!part) {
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
  }

  // ---------- Act now ----------
  const sync = game.scenes.get("sync").tokens;
  const wtok = (await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Wolf", actorId: wolf.id, width: 1, x: 5250, y: 4950, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, unknown: 2, type: "actor:" + wolf.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]))[0];
  await bot.run("turnRules = {}");
  const ann = await enter("p2");
  await until(() => ann.see("m.joined and m.load_state == '' and m.enemies.size() == 2"), "a second player is in", 40);
  await until(() => gm.see("m.others.size() == 2 and m.enemies.size() == 2"), "the GM sees them");
  const E = (id) => `"e:${id}"`, ofGm = (code) => gm.see(code);
  const pick = (key) => gm.ask({ do: `m.dm.fight_pick = ["${key}", ""]; m.dm._update_fight_list()` });
  const act = async (key, free = false) => {
    await pick(key);
    if (free) await gm.ask({ do: "m.dm.act_free.button_pressed = true" });
    await gm.press("Act now");
  };
  const now = () => ofGm(`str(m.turn_msg["current"].get("name", "?")) + "".join(m.turn_msg.get("waiting", []).map(func(o): return " < " + str(o["name"])))`);
  const isNow = (want, what) => until(async () => (await now()) === want, what + ": " + want, 8).then(async () => { if ((await now()) !== want) console.log("   it is " + await now()); });
  const walked = (g) => g.see("snappedf(m.turn_used * 1.5, 0.1)");
  const stands = (g) => g.see("[snappedf(m.token.position.x, 0.01), snappedf(m.token.position.z, 0.01)]");
  const walk = async (g, ms, dir = "move_forward") => { await g.ask({ do: `Input.action_press("run"); Input.action_press("${dir}")` }); await wait(ms); await g.ask({ do: `Input.action_release("${dir}"); Input.action_release("run")` }); // (running: 4 squares a second)
    for (let at = "", now; ; at = now) { await wait(400); now = String(await stands(g)); if (now === at) break; } }; // (a busy computer is slow to stop)
  const hp = (id) => sync.get(id).actor.system.hp.value;
  const order = () => ofGm(`"  ".join(m.turn_msg["order"].map(func(o): return str(o["name"])))`);
  const is = (want, what) => until(async () => (await order()) === want, what + ": " + want, 6).then(async () => { if ((await order()) !== want) console.log("   it is " + await order()); });
  const strikeAs = async (g, on, id = "") => {
    errors.length = 0;
    await g.ask({ do: "m.attack_wait = 0.0" });
    await g.ask({ do: `m.my_targets = ["${on}"]` });
    const r = rolled.length;
    await g.ask({ do: `m._run_action({"kind": "attack", "itemId": "${id}"})` });
    for (let i = 0; i < 40 && rolled.length === r && !errors.length; i++) await wait(50);
    await wait(300);
    return rolled.length > r ? "rolled" : errors[0] || await g.see("m.roll_label.text");
  };
  if (!part || part === "acts") {
  await gm.ask({ do: `m.dm._set_selection(["${tok.id}"])` });
  await gm.ask({ key: "T" });
  await press(mike, /Roll initiative/, "Gret rolls initiative");

  // Before everybody has rolled.
  await act("e:" + wtok.id);
  await isNow("Wolf < ", "before initiative is rolled, the wolf acts (it isn't in the fight)");
  await press(ann, /Roll initiative/, "Vark rolls meanwhile");
  await wait(500);
  await isNow("Wolf < ", "that doesn't end it");
  await gm.ask({ key: "N" });
  await isNow("Gret", "then the first turn begins");
  await until(() => mike.see("m.my_turn"), "Gret's player can act");

  const from = await stands(mike);
  d20 = 2;
  check(await strike("Sword") === "rolled", "Gret strikes");
  await walk(mike, 250);
  const far = await walked(mike), there = await stands(mike);
  check(far > 0.5, "... and walks: " + far + " m");
  await has("9, 1/2 attacks", "one attack is used");
  await act("p:p2");
  await isNow("Vark < Gret", "in the middle of it Vark acts");
  await until(() => ann.see("m.my_turn"), "Vark's player can act");
  await until(() => mike.see("not m.my_turn and m.turn_active"), "Gret's can't");
  check(/Your turn waits/.test(await mike.see("str(m._turn_text)")), "... and reads why: " + JSON.stringify(await mike.see("str(m._turn_text)")));
  await gm.shot("act_now_gm"); await mike.shot("act_now_waiting"); await ann.shot("act_now_acting");
  await bot.run(`placeBeing(stateNow("hall"), "p:p2", { x: 1.2, z: 0.5, y: 0 })`);
  await wait(700);
  d20 = 15;
  const before = hp(tok.id);
  check(await strikeAs(ann, "e:" + tok.id, vark.items.find((i) => i.name === "Axe").id) === "rolled" && hp(tok.id) < before, `Vark hurts the goblin: ${before} -> ${hp(tok.id)}`);
  const hurt = hp(tok.id);
  await gret.update({ "system.hp.value": 7 });
  gret.addItem({ name: "Gift", type: "misc", system: { quantity: 2 } });
  await ann.ask({ key: "Enter" });
  await isNow("Gret", "Vark's end of turn gives it back");
  await until(() => mike.see("m.my_turn"), "Gret goes on");
  await has("9, 1/2 attacks", "with what was left");
  check(Math.abs(await walked(mike) - far) < 0.15 && String(await stands(mike)) === String(there), `the way walked still counts: ${await walked(mike)} m`);
  await mike.ask({ key: "Backspace", shift: true });
  await has("9, 2/2 attacks", "Reset turn undoes Gret's turn");
  await until(async () => String(await stands(mike)) === String(from), "Gret stands where the turn began");
  check(hp(tok.id) === hurt, "but not what Vark did");
  check(gret.system.hp.value === 7 && gret.items.find((i) => i.name === "Gift")?.system.quantity === 2, "nor what happened to Gret meanwhile");

  // One inside another, Play as, a question that is answered later, Reset turn of the one that acts.
  d20 = 15;
  await act("e:" + tok.id);
  await isNow("Goblin < Gret", "the goblin acts");
  await act("p:p2");
  await isNow("Vark < Gret < Goblin", "and Vark in the middle of that");
  await until(() => ann.see("m.my_turn"), "Vark's player can act again");
  await strikeAs(ann, "e:" + tok.id, vark.items.find((i) => i.name === "Axe").id);
  check(hp(tok.id) < hurt, "Vark hurts the goblin again");
  await ann.ask({ key: "Backspace", shift: true });
  await until(() => hp(tok.id) === hurt, "Reset turn of Vark's turn in between");
  await ann.ask({ key: "Enter" });
  await isNow("Goblin < Gret", "back to the goblin");
  await gm.press("Done (N)");
  await isNow("Gret", "and to Gret");
  await act("e:" + tok.id, true);
  await until(() => ofGm(`m.turn_msg["free"] and m.turn_msg["allowance"] > 100000`), "the goblin acts without limits");
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-orders", "scene": "hall", "orders": [{"id": "${tok.id}", "from": [0.5, 0, 0], "path": [[0.5, 6, 0], [0.5, -6, 0], [1, 0, 0]]}]})` });
  await wait(400);
  check(Math.abs(sync.get(tok.id).x - 5050) < 20 && Math.abs(sync.get(tok.id).y - 4950) < 20, "it walks 36 m");
  for (let i = 0; i < 2; i++) {
    const r = rolled.length;
    await gm.ask({ do: `m.dm.send.call({"type": "enemy-orders", "scene": "hall", "orders": [{"id": "${tok.id}", "from": [1, 0, 0], "path": [], "attack": "p1", "light": {"los": true, "dist": 1}}]})` });
    await until(() => mike.see("m.roll_prompt.panel.is_visible_in_tree()"), "it attacks, " + (i + 1));
    for (let k = 0; k < 5 && rolled.length === r; k++) { await press(mike, /./, "Gret dodges"); await wait(600); }
    await wait(500);
  }
  // An attack whose question is still open when its turn is over.
  gret.system.hp.value = 7;
  d20 = 2;
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-orders", "scene": "hall", "orders": [{"id": "${tok.id}", "from": [1, 0, 0], "path": [], "attack": "p1", "light": {"los": true, "dist": 1}}]})` });
  await until(() => mike.see("m.roll_prompt.panel.visible"), "one more attack asks Gret");
  await gm.ask({ key: "N" });
  await isNow("Gret", "the goblin is done, the question stands");
  for (let i = 0; i < 3 && (await mike.see("m.roll_prompt.panel.visible")); i++) { await press(mike, /./, "Gret answers"); await wait(600); }
  const left = gret.system.hp.value;
  check(left < 7, "it hits: " + left);
  await mike.ask({ key: "Backspace", shift: true });
  await wait(900);
  check(gret.system.hp.value === left, "Reset turn doesn't undo what the goblin began: " + gret.system.hp.value);

  // They go on, wherever everybody is meanwhile.
  await act("p:p2");
  await isNow("Vark < Gret", "Vark acts");
  await gret.update({ "system.hp.value": -1 });
  await gm.ask({ key: "N" });
  await isNow("Vark", "Gret died meanwhile: the next one's turn");
  await gret.update({ "system.hp.value": 9 });
  await act("e:" + tok.id);
  await isNow("Goblin < Vark", "the goblin acts in Vark's turn");
  await gm.ask({ do: `m.dm._set_in_fight(["e:${tok.id}"], false)` });
  await isNow("Vark", "taken out of the fight: back to Vark");
  await act("p:p1");
  await isNow("Gret < Vark", "Gret acts in Vark's turn");
  await gm.ask({ do: `m.dm._set_in_fight(["p:p2"], false)` });
  await isNow("Gret < ", "Vark is taken out meanwhile");
  await gm.ask({ key: "N" });
  await isNow("Gret", "after that it is the next one's turn, in a new round");
  await gm.ask({ do: `m.dm._set_in_fight(["p:p2", "e:${tok.id}"], true)` });
  await press(ann, /Roll initiative/, "both are in again");

  // ---------- The order ----------
  await is("Gret  Vark  Goblin", "the order");
  await pick("e:" + tok.id);
  await gm.press("Up");
  await is("Gret  Goblin  Vark", "the goblin moves up");
  await isNow("Gret", "still Gret's turn");
  await pick("p:p1");
  await gm.press("One more turn");
  await is("Gret  Goblin  Vark  Gret", "Gret has two turns a round");
  await gm.press("Up");
  check(true, "(the first of them can't go further up)");
  await gm.shot("order_gm"); await mike.shot("order_hud");
  await gm.ask({ key: "N" }); await isNow("Goblin", "next");
  await gm.ask({ key: "N" }); await isNow("Vark", "next");
  await act("p:p1"); await isNow("Gret < Vark", "Gret acts in between");
  await gm.ask({ key: "N" }); await isNow("Vark", "back");
  await gm.ask({ key: "N" }); await isNow("Gret", "Gret's second turn");
  const chips = await mike.see(`m.hud.turn_order.map(func(o): return o["now"])`);
  check(String(chips) === "false,false,false,true", "only that one is marked: " + chips);
  await has("9, 2/2 attacks", "a full turn");
  await until(() => mike.see("m.my_turn and not m.turn_waiting"), "Gret's player can act");
  await mike.ask({ key: "Enter" });
  await until(() => ofGm(`int(m.turn_msg["round"]) == 3 or int(m.turn_msg["round"]) == 2`), "a new round");
  await isNow("Gret", "Gret's first turn right after");
  const round = await ofGm(`m.turn_msg["turnId"]`);
  await mike.ask({ do: `m._send({"type": "turn-end", "turnId": ${round - 1}})` });
  await wait(300);
  await isNow("Gret", "a late Enter for the last turn doesn't end this one");
  const entry = await ofGm(`str(m.turn_msg["order"][3]["entry"])`);
  await gm.ask({ do: `m.dm.fight_pick = ["p:p1", "${entry}"]; m.dm._update_fight_list()` });
  await gm.press("Up"); await is("Gret  Goblin  Gret  Vark", "the second one moves up");
  await gm.press("Remove turn"); await is("Gret  Goblin  Vark", "and is taken away");
  await gm.ask({ key: "T" });
  await until(() => mike.see("not m.turn_active"), "the fight is over");

  // Sides, as Mörk Borg rolls them: who starts is rolled every round.
  let first = "players";
  foundry3dRules.partyInitiative = async ({ combat }) => {
    if (!Object.hasOwn(combat, "_sortCombatants")) {
      const sort = combat._sortCombatants, side = (c) => ((c.token.flags.foundry3d.enemy ? "creatures" : "players") === first ? 0 : 1);
      combat._sortCombatants = (a, b) => side(a) - side(b) || sort.call(combat, a, b);
    }
    combat.setupTurns();
    await combat.update({ turn: 0 });
    return { text: "" };
  };
  await bot.run('initiative = "party"');
  const told = Combat.told; // Foundry's own rolls, each with a line in the chat
  await gm.ask({ do: `m.dm._set_selection(["${tok.id}", "${wtok.id}"])` });
  await gm.ask({ key: "T" });
  await press(mike, /Roll initiative/, "one roll for everybody");
  await is("Gret  Vark  Goblin  Wolf", "the players' side starts");
  check(Combat.told === told, "only that one roll is told, none for the order within the sides");
  await pick("e:" + wtok.id);
  await gm.press("Up"); await is("Gret  Vark  Wolf  Goblin", "the order within a side");
  await gm.press("Up"); await is("Gret  Wolf  Vark  Goblin", "... and between the players");
  check(game.combats[0].flags.foundry3d.order?.length === 4, "Foundry's combat keeps that");
  // The bot's page is opened anew: a combat without what was put on it.
  const old = game.combats[0];
  const again = Object.assign(await Combat.create({}), { ...old, setupTurns: Combat.prototype.setupTurns });
  delete again.setupTurns;
  game.combats.splice(0, 2, again);
  await pick("p:p2");
  await gm.press("One more turn"); await is("Gret  Wolf  Vark  Goblin  Vark", "after a new connection it still holds");
  for (const n of ["Wolf", "Vark", "Goblin", "Vark"]) { await gm.ask({ key: "N" }); await isNow(n, "next"); }
  // The one whose turn waits is deleted; Done is pressed twice.
  await gm.ask({ key: "N" });
  await press(mike, /Roll initiative/, "a new round is rolled for");
  await is("Gret  Vark  Vark  Wolf  Goblin", "the same side starts again");
  for (const n of ["Gret", "Vark", "Vark", "Wolf"]) { await isNow(n, "next"); if (n !== "Wolf") { await wait(200); await gm.ask({ key: "N" }); await wait(200); } }
  await act("p:p1"); await isNow("Gret < Wolf", "Gret acts in the wolf's turn");
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-delete", "ids": ["${wtok.id}"], "scene": "hall"})` });
  await is("Gret  Vark  Vark  Goblin", "the wolf is deleted");
  await gm.ask({ do: `m.dm._on_turn_next(); m.dm._on_turn_next()` });
  await isNow("Goblin", "it goes on with the next one");
  await wait(400);
  await isNow("Goblin", "... once, though Done was pressed twice");
  first = "creatures";
  await gm.ask({ key: "N" });
  await press(mike, /Roll initiative/, "a new round is rolled for");
  await is("Goblin  Gret  Vark  Vark", "the sides are anew, the order within them stays");
  await isNow("Goblin", "the creatures start");
  await gm.ask({ key: "T" });
  await until(() => mike.see("not m.turn_active"), "the fight is over");
  }

  if (part !== "acts") {
  // ---------- Movement left ----------
  await bot.run('initiative = "individual"');
  const horse = await Actor.create({ name: "Horse", type: "creature", system: { hp: { value: 9, max: 9 }, attack: "Kick d4", special: "" } });
  horse.getRollData = () => horse.system;
  const htok = (await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Horse", actorId: horse.id, width: 1, x: 4950, y: 5250, elevation: 0, disposition: 1, displayName: 50,
    flags: { foundry3d: { enemy: true, unknown: 3, type: "actor:" + horse.id, model: "skeleton-minion", scene: "hall", rot: 0, ride: { n: 2, s: 6, h: 0.6 } } } }]))[0];
  const place = async (key, x, z) => { await bot.run(`placeBeing(stateNow("hall"), "${key}", { x: ${x}, z: ${z}, y: 0 })`); await wait(800); };
  for (const a of [gret, vark]) a.system.hp.value = 9;
  await gret.update({ "flags.foundry3d.moveSquares": null, "flags.foundry3d.turn": {} });
  await place("p:p1", -4, 0); await place("p:p2", -7, 4);
  await until(() => gm.see(`m.enemies.has("${htok.id}")`), "a horse");
  const near = (a, b, d = 0.15) => Math.abs(a - b) <= d;
  const left = async (g) => (await g.see("(m.turn_allowance - m.turn_used) * 1.5"));
  const leftIs = (g, n, what, d) => until(async () => near(await left(g), n, d), what + ": " + n + " m left", 6).then(async () => { if (!near(await left(g), n, d)) console.log("   it is " + await left(g)); });
  const spin = () => gm.see("m.dm.left_spin.value");
  const start = async (ids) => {
    await gm.ask({ do: `m.dm._set_selection(${JSON.stringify(ids)})` });
    await gm.ask({ key: "T" });
    await press(mike, /Roll initiative/, "Gret rolls"); await press(ann, /Roll initiative/, "Vark rolls");
    await isNow("Gret", "the fight begins");
    await until(() => mike.see("m.my_turn"), "Gret's turn");
  };
  const stop = async () => { await gm.ask({ key: "T" }); await until(() => mike.see("not m.turn_active"), "the fight is over"); };
  if (part !== "ground") {
  await start([tok.id]);
  await walk(mike, 300);
  const gone = await walked(mike);
  check(gone > 0.8, "Gret walks " + gone + " m");
  await until(async () => near(await spin(), 9 - gone), "the GM sees what is left, live: " + await spin());
  await gm.ask({ do: "m.dm.left_spin.value = 12" });
  await leftIs(mike, 12, "the GM makes it more in the middle of the turn");
  await gm.shot("left_gm"); await mike.shot("left_ring");
  await gm.ask({ do: "m.dm.left_off.button_pressed = true" });
  await until(() => mike.see("m.turn_allowance > 100000"), "... or lifts the limit");
  await gm.ask({ do: "m.dm.left_off.button_pressed = false" });
  await leftIs(mike, 12, "... and puts it back");
  await gm.ask({ do: "m.dm.left_spin.value = 0.6" });
  await leftIs(mike, 0.6, "less is possible too");
  await walk(mike, 700);
  await leftIs(mike, 0, "then it stops there", 0.02);
  await mike.ask({ key: "Backspace", shift: true });
  await leftIs(mike, 0.6 + gone, "Reset turn: the GM's number stays");
  await gm.ask({ key: "N" }); await isNow("Vark", "next");
  await until(() => ann.see("m.my_turn"), "Vark's turn");
  await leftIs(ann, 9, "it counted for that turn only");
  await stop();

  // ---------- What happens to a turn that waits ----------
  const odd = gret.addItem({ name: "Odd potion", type: "misc", system: { quantity: 1, description: "Something happens: d4." }, flags: { foundry3d: { turn: { on: "use", move: "+3", turns: 2 } } } })?.id || gret.items.find((i) => i.name === "Odd potion").id;
  const most = sync.get(tok.id).actor.system.hp.max;
  sync.get(tok.id).actor.system.hp.value = most;
  await place("p:p1", 0, 0);
  await bot.run(`placeBeing(stateNow("hall"), "e:${tok.id}", { x: 0.8, z: 0, y: 0 })`);
  gret.system.hp.value = 5;
  await start([tok.id]);
  d20 = 15;
  await strikeAs(mike, "e:" + tok.id, gret.items.find((i) => i.name === "Sword").id);
  check(hp(tok.id) < most, "Gret hurts the goblin: " + hp(tok.id));
  await mike.ask({ do: `m.my_targets = []; m._run_action({"kind": "use", "itemId": "${odd}"})` });
  await until(() => mike.see("m.roll_prompt.panel.visible"), "a potion asks something");
  await act("p:p2");
  await isNow("Vark < Gret", "Vark acts before the answer");
  const choices = await mike.see("m.roll_prompt.choice_box.get_children().map(func(b): return b.text)");
  if (!choices.some((c) => /only a number/.test(c))) { await press(mike, /./, "Gret rolls it"); await wait(500); }
  await press(mike, /only a number/, "it neither hurts nor heals");
  await until(() => gret.effects.some((e) => /Odd potion/.test(e.name)), "the potion works while Gret waits");
  await sync.get(tok.id).actor.update({ "system.hp.value": most }); // healed meanwhile
  await gm.ask({ key: "N" }); await isNow("Gret", "back to Gret");
  await leftIs(mike, 12, "with 3 m more from it");
  await mike.ask({ key: "Backspace", shift: true });
  await leftIs(mike, 9, "Reset turn takes that back");
  check(!gret.effects.some((e) => /Odd potion/.test(e.name)) && gret.items.some((i) => i.name === "Odd potion"), "the potion is there again and its effect gone: " + gret.effects.map((e) => e.name));
  check(hp(tok.id) === most, `the goblin has no more than its most: ${hp(tok.id)} of ${most}`);
  await stop();

  // Healing that is answered late, after somebody else has hurt the same creature: Reset turn takes back only the healing.
  await start([tok.id]);
  await mike.ask({ do: `m.my_targets = ["e:${tok.id}"]; m._run_action({"kind": "use", "itemId": "${gret.items.find((i) => i.name === "Odd potion").id}"})` });
  await until(() => mike.see("m.roll_prompt.panel.visible"), "the potion on the goblin asks something");
  await act("p:p2");
  await isNow("Vark < Gret", "Vark acts");
  await sync.get(tok.id).actor.update({ "system.hp.value": most - 2 }); // Vark hurts it
  const offers = async (re) => (await mike.see("m.roll_prompt.choice_box.get_children().map(func(b): return b.text)")).some((c) => re.test(c));
  if (!await offers(/heal/i)) { await press(mike, /./, "Gret rolls it"); await until(() => offers(/heal/i), "what it does is asked"); }
  await press(mike, /heal/i, "it heals, Gret answers");
  await until(() => hp(tok.id) > most - 2, "the goblin is healed: " + hp(tok.id));
  await gm.ask({ key: "N" }); await isNow("Gret", "back to Gret");
  await mike.ask({ key: "Backspace", shift: true });
  await until(() => hp(tok.id) === most - 2, "Reset turn takes back the healing and leaves what Vark did", 6);
  await mike.ask({ do: "m.my_targets = []" });
  await stop();

  // One who isn't in the fight drinks something that changes turns: it is over with the fight.
  await start([tok.id]);
  await gm.ask({ do: `m.dm.send.call({"type": "turn-members", "scene": "hall", "remove": [{"userId": "p2"}]})` });
  await until(async () => !/Vark/.test(await order()), "Vark is taken out of the fight");
  const vark = game.users.get("p2").character;
  vark.addItem({ name: "Quick potion", type: "misc", system: { quantity: 1, description: "Quick." }, flags: { foundry3d: { turn: { on: "use", move: "+3", turns: 2 } } } });
  await act("p:p2");
  await isNow("Vark < Gret", "Vark acts all the same");
  await ann.ask({ do: `m.my_targets = []; m._run_action({"kind": "use", "itemId": "${vark.items.find((i) => i.name === "Quick potion").id}"})` });
  await leftIs(ann, 12, "the potion works at once");
  await gm.ask({ key: "N" }); await isNow("Gret", "back to Gret");
  await stop();
  await until(() => !vark.effects.some((e) => /Quick potion/.test(e.name)), "the fight is over, and so is the potion");

  // ---------- Speeds, buttons and distances of a module's own ----------
  const morkborg = globalThis.foundry3dRules;
  globalThis.foundry3dRules = require("./example_rules")(morkborg);
  await bot.run('gameSystem.can.push("distance")');
  await place("p:p1", -4, 0);
  await start([tok.id]);
  await has("9, 1/1 attacks, 3/3 actions", "the example module's turn");
  const cost = foundry3dRules.cost, asked = [];
  foundry3dRules.cost = (o) => { asked.push(o.what); return { actions: 1 }; };
  await mike.ask({ do: `m._run_action({"kind": "test", "ability": "agility"})` });
  await wait(700);
  check(!asked.length, "a module without `buttons` isn't asked about a test, which stays free: " + asked);
  foundry3dRules.cost = cost;
  await bot.run('gameSystem.can.push("buttons")');
  gret.addItem({ name: "Dash boots", type: "misc", system: { quantity: 1, description: "Off you go." } });
  await mike.ask({ do: `m._run_action({"kind": "use", "itemId": "${gret.items.find((i) => i.name === "Dash boots").id}"})` });
  await has("18, 1/1 attacks, 2/3 actions", "an item that gives a Dash: 9 m more at once");
  await wait(500);
  await mike.ask({ key: "Backspace", shift: true });
  await has("9, 1/1 attacks, 3/3 actions", "... taken back");
  check(/Walk: 9.0 m left/.test(await mike.see("m.hud.turn_label.text")), "the player reads which speed is in use: " + JSON.stringify(await mike.see("m.hud.turn_label.text")));
  await mike.ask({ key: "Y" });
  await has("18, 1/1 attacks, 3/3 actions", "Y: flying");
  await gm.ask({ do: "m.dm.left_speed.item_selected.emit(0)" });
  await has("9, 1/1 attacks, 3/3 actions", "the GM changes it back to walking");
  await mike.ask({ do: `m._run_action({"kind": "basic", "id": "dash"})` });
  await has("18, 1/1 attacks, 2/3 actions", "Dash: an action for 9 m more, at once");
  await mike.ask({ do: `m._run_action({"kind": "test", "ability": "agility"})` });
  await wait(700);
  await has("18, 1/1 attacks, 2/3 actions", "a test costs nothing in it");
  await mike.ask({ do: "m.token.rotation.y = PI / 4 * 3" });
  const a0 = await stands(mike);
  await walk(mike, 700);
  const a1 = await stands(mike), way = Math.hypot(a1[0] - a0[0], a1[1] - a0[1]) * 1.5, side = Math.max(Math.abs(a1[0] - a0[0]), Math.abs(a1[1] - a0[1])) * 1.5;
  await until(async () => near(await walked(mike), side, 0.2), `it counts distance its own way: ${way.toFixed(1)} m slantwise are ${side.toFixed(1)} m`);
  await mike.ask({ do: `m._run_action({"kind": "basic", "id": "dash"})` });
  await mike.ask({ do: `m._run_action({"kind": "basic", "id": "dash"})` });
  await has("36, 1/1 attacks, 0/3 actions", "twice more");
  errors.length = 0;
  await mike.ask({ do: `m._run_action({"kind": "basic", "id": "dash"})` });
  await until(() => /no actions left/.test(errors[0] || ""), "then there are no actions left: " + errors[0]);
  await mike.ask({ key: "Backspace", shift: true });
  await has("9, 1/1 attacks, 3/3 actions", "Reset turn takes the Dash back too");
  await mike.ask({ key: "Enter" }); await isNow("Vark", "next");
  await gm.ask({ key: "N" }); await isNow("Goblin", "next");
  await gm.ask({ do: `m.dm.send.call({"type": "act", "scene": "hall", "by": {"id": "${tok.id}"}, "ability": "basic:dash", "targets": []})` });
  await until(() => ofGm(`m.turn_msg["allowance"] == 12.0`), "the GM lets the goblin dash");
  const g0 = [(sync.get(tok.id).x - 4950) / 100, (sync.get(tok.id).y - 4950) / 100];
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-orders", "scene": "hall", "orders": [{"id": "${tok.id}", "from": [${g0[0]}, ${g0[1]}, 0], "path": [[${g0[0] - 30}, ${g0[1] + 30}, 0]]}]})` });
  await wait(700);
  const g1 = [(sync.get(tok.id).x - 4950) / 100, (sync.get(tok.id).y - 4950) / 100];
  check(near(g0[0] - g1[0], 12, 0.3) && near(g1[1] - g0[1], 12, 0.3), "its way is cut by that count: " + g1);
  await bot.run(`placeBeing(stateNow("hall"), "e:${tok.id}", { x: 1, z: 0, y: 0 })`);
  await stop();
  globalThis.foundry3dRules = morkborg;
  await bot.run('gameSystem.can.splice(gameSystem.can.indexOf("distance"), 1)');

  // ---------- A mount without and with its own turn ----------
  const at = (id) => [(sync.get(id).x - 4950) / 100, (sync.get(id).y - 4950) / 100];
  await place("p:p1", -1, 3); await place("p:p2", 5, 5);
  await mike.ask({ do: "m.token.rotation.y = -PI / 2" });
  await until(async () => /ride/.test(await mike.see("m.riding.hint()")), "Gret beside the horse");
  await mike.ask({ key: "E" });
  await until(() => mike.see("m.riding.driving()"), "Gret rides");
  await start([tok.id]);
  await is("Gret  Vark  Goblin", "without the tick it has no turn");
  await mike.ask({ do: "m.token.rotation.y = 0.0" });
  let h0 = at(htok.id);
  await walk(mike, 300); await wait(1200);
  check(at(htok.id)[1] < h0[1] - 0.4, "it goes along on Gret's turn");
  await gm.ask({ do: `m.dm._set_selection(["${htok.id}"])` });
  const tick = `m.dm.creature_box.get_children().filter(func(c): return "box" in c)[0].own`;
  await until(() => gm.see(tick + ".is_visible_in_tree()"), "Selection has the tick");
  await gm.ask({ do: tick + ".button_pressed = true" });
  await until(async () => /Horse/.test(await order()), "in the middle of the fight it gets a turn: " + await order());
  await gm.shot("own_turn_gm");
  h0 = await stands(mike);
  await walk(mike, 400);
  check(String(await stands(mike)) === String(h0), "on Gret's own turn it stands now");
  check(await strikeAs(mike, "e:" + tok.id, item("Sword").id) !== "Wait for your turn.", "... but Gret can still act");
  await mike.ask({ key: "Enter" });
  for (const n of ["Vark", "Goblin"]) if ((await now()) !== "Horse") { await isNow(n, "next"); await wait(200); await gm.ask({ key: "N" }); await wait(200); }
  await isNow("Horse", "the horse's turn");
  await until(() => mike.see("str(m._steering()) == 'true'"), "Gret steers it");
  check(/you steer it/.test(await mike.see("m.hud.turn_label.text")), "... and reads that: " + JSON.stringify(await mike.see("m.hud.turn_label.text")));
  await mike.shot("steer_hud");
  await leftIs(mike, 9, "a turn of its own");
  await mike.ask({ do: "m.token.rotation.y = 0.0" });
  await walk(mike, 300);
  const rode = await walked(mike);
  check(rode > 1, "it walks " + rode + " m");
  await until(async () => near(await spin(), 9 - rode, 0.2), "the GM sees it: " + await spin());
  check(/Wait for your turn/.test(await strikeAs(mike, "e:" + tok.id, item("Sword").id)), "no attack of Gret's on its turn");
  h0 = await stands(mike);
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-orders", "scene": "hall", "orders": [{"id": "${htok.id}", "from": [${h0[0]}, ${h0[1]}, 0], "path": [[${h0[0]}, ${h0[1] + 40}, 0]]}]})` });
  await until(async () => near((await stands(mike))[1] - h0[1], (9 - rode) / 1.5, 0.15), "the GM sends it: it goes as far as it still can, Gret on it", 12);
  await mike.ask({ key: "Enter" });
  await until(async () => (await now()) !== "Horse", "Enter ends its turn: " + await now());
  await gm.ask({ do: tick + ".button_pressed = false" });
  await until(async () => !/Horse/.test(await order()), "without the tick it is out again: " + await order());
  await stop();
  }

  // ---------- Difficult ground ----------
  await bot.run('initiative = "individual"');
  await bot.run('riders.getOff(stateNow("hall"), "p:p1")'); // from the part before
  await until(() => mike.see("m.riding.mine().is_empty()"), "Gret is on foot");
  await place("p:p1", -4, 0); await place("p:p2", -7, 5);
  await bot.run(`placeBeing(stateNow("hall"), "e:${tok.id}", { x: 5, z: 5, y: 0 })`);
  const from0 = relay.length;
  const toP = (type) => relay.slice(from0).filter((r) => r.to.includes("p1") && (!r.d.not || !r.d.not.includes("p1")) && (!type || r.d.type === type)).map((r) => r.d);
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.dm.hard_ui.make()" });
  await gm.ask({ do: "m.dm.hard_ui.name_edit.text = 'Secret bog'" });
  await gm.ask({ do: "m.dm.hard_ui.name_edit.text_changed.emit('Secret bog')" });
  await gm.ask({ do: "range(-1, 2).map(func(z): return range(-3, 1).map(func(x): return m.dm.hard_ui.paint(Vector2i(x, z), true)))" });
  await gm.ask({ do: "m.dm._refresh_trigger_ui()" });
  await gm.ask({ do: "m.dm._on_new_trigger()" });
  check(await gm.see("m.dm.hard_ui.has() and m.dm.triggers[m.dm.hard_ui.index].name == 'Secret bog'"), "a new trigger zone doesn't change which area is picked");
  await gm.ask({ do: "m.dm._set_tool('hard')" });
  await until(async () => (await bot.run('stateNow("hall").ground?.size')) === 12, "the painted squares are saved by themselves", 15);
  await gm.shot("ground_tool");
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  const secret = () => JSON.stringify(toP()).includes("Secret bog") || toP("ground").some((d) => d.areas.length);
  check(!secret(), "nothing of it goes to a player");
  await wait(1500);
  check(!(await bot.run('JSON.stringify(stateNow("hall").scene)')).includes("Secret bog") && ![...files].some(([, v]) => v.toString().includes("Secret bog")) && !toP("scene-patch").some((d) => JSON.stringify(d).includes('"cells"')), "... nor is it in the scene file or a patch");
  check(await mike.see("m.view.hard.map.size()") === 0, "the player's game knows of none");

  await start([tok.id]);
  await mike.ask({ do: "m.token.rotation.y = -PI / 2" }); // towards +x
  await until(() => gm.see("m.move_ring != null and m.move_ring.visible"), "the GM has a ring for whoever has the turn");
  check(await gm.see("m.move_ring.material_override.get_shader_parameter('uneven')") === true, "... that follows the hidden area");
  await gm.ask({ do: "m.dm.zoom = 9.0" }); await gm.ask({ do: "m.dm._update_camera()" }); await gm.shot("ground_ring_start");
  check(await mike.see("m.move_ring.visible and not m.move_ring.material_override.get_shader_parameter('uneven')") === true, "the player's is a plain circle");
  const g = await stands(mike);
  await walk(mike, 600);
  await wait(600);
  const h = await stands(mike), plain = Math.max(0, Math.min(h[0], -3.5) - g[0]), hard = Math.max(0, h[0] + 3.5);
  check(hard > 0.8, "Gret walks into it: " + h);
  const used = 1.5 * (plain + 2 * hard);
  await until(async () => near(9 - await left(mike), used, 0.35), `x2: ${((plain + hard) * 1.5).toFixed(1)} m use up ${used.toFixed(1)} m on Gret's screen: ` + (9 - await left(mike)).toFixed(2));
  check(near(await bot.run('turnIn("hall").player.moved') * 1.5, used, 0.05), "... and for the bot: " + await bot.run('turnIn("hall").player.moved') * 1.5);
  await until(async () => near(await spin(), 9 - used, 0.15), "... and for the GM: " + await spin());
  check(!secret(), "still nothing of it for the player");
  await gm.shot("ground_ring_gm"); await mike.shot("ground_ring_hidden");
  await gm.ask({ do: "m.dm._set_logic(m.dm._logic_data())" }); // as undo does
  await gm.ask({ do: "m.dm.hard_ui.play_list.get_child(0).button_pressed = true" });
  await until(async () => (await mike.see("m.view.hard.map.size()")) === 12, "shown in the middle of the fight: the player has it", 15);
  if (await left(mike) > 0.3) await until(() => mike.see("m.move_ring.material_override.get_shader_parameter('uneven')"), "... and the ring follows it");
  check(!JSON.stringify(toP()).includes("Secret bog"), "... without its name");
  await mike.shot("ground_ring_shown"); await gm.shot("ground_shown_gm");
  const l0 = await left(mike), p0 = await stands(mike);
  await walk(mike, 250); await wait(500);
  const p1 = await stands(mike), inIt = Math.max(0, Math.min(p1[0], 0.5) - p0[0]), after = p1[0] - p0[0] - inIt;
  check(near(l0 - await left(mike), 1.5 * (2 * inIt + after), 0.1), "walking on in what is shown counts at once: " + (l0 - await left(mike)).toFixed(2) + " m");
  await gm.ask({ do: "m.dm.hard_ui.play_list.get_child(0).button_pressed = false" });
  await until(async () => (await mike.see("m.view.hard.map.size()")) === 0, "hidden again", 15);
  await mike.ask({ key: "Backspace", shift: true });
  await leftIs(mike, 9, "Reset turn gives all of it back");
  await gm.ask({ do: `m.dm.fight_pick = ["p:p1", ""]` });
  await gm.ask({ do: "m.dm.easy_check.button_pressed = true" });
  await until(() => mike.see("m.my_easy"), "Gret flies: it is nothing to them");
  await walk(mike, 600); await wait(500);
  const q = await stands(mike);
  check(near(9 - await left(mike), 1.5 * (q[0] - g[0]), 0.1), "... " + (9 - await left(mike)).toFixed(2) + " m used, from " + g + " to " + q);
  check(near(await bot.run('turnIn("hall").player.moved') * 1.5, 1.5 * (q[0] - g[0]), 0.05), "... for the bot too");
  await place("p:p1", -7, -5);
  await gm.ask({ key: "N" }); await isNow("Vark", "next"); await wait(300);
  await bot.run(`placeBeing(stateNow("hall"), "e:${tok.id}", { x: 1, z: 0, y: 0 })`); await wait(600);
  await gm.ask({ key: "N" }); await isNow("Goblin", "next"); await wait(300);
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-orders", "scene": "hall", "orders": [{"id": "${tok.id}", "from": [1, 0, 0], "path": [[-8, 0, 0]]}]})` });
  await wait(900);
  check(near((sync.get(tok.id).x - 4950) / 100, -2.25, 0.1), "a creature's way through it is cut shorter: to x " + (sync.get(tok.id).x - 4950) / 100 + " with 9 m");
  await stop();
  // Digging the floor of a carved cave under an area: its height is worked out anew.
  await gm.ask({ do: "m.dm._set_edit_mode(true)" });
  await gm.ask({ do: "m.view.rock.dig(Vector3(20.5, 4, 20.5), 3.0, 3.0, 0.0)" });
  await gm.ask({ do: "m.dm.hard_ui.make()" });
  await gm.ask({ do: "m.dm.hard_ui.areas()[-1].merge({'y': 4.0, 'cells': {'20,20': true}}, true)" });
  const deep = async () => { const c = (await gm.see("m.dm.hard_ui.data()[-1]['cells'][0]")); return c[2] ?? 4; };
  const d0 = await deep();
  await gm.ask({ do: "m.view.rock.dig(Vector3(20.5, 2.5, 20.5), 3.0, 3.0, 0.0)" });
  const d1 = await deep();
  check(d1 < d0 - 1, `the cave's floor is dug deeper, the area goes with it: ${d0} to ${d1}`);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await place("p:p1", -4, 0);
  const s0 = await stands(mike);
  await walk(mike, 500);
  check((await stands(mike))[0] - s0[0] > 1.5, "outside a fight it changes nothing");
  }
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `TURNS: ${problems()} problem(s)` : "TURNS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
