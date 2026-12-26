// Checks counting ammo (Mörk Borg): what a weapon shoots, that nobody shoots without any, and the GM's switch for it in
// Settings > Gameplay. A real player's and a GM's game with the whole rules bot around a small stand-in for Foundry:
//   node tools/check_ammo.js        (LOG=1: what they say; SHOTS=<folder>: in a window, with pictures)
const { wait, check, until, newId, Hooks, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const hall = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [0, 4, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(hall)));
if (!process.env.LOG) console.warn = console.error = () => {};
const d20 = 10;
const rolled = [];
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
  CONFIG.MB.itemEquipmentTypes = ["weapon", "ammo", "misc"];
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
  let track = true; // the Foundry system's own setting
  game.settings.settings.set("morkborg.trackAmmo", { default: true });
  const get = game.settings.get;
  game.settings.get = (m, k) => (k === "trackAmmo" ? track : get(m, k));
  game.settings.set = async (_m, k, v) => { if (k === "trackAmmo") track = v; };
  const shooter = (name) => ({ name, type: "weapon", system: { equipped: true, weaponType: "ranged", damageDie: "d6", usesAmmo: true } });
  const person = async (name, user) => {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 },
      system: { hp: { value: 9, max: 9 }, abilities: { strength: { value: 0 }, agility: { value: 0 }, presence: { value: 0 }, toughness: { value: 0 } } } });
    a.getRollData = () => a.system;
    await game.users.get(user).update({ character: a.id });
    return a;
  };
  const gret = await person("Gret", "p1"), vark = await person("Vark", "p2");
  const give = async (i) => { gret.addItem(i); const it = gret.items.at(-1); it.getRollData = () => it.system; Hooks.call("createItem", it, {}); return it; };
  const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 99, max: 99 }, attack: "Knife d4", special: "" } });
  goblin.getRollData = () => goblin.system;
  const [foe] = await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: goblin.id, width: 1, x: 4950, y: 4950, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const bot = startBot(`globalThis.foundry.applications = { handlebars: { renderTemplate: async (_f, d) => "<p>" + d.cardTitle + "</p>" } }; Object.assign(globalThis.foundry.utils, { randomID: () => String(Math.random()), getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o) });
    window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls); await page.evaluate(F.installAreas, 1.5);`, { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 800] }); await games[id].ask({ join: 1 }); return games[id]; };
  const [gm, mike, ann] = await Promise.all(["gm", "p1", "p2"].map(enter));
  await until(() => gm.see("m.joined"), "the GM is in", 40);
  for (const g of [mike, ann]) await until(() => g.see("m.joined and m.load_state == ''"), "a player is in", 40);
  errors.length = 0; // (the stand-in has no music)

  const left = (name) => gret.items.find((i) => i.name === name)?.system.quantity ?? 0;
  // One shot at the goblin or at Vark. What it gave: "shot", or why not.
  const shoot = async (weapon, target = { targetId: foe.id }) => {
    const before = errors.length, dice = rolled.length;
    bot.message({ from: "p1", to: "bot", type: "attack", itemId: weapon.id, ...target, light: { a: 2, b: 2, los: true, dist: 3 } }, "p1");
    for (let i = 0; i < 40; i++) {
      await wait(100);
      if (errors.length > before) return errors.at(-1);
      if (rolled.length > dice) return wait(300).then(() => "shot");
      const ask = relay.findLast((r) => r.d.type === "prompt" && !r.done);
      if (ask) { ask.done = true; bot.message({ from: ask.to[0], to: "bot", type: "prompt-answer", id: ask.d.id, step: ask.d.step, choice: ask.d.choices[0].id }, ask.to[0]); }
    }
    return "nothing happened";
  };
  const sheet = (g) => g.see("str(m.sheet.data)");

  // ---------- Counted, as the Foundry system has it from the start ----------
  const bow = await give(shooter("Bow"));
  let r = await shoot(bow);
  check(r === "Bow: you have no arrows left.", "a bow without arrows doesn't shoot: " + r);
  await give({ name: "Bolt", type: "ammo", system: { quantity: 5 } });
  r = await shoot(bow);
  check(r === "Bow: you have no arrows left.", "... not with bolts either: " + r);
  await give({ name: "Arrow", type: "ammo", system: { quantity: 2 } });
  r = await shoot(bow);
  check(r === "shot" && left("Arrow") === 1 && left("Bolt") === 5, `with arrows it does, without picking them first: ${r}, ${left("Arrow")} left`);
  r = await shoot(bow, { targetUserId: "p2" });
  check(r === "shot" && left("Arrow") === 0, `a shot at another character costs one too, and the last one is gone: ${r}, ${left("Arrow")} left`);
  r = await shoot(bow);
  check(r === "Bow: you have no arrows left.", "then it is over: " + r);
  const crossbow = await give(shooter("Crossbow"));
  r = await shoot(crossbow);
  check(r === "shot" && left("Bolt") === 4, `a crossbow takes the bolts: ${r}, ${left("Bolt")} left`);
  const fire = await give({ name: "Fire arrow", type: "ammo", system: { quantity: 3 } });
  await give({ name: "Arrow", type: "ammo", system: { quantity: 9 } });
  await bow.update({ "system.ammoId": gret.items.find((i) => i.name === "Arrow").id });
  r = await shoot(bow);
  check(r === "shot" && left("Arrow") === 8 && fire.system.quantity === 3, "what was picked goes first: " + r);
  const odd = await give(shooter("Spitter"));
  r = await shoot(odd);
  check(r === "Spitter: pick its ammo on the character sheet, tab Items.", "a weapon nothing is known about asks to pick: " + r);
  await until(async () => /Arrow x8/.test(await sheet(mike)), "the sheet offers the ammo", 5);

  // ---------- The GM's switch ----------
  await gm.ask({ do: "m.settings.open()" });
  const tick = "m.settings._switches.get_child(1)";
  await until(() => gm.see("m.settings._switches.get_child_count() == 2 and m.settings._switches.get_child(0).text == 'Track ammo' and " + tick + ".button_pressed"), "Settings > Gameplay has the switch, on", 5);
  await gm.ask({ do: "m.settings._tabs.current_tab = m.settings._tabs.get_tab_count() - 1" });
  await wait(300);
  await gm.shot("ammo");
  await gm.ask({ do: tick + ".button_pressed = false" });
  await until(() => !track, "switched off: Foundry's own setting is off", 5);
  await until(async () => !/Arrow x8/.test(await sheet(mike)), "... the sheet no longer asks for ammo", 5);
  r = await shoot(odd);
  check(r === "shot", "... and anybody can shoot: " + r);
  r = await shoot(bow);
  check(r === "shot" && left("Arrow") === 8, `... nothing is used up: ${r}, ${left("Arrow")} left`);
  await gm.ask({ do: "m._send({'type': 'gameplay-set', 'set': null})" });
  await until(() => track && gm.see(tick + ".button_pressed"), "back to the usual: on", 5);
  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `AMMO: ${problems()} problem(s)` : "AMMO: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
