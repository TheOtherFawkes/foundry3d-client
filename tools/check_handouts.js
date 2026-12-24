// Checks the handouts: making, showing to all or some, reading, opening again, taking back, who may
// read what, and Foundry's HTML. The whole rules bot and real games around a small stand-in for
// Foundry; no real Foundry is ever touched. The HTML is also read in the bot's own browser, if it is here.
//   node tools/check_handouts.js        (SHOTS=<folder>: in a window, with pictures; LOG=1: what they say)
const { tmp, wait, check, until, newId, List, Hooks, Doc, relay, newWorld, files, server, startBot, startGame, problems, Actor } = require("./stand_in");
const Journal = require("../rules-bot/journal.js");
const zlib = require("zlib"), fs = require("fs"), path = require("path");

if (!process.env.LOG) console.warn = console.error = () => {};

// A small HTML reader in place of the browser's.
const ENTITIES = { lt: "<", gt: ">", amp: "&", quot: '"', nbsp: " " };
function dom(html) {
  const node = (tagName, attr = {}) => ({ nodeType: 1, tagName, childNodes: [], getAttribute: (k) => attr[k] ?? null, classList: { contains: (c) => (attr.class || "").split(" ").includes(c) } });
  const body = node("BODY"), open = [body];
  for (const [, end, tag, attrs, text] of html.matchAll(/<(\/?)([a-z0-9]+)([^>]*)>|([^<]+)/gi)) {
    if (text !== undefined) open.at(-1).childNodes.push({ nodeType: 3, textContent: text.replace(/&(\w+);/g, (_, e) => ENTITIES[e]) });
    else if (end) { while (open.length > 1 && open.pop().tagName !== tag.toUpperCase()); }
    else {
      const n = node(tag.toUpperCase(), Object.fromEntries([...attrs.matchAll(/(\w+)="([^"]*)"/g)].map((m) => [m[1], m[2]])));
      open.at(-1).childNodes.push(n);
      if (!/^(br|img|hr)$/i.test(tag)) open.push(n);
    }
  }
  return { body };
}
const RICH = `<h2>The Inn</h2><p>A <strong>loud</strong> [place] with <em>ale</em>.<br>And &lt;rats&gt;.</p>
<ul><li>Beds<ul><li>dirty</li></ul></li><li><p>Soup</p></li></ul><ol><li>one</li><li>two</li></ol>
<section class="secret" id="s"><p>The cook is a goblin.</p></section>
<table><tbody><tr><th>Item</th><th>Price</th></tr><tr><td>Ale</td><td>2</td></tr></tbody></table>
<blockquote><p>Hush.</p></blockquote><p>See:<img src="maps/inn.png"> there</p>`;
const WANT = [{ h: "The Inn", n: 2 }, { t: "A [b]loud[/b] [lb]place[rb] with [i]ale[/i].\nAnd <rats>." }, { t: "• Beds\n    • dirty\n• Soup" }, { t: "1. one\n2. two" },
  { t: "[table=2]" + ["[b]Item[/b]", "[b]Price[/b]", "Ale", "2"].map((c) => `[cell border=#80808080 padding=6,2,6,2]${c}[/cell]`).join("") + "[/table]" },
  { t: "[indent]Hush.[/indent]" }, { t: "See:" }, { img: "maps/inn.png", cap: "" }, { t: "there" }];

function png(w, h) { // one colour
  const crc = (b) => { let c = ~0; for (const x of b) { c ^= x; for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (c & 1 ? 0xedb88320 : 0); } return ~c >>> 0; };
  const part = (t, d) => { const b = Buffer.concat([Buffer.from(t), d]), o = Buffer.alloc(8); o.writeUInt32BE(d.length); o.writeUInt32BE(crc(b), 4); return Buffer.concat([o.subarray(0, 4), b, o.subarray(4)]); };
  const head = Buffer.alloc(13); head.writeUInt32BE(w); head.writeUInt32BE(h, 4); head[8] = 8; head[9] = 2;
  return Buffer.concat([Buffer.from("\x89PNG\r\n\x1a\n", "latin1"), part("IHDR", head), part("IDAT", zlib.deflateSync(Buffer.alloc((w * 3 + 1) * h, Buffer.concat([Buffer.from([0]), Buffer.alloc(w * 3, 90)])))), part("IEND", Buffer.alloc(0))]);
}

(async () => {
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const games = {}, got = { gm: [], p1: [], p2: [] };
  let shown = 0;
  setInterval(() => { for (; shown < relay.length; shown++) for (const id of relay[shown].to) {
    if (relay[shown].d.to !== "all" && relay[shown].d.to !== id) continue;
    got[id]?.push(relay[shown].d);
    games[id]?.message(relay[shown].d);
  } }, 10);

  // ---------- Foundry's journal ----------
  newWorld("morkborg");
  globalThis.DOMParser = class { parseFromString(t) { return dom(t); } };
  const may = (d, u) => (u.role >= 4 ? 3 : d.ownership[u.id] ?? ((d.ownership.default ?? -1) === -1 && d.parent ? may(d.parent, u) : d.ownership.default ?? 0));
  class Page extends Doc {
    documentName = "JournalEntryPage";
    testUserPermission(u, l) { return may(this, u) >= { OBSERVER: 2 }[l]; }
    async delete() { this.parent.pages.drop(this); Hooks.call("deleteJournalEntryPage", this); }
  }
  class Entry extends Doc {
    documentName = "JournalEntry";
    constructor({ pages = [], ...d }) { super({ id: newId("journal"), ownership: { default: 0 }, folder: null, ...d }); this.pages = new List(); for (const p of pages) this.add(p); }
    add(d) { const p = new Page({ id: newId("page"), ownership: { default: -1 }, image: {}, title: { show: true, level: 1 }, ...d }); Object.defineProperty(p, "parent", { value: this }); this.pages.push(p); return p; }
    async createEmbeddedDocuments(_t, l) { const made = l.map((d) => this.add(d)); Hooks.call("createJournalEntryPage", made[0]); return made; }
    testUserPermission(u, l) { return may(this, u) >= { OBSERVER: 2 }[l]; }
    async delete() { game.journal.drop(this); Hooks.call("deleteJournalEntry", this); }
    static async create(d) { const e = new Entry(d); game.journal.push(e); Hooks.call("createJournalEntry", e); return e; }
  }
  globalThis.JournalEntry = Entry;
  await Entry.create({ name: "logic", flags: { foundry3d: { logicFor: "hall" } } });
  const inn = await Entry.create({ name: "The Drowned Inn", pages: [
    { name: "What they see", type: "text", sort: 1, text: { content: RICH, format: 1 } },
    { name: "Who did it", type: "text", sort: 2, text: { content: "<p>The cook.</p>", format: 1 } },
    { name: "Map", type: "image", sort: 3, src: "maps/inn.png", image: { caption: "Ground floor [old]" } }] });
  for (const [name, user] of [["Gret", "p1"], ["Vark", "p2"]]) {
    const a = await Actor.create({ name, type: "character", ownership: { default: 0, [user]: 3 }, system: { hp: { value: 5, max: 5 } } });
    await game.users.get(user).update({ character: a.id });
  }
  files.set("maps/inn.png", png(900, 600));
  files.set("maps/letter.png", png(300, 500));

  // ---------- Foundry's HTML ----------
  Journal.install();
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const mine = globalThis.f3dBlocks(RICH, false);
  check(same(mine, WANT), "headings, lists, tables, pictures and secrets of Foundry's text" + (same(mine, WANT) ? "" : ": " + JSON.stringify(mine)));
  check(JSON.stringify(globalThis.f3dBlocks(RICH, true)).includes("goblin"), "the GM reads the secrets too");
  const browser = await require("../rules-bot/node_modules/playwright").chromium.launch().catch(() => null);
  if (browser) {
    const page = await browser.newPage();
    await page.evaluate("globalThis.Hooks = { on() {} }; (" + Journal.install + ")()");
    const real = await page.evaluate((t) => globalThis.f3dBlocks(t, false), RICH);
    check(same(real, WANT), "the same in a real browser" + (same(real, WANT) ? "" : ": " + JSON.stringify(real)));
    await browser.close();
  } else console.log("(no browser here: the HTML was only read with the small reader)");

  const bot = startBot("await page.exposeFunction('__f3dJournal', () => tellHandouts()); await page.evaluate(Journal.install);", { exposeFunction: async (n, f) => { globalThis[n] = f; } });
  foundry.applications = { apps: { FilePicker: { implementation: { browse: async () => { throw new Error("no folder"); }, createDirectory: async () => {},
    upload: async (_s, folder, file) => { files.set(`${folder}/${file.name}`, Buffer.from(await file.arrayBuffer())); return { path: folder + "/" + file.name }; } } } } };
  await wait(1500);
  const enter = async (id) => { game.users.get(id).active = true; (games[id] = await startGame(id, bot)).bot = bot; await games[id].ask({ size: [1280, 720] }); await games[id].ask({ join: 1 }); return games[id]; };
  const gm = await enter("gm");
  await until(() => gm.see("m.joined"), "the GM is in");
  const mike = await enter("p1"), ann = await enter("p2");
  for (const g of [mike, ann]) await until(() => g.see("m.joined and m.load_state == ''"), "a player is in", 30);
  const words = (g) => g.see("m.handouts._page.get_children().filter(func(c): return c is RichTextLabel).map(func(c): return c.get_parsed_text())").then((l) => (l || []).join("\n"));
  const pick = async (id) => { await gm.ask({ do: `m.dm.handout_ui.set('_picked', '${id}')` }); await gm.ask({ do: 'm.dm.handout_ui._fill()' }); };
  const ui = "m.dm.handout_ui.";

  // ---------- Nothing yet ----------
  await mike.ask({ key: "N" });
  await until(() => mike.see("m.handouts.is_open()"), "N opens the handouts");
  check(/Nothing has been shown/.test(await words(mike)) && (await mike.see("m.handouts.entries.size()")) === 0, "nothing in it before the GM shows something");
  await mike.ask({ key: "Escape" });
  check(!(await mike.see("m.handouts.is_open()")), "Esc closes it");

  // ---------- One page of an adventure ----------
  await gm.ask({ do: "m.panels.open_window('dm.handouts')" });
  await until(() => gm.see("m.handouts.entries.size() == 1"), "the GM has Foundry's journal, without the entries for triggers");
  await pick(`${inn.id}.${inn.pages[0].id}`);
  check((await gm.see(ui + "readers.text")) === "Open to: nobody yet" && (await gm.see(ui + "edit_button.disabled")), "nobody can read it yet, and it is too rich to edit here");
  await gm.see(ui + "whom.select(1)");
  await gm.ask({ do: ui + "_update()" });
  await gm.ask({ press: "Mike (Gret)" });
  await gm.press("Show");
  await until(() => mike.see("m.handouts.is_open() and m.handouts.open_id != ''"), "a page shown to Mike opens on his screen");
  let t = await words(mike);
  check(/The Inn/.test(t) && /loud \[place\]/.test(t) && !/goblin|cook/.test(t), "with its words, and without the GM's secrets");
  await until(() => mike.see("m.handouts._page.get_children().any(func(c): return c is TextureRect and c.texture != null and c.custom_minimum_size.y > 100)"), "and its picture");
  await mike.shot("handout-player");
  check(!(await ann.see("m.handouts.is_open()")) && !got.p2.some((d) => /^handout/.test(d.type)), "Ann sees and hears nothing of it");
  await until(() => gm.see(ui + "readers.text == 'Open to: Mike'"), "the GM reads who can open it");
  await until(() => mike.see("m.handouts.entries.size() == 1 and m.handouts.entries[0].pages.size() == 1"), "Mike's list has the entry, with that page only");
  bot.message({ to: "bot", from: "p2", type: "handout-get", id: inn.id });
  bot.message({ to: "bot", from: "p1", type: "handout-get", id: `${inn.id}.${inn.pages[1].id}` });
  bot.message({ to: "bot", from: "p2", type: "handout-show", id: inn.id, who: "all" });
  await wait(400);
  check(!JSON.stringify([got.p1, got.p2]).includes("The cook.") && inn.ownership.default === 0, "asking for what isn't theirs gives players nothing, nor can they show things");
  await mike.see("m.handouts._big_picture.set_texture(m.handouts._page.get_children().filter(func(c): return c is TextureRect)[0].texture)");
  await mike.ask({ do: "m.handouts._big.show()" });
  await mike.ask({ key: "Escape" });
  check(await mike.see("m.handouts.is_open() and not m.handouts._big.visible"), "Esc leaves the large picture first");
  await mike.ask({ key: "Escape" });
  await mike.ask({ key: "N" });
  check(await mike.see("m.handouts.is_open()") && /The Inn/.test(await words(mike)), "it opens again with N");
  await mike.ask({ key: "Escape" });

  // ---------- A new one, for everyone ----------
  await gm.press("New...");
  await gm.see(ui + "name_edit.set_text('A letter')");
  await gm.see(ui + "text_edit.set_text('Dear \"friend\" <x> & [b]co[/b],\\n\\ncome\\nat once. ' + 'word '.repeat(6000))");
  const own = path.join(tmp, "my letter.png");
  fs.writeFileSync(own, files.get("maps/letter.png"));
  await gm.ask({ do: `m.pictures.upload(func(p): ${ui}_use_picture(p), '${own}', 'handout')` });
  await until(() => gm.see(ui + "_picture == 'foundry3d-handouts/my letter.png'"), "a picture from the GM's computer lands in Foundry");
  check(files.get("foundry3d-handouts/my letter.png")?.equals(files.get("maps/letter.png")), "just as it was");
  await until(() => gm.see(ui + "picture_view.texture != null"), "the new handout shows its picture");
  await gm.shot("handout-new");
  await gm.ask({ do: ui + "dialog.get_ok_button().pressed.emit()" });
  await until(() => gm.see(`not ${ui}dialog.visible and ${ui}readers.text == 'Open to: nobody yet'`), "it is saved, picked, and still hidden");
  const letter = game.journal.at(-1);
  check(letter.pages.length === 2 && letter.pages[1].text.content.startsWith('<p>Dear "friend" &lt;x&gt; &amp; [b]co[/b],</p><p>come<br>at once.'), "as an ordinary journal entry of Foundry, all of a long text");
  await gm.see(ui + "whom.select(0)");
  await gm.press("Show");
  for (const g of [mike, ann]) await until(() => g.see("m.handouts.is_open() and m.handouts._title.text == 'A letter' and m.handouts.open_id != ''"), "it opens for everyone");
  t = await words(ann);
  check(t.startsWith('Dear "friend" <x> & [b]co[/b],\n\ncome\nat once.') && t.split("word").length === 6001, "word for word");
  await ann.shot("handout-letter");
  await until(() => gm.see(ui + "readers.text == 'Open to: Everyone'"), "Open to: Everyone");
  await gm.shot("handouts-gm");
  await gm.press("Edit...");
  await until(() => gm.see(`${ui}dialog.visible and ${ui}text_edit.text.ends_with('word')`), "Edit gets it back");
  check(await gm.see(ui + "text_edit.text.begins_with('Dear \"friend\" <x> & [b]co[/b],\\n\\ncome\\nat once.')") && (await gm.see(ui + "_picture")) === "foundry3d-handouts/my letter.png", "as it was written");
  await gm.see(ui + "text_edit.set_text('Never mind.')");
  await gm.ask({ do: ui + "_use_picture('')" });
  await gm.ask({ do: ui + "dialog.get_ok_button().pressed.emit()" });
  await until(() => letter.pages.length === 1 && letter.pages[0].text.content === "<p>Never mind.</p>", "changed in place");
  check(letter.pages[0].testUserPermission(game.users.get("p1"), "OBSERVER"), "and still open to the players");

  // ---------- Coming back, and taking back ----------
  ann.quit();
  delete games.p2;
  bot.user("p2", false);
  const again = await enter("p2");
  await until(() => again.see("m.joined and m.load_state == ''"), "Ann comes back", 30);
  await again.ask({ key: "N" });
  await until(() => again.see("m.handouts.entries.size() == 1"), "her list has the letter");
  await again.ask({ do: "m.handouts._list.item_selected.emit(0)" });
  await until(async () => /Never mind/.test(await words(again)), "and she reads it again");
  await pick(letter.id);
  await gm.press("Take back");
  await until(() => again.see("m.handouts.entries.is_empty()"), "taken back, it leaves her list");
  await inn.pages[1].update({ ownership: { default: 2 } });
  await until(() => again.see("m.handouts.entries.size() == 1"), "a permission given in Foundry itself counts, at once");
  await gm.ask({ do: ui + "_ask_delete()" });
  await gm.ask({ do: ui + "_really.get_ok_button().pressed.emit()" });
  await until(() => !game.journal.includes(letter), "Delete removes it");
  await gm.ask({ do: "m.handouts.read('" + inn.id + "')" });
  await until(async () => /goblin/.test(await words(gm)) && /Ground floor \[old\]/.test(await words(gm)), "the GM reads all pages of an entry");
  await gm.ask({ key: "Escape" });
  check(!(await gm.see("m.handouts.is_open()")), "and closes them with Esc");
  again.quit(); gm.quit(); mike.quit();
  console.log(problems() ? `HANDOUTS: ${problems()} problem(s)` : "HANDOUTS: all right");
  process.exit(problems() ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
