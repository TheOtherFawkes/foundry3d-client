// Checks Foundry's status effects in the real game: the GM puts them on creatures and players and
// takes them off, effects made in Foundry show too, players see their own and others', hidden names stay
// hidden, and the rules module's part of it. The whole rules bot around a small stand-in for Foundry:
//   node tools/check_status.js        (LOG=1: what it says, SHOTS=<folder>: pictures, in a window)
const fs = require("fs");
const path = require("path");
const { wait, check, until, clone, Doc, Actor, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");

const hall = JSON.stringify({ format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], spawn: [3, 2, 0] });
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(hall));
const svg = (shape) => Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512"><path fill="#fff" d="${shape}"/></svg>`);
const NAMES = { stun: "Stunned", prone: "Prone", poison: "Poisoned", bless: "Blessed", fly: "Flying", silence: "Silenced", invisible: "Invisible" };
Object.keys(NAMES).forEach((id, i) => files.set(`icons/svg/${id}.svg`, svg(i % 2 ? "M256 40 L470 470 L40 470 Z" : "M60 60 H450 V450 H60 Z M160 160 V350 H350 V160 Z")));
if (!process.env.LOG) console.warn = console.error = () => {};

// ---------- Mörk Borg's rules alone ----------
async function rules() {
  const data = Object.fromEntries(["rules", "ranges", "omens", "death", "hud", "effects"].map((f) => [f, JSON.parse(fs.readFileSync(path.join(__dirname, "../rules-bot/systems/morkborg/data", f + ".json"), "utf8"))]));
  const R = require("../rules-bot/systems/morkborg/rules.js")(data);
  CONFIG.statusEffects = Object.entries(NAMES).map(([id, name]) => ({ id, name, img: `icons/svg/${id}.svg` }));
  const one = (type, ...statuses) => ({ name: type, type, statuses: new Set(statuses), items: Object.assign([], { contents: [], get() {} }), system: { hp: { value: 5, max: 5 }, omens: { value: 1 }, abilities: {}, attack: "Bite d4" }, getFlag() {} });
  const refused = (f) => { try { f(); return ""; } catch (e) { return e.message; } };
  const hit = (a, t) => R.attack({ attacker: a, target: t, itemId: "", sight: { dist: 1, los: true } });
  check(refused(() => hit(one("character", "stun"), one("creature"))) === "character can't do that: Stunned.", "stunned: the attack is refused, with the reason");
  check(refused(() => R.use({ attacker: one("character", "silence"), itemId: "" })).includes("Silenced"), "silenced: no powers");
  check(refused(() => hit(one("character", "bless", "poison"), one("creature"))) === "", "poisoned and blessed can attack");
  const dr = async (a, t) => { const out = await R.flow({ state: hit(a, t), attacker: a, target: t, names: { attacker: "A", target: "T" } }); return Number(/DR (\d+)/.exec(out.prompt.text)[1]); };
  const C = (...s) => one("character", ...s), M = (...s) => one("creature", ...s);
  const got = [await dr(M(), C()), await dr(M(), C("prone")), await dr(M("poison"), C()), await dr(M("invisible"), C())];
  check(got.join() === "12,14,10,14", "dodging: 12, prone 14, a poisoned attacker 10, an invisible one 14 (" + got + ")");
  const old = structuredClone(data.omens);
  data.omens.uses.easier.when = ["before"]; // (then the attacker is asked, and the question says the DR)
  const hits = [await dr(C(), M()), await dr(C("poison"), M()), await dr(C(), M("stun"))];
  check(hits.join() === "12,14,8", "hitting: 12, poisoned 14, a stunned target 8 (" + hits + ")");
  data.omens = old;
  check(R.effects({ actor: C("prone", "bless") }).move === 0.5 && R.effects({ actor: C() }).move === 1 && R.effects({ actor: C("prone", "stun") }).move === 0, "walking: half, all, not at all");
}

(async () => {
  globalThis.game = { i18n: { localize: (k) => k } };
  await rules();
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  newWorld("other");
  CONFIG.statusEffects = [...Object.entries(NAMES).map(([id, name]) => ({ id, name, img: `icons/svg/${id}.svg` })), { id: "off", name: "Never offered", img: "", hud: false }, { id: "ship", name: "Only for ships", img: "", hud: { actorTypes: ["vehicle"] } }];
  // As in Foundry each creature on the map has an actor of its own (the stand-in shares one).
  const scene = game.scenes.get("sync"), create = scene.createEmbeddedDocuments;
  const goblin = await Actor.create({ name: "Goblin", type: "monster", system: { hp: { value: 4, max: 4 } } });
  scene.createEmbeddedDocuments = async (...a) => (await create(...a)).map((t) => {
    if (t.actorId !== goblin.id) return t;
    const own = new Actor({ id: goblin.id, name: "Goblin", type: "monster", system: clone(goblin.system) });
    Object.defineProperty(t, "actor", { value: own });
    return t;
  });
  const place = async (x, n) => (await scene.createEmbeddedDocuments("Token", [{ name: "Goblin " + n, actorId: goblin.id, width: 1, x: 5000 + x * 100, y: 5000, elevation: 0, disposition: -1, displayName: 20,
    flags: { foundry3d: { enemy: true, unknown: n, type: "actor:" + goblin.id, model: "skeleton-warrior", scene: "hall", rot: 0 } } }]))[0];
  const a = await place(-1, 1), b = await place(1, 2);
  const hero = async (name, p) => { const h = await Actor.create({ name, type: "hero", system: { hp: { value: 5, max: 5 } } }); h.ownership[p] = 3; game.users.get(p).character = h; return h; };
  const gret = await hero("Gret", "p1"), ann = await hero("Annika", "p2");

  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  // A rules module for this system, as small as can be.
  globalThis.foundry3dRules = { effects: ({ actor }) => ({ move: actor.statuses.has("stun") ? 0 : actor.statuses.has("prone") ? 0.5 : 1, notes: { stun: "Can't walk", prone: "Half as fast" } }) };
  for (const u of ["gm", "p1", "p2"]) game.users.get(u).active = true;
  const [gm, p1, p2] = await Promise.all([startGame("gm", bot), startGame("p1", bot), startGame("p2", bot)]);
  const screens = { gm, p1, p2 };
  let shown = 0;
  const errors = [];
  setInterval(() => { for (; shown < relay.length; shown++) { const { to, d } = relay[shown]; if (d.type === "error") { errors.push(d.message); console.log("error: " + d.message); } for (const u in screens) if (to.includes(u)) screens[u].message(d); } }, 10);
  for (const g of [p1, p2, gm]) await g.ask({ join: 1 });
  for (const g of [p1, p2]) await until(() => g.see("m.joined and m.load_state == '' and m.enemies.size() == 2"), "a player is in", 40);
  await until(() => gm.see("m.joined"), "the GM is in");
  for (const g of [gm, p1]) await g.ask({ size: [1600, 900] });
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == '' and m.others.size() == 2 and m.enemies.size() == 2"), "the GM sees the hall", 20);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  const relayedTo = (u, type) => relay.filter((r) => r.to.includes(u) && r.d.type === type && (!r.d.to || r.d.to === u || r.d.to === "all") && !r.d.not?.includes?.(u)).map((r) => r.d);
  check(relayedTo("p1", "positions").every((d) => !d.fxs && !JSON.stringify(d).includes('"fx"')), "nobody has an effect: nothing is sent about it");
  check((await p1.see("m.hud.effects.visible")) === false, "... and nothing shows");

  const W = "m.dm.status_window";
  const pick = async (creatures, players) => { await gm.ask({ do: `m.dm._set_selection(${JSON.stringify(creatures.map((t) => t.id))}, ${JSON.stringify(players)})` }); await wait(150); };
  await pick([a], []);
  await gm.press("Status effects...");
  await until(() => gm.see(`${W}.visible and ${W}.list.size() == 7`), "the window has what Foundry offers, without what it doesn't");
  await until(() => gm.see(`${W}._bare.is_empty()`), "with their pictures");
  const click = async (name) => {
    await wait(300); // (the window has found its size and place)
    const [x, y, w, h] = await gm.see(`Rect2(${W}._buttons["${name}"].get_global_rect().position + Vector2(${W}.position), ${W}._buttons["${name}"].size)`);
    await gm.ask({ mouse: { at: [[x + w / 2, y + h / 2]] } });
  };
  const has = (o, id) => o.statuses.has(id);
  const badge = (g, map, id) => g.see(`m.${map}["${id}"]["node"].badges != null and m.${map}["${id}"]["node"].badges.visible`);

  await click("id stun");
  await until(() => has(a.actor, "stun"), "one creature: Foundry has the effect");
  check(!has(b.actor, "stun") && !has(goblin, "stun"), "... on its own token only");
  await until(() => badge(p1, "enemies", a.id), "a player sees it above the creature");
  check((await p1.see(`m.enemies["${a.id}"]["node"].label.text`)) === "" && !(await badge(p1, "enemies", b.id)), "... without its name, and not on the other");
  await until(() => gm.see(`${W}._buttons["id stun"].button_pressed`), "the button is down");
  check((await gm.see("m.dm.effects_label.text")) === "Status: Stunned", "Selection says it");
  await gm.shot("window");

  await pick([a, b], ["p1"]);
  await until(() => gm.see(`${W}._buttons["id stun"].text == "Stunned (1 of 3)"`), "three picked, one has it: the window says so");
  await click("id stun");
  await until(() => has(b.actor, "stun") && has(gret, "stun") && has(a.actor, "stun"), "a click puts it on all of them");
  check(!has(ann, "stun") && a.actor.effects.length === 1, "... on nobody else, and on nobody twice");
  await until(() => p1.see("m.hud.effects.visible and m.my_pace == 0.0"), "the player sees their own, and can't walk");
  check((await p1.see("m.hud.effect_list[0][\"name\"] + \"|\" + m.hud.effect_list[0][\"text\"]")) === "Stunned|Can't walk", "... with what it does");
  await until(() => badge(p2, "others", "p1"), "the other player sees it above them");
  check((await p2.see("m.hud.effects.visible")) === false, "... and has none");
  const x0 = await p1.see("m.token.position.x + m.token.position.z * 100");
  const walk = async (g) => { await g.ask({ do: "Input.action_press('move_forward')" }); await wait(700); await g.ask({ do: "Input.action_release('move_forward')" }); await wait(100); };
  await walk(p1);
  check((await p1.see("m.token.position.x + m.token.position.z * 100")) === x0, "walking does nothing");
  await gm.ask({ do: `${W}.hide(); m.dm.zoom = 9.0; m.dm.cam_pitch = 0.6` });
  await wait(300);
  await gm.shot("map");
  await gm.ask({ do: "m.dm.cam_pitch = 1.5" });
  await wait(200);
  await gm.shot("map_above");
  await p1.ask({ do: `m.token.look_at(m.enemies["${b.id}"]["node"].position)` });
  await p1.ask({ do: "m._update_camera()" });
  await wait(500);
  await p1.shot("player");
  await gm.press("Status effects...");
  await until(() => gm.see(`${W}.visible and ${W}._buttons["id stun"].button_pressed`), "opened again: the button is down");

  await click("id stun");
  await until(() => !has(a.actor, "stun") && !has(b.actor, "stun") && !has(gret, "stun"), "all have it: a click takes it off");
  await until(async () => (await p1.see("not m.hud.effects.visible and m.my_pace == 1.0")) && !(await badge(p1, "enemies", a.id)), "it is gone everywhere");
  await walk(p1);
  check((await p1.see("m.token.position.x + m.token.position.z * 100")) !== x0, "... and they walk again");

  // Made in Foundry's own browser: with a name of its own that gives a creature away.
  gret.addEffect({ name: "Cursed by Goblin 1", img: "icons/svg/poison.svg", statuses: ["curse"], duration: { remaining: 3, label: "3 Rounds" } });
  const ring = Object.assign(new Doc({ id: "ring", name: "Ring of flying", img: "icons/svg/fly.svg" }), { statuses: new Set(["fly"]), parent: {} });
  gret.given.push(ring); // (it comes from an item)
  await until(() => p1.see("m.hud.effect_list.size() == 2"), "effects made in Foundry show too");
  check((await p1.see("m.hud.effect_list[0][\"name\"]")) === "Cursed by Unknown creature 1", "... a hidden creature's name stays hidden in them: " + (await p1.see("m.hud.effect_list[0][\"name\"]")));
  check(!JSON.stringify(relayedTo("p1", "positions")).includes("Goblin 1"), "... in all that is sent to players");
  check((await p1.see("m.hud.effects.get_child(0).get_child(1).get_child(0).text")).endsWith("(3 Rounds)"), "... how long it lasts is there");
  await p1.shot("own");
  await pick([], ["p1"]);
  await until(() => gm.see(`${W}._buttons.has("name Cursed by Goblin 1")`), "the GM's window lists it by name");
  await click("name Cursed by Goblin 1");
  await until(() => gret.effects.length === 0, "... and takes it off");
  await click("id fly");
  await until(() => ring.disabled === true, "one from an item is switched off, not deleted");
  await until(() => p1.see("m.hud.effect_list.is_empty()"), "gone from the screen");

  // One that holds several isn't taken off with one of them; one switched off in Foundry comes back on.
  const knocked = ann.addEffect({ name: "Knocked out", img: "http://127.0.0.1:9/never.svg", statuses: ["stun", "prone"] });
  await pick([], ["p2"]);
  await until(() => gm.see(`${W}._buttons.has("name Knocked out") and ${W}._buttons["id prone"].button_pressed`), "one that holds several has a button of its own");
  await click("id prone");
  await until(() => errors.some((t) => t.includes("part of Knocked out")), "taking off a part of it: the GM reads what it belongs to");
  check(ann.effects.includes(knocked), "... and it stays");
  await click("name Knocked out");
  await until(() => !ann.effects.length, "its own button takes it off");
  const asleep = ann.addEffect({ name: "Blessed", img: "icons/svg/bless.svg", statuses: ["bless"], disabled: true });
  await wait(1200);
  await click("id bless");
  await until(() => !asleep.disabled && ann.effects.length === 1, "one that was switched off is switched on again, not doubled");
  await asleep.delete();

  // A picture on a server that never answers holds nothing up.
  const silent = require("net").createServer(() => {});
  await new Promise((r) => silent.listen(0, "127.0.0.1", r));
  const slow = ann.addEffect({ name: "Far away", img: `http://127.0.0.1:${silent.address().port}/x.png`, statuses: ["far"] });
  const t0 = Date.now();
  await until(() => p2.see("m.hud.effect_list.size() == 1"), "a picture on a server that never answers: the effect shows without it");
  check(Date.now() - t0 < 4000, "... at once (" + (Date.now() - t0) + " ms)");
  await slow.delete();
  await until(() => p2.see("m.hud.effect_list.is_empty()"), "... and goes again");

  // Whoever has the turn: how far they may walk follows their effects.
  const turn = bot.run(`(() => { const t = { player: { userId: "p1", base: 6 } }; const out = [];
    for (const f of [1, 0.5, 0]) { moveFactors.set("p:p1", f); out.push(limitTurn(t), t.player.allowance, limitTurn(t)); } moveFactors.set("p:p1", 1); return out; })()`);
  check(turn.join() === "true,6,false,true,3,false,true,0,false", "in a turn: 6 squares, 3 when half as fast, 0 when held");

  // The GM plays a creature; and a dead one shows none.
  await b.actor.toggleStatusEffect("prone", { active: true });
  await gm.ask({ do: `${W}.hide()` });
  await pick([b], []);
  await gm.press("Play as");
  await until(() => gm.see("m.possessing and m.hud.effects.visible and m.my_pace == 0.5"), "Play as: the creature's own effects show");
  await gm.ask({ do: "m._return_to_gm()" });
  await until(() => gm.see("not m.possessing"), "back");
  await a.actor.toggleStatusEffect("bless", { active: true });
  await until(() => badge(p1, "enemies", a.id), "blessed");
  await a.actor.update({ "system.hp.value": 0 });
  await until(async () => !(await badge(p1, "enemies", a.id)), "dead: nothing above it any more");
  await pick([a], []);
  await until(() => gm.see("m.dm.effects_label.text == 'Status: Blessed'"), "... but the GM still finds it in Selection");

  // Only the GM.
  const before = errors.length;
  bot.message({ from: "p1", to: "bot", type: "status-set", who: [{ userId: "p2" }], id: "stun", on: true });
  await until(() => errors.length > before, "a player can't put any on");
  check(!has(ann, "stun"), "... nothing happened");

  Object.values(screens).forEach((g) => g.quit());
  console.log(problems() ? `STATUS EFFECTS: ${problems()} problem(s)` : "STATUS EFFECTS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
