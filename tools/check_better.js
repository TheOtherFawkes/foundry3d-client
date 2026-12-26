// Checks Getting Better (Mörk Borg): the GM gives them (to one, to the party, a number to start with), the player uses
// them up, and a scroll the system finds lands on the sheet. A real player's and a GM's game with the whole rules bot
// around a small stand-in for Foundry; MB=<folder with the Foundry system's own source> runs its real script:
//   node tools/check_better.js        (LOG=1: what they say; SHOTS=<folder>: in a window, with pictures)
const fs = require("fs"), path = require("path");
const { tmp, wait, check, until, newId, Hooks, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const hall = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [0, 4, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(hall)));
if (!process.env.LOG) console.warn = console.error = () => {};
// What the system does, without its own source at hand: everything one better, and a scroll from its table.
fs.writeFileSync(path.join(tmp, "generator.mjs"), process.env.MB ? fs.readFileSync(path.join(process.env.MB, "module/actor/get-better.js")) : `
export async function getBetter(actor) {
  if (globalThis.breaks) throw new Error("The dice fell off the table.");
  ChatMessage.create({ content: "Gain 1 Strength", speaker: ChatMessage.getSpeaker({ actor }) });
  await (await game.packs.get("morkborg.mork-borg-tables").getDocuments()).find((t) => t.name === "Sacred Scrolls").draw();
  await actor.update({ "system.abilities.strength.value": actor.system.abilities.strength.value + 1 });
}`);
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error") errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  Hooks.callAll = Hooks.call;
  Object.assign(CONST, { CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 } });
  CONFIG.sounds = { dice: "dice.wav" };
  globalThis.DOMParser = class { parseFromString(t) { return { body: { textContent: t.replace(/<[^>]*>/g, "") }, querySelector: () => null }; } };
  globalThis.Roll = class { // every die shows its highest
    constructor(formula) { this.formula = formula; this.dice = []; this.terms = []; }
    async evaluate() {
      const [, n, faces] = this.formula.match(/^(\d*)d(\d+)$/) || [0, 1, 0];
      const results = Array.from({ length: Number(n) || 1 }, () => ({ result: Number(faces), active: true }));
      this.dice.push({ faces: Number(faces), results });
      this.terms.push({ results });
      this.total = (Number(n) || 1) * Number(faces);
      this.result = String(this.total);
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
  Doc.prototype.toObject = function () { return JSON.parse(JSON.stringify({ _id: this.id, ...this })); };
  Actor.prototype.createEmbeddedDocuments = async function (_t, l) { for (const d of l) { this.addItem(d); Hooks.call("createItem", Object.defineProperty(this.items.at(-1), "parent", { value: this, configurable: true }), {}); } return this.items.slice(-l.length); };
  Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
  // The system's compendiums: a table that shows what it draws and hands nothing over.
  const scroll = new Doc({ id: "aegis", documentName: "Item", name: "Aegis of Sorrow", type: "scroll", img: "sacred.png", system: { scrollType: "sacred", description: "2d6 extra HP." } });
  scroll.toObject = () => ({ _id: "aegis", name: scroll.name, type: scroll.type, img: scroll.img, system: structuredClone(scroll.system) });
  class RollTable extends Doc {
    async draw() { await ChatMessage.create({ content: "Draws a result" }); return { results: [{ documentUuid: "Compendium.morkborg.mork-borg-items.Item.aegis" }] }; }
  }
  CONFIG.RollTable = { documentClass: RollTable };
  const drawn = RollTable.prototype.draw;
  game.packs.push(Object.assign({ id: "morkborg.mork-borg-tables", documentName: "RollTable", collection: "morkborg.mork-borg-tables", title: "Tables", testUserPermission: () => true,
    getIndex: async () => [], getDocuments: async () => [new RollTable({ name: "Unclean Scrolls" }), new RollTable({ name: "Sacred Scrolls" })] }));
  globalThis.fromUuid = async (id) => (id.endsWith(".aegis") ? scroll : null);
  const person = async (name, user) => {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 }, system: { hp: { value: 9, max: 9 }, silver: 0 } });
    a.getRollData = () => a.system;
    await game.users.get(user).update({ character: a.id });
    return a;
  };
  const gret = await person("Gret", "p1"), vark = await person("Vark", "p2");
  const bot = startBot(`globalThis.foundry.applications = { handlebars: { renderTemplate: async (_f, d) => "<p>" + (d.strOutcome || d.cardTitle) + "</p>" } };
    Object.assign(globalThis.foundry.utils, { randomID: () => String(Math.random()), getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o), setProperty: (o, p, v) => { const k = p.split("."), l = k.pop(); k.reduce((x, n) => (x[n] ??= {}), o)[l] = v; } });
    window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls); await page.evaluate(F.installCards); await page.evaluate(F.installAreas, 1.5);`, { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 800] }); await games[id].ask({ join: 1 }); return games[id]; };
  const [gm, mike, ann] = await Promise.all(["gm", "p1", "p2"].map(enter));
  await until(() => gm.see("m.joined"), "the GM is in", 40);
  for (const g of [mike, ann]) await until(() => g.see("m.joined and m.load_state == ''"), "a player is in", 40);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == '' and m.others.size() == 2"), "the GM sees the hall", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  errors.length = 0; // (the stand-in has no music)

  const left = (a) => a.flags.foundry3d?.counts?.better;
  const all = (kind) => `m.sheet.pages.find_children("*", "${kind}", true, false).filter(func(c): return c.is_visible_in_tree()).map(func(c): return c.text)`;
  const shows = async (n) => (await mike.see(all("Label"))).includes("Getting Better  " + n) && (await mike.see(all("Button"))).includes("Get better...") === (n > 0);
  const strength = () => gret.system.abilities.strength.value;
  const scrolls = () => gret.items.filter((i) => i.type === "scroll").length;
  const use = () => mike.ask({ do: 'm._run_action({"kind": "getBetter"})' });

  // ---------- Without one ----------
  await mike.ask({ key: "C" });
  await until(() => shows(0), "the sheet says none, without a button");
  await use();
  await until(() => errors.includes("No Getting Better left. The GM gives them."), "pressing it anyway (an old hotkey) is refused", 5);
  check(strength() === 0, "... and does nothing");
  errors.length = 0;

  // ---------- The GM gives one ----------
  await gm.ask({ do: 'm.dm._set_selection([], ["p1"])' });
  await gm.press("Gets better");
  await until(() => left(gret) === 1 && left(vark) === undefined, "Selection > Gets better gives the picked character one", 5);
  await until(() => shows(1), "... their sheet has the button now", 5);
  check(game.messages.some((m) => m.content.includes("Gret may get better.")), "... and chat says so");
  await mike.shot("better_sheet");
  await gm.shot("better_gm");
  await mike.press("Get better...");
  check(await mike.see("m.sheet.ask_dialog.visible"), "the button asks first");
  await mike.ask({ do: "m.sheet.ask_dialog.confirmed.emit()" });
  await until(() => strength() === 1 && scrolls() === 1, "the system's script runs, and the scroll it finds is on the sheet", 8);
  check(left(gret) === 0, "it is used up");
  check(game.messages.some((m) => m.content.includes("Gret keeps the scroll Aegis of Sorrow.")), "chat names the scroll");
  check(RollTable.prototype.draw === drawn, "the system's tables are as before");
  await until(() => shows(0), "the button is gone again", 5);

  // ---------- Pressed twice at once, and one that fails ----------
  await gret.update({ "flags.foundry3d.counts.better": 1 });
  await Promise.all([use(), use()]);
  await until(() => errors.length === 1, "pressed twice with one left: the second is refused", 8);
  check(strength() === 2 && left(gret) === 0, "... it counts once: " + strength());
  errors.length = 0;
  if (!process.env.MB) {
    await gret.update({ "flags.foundry3d.counts.better": 1 });
    globalThis.breaks = true;
    await use();
    await until(() => errors.length === 1, "a script that fails says so", 5);
    check(left(gret) === 1, "... and it isn't used up");
    globalThis.breaks = false;
    errors.length = 0;
  }

  // ---------- The whole party, the exact number, the number at the start ----------
  await gret.update({ "flags.foundry3d.counts.better": 0 });
  vark.system.hp.value = -1;
  await gm.ask({ do: 'm._send({"type": "gm-roll", "rule": "giveBetter"})' });
  await until(() => left(gret) === 1, "Combat > Party gets better", 5);
  check(left(vark) === undefined, "... leaves out the dead");
  vark.system.hp.value = 9;
  await gm.press("Party gets better");
  await until(() => left(gret) === 2 && left(vark) === 1, "... and gives everybody else one", 5);
  await gm.ask({ do: 'm._send({"type": "stats-set", "who": [{"userId": "p1"}, {"userId": "p2"}], "change": {"op": "set", "p": "flags.foundry3d.counts.better", "v": 5}})' });
  await until(() => left(gret) === 5 && left(vark) === 5, "Stats and items sets the number for several", 5);
  await vark.unsetFlag("foundry3d", "counts");
  await gm.ask({ do: "m.settings.open()" });
  const spin = "m.settings._switches.get_child(m.settings._switches.get_child_count() - 1)";
  await until(() => gm.see(`m.settings._switches.get_child_count() >= 2 and ${spin} is SpinBox and ${spin}.value == 0`), "Settings > Gameplay has the number to start with", 5);
  await gm.ask({ do: spin + ".value = 3" });
  await until(() => /Getting Better  3/.test(JSON.stringify(relay.findLast((r) => r.d.type === "sheet" && r.to.includes("p2"))?.d || "")), "3 at the start: whoever has none of their own yet has 3", 5);
  check(left(gret) === 5, "... the others keep theirs");
  await gm.ask({ do: "m.settings._tabs.current_tab = m.settings._tabs.get_tab_count() - 1" });
  await wait(300);
  await gm.shot("better_settings");
  await gm.ask({ do: "m._send({'type': 'gameplay-set', 'set': null})" });
  await until(() => gm.see(spin + ".value == 0"), "back to the usual: none", 5);

  // ---------- Reset turn ----------
  const undone = await bot.run(`(async () => {
    const actorId = "${gret.id}", snap = await foundry(F.actorSnapshot, { actorId });
    await foundry(F.sheetAction, { actorId, action: { kind: "getBetter" } });
    const used = game.actors.get(actorId).flags.foundry3d.counts.better;
    await foundry(F.actorRestore, { actorId, snap });
    return [snap.counts.better, used, game.actors.get(actorId).flags.foundry3d.counts.better];
  })()`);
  check(undone.join() === "5,4,5", "Reset turn gives one back that was used in that turn: " + undone);
  check(!errors.length, "no other errors: " + errors.join(" | "));
  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `BETTER: ${problems()} problem(s)` : "BETTER: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
