// Chat, whispers, dice of one's own and roll tables. All of it is Foundry's: a line is a chat
// message of the user who wrote it, dice are Foundry's Roll, tables are the world's roll tables and
// those in compendiums, with Foundry's permissions. Messages come back to the screens through the
// dice log (foundry.js installRolls). The commands are Foundry's own (/w, /r, /gmr ...).
// The functions marked "page" run in the bot's Foundry tab. Nothing here knows a game system.

// Who sees a roll: everybody, whoever rolls and the GMs, only the GMs, only whoever rolls.
const SHOW = { r: "all", roll: "all", publicroll: "all", pr: "all", gmroll: "gm", gmr: "gm", blindroll: "blind", broll: "blind", br: "blind", selfroll: "self", sr: "self" };

// What somebody typed -> { formula, label, show } or { text, to: [user ids] or null (everybody), emote }.
// people: people() below. to: whom the window says it is for ("" = everybody, "gm", a user id).
function parse(line, to, people, from) {
  const text = String(line || "").trim();
  const m = text.match(/^\/([a-z]+)(?:\s+([\s\S]*))?$/i);
  const word = m ? m[1].toLowerCase() : "", rest = (m?.[2] || "").trim();
  if (SHOW[word]) return { ...dice(rest), show: SHOW[word] };
  const gms = people.filter((p) => p.gm).map((p) => p.id);
  const everyGm = () => {
    if (!gms.length) throw new Error("This world has no GM to whisper to.");
    return gms;
  };
  if (word === "w" || word === "whisper") {
    // As in Foundry: one name, or several in brackets. Names of users or of their characters.
    const p = rest.match(/^\[([^\]]*)\]\s*([\s\S]*)$/) || longestName(rest, people) || rest.match(/^(\S+)\s*([\s\S]*)$/);
    if (!p || !p[2].trim()) throw new Error("Write it like this: /w Name text, or /w [Name, Name] text.");
    const ids = p[1].split(",").map((n) => n.trim().toLowerCase()).filter(Boolean).flatMap((n) => {
      if (n === "gm") return everyGm();
      if (n === "players") return people.filter((u) => !u.gm).map((u) => u.id);
      const u = people.find((o) => o.name.toLowerCase() === n) || people.find((o) => (o.who || "").toLowerCase() === n);
      if (!u) throw new Error(`There is nobody called "${n}" to whisper to.`);
      return [u.id];
    });
    return { text: p[2].trim(), to: [...new Set(ids)] };
  }
  const emote = ["em", "me", "emote"].includes(word);
  if (word && !emote && word !== "ic" && word !== "ooc") throw new Error(`"/${word}" is no chat command. There are /w Name, /r, /gmr, /br and /me.`);
  const said = word ? rest : text;
  if (!said) throw new Error("There is nothing to say.");
  if (to === "gm") return { text: said, to: everyGm(), emote };
  if (to && !people.some((p) => p.id === to)) throw new Error("They are no longer in this world.");
  return { text: said, to: to ? [to] : null, emote, ooc: word === "ooc" };
}

// "/w Old Klort hello": names may have spaces.
function longestName(rest, people) {
  const low = rest.toLowerCase();
  const n = people.flatMap((p) => [p.name, p.who]).filter((name) => name && low.startsWith(name.toLowerCase() + " ")).sort((a, b) => b.length - a.length)[0];
  return n ? [rest, n, rest.slice(n.length)] : null;
}

// "2d6 + 3 # Sneaking" -> { formula, label }.
function dice(text) {
  const [formula, ...label] = String(text || "").split("#");
  if (!formula.trim()) throw new Error("Write the dice, such as 2d6+3.");
  return { formula: formula.trim(), label: label.join("#").trim() };
}

// ---------- In the page ----------

// Everybody but the bot: [{ id, name, gm, on }].
const people = () => game.users.filter((u) => u.id !== game.user.id).map((u) => ({ id: u.id, name: u.name, gm: u.role >= CONST.USER_ROLES.GAMEMASTER, on: !!u.active }));

// speaker: { alias, scene, actor, token }, who says it.
async function say({ author, speaker, text, to, emote, ooc }) {
  const esc = (t) => String(t).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const style = CONST.CHAT_MESSAGE_STYLES;
  await ChatMessage.create({ author, speaker, content: emote ? `${esc(speaker.alias)} ${esc(text)}` : esc(text), whisper: to || [],
    style: emote ? style.EMOTE : speaker.actor && !ooc ? style.IC : style.OOC });
}

// Runs in foundry3dRolls.job with `as`, which says whose message it is and who sees it.
async function roll({ formula, label, actorId, sceneId, tokenId }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  const bad = () => new Error(`"${formula}" can't be rolled. Write it like 2d6+3.`);
  if (!Roll.validate(formula)) throw bad();
  const r = new Roll(formula, actor?.getRollData() || {});
  await r.evaluate({ allowInteractive: false });
  if (!Number.isFinite(r.total)) throw bad();
  if (r.dice.reduce((n, d) => n + d.results.length, 0) > 20000) throw new Error("At most 20000 dice at once: Foundry's chat can't hold more.");
  await ChatMessage.create({ content: String(r.total), flavor: label || r.formula, rolls: [r], sound: CONFIG.sounds?.dice });
}

// The roll tables this user may see in Foundry: [{ id, name, from }].
async function tables({ userId }) {
  const user = game.users.get(userId);
  const out = game.tables.filter((t) => t.testUserPermission(user, "OBSERVER")).map((t) => ({ id: t.uuid, name: t.name, from: t.folder?.name || "" }));
  for (const p of game.packs) {
    if (p.documentName !== "RollTable" || !(user.isGM || p.testUserPermission(user, "OBSERVER"))) continue;
    for (const e of await p.getIndex()) out.push({ id: `Compendium.${p.collection}.RollTable.${e._id}`, name: e.name, from: p.title || p.metadata?.label || "" });
  }
  return out.sort((a, b) => a.name.localeCompare(b.name));
}

// Draws from a table, with Foundry's own chat card.
async function draw({ id, userId }) {
  const user = game.users.get(userId);
  const table = await fromUuid(id);
  if (table?.documentName !== "RollTable" || !(user.isGM || (table.pack ? game.packs.get(table.pack) : table).testUserPermission(user, "OBSERVER"))) throw new Error("That table is no longer there for you.");
  globalThis.foundry3dRolls.now.as.table = table.name;
  const { results } = await table.draw();
  if (!results?.length) throw new Error(`Foundry found nothing to draw in "${table.name}". It may be empty, or everything in it is drawn already.`);
}

module.exports = { SHOW, parse, dice, people, say, roll, tables, draw };
