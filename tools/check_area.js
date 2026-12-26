// Checks attacks and abilities that work on an area, with real mouse clicks: aiming on the ground, who is in it, walls,
// one roll of damage and everybody's own defence, the GM's shapes. The whole rules bot with the Mörk Borg rules around a
// small stand-in for Foundry. Needs a screen (SHOTS = where its pictures go):
//   SHOTS=<folder> node tools/check_area.js        (LOG=1: what they say)
const { wait, check, until, newId, Hooks, Doc, Actor, relay, newWorld, files, server, shots, startBot, startGame, problems } = require("./stand_in");

const wall = { a: [-6, -3], b: [6, -3], h: 2.5, w: -1 };
const hall = { format: 1, rooms: [{ p: [[-9, -7], [9, -7], [9, 7], [-9, 7]], h: 2.5 }], lines: [wall], props: [["column_gen", -5, 1, 0, 1.5, -1]], spawn: [0, 4, 0] };
for (const f of ["hall.json", "worlds/w/foundry3d-scenes/hall.json"]) files.set(f, Buffer.from(JSON.stringify(hall)));
if (!process.env.LOG) console.warn = console.error = () => {};
if (!shots) { console.log("Needs a screen: set SHOTS=<folder>."); process.exit(1); }
let d20 = 10;
const rolled = [];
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
    for (const i of a.items) i.getRollData = () => i.system;
    await game.users.get(user).update({ character: a.id });
    return a;
  };
  const gret = await person("Gret", "p1", [
    { name: "Bomb", type: "misc", system: { quantity: 3, description: "Explodes for d10 damage." } },
    { name: "Censer", type: "weapon", system: { equipped: true, weaponType: "melee", damageDie: "d6" }, flags: { foundry3d: { area: { t: "cone", distance: 30, angle: 60, units: "ft" } } } }]);
  const vark = await person("Vark", "p2");
  const goblin = async (n, x, z) => {
    const a = await Actor.create({ name: "Goblin " + n, type: "creature", system: { hp: { value: 9, max: 9 }, attack: "Fire d6", special: "" } });
    a.getRollData = () => a.system;
    return { a, t: (await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin " + n, actorId: a.id, width: 1, x: 4950 + x * 100, y: 4950 + z * 100, elevation: 0, disposition: -1, displayName: 20,
      flags: { foundry3d: { enemy: true, unknown: n, type: "actor:" + a.id, model: "skeleton-minion", scene: "hall", rot: 0 } } }]))[0] };
  };
  const [one, two, behind] = [await goblin(1, 0, -1), await goblin(2, 1, -2), await goblin(3, 0, -4)];
  const hp = () => [gret, vark, one.a, two.a, behind.a].map((a) => a.system.hp.value).join();

  const bot = startBot(`globalThis.foundry.applications = { handlebars: { renderTemplate: async (_f, d) => "<p>" + d.cardTitle + "</p>" } }; globalThis.foundry.utils.randomID = () => String(Math.random());
    window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls); await page.evaluate(F.installAreas, 1.5);`, { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1500, 900] }); await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm"), mike = await enter("p1"), ann = await enter("p2");
  for (const g of [mike, ann]) await until(() => g.see("m.joined and m.load_state == '' and m.enemies.size() == 3"), "a player is in", 40);
  await gm.ask({ do: "m._open_scene('hall')" });
  await until(() => gm.see("m.dm.loaded_scene == 'hall' and m.load_state == '' and m.others.size() == 2 and m.enemies.size() == 3"), "the GM sees the hall", 30);
  await gm.ask({ do: "m.dm._set_edit_mode(false)" });
  await gm.ask({ do: "m.dm.send.call({'type': 'player-move', 'userId': 'p2', 'x': 2.0, 'z': 0.0, 'y': 0.0, 'scene': 'hall'})" });
  await until(() => mike.see("m.others['p2']['node'].position.distance_to(Vector3(2, 0, 0)) < 0.1"), "Vark stands beside the goblins");

  errors.length = 0; // (the stand-in has no music)

  const ways = await mike.see("[m.area.free_ways(Vector3(-5, 0, 3.5), 8.0)[192], m.view.blocks_line(Vector3(-5, 0, 3.5), Vector3(-5, 0, -1.5)), m.area.free_ways(Vector3(2, 0, 3.5), 8.0)[192]]");
  check(Math.abs(ways[0] - 2.5) < 0.1 && ways[1] && Math.abs(ways[2] - 6.5) < 0.1, "the shape ends at a column of rock and at the wall: " + ways);

  // ---------- A player's bomb: a circle where they look ----------
  const look = async (yaw, pitch) => { await mike.ask({ mouse: { at: [[750, 450]], held: true, up: false } }); /* (or the click itself would turn the view) */ await mike.ask({ do: `m.token.rotation.y = ${yaw}; m.look_pitch = ${pitch}; m._update_camera()` }); await wait(350); };
  const click = (g, more = {}) => g.ask({ mouse: { at: [[750, 450]], ...more } });
  const aimed = async (g) => (await g.see("m.area.hit")).sort().join();
  const key = (o) => "e:" + o.t.id;
  await mike.ask({ key: "C" });
  await wait(300);
  await mike.press("Items");
  await mike.press("Use");
  check(await mike.see("m.area.active() and not m.sheet.is_open()"), "Use on a bomb lets it be aimed, with the sheet out of the way");
  await look(0, -0.2);
  await until(async () => (await aimed(mike)) === [key(one), key(two)].sort().join(), "looking at the ground there: both goblins are in it, not the one behind the wall (" + await aimed(mike) + ")", 5);
  check(/^Bomb: 2 in it: /.test(await mike.see("m.hud.target_label.text")), "it says who: " + await mike.see("m.hud.target_label.text"));
  check(/Click: use it here/.test(await mike.see("m.hud.hint_label.text")), "... and what a click does");
  await mike.shot("area_circle");
  await look(0, 0.5);
  check(!(await mike.see("m.area.good")), "in the air it can't be used: " + await mike.see("m.area.text"));
  await mike.ask({ key: "Escape" });
  check(!(await mike.see("m.area.active()")) && gret.items.find((i) => i.name === "Bomb").system.quantity === 3, "Esc takes it back, nothing is used up");
  await mike.ask({ key: "C" });
  await wait(300);
  await mike.press("Use");
  await look(-0.35, -0.2);
  await until(async () => (await aimed(mike)).includes("p:p2"), "a bit to the right Vark is in it too: " + await mike.see("m.area.text"), 5);
  const inIt = await aimed(mike);
  await click(mike);
  await until(() => mike.see("m.roll_prompt.panel.visible"), "a click throws it: the dice are asked for");
  check(await ann.see("m.area._used.size() == 1") || await gm.see("m.area._used.size() == 1"), "everybody sees where it went");
  await ann.shot("area_seen");
  // Clicks one of the choices of a question.
  const pick = async (g, re, text) => {
    let at = null;
    await until(async () => { const l = await g.see("m.roll_prompt.choice_box.get_children().map(func(b): return [b.text, b.get_global_rect().get_center().x, b.get_global_rect().get_center().y]) if m.roll_prompt.panel.is_visible_in_tree() else []"); at = l.find((b) => re.test(b[0])); return !!at; }, text, 8);
    if (at) await g.ask({ mouse: { at: [[at[1], at[2]]] } });
  };
  rolled.length = 0;
  await pick(mike, /Roll d10/, "the d10 can be rolled");
  await pick(mike, /d10 MB\.Damage to /, "it hurts those in it");
  await until(() => ann.see("m.roll_prompt.panel.visible"), "Vark is asked to dodge");
  await pick(ann, /MB\.Dodge/, "... and does");
  await until(() => hp() === "9,6,9,6,9", "everybody in it lost what was rolled once: " + hp());
  check(rolled.filter((f) => f === "d10").length === 1 && rolled.filter((f) => f.startsWith("d20")).length === 1, "one roll of damage, one dodge: " + rolled.join(" "));
  check(gret.items.find((i) => i.name === "Bomb").system.quantity === 2, "one bomb is used up");
  check(inIt.split(",").length === 2, "two were in it");

  // ---------- A weapon that goes in a cone; somebody is left out ----------
  await mike.ask({ key: "C" });
  await wait(300);
  await mike.press("Attack");
  check(await mike.see("m.area.active() and m.area.now['area']['shape'] == 'cone'"), "a weapon with an area is aimed without a target");
  check(Math.abs(await mike.see("m.area.now['area']['size']") - 6.096) < 0.001, "30 ft are 6.1 squares");
  await look(0, -0.15);
  await until(async () => (await aimed(mike)) === [key(one), key(two), "p:p2"].sort().join(), "the cone has the goblins and Vark in it, not the one behind the wall", 5);
  await mike.shot("area_cone");
  await look(-0.4636, -0.05);
  await click(mike, { shift: true });
  await look(0, -0.15);
  await until(async () => (await aimed(mike)) === [key(one), key(two)].sort().join(), "Shift + click on Vark leaves him out: " + await aimed(mike), 5);
  rolled.length = 0;
  d20 = 15;
  await click(mike);
  await until(() => hp() === "9,6,6,3,9", "both goblins are hit: " + hp(), 8);
  check(rolled[0].startsWith("d20") && rolled.filter((f) => f === "d6").length === 1 && rolled.filter((f) => f.startsWith("d20")).length === 2, "to hit goes first, the damage once, a roll to hit for each: " + rolled.join(" "));

  // ---------- The GM's creature: any ability can get an area ----------
  await gm.ask({ do: `m.dm._set_selection(["${one.t.id}"])` });
  await until(() => gm.see("m.dm.ability_box.get_child_count() > 0"), "the GM sees what a goblin can do");
  await wait(300);
  await gm.press("Fire d6");
  check(await gm.see("m.dm.area_box.is_visible_in_tree() and not m.area.active()"), "it works on whoever is clicked, and can get an area");
  const r = await gm.see("m.dm.area_shape.get_global_rect()");
  await gm.ask({ mouse: { at: [[r[0] + r[2] / 2, r[1] + r[3] / 2]] } });
  await wait(300);
  await gm.ask({ key: "Down" });
  await gm.ask({ key: "Enter" });
  await gm.ask({ do: "m.dm.area_shape.get_popup().hide()" });
  if (await gm.see("m.dm.area_shape.selected") !== 1) await gm.ask({ do: "m.dm.area_shape.select(1); m.dm.area_shape.item_selected.emit(1)" });
  await gm.ask({ do: "m.dm.area_size.value = 9.0" });
  await gm.press("Around them");
  const spot = await gm.see("m.camera.unproject_position(Vector3(0, 0, 3))");
  const at = Array.isArray(spot) ? spot : String(spot).match(/-?[\d.]+/g).map(Number);
  await gm.ask({ mouse: { at: [at], held: true, up: false } });
  await until(async () => (await aimed(gm)) === [key(two), "p:p1", "p:p2"].sort().join(), "9 m around it: the other goblin, Gret and Vark, not itself nor the one behind the wall: " + await aimed(gm) , 5);
  await gm.shot("area_gm");
  await gm.press("Keep");
  await until(() => one.a.flags.foundry3d?.areas?.attack__0?.size === 6, "Keep: Foundry has it on the creature");
  rolled.length = 0;
  d20 = 5;
  await gm.ask({ mouse: { at: [at] } });
  await pick(mike, /MB\.Dodge/, "Gret is asked to dodge");
  await mike.shot("area_dodge");
  d20 = 19;
  await pick(ann, /MB\.Dodge/, "Vark is asked as well");
  await until(() => hp() === "6,6,6,3,9", "Gret is hit, Vark dodged, the goblin's roll missed the other: " + hp(), 8);
  check(rolled.filter((f) => f === "d6").length === 1, "one roll of damage for all: " + rolled.join(" "));
  check(!(await gm.see("m.area.active()")), "it is over");

  // Behind a wall, if walls don't stop it.
  await wait(400);
  await gm.press("Fire d6");
  await gm.press("Walls stop it");
  await gm.ask({ mouse: { at: [at], held: true, up: false } });
  await until(async () => (await aimed(gm)).includes(key(behind)), "with Walls stop it off it reaches behind the wall", 5);
  await gm.shot("area_gm_through");
  await gm.ask({ mouse: { at: [at], button: "right" } });
  check(!(await gm.see("m.area.active()")) && await gm.see("m.dm.aiming.is_empty()"), "a right click takes it back");

  // ---------- Whoever attacks a character, only that one rolls to dodge ----------
  rolled.length = 0;
  d20 = 5;
  const before = vark.system.hp.value;
  await gm.ask({ do: "m.dm.send.call({'type': 'act', 'scene': 'hall', 'by': {'userId': 'p1'}, 'ability': 'attack:', 'targets': [{'userId': 'p2'}], 'light': [{'los': true, 'dist': 1.0}]})" });
  await until(() => ann.see("m.roll_prompt.panel.visible"), "a character attacks Vark: Vark is asked to dodge", 8);
  check(rolled.length === 0 && vark.system.hp.value === before, "nothing was rolled and nobody hurt before that: " + rolled.join(" "));
  await pick(ann, /MB\.Dodge/, "Vark dodges");
  await until(() => vark.system.hp.value === before - 3, "hit: " + vark.system.hp.value, 8);
  check(rolled[0].startsWith("d20") && rolled[1] === "1d2" && rolled.length === 2, "the dodge, then the damage: " + rolled.join(" "));
  check(errors.length === 0, "no errors: " + errors.join(" | "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `AREA: ${problems()} problem(s)` : "AREA: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
