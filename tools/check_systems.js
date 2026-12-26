// Checks what the game does with a game system's rules module and without one (rules-bot/systems.js, core.js):
// the character sheet, its buttons, tests, macros, triggers, the GM's rolls and creatures, sheet import; then the
// same game in a world whose system has no module. Real clicks, the whole rules bot, a stand-in for Foundry.
//   node tools/check_systems.js      (LOG=2: what they say, SHOTS=<folder>: pictures, needs a screen)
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
  const module = !process.argv.includes("--plain");
  newWorld(module ? "morkborg" : "homebrew");
  Hooks.callAll = Hooks.call;
  Doc.prototype.getFlag = function (s, k) { return k.split(".").reduce((o, p) => o?.[p], this.flags?.[s]); };
  Object.assign(CONST, { CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 } });
  CONFIG.sounds = { dice: "dice.wav" };
  CONFIG.MB.itemEquipmentTypes = ["weapon"];
  for (const k of ["armorTiers", "scrollTypes", "weaponTypes", "handed"]) CONFIG.MB[k] ??= {};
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
  const items = module ? [
    { name: "Sword", type: "weapon", system: { equipped: true, weaponType: "melee", damageDie: "d6", handed: 1 } },
    { name: "Leather", type: "armor", system: { equipped: false, tier: { value: 1, max: 1 } } },
    { name: "Grace of a Dead Saint", type: "scroll", system: { scrollType: "sacred", description: "Heals d4." } },
    { name: "Rope", type: "misc", system: { quantity: 2 } }, { name: "Torch", type: "misc", system: { equipped: true, quantity: 1 } }] : [{ name: "Longsword", type: "weapon", system: { quantity: 1 } }, { name: "Rope", type: "consumable", system: { quantity: 2, description: "Ten metres." } }, { name: "Lucky charm", type: "trinket", system: {} }];
  Roll.prototype.toMessage = async () => {};
  globalThis.Folder = { create: async (d) => { const f = new Doc({ id: newId("folder"), ...d }); game.folders.push(f); return f; } };
  if (!module) await Actor.create({ name: "Pit", type: "hazard", system: { attributes: { ac: { value: 12 }, stealth: { value: 3 } } } }); // no abilities, though it looks like it
  const gret = await person("Gret", "p1", items);
  if (!module) gret.type = "hero";
  gret.system.abilities.agility.value = 2;
  if (!module) { gret.system.attributes = { hp: { value: 4, max: 6 } }; delete gret.system.hp; } else gret.system.hp = { value: 4, max: 6 };
  const bot = startBot(`globalThis.foundry.applications = { handlebars: { renderTemplate: async (_f, d) => "<p>" + d.cardTitle + "</p>" } };
    Object.assign(globalThis.foundry.utils, { randomID: () => String(Math.random()), getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o), setProperty: (o, p, v) => { const k = p.split("."), l = k.pop(); k.reduce((x, n) => (x[n] ??= {}), o)[l] = v; } });
    window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls); await page.evaluate(F.installAreas, 1.5); initiative = await page.evaluate(F.initiativeMode, { mode: "individual" });`, { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1500, 900] }); await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm"), mike = await enter("p1");
  await until(() => mike.see("m.joined and m.load_state == ''"), "the player is in", 40);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == '' and m.others.size() == 1"), "the GM sees the hall", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  errors.length = 0;
  const words = () => mike.see(`(func(): return m.sheet.pages.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)).call()`);
  const hp = () => (module ? gret.system.hp.value : gret.system.attributes.hp.value);
  await mike.ask({ key: "C" });
  await until(async () => (await words()).some((t) => t === "HP  4 / 6"), "the sheet shows the hit points");
  // (a thing is a line with its name and a note: "Sword | d6, right hand")
  const tab = async (id) => { await mike.ask({ do: `m.sheet.show_tab("${id}")` }); return (await words()); };
  const w = [...await words(), ...await tab("abilities"), ...await tab("items")];
  check(w.includes("Agility  +2") && w.includes("Strength  +0") && w.some((t) => t.startsWith("Rope")), "... abilities and items: " + w.join(" | "));
  await mike.shot(module ? "sheet" : "sheet_plain");
  await tab("character");
  await mike.press("+1");
  await until(() => hp() === 5, "+1 HP");
  await until(async () => (await words()).includes("HP  5 / 6"), "the sheet follows");
  await wait(1500); // (the bot sends the sheet again when Foundry says it changed)
  await tab("items");
  await mike.press("Use");
  if (module) await until(() => gret.items.find((i) => i.name === "Rope").system.quantity === 1, "Use uses one up");
  else await until(() => gret.items.find((i) => i.name === "Rope").system.quantity === 1, "Use uses one up");
  const imp = await mike.see("m.sheet.buttons[0].visible");
  check(imp === module, "Import sheet... is " + (module ? "there" : "left out"));
  if (module) {
    check(w.includes("Omens  0 / 0") && w.includes("Silver  0") && w.includes("Sword") && w.includes("d6, right hand") && w.includes("Leather") && w.includes("tier 1/1") && w.includes("Fists"), "Mork Borg's own things are on it");
    await wait(1500);
    await mike.press("Wear");
    await until(() => gret.items.find((i) => i.name === "Leather").system.equipped, "Wear");
    await until(async () => (await words()).includes("tier 1/1, worn"), "... shows");
    await wait(1500);
    await mike.ask({ do: `m.sheet.lists["items"].pick("${gret.items.find((i) => i.name === "Leather").id}")` }); // (its rarer buttons)
    await mike.press("Tier -");
    await until(() => gret.items.find((i) => i.name === "Leather").system.tier.value === 0, "Tier -");
  }
  await mike.ask({ do: "m.sheet.close()" });
  // Buttons that do something else, and scripts that press them.
  const item = (n) => gret.items.find((i) => i.name === n);
  const status = (g) => g.see("m.macro_editor.status.text");
  const write = (g, text) => g.ask({ do: `m.macro_editor.script_edit.text = ${JSON.stringify(text)}` });
  async function menu(label, n) { // right click on a button of the sheet, then the n-th line
    await tab("items");
    const at = await mike.see(`(func(): var b = m.sheet.pages.find_children("*", "Button", true, false).filter(func(x): return x.text == "${label}" and x.is_visible_in_tree())[0]; m.sheet.lists["items"]._scroll.ensure_control_visible(b); return [b.global_position.x + 8, b.global_position.y + 8]).call()`);
    await mike.ask({ mouse: { at: [at], button: "right" } });
    await until(() => mike.see("m.sheet.menu.visible"), `a right click on "${label}" opens its menu`, 4);
    await mike.shot("button_menu");
    await mike.ask({ do: `m.sheet.menu.hide()` });
    await mike.ask({ do: `m.sheet.menu.id_pressed.emit(${n})` });
  }
  async function buttons() {
    const cards = () => game.messages.map((c) => c.content).join("\n");
    gret.system.silver = 20;
    gret.system.omens = { value: 1, max: 2 };
    await mike.ask({ key: "C" });
    await tab("character");
    await until(async () => (await words()).includes("Silver  20"), "the sheet is open");
    await menu("Read", 0);
    await until(() => mike.see(`m.macro_editor.script_edit.text == 'PRESS "Grace of a Dead Saint"'`), "it says what the button does by itself");
    await write(mike, 'GET coins "Silver"\nIF coins >= 5\n  CHANGE "Silver" BY -5\n  CHANGE "Quantity" OF "Rope" TO 4\n  HEAL 2 ME\n  PRESS "Spend Omen"\n  SAY "Paid {coins}, {target} watches."\nEND');
    await mike.ask({ do: "m.macro_editor.name_edit.text = 'Pray'" });
    await mike.shot("button_editor");
    gret.system.hp.value = 2;
    await mike.press("Save");
    await until(async () => (await status(mike)).startsWith("Saved."), "saved: " + (await status(mike)));
    check(JSON.parse(item("Grace of a Dead Saint").flags.foundry3d.buttons).use.n === "Pray", "Foundry keeps it on the scroll");
    await mike.ask({ do: "m.macro_editor.close()" });
    await until(() => mike.see(`m.sheet.pages.find_children("*", "Button", true, false).any(func(b): return b.text == "Pray")`), "the button has its new name");
    await mike.shot("sheet_changed");
    await wait(1500); // (the sheet is drawn anew after a change)
    await mike.press("Pray");
    await until(() => gret.system.hp.value === 4 && gret.system.silver === 15 && item("Rope").system.quantity === 4 && gret.system.omens.value === 0, "it heals, costs silver, changes the rope and spends an Omen");
    await until(() => cards().includes("Paid 20, nobody watches."), "and says so");
    // Its usual thing, with something before it; the script waits for the rolls.
    await wait(1500); // (the sheet is drawn anew after a change)
    await menu("Pray", 0);
    await until(() => mike.see("m.macro_editor.script_edit.text.begins_with('GET coins')"), "the script is there again");
    await write(mike, 'SAY "Hear me"\nPRESS pray "Grace of a Dead Saint"\nIF pray passed\n  SAY "Heard"\nELSE\n  SAY "Silence"\nEND');
    d20 = 15;
    await mike.press("Save and press");
    await until(() => cards().includes("Hear me"), "what is said before it comes before it");
    await until(() => mike.see("m.roll_prompt.panel.visible"), "then the power asks its question");
    check(!cards().includes("Heard"), "the script waits");
    for (let i = 0; i < 6 && !cards().includes("Heard"); i++) {
      const f = await bot.run("(() => { const f = flows.list()[0]; return f && f.prompt ? { id: f.id, step: f.step, c: (f.prompt.choices.find((c) => c.id === 'keep') || f.prompt.choices[0]).id } : null; })()");
      if (f) await mike.ask({ do: `m._send({"type": "prompt-answer", "id": ${f.id}, "step": ${f.step}, "choice": "${f.c}"})` });
      await wait(400);
    }
    await until(() => cards().includes("Heard"), "and goes on once it is over: it worked");
    d20 = 2;
    // Something that isn't there, and a mistake.
    await write(mike, 'PRESS "Trebuchet"');
    await mike.press("Check");
    await until(async () => (await status(mike)).includes('no button "Trebuchet"'), "a button that isn't there is told");
    await write(mike, "PRESS Sword");
    await mike.press("Check");
    await until(async () => (await status(mike)).includes("PRESS needs a button"), "and a mistake");
    await mike.press("Back to the usual");
    await until(() => item("Grace of a Dead Saint").flags.foundry3d.buttons === "{}", "back to the usual");
    await mike.ask({ do: "m.macro_editor.close()" });
    // Every button of the sheet can be pressed by its name.
    const names = await mike.see("m.macro_editor.names.map(func(n): return n['name'])");
    const all = await mike.see("m.sheet.actions.map(func(a): return a['label'])");
    check(all.every((n) => names.includes(n)), "PRESS knows every button: " + all.filter((n) => !names.includes(n)));
    await mike.ask({ key: "M" });
    await until(() => mike.see("m.macro_editor.is_open() and m.macro_editor.left.visible"), "the macros as before");
    await mike.ask({ do: "m.macro_editor.name_edit.text = 'All'" });
    await write(mike, 'PRESS "HP -1"\nPRESS "Wear Leather"\nPRESS "Test AGI"\nPRESS "Torch"\nSAY "All done"');
    await mike.press("Save and run");
    await until(() => cards().includes("All done"), "a macro presses four of them");
    check(gret.system.hp.value === 3 && !item("Leather").system.equipped, "... and they did it: " + gret.system.hp.value);
    await mike.ask({ do: "m.macro_editor.close()" });
    // The player changes the sword itself.
    await wait(1500);
    await menu("Attack", 2);
    await until(() => mike.see("m.sheet.edit.is_open() and not m.sheet.edit.data.is_empty()"), "Edit the item... opens the character's data");
    await mike.ask({ do: `m.sheet.edit._change({"op": "set", "item": "${item("Sword").id}", "p": "system.damageDie", "v": "d12"})` });
    await until(() => item("Sword").system.damageDie === "d12", "the sword does d12 now");
    await mike.shot("own_edit");
    await mike.ask({ do: `m.sheet.edit._change({"op": "give", "item": "${item("Sword").id}", "to": {"userId": "p1"}})` });
    await until(() => errors.some((e) => e.includes("Only a GM")) || mike.see("m.sheet.edit.sheet.status.text.contains('Only a GM')"), "handing things over is trading");
    errors.length = 0;
    await mike.ask({ key: "Escape" });
    await until(async () => (await words()).some((t) => t.includes("d12")), "Esc goes back to the sheet");
    await mike.ask({ do: "m.sheet.close()" });
    errors.length = 0;
    // Two of the same name: the script of the second presses the second.
    const second = await gret.addItem({ name: "Rope", type: "misc", system: { quantity: 5 }, flags: { foundry3d: {} } });
    await bot.run(`(async () => foundry(Buttons.kept, { actorId: "${gret.id}", set: { key: "use:${second.id}", entry: { s: 'PRESS "Rope"\\nSAY "Coiled"' } } }))()`);
    const ropes = () => gret.items.filter((i) => i.name === "Rope").map((i) => i.system.quantity).join();
    const before = ropes().split(",").map(Number);
    const uses = await bot.run(`(async () => (await buttonsOf({ actorId: "${gret.id}", key: "p1" })).buttons.filter((b) => /^rope/i.test(b.name)))()`);
    check(uses.length === 2 && uses[1].name.endsWith("(2)"), "both ropes have a name for PRESS: " + uses.map((u) => u.name));
    await mike.ask({ do: `m._send({"type": "macro-run", "button": "use:${second.id}"})` });
    await until(() => cards().includes("Coiled"), "the second rope's own script runs");
    check(ropes() === [before[0], before[1] - 1].join(), "... and uses up the second one: " + before + " -> " + ropes());
    gret.items.drop(second);
    // Two scripts of one player that each want an area put somewhere: the first is called off, the second gets its place.
    const aimed = await bot.run(`(async () => {
      const ask = (id) => aimFor({ from: "p1", id }, {}).catch((e) => e instanceof CalledOff ? "off" : e.message);
      const one = ask("a"), two = ask("b");
      const first = await one;
      await new Promise((r) => setTimeout(r, 50));
      const waits = aims.get("p1")?.id;
      aims.get("p1")?.done({ x: 1 });
      return [first, waits, (await Promise.race([two, new Promise((r) => setTimeout(r, 1000, "lost"))])).x, aims.size];
    })()`);
    check(JSON.stringify(aimed) === '["off","b",1,0]', "two areas to put somewhere: " + JSON.stringify(aimed));
    await mike.ask({ do: "m.area.stop()" });
    errors.length = 0;
  }
  // The GM: what an ability of a creature does.
  async function abilities(tok) {
    await gm.ask({ do: `m.dm.send.call({"type": "enemy-place", "scene": "hall", "enemies": [{"type": "skeleton-warrior", "x": 2, "z": 2, "rot": 0}]})` });
    let two;
    await until(() => (two = game.scenes.get("sync").tokens.find((t) => t.flags.foundry3d?.enemy && t.id !== tok.id)), "another warrior");
    two.actor.system.hp = { value: 8, max: 8 };
    await until(() => gm.see(`m.enemies.has("${two.id}")`), "it stands there");
    await gm.ask({ do: `m.dm._set_selection(["${two.id}"])` });
    await until(() => gm.see("m.dm.ability_box.get_child_count() > 0"), "its abilities show");
    const first = await gm.see("m.dm.ability_box.get_child(0).text");
    await gm.ask({ do: `m.dm.edit_button.call("attack:#0", "${first}", {"id": "${two.id}"})` });
    await until(() => gm.see(`m.macro_editor.script_edit.text == 'PRESS "${first}"'`), "the GM sees what it does: " + first);
    await gm.shot("gm_button");
    await write(gm, 'DAMAGE 3\nSAY "It bites {target}"');
    await gm.press("Save");
    await until(async () => (await status(gm)).startsWith("Saved."), "saved");
    await gm.ask({ do: "m.macro_editor.close()" });
    const hp = gret.system.hp.value;
    await gm.ask({ do: `m.dm._send_here({"type": "act", "by": {"id": "${two.id}"}, "ability": "attack:#0", "targets": [{"userId": "p1"}], "light": [{}]})` });
    await until(() => gret.system.hp.value === hp - 3, "its attack takes 3 hit points now, without a defence");
    await until(() => game.messages.some((c) => c.content.includes("It bites Gret")), "and says so");
    // A script's second PRESS is quick, and judged by where they stand then: the message says they are far away, next to it they are.
    await wait(1500);
    const rope = gret.items.find((i) => i.name === "Rope");
    await bot.run(`(async () => foundry(Buttons.kept, { actorId: "${gret.id}", set: { key: "use:${rope.id}", entry: { s: 'PRESS "HP +1"\\nPRESS "Sword"\\nSAY "Struck"' } } }))()`);
    const blows = [];
    for (const [near, told] of [[true, 50], [false, 1]]) {
      errors.length = 0;
      await mike.ask({ do: `m.token.position = m.enemies["${two.id}"]["node"].position + Vector3(${near ? 0.9 : 6}, 0, 0)` });
      await wait(700);
      await bot.run(`(globalThis.asked = [], globalThis.look = globalThis.look || lookAgain, lookAgain = async (job) => { const t = Date.now(); await look(job); asked.push([Date.now() - t, job.light[0]?.dist]); })`);
      await mike.ask({ do: `m._send({"type": "macro-run", "button": "use:${rope.id}", "targets": [{"id": "${two.id}"}], "light": [{"los": true, "dist": ${told}}]})` });
      await until(() => globalThis.asked.length === 2, "two presses", 6);
      await wait(600);
      blows.push([...globalThis.asked[1], errors.join()]);
      for (let i = 0; i < 6; i++) {
        const f = await bot.run("(() => { const f = flows.list()[0]; return f && f.prompt ? { id: f.id, step: f.step, c: f.prompt.choices[0].id } : null; })()");
        if (f) await mike.ask({ do: `m._send({"type": "prompt-answer", "id": ${f.id}, "step": ${f.step}, "choice": "${f.c}"})` });
        await wait(300);
      }
    }
    check(blows.every((b) => b[0] < 1000), "the second PRESS comes at once: " + blows.map((b) => b[0] + " ms"));
    check(blows[0][1] < 1.5 && !blows[0][2] && blows[1][1] > 5 && blows[1][2], "... and goes by where they stand now: " + JSON.stringify(blows));
    errors.length = 0;
  }
  // Tests, macros, triggers.
  const said = () => rolled.length;
  if (!module) {
    const n = said();
    await mike.ask({ do: `m._run_action({"kind": "test", "ability": "agility"})` });
    await until(() => said() > n, "an ability test rolls: " + rolled.at(-1));
  }
  await bot.run(`T.parseScript("WHEN player ENTERS\\nTEST agi DR 14\\nTEST presence")`);
  const p = await bot.run(`T.parseScript("WHEN player ENTERS\\nTEST agi DR 14\\nTEST presence")`);
  check(JSON.stringify(p.body.map((s) => [s.ability, s.dr])) === '[["agility",14],["presence",12]]', "scripts know the abilities: " + JSON.stringify(p.body));
  check((await bot.run(`Mac.parseMacro("ROLL hit d20+presence\\nTEST a strength\\nSAY \\"{a}\\"")`)).ok, "macros too");
  check((await bot.run("Mac.parseMacro(macroExample())")).ok, "the example macro is right");
  check((await gm.see("m.dm.trigger_templates.filter(func(t): return t.begins_with('TEST'))"))[0] === "TEST agility DR 12", "the trigger editor's line");
  // SAY: lines of the same moment stand below each other, a countdown shows one number at a time.
  const say = (text) => bot.run(`send({ to: "all", type: "trigger-say", scene: "hall", text: "${text}" })`);
  const reads = () => mike.see("m.say_label.text");
  await say("five"); await say("and go");
  await until(async () => (await reads()) === "five\nand go", "two lines at once can both be read");
  await wait(1000);
  await say("four");
  await until(async () => (await reads()) === "four", "a second later the next one takes their place", 3);
  if (module) await buttons();
  // Creatures and the GM's rolls.
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-place", "scene": "hall", "enemies": [{"type": "skeleton-warrior", "x": 2, "z": 0, "rot": 0}]})` });
  await until(() => gm.see("m.enemies.size() == 1"), "a Skeleton Warrior is placed");
  const kind = game.actors.find((a) => a.flags.foundry3d?.enemyType === "skeleton-warrior");
  check(module ? kind.type === "creature" && kind.system.hp.max === 8 && kind.system.attack.name === "Rusty sword d6" && kind.system.morale === 12 : kind.type === "monster" && kind.system.hp.max > 0, "its actor: " + kind.type + " " + JSON.stringify(kind.system));
  const tok = game.scenes.get("sync").tokens.find((t) => t.flags.foundry3d?.enemy);
  await gm.ask({ do: `m.dm._set_selection(["${tok.id}"])` });
  await until(() => gm.see(module ? "m.dm.sheet_label.text.contains('Attack: Rusty sword d6') and m.dm.sheet_label.text.contains('Morale: 12')" : "m.dm.sheet_label.text.contains('Strength: 0')"), "Selection tells about it: " + (await gm.see("m.dm.sheet_label.text")));
  const names = await gm.see("m.dm.roll_buttons.map(func(b): return b.text)");
  check(names.join() === (module ? "Misery check,Morale check,Reaction" : ""), "the GM's rolls: " + names.join());
  await gm.shot(module ? "gm_system" : "gm_plain");
  check(await gm.see("m.can_attack") === module, "attacks are " + (module ? "on" : "off"));
  await bot.run(`foundry(F.enemyAdjustHp, { sceneId: "sync", id: "${tok.id}", delta: -99 })`);
  await until(() => gm.see(`m.enemies.size() == 0 or m.enemies["${tok.id}"].get("dead", false)`), "at 0 HP it is dead", 6);
  if (module) await abilities(tok);
  check(errors.length === 0, "no errors: " + errors.join(" | "));
  Object.values(games).forEach((g) => g.quit());
  const what = module ? "SYSTEMS (Mork Borg)" : "SYSTEMS (no module)";
  console.log(problems() ? `${what}: ${problems()} problem(s)` : what + ": all right");
  if (problems() || !module) process.exit(problems() ? 1 : 0);
  require("child_process").spawn(process.execPath, [__filename, "--plain"], { stdio: "inherit" }).on("exit", (c) => process.exit(c));
})().catch((e) => { console.log(e); process.exit(1); });
