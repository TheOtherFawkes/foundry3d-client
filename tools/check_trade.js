// Checks trading: E, asking, offers, agreeing, and that nothing is ever lost or doubled, whoever
// disconnects and wherever Foundry fails in the middle. The whole rules bot and two real games around
// a small stand-in for Foundry; no real Foundry is ever touched:
//   node tools/check_trade.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const Bodies = require("../rules-bot/bodies.js");
const { wait, check, until, newId, clone, Doc, Actor, relay, newWorld, server, startBot, startGame, problems } = require("./stand_in");

if (!process.env.LOG) console.warn = console.error = () => {};
let writes = 0, failAt = 0, dead = false; // the failAt-th write fails; dead: and all after it (the bot is stopped)
const write = async () => {
  await wait(1);
  if (++writes === failAt || (dead && failAt && writes > failAt)) throw new Error("the server is gone");
};
const utils = {
  randomID: () => newId("new"),
  getProperty: (o, p) => p.split(".").reduce((x, k) => x?.[k], o),
  setProperty: (o, p, v) => { const ks = p.split("."), last = ks.pop(); ks.reduce((x, k) => (x[k] ??= {}), o)[last] = v; },
};
class Item extends Doc {
  documentName = "Item";
  getRollData() { return {}; }
  toObject() { const { id, name, type, img, system, flags } = this; return clone({ _id: id, name, type, img, system, flags }); }
}
Actor.prototype.addItem = function (i) { const d = new Item({ system: {}, type: "misc", ...clone(i), id: i._id || i.id || newId("item") }); d.parent = this; this.items.push(d); return d; };
Actor.prototype.createEmbeddedDocuments = async function (_t, l, o) { await write(); return l.map((i) => this.addItem(o?.keepId ? i : { ...i, _id: undefined })); };
Actor.prototype.updateEmbeddedDocuments = async function (_t, l) { await write(); for (const { _id, ...c } of l) await this.items.get(_id).update(c); };
Actor.prototype.deleteEmbeddedDocuments = async function (_t, l) {
  await write();
  for (const id of l) if (!this.items.get(id)) throw new Error("no such item");
  // As the system does: what is in a bag goes with it.
  for (const id of l) { const i = this.items.get(id); this.items.drop(i); for (const c of i.system.items || []) if (this.items.get(c)) this.items.drop(this.items.get(c)); }
};
Actor.prototype.toObject = function () { return clone({ _id: this.id, name: this.name, type: this.type, img: this.img, system: this.system, flags: this.flags, ownership: this.ownership, items: this.items.map((i) => i.toObject()) }); };
const plainUpdate = Actor.prototype.update;
Actor.prototype.update = async function (c) { await write(); return plainUpdate.call(this, c); };

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    const { to, d } = relay[shown];
    if (d.type === "error") errors.push(d.message);
    for (const id of to) games[id]?.message(d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };

  newWorld("morkborg");
  for (const u of game.users) { const set = u.setFlag; u.setFlag = async function (...a) { await write(); return set.apply(this, a); }; }
  CONFIG.MB.itemEquipmentTypes = ["ammo", "armor", "container", "misc", "scroll", "shield", "weapon"];
  const lines = [];
  ChatMessage.getSpeaker = () => ({});
  ChatMessage.create = async (d) => { lines.push(d.content); return d; };
  const person = async (name, user, items, silver) => {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 }, system: { hp: { value: 5, max: 5 }, silver }, items });
    return a;
  };
  const mikes = await person("Gret", "p1", [
    { name: "Arrow", type: "ammo", system: { quantity: 20, description: "Sharp." } },
    { name: "Sword", type: "weapon", system: { quantity: 1, equipped: true, weaponType: "melee", damageDie: "d6" } },
    { id: "bag", name: "Backpack", type: "container", system: { quantity: 1, items: ["rope"] } },
    { id: "rope", name: "Rope", type: "misc", system: { quantity: 1 } },
  ], 50);
  const anns = await person("Vark", "p2", [
    { name: "Arrow", type: "ammo", system: { quantity: 5, description: "Sharp." } },
    { name: "Scroll of Fire", type: "scroll", system: { quantity: 1 } },
  ], 3);
  const spare = await person("Spare", "p1", [], 0);
  await game.users.get("p1").update({ character: mikes.id });
  await game.users.get("p2").update({ character: anns.id });

  const bot = startBot(" Object.assign(globalThis.foundry.utils, page.utils); await page.evaluate(Trade.install);", { utils, exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const mike = await enter("p1", bot), ann = await enter("p2", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  await until(() => ann.see("m.joined and m.load_state == ''"), "another one is in", 30);
  await until(() => mike.see("m.others.has('p2')"), "they see each other");
  errors.length = 0;

  // Everything somebody has, as text.
  const purse = (a) => [...a.items.filter((i) => i.type !== "class").map((i) => `${i.name}:${i.system.quantity ?? 1}`).sort(), "silver:" + a.system.silver].join(" ");
  const both = () => purse(mikes) + " | " + purse(anns);
  const item = (a, name) => a.items.find((i) => i.name === name);
  const w = "m.trade_window.";
  const offered = "str(m.trade_window.theirs.find_children('*', 'Label', true, false).map(func(l): return l.text))";
  const open = (g) => g.see(w + "is_open()");
  const give = (g, a, name, n) => g.ask({ do: `m.trade_window._give("${item(a, name).id}", false, ${n})` });
  const silver = (g, n) => g.ask({ do: `m.trade_window._give("system.silver", true, ${n})` });
  const settled = (g) => until(() => g.see(w + "_seq == int(m.trade_window.trade.get('seq', -1))"), "the offer has arrived", 5);
  const reply = (g, i) => g.ask({ do: `m.roll_prompt.choice_box.get_child(${i}).pressed.emit()` });
  const start = async () => {
    await mike.ask({ do: "m.trade_window.ask({'userId': 'p2'})" });
    await until(() => ann.see("m.roll_prompt.panel.visible"), "the other one is asked");
    await reply(ann, 0);
    await until(async () => (await open(mike)) && (await open(ann)), "the window opens on both screens");
  };

  // ---------- Asking ----------
  await mike.ask({ do: "m.token.position = m.others['p2']['node'].position + Vector3(0, 0, 1); m.token.rotation.y = 0.0" });
  await until(() => mike.see("str(m._trade_near()) == 'p:p2'"), "a character in front of us can be traded with");
  await mike.ask({ do: "m.token.rotation.y = PI" });
  check(await mike.see("str(m._trade_near()) == ''"), "not one behind us");
  await mike.ask({ do: "m.token.rotation.y = 0.0; m._use_nearby()" });
  await until(() => ann.see("m.roll_prompt.panel.visible and 'Gret wants to trade' in m.roll_prompt.text_label.text"), "E asks the other player");
  check(!(await open(mike)), "nothing is open before they say yes");
  await reply(ann, 1);
  await until(() => mike.see("'want to trade' in m.roll_label.text"), "a no is told");
  await start();

  // ---------- Offers ----------
  check((await mike.see(w + "rows.get_child_count()")) === 5, "everything we have is listed: the silver and four things");
  await give(mike, mikes, "Arrow", 12);
  await give(mike, mikes, "Sword", 1);
  await silver(mike, 30);
  await until(() => ann.see(w + "theirs.get_child_count() == 3"), "the other one sees what is offered");
  await give(ann, anns, "Scroll of Fire", 1);
  await until(() => mike.see(`'Scroll of Fire' in ${offered}`), "and the other way round");
  await settled(ann);
  await ann.press("Agree");
  await until(() => mike.see("'Vark agrees' in m.trade_window.state.text"), "we see that they agree");
  await mike.shot("trade");
  await silver(mike, 5);
  await until(() => mike.see("'hasn' in m.trade_window.state.text"), "a change takes the agreement back");
  check(!(await ann.see(w + "agree_button.button_pressed")), "on their screen too");
  const before = both();
  check(before === "Arrow:20 Backpack:1 Rope:1 Sword:1 silver:50 | Arrow:5 Scroll of Fire:1 silver:3", "nothing has moved yet: " + before);

  // ---------- The trade ----------
  await settled(mike);
  await mike.press("Agree");
  await until(() => ann.see("'Gret agrees' in m.trade_window.state.text"), "the first one agrees");
  await ann.press("Agree");
  await until(async () => !(await open(mike)) && !(await open(ann)), "once both agree, it closes");
  check(both() === "Arrow:8 Backpack:1 Rope:1 Scroll of Fire:1 silver:45 | Arrow:17 Sword:1 silver:8", "and everything has changed hands: " + both());
  check(item(anns, "Sword").system.equipped === false, "the sword isn't in anybody's hand");
  check(lines.some((l) => l.includes("Gret gives Vark") && l.includes("12 x Arrow") && l.includes("Vark gives Gret Scroll of Fire")), "the chat says so: " + lines.at(-1));
  check(!game.user.getFlag("foundry3d", "trade"), "nothing is left open in Foundry");

  // ---------- Things that change meanwhile, and leaving ----------
  await start();
  await give(ann, anns, "Arrow", 17);
  await settled(ann);
  await mike.press("Agree");
  await until(() => ann.see("'Gret agrees' in m.trade_window.state.text"), "agreed to 17 arrows");
  await item(anns, "Arrow").update({ "system.quantity": 9 });
  await ann.press("Agree");
  await wait(700);
  check(both().includes("Arrow:8 ") && both().includes("| Arrow:9 "), "with only 9 left, nothing moves before both look again: " + both());
  await until(() => mike.see(`'(x9)' in ${offered}`), "the offer shows 9");
  await ann.ask({ do: "m.trade_window.close()" });
  await until(async () => !(await open(mike)), "one closes it: it closes for both");
  await start();
  await give(ann, anns, "Arrow", 9);
  await settled(ann);
  await ann.press("Agree");
  await until(() => mike.see("'Vark agrees' in m.trade_window.state.text"), "one has agreed");
  let was = both();
  game.users.get("p2").active = false;
  bot.user("p2", false);
  await until(async () => !(await open(mike)), "who disconnects ends it");
  check(both() === was, "and keeps everything");
  games.p2.quit();
  const ann2 = await enter("p2", bot);
  await until(() => ann2.see("m.joined and m.load_state == ''"), "they come back", 30);

  // Disconnecting in the very moment it moves.
  await mike.ask({ do: "m.trade_window.ask({'userId': 'p2'})" });
  await until(() => ann2.see("m.roll_prompt.panel.visible"), "asked again");
  await reply(ann2, 0);
  await until(() => open(mike), "open again");
  await give(ann2, anns, "Arrow", 9);
  await settled(ann2);
  await ann2.press("Agree");
  await until(() => mike.see("'Vark agrees' in m.trade_window.state.text"), "agreed");
  writes = 0;
  await mike.press("Agree");
  for (let i = 0; i < 400 && writes < 2; i++) await new Promise((r) => setImmediate(r));
  bot.user("p2", false);
  bot.user("p1", false);
  await wait(800);
  check(both() === "Arrow:17 Backpack:1 Rope:1 Scroll of Fire:1 silver:45 | Sword:1 silver:8", "both disconnect while it moves: it is done all the same: " + both());

  // ---------- Foundry fails, or the bot is stopped, at every single step ----------
  const T = globalThis.f3dTrade;
  const sides = () => [
    { ref: { actorId: mikes.id }, name: "Gret", gives: { items: [[item(mikes, "Arrow").id, 4], [item(mikes, "Backpack").id, 1]], money: [["system.silver", 10]] } },
    { ref: { actorId: anns.id }, name: "Vark", gives: { items: [[item(anns, "Sword").id, 1]], money: [["system.silver", 2]] } },
  ];
  const all = (a) => JSON.stringify([a.items.map((i) => i.toObject()).sort((x, y) => (x._id < y._id ? -1 : 1)), a.system.silver]);
  was = all(mikes) + all(anns);
  let failed = 0, steps = 0;
  for (dead of [false, true]) {
    for (let n = 1; n < 60; n++) {
      writes = 0;
      failAt = n;
      let error = null;
      try { await T.move({ sides: sides() }); } catch (e) { error = e; }
      failAt = 0;
      if (!error) { // it needed fewer steps than that: done, and taken back for the next round
        steps = n - 1;
        break;
      }
      await T.repair(); // the bot's next start
      if (all(mikes) + all(anns) !== was || game.user.getFlag("foundry3d", "trade")) { failed++; console.log(`         step ${n}, stopped: ${dead}: ${both()}`); }
    }
    if (!dead) check(both() === "Arrow:13 Rope:1 Scroll of Fire:1 Sword:1 silver:37 | Arrow:4 Backpack:1 silver:16", "a bag goes, what was in it stays: " + both());
    await T.move({ quiet: true, sides: [
      { ref: { actorId: mikes.id }, name: "Gret", gives: { items: [[item(mikes, "Sword").id, 1]], money: [["system.silver", 2]] } },
      { ref: { actorId: anns.id }, name: "Vark", gives: { items: [[item(anns, "Arrow").id, 4], [item(anns, "Backpack").id, 1]], money: [["system.silver", 10]] } }] });
    was = all(mikes) + all(anns);
  }
  dead = false;
  check(!failed && steps > 5, `cut off at each of its ${steps} steps, everybody has exactly what they had`);
  for (const bad of [[["system.silver", 9999]], [["system.silver", -5]]]) {
    let error = "";
    const s = sides();
    s[0].gives.money = bad;
    was = both();
    await T.move({ sides: s }).catch((e) => { error = e.message; });
    check(error.includes("no longer has") && both() === was, "nobody can give " + bad[0][1] + " silver");
  }

  // ---------- The same for things taken from a body ----------
  const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 0, max: 4 }, silver: 7 }, items: [
    { name: "Arrow", type: "ammo", system: { quantity: 5, description: "Sharp." } }, { name: "Knife", type: "weapon", system: { quantity: 1, equipped: true } }] });
  const [corpse] = await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin", actorId: goblin.id, width: 1, x: 5250, y: 5250, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const loot = () => Bodies.body({ sceneId: "sync", who: { tokenId: corpse.id }, taker: { actorId: mikes.id }, near: { scene: "hall", x: 3, z: 3, y: 0 }, take: { all: true } });
  was = all(mikes) + all(goblin);
  failed = steps = 0;
  for (dead of [true, false]) {
    for (let n = 1; n < 40; n++) {
      writes = 0;
      failAt = n;
      let error = null;
      try { await loot(); } catch (e) { error = e; }
      failAt = 0;
      if (!error) { steps = n - 1; break; }
      await T.repair();
      if (all(mikes) + all(goblin) !== was || game.user.getFlag("foundry3d", "trade")) { failed++; console.log(`         step ${n}, stopped: ${dead}: ${purse(mikes)} | ${purse(goblin)}`); }
      if (dead && n >= 5) break; // (each step once more with only that one failing, then to the end)
    }
  }
  check(!failed && steps > 4 && purse(goblin) === "silver:0" && item(mikes, "Knife") && !item(mikes, "Knife").system.equipped, `a take cut off at each of its ${steps} steps: nothing lost, nothing twice: ${purse(mikes)} | ${purse(goblin)}`);
  mikes.items.drop(item(mikes, "Knife"));

  // ---------- A turn that is reset ----------
  const S = bot.run("({ tradesBack, F })");
  const turn = async (after) => {
    const p = { snap: await S.F.actorSnapshot({ actorId: mikes.id }), traded: [] };
    const now = both(), s = sides();
    s[0].gives.items = [[item(mikes, "Arrow").id, 4]];
    s[1].gives.items = [[item(anns, s1).id, 1]];
    const result = await T.move({ sides: s });
    p.traded.push({ sides: s, result, i: 0 });
    await after?.();
    await S.tradesBack(p);
    await S.F.actorRestore({ actorId: mikes.id, snap: p.snap });
    return [now, both()];
  };
  let s1 = both().split("|")[1].includes("Sword") ? "Sword" : "Backpack";
  const [a, b] = await turn();
  check(a === b, `it takes the trade back: ${b}`);
  s1 = both().split("|")[1].includes("Sword") ? "Sword" : "Backpack";
  const count = () => [mikes, anns].reduce((n, x) => n + (item(x, "Arrow")?.system.quantity || 0), 0);
  const arrows = count(), coins = mikes.system.silver + anns.system.silver;
  await turn(() => item(anns, "Arrow").update({ "system.quantity": 1 }));
  check(count() === arrows - 3 && mikes.system.silver + anns.system.silver === coins, `one that can't go back stays: no arrow and no coin more than before: ${both()}`);

  // ---------- With one's own other character ----------
  games.p1.quit(); games.p2.quit();
  const mike2 = await enter("p1", bot);
  await until(() => mike2.see("m.joined and m.load_state == ''"), "the first one is back", 30);
  await mike2.ask({ do: `m._send({"type": "char-play", "actorId": "${spare.id}", "tokenId": "", "near": true})` });
  await until(() => mike2.see("m.possessing"), "and plays their second character", 15);
  await mike2.ask({ do: "m.trade_window.ask({'userId': 'p1'})" });
  await until(() => open(mike2), "the first one needs no asking");
  await mike2.ask({ do: "m.trade_window.close()" });
  await mike2.ask({ do: `m._send({"type": "char-play", "actorId": "${mikes.id}", "tokenId": ""})` });
  await until(() => mike2.see("not m.possessing"), "back in the first one", 15);
  await mike2.ask({ do: `m.trade_window.ask({'userId': '${spare.id}'})` });
  await until(() => open(mike2), "the second one can be given things");
  await silver(mike2, 7);
  await settled(mike2);
  await mike2.press("Agree");
  await until(() => spare.system.silver === 7, "it has them at once");

  // ---------- With a character nobody plays: the GM answers ----------
  await corpse.update({ x: 9000, y: 9000 }); // out of reach: E would search it
  const idle = `m.trade_window.ask({'userId': 'p2'})`;
  await until(() => mike2.see("m.others.has('p2') and m.others['p2'].get('away', false)"), "another player's character stands there, nobody plays it");
  await mike2.ask({ do: idle });
  await until(() => mike2.see("'no GM here' in m.roll_label.text"), "without a GM it says so");
  errors.length = 0;
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "a GM comes", 30);
  await wait(500);
  errors.length = 0; // (the music: this stand-in has none)
  await mike2.ask({ do: "m.token.position = m.others['p2']['node'].position + Vector3(0, 0, 1); m.token.rotation.y = 0.0" });
  await until(() => mike2.see("str(m._trade_near()) == 'p:p2'"), "E finds them");
  await mike2.ask({ do: "m._use_nearby()" });
  await until(() => gm.see("m.roll_prompt.panel.visible and 'with Vark' in m.roll_prompt.text_label.text"), "the GM is asked");
  await gm.shot("trade-gm-asked");
  check(await mike2.see("'the GM answers' in m.roll_label.text"), "and the player knows it");
  await reply(gm, 1);
  await until(() => mike2.see("'want to trade' in m.roll_label.text"), "the GM's no is told");
  await mike2.ask({ do: "m._use_nearby()" });
  await until(() => gm.see("m.roll_prompt.panel.visible"), "asked again");
  await gm.ask({ do: "m.roll_prompt.forget(true); m._send({'type': 'join'})" }); // as after a lost connection
  await until(() => gm.see("m.roll_prompt.panel.visible"), "a GM who comes back gets the question again");
  await reply(gm, 0);
  await until(async () => (await open(mike2)) && (await open(gm)), "a yes opens the window on both screens");
  check(await gm.see("m.trade_window.our_title.text == 'Vark gives' and m.trade_window.title.text.begins_with('Trade: Vark with Gret')"), "the GM reads who it is for");
  await gm.ask({ do: "m.trade_window.close()" });
  await until(async () => !(await open(mike2)), "the GM can end it");
  const [gret0, vark0] = [mikes.system.silver, anns.system.silver];
  await mike2.ask({ do: idle });
  await until(() => gm.see("m.roll_prompt.panel.visible"), "once more");
  await reply(gm, 0);
  await until(() => open(gm), "open");
  await silver(mike2, 2);
  await settled(mike2);
  await silver(gm, 3);
  await settled(gm);
  await gm.shot("trade-gm");
  await mike2.press("Agree");
  await until(() => gm.see("'Gret agrees' in m.trade_window.state.text"), "the player agrees");
  check(mikes.system.silver === gret0, "nothing moves without the GM's yes");
  await gm.press("Agree");
  await until(() => mikes.system.silver === gret0 + 1 && anns.system.silver === vark0 - 1, "the GM agrees: it has changed hands");
  await until(async () => !(await open(mike2)) && !(await open(gm)), "and the windows close");
  // The player comes back meanwhile: the GM no longer answers.
  await mike2.ask({ do: idle });
  await until(() => gm.see("m.roll_prompt.panel.visible"), "asked");
  await reply(gm, 0);
  await until(() => open(gm), "open");
  const ann3 = await enter("p2", bot);
  await until(async () => (await ann3.see("m.joined")) && !(await open(gm)) && !(await open(mike2)), "its player comes back: that trade ends", 30);
  // ---------- With an NPC: the GM answers, and it can own silver although its kind has no place for it ----------
  const monk = await Actor.create({ name: "Monk", type: "creature", system: { hp: { value: 4, max: 4 } }, items: [{ name: "Candle", type: "misc", system: { quantity: 3 } }] });
  const [nun] = await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Monk", actorId: monk.id, width: 1, x: 6250, y: 4950, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, type: "actor:" + monk.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]);
  const near = () => mike2.see("str(m._trade_near())"), him = `m.enemies['${nun.id}']`;
  await until(() => mike2.see(`m.enemies.has('${nun.id}')`), "an NPC stands there");
  await mike2.ask({ do: `m.token.position = ${him}['node'].position + Vector3(0, 0, 1); m.token.rotation.y = 0.0` });
  await wait(500);
  check(await near() === "", "an enemy isn't asked to trade");
  await nun.update({ disposition: 0 });
  await until(async () => await near() === "e:" + nun.id, "a neutral one is: E finds it");
  check(!/Monk/.test(await mike2.see("m.enemies.values().map(func(e): return e['name'])") + ""), "its name is still hidden");
  await mike2.ask({ do: "m._use_nearby()" });
  await until(() => gm.see("m.roll_prompt.panel.visible and 'with Monk' in m.roll_prompt.text_label.text"), "the GM is asked");
  await reply(gm, 0);
  await until(async () => (await open(mike2)) && (await open(gm)), "a yes opens the window on both screens");
  check(!/Monk/.test(await mike2.see("m.trade_window.title.text")), "the player doesn't read its name: " + await mike2.see("m.trade_window.title.text"));
  const had = mikes.system.silver;
  await silver(mike2, 5);
  await settled(mike2);
  await gm.ask({ do: `m.trade_window._give("${monk.items.contents[0].id}", false, 2)` });
  await settled(gm);
  await gm.press("Agree");
  await mike2.press("Agree");
  await until(() => mikes.system.silver === had - 5 && item(mikes, "Candle")?.system.quantity === 2, "it is done: " + purse(mikes));
  const C = globalThis.foundry3dCore;
  check(C.moneyOf(nun.actor, "system.silver") === 5 && nun.actor.system.silver === undefined, "the NPC has 5 silver of its own");
  await until(async () => !(await open(mike2)) && !(await open(gm)), "and the windows close");
  // It gives some back, and the rest is on its body.
  await T.move({ sides: [{ ref: { sceneId: "sync", tokenId: nun.id }, name: "Monk", gives: { items: [], money: [["system.silver", 2]] } }, { ref: { actorId: mikes.id }, name: "Gret", gives: { items: [], money: [] } }] });
  check(C.moneyOf(nun.actor, "system.silver") === 3 && mikes.system.silver === had - 3, "it can give silver too");
  await nun.actor.update({ "system.hp.value": 0 });
  await Bodies.body({ sceneId: "sync", who: { tokenId: nun.id }, taker: { actorId: mikes.id }, near: { scene: "hall", x: (nun.x + 50 - 5000) / 100, z: (nun.y + 50 - 5000) / 100, y: 0 }, take: { all: true } });
  check(C.moneyOf(nun.actor, "system.silver") === 0 && mikes.system.silver === had, "what it carries is taken from its body: " + purse(mikes));
  check(!errors.length, "no errors: " + errors.join(" / "));

  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `TRADE: ${problems()} problem(s)` : "TRADE: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log("PROBLEM  " + e.stack); process.exit(1); });
