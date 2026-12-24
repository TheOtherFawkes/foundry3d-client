// Checks the chat and dice window: buttons, formulas, secret rolls, whispers, roll tables, who gets
// what, and that no hotkey fires while somebody types. The whole rules bot and real games around a
// small stand-in for Foundry; no real Foundry is ever touched:
//   node tools/check_chat.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const { wait, check, until, newId, List, Hooks, Doc, Actor, relay, newWorld, server, startBot, startGame, problems } = require("./stand_in");

if (!process.env.LOG) console.warn = console.error = () => {};
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {};
  const got = { gm: [], p1: [], p2: [] }; // everything each screen is sent
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    if (relay[shown].d.to !== "all" && relay[shown].d.to !== id) continue;
    got[id]?.push(relay[shown].d);
    games[id]?.message(relay[shown].d);
  } }, 10);

  // ---------- Foundry's chat, dice and tables, as far as the bot uses them ----------
  newWorld("morkborg");
  Object.assign(CONST, { CHAT_MESSAGE_STYLES: { OTHER: 0, OOC: 1, IC: 2, EMOTE: 3 } });
  CONFIG.sounds = { dice: "dice.wav" };
  const plain = (t) => t.replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&amp;/g, "&");
  globalThis.DOMParser = class { parseFromString(t) { const at = t.indexOf('<ul class="table-results">'); return { body: { textContent: plain(t) }, querySelector: () => (at < 0 ? null : { innerHTML: t.slice(at) }) }; } };
  globalThis.Roll = class {
    constructor(formula, data) { this.formula = formula.replace(/@([\w.]+)/g, (_, k) => k.split(".").reduce((o, p) => o?.[p], data) ?? 0); this.dice = []; this.terms = []; }
    static validate(f) { return /^[\dd+\-*/ @a-z.()]+$/i.test(f) && /\d/.test(f); }
    async evaluate() {
      this.total = this.formula.split("+").map((p) => p.trim()).reduce((n, p) => {
        const [, count, faces] = p.match(/^(\d*)d(\d+)$/) || [];
        if (!faces) return n + Number(p);
        const results = Array.from({ length: Number(count) || 1 }, () => ({ result: 1 + Math.floor(Math.random() * faces), active: true }));
        this.dice.push({ faces: Number(faces), results });
        return n + results.reduce((m, r) => m + r.result, 0);
      }, 0);
      this.result = String(this.total);
      return this;
    }
    toJSON() { return { formula: this.formula, total: this.total }; }
  };
  for (const u of game.users) u.isGM = u.role >= 3;
  const messages = game.messages;
  globalThis.ChatMessage = class extends Doc {
    documentName = "ChatMessage";
    static getSpeaker({ actor }) { return { actor: actor?.id, alias: actor?.name }; }
    static async create(d) {
      const m = new ChatMessage({ id: newId("msg"), whisper: [], blind: false, style: 0, timestamp: Date.now(), author: game.user.id, content: "", ...d, rolls: [] });
      m.rolls = d.rolls || [];
      Object.defineProperty(m, "author", { get: () => game.users.get(m._author), set: (id) => { m._author = id; } });
      m.author = d.author || game.user.id;
      Hooks.call("preCreateChatMessage", m);
      messages.push(m);
      Hooks.call("createChatMessage", m);
      return m;
    }
  };
  const table = (id, name, own, results) => ({ id, uuid: "RollTable." + id, documentName: "RollTable", name, folder: null, results, testUserPermission: (u) => u.role >= 4 || own,
    async draw() {
      if (!this.results.length) return { results: [] };
      const roll = await new Roll("1d" + this.results.length).evaluate();
      const r = this.results[roll.total - 1];
      await ChatMessage.create({ flavor: `Draws a result from the ${name} table`, rolls: [roll], content: `<div class="table-draw"><div class="dice-roll">1d6 ${roll.total}</div><ul class="table-results"><li>${r}</li></ul></div>` });
      return { roll, results: [r] };
    } });
  game.tables = new List(table("weather", "Weather", true, ["Grey ash"]), table("secret", "Secret names", false, ["Verhu"]), table("empty", "Empty one", false, []));
  game.packs.push({ documentName: "RollTable", collection: "mb.tables", title: "Compendium", testUserPermission: () => true, getIndex: async () => [{ _id: "loot", name: "Occult treasures" }] });
  const loot = Object.assign(table("loot", "Occult treasures", false, ["A grey hand"]), { pack: "mb.tables" });
  game.packs.get = () => game.packs[0];
  const uuids = { "Compendium.mb.tables.RollTable.loot": loot };
  globalThis.fromUuid = async (id) => uuids[id] || game.tables.find((t) => t.uuid === id);

  const person = async (name, user) => { const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 }, system: { hp: { value: 5, max: 5 }, abilities: { strength: { value: 2 } } } }); a.getRollData = () => a.system; await game.users.get(user).update({ character: a.id }); return a; };
  await person("Gret", "p1");
  await person("Vark", "p2");
  const goblin = await Actor.create({ name: "Goblin", type: "creature", system: { hp: { value: 3, max: 3 } } });
  await game.scenes.get("sync").createEmbeddedDocuments("Token", [{ name: "Goblin 1", actorId: goblin.id, width: 1, x: 5300, y: 5000, elevation: 0, displayName: 0, flags: { foundry3d: { enemy: true, type: "actor:" + goblin.id, rot: 0, scene: "hall", model: "skeleton-minion", unknown: 1 } } }]);

  const bot = startBot("window.__f3dRoll = (e) => onRoll(e); await page.evaluate(F.installRolls);", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm");
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1"), ann = await enter("p2");
  for (const g of [mike, ann]) await until(() => g.see("m.joined and m.load_state == ''"), "a player is in", 30);

  const lines = (id) => got[id].filter((d) => d.type === "roll-log").flatMap((d) => d.list);
  const last = () => messages.at(-1);
  const click = async (g, what, button = "left") => { const r = await g.see(`m.roll_log.${what}.get_global_rect()`); await g.ask({ mouse: { at: [[r[0] + r[2] / 2, r[1] + r[3] / 2]], button } }); };
  const newOne = async (fn, text) => { const n = messages.length; await fn(); await until(() => messages.length === n + 1, text, 5); await wait(150); return last(); };
  const inLog = (g, id) => g.see(`not m.roll_log.find("${id}").is_empty()`);

  // ---------- Dice ----------
  await mike.ask({ key: "T" });
  check(await mike.see("m.roll_log.is_open() and m.roll_log.chat.line.has_focus()"), "T opens the window, ready to write");
  await until(() => mike.see("m.roll_log.chat.whom.item_count == 3"), "it lists Everyone, the GM and Ann");
  await mike.press("d20");
  await until(() => messages.length === 1, "the d20 button rolls in Foundry");
  await wait(150);
  check(last().author.id === "p1" && last().speaker.alias === "Gret" && last().rolls[0].formula === "1d20" && last().whisper.length === 0, "as a message of the player's own, for everyone");
  for (const [n, g] of Object.entries(games)) check(await inLog(g, last().id), n + " has it in the dice log");
  check(await gm.see(`m.dm.roll_view.by_id.has("${last().id}")`), "the GM's Combat window shows it too");
  await click(mike, "chat.formula");
  await mike.ask({ type: "2d6+@abilities.strength.value # Sneaking" });
  let m = await newOne(() => mike.ask({ key: "Enter" }), "a typed formula rolls");
  check(m.rolls[0].formula === "2d6+2" && m.flavor === "Sneaking" && m.rolls[0].dice[0].results.length === 2, `with the character's own numbers: ${m.rolls[0].formula}, "${m.flavor}"`);
  await mike.see("m.roll_log.chat.formula.set_text('2d6 # Luck')");
  for (const d of [6, 8]) await click(mike, `chat.formula.get_parent().get_parent().get_child(2).get_child(${[4, 6, 8].indexOf(d)})`, "right");
  check((await mike.see("m.roll_log.chat.formula.text")) === "3d6 + 1d8 # Luck", "right clicks add dice to the formula: " + (await mike.see("m.roll_log.chat.formula.text")));
  let n = messages.length;
  await mike.see("m.roll_log.chat.formula.set_text('hello')");
  await mike.press("Roll");
  await until(() => mike.see("m.roll_log.chat.error.visible"), "nonsense gets an answer in the window");
  check(messages.length === n && /can't be rolled/.test(await mike.see("m.roll_log.chat.error.text")), "... and no roll: " + (await mike.see("m.roll_log.chat.error.text")));
  await mike.shot("chat-player");

  await mike.see("m.roll_log.chat.show_pick.select(1)");
  m = await newOne(() => mike.press("d100"), "a roll for the GM");
  check(m.whisper.includes("gm") && !m.blind && (await inLog(gm, m.id)) && (await inLog(mike, m.id)) && !lines("p2").some((e) => e.id === m.id), "the GM and whoever rolls see it, Ann gets nothing");
  await mike.see("m.roll_log.chat.show_pick.select(2)");
  m = await newOne(() => mike.press("d6"), "a roll only for the GM");
  check(m.blind && (await inLog(gm, m.id)) && !lines("p1").some((e) => e.id === m.id) && !lines("p2").some((e) => e.id === m.id), "only the GM gets it: " + JSON.stringify([m.whisper, lines("gm").find((e) => e.id === m.id)]));
  await mike.see("m.roll_log.chat.show_pick.select(0)");
  await gm.see("m.dm.rolls_public.set_pressed(false)");
  await wait(300);
  m = await newOne(() => mike.press("d8"), "a roll while the GM hides new rolls");
  check(m.blind && !lines("p1").some((e) => e.id === m.id) && (await inLog(gm, m.id)), "stays with the GM");
  await gm.see("m.dm.rolls_public.set_pressed(true)");
  await wait(300);

  // ---------- Writing, and no hotkeys ----------
  const state = () => mike.see("[m.token.position, m.sheet.is_open(), m.macro_editor.is_open(), m.look_editor.is_open(), m.roll_log.is_open(), m.settings._root.visible, m.token.rotation.y, m.view.fx.quality]").then(JSON.stringify);
  const before = await state(), sentBefore = mike.sent.length;
  await click(mike, "chat.line");
  await mike.ask({ type: "tcvmwasdqelxrfg 1234567890 <b>Goblin 1</b> & \"co\"" });
  check((await state()) === before, "typing fires no hotkey");
  m = await newOne(() => mike.ask({ key: "Enter" }), "Enter sends it");
  check(!mike.sent.slice(sentBefore).some((d) => !["chat-say", "move"].includes(d.type)), "... and nothing else: " + [...new Set(mike.sent.slice(sentBefore).map((d) => d.type))]);
  check(m.style === 2 && m.content.includes("&lt;b&gt;") && m.author.id === "p1", "in Foundry's chat, spoken by the character, with no HTML of its own");
  const text = lines("p2").find((e) => e.id === m.id);
  check(text?.text.includes('<b>Goblin 1</b> & "co"') && text.name === "Gret" && text.by === "Mike", "Ann reads it word for word: " + JSON.stringify(text));
  check(!(await gm.see(`m.dm.roll_view.by_id.has("${m.id}")`)), "the Combat window has only rolls");
  check(await mike.see("m.roll_log.chat.line.text == '' and m.roll_log.chat.line.has_focus()"), "the line is empty and ready for more");
  await until(() => ann.see("m.roll_prompt.feed_box.get_children().any(func(c): return str(c.find_children('*', 'Label', true, false)[0].text).begins_with('Gret (Mike): '))"), "it shows on Ann's screen for a moment");

  await mike.see("m.roll_log.chat.whom.select(2)");
  await mike.ask({ type: "psst" });
  m = await newOne(() => mike.ask({ key: "Enter" }), "a whisper");
  check(JSON.stringify(m.whisper) === '["p2"]' && (await inLog(ann, m.id)) && (await inLog(mike, m.id)) && !lines("gm").some((e) => e.id === m.id), "only Ann and Mike get it, as in Foundry not even the GM");
  await mike.see("m.roll_log.chat.whom.select(1)");
  await mike.ask({ type: "help" });
  m = await newOne(() => mike.ask({ key: "Enter" }), "a whisper to the GM");
  check((await inLog(gm, m.id)) && !lines("p2").some((e) => e.id === m.id) && lines("gm").find((e) => e.id === m.id).whisper[0] === "the GM", "only the GM gets it: " + JSON.stringify([m.whisper, lines("gm").find((e) => e.id === m.id)]));
  await mike.see("m.roll_log.chat.whom.select(0)");
  for (const [typed, ok, what] of [
    ["/w Vark by name", (x) => x.whisper[0] === "p2" && x.content === "by name", "/w with a character's name"],
    ["/w [Ann, gm] both", (x) => x.whisper.includes("p2") && x.whisper.includes("gm") && x.content === "both", "/w to several"],
    ["/me waves", (x) => x.style === 3 && x.content === "Gret waves", "/me"],
    ["/gmr 1d4", (x) => x.rolls.length === 1 && x.whisper.includes("gm"), "/gmr"]]) {
    await mike.ask({ type: typed });
    m = await newOne(() => mike.ask({ key: "Enter" }), what);
    check(ok(m), "... does what it does in Foundry");
  }
  n = messages.length;
  await mike.ask({ type: "/w Nobody hi" });
  await mike.ask({ key: "Enter" });
  await until(() => mike.see("m.roll_log.chat.error.visible"), "a wrong name gets an answer");
  check(messages.length === n, "... and is said to nobody");
  await mike.ask({ key: "Escape" });
  check(!(await mike.see("m.roll_log.is_open()")) && !(await mike.see("m.settings._root.visible")), "Esc closes the window, and only that");

  // ---------- The GM ----------
  await gm.ask({ do: "m.panels.open_all(false)" });
  await gm.ask({ do: "m.panels.open_window('dm.chat')" });
  await wait(300);
  check(await gm.see("m.roll_log.gm_chat.is_visible_in_tree()"), "the GM has the window too");
  const mode = await gm.see("m.dm.edit_mode");
  await click(gm, "gm_chat.line");
  await gm.ask({ type: "n t r Goblin 1 waits" });
  m = await newOne(() => gm.ask({ key: "Enter" }), "the GM says something");
  check(m.speaker.alias === "GM" && lines("p1").find((e) => e.id === m.id)?.text === "n t r Goblin 1 waits" && (await gm.see("m.dm.edit_mode")) === mode, "as themselves, word for word, and no hotkey fires");
  await ChatMessage.create({ author: "gm", style: 2, speaker: { alias: "Goblin 1", token: game.scenes.get("sync").tokens.find((t) => t.name === "Goblin 1")?.id }, content: "Grr" });
  await wait(200);
  check(/Unknown creature/.test(lines("p1").at(-1).name) && lines("gm").at(-1).name === "Goblin 1", "a creature with a hidden name speaks as " + lines("p1").at(-1).name);
  await ChatMessage.create({ author: "p2", style: 0, whisper: ["p1"], speaker: { alias: "Vark" }, content: "from the browser" });
  await wait(200);
  check(lines("p1").at(-1).text === "from the browser" && lines("gm").at(-1).text !== "from the browser", "what is written in Foundry itself comes too");

  // ---------- Roll tables ----------
  await gm.press("Roll tables");
  await until(() => gm.see("m.roll_log.gm_chat.table_list.item_count == 4"), "the GM gets every table, compendiums too");
  await gm.ask({ type: "secret" });
  check(await gm.see("m.roll_log.gm_chat.table_list.item_count == 1"), "the search finds one");
  m = await newOne(() => gm.press("Roll on this table"), "a draw");
  let e = lines("p1").find((x) => x.id === m.id);
  check(m.author.id === "gm" && e?.what === "Secret names" && e.text === "Verhu" && e.rolls.length === 1, "everyone sees the table, the die and the result: " + JSON.stringify(e));
  await gm.shot("chat-gm");
  await gm.see("m.roll_log.gm_chat.table_search.set_text('empty')");
  await gm.see("m.roll_log.gm_chat._fill_tables()");
  await gm.press("Roll on this table");
  await until(() => gm.see("m.roll_log.gm_chat.error.visible"), "an empty table says so");
  await mike.ask({ key: "T" });
  await mike.press("Roll tables");
  await until(() => mike.see("m.roll_log.tables.size() == 2"), "a player only gets those Foundry lets them see");
  await mike.see("m.roll_log.chat.show_pick.select(2)");
  await mike.see("m.roll_log.chat.table_list.select(0)");
  await mike.ask({ do: "m.roll_log.chat._draw_table()" });
  await until(() => /table-results/.test(last().content) && last().blind, "a secret draw");
  await wait(200);
  check(!lines("p1").some((x) => x.id === last().id) && lines("gm").some((x) => x.id === last().id), "only the GM sees the result");
  n = messages.length;
  bot.message({ to: "bot", from: "p1", type: "table-roll", id: "RollTable.secret", show: "all" });
  await wait(300);
  check(messages.length === n, "a table that isn't theirs stays shut");

  // ---------- Coming back ----------
  ann.quit();
  delete games.p2;
  bot.user("p2", false);
  got.p2.length = 0;
  const again = await enter("p2");
  await until(() => again.see("m.joined and m.load_state == ''"), "Ann comes back", 30);
  check(lines("p2").some((x) => x.text === "psst") && !lines("p2").some((x) => x.text === "help"), "she reads what was said before, and no whisper that wasn't hers");
  again.quit(); gm.quit(); mike.quit();
  console.log(problems() ? `CHAT: ${problems()} problem(s)` : "CHAT: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
