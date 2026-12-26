// The GM's rules for new characters (Settings > Gameplay), for every game system:
// - whether a player may make another one while they play a living one: ask the GM ("ask"), always, the old one
//   dies ("allow"), always, the old one is kept ("keep"), never ("forbid"). A first character, and a new one after
//   a death, always goes.
// - whether players may roll again. If not, the first roll stands and is kept until they play it; the GM can
//   let a player roll once more.
// Nothing happens to the old character before the new one is finished (bot.js enterNew).
// The rules module's own switches (rule "switches", such as counting ammo) stand in the same place and go through here.
// How far players reach to place and move their items stands there too (placing.js), and how far things fly (throwing.js).
// The settings are kept on the bot's Foundry user (flag foundry3d.gameplay), a re-roll the GM allowed on the
// player's (flag foundry3d.reroll).

// ---------- These run in the bot's Foundry page ----------

// set = what changes: { newCharacter, rerolls }, null = back to the usual. player, on = lets that one roll once more, or not.
// switches = those of the rules module that change: { id: on, or a number }.
async function gameplay({ set, player, on, switches }) {
  if (set === null) await game.user.setFlag("foundry3d", "gameplay", "{}");
  else if (set) await game.user.setFlag("foundry3d", "gameplay", JSON.stringify({ ...JSON.parse(game.user.getFlag("foundry3d", "gameplay") || "{}"), ...set }));
  if (player) await game.users.get(player)?.setFlag("foundry3d", "reroll", !!on);
  return {
    switches: (await globalThis.foundry3dRules?.switches?.({ set: set === null ? null : switches })) || [],
    set: JSON.parse(game.user.getFlag("foundry3d", "gameplay") || "{}"),
    players: game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER).map((u) => ({ id: u.id, name: u.name, on: !!u.getFlag("foundry3d", "reroll") })),
  };
}

// A character dies for a new one: all it could leave to others goes for good, then its life. How somebody
// dies is the rules module's ("die": the changes for actor.update); without it: 0 hit points.
async function end({ actorId }) {
  const actor = game.actors.get(actorId);
  if (!actor) return;
  const { items, money } = foundry3dCore.loot(actor);
  // (one by one: the system may delete what is in a bag along with it)
  for (const { id } of items) if (actor.items.get(id)) await actor.deleteEmbeddedDocuments("Item", [id]);
  const none = Object.fromEntries(money.filter((m) => m.n).map((m) => [foundry3dCore.moneyAt(actor, m.path), 0]));
  if (Object.keys(none).length) await actor.update(none);
  await actor.update(globalThis.foundry3dRules?.die?.({ actor }) || foundry3dCore.setHp(actor, 0, foundry3dCore.hp(actor).max || 1));
}

const isAlive = ({ actorId }) => !!game.actors.get(actorId) && !foundry3dCore.isDead(game.actors.get(actorId));

// ---------- What the bot keeps of it ----------

const MODES = ["ask", "allow", "keep", "forbid"];

// d = what this needs of bot.js: foundry(fn, arg), send(message), gms() (user ids), usualReach, usualRerolls() (the game
// system's own default), playing(user) ({ actorId, name } of the character a new one would take the place of,
// or null), who(user) (their name), here(user), busy() (user ids that may be told at any time).
module.exports = (d) => {
  let set = {}, players = [], switches = [];
  const asks = new Map(); // the id of the question -> { from, old, prompt }
  const permits = new Map(); // user id -> { actorId: for whom, keep }
  let last = -1e9; // (below 0 like the questions to trade, and far from theirs)

  const mode = () => (MODES.includes(set.newCharacter) ? set.newCharacter : "ask");
  const rerolls = () => (typeof set.rerolls === "boolean" ? set.rerolls : d.usualRerolls());
  // How far players reach when they place and move items, in squares; undefined: the usual.
  const reach = () => (Number.isFinite(set.reach) ? set.reach : undefined);
  // How far things fly (throwing.js): { light, medium, heavy } in squares, strong = Strength and weight decide.
  const throwFar = () => ({ ...d.usualThrow, ...set.throwFar, strong: set.throwStrong === true });
  const mayAgain = (user) => rerolls() || !!players.find((p) => p.id === user)?.on;

  async function change(arg) {
    const r = await d.foundry(gameplay, arg);
    set = r.set;
    players = r.players;
    switches = r.switches;
  }
  // state: "free" (nobody alive is replaced), "yes" (the GM allowed it), "tell" (always allowed), "ask", "waiting" or "no".
  async function rules(user) {
    const now = d.playing(user);
    const old = now && (await d.foundry(isAlive, { actorId: now.actorId })) ? now : null;
    const more = { name: old?.name || "", rerolls: rerolls(), again: mayAgain(user) };
    if (!old) return { ...more, state: "free", keep: false, old };
    const p = permits.get(user);
    if (p?.actorId === old.actorId) return { ...more, state: "yes", keep: p.keep, old };
    if ([...asks.values()].some((a) => a.from === user)) return { ...more, state: "waiting", keep: false, old };
    return { ...more, old, keep: mode() === "keep", state: { ask: "ask", allow: "tell", keep: "tell", forbid: "no" }[mode()] };
  }
  async function tell(user, text = "") {
    const { old, ...r } = await rules(user);
    d.send({ to: user, type: "char-rules", rules: r, text });
  }
  const tellGm = (to) => d.send({ to, type: "gameplay", newCharacter: mode(), rerolls: rerolls(), reach: reach() ?? d.usualReach, throwFar: throwFar(), players, switches });
  const close = (id) => {
    asks.delete(id);
    for (const gm of d.gms()) d.send({ to: gm, type: "prompt-done", id, step: 1 });
  };

  return {
    load: () => change({}),
    rules, tell, mayAgain, rerolls, reach, throwFar,
    // Throws when they may not make one now. Returns whom it replaces: { old (null = nobody alive), keep }.
    async need(user) {
      const r = await rules(user);
      if (["free", "yes", "tell"].includes(r.state)) return r;
      throw new Error(r.state === "no" ? `The GM allows no new character while ${r.name} is alive.`
        : r.state === "waiting" ? "The GM hasn't answered yet." : `You play ${r.name}: ask the GM first.`);
    },
    used: (user) => permits.delete(user),
    // They want to: a question to the GMs, if it is theirs to say.
    async ask(user) {
      const { state, old } = await rules(user);
      if (state !== "ask") return tell(user);
      const id = --last, name = d.who(user);
      const prompt = { type: "prompt", id, step: 1, name, title: "A new character?", hidden: false,
        text: `${name} plays ${old.name}, who is alive, and wants to make a new character.`,
        note: `Allow: once the new one is finished, ${old.name} dies and all of ${old.name}'s equipment is deleted for good.`,
        choices: [{ id: "allow", label: "Allow" }, { id: "keep", label: `Allow and keep ${old.name}` }, { id: "forbid", label: "Forbid" }] };
      asks.set(id, { from: user, old, prompt });
      for (const gm of d.gms()) d.send({ ...prompt, to: gm });
      await tell(user, d.gms().length ? "The GM is asked. You can go on playing meanwhile." : "No GM is here right now. They are asked as soon as they are.");
    },
    has: (id) => id < -1e8,
    async answer(id, choice) {
      const a = asks.get(id);
      close(id); // (also when another GM was quicker)
      if (!a) return;
      if (choice === "allow" || choice === "keep") {
        permits.set(a.from, { actorId: a.old.actorId, keep: choice === "keep" });
        await tell(a.from, choice === "keep" ? `The GM allows a new character, and ${a.old.name} is kept.` : `The GM allows a new character. ${a.old.name} dies once it is finished.`);
      } else await tell(a.from, "The GM doesn't allow a new character now.");
    },
    gmHere(gm) {
      tellGm(gm);
      for (const a of asks.values()) d.send({ ...a.prompt, to: gm });
    },
    // Once a second: who left, or plays somebody else or a dead one now, no longer asks.
    async check() {
      for (const [id, a] of [...asks]) {
        const here = d.here(a.from), now = here && d.playing(a.from);
        if (now?.actorId === a.old.actorId && (await d.foundry(isAlive, { actorId: now.actorId }))) continue;
        if (!asks.has(id)) continue;
        close(id);
        if (here) await tell(a.from);
      }
    },
    // A GM changes the settings (set, null = the usual), lets a player roll again, or just looks.
    async gm(gm, { set: to, player, on, switches: own }) {
      const clean = to && { ...(MODES.includes(to.newCharacter) ? { newCharacter: to.newCharacter } : {}), ...(typeof to.rerolls === "boolean" ? { rerolls: to.rerolls } : {}), ...(Number.isFinite(to.reach) && to.reach >= 0 ? { reach: to.reach } : {}),
        ...(typeof to.throwStrong === "boolean" ? { throwStrong: to.throwStrong } : {}),
        ...(to.throwFar && typeof to.throwFar === "object" ? { throwFar: { ...set.throwFar, ...Object.fromEntries(Object.entries(to.throwFar).filter(([k, v]) => k in d.usualThrow && Number.isFinite(v) && v >= 0)) } } : {}) };
      const now = () => JSON.stringify([mode(), rerolls(), reach(), throwFar(), players, switches]);
      const before = now();
      await change({ set: to === null ? null : clean, player: String(player || ""), on, switches: own });
      if (clean?.newCharacter === "forbid") permits.clear();
      if (now() === before) return tellGm(gm);
      d.gms().forEach(tellGm);
      for (const u of d.busy()) await tell(u, u === player && on ? "The GM lets you roll once more." : "");
    },
    // Their second roll is made: the next one needs the GM again.
    async rolledAgain(user) {
      if (rerolls() || !mayAgain(user)) return;
      await change({ player: user, on: false });
      d.gms().forEach(tellGm);
    },
  };
};
Object.assign(module.exports, { gameplay, end, isAlive });
