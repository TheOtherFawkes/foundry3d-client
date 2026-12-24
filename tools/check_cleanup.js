// Checks the GM's Clean up window: what it lists, that nothing is ticked by itself or goes without a
// yes, and that what goes is really gone, with players in the game. The whole rules bot and real games
// around a small stand-in for Foundry; no real Foundry is ever touched:
//   node tools/check_cleanup.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const { wait, check, until, Actor, relay, newWorld, server, startBot, startGame, problems } = require("./stand_in");

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const errors = [];
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) {
    if (relay[shown].d.type === "error") errors.push(relay[shown].d.message);
    for (const id of relay[shown].to) games[id]?.message(relay[shown].d);
  } }, 10);
  const enter = async (id, bot) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ join: 1 }); return games[id]; };

  newWorld("morkborg");
  const scene = game.scenes.get("sync"), tokens = scene.tokens;
  scene.deleteEmbeddedDocuments = async (_t, l) => { for (const id of l) { const t = tokens.get(id); if (!t) throw new Error("no such token"); tokens.drop(t); } };
  // As in Foundry: whoever had a deleted character assigned has none.
  Actor.prototype.delete = async function () { game.actors.drop(this); for (const u of game.users) if (u.character === this) u.character = null; };
  const person = (name, hp, owner, more = {}) => Actor.create({ name, type: "character", ownership: { default: 0, ...(owner ? { [owner]: 3 } : {}) }, system: { hp: { value: hp, max: 5 } }, ...more });
  const token = (a, name, at, f) => scene.createEmbeddedDocuments("Token", [{ name, actorId: a.id, actorLink: !!f.body, width: 1, x: 5000 + at * 100, y: 5000, elevation: 0, displayName: 0, flags: { foundry3d: { enemy: true, type: "actor:" + a.id, rot: 0, ...f } } }]);
  const mikes = await person("Gret", 5, "p1");
  const anns = await person("Vark", -3, "p2");
  await game.users.get("p1").update({ character: mikes.id });
  await game.users.get("p2").update({ character: anns.id });
  const old1 = await person("Old Klort", -2, "p1");
  const old2 = await person("Old Drok", -1, "p1");
  const old3 = await person("Old Risen", -1, "p1");
  const spare = await person("Spare", 4, "p1");
  const nobody = await person("Forgotten", 5, "");
  const npc = await person("Innkeeper", -1, "", { flags: { foundry3d: { npc: true } } });
  await token(old1, "Old Klort", -5, { body: true, scene: "cave" });
  await token(old2, "Old Drok", -4, { body: true, scene: "hall" });
  const goblin = async (name, hp, where) => (await token(await Actor.create({ name, type: "creature", system: { hp: { value: hp, max: 4 } } }), name, 2, { scene: where, model: "skeleton-minion" }))[0];
  const deadHere = await goblin("Goblin 1", 0, "hall"), deadThere = await goblin("Goblin 2", -2, "cave"), alive = await goblin("Goblin 3", 4, "hall");

  globalThis.f3dMusic = { list: () => ({ list: [], lists: [] }) }; // (the stand-in has no playlists)
  const bot = startBot("", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const gm = await enter("gm", bot);
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1", bot), ann = await enter("p2", bot);
  await until(() => mike.see("m.joined and m.load_state == ''"), "a player is in", 30);
  await until(() => ann.see("m.joined and m.death.active()"), "another one is in a dead character", 30);

  const names = (g) => gm.see(`m.dm.clean_up.groups.get("${g}", []).map(func(e): return e["name"])`).then((l) => l.sort().join());
  const total = () => gm.see("m.dm.clean_up.groups.size()");
  const has = (d) => game.actors.includes(d);
  const tick = async (group, name) => {
    await gm.ask({ do: `for h in m.dm.clean_up._tree.get_root().get_children():\n\t\tif h.get_metadata(0) == "${group}":\n\t\t\tfor it in ([h] if "${name}" == "" else h.get_children()):\n\t\t\t\tif "${name}" == "" or it.get_text(0) == "${name}":\n\t\t\t\t\tit.select(0)\n\t\t\t\t\tm.dm.clean_up._tree.edit_selected()` });
    await wait(150);
  };
  const ticks = () => gm.see("m.dm.clean_up._count(m.dm.clean_up._ticked_ones())");
  const text = () => gm.see("m.dm.clean_up._ask.dialog_text");
  const yes = async (what) => { await gm.ask({ do: "m.dm.clean_up._ask.get_ok_button().pressed.emit()" }); await until(() => gm.see("m.dm.clean_up._note.text.contains('Removed') or m.dm.clean_up._note.text.contains('Nothing')"), what); await wait(300); };

  // ---------- The list ----------
  await gm.ask({ size: [1280, 720] });
  await gm.see("m.dm._set_edit_mode(false)");
  await gm.ask({ do: "m.panels.open_window('dm.world')" });
  await wait(300);
  await gm.press("Clean up...");
  await until(async () => (await total()) === 4, "the window opens from World and gets its list");
  check((await names("dead")) === "Old Drok,Old Klort,Old Risen,Vark", "dead characters: " + (await names("dead")));
  check((await names("living")) === "Forgotten,Gret,Spare", "living ones, nobody's too, but no NPCs: " + (await names("living")));
  check((await names("graves")) === "Old Drok,Old Klort,Old Risen", "gravestones: " + (await names("graves")));
  check((await names("bodies")) === "Goblin 1,Goblin 2,Old Drok,Old Klort,Vark", "bodies of all scenes: " + (await names("bodies")));
  check((await ticks()) === 0 && (await gm.see("m.dm.clean_up._ticked_button.disabled")), "nothing is ticked at first");
  await gm.shot("cleanup-list");
  await tick("dead", "Old Klort");
  check((await ticks()) === 3, "a character's gravestone and body go along: " + (await ticks()));
  await tick("dead", "Old Klort");
  check((await ticks()) === 0, "... and stay when it is unticked");
  await tick("dead", "");
  check((await ticks()) === 10, "a heading ticks its whole group: " + (await ticks()));
  await tick("dead", "");
  check((await ticks()) === 0, "... and unticks it");

  // ---------- Some ----------
  await tick("graves", "Old Drok");
  await tick("bodies", "Goblin 2");
  await tick("dead", "Old Risen");
  await tick("dead", "Old Klort");
  await gm.ask({ do: "m.dm.clean_up._ticked_button.pressed.emit()" });
  await wait(300);
  await gm.shot("cleanup-question");
  const said = await text();
  check(/2 dead characters/.test(said) && /3 gravestones/.test(said) && /2 bodies/.test(said) && /can't be undone/.test(said) && !/ALIVE/.test(said), "it asks and says how many of what: " + said.replace(/\s+/g, " "));
  await wait(500);
  check(has(old1) && has(old3) && tokens.includes(deadThere), "nothing goes before the yes");
  await old3.update({ "system.hp.value": 3 }); // lives again while the question stands
  await yes("the ticked ones are removed");
  check(!has(old1) && has(old3) && has(old2) && has(npc), "the ticked character is gone from Foundry, one that lives again is not");
  check(/left alone/.test(await gm.see("m.dm.clean_up._note.text")), "... and it says so: " + (await gm.see("m.dm.clean_up._note.text")));
  check(!tokens.some((t) => t.actorId === old1.id) && !tokens.includes(deadThere) && tokens.includes(deadHere) && tokens.some((t) => t.actorId === old2.id), "their bodies too, the others stay");
  await until(async () => (await mike.see("m.graves.list.size()")) === 0, "players see the gravestones go");
  check(old2.getFlag("foundry3d", "grave")?.gone === true, "a gravestone alone goes without its character");

  // ---------- A living one that is being played ----------
  await tick("living", "Gret");
  await gm.ask({ do: "m.dm.clean_up._ticked_button.pressed.emit()" });
  check(/STILL ALIVE: Gret/.test(await text()) && /Being played right now: Gret/.test(await text()), "a living one is named: " + (await text()).replace(/\s+/g, " "));
  await yes("it is removed");
  check(!has(mikes), "it is gone from Foundry");
  await until(async () => bot.sessions.get("p1")?.actorId === old3.id || bot.making.has("p1") || !(await mike.see("m.joined")), "its player goes on with another one of theirs or makes a new one");
  await until(() => mike.see("m.joined or m.making or m.connect_panel.is_visible_in_tree()"), "... and isn't stuck");

  // ---------- Everything dead ----------
  const mikeNow = bot.sessions.get("p1")?.actorId;
  await gm.ask({ do: "m.dm.clean_up.open()" });
  await until(async () => (await total()) === 4, "the window opens again");
  await gm.ask({ do: "m.dm.clean_up._all_button.pressed.emit()" });
  check(!/ALIVE/.test(await text()), "everything dead at once: " + (await text()).replace(/\s+/g, " "));
  await yes("everything dead is removed");
  check(!has(anns) && !has(old2) && has(spare) && has(nobody) && has(old3) && has(npc), "all dead characters are gone, the living are all there");
  check(!tokens.includes(deadHere) && tokens.includes(alive) && !tokens.some((t) => t.flags.foundry3d?.body), "no body is left, the living creature is");
  check(bot.sessions.get("p1")?.actorId === mikeNow, "a player in a living character notices nothing");
  await until(async () => !(await ann.see("m.joined")) && (await ann.see("m.connect_panel.is_visible_in_tree()")), "the one in the dead character is back at the start");
  await ann.ask({ join: 1 });
  await until(() => ann.see("m.making and m.char_creator.is_open()"), "... and gets the creation screen");
  check((await names("dead")) + (await names("graves")) + (await names("bodies")) === "", "the list shows only the living: " + (await names("living")));
  check(await gm.see("m.dm.clean_up._all_button.disabled"), "nothing dead is left to remove");

  // ---------- Only the GM ----------
  bot.message({ to: "bot", from: "p1", type: "cleanup-do", living: [spare.id], dead: [], graves: [], bodies: [] });
  await wait(500);
  check(has(spare) && errors.some((e) => /Only a DM/.test(e)), "a player can't");
  const other = errors.filter((e) => !/Only a DM/.test(e));
  check(!other.length, "no errors on the way" + (other.length ? ": " + [...new Set(other)].join(" / ") : ""));
  for (const g of Object.values(games)) g.quit();
  console.log(problems() ? `CLEAN UP: ${problems()} problem(s)` : "CLEAN UP: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
