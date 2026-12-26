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
  S.plain = (html) => {
    const t = String(html ?? "").replace(/\s+/g, " ").replace(/<\/p>\s*<p>/gi, "\n\n").replace(/<br\s*\/?>\s*/gi, "\n").replace(/<\/?p>/gi, "");
    if (/<[a-z!/]/i.test(t) || /@\w+\[|\[\[/.test(t)) return null;
    return t.replace(/&nbsp;/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, "&").trim();
  };
  S.html = (text) => {
    const esc = (t) => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    return String(text).replace(/\r/g, "").trim().split(/\n{2,}/).filter(Boolean).map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("");
  };

  // Foundry's HTML -> blocks to show (journal.js f3dBlocks), with its links and rolls worked out.
  S.blocks = async (html, of, gm) => {
    if (!html) return [];
    const editor = foundry.applications?.ux?.TextEditor?.implementation ?? globalThis.TextEditor;
    return globalThis.f3dBlocks((await editor?.enrichHTML?.(html, { secrets: gm, relativeTo: of })) ?? html, gm);
  };
}

// What an item is: blocks to show. gm: secret parts too.
async function item({ itemId, gm, ...ref }) {
  const i = foundry3dStory.actor(ref).items.get(itemId);
  if (!i) throw new Error("That item is no longer on your sheet.");
  const d = i.system?.description;
  return foundry3dStory.blocks(typeof d === "string" ? d : typeof d?.value === "string" ? d.value : "", i, gm);
}

// { who, notes, list, fixed }: list = who they are has formatting: as blocks to show; who is then only its words.
// fixed = it can only be changed in Foundry.
async function read({ gm, ...ref }) {
  const actor = foundry3dStory.actor(ref);
  const html = foundry3dStory.at(actor, foundry3dStory.path(actor)) || "";
  const who = foundry3dStory.plain(html), notes = String(actor.getFlag("foundry3d", "notes") ?? "");
  if (who !== null) return { who, notes, list: null };
  const list = await foundry3dStory.blocks(html, actor, gm);
  const words = list.map((b) => b.h || (b.t || "").replace(/\[(?!lb\]|rb\])[^\]]*\]/g, "")).filter(Boolean).join("\n\n");
  // (somebody who doesn't see its secret parts must not write over them)
  return { who: words.replace(/\[lb\]/g, "[").replace(/\[rb\]/g, "]"), notes, list, fixed: !gm && /class="[^"]*\bsecret\b/.test(html) };
}

// field: "who" or "notes".
async function write({ field, text, ...ref }) {
  const actor = foundry3dStory.actor(ref);
  const path = field === "who" ? foundry3dStory.path(actor) : "flags.foundry3d.notes";
  await actor.update({ [path]: field === "who" ? foundry3dStory.html(text) : String(text) });
  return true;
}

module.exports = { install, item, read, write };
