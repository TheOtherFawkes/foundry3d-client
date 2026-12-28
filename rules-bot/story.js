// What can be read and written about a character in the Character window: the description of an item, who the
// character is, and its player's notes. Everything lives in Foundry, with the character.
//
// Who the character is = the text the game system itself has for that: the rules module names the field in
// data/system.json ("story"), else the usual ones are looked for; a system without one gets the flag
// foundry3d.story. The notes are the flag foundry3d.notes. These functions run INSIDE the bot's Foundry page (see
// foundry.js): each can only use Foundry's globals and its one argument.

function install() {
  const at = (o, p) => String(p).split(".").reduce((x, k) => x?.[k], o);
  const USUAL = ["system.description", "system.details.biography", "system.biography", "system.details.bio", "system.bio", "system.details.description", "system.background.description"];
  const S = (globalThis.foundry3dStory = { at });

  // { actorId } or { sceneId, tokenId } -> the actor. userId: only if it is theirs (a GM's: everybody is).
  S.actor = ({ actorId, sceneId, tokenId, userId }) => {
    const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
    if (!actor) throw new Error("Character not found in Foundry.");
    const user = userId && game.users.get(userId);
    if (userId && !(user?.role >= CONST.USER_ROLES.GAMEMASTER) && !actor.testUserPermission(user, "OWNER")) throw new Error("That character isn't yours.");
    return actor;
  };

  // Where its story is: a field that holds text.
  S.path = (actor) => {
    const own = globalThis.foundry3dCore?.system?.story;
    for (const p of own ? [own] : USUAL) {
      const v = at(actor, p);
      if (typeof v === "string") return p;
      if (typeof v?.value === "string") return p + ".value";
    }
    return "flags.foundry3d.story";
  };

  // Foundry's HTML as plain text, or null if that would lose something.
  S.plain = (html, links) => { // links: also with links and rolls in it, which stay as they were typed
    // (a space that must stay is a &nbsp;: html below)
    const t = String(html ?? "").replace(/[ \t\r\n\f]+/g, " ").replace(/<\/p>\s*<p>/gi, "\n\n").replace(/<br\s*\/?>\s*/gi, "\n").replace(/<\/?p>/gi, "");
    if (/<[a-z!/]/i.test(t) || (!links && /@\w+\[|\[\[/.test(t))) return null;
    return t.replace(/&nbsp;|\u00a0/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&").trim();
  };
  S.html = (text) => {
    const esc = (t) => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/^ +| {2,}| +$/gm, (s) => "&nbsp;".repeat(s.length));
    const words = String(text).replace(/\r/g, "").replace(/\t/g, "    ").trimEnd();
    return !words.trim() ? "" : words.split("\n\n").map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("");
  };

  // Parts only the GM may see.
  S.secret = (html) => /class="(?![^"]*\brevealed\b)[^"]*\bsecret\b/.test(html);

  // The bot is a GM, so Foundry would show it whatever a text points to: what this player may not see stays a mere name.
  const allowed = async (html, user) => {
    const parts = await Promise.all([...html.matchAll(/@(\w+)\[([^\]]*)\](?:\{([^}]*)\})?/g)].map(async (m) => {
      const id = m[2].trim().split(/[\s#]/)[0];
      const doc = m[1] === "UUID" || m[1] === "Embed" ? await globalThis.fromUuid?.(id)?.catch?.(() => null) : game.collections?.get?.(m[1])?.get?.(id);
      const may = !doc || (doc.pack ? game.packs.get(doc.pack)?.testUserPermission?.(user, "LIMITED") !== false : doc.testUserPermission?.(user, m[1] === "Embed" ? "OBSERVER" : "LIMITED"));
      return [m[0], may ? m[0] : m[3] || "..."];
    }));
    for (const [was, now] of parts) html = html.replace(was, () => now);
    return html;
  };

  // The description of an item (or of its data).
  S.item = (i, gm, reader) => {
    const d = !gm && i.system?.identified === false ? i.system.unidentified?.description : i.system?.description; // (magic nobody has recognised yet)
    return S.blocks(typeof d === "string" ? d : typeof d?.value === "string" ? d.value : "", typeof i.update === "function" ? i : undefined, gm, reader);
  };

  // Foundry's HTML -> blocks to show (journal.js f3dBlocks), with its links and rolls worked out. userId: who reads it.
  S.blocks = async (html, of, gm, userId) => {
    if (!html) return [];
    if (!gm) html = await allowed(html, game.users.get(userId));
    const editor = foundry.applications?.ux?.TextEditor?.implementation ?? globalThis.TextEditor;
    const text = globalThis.f3dClean(html);
    return globalThis.f3dBlocks((await editor?.enrichHTML?.(text, { secrets: gm, relativeTo: of })) ?? text, gm);
  };
}

// What an item is: blocks to show. gm: secret parts too.
async function item({ itemId, gm, reader, ...ref }) {
  const i = foundry3dStory.actor(ref).items.get(itemId);
  if (!i) throw new Error("That item is no longer on your sheet.");
  return foundry3dStory.item(i, gm, reader);
}

// What Foundry says about something somebody clicked. A character or creature ({ actorId } or { sceneId, tokenId }):
// who it is; to a player only what Foundry lets them read. A laid item: { doc } (as it was put down) or { ref }.
async function about({ doc, item, gm, reader, ...ref }) {
  if (doc) return foundry3dStory.item(doc, gm, reader);
  if (item) {
    const i = item.src === "world" ? game.items.get(item.id) : await game.packs.get(item.src)?.getDocument(item.id).catch(() => null);
    return i ? foundry3dStory.item(i, gm, reader) : [];
  }
  const actor = foundry3dStory.actor(ref);
  if (!gm && !actor.testUserPermission(game.users.get(reader), "LIMITED")) return [];
  return foundry3dStory.blocks(foundry3dStory.at(actor, foundry3dStory.path(actor)) || "", actor, gm, reader);
}

// { who, notes, list, fixed }: list = who they are has formatting: as blocks to show; who is then only its words.
// fixed = it can only be changed in Foundry.
async function read({ gm, reader, ...ref }) {
  const actor = foundry3dStory.actor(ref);
  const html = foundry3dStory.at(actor, foundry3dStory.path(actor)) || "";
  const who = foundry3dStory.plain(html), notes = String(actor.getFlag("foundry3d", "notes") ?? "");
  if (who !== null) return { who, notes, list: null };
  const list = await foundry3dStory.blocks(html, actor, gm, reader);
  const words = list.map((b) => b.h || (b.t || "").replace(/\[(?!lb\]|rb\])[^\]]*\]/g, "")).filter(Boolean).join("\n\n");
  // (somebody who doesn't see its secret parts must not write over them)
  return { who: words.replace(/\[lb\]/g, "[").replace(/\[rb\]/g, "]"), notes, list, fixed: !gm && foundry3dStory.secret(html) };
}

// field: "who" or "notes". base: the texts the writer knew; if Foundry has another one by now, somebody else changed it
// meanwhile, and nothing is written (false). flat: the writer knows that formatting goes. Without base it is written anyway.
async function write({ field, text, base, flat, ...ref }) {
  const actor = foundry3dStory.actor(ref);
  const path = field === "who" ? foundry3dStory.path(actor) : "flags.foundry3d.notes";
  const same = (a, b) => a.replace(/\s+/g, " ").trim() === b.replace(/\s+/g, " ").trim();
  const now = String(foundry3dStory.at(actor, path) ?? "");
  const words = field === "who" ? foundry3dStory.plain(now, true) : now;
  if (field === "who" && foundry3dStory.secret(now) && !(game.users.get(ref.userId)?.role >= CONST.USER_ROLES.GAMEMASTER)) return false;
  if (words === null ? !flat : Array.isArray(base) && ![...base, text].some((b) => same(String(b), words))) return false;
  await actor.update({ [path]: field === "who" ? foundry3dStory.html(text) : String(text) });
  return true;
}

module.exports = { install, item, about, read, write };
