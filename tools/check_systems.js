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
    { name: "Rope", type: "misc", system: { quantity: 2 } }] : [{ name: "Longsword", type: "weapon", system: { quantity: 1 } }, { name: "Rope", type: "consumable", system: { quantity: 2, description: "Ten metres." } }, { name: "Lucky charm", type: "trinket", system: {} }];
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
  const words = () => mike.see(`(func(): return m.sheet.body.find_children("*", "Label", true, false).map(func(l): return l.text)).call()`);
  const hp = () => (module ? gret.system.hp.value : gret.system.attributes.hp.value);
  await mike.ask({ key: "C" });
  await until(async () => (await words()).some((t) => t === "HP  4 / 6"), "the sheet shows the hit points");
  const w = await words();
  check(w.includes("Agility  +2") && w.includes("Strength  +0") && w.some((t) => t.startsWith("Rope")), "... abilities and items: " + w.join(" | "));
  await mike.shot(module ? "sheet" : "sheet_plain");
  await mike.press("+1");
  await until(() => hp() === 5, "+1 HP");
  await until(async () => (await words()).includes("HP  5 / 6"), "the sheet follows");
  await wait(1500); // (the bot sends the sheet again when Foundry says it changed)
  await mike.press("Use");
  if (module) await until(() => gret.items.find((i) => i.name === "Rope").system.quantity === 1, "Use uses one up");
  else await until(() => gret.items.find((i) => i.name === "Rope").system.quantity === 1, "Use uses one up");
  const imp = await mike.see("m.sheet.buttons[0].visible");
  check(imp === module, "Import sheet... is " + (module ? "there" : "left out"));
  if (module) {
    check(w.includes("Omens  0 / 0") && w.includes("Silver  0") && w.includes("* Sword   d6 ") && w.includes("Leather   tier 1/1") && w.includes("Fists"), "Mork Borg's own things are on it");
    await wait(1500);
    await mike.press("Wear");
    await until(() => gret.items.find((i) => i.name === "Leather").system.equipped, "Wear");
    await until(async () => (await words()).includes("* Leather   tier 1/1"), "... shows");
    await wait(1500);
    await mike.press("Tier -");
    await until(() => gret.items.find((i) => i.name === "Leather").system.tier.value === 0, "Tier -");
  }
  await mike.ask({ do: "m.sheet.close()" });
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
  // Creatures and the GM's rolls.
  await gm.ask({ do: `m.dm.send.call({"type": "enemy-place", "scene": "hall", "enemies": [{"type": "skeleton-warrior", "x": 2, "z": 0, "rot": 0}]})` });
  await until(() => gm.see("m.enemies.size() == 1"), "a Skeleton Warrior is placed");
  const kind = game.actors.find((a) => a.flags.foundry3d?.enemyType === "skeleton-warrior");
  check(module ? kind.type === "creature" && kind.system.hp.max === 8 && kind.system.attack === "Rusty sword d6" && kind.system.morale === 12 : kind.type === "monster" && kind.system.hp.max > 0, "its actor: " + kind.type + " " + JSON.stringify(kind.system));
  const tok = game.scenes.get("sync").tokens.find((t) => t.flags.foundry3d?.enemy);
  await gm.ask({ do: `m.dm._set_selection(["${tok.id}"])` });
  await until(() => gm.see(module ? "m.dm.sheet_label.text.contains('Attack: Rusty sword d6') and m.dm.sheet_label.text.contains('Morale: 12')" : "m.dm.sheet_label.text.contains('Strength: 0')"), "Selection tells about it: " + (await gm.see("m.dm.sheet_label.text")));
  const names = await gm.see("m.dm.roll_buttons.map(func(b): return b.text)");
  check(names.join() === (module ? "Misery check,Morale check,Reaction" : ""), "the GM's rolls: " + names.join());
  await gm.shot(module ? "gm_system" : "gm_plain");
  check(await gm.see("m.can_attack") === module, "attacks are " + (module ? "on" : "off"));
  await bot.run(`foundry(F.enemyAdjustHp, { sceneId: "sync", id: "${tok.id}", delta: -99 })`);
  await until(() => gm.see(`m.enemies.size() == 0 or m.enemies["${tok.id}"].get("dead", false)`), "at 0 HP it is dead", 6);
  check(errors.length === 0, "no errors: " + errors.join(" | "));
  Object.values(games).forEach((g) => g.quit());
  const what = module ? "SYSTEMS (Mork Borg)" : "SYSTEMS (no module)";
  console.log(problems() ? `${what}: ${problems()} problem(s)` : what + ": all right");
  if (problems() || !module) process.exit(problems() ? 1 : 0);
  require("child_process").spawn(process.execPath, [__filename, "--plain"], { stdio: "inherit" }).on("exit", (c) => process.exit(c));
})().catch((e) => { console.log(e); process.exit(1); });
