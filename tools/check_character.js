// Checks the Character window (client/sheet.gd): its tabs, what an item is, who the character is and the notes
// (kept in Foundry, never written to somebody else, never over what is being typed), and the way to the Look tab
// and back with changes that aren't saved yet. The whole rules bot and the real game around a stand-in for Foundry.
//   node tools/check_character.js        (SHOTS=<folder> under xvfb-run: with pictures; LOG=1: what they say)
const { wait, check, until, Actor, Doc, relay, newWorld, files, server, startBot, startGame, problems } = require("./stand_in");
if (!process.env.LOG) console.warn = console.error = () => {};

const long = "The deserter kept nothing but the blade. ".repeat(12).trim();
(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, errors = [];
  let shown = 0, stories = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    const { d } = relay[shown];
    if (d.to !== "all" && d.to !== id) continue;
    if (d.type === "error") errors.push(d.message);
    if (d.type === "story") stories++;
    games[id]?.message(d);
  } }, 10);
  newWorld("morkborg");
  Doc.prototype.getFlag = function (s, k) { return k.split(".").reduce((o, p) => o?.[p], this.flags?.[s]); };
  // A small HTML reader in place of the browser's: whole paragraphs, headings and bold words.
  globalThis.DOMParser = class { parseFromString(html) {
    const node = (tagName) => ({ nodeType: 1, tagName, childNodes: [], textContent: html.replace(/<[^>]*>/g, ""), getAttribute: () => null, classList: { contains: () => false } });
    const body = node("BODY"), open = [body];
    for (const [, end, tag, , text] of html.matchAll(/<(\/?)([a-z0-9]+)([^>]*)>|([^<]+)/gi)) {
      if (text !== undefined) open.at(-1).childNodes.push({ nodeType: 3, textContent: text });
      else if (end) open.pop();
      else { const n = node(tag.toUpperCase()); open.at(-1).childNodes.push(n); if (tag !== "br") open.push(n); }
    }
    return { body, querySelector: () => null };
  } };
  const person = async (name, items, system = {}) => Actor.create({ name, type: "character", ownership: { default: 0, p1: 3 }, items,
    system: { hp: { value: 5, max: 7 }, omens: { value: 2, max: 2 }, silver: 60, powerUses: { value: 1, max: 3 }, abilities: { strength: { value: 2 }, agility: { value: 0 }, presence: { value: -1 }, toughness: { value: 1 } }, ...system } });
  const things = [
    { type: "class", name: "Fanged Deserter", system: { description: "<p>You have thirty or so friends who never let you down: your teeth.</p>" } },
    { type: "weapon", name: "Flail", system: { equipped: true, weaponType: "melee", damageDie: "d8", handed: 1, description: "" } },
    { type: "weapon", name: "Bow", system: { weaponType: "ranged", damageDie: "d6", handed: 2, description: "" } },
    { type: "armor", name: "Medium armor", system: { equipped: true, tier: { value: 2, max: 2 }, description: "" } },
    { type: "scroll", name: "Grace of a Dead Saint", system: { scrollType: "sacred", description: "<h2>Grace</h2><p>Heals <strong>d4</strong> creatures of your choice for d10 HP each.</p>" } },
    { type: "feat", name: "Crumpled monster mask", system: { rollLabel: "Wear mask", description: "<p>All who see it test Presence.</p>" } },
    ...["Rope", "Torch", "Dried food", "Bear trap", "Lard", "Medicine box", "Caltrops", "Chalk", "Mirror"].map((name) => ({ type: "misc", name, system: { quantity: 3, description: `<p>${name}, three of them.</p>` } }))];
  const gret = await person("Gret", things, { description: "<p>Fled the war.</p><p>Bites.</p>" });
  const vark = await person("Vark", [], { description: '<h2>Vark</h2><p>A <strong>loud</strong> man.</p>' });
  await game.users.get("p1").update({ character: gret.id });
  const bot = startBot("await page.exposeFunction('__f3dJournal', () => {}); await page.evaluate(Journal.install);", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  await wait(1500);
  game.users.get("p1").active = true;
  const mike = games.p1 = await startGame("p1", bot);
  mike.bot = bot;
  await mike.ask({ size: [1600, 900] });
  await mike.ask({ join: 1 });
  await until(() => mike.see("m.joined and m.load_state == ''"), "the player is in", 40);
  const words = () => mike.see(`m.sheet.panel.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)`);
  const texts = () => mike.see(`"\\n".join(m.sheet.panel.find_children("*", "RichTextLabel", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.get_parsed_text()))`);
  const field = (k) => `m.sheet.story.fields["${k}"]["edit"]`;
  const click = async (code) => { const [x, y, w, h] = await mike.see(code); await mike.ask({ mouse: { at: [[x + Math.min(w / 2, 60), y + h / 2]] } }); };
  const has = async (...l) => { const w = await words(); return l.every((t) => w.includes(t)); };

  // ---------- The tabs ----------
  await mike.ask({ key: "C" });
  await until(() => has("HP  5 / 7", "Omens  2 / 2", "Silver  60", "Gret", "Fanged Deserter"), "C opens the window on Character: " + (await words()).join(" | "));
  check((await mike.see("m.sheet.tabs.buttons.values().map(func(b): return b.text)")).join() === "Character,Items,Abilities,Story,Look", "its tabs");
  await until(() => mike.see("m.sheet.figure.body != null and m.sheet.figure.body.model != null"), "with the figure");
  await wait(500);
  await mike.shot("character");
  const before = await mike.see("m.sheet.figure._yaw");
  const [fx, fy, fw, fh] = await mike.see("m.sheet.figure.get_global_rect()");
  await mike.ask({ mouse: { at: [[fx + fw / 2, fy + fh / 2], [fx + fw / 2 + 80, fy + fh / 2]] } });
  check((await mike.see("m.sheet.figure._yaw")) !== before, "dragging turns it");
  const pose = () => mike.see("(func(f): return [f._yaw, f._pitch, f._offset.x, f._offset.y, f._offset.z, f._far]).call(m.sheet.figure)");
  const middle = [fx + fw / 2, fy + fh / 2];
  let was = await pose();
  await mike.ask({ do: `(func(): for i in 6: var e := InputEventMouseButton.new(); e.button_index = MOUSE_BUTTON_WHEEL_UP; e.pressed = true; m.sheet.figure._gui_input(e)).call()` });
  let now = await pose();
  check(now[5] < was[5] * 0.6 && now.slice(0, 5).every((n, i) => n === was[i]), `the wheel only comes closer: ${was} and ${now}`);
  was = now;
  await mike.ask({ do: "m.sheet.figure._gui_input((func(): var e := InputEventMouseButton.new(); e.button_index = MOUSE_BUTTON_RIGHT; e.pressed = true; return e).call())" });
  await mike.ask({ do: "m.sheet.figure._gui_input((func(): var e := InputEventMouseMotion.new(); e.relative = Vector2(30, 40); return e).call())" });
  await mike.ask({ do: "m.sheet.figure._gui_input((func(): var e := InputEventMouseButton.new(); e.button_index = MOUSE_BUTTON_RIGHT; return e).call())" });
  now = await pose();
  check(now[3] > was[3] && (now[2] !== was[2] || now[4] !== was[4]) && now[0] === was[0] && now[5] === was[5], `the right button moves it: ${now}`);
  await mike.ask({ mouse: { at: [middle, [middle[0], middle[1] + 60]] } });
  check((await pose())[1] !== was[1], "up and down tilts it");
  await mike.shot("figure close");
  await mike.press("Items");
  await until(() => has("Flail", "d8, right hand", "Bow", "Fists", "tier 2/2, worn"), "Items lists what they carry: " + (await words()).join(" | "));
  const row = (name) => `(func(): var r = m.sheet.lists["items"]._list.get_children().filter(func(c): return c.has_meta("item") and c.get_meta("item")["name"] == "${name}")[0]; return r.get_global_rect()).call()`;
  await click(row("Grace of a Dead Saint"));
  await until(async () => /Heals d4 creatures/.test(await texts()), "a click on an item shows what it is");
  await mike.shot("items");
  check(await mike.see(`m.sheet.lists["items"]._buttons.get_children().filter(func(b): return b is Button).map(func(b): return b.text) == ["Read", "Place", "Throw", "Edit..."]`), "with its buttons");
  await mike.press("Armor");
  check(!(await has("Flail")) && (await has("Medium armor")), "the filter leaves the armor");
  await mike.press("All");
  await mike.ask({ do: 'm.sheet.lists["items"].search.text = "rop"' });
  await mike.ask({ do: 'm.sheet.lists["items"].search.text_changed.emit("rop")' });
  check((await has("Rope")) && !(await has("Flail")), "searching finds the rope");
  await mike.ask({ do: 'm.sheet.lists["items"].search.text = ""' });
  await mike.ask({ do: 'm.sheet.lists["items"].search.text_changed.emit("")' });
  await gret.items.find((i) => i.name === "Grace of a Dead Saint").update({ "system.description": "<p>It is torn.</p>" });
  await bot.run(`sendSheets("p1")`);
  await until(async () => /It is torn/.test(await texts()), "changed in Foundry, it changes here while it is open");
  await mike.press("Abilities");
  await until(() => has("Strength  +2", "Presence  -1", "Powers  1 / 3", "Crumpled monster mask", "Grace of a Dead Saint"), "Abilities: " + (await words()).join(" | "));
  await mike.shot("abilities");
  const labels = await mike.see("m.sheet.actions.map(func(a): return a['label'])");
  check(["HP -1", "Flail", "Test STR", "Use Rope", "Wield power", "Tier - Medium armor"].every((l) => labels.includes(l)) && new Set(labels).size === labels.length, "all their buttons can go on hotkeys, each once: " + labels.join());

  // ---------- The story ----------
  await mike.press("Story");
  await until(() => mike.see(`${field("who")}.text == "Fled the war.\\n\\nBites." and ${field("who")}.editable`), "Story has what Foundry says about them");
  await click(`${field("notes")}.get_global_rect()`);
  await mike.ask({ type: "vm c" });
  check(await mike.see(`${field("notes")}.text == "vm c" and m.sheet.is_open() and not m.look_editor.is_open()`), "letters typed there are no hotkeys");
  await until(() => gret.flags.foundry3d?.notes === "vm c", "the notes are saved by themselves", 4);
  await mike.ask({ type: "x" });
  await bot.run(`foundry(Story.write, { actorId: "${gret.id}", field: "notes", text: "from Foundry" })`);
  await bot.run(`sendSheets("p1")`);
  await wait(300);
  check((await mike.see(`${field("notes")}.text`)) === "vm cx", "what comes from Foundry leaves what is being typed alone");
  await until(() => mike.see(`m.sheet.story.fields["notes"]["row"].is_visible_in_tree()`), "as both changed it, the player decides");
  await mike.press("Keep mine");
  await until(() => gret.flags.foundry3d.notes === "vm cx", "and that is saved", 4);
  await mike.ask({ do: `${field("who")}.text = ${JSON.stringify("<b>Teeth</b> & all\n\n" + long)}` });
  await mike.ask({ do: "m.sheet.story.flush()" });
  await until(() => gret.system.description === `<p>&lt;b&gt;Teeth&lt;/b&gt; &amp; all</p><p>${long}</p>`, "who they are is kept in the system's own field: " + gret.system.description.slice(0, 60));
  await mike.shot("story");
  await mike.ask({ key: "Escape" });
  check(await mike.see(`m.sheet.is_open() and not ${field("notes")}.has_focus()`), "Esc leaves the field first");
  await mike.ask({ key: "Escape" });
  check(!(await mike.see("m.sheet.is_open()")), "then it closes the window");
  await mike.ask({ key: "C" });
  await until(() => mike.see(`m.sheet.tab == "story" and ${field("who")}.text.begins_with("<b>Teeth</b> & all")`), "opened again: the same tab, the same words");

  // Spaces and empty lines stay, and saving never moves the caret.
  const setWho = (html) => bot.run(`foundry(({ id, html }) => game.actors.get(id).update({ "system.description": html }).then(() => 1), { id: "${gret.id}", html: ${JSON.stringify(html)} })`);
  await mike.ask({ do: `${field("who")}.text = "Two  spaces.\n\n\n  - a list\n"` });
  await click(`${field("who")}.get_global_rect()`);
  await mike.ask({ do: `${field("who")}.set_caret_line(3); ${field("who")}.set_caret_column(5)` });
  await mike.ask({ do: "m.sheet.story.flush()" });
  await until(() => /list/.test(gret.system.description), "saved while the field is open");
  await bot.run(`sendSheets("p1")`); await wait(400);
  check((await mike.see(`[${field("who")}.text, ${field("who")}.get_caret_line(), ${field("who")}.get_caret_column()]`)).join("|") === "Two  spaces.\n\n\n  - a list\n|3|5", "the text and the caret stay: " + JSON.stringify(await mike.see(`${field("who")}.text`)));
  check((await bot.run(`foundry(Story.read, { actorId: "${gret.id}", gm: true })`)).who.trim() === "Two  spaces.\n\n\n  - a list", "Foundry gives it back as it was typed");
  await setWho("<p>The GM's words.</p>"); await bot.run(`sendSheets("p1")`);
  await until(() => mike.see(`${field("who")}.text == "The GM's words."`), "a change in Foundry shows, as nothing is unsaved here");
  // Both change it.
  await mike.ask({ do: `${field("who")}.text = "Mine."` });
  await setWho("<p>The GM's newer words.</p>");
  await mike.ask({ do: "m.sheet.story.flush()" });
  await until(() => mike.see(`m.sheet.story.fields["who"]["row"].is_visible_in_tree()`), "both changed it: the player is asked");
  check(/newer/.test(gret.system.description) && await mike.see(`${field("who")}.text == "Mine."`), "neither text is lost meanwhile");
  await mike.shot("story_both");
  await mike.press("Keep mine");
  await until(() => gret.system.description === "<p>Mine.</p>", "Keep mine writes it");
  await setWho('<p>Seen</p><section class="secret"><p>The GM only</p></section>');
  await mike.ask({ do: `m._send({"type": "story-set", "of": "a:${gret.id}", "field": "who", "n": 5000, "text": "Gone", "flat": true})` });
  await wait(300);
  check(/The GM only/.test(gret.system.description), "a player can't write over the GM's secret part");
  await setWho("<p>Mine.</p>"); await bot.run(`sendSheets("p1")`);
  await until(() => mike.see(`${field("who")}.is_visible_in_tree() and ${field("who")}.text == "Mine."`), "plain again");
  const snap = await bot.run(`foundry(F.actorSnapshot, { actorId: "${gret.id}" })`);
  snap.items.forEach((i) => { i._id = i.id; });
  gret.updateEmbeddedDocuments = async () => {}; // (the items stay as they are)
  await setWho("<p>Written this turn.</p>");
  await bot.run(`foundry(F.actorRestore, { actorId: "${gret.id}", snap: ${JSON.stringify(snap)}, story: true })`);
  check(/this turn/.test(gret.system.description), "Reset turn leaves the story alone");

  // Into another character with something not saved yet.
  await click(`${field("notes")}.get_global_rect()`);
  await mike.ask({ type: "z" });
  await mike.ask({ do: `m._send({"type": "char-play", "actorId": "${vark.id}", "tokenId": ""})` });
  await until(() => mike.see("m.possessing and m.token_label.text == 'Vark'"), "now they play Vark");
  await until(() => /z/.test(gret.flags.foundry3d.notes) && !vark.flags.foundry3d?.notes, "Gret's notes went to Gret");
  if (!(await mike.see("m.sheet.is_open()"))) await mike.ask({ key: "C" });
  await until(async () => /A loud man/.test(await texts()), "a story with formatting is shown as it is");
  check(!(await mike.see(`${field("who")}.is_visible_in_tree()`)) && /<strong>/.test(vark.system.description), "and not written over");
  await mike.shot("story_rich");
  await mike.press("Edit as plain text");
  check((await mike.see(`${field("who")}.text`)) === "Vark\n\nA loud man.", "as plain text it has the same words");
  await click(`${field("notes")}.get_global_rect()`);
  await wait(1500);
  check(/<strong>/.test(vark.system.description), "only a change there takes the formatting away");
  await mike.ask({ do: `m._send({"type": "story-set", "of": "a:${game.actors.find((a) => a.name === "Gret").id}x", "field": "who", "n": 99, "text": "lost"})` });
  const other = await Actor.create({ name: "Ann's", type: "character", ownership: { default: 0, p2: 3 }, system: { description: "<p>Hers.</p>" } });
  await mike.ask({ do: `m._send({"type": "story-set", "of": "a:${other.id}", "field": "who", "n": 100, "text": "Mine"})` });
  await wait(500);
  check(other.system.description === "<p>Hers.</p>", "nobody writes about somebody else's character");
  await mike.ask({ do: `m._send({"type": "char-play", "actorId": "${gret.id}", "tokenId": ""})` });
  await until(() => mike.see("not m.possessing"), "back to Gret");

  // ---------- Look ----------
  if (await mike.see("m.sheet.is_open()")) await mike.ask({ key: "C" });
  await mike.ask({ key: "V" });
  await until(() => mike.see("m.look_editor.is_open() and m.look_editor.own and m.preview != null"), "V goes straight to Look");
  check((await mike.see("m.look_editor.character_tabs.buttons.values().map(func(b): return b.text)")).join() === "Character,Items,Abilities,Story,Look", "which has the same tabs");
  await wait(700);
  await mike.shot("look");
  const [lx, , lw] = await mike.see("m.look_editor.panel.get_global_rect()"), [sx, , sw] = await mike.see("m.sheet.panel.get_global_rect()");
  check(Math.abs(lx + lw - sx - sw) < 3, `at the right side of the window: ${lx + lw} and ${sx + sw}`);
  await mike.ask({ do: "m.look_editor._randomize()" });
  const look = await mike.see("JSON.stringify(m.look_editor.look)");
  for (const [name, act] of [["a tab", { press: "Items" }], ["V", { key: "V" }], ["Cancel", { press: "Cancel" }]]) {
    await mike.ask(act);
    await until(() => mike.see("m.look_editor._ask.visible"), `${name} asks whether to save`);
    if (name === "a tab") await mike.shot("look asks");
    await mike.press("Keep editing");
    check((await mike.see("m.look_editor.is_open() and not m.look_editor._ask.visible")) && (await mike.see("JSON.stringify(m.look_editor.look)")) === look, "Keep editing: the changes are still there");
  }
  // Into Vark and back: each keeps what is theirs.
  await mike.ask({ do: `m._send({"type": "char-play", "actorId": "${vark.id}", "tokenId": ""})` });
  await until(() => mike.see("m.possessing and m.sheet.tabs.buttons.has('look') and m.sheet.tabs.buttons['look'].text == 'Look'"), "Gret's look doesn't wait at Vark");
  await mike.ask({ key: "V" });
  await until(() => mike.see("m.look_editor.is_open()"), "Vark's look");
  check((await mike.see("JSON.stringify(m.look_editor.look)")) !== look, "is Vark's own");
  await mike.ask({ key: "V" });
  await mike.ask({ do: `m._send({"type": "char-play", "actorId": "${gret.id}", "tokenId": ""})` });
  await until(() => mike.see("not m.possessing and m.sheet.tabs.buttons.has('look') and m.sheet.tabs.buttons['look'].text == 'Look *'"), "back at Gret it still waits");
  await mike.ask({ key: "V" });
  await until(() => mike.see("m.look_editor.is_open()"), "Look again");
  check((await mike.see("JSON.stringify(m.look_editor.look)")) === look, "as it was");
  await mike.press("Items");
  await until(() => mike.see("m.look_editor._ask.visible"), "Items asks");
  await mike.press("Don't save");
  await until(() => mike.see("m.sheet.is_open() and m.sheet.tab == 'items' and not m.look_editor.is_open() and m.hud.visible"), "Don't save goes to the tab");
  check((await mike.see("m.sheet.tabs.buttons['look'].text")) === "Look", "and nothing waits");
  await mike.press("Look");
  await until(() => mike.see("m.look_editor.is_open()"), "Look once more");
  check((await mike.see("JSON.stringify(m.look_editor.look)")) !== look, "they are gone");
  await mike.ask({ do: "m.look_editor._randomize()" });
  await mike.ask({ key: "V" });
  await until(() => mike.see("m.look_editor._ask.visible"), "V asks");
  await mike.press("Save");
  await until(() => gret.flags.foundry3d?.look, "Save keeps it in Foundry");
  await until(() => mike.see("not m.look_editor.is_open()"), "and closes it");
  await mike.ask({ key: "C" });
  await until(() => mike.see("m.sheet.is_open()"), "C");
  check((await mike.see("m.sheet.tabs.buttons['look'].text")) === "Look", "nothing waits any more");
  await until(() => mike.see("m.sheet.figure._key == 'm%d|%s' % [hash(m.my_look), 'Gret']"), "the figure wears it");
  await wait(1200);
  const n = stories;
  await wait(2500);
  check(stories === n, "nothing is asked for again and again");
  await mike.ask({ size: [1152, 648] });
  await mike.press("Items");
  await mike.shot("small");
  const [, , w, h] = await mike.see("m.sheet.panel.get_global_rect()");
  check(w <= 1152 && h <= 648, "it fits on a small screen: " + w + " x " + h);
  check(!errors.length, "no errors: " + errors.join(" | "));
  Object.values(games).forEach((g) => g.quit());
  console.log(problems() ? `CHARACTER: ${problems()} problem(s)` : "CHARACTER: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
