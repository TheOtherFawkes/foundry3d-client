// Handouts: Foundry's own journal. What a player can open in the game is what Foundry lets them read
// (Observer), so showing something gives them that permission, for a whole entry or for one page, and
// they can open it again. These functions run INSIDE the bot's Foundry page (see foundry.js): each can
// only use Foundry's globals and its one argument. An id is "<entry>" or "<entry>.<page>".

// Everything this user can read: [{ id, name, folder, pages: [{ id, name, read }], read, plain }].
// For a GM: all of it, with who can read it (read: "all" or [user names]). plain = editable in the game.
function list({ userId, gm }) {
  const user = game.users.get(userId);
  const players = game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER);
  const who = (d) => {
    const own = players.filter((u) => d.testUserPermission(u, "OBSERVER"));
    return own.length && own.length === players.length ? "all" : own.map((u) => u.name);
  };
  const sorted = (l) => [...l].sort((a, b) => (a.sort || 0) - (b.sort || 0));
  const out = [];
  for (const e of game.journal) {
    if (e.flags?.foundry3d?.logicFor !== undefined) continue; // (the triggers of a scene)
    const pages = sorted(e.pages).filter((p) => gm || p.testUserPermission(user, "OBSERVER"));
    if (!gm && !pages.length) continue;
    const one = { id: e.id, name: e.name, folder: gm ? e.folder?.name || "" : "", pages: pages.map((p) => ({ id: e.id + "." + p.id, name: p.name, ...(gm ? { read: who(p) } : {}) })) };
    if (gm) {
      one.read = who(e);
      one.plain = !!globalThis.f3dPlainPage(e);
    }
    out.push(one);
  }
  return out.sort((a, b) => a.folder.localeCompare(b.folder) || a.name.localeCompare(b.name, undefined, { numeric: true }));
}

// Once, when the bot's page is there: tells the bot of every change, and the helpers of the others here.
function install() {
  let timer = null;
  const changed = () => {
    clearTimeout(timer);
    timer = setTimeout(() => window.__f3dJournal(), 250);
  };
  for (const doc of ["JournalEntry", "JournalEntryPage"]) for (const what of ["create", "update", "delete"]) Hooks.on(what + doc, changed);

  globalThis.f3dJournalDoc = (id) => {
    const [entry, page] = String(id).split(".");
    const e = game.journal.get(entry);
    const d = page ? e?.pages.get(page) : e;
    if (!d || e.flags?.foundry3d?.logicFor !== undefined) throw new Error("That is no longer in Foundry's journal.");
    return d;
  };

  // A picture and words without formatting, as the game writes them: { img, text }. Else null.
  globalThis.f3dPlainPage = (e) => {
    const pages = [...e.pages];
    const img = pages.filter((p) => p.type === "image"), text = pages.filter((p) => p.type === "text");
    if (img.length > 1 || text.length > 1 || img.length + text.length !== pages.length) return null;
    const html = (text[0]?.text?.content || "").trim();
    if (!/^(<p>([^<]|<br\s*\/?>)*<\/p>\s*)*$/.test(html)) return null;
    const words = html.replace(/\s*\n\s*/g, " ").replace(/<\/p>\s*<p>/g, "\n\n").replace(/<br\s*\/?>/g, "\n").replace(/<\/?p>/g, "")
      .replace(/&nbsp;/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&");
    return { img: img[0]?.src || "", text: words.trim() };
  };

  // Foundry's HTML without anything that can run code.
  globalThis.f3dClean = (html) => {
    const doc = new DOMParser().parseFromString(String(html ?? ""), "text/html");
    const BAD = /^(script|style|iframe|frame|object|embed|link|meta|base|form|svg|math|template|noscript|noembed|noframes|xmp|plaintext)$/i;
    const it = doc.createTreeWalker(doc, 128);
    const nodes = [];
    for (let n = it.nextNode(); n; n = it.nextNode()) nodes.push(n);
    for (const n of nodes) n.remove();
    for (const el of doc.querySelectorAll("*")) {
      if (BAD.test(el.tagName || "")) {
        el.remove();
        continue;
      }
      for (const a of [...el.attributes]) {
        if (a.name.startsWith("on") || a.name === "srcdoc" || a.name === "style") el.removeAttribute(a.name);
        else if (["href", "src", "action", "formaction", "xlink:href", "srcset", "poster"].includes(a.name)) {
          const v = a.value.replace(/[\s\u0000-\u001F\u007F]/g, "").toLowerCase();
          if (/^(javascript:|vbscript:|data:text)/.test(v)) el.removeAttribute(a.name);
        }
      }
    }
    return doc.body.innerHTML;
  };
  // Foundry's HTML -> what the game shows, in order: [{ h: heading } | { t: BBCode } | { img: path, cap }].
  globalThis.f3dBlocks = (html, gm) => {
    const out = [];
    let line = "";
    const flush = () => {
      const t = line.replace(/[ \t]+\n/g, "\n").replace(/^\s+|\s+$/g, "");
      if (t) out.push({ t });
      line = "";
    };
    const MARKS = { B: "b", STRONG: "b", I: "i", EM: "i", U: "u", S: "s", DEL: "s", CODE: "code" };
    const inline = (n) => { // of one node, as text; pictures become blocks of their own
      const before = line;
      line = "";
      for (const c of n.childNodes) walk(c);
      const t = line;
      line = before;
      return t;
    };
    const walk = (n, depth = 0) => {
      if (n.nodeType === 3) {
        line += n.textContent.replace(/\s+/g, " ").replace(/[[\]]/g, (c) => (c === "[" ? "[lb]" : "[rb]"));
        return;
      }
      if (n.nodeType !== 1 && n.nodeType !== 9 && n.nodeType !== 11) return;
      const tag = (n.tagName || "").toUpperCase();
      if (["SCRIPT", "STYLE", "HEAD", "TEMPLATE", "BUTTON"].includes(tag)) return;
      const secret = n.classList?.contains("secret");
      if (secret && !gm && !n.classList.contains("revealed")) return;
      const all = () => { for (const c of n.childNodes) walk(c, depth); };
      if (tag === "BR") line += "\n";
      else if (tag === "HR") {
        flush();
        out.push({ t: "[center]* * *[/center]" });
      } else if (tag === "IMG") {
        flush();
        const src = n.getAttribute("src") || "";
        if (src) out.push({ img: src, cap: "" });
      } else if (/^H[1-6]$/.test(tag)) {
        flush();
        const t = inline(n).trim();
        if (t) out.push({ h: t, n: Number(tag[1]) });
      } else if (tag === "UL" || tag === "OL") {
        if (!depth) flush();
        let i = Number(n.getAttribute("start")) || 1;
        for (const li of n.childNodes) {
          if ((li.tagName || "").toUpperCase() !== "LI") continue;
          line = line.replace(/\s+$/, "") + (line.trim() ? "\n" : "") + "    ".repeat(depth) + (tag === "OL" ? `${i++}. ` : "• ");
          for (const c of li.childNodes) {
            if ((c.tagName || "").toUpperCase() === "P") line += inline(c).trim() + " ";
            else walk(c, ["UL", "OL"].includes((c.tagName || "").toUpperCase()) ? depth + 1 : 0);
          }
        }
        if (!depth) flush();
      } else if (tag === "TABLE") {
        flush();
        const rows = [];
        const look = (m) => {
          for (const c of m.childNodes) {
            const t = (c.tagName || "").toUpperCase();
            if (t === "TR") rows.push([...c.childNodes].filter((d) => /^T[DH]$/i.test(d.tagName || "")).flatMap((d) => {
              const words = inline(d).trim();
              return [/^th$/i.test(d.tagName) && words ? `[b]${words}[/b]` : words, ...Array(Math.max(0, (Number(d.getAttribute("colspan")) || 1) - 1)).fill("")];
            }));
            else if (t && t !== "TABLE") look(c);
          }
        };
        look(n);
        const wide = Math.max(0, ...rows.map((r) => r.length));
        let cells = "";
        const put = () => { if (cells) out.push({ t: `[table=${wide}]${cells}[/table]` }); cells = ""; };
        for (const r of rows) {
          cells += Array.from({ length: wide }, (_, k) => `[cell border=#80808080 padding=6,2,6,2]${r[k] || " "}[/cell]`).join("");
          if (cells.length > 12000) put(); // (a message has to stay small)
        }
        put();
      } else if (MARKS[tag]) {
        const t = inline(n);
        line += t.trim() ? `[${MARKS[tag]}]${t}[/${MARKS[tag]}]` : t;
      } else if (["P", "DIV", "SECTION", "ARTICLE", "BLOCKQUOTE", "FIGURE", "FIGCAPTION", "ASIDE", "HEADER", "FOOTER", "DETAILS", "SUMMARY", "PRE", "DL", "DT", "DD"].includes(tag)) {
        flush();
        if (secret && gm && !n.classList.contains("revealed")) out.push({ t: "[i](Secret: players don't see this part)[/i]" });
        const from = out.length;
        all();
        flush();
        if (tag === "BLOCKQUOTE") for (const b of out.slice(from)) if (b.t) b.t = `[indent]${b.t}[/indent]`;
      } else all();
    };
    walk(new DOMParser().parseFromString(html, "text/html").body);
    flush();
    // No piece bigger than a message can hold.
    return out.flatMap((b) => (b.t && b.t.length > 12000 && !b.t.startsWith("[table") ? b.t.match(/[\s\S]{1,12000}(?:\s|$)|[\s\S]{1,12000}/g).map((t) => ({ t: t.trim() })) : [b]));
  };
}

// What stands in it, for this user: { id, name, list: blocks }.
async function read({ id, userId, gm }) {
  const d = globalThis.f3dJournalDoc(id);
  const user = game.users.get(userId);
  const pages = (d.pages ? [...d.pages].sort((a, b) => (a.sort || 0) - (b.sort || 0)) : [d]).filter((p) => gm || p.testUserPermission(user, "OBSERVER"));
  if (!gm && !pages.length) throw new Error("You can't read that any more.");
  const editor = foundry.applications?.ux?.TextEditor?.implementation ?? globalThis.TextEditor;
  const out = [];
  for (const p of pages) {
    if (pages.length > 1 && p.title?.show !== false) out.push({ h: p.name.replace(/\[/g, "[lb]"), n: p.title?.level || 1 });
    if (p.type === "image" && p.src) out.push({ img: p.src, cap: p.image?.caption || "" });
    else if (p.text?.content) {
      const text = globalThis.f3dClean(p.text.content);
      out.push(...globalThis.f3dBlocks((await editor?.enrichHTML?.(text, { secrets: !!gm, relativeTo: p })) ?? text, !!gm));
    }
    else if (p.type !== "text" && p.type !== "image") out.push({ t: `[i]This page is a ${p.type}, which only Foundry itself can show.[/i]` });
  }
  return { id, name: d.pages ? d.name : pages[0].name, list: out };
}

// Lets players read it (on), or no longer. who: "all" or user ids. Returns its name.
async function share({ id, who, on }) {
  const d = globalThis.f3dJournalDoc(id);
  const players = game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER);
  const set = {};
  if (who === "all") {
    set.default = on ? 2 : 0; // (so that it also counts for players who come later)
    for (const u of players) if (d.ownership[u.id] !== undefined && d.ownership[u.id] < 3) set[u.id] = on ? 2 : 0;
  } else for (const u of players) if (who.includes(u.id) && (d.ownership[u.id] ?? 0) < 3) set[u.id] = on ? 2 : 0;
  await d.update({ ownership: { ...d.ownership, ...set } });
  const readers = who === "all" ? players : players.filter((u) => who.includes(u.id));
  if (on && readers.length && ![...(d.pages || [d])].some((p) => p.testUserPermission(readers[0], "OBSERVER")))
    throw new Error("All its pages are hidden from them, or it has none. Pick one of its pages and show that.");
  return d.name;
}

// Makes a handout, or changes one that is plain (f3dPlainPage): a picture, words, or both. Returns its id.
async function save({ id, name, img, text }) {
  const esc = (t) => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const html = text.replace(/\r/g, "").trim().split(/\n{2,}/).filter(Boolean).map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("");
  let entry = id ? globalThis.f3dJournalDoc(id) : null;
  if (entry && !globalThis.f3dPlainPage(entry)) throw new Error("That one has formatting or several pages: change it in Foundry.");
  if (entry) await entry.update({ name });
  else entry = await JournalEntry.create({ name, ownership: { default: 0 } });
  for (const [type, has, data] of [["image", !!img, { src: img, sort: 1 }], ["text", !!html, { text: { content: html, format: 1 }, sort: 2 }]]) {
    const old = [...entry.pages].find((p) => p.type === type);
    if (old && has) await old.update(data);
    else if (old) await old.delete();
    else if (has) await entry.createEmbeddedDocuments("JournalEntryPage", [{ name, type, title: { show: false, level: 1 }, ...data }]);
  }
  return entry.id;
}

const plain = ({ id }) => {
  const e = globalThis.f3dJournalDoc(id);
  const p = globalThis.f3dPlainPage(e);
  if (!p) throw new Error("That one has formatting or several pages: change it in Foundry.");
  return { name: e.name, ...p };
};

async function remove({ id }) {
  const d = globalThis.f3dJournalDoc(id);
  const name = d.name;
  await d.delete();
  return name;
}

module.exports = { install, list, read, share, save, plain, remove };
