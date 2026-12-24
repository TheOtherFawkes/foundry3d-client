// Functions that run INSIDE the bot's Foundry browser tab (via page.evaluate).
// Each one must be self-contained: it can only use Foundry's globals
// (game, Actor, Scene, Roll, ChatMessage...) and its single argument.

// Godot works in grid squares: 1 Godot unit = 1 Foundry grid square.
// Godot (0, 0) is the centre of the sync scene. Godot X -> Foundry x, Godot Z -> Foundry y.

const ABILITIES = ["strength", "agility", "presence", "toughness"];

// The player's Foundry user picks the character: same name, created if missing.
// actorId: this one of their characters instead (bot.js bringIn).
async function joinCharacter({ userId, actorId, sceneName }) {
  // Vision and carried light, from Foundry's standard token data (any system):
  // sight.visionMode/range and detection modes; light bright/dim. In squares.
  const visionOf = (tk, sc) => {
    const per = Number(sc?.grid?.distance) || 1;
    const sight = tk?.sight || {};
    const mode = String(sight.visionMode || "basic");
    // (Foundry: no number = no limit)
    const reach = (v) => (v === null ? 10000 : Number(v) > 0 ? Number(v) / per : 0);
    const range = reach(sight.range);
    let senses = 0;
    let pierce = 0;
    const dm = tk?.detectionModes;
    const list = Array.isArray(dm) ? dm : dm && typeof dm === "object" ? Object.entries(dm).map(([id, v]) => ({ id, ...v })) : [];
    for (const d of list) {
      if (d && d.enabled !== false && ["seeAll", "senseAll", "feelTremor", "blindsight"].includes(d.id)) {
        senses = Math.max(senses, reach(d.range));
      }
      // As in Foundry, darkness stops every way of seeing; other senses (tremorsense ...)
      // and those walls don't stop work in it. Which is which, Foundry or its system says.
      const how = CONFIG.Canvas?.detectionModes?.[d?.id];
      if (how && d.enabled !== false && (how.walls === false || how.type !== (how.constructor.DETECTION_TYPES?.SIGHT ?? 0))) {
        pierce = Math.max(pierce, reach(d.range));
      }
    }
    return {
      mode: ["darkvision", "monochromatic"].includes(mode) ? "darkvision" : mode === "lightAmplification" ? "amp" : "basic",
      range: Math.round(range * 100) / 100,
      senses: Math.round(senses * 100) / 100,
      pierce: Math.round(pierce * 100) / 100,
    };
  };
  const lightOf = (tk, sc) => {
    const per = Number(sc?.grid?.distance) || 1;
    const l = tk?.light || {};
    const b = Math.max(0, Number(l.bright) || 0) / per;
    const d = Math.max(0, Number(l.dim) || 0) / per;
    if (b <= 0 && d <= 0) return null;
    const c = typeof l.color === "string" && /^#[0-9a-f]{6}$/i.test(l.color) ? l.color.slice(1).toLowerCase() : (l.color?.css || "").replace("#", "") || "ffcc88";
    return [Math.round(b * 100) / 100, Math.round(Math.max(b, d) * 100) / 100, /^[0-9a-f]{6}$/i.test(c) ? c : "ffcc88", Number(l.negative ? 1 : 0) || (Number(l.luminosity) < 0 ? 1 : 0)];
  };
  const user = game.users.get(userId);
  if (!user) throw new Error("Unknown Foundry user.");
  // Which one is theirs, ownCharacter says. No character is ever made here.
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("That character is no longer in Foundry.");
  const actorLower = actor.name.toLowerCase();

  // A blank scene that only holds tokens for position sync.
  let scene = game.scenes.find((s) => s.name === sceneName);
  if (!scene) {
    scene = await Scene.create({
      name: sceneName,
      width: 10000,
      height: 10000,
      padding: 0,
      grid: { size: 100 },
    });
  }
  const size = scene.grid.size;
  // Centre of the scene's map area (canvas coordinates include padding).
  const d = scene.dimensions;
  const originX = d.sceneX + d.sceneWidth / 2;
  const originY = d.sceneY + d.sceneHeight / 2;

  let token =
    scene.tokens.find((t) => t.actorLink && t.actorId === actor.id && !t.flags?.foundry3d?.body) ||
    scene.tokens.find((t) => (t.name || "").toLowerCase() === actorLower && !t.flags?.foundry3d?.enemy && !(t.actorLink && t.actor)); // (not another character of the same name)
  if (!token) {
    const td = await actor.getTokenDocument({
      x: Math.round(originX - size / 2),
      y: Math.round(originY - size / 2),
      name: actor.name,
      actorLink: true,
      hidden: false,
    });
    [token] = await scene.createEmbeddedDocuments("Token", [td.toObject()]);
    await token.update({ "flags.foundry3d.player": userId }); // whose it is, for the bot's next start
  } else {
    const changes = { hidden: false, "flags.foundry3d.player": userId };
    if (token.name !== actor.name) changes.name = actor.name;
    if (token.actorId !== actor.id) {
      changes.actorId = actor.id;
      changes.actorLink = true;
    }
    await token.update(changes);
  }

  const abilities = {};
  for (const key of ["strength", "agility", "presence", "toughness"]) {
    abilities[key] = Number(actor.system?.abilities?.[key]?.value ?? 0);
  }

  // Token x/y is its top-left corner; Godot uses the token's centre.
  const half = (token.width * size) / 2;
  return {
    actorId: actor.id,
    sceneId: scene.id,
    tokenId: token.id,
    character: {
      name: actor.name,
      weapon: (() => {
        const ws = actor.items.filter((i) => i.type === "weapon");
        const w = ws.find((i) => i.system?.equipped) || ws[0];
        return { name: w ? w.name : "Fists", ranged: w?.system?.weaponType === "ranged" };
      })(),
      hp: Number(actor.system?.hp?.value ?? 0),
      maxHp: Number(actor.system?.hp?.max ?? 0),
      abilities,
    },
    position: {
      x: (token.x + half - originX) / size,
      z: (token.y + half - originY) / size,
    },
    spot: token.getFlag("foundry3d", "spot") || null, // exact last spot (moveToken)
    vision: visionOf(token, scene),
    light: lightOf(token, scene),
    checkpoint: actor.getFlag("foundry3d", "checkpoint") || null, // last checkpoint reached
    playing: user.getFlag("foundry3d", "playing") || "", // the character they were in last (setPlaying)
  };
}

// One token's vision (darkvision etc.), from Foundry's standard token data.
async function tokenVision({ sceneId, tokenId }) {
  // Vision and carried light, from Foundry's standard token data (any system):
  // sight.visionMode/range and detection modes; light bright/dim. In squares.
  const visionOf = (tk, sc) => {
    const per = Number(sc?.grid?.distance) || 1;
    const sight = tk?.sight || {};
    const mode = String(sight.visionMode || "basic");
    // (Foundry: no number = no limit)
    const reach = (v) => (v === null ? 10000 : Number(v) > 0 ? Number(v) / per : 0);
    const range = reach(sight.range);
    let senses = 0;
    let pierce = 0;
    const dm = tk?.detectionModes;
    const list = Array.isArray(dm) ? dm : dm && typeof dm === "object" ? Object.entries(dm).map(([id, v]) => ({ id, ...v })) : [];
    for (const d of list) {
      if (d && d.enabled !== false && ["seeAll", "senseAll", "feelTremor", "blindsight"].includes(d.id)) {
        senses = Math.max(senses, reach(d.range));
      }
      // As in Foundry, darkness stops every way of seeing; other senses (tremorsense ...)
      // and those walls don't stop work in it. Which is which, Foundry or its system says.
      const how = CONFIG.Canvas?.detectionModes?.[d?.id];
      if (how && d.enabled !== false && (how.walls === false || how.type !== (how.constructor.DETECTION_TYPES?.SIGHT ?? 0))) {
        pierce = Math.max(pierce, reach(d.range));
      }
    }
    return {
      mode: ["darkvision", "monochromatic"].includes(mode) ? "darkvision" : mode === "lightAmplification" ? "amp" : "basic",
      range: Math.round(range * 100) / 100,
      senses: Math.round(senses * 100) / 100,
      pierce: Math.round(pierce * 100) / 100,
    };
  };
  const lightOf = (tk, sc) => {
    const per = Number(sc?.grid?.distance) || 1;
    const l = tk?.light || {};
    const b = Math.max(0, Number(l.bright) || 0) / per;
    const d = Math.max(0, Number(l.dim) || 0) / per;
    if (b <= 0 && d <= 0) return null;
    const c = typeof l.color === "string" && /^#[0-9a-f]{6}$/i.test(l.color) ? l.color.slice(1).toLowerCase() : (l.color?.css || "").replace("#", "") || "ffcc88";
    return [Math.round(b * 100) / 100, Math.round(Math.max(b, d) * 100) / 100, /^[0-9a-f]{6}$/i.test(c) ? c : "ffcc88", Number(l.negative ? 1 : 0) || (Number(l.luminosity) < 0 ? 1 : 0)];
  };
  const scene = game.scenes.get(sceneId);
  const t = scene?.tokens.get(tokenId);
  return t ? visionOf(t, scene) : { mode: "basic", range: 0, senses: 0, pierce: 0 };
}

// The last checkpoint a character reached: {x, z, y, scene, name}.
async function setCheckpoint({ actorId, cp }) {
  const actor = game.actors.get(actorId);
  if (actor) await actor.update({ "flags.foundry3d.checkpoint": cp });
}

// y = height in grid squares (levels, ramps): Foundry keeps it as the token's
// elevation, in the scene's distance units.
// With scene (the shown 3D scene's name), the exact spot is also kept in the
// token flag foundry3d.spot, so a rejoin lands precisely where the client last
// stood (inside the walls), whatever Foundry does with the token's x/y.
async function moveToken({ sceneId, tokenId, x, z, y, scene: sceneName, rot }) {
  const scene = game.scenes.get(sceneId);
  const token = scene?.tokens.get(tokenId);
  if (!token) throw new Error("Your token no longer exists in Foundry.");
  const size = scene.grid.size;
  const half = (token.width * size) / 2;
  const d = scene.dimensions;
  const update = {
    x: Math.round(d.sceneX + d.sceneWidth / 2 + x * size - half),
    y: Math.round(d.sceneY + d.sceneHeight / 2 + z * size - half),
  };
  if (Number.isFinite(y)) update.elevation = Math.round(y * (scene.grid.distance || 1) * 100) / 100;
  if (typeof sceneName === "string" && sceneName) {
    const r2 = (v) => Math.round(v * 100) / 100;
    update["flags.foundry3d.spot"] = { x: r2(x), z: r2(z), y: Number.isFinite(y) ? r2(y) : 0, scene: sceneName, ...(Number.isFinite(rot) ? { rot: r2(rot) } : {}) };
  }
  await token.update(update);
}

// Where each joined player's token is, in Godot grid units.
async function getPositions({ sceneId, tokens, sceneTag }) {
  const lightOf = (tk, sc) => {
    const per = Number(sc?.grid?.distance) || 1;
    const l = tk?.light || {};
    const b = Math.max(0, Number(l.bright) || 0) / per;
    const d = Math.max(0, Number(l.dim) || 0) / per;
    if (b <= 0 && d <= 0) return null;
    const raw = typeof l.color === "string" ? l.color : l.color?.css || "";
    const c = raw.replace("#", "").toLowerCase();
    return [Math.round(b * 100) / 100, Math.round(Math.max(b, d) * 100) / 100, /^[0-9a-f]{6}$/.test(c) ? c : "ffcc88", l.negative || Number(l.luminosity) < 0 ? 1 : 0];
  };
  const scene = game.scenes.get(sceneId);
  if (!scene) return { players: [], enemies: [] };
  const size = scene.grid.size;
  const d = scene.dimensions;
  const originX = d.sceneX + d.sceneWidth / 2;
  const originY = d.sceneY + d.sceneHeight / 2;
  // The status effects Foundry shows on a token: fx = places in the list fxs, where equal ones are
  // kept once. mv: what they do to walking, by the rules module (0 = can't walk).
  const fxs = [];
  const places = new Map();
  const effectsOf = (actor) => {
    try {
      return actor ? readEffects(actor) : {};
    } catch (e) { // (a system's own way of keeping them)
      console.error(`Could not read the effects of ${actor.name}: ${e.message}`);
      return {};
    }
  };
  const readEffects = (actor) => {
    const all = [...(actor.allApplicableEffects?.() ?? actor.effects ?? [])];
    // (showIcon, Foundry 14: 0 = never, 2 = always)
    const shown = new Set([...(actor.temporaryEffects ?? []).filter((e) => e.showIcon !== 0), ...all.filter((e) => e.showIcon === 2 && !e.disabled && !e.isSuppressed)]);
    if (!shown.size && !actor.statuses?.size) return {};
    let does = null;
    try {
      does = globalThis.foundry3dRules?.effects?.({ actor });
    } catch (e) {
      console.error("The rules module's effects failed: " + e.message);
    }
    const fx = [...shown].map((e) => {
      const s = [...(e.statuses ?? [])];
      const text = [...new Set([e.id, ...s].map((k) => does?.notes?.[k]).filter(Boolean))].join(" ");
      const left = Number.isFinite(e.duration?.remaining) && typeof e.duration.label === "string" ? e.duration.label : "";
      const one = { name: String(e.name || ""), img: String(e.img || e.icon || ""), s, ...(text ? { text } : {}), ...(left ? { left } : {}) };
      const key = JSON.stringify(one);
      if (!places.has(key)) places.set(key, fxs.push(one) - 1);
      return places.get(key);
    });
    const mv = Number(does?.move ?? 1);
    return { ...(fx.length ? { fx } : {}), ...(mv >= 0 && mv !== 1 ? { mv } : {}) };
  };
  const out = [];
  for (const { userId, tokenId } of tokens) {
    const t = scene.tokens.get(tokenId);
    if (!t || t.hidden) continue;
    const half = (t.width * size) / 2;
    out.push({
      userId,
      name: t.name,
      x: (t.x + half - originX) / size,
      z: (t.y + half - originY) / size,
      y: (Number(t.elevation) || 0) / (scene.grid.distance || 1),
      lt: lightOf(t, scene),
      ...effectsOf(t.actor),
    });
  }
  // (in getPositions and enemyLooks alike) Placed as a flat picture = a look of its own;
  // the key of a flat one follows its avatar.
  const lookKey = (t) => {
    const f = t.flags.foundry3d;
    let text = f.look || (f.model === "flat" ? '{"flat":1}' : "");
    if (typeof text !== "string" || text === "") return "";
    if (text.includes('"flat":1')) text += t.actor?.img || "";
    let h = 5381;
    for (let i = 0; i < text.length; i++) h = ((h * 33) ^ text.charCodeAt(i)) >>> 0;
    return h.toString(36) + text.length.toString(36);
  };
  // How its kind stands (looks.js), without what a creature has its own value for.
  const stands = new Map();
  const standOf = (t) => {
    if (!stands.has(t.actorId)) stands.set(t.actorId, JSON.parse(game.actors.get(t.actorId)?.getFlag("foundry3d", "stand") || "{}"));
    const { height, ...stand } = stands.get(t.actorId);
    const own = Array.isArray(t.flags.foundry3d.own) ? t.flags.foundry3d.own : [];
    const h = Number(t.actor?.getFlag("foundry3d", "height")) || 50;
    const st = Object.keys(stand).filter((k) => !own.includes(k));
    let look = {};
    if (st.length) try { look = JSON.parse(t.flags.foundry3d.look || "{}") || {}; } catch (e) { /* damaged: none */ }
    // (a player's character has a height as an actor: that isn't this creature's own)
    const inherited = height !== undefined && h === Number(game.actors.get(t.actorId)?.getFlag("foundry3d", "height"));
    const mine = (h !== 50 && !inherited) || own.includes("height");
    return { h: mine ? h : height ?? 50, ...(mine ? { ho: t.flags.foundry3d.tall ? 2 : 1 } : {}), ...(st.some((k) => !look[k]) ? { st: Object.fromEntries(st.filter((k) => !look[k]).map((k) => [k, stand[k]])) } : {}) };
  };
  // Enemies of the 3D scene the players see.
  const enemies = [];
  const rule = globalThis.foundry3dRules?.fallen;
  for (const t of scene.tokens) {
    const f = t.flags?.foundry3d;
    if (!f?.enemy || t.hidden || (f.scene || "") !== sceneTag) continue;
    const eh = (t.width * size) / 2;
    const hp = Number(t.actor?.system?.hp?.value ?? 0);
    enemies.push({
      id: t.id,
      name: t.name,
      type: f.type,
      x: (t.x + eh - originX) / size,
      z: (t.y + eh - originY) / size,
      y: (Number(t.elevation) || 0) / (scene.grid.distance || 1),
      rot: Number(f.rot) || 0,
      nn: Number(f.unknown) || 0, // names.js: its number while its name is hidden, whether it is shown, its kind's name
      ns: f.unknown && [30, 50].includes(t.displayName) ? 1 : 0,
      bn: t.actor?.name || "",
      model: typeof f.model === "string" ? f.model : "",
      lk: lookKey(t),
      dp: Number(t.disposition) || 0, // 1 friendly, 0 neutral, -1 hostile (travel.js)
      bh: typeof f.behave === "string" ? f.behave : "", // what it does by itself (behave.js)
      hp,
      maxHp: Number(t.actor?.system?.hp?.max ?? 0),
      // Actors without HP in this system (or with none set) never count as dead.
      // (The body of a player's character, bodies.js: dead by the rules, and its look has its height.)
      dead: f.body && (rule || !t.actor) ? !t.actor || rule({ actor: t.actor })?.state === "dead" : Number(t.actor?.system?.hp?.max ?? 0) > 0 && hp <= 0,
      ...(f.body ? { body: 1 } : {}),
      ...(f.drawn ? { dr: 1 } : {}), // its look came from its kind's list (looks.js)
      ...(f.body ? { h: 50 } : standOf(t)), // its height (ho: its own), and how it stands by its kind
      lt: lightOf(t, scene),
    });
    const { fx, mv } = effectsOf(t.actor);
    // (The dead are told apart, so theirs are written out; without the time left, or they would be told all the time.)
    if (fx) enemies.at(-1).fx = enemies.at(-1).dead ? fx.map((i) => ({ ...fxs[i], left: undefined })) : fx;
    if (mv !== undefined) enemies.at(-1).mv = mv;
  }
  return { players: out, enemies, fxs };
}

// Lights or douses the light on a token (Foundry's own token light settings).
// torch: { bright, dim } in grid squares and color, for a token without a light of
// its own. A light that isn't that torch is remembered in flag foundry3d.torch when
// doused. Returns the light as the clients get it (see lightOf), or null.
async function toggleTorch({ sceneId, tokenId, torch }) {
  const scene = game.scenes.get(sceneId);
  const t = scene?.tokens.get(tokenId);
  if (!t) throw new Error("Your token no longer exists in Foundry.");
  const per = Number(scene.grid.distance) || 1;
  const plain = { bright: torch.bright * per, dim: torch.dim * per, color: torch.color };
  const l = t.light || {};
  const color = typeof l.color === "string" ? l.color : l.color?.css || "";
  const now = { bright: Math.max(0, Number(l.bright) || 0), dim: Math.max(0, Number(l.dim) || 0), color: /^#[0-9a-f]{6}$/i.test(color) ? color : null };
  if (now.bright > 0 || now.dim > 0) {
    const same = now.bright === plain.bright && now.dim === plain.dim && String(now.color).toLowerCase() === plain.color.toLowerCase();
    await t.update({ "light.bright": 0, "light.dim": 0, "flags.foundry3d.torch": same ? null : now });
    return null;
  }
  const kept = t.getFlag("foundry3d", "torch");
  const next = kept && (Number(kept.bright) > 0 || Number(kept.dim) > 0) ? kept : plain;
  await t.update({ "light.bright": next.bright, "light.dim": next.dim, "light.color": next.color });
  const r2 = (v) => Math.round((v / per) * 100) / 100;
  const negative = t.light?.negative || Number(t.light?.luminosity) < 0 ? 1 : 0;
  return [r2(next.bright), r2(Math.max(next.bright, next.dim)), String(next.color || "#ffcc88").slice(1).toLowerCase(), negative];
}

// Who of these is down, by the game system's rules: [{ actorId } or { tokenId } (a creature)] ->
// [null or { state: "out" | "dead", title, text, after, seen, flow }]. seen: its player saw the end already.
// flow: a roll this fall still waits for. gone: its body isn't where the character is (bodies.js).
async function fallen({ sceneId, list }) {
  const rule = globalThis.foundry3dRules?.fallen;
  const bodies = new Set((game.scenes.get(sceneId)?.tokens || []).filter((t) => t.flags?.foundry3d?.body).map((t) => t.actorId));
  return Promise.all(list.map(async ({ actorId, tokenId }) => {
    const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
    const r = actor && rule ? await rule({ actor }) : null;
    const seen = !!actor?.getFlag("foundry3d", "deathSeen");
    if (seen && r?.state !== "dead") await actor.unsetFlag("foundry3d", "deathSeen").catch(() => {});
    const taken = !tokenId && !!actor?.getFlag("foundry3d", "bodyGone");
    if (taken && r?.state !== "dead") await actor.unsetFlag("foundry3d", "bodyGone").catch(() => {});
    return r && { gone: r.state === "dead" && !tokenId && (taken || bodies.has(actorId)), state: r.state, title: String(r.title || ""), text: String(r.text || ""), after: String(r.after || ""), seen, flow: r.flow || null };
  }));
}

async function deathSeen({ sceneId, actorId, tokenId }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  await actor?.setFlag("foundry3d", "deathSeen", true);
}

async function hideToken({ sceneId, tokenId }) {
  const token = game.scenes.get(sceneId)?.tokens.get(tokenId);
  if (token) await token.update({ hidden: true, "flags.foundry3d.player": null });
}

// ---------- The dice log ----------
// Set up once in the page. Every roll in Foundry's chat, whoever made it, goes to the
// bot (__f3dRoll) with its dice, and again when its message changes or is deleted.
// foundry3dRolls.job({ hidden, name }, run) runs something that rolls, one at a time, so
// each message gets the dice rolled for it (some systems' cards name only the total)
// and is whispered to the GMs when the roll is hidden. as: { author, speaker, whisper, blind }
// makes messages with dice those of somebody else (chat.js).
// What people write in Foundry's chat goes the same way (chat: 1).
async function installRolls() {
  const gms = () => game.users.filter((u) => u.isGM).map((u) => u.id);
  const keyOf = (r) => `${r.formula}|${r.result}|${r.total}`;
  const toText = (html) => {
    const lines = String(html || "").replace(/\s+/g, " ").replace(/<\/(div|p|li|tr|h\d|header|table)>|<br\s*\/?>/gi, "\n");
    return new DOMParser().parseFromString(lines, "text/html").body.textContent.split("\n").map((l) => l.replace(/\s+/g, " ").trim()).filter(Boolean).join("\n");
  };
  let last = Promise.resolve();
  const log = globalThis.foundry3dRolls = {
    now: null, // the job that is running
    toText,
    job(opts, run) {
      const mine = last.then(async () => {
        const now = log.now = { hidden: !!opts.hidden, name: opts.name || "", rolls: [], as: opts.as || null };
        let timer;
        try {
          return await Promise.race([run(), new Promise((_, no) => { timer = setTimeout(() => no(new Error("Foundry took too long for this roll.")), 18000); })]);
        } finally {
          clearTimeout(timer);
          if (log.now === now) log.now = null;
        }
      });
      last = mine.catch(() => {});
      return mine;
    },
    // A line without dice, such as an Omen that is spent.
    say(text, good) {
      window.__f3dRoll({ kept: 1, id: "say" + foundry.utils.randomID(), t: Date.now(), text: String(text), good: !!good, rolls: [], to: log.now?.hidden ? gms() : null });
    },
    // The creatures a chat message is about, for names.js: [[token id, name, its kind's name, number, name shown]].
    // The bot's messages keep it (flag c), for when a creature is gone.
    creatures(m) {
      if (m.flags?.foundry3d?.c) return m.flags.foundry3d.c;
      if (Date.now() - (log.tokensAt || 0) > 500) {
        log.tokensAt = Date.now();
        log.tokens = game.scenes.contents.flatMap((s) => s.tokens.filter((t) => t.flags?.foundry3d?.enemy && !t.flags.foundry3d.body));
        log.kinds = game.actors.filter((a) => a.getFlag("foundry3d", "enemyType") || a.getFlag("foundry3d", "sourceId") || a.getFlag("foundry3d", "npc"));
      }
      const text = [m.speaker?.alias, toText(m.flavor), toText(m.content), JSON.stringify(m.flags?.foundry3d?.roll || "")].join("\n");
      const as = (t) => [t.id, t.name, t.actor?.name || "", Number(t.flags.foundry3d.unknown) || 0, t.flags.foundry3d.unknown && [30, 50].includes(t.displayName) ? 1 : 0];
      const found = log.tokens.filter((t) => t.id === m.speaker?.token || (t.name && text.includes(t.name)));
      if (found.length) return found.map(as);
      // From before names could be hidden, and the creature is gone: "Skeleton Minion 2".
      const old = new Set(log.kinds.flatMap((a) => text.match(new RegExp(a.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "(?: \\d+)?", "g")) || []));
      return [...old].map((name) => ["gone " + name, name, name.replace(/ \d+$/, ""), 0, 0]);
    },
    // What the log shows of a chat message, or null.
    entry(m) {
      const own = m.flags?.foundry3d || {};
      const rolls = m.rolls || [];
      let card = own.roll || null;
      try { card ??= globalThis.foundry3dRules?.rollCard?.({ message: m, toText }) || null; } catch (e) { console.warn("rollCard failed", e); }
      const bot = m.author?.id === game.user.id;
      // What a person says: anything they typed, and whispers. (Cards without dice are left out.)
      const said = !card && !rolls.length && !bot && m.author && (Number(m.style) > 0 || m.whisper?.length > 0);
      if (!card && !rolls.length && !said) return null;
      const who = m.speaker?.actor || m.speaker?.token;
      const whisper = [...(m.whisper || [])];
      const secret = whisper.length > 0 || !!m.blind;
      const to = whisper.length ? whisper : gms();
      if (!m.blind && !bot && m.author) to.push(m.author.id); // whoever whispers sees it too
      const c = log.creatures(m);
      const its = c.find((o) => o[0] === m.speaker?.token); // (Foundry's alias is only the name of its kind)
      const short = (t) => (t.length > 500000 ? t.slice(0, 500000) + " ... (all of it is in Foundry)" : t); // the game reads at most 4 MB per message
      if (said) {
        const name = its?.[1] || m.speaker?.alias || m.author.name;
        const others = game.users.filter((u) => u.id !== game.user.id && u.id !== m.author.id && whisper.includes(u.id));
        const everyGm = others.some((u) => u.isGM) && gms().every((id) => id === game.user.id || id === m.author.id || whisper.includes(id));
        const emote = Number(m.style) === CONST.CHAT_MESSAGE_STYLES.EMOTE;
        const text = toText(m.content);
        return {
          id: m.id, t: Number(m.timestamp) || Date.now(), to: secret ? [...new Set(to)] : null, chat: 1, rolls: [],
          name, by: m.author.name.toLowerCase() === name.toLowerCase() ? "" : m.author.name,
          text: short(emote && text.startsWith(name + " ") ? text.slice(name.length + 1) : text), ...(emote ? { emote: 1 } : {}),
          ...(whisper.length ? { whisper: [...(everyGm ? ["the GM"] : []), ...others.filter((u) => !everyGm || !u.isGM).map((u) => u.name)] } : {}),
          ...(its ? { c: [its] } : {}),
        };
      }
      const flavor = its ? toText(m.flavor).replace(/ \(now -?\d+\/\d+\)/, "") : toText(m.flavor); // (no HP in lines of older versions)
      // Without a card: the message's own words, unless they are only the total.
      const words = card || rolls.some((r) => String(r.total) === toText(m.content)) ? [] : [flavor, ...toText(m.content).split("\n")].filter(Boolean);
      return {
        id: m.id, t: Number(m.timestamp) || Date.now(), to: secret ? [...new Set(to)] : null,
        name: own.by || its?.[1] || (who ? m.speaker.alias || game.actors.get(m.speaker.actor)?.name || m.alias : bot ? "" : m.author?.name) || "",
        what: (toText(card?.what) || words[0] || flavor).replace(/^./, (c) => c.toUpperCase()),
        vs: card?.vs || "", notes: card?.notes || [], text: short(card?.text || words.slice(1).join("\n")), dr: card?.dr ?? null, result: card?.result || "",
        good: typeof card?.good === "boolean" ? card.good : null,
        ...(c.length ? { c } : {}),
        rolls: (rolls.length ? rolls : (card?.rolls || []).map(() => null)).map((r, i) => {
          const more = (!rolls.length || card?.rolls?.length === rolls.length) && card?.rolls?.[i] || {};
          if (!r) return { d: [], ...more };
          const dice = r.dice || [];
          const sum = (d) => d.results.filter((x) => x.active !== false && !x.discarded).reduce((n, x) => n + x.result, 0);
          // What is added to the dice, if it is as simple as that.
          const plain = !/[*/(]/.test(r.formula) && dice.every((d) => d.total === undefined || d.total === sum(d));
          return { formula: r.formula, total: r.total, ...(plain ? { plus: Math.round((r.total - dice.reduce((n, d) => n + sum(d), 0)) * 100) / 100 } : {}),
            d: dice.flatMap((d) => d.results.map((x) => [d.faces, x.result, x.active === false || x.discarded ? 0 : 1])), ...more };
        }),
      };
    },
    // The newest ones, oldest first.
    history: (count) => game.messages.contents.slice(-count * 3).map((m) => log.entry(m)).filter(Boolean).slice(-count),
  };

  const evaluate = Roll.prototype.evaluate;
  Roll.prototype.evaluate = async function (...args) {
    const now = log.now;
    const out = await evaluate.apply(this, args);
    if (now) {
      const inner = this.terms.flatMap((t) => [t.roll, ...(t.rolls || [])]); // parts of this one
      now.rolls = now.rolls.filter((r) => !inner.includes(r));
      now.rolls.push(this);
    }
    return out;
  };
  Hooks.on("preCreateChatMessage", (m) => {
    const now = log.now;
    if (!now || (m.author && m.author.id !== game.user.id)) return;
    const change = {};
    const flags = {};
    const own = (m.rolls || []).map(keyOf);
    if (own.length) now.rolls = now.rolls.filter((r) => !own.includes(keyOf(r)));
    else if (now.rolls.length) change.rolls = now.rolls.splice(0).map((r) => JSON.stringify(r.toJSON()));
    if (now.name && !m.speaker?.actor) flags.by = now.name;
    if (now.hidden && !m.whisper?.length) {
      change.whisper = gms();
      flags.hidden = true;
    }
    const c = log.creatures(m);
    if (c.length) flags.c = c;
    const as = m.rolls?.length ? now.as : null;
    if (as) {
      Object.assign(change, { author: as.author, speaker: as.speaker, whisper: as.whisper, blind: as.blind });
      if (as.table) {
        const drawn = new DOMParser().parseFromString(m.content || "", "text/html").querySelector(".table-results");
        flags.roll = { what: as.table, text: toText(drawn ? drawn.innerHTML : m.content) };
      }
    }
    if (Object.keys(flags).length) change.flags = { foundry3d: flags };
    if (Object.keys(change).length) m.updateSource(change);
  });
  const report = (m) => {
    const e = log.entry(m);
    if (e) window.__f3dRoll(e);
  };
  Hooks.on("createChatMessage", report);
  Hooks.on("updateChatMessage", report);
  Hooks.on("deleteChatMessage", (m) => window.__f3dRoll({ id: m.id, gone: true }));
}

const rollHistory = ({ count }) => globalThis.foundry3dRolls.history(count);

// Shows a roll to everyone, or only to the GMs, in Foundry's chat as well.
async function rollShow({ id, hidden }) {
  const m = game.messages.get(id);
  if (!m) throw new Error("That roll is no longer in Foundry's chat.");
  await m.update({ whisper: hidden ? game.users.filter((u) => u.isGM).map((u) => u.id) : [], blind: false });
}

// Whether new rolls are hidden from the players, kept on the bot's own Foundry user.
async function rollsHidden({ hidden }) {
  if (typeof hidden === "boolean") await game.user.setFlag("foundry3d", "hideRolls", hidden);
  return !!game.user.getFlag("foundry3d", "hideRolls");
}

// Set up once in the page: foundry3dArea(actor, ability id) = { area, areaSet } of something they can do, or {}.
// area: { shape: "circle" | "cone" | "line", size, angle, width, self, walls } in squares, or null; areaSet = the GM set it.
// The GM's own goes before the rules module's ("area"). Both may be written like Foundry's own templates:
// { t: "circle" | "cone" | "ray", distance, angle, width, units: "ft" | "m" } (no units = squares).
async function installAreas(metres) {
  globalThis.foundry3dArea = (actor, ability) => {
    const itemId = String(ability).replace(/^\w*:/, "");
    const item = actor.items.get(itemId);
    const own = item ? item.getFlag?.("foundry3d", "area") : actor.getFlag?.("foundry3d", "areas." + String(ability).replace(/\W/g, "_"));
    const raw = own ?? globalThis.foundry3dRules?.area?.({ actor, itemId, ability }) ?? null;
    const shape = { circle: "circle", cone: "cone", line: "line", ray: "line" }[raw?.shape ?? raw?.t];
    const per = { ft: 0.3048 / metres, m: 1 / metres }[raw?.units] || 1;
    const size = Number(raw?.size ?? raw?.distance) * per;
    const area = shape && size > 0 ? { shape, size, self: shape !== "circle" || !!raw.self, walls: raw.walls !== false,
      ...(shape === "cone" ? { angle: Math.min(360, Number(raw.angle) || 53) } : {}), ...(shape === "line" ? { width: (Number(raw.width) || 0) * per || 1 } : {}) } : null;
    return { ...(area ? { area } : {}), ...(own !== undefined && own !== null ? { areaSet: true } : {}) };
  };
}

// Set up once in the page: foundry3dCards(actor, run) runs something of the game
// system's and returns what it posted in Foundry's chat, as { text, messages }.
async function installCards() {
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const toText = (html) => {
    const lines = String(html || "").replace(/\s+/g, " ").replace(/<\/(div|p|li|tr|h\d|header|table)>|<br\s*\/?>/gi, "\n");
    const doc = new DOMParser().parseFromString(lines, "text/html");
    return doc.body.textContent.split("\n").map((l) => l.replace(/\s+/g, " ").trim()).filter(Boolean).join("\n");
  };
  globalThis.foundry3dCards = async (actor, run) => {
    const messages = [];
    let started = 0;
    const mine = (m) => {
      const who = m.speaker?.actor; // none: a table the system drew from
      return m.author?.id === game.user.id && (!m.whisper?.length || m.flags?.foundry3d?.hidden) && (!who || !actor || who === actor.id);
    };
    const pre = Hooks.on("preCreateChatMessage", (m) => { if (mine(m)) started++; });
    const hook = Hooks.on("createChatMessage", (m) => { if (mine(m)) messages.push(m); });
    const dice3d = game.dice3d; // Dice So Nice can stall the bot's page: off for this
    if (dice3d) game.dice3d = undefined;
    try {
      await run();
      // The system doesn't wait for its own messages, so they can come a moment later.
      for (let i = 0; i < 30 && messages.length < Math.max(started, 1); i++) await wait(50);
      await wait(150);
    } finally {
      Hooks.off("preCreateChatMessage", pre);
      Hooks.off("createChatMessage", hook);
      if (dice3d) game.dice3d = dice3d;
    }
    return { text: messages.map((m) => toText(m.content)).filter(Boolean).join("\n").slice(0, 800), messages };
  };
}

async function rollAbility({ actorId, sceneId, tokenId, ability, light }) {
  if (light && typeof light === "object") {
    try { Hooks.callAll("foundry3d.lightCheck", "abilityTest", light); } catch (e) { console.warn("foundry3d.lightCheck hook failed", e); }
  }
  // Abilities the GM added in the system's settings are tested the system's way too.
  const custom = game.settings.settings.has("morkborg.additionalAbilities") &&
    String(game.settings.get("morkborg", "additionalAbilities") || "").split(",").map((n) => n.trim().toLowerCase()).filter(Boolean).includes(ability);
  const allowed = ["strength", "agility", "presence", "toughness"];
  if (!allowed.includes(ability) && !custom) throw new Error("Unknown ability: " + ability);
  // A possessed enemy is an unlinked token: its own copy of the actor.
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");

  // Use the Mörk Borg system's own ability test when it is there.
  const fnName = custom ? "testCustomAbility" : "test" + ability[0].toUpperCase() + ability.slice(1);
  if (typeof game.exporter?.[fnName] === "function") {
    const { text, messages } = await globalThis.foundry3dCards(actor, () => game.exporter[fnName](actor, ability));
    if (messages[0] && light) await messages[0].setFlag("foundry3d", "light", light).catch(() => {});
    return { ability, total: null, formula: "1d20 + " + ability, text, usedSystem: true };
  }

  // Fallback: same formula the system uses, posted to chat.
  const roll = new Roll(`1d20+@abilities.${ability}.value`, actor.getRollData());
  await roll.evaluate();
  await roll.toMessage({
    speaker: ChatMessage.getSpeaker({ actor }),
    flavor: "Test " + ability,
    flags: light ? { foundry3d: { light } } : {},
  });
  return { ability, total: roll.total, formula: roll.formula, usedSystem: false };
}

// Who a Foundry user is: Gamemaster users get the DM layer.
// The character a player joins with, { actorId: "" } = none, so they make or choose one first:
// Foundry's own "assigned character" (set when a player makes or picks one in the 3D client, or by
// the GM in Foundry); else the one named like their user, ignoring capitals; else the first of were
// (those they had in the scene) they still own. Ownership 0: the GM took it back.
// blank: the empty character older versions made by themselves for a player who had none. While
// nobody has touched it, it counts as none; it stays in Foundry, only its token is hidden.
async function ownCharacter({ userId, rules, sceneId, were = [] }) {
  const user = game.users.get(userId);
  if (!user) throw new Error("Unknown Foundry user.");
  const r = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) };
  const types = (globalThis.Actor?.TYPES || Object.keys(game.documentTypes?.Actor || {})).filter((t) => t !== "base");
  const named = [r.playerType || "character", ...(r.playerTypes || [])].filter((t) => types.includes(t));
  const playable = named.length ? named : types.slice(0, 1);
  const own = (a) => Number(a.ownership?.[userId] ?? -1);
  const text = (o) => JSON.stringify(o, (_k, v) => (v && typeof v === "object" && !Array.isArray(v) ? Object.fromEntries(Object.entries(v).sort(([a], [b]) => (a < b ? -1 : 1))) : v));
  const untouched = (a) => {
    if (own(a) >= 0 || a.effects.size) return false; // given to them on purpose
    // What the game system itself puts on every new character came at the same moment.
    const born = Number(a._stats?.createdTime);
    for (const i of a.items) {
      const at = Number(i._stats?.createdTime);
      if (!(Math.abs(at - born) < 10000) || Number(i._stats?.modifiedTime ?? at) - at > 1000) return false;
    }
    for (const [scope, f] of Object.entries(a.flags || {})) {
      if (Object.keys(f || {}).some((k) => scope !== "foundry3d" || !["checkpoint", "deathSeen", "grave"].includes(k))) return false;
    }
    const now = a.toObject(), fresh = new a.constructor({ name: a.name, type: a.type }).toObject();
    return now.img === fresh.img && text(now.system) === text(fresh.system);
  };
  const told = (a) => ({ actorId: a.id, name: a.name, type: a.type, blank: "" });
  if (user.character && own(user.character) !== 0) return told(user.character);
  const mine = game.actors.filter((a) => playable.includes(a.type) && !["npc", "enemyType", "sourceId", "draft"].some((k) => a.getFlag("foundry3d", k)));
  const lower = String(user.name || "").trim().toLowerCase();
  const same = mine.filter((a) => a.name.toLowerCase() === lower && own(a) !== 0);
  const blank = same.find(untouched);
  const actor = same.find((a) => a !== blank) || were.map((id) => mine.find((a) => a.id === id)).find((a) => a && a !== blank && own(a) >= 3);
  if (blank) {
    for (const t of game.scenes.get(sceneId)?.tokens || []) {
      if (t.actorId === blank.id && t.flags?.foundry3d?.player === userId && !t.hidden) await t.update({ hidden: true });
    }
  }
  return { ...(actor ? told(actor) : { actorId: "", name: "", type: "" }), blank: blank?.id || "" };
}

// Foundry's own "assigned character" of a player.
async function assignCharacter({ userId, id }) {
  await game.users.get(userId).update({ character: id });
}

async function userInfo({ userId }) {
  const user = game.users.get(userId);
  if (!user) throw new Error("Unknown Foundry user.");
  // Full Gamemasters only (role 4), matching the client's "(DM)" mark; Assistant GMs keep playing.
  return { name: user.name, isGM: user.role >= CONST.USER_ROLES.GAMEMASTER, color: String(user.color?.css || user.color || "") };
}

// Scenes live in this world's folder in Foundry's data folder, which the Foundry
// server also serves for download at its own address.
async function listScenes() {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const dir = `worlds/${game.world.id}/foundry3d-scenes`;
  try {
    const r = await FP.browse("data", dir);
    // Scenes deleted with File > Delete scene are marked on their journal entry.
    const gone = new Set(game.journal.filter((j) => j.getFlag("foundry3d", "deleted")).map((j) => j.getFlag("foundry3d", "logicFor")));
    return (r?.files || [])
      .map((f) => decodeURIComponent(String(f).split("/").pop()))
      .filter((n) => n.toLowerCase().endsWith(".json"))
      .map((n) => n.slice(0, -5))
      .filter((n) => /^[A-Za-z0-9_-]{1,120}$/.test(n)) // only names the bot can load back
      .filter((n) => !gone.has(n))
      .sort((a, b) => a.localeCompare(b));
  } catch {
    return []; // folder not made yet: no scenes saved
  }
}

// Custom textures: image files the host puts in Foundry's data folder under
// foundry3d-textures/ (by hand, or with Foundry's own file browser, Upload).
async function listTextures() {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  try {
    const r = await FP.browse("data", "foundry3d-textures");
    return (r?.files || [])
      .map((f) => { const n = String(f).split("/").pop(); try { return decodeURIComponent(n); } catch { return n; } })
      .filter((n) => /^[^/\\:*?"<>|]+\.(png|jpe?g|webp)$/i.test(n) && !n.includes(".."))
      .sort((a, b) => a.localeCompare(b));
  } catch {
    return []; // no folder yet
  }
}

// The sound files the GM sent from this game: their paths in Foundry's data folder.
async function listSounds() {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  try {
    const r = await FP.browse("data", "foundry3d-sounds");
    return (r?.files || []).map((f) => { const n = String(f).split("/").pop(); try { return "foundry3d-sounds/" + decodeURIComponent(n); } catch { return "foundry3d-sounds/" + n; } })
      .filter((n) => /\.(ogg|mp3|wav)$/i.test(n)).sort((a, b) => a.localeCompare(b));
  } catch {
    return []; // no folder yet
  }
}

// The sound files in these folders of Foundry's data folder, and the folders in them. Not in
// the game's own folders for other things; those of systems and modules come last.
async function browseSounds(folders) {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const plain = (p) => { try { return decodeURIComponent(p); } catch { return p; } };
  const out = { files: [], dirs: [] };
  await Promise.all(folders.map(async (dir) => {
    const r = await FP.browse("data", dir).catch(() => null);
    out.files.push(...(r?.files || []).map((f) => plain(String(f))).filter((f) => /\.(ogg|mp3|wav)$/i.test(f)));
    out.dirs.push(...(r?.dirs || []).map((d) => plain(String(d))).filter((d) => !/^foundry3d-(?!sounds)/.test(d)));
  }));
  const late = (d) => (/^(modules|systems)(\/|$)/.test(d) ? 1 : 0);
  out.dirs.sort((a, b) => late(a) - late(b));
  return out;
}

// Imported character models: rigged GLB files in Foundry's data folder under
// foundry3d-models/<id>.glb (shared by all worlds; the id is the file's hash, so
// the same file is never stored twice).
async function saveModel({ id, base64 }) {
  if (!/^[0-9a-f]{16}$/.test(id)) throw new Error("Bad model id.");
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const dir = "foundry3d-models";
  try {
    const r = await FP.browse("data", dir);
    if ((r?.files || []).some((f) => String(f).endsWith("/" + id + ".glb"))) return true; // already there
  } catch {
    await FP.createDirectory("data", dir).catch(() => {});
  }
  const bin = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  const file = new File([bin], id + ".glb", { type: "model/gltf-binary" });
  const r = await FP.upload("data", dir, file, {}, { notify: false });
  if (!r?.path) throw new Error("Foundry refused to save the model" + (r?.message ? ": " + r.message : "."));
  return true;
}

// Eye heights of 3D models ({model key: height}, bot.js eyesOf): foundry3d-models/eyes.json.
async function loadEyes() {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  try {
    const r = await FP.browse("data", "foundry3d-models");
    if (!(r?.files || []).some((f) => String(f).endsWith("/eyes.json"))) return {}; // none saved yet
  } catch (e) {
    // No folder yet, or Foundry didn't answer: then an empty list would wipe the saved one.
    const root = await FP.browse("data", "");
    if ((root?.dirs || []).some((d) => String(d).split("/").pop() === "foundry3d-models")) throw e;
    return {};
  }
  const res = await fetch(foundry.utils.getRoute("foundry3d-models/eyes.json") + "?t=" + Date.now(), { cache: "no-store" });
  if (!res.ok) throw new Error("The saved eye heights could not be read.");
  return await res.json();
}

async function saveEyes({ eyes }) {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const dir = "foundry3d-models";
  try {
    await FP.browse("data", dir);
  } catch {
    await FP.createDirectory("data", dir).catch(() => {});
  }
  const file = new File([JSON.stringify(eyes)], "eyes.json", { type: "application/json" });
  const r = await FP.upload("data", dir, file, {}, { notify: false });
  if (!r?.path) throw new Error("Foundry refused to save the eye height" + (r?.message ? ": " + r.message : "."));
  return true;
}

// Pictures and sounds the DM picked on their own computer (asset-chunk in
// bot.js): saved in foundry3d-textures/ or foundry3d-sounds/, served to everyone.
async function saveAsset({ folder, name, base64, mime }) {
  if (!/^foundry3d-(textures|sounds|handouts|splash|pictures\/[A-Za-z0-9]{1,32})$/.test(folder)) throw new Error("Bad folder.");
  if (!/^[^/\\:*?"<>|]+\.(png|jpe?g|webp|ogg|mp3|wav)$/i.test(name) || name.includes("..")) throw new Error("Bad file name.");
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  let there = [];
  try {
    there = ((await FP.browse("data", folder))?.files || []).map((f) => { const n = String(f).split("/").pop(); try { return decodeURIComponent(n).toLowerCase(); } catch { return n.toLowerCase(); } });
  } catch {
    if (folder.includes("/")) await FP.createDirectory("data", folder.split("/")[0]).catch(() => {});
    await FP.createDirectory("data", folder).catch(() => {});
  }
  const bin = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  // Another sound, handout or log-in picture of the same name stays: this one gets a number. The same one isn't stored twice.
  for (let n = 2, plain = name; ["foundry3d-sounds", "foundry3d-handouts", "foundry3d-splash"].includes(folder) && there.includes(name.toLowerCase()); n++) {
    const old = await fetch(foundry.utils.getRoute(folder + "/" + encodeURIComponent(name)), { cache: "no-store" }).then((a) => (a.ok ? a.arrayBuffer() : null)).catch(() => null);
    const was = old && new Uint8Array(old);
    if (was && was.length === bin.length && was.every((b, i) => b === bin[i])) return folder + "/" + name;
    name = plain.replace(/(\.\w+)$/, `-${n}$1`);
  }
  const file = new File([bin], name, { type: mime });
  const r = await FP.upload("data", folder, file, {}, { notify: false });
  if (!r?.path) throw new Error("Foundry refused to save the file" + (r?.message ? ": " + r.message : "."));
  return folder + "/" + name;
}

// The picture behind the log-in screens (client/splash.gd): picture = the GM's own ("" = none), system =
// the rules module's; what isn't given stays. Whoever isn't logged in yet reads it from
// foundry3d-splash/<world id>.json. Returns { picture, usual }: usual = what shows without the GM's.
async function splash({ picture, system }) {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const was = game.user.getFlag("foundry3d", "splash") || {};
  const now = { picture: picture ?? was.picture ?? "", system: system ?? was.system ?? "" };
  const text = JSON.stringify({ v: 1, ...now });
  const name = game.world.id + ".json";
  const old = await fetch(foundry.utils.getRoute("foundry3d-splash/" + encodeURIComponent(name)) + "?t=" + Date.now(), { cache: "no-store" }).then((r) => (r.ok ? r.text() : "")).catch(() => "");
  if (old !== text) {
    await FP.createDirectory("data", "foundry3d-splash").catch(() => {}); // fails harmlessly if it exists
    const r = await FP.upload("data", "foundry3d-splash", new File([text], name, { type: "application/json" }), {}, { notify: false });
    if (!r?.path) throw new Error("Foundry refused to save it" + (r?.message ? ": " + r.message : "."));
  }
  if (was.picture !== now.picture || was.system !== now.system) await game.user.setFlag("foundry3d", "splash", now);
  return { picture: now.picture, usual: game.world.background || now.system };
}

// Pictures for flat characters (client/pictures.gd): [{ p: path, n: name, d: 1 for a folder }].
// source "uploads": this user's (all: everybody's, their own first), "actors": what the
// world's actors and their tokens look like, "folder": what is in dir.
async function listPictures({ source, dir, user, all }) {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const plain = (p) => {
    try {
      return decodeURIComponent(String(p));
    } catch {
      return String(p); // (a name with a % of its own)
    }
  };
  const named = (p) => {
    const path = plain(p);
    return { p: path, n: path.split("/").pop() };
  };
  const short = (e) => ({ p: e.p, n: e.n.replace(/\.\w+$/, "") });
  const byName = (a, b) => a.n.localeCompare(b.n, undefined, { numeric: true });
  if (source === "folder") {
    const r = await FP.browse("data", dir);
    return [...(r?.dirs || []).map((d) => ({ ...named(d), d: 1 })).sort(byName), ...(r?.files || []).map(named).map(short).sort(byName)];
  }
  if (source === "actors") {
    const out = new Map();
    for (const a of game.actors) {
      for (const img of [a.img, a.prototypeToken?.texture?.src]) {
        if (typeof img === "string" && img && !img.includes("*") && !out.has(img)) out.set(img, { p: plain(img), n: a.name });
      }
    }
    return [...out.values()].sort(byName);
  }
  const root = "foundry3d-pictures";
  const whose = [user];
  if (all) {
    const r = await FP.browse("data", root).catch(() => null); // (no folder yet)
    for (const d of r?.dirs || []) if (named(d).n !== user) whose.push(named(d).n);
  }
  const out = [];
  for (const id of whose) {
    const r = await FP.browse("data", root + "/" + id).catch(() => null);
    const who = id === user ? "" : " (" + (game.users.get(id)?.name || "?") + ")";
    out.push(...(r?.files || []).map(named).map((e) => ({ p: e.p, n: e.n.replace(/(-[0-9a-f]{8})?\.\w+$/, "") + who })).sort(byName));
  }
  return out;
}

// One asset library file (library.js) into the shared folder foundry3d-library/
// (all worlds). dirs: folders to make first (each level, outermost first).
async function uploadLibraryFile({ dirs, dir, name, base64, mime }) {
  if (!dir.startsWith("foundry3d-library") || dir.includes("..") || name.includes("/") || name.includes("..")) throw new Error("Bad path.");
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  for (const d of dirs) await FP.createDirectory("data", d).catch(() => {}); // fails harmlessly if it exists
  const bin = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  const file = new File([bin], name, { type: mime });
  const r = await FP.upload("data", dir, file, {}, { notify: false });
  if (!r?.path) throw new Error("Foundry refused the file" + (r?.message ? ": " + r.message : "."));
  return r.path;
}

async function saveScene({ fileName, json }) {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const dir = `worlds/${game.world.id}/foundry3d-scenes`;
  await FP.createDirectory("data", dir).catch(() => {}); // fails harmlessly if it exists
  const file = new File([json], fileName + ".json", { type: "application/json" });
  const r = await FP.upload("data", dir, file, {}, { notify: false });
  if (!r?.path) {
    throw new Error("Foundry refused to save the scene" + (r?.message ? ": " + r.message : "."));
  }
  return true;
}

async function loadScene({ fileName }) {
  const route = foundry.utils.getRoute(`worlds/${game.world.id}/foundry3d-scenes/${fileName}.json`);
  const res = await fetch(route + "?t=" + Date.now(), { cache: "no-store" });
  if (!res.ok) throw new Error("Scene '" + fileName + "' was not found in Foundry.");
  return await res.json();
}

// Where Foundry serves a scene file, relative to its address (no leading slash).
async function scenePath({ fileName }) {
  return `worlds/${game.world.id}/foundry3d-scenes/${fileName}.json`;
}

// ---------- Sync scene ----------

// The blank scene that holds every token (players and enemies), created if missing.
async function syncScene({ sceneName }) {
  let scene = game.scenes.find((s) => s.name === sceneName);
  if (!scene) {
    scene = await Scene.create({
      name: sceneName,
      width: 10000,
      height: 10000,
      padding: 0,
      grid: { size: 100 },
    });
  }
  return scene.id;
}

// ---------- Enemies ----------
// Each enemy kind is one Mörk Borg "creature" actor (in the "3D Enemies" folder,
// created from the bot's defaults if missing; edit it in Foundry to change the
// stats of new enemies). Every placed enemy is an unlinked token of that actor on
// the sync scene, so each has its own HP. Token flags: foundry3d.enemy = true,
// .type (kind id), .scene (the 3D scene it belongs to) and .rot (facing).

// The actors of the game's own creature kinds, made the first time they are needed.
async function kindActors({ types }) {
  let folder = game.folders.find((f) => f.type === "Actor" && f.name === "3D Enemies");
  for (const [kind, def] of Object.entries(types)) {
    if (game.actors.find((a) => a.type === "creature" && a.getFlag("foundry3d", "enemyType") === kind)) continue;
    if (!folder) folder = await Folder.create({ name: "3D Enemies", type: "Actor" });
    await Actor.create({
      name: def.name,
      type: "creature",
      folder: folder.id,
      flags: { foundry3d: { enemyType: kind } },
      system: { hp: { value: def.hp, max: def.hp }, armor: def.armor, attack: def.attack, morale: def.morale },
    });
  }
}

async function enemyPlace({ sceneId, list, types }) {
  const scene = game.scenes.get(sceneId);
  if (!scene) throw new Error("The sync scene is missing in Foundry.");
  const size = scene.grid.size;
  const d = scene.dimensions;
  const originX = d.sceneX + d.sceneWidth / 2;
  const originY = d.sceneY + d.sceneHeight / 2;

  // Highest number used so far for each kind, so names stay unique.
  const used = {};
  for (const t of scene.tokens) {
    const f = t.flags?.foundry3d;
    if (!f?.enemy) continue;
    const m = /(\d+)$/.exec(t.name || "");
    if (m) used[f.type] = Math.max(used[f.type] || 0, Number(m[1]));
  }

  // Names start hidden (startNames below); numbers for "Unknown creature 2", per 3D scene.
  const unknown = {};
  for (const t of scene.tokens) {
    const f = t.flags?.foundry3d;
    if (f?.enemy) unknown[f.scene || ""] = Math.max(unknown[f.scene || ""] || 0, Number(f.unknown) || 0);
  }

  const docs = [];
  for (const e of list) {
    // "actor:<id>": a creature the DM pulled from the Foundry content browser.
    const ref = /^actor:([A-Za-z0-9]{16})$/.exec(e.type);
    const def = types[e.type];
    if (!def && !ref) throw new Error("Unknown enemy kind: " + e.type);
    const actor = ref
      ? game.actors.get(ref[1])
      : game.actors.find((a) => a.type === "creature" && a.getFlag("foundry3d", "enemyType") === e.type); // (kindActors made it)
    if (!actor) throw new Error("That creature is no longer in Foundry.");
    used[e.type] = (used[e.type] || 0) + 1;
    const td = await actor.getTokenDocument({
      name: actor.name + " " + used[e.type],
      actorLink: false,
      hidden: false,
      displayName: 20,
      flags: { foundry3d: { enemy: true, unknown: (unknown[e.scene || ""] = (unknown[e.scene || ""] || 0) + 1), type: e.type, scene: e.scene, rot: e.rot, model: e.model || "", look: e.look || "", ...(e.behave ? { behave: e.behave } : {}), ...(e.spawned ? { spawned: true } : {}), ...(e.drawn ? { drawn: true, from: e.from } : {}), ...(e.own?.length ? { own: e.own } : {}), ...(e.tall ? { tall: true } : {}) } },
    });
    // Attitude the GM picked (else the actor's own token setting). Any actor may
    // be placed, a player's character too: the token is an unlinked copy.
    const D = CONST.TOKEN_DISPOSITIONS;
    const disp = { enemy: D.HOSTILE, neutral: D.NEUTRAL, friendly: D.FRIENDLY }[e.attitude];
    if (disp !== undefined) td.updateSource({ disposition: disp });
    const obj = td.toObject();
    // Token x/y is its top-left corner; centre it on the square (big tokens too).
    const half = ((obj.width || 1) * size) / 2;
    obj.x = Math.round(originX + e.x * size - half);
    obj.y = Math.round(originY + e.z * size - half);
    if (Number.isFinite(e.y)) obj.elevation = Math.round(e.y * (scene.grid.distance || 1) * 100) / 100;
    docs.push(obj);
  }
  const created = await scene.createEmbeddedDocuments("Token", docs);
  // Its height, if it comes with one (a look's, or that of the one it is a copy of).
  for (const [i, t] of created.entries()) {
    const h = list[i].h;
    if (h && (Number(t.actor?.getFlag("foundry3d", "height")) || 50) !== h) await t.actor?.update({ "flags.foundry3d.height": h });
  }
  return created.map((t) => t.id);
}

// Whether players see a creature's name is its token's own "Display Name" in Foundry, so both
// always say the same: 30 / 50 (hovered / always, for everyone) = shown, all else = hidden (here
// 20: its owner, when hovered). Flag foundry3d.unknown, its number while it is hidden, also says
// that this was decided here: whatever a creature without it had in Foundry, it starts hidden.
async function startNames({ sceneId }) {
  const scene = game.scenes.get(sceneId);
  const last = {}, updates = [];
  const mine = scene.tokens.filter((t) => t.flags?.foundry3d?.enemy && !t.flags.foundry3d.body);
  for (const t of mine) last[t.flags.foundry3d.scene || ""] = Math.max(last[t.flags.foundry3d.scene || ""] || 0, Number(t.flags.foundry3d.unknown) || 0);
  for (const t of mine) {
    if (t.flags.foundry3d.unknown) continue;
    const tag = t.flags.foundry3d.scene || "";
    updates.push({ _id: t.id, "flags.foundry3d.unknown": ++last[tag], ...([30, 50].includes(t.displayName) ? { displayName: 20 } : {}) });
  }
  if (updates.length) await scene.updateEmbeddedDocuments("Token", updates);
}

// ids null: every creature of the 3D scene.
async function showNames({ sceneId, ids, sceneTag, on }) {
  const scene = game.scenes.get(sceneId);
  const updates = scene.tokens
    .filter((t) => t.flags?.foundry3d?.enemy && !t.flags.foundry3d.body && (ids ? ids.includes(t.id) : (t.flags.foundry3d.scene || "") === sceneTag))
    .filter((t) => [30, 50].includes(t.displayName) !== on || !t.flags.foundry3d.unknown)
    .map((t) => ({ _id: t.id, displayName: on ? 30 : 20, ...(t.flags.foundry3d.unknown ? {} : { "flags.foundry3d.unknown": 1 }) }));
  if (updates.length) await scene.updateEmbeddedDocuments("Token", updates);
}

async function enemyMove({ sceneId, id, x, z, rot, y }) {
  const scene = game.scenes.get(sceneId);
  const t = scene?.tokens.get(id);
  if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
  const size = scene.grid.size;
  const half = (t.width * size) / 2;
  const d = scene.dimensions;
  await t.update({
    x: Math.round(d.sceneX + d.sceneWidth / 2 + x * size - half),
    y: Math.round(d.sceneY + d.sceneHeight / 2 + z * size - half),
    "flags.foundry3d.rot": rot,
    ...(Number.isFinite(y) ? { elevation: Math.round(y * (scene.grid.distance || 1) * 100) / 100 } : {}),
  });
  return t.flags.foundry3d.scene || ""; // the 3D scene it belongs to
}

// What creatures do by themselves (behave.js), as JSON.
async function behaveSet({ sceneId, list }) {
  const scene = game.scenes.get(sceneId);
  const updates = list.filter(({ id }) => scene.tokens.get(id)?.flags?.foundry3d?.enemy).map(({ id, behave }) => ({ _id: id, "flags.foundry3d.behave": behave }));
  if (updates.length) await scene.updateEmbeddedDocuments("Token", updates);
}

// Several creatures in one write. Returns the ids of those that no longer exist.
async function enemiesMove({ sceneId, list }) {
  const scene = game.scenes.get(sceneId);
  const d = scene.dimensions, size = scene.grid.size;
  const gone = [], updates = [];
  for (const { id, x, z, y, rot } of list) {
    const t = scene.tokens.get(id);
    if (!t || !t.flags?.foundry3d?.enemy) { gone.push(id); continue; }
    const half = (t.width * size) / 2;
    updates.push({
      _id: id,
      x: Math.round(d.sceneX + d.sceneWidth / 2 + x * size - half),
      y: Math.round(d.sceneY + d.sceneHeight / 2 + z * size - half),
      elevation: Math.round(y * (scene.grid.distance || 1) * 100) / 100,
      "flags.foundry3d.rot": rot,
    });
  }
  if (updates.length) await scene.updateEmbeddedDocuments("Token", updates);
  return gone;
}

async function possessInfo({ sceneId, tokenId }) {
  // "Play as": a token the GM takes over. Its own actor (an unlinked enemy has
  // its own copy), with the same character fields a joining player gets.
  const lightOf = (tk, sc) => {
    const per = Number(sc?.grid?.distance) || 1;
    const l = tk?.light || {};
    const b = Math.max(0, Number(l.bright) || 0) / per;
    const d = Math.max(0, Number(l.dim) || 0) / per;
    if (b <= 0 && d <= 0) return null;
    const raw = typeof l.color === "string" ? l.color : l.color?.css || "";
    const c = raw.replace("#", "").toLowerCase();
    return [Math.round(b * 100) / 100, Math.round(Math.max(b, d) * 100) / 100, /^[0-9a-f]{6}$/.test(c) ? c : "ffcc88", l.negative || Number(l.luminosity) < 0 ? 1 : 0];
  };
  const scene = game.scenes.get(sceneId);
  const t = scene?.tokens.get(tokenId);
  const actor = t?.actor;
  if (!actor) throw new Error("That token no longer exists.");
  const abilities = {};
  for (const key of ["strength", "agility", "presence", "toughness"]) {
    abilities[key] = Number(actor.system?.abilities?.[key]?.value ?? 0);
  }
  const ws = actor.items.filter((i) => i.type === "weapon");
  const w = ws.find((i) => i.system?.equipped) || ws[0];
  return {
    actorId: t.actorId,
    character: {
      name: t.name,
      weapon: { name: w ? w.name : "Fists", ranged: w?.system?.weaponType === "ranged" },
      hp: Number(actor.system?.hp?.value ?? 0),
      maxHp: Number(actor.system?.hp?.max ?? 0),
      abilities,
    },
    light: lightOf(t, scene),
  };
}

async function enemyDelete({ sceneId, ids, sceneTag }) {
  const scene = game.scenes.get(sceneId);
  if (!scene) return 0;
  // ids = null: every enemy of the given 3D scene.
  const del = scene.tokens
    .filter((t) => t.flags?.foundry3d?.enemy)
    .filter((t) => (ids ? ids.includes(t.id) : (t.flags.foundry3d.scene || "") === sceneTag));
  // A player's body that was taken away doesn't turn up again where its player is.
  const isDead = (a) => globalThis.foundry3dRules?.fallen?.({ actor: a })?.state === "dead";
  for (const t of del) if (t.flags.foundry3d.body && t.actor && isDead(t.actor)) await t.actor.setFlag("foundry3d", "bodyGone", true);
  if (del.length) await scene.deleteEmbeddedDocuments("Token", del.map((t) => t.id));
  return del.length;
}

// The creatures in a 3D scene that trigger scripts made (SPAWN).
async function spawnedEnemies({ sceneId, sceneTag }) {
  return game.scenes.get(sceneId).tokens
    .filter((t) => t.flags?.foundry3d?.enemy && t.flags.foundry3d.spawned && (t.flags.foundry3d.scene || "") === sceneTag)
    .map((t) => t.id);
}

// Add (or with a negative delta, take) HP, never above the maximum or below 0.
async function enemyAdjustHp({ sceneId, id, delta }) {
  const scene = game.scenes.get(sceneId);
  const t = scene?.tokens.get(id);
  if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
  const max = Number(t.actor?.system?.hp?.max ?? 0);
  const hp = Number(t.actor?.system?.hp?.value ?? 0);
  const value = Math.max(0, Math.min(hp + Number(delta), Math.max(max, hp)));
  await t.actor.update({ "system.hp.value": value });
  return { id, hp: value, maxHp: max, dead: value <= 0 };
}

async function actorAdjustHp({ actorId, delta }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const hp = Number(actor.system?.hp?.value ?? 0);
  const max = Number(actor.system?.hp?.max ?? hp);
  await actor.update({ "system.hp.value": Math.min(hp + Number(delta), Math.max(max, hp)) });
}

// What the DM's enemy panel shows: the creature's Mörk Borg stats.
async function enemySheet({ sceneId, id }) {
  const t = game.scenes.get(sceneId)?.tokens.get(id);
  if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
  const sys = t.actor?.system || {};
  const strip = (h) => String(h || "").replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim().slice(0, 400);
  return {
    id, name: t.name, hp: Number(sys.hp?.value ?? 0), maxHp: Number(sys.hp?.max ?? 0),
    armor: String(sys.armor || ""), attack: String(sys.attack || ""), morale: String(sys.morale ?? ""),
    held: (t.actor?.items.contents || []).filter((i) => i.system?.equipped).map((i) => i.name).join(", "),
    special: strip(sys.special), description: strip(sys.description),
  };
}

// Runs one of the system's rules (systems/<id>/rules.js) for the GM: on a creature
// (sceneId + id), on a fight (combatId), or on nothing in particular.
async function runRule({ rule, sceneId, id, combatId }) {
  const run = globalThis.foundry3dRules?.[rule];
  if (!run) throw new Error("There is no such rule for this game system.");
  let actor = null;
  if (id) {
    const t = game.scenes.get(sceneId)?.tokens.get(id);
    if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
    actor = t.actor;
  }
  return run({ actor, combat: combatId ? game.combats.get(combatId) : null });
}

async function enemySetHp({ sceneId, id, hp, max: most = null }) {
  const scene = game.scenes.get(sceneId);
  const t = scene?.tokens.get(id);
  if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
  const max = most === null ? Number(t.actor?.system?.hp?.max ?? hp) : Math.max(0, Math.round(most));
  const value = Math.max(0, Math.round(hp === null ? Number(t.actor?.system?.hp?.value ?? 0) : hp));
  await t.actor.update({ "system.hp.value": value, ...(most === null ? {} : { "system.hp.max": max }) });
  return { id, hp: value, maxHp: max, dead: value <= 0 };
}

// Height 1-100 (50 = normal) for one enemy token: an unlinked token keeps it in its own
// actor data, so each placed enemy can differ. System-agnostic flag foundry3d.height.
// An NPC's / enemy's own character look (client/character_parts.gd format, JSON
// text in token flag foundry3d.look; "" = its model as chosen when placed).
// Positions carry only a short key of it (lk); clients ask for the look itself.
// (Each function runs inside the Foundry page, so the key helper is repeated in both.)

// look = JSON text or ""; h = its height (null: as it is), kept where Selection has it. from = the
// entry of its kind's list it is now (looks.js); without it, the GM's own choice. own: looks.js too.
async function enemySetLook({ sceneId, id, look, h = null, own = null, from = "" }) {
  const t = game.scenes.get(sceneId)?.tokens.get(id);
  if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
  if (t.flags.foundry3d.body) {
    // A player's body: its actor is the player's, so the height stays in the look.
    if (look && h !== null) look = JSON.stringify({ ...JSON.parse(look), height: h });
    h = null;
    own = null;
  }
  own ??= (t.flags.foundry3d.own || []).filter((k) => k === "height"); // (back to its model: the height stays)
  await t.update({ "flags.foundry3d.look": look, "flags.foundry3d.own": own, ...(h === null ? {} : { "flags.foundry3d.tall": false }), "flags.foundry3d.drawn": !!from, ...(from ? { "flags.foundry3d.from": from } : {}) });
  if (h !== null && (Number(t.actor?.getFlag("foundry3d", "height")) || 50) !== h) await t.actor.update({ "flags.foundry3d.height": h });
  return true;
}

async function enemyLooks({ sceneId, ids }) {
  // (in getPositions and enemyLooks alike) Placed as a flat picture = a look of its own;
  // the key of a flat one follows its avatar.
  const lookKey = (t) => {
    const f = t.flags.foundry3d;
    let text = f.look || (f.model === "flat" ? '{"flat":1}' : "");
    if (typeof text !== "string" || text === "") return "";
    if (text.includes('"flat":1')) text += t.actor?.img || "";
    let h = 5381;
    for (let i = 0; i < text.length; i++) h = ((h * 33) ^ text.charCodeAt(i)) >>> 0;
    return h.toString(36) + text.length.toString(36);
  };
  const scene = game.scenes.get(sceneId);
  const out = [];
  for (const id of ids) {
    const t = scene?.tokens.get(id);
    const f = t?.flags?.foundry3d;
    const text = f?.look || (f?.model === "flat" ? '{"flat":1}' : "");
    let look = null;
    try {
      look = typeof text === "string" && text ? JSON.parse(text) : null;
    } catch (e) {
      look = null;
    }
    out.push({ id, lk: f ? lookKey(t) : "", look });
  }
  return out;
}

// Where the avatar pictures of these actors are ({actorId}, or {sceneId, tokenId} for a
// creature): a path in Foundry's data folder or a web address, for flat characters
// (client/flat_figure.gd). The game reads PNG, JPG, WebP, BMP and SVG; anything else the
// browser can show (GIF, AVIF, moving WebP) is copied to foundry3d-art/ as a PNG.
async function artPaths({ list }) {
  const known = (globalThis.f3dArt ??= new Map());
  const usable = async (img) => {
    const url = /^[a-z]+:/i.test(img) ? img : foundry.utils.getRoute(img);
    const blob = await (await fetch(url, { signal: AbortSignal.timeout(8000) })).blob();
    const b = new Uint8Array(await blob.slice(0, 64).arrayBuffer());
    const at = (i, text) => [...text].every((c, k) => b[i + k] === c.charCodeAt(0));
    const moving = at(12, "VP8X") && (b[20] & 2) !== 0;
    if (at(1, "PNG") || (b[0] === 0xff && b[1] === 0xd8) || (at(0, "RIFF") && !moving) || at(0, "BM") || /svg/.test(blob.type)) return img;
    const pic = await createImageBitmap(blob);
    const canvas = document.createElement("canvas");
    canvas.width = pic.width;
    canvas.height = pic.height;
    canvas.getContext("2d").drawImage(pic, 0, 0);
    const png = await new Promise((ok) => canvas.toBlob(ok, "image/png"));
    let h = 5381;
    for (let i = 0; i < img.length; i++) h = ((h * 33) ^ img.charCodeAt(i)) >>> 0;
    const name = h.toString(36) + img.length.toString(36) + ".png";
    const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
    await FP.createDirectory("data", "foundry3d-art").catch(() => {}); // fails harmlessly if it exists
    const r = await FP.upload("data", "foundry3d-art", new File([png], name, { type: "image/png" }), {}, { notify: false });
    return r?.path ? "foundry3d-art/" + name : img;
  };
  const out = [];
  for (const { actorId, sceneId, tokenId, src } of list) { // (or src: any picture)
    const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
    const img = src || (typeof actor?.img === "string" ? actor.img : "");
    // A picture that can't be read here (a web address that forbids it) goes to the game as it is.
    if (img && !known.has(img)) known.set(img, await usable(img).catch(() => img));
    out.push(known.get(img) || "");
  }
  return out;
}

async function enemySetHeight({ sceneId, id, h }) {
  const t = game.scenes.get(sceneId)?.tokens.get(id);
  if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
  // The same as its kind's: it follows that (again). Normal, unlike its kind: said by "own" (looks.js).
  const kind = JSON.parse(game.actors.get(t.actorId)?.getFlag("foundry3d", "stand") || "{}").height || 50;
  h = Math.round(h);
  const own = (t.flags.foundry3d.own || []).filter((k) => k !== "height");
  await t.update({ "flags.foundry3d.own": h === 50 && kind !== 50 ? [...own, "height"] : own, "flags.foundry3d.tall": h !== kind });
  await t.actor.update({ "flags.foundry3d.height": h === kind ? 50 : h });
  return true;
}

// ---------- Rolls in steps (systems/README.md, "Flows") ----------

// One step of a flow of the game system's rules: its start (kind + args) or on from
// an answer (state + choice). attacker / target: { actorId, sceneId, tokenId, enemy, name }.
// face: [{ tokenId, rot }], creatures that turn to the other one.
async function flowStep({ kind, args, state, choice, attacker, target, targets, face, light, areaLights }) {
  const rules = globalThis.foundry3dRules;
  const actorOf = (r) => {
    if (!r) return null;
    const token = r.enemy ? game.scenes.get(r.sceneId)?.tokens.get(r.tokenId) : null;
    const actor = r.enemy ? (token?.flags?.foundry3d?.enemy ? token.actor : null) : game.actors.get(r.actorId);
    if (!actor) throw new Error(`${r.name || "That character"} is no longer in Foundry.`);
    return actor;
  };
  const a = actorOf(attacker), t = actorOf(target);
  if (!state) {
    if (typeof rules?.[kind] !== "function" || !rules.flow) throw new Error("There are no such rules for this game system.");
    // Light: the bot worked out who is lit and who sees whom (from the 3D scene), the
    // rules what that changes. Foundry modules may read or change it in this hook;
    // it is also kept on the chat message as flags.foundry3d.light.
    const lightOf = (raw, to) => {
      const lights = {};
      for (const k of raw ? rules.lightKinds?.({ attacker: a, target: to }) || [kind] : []) {
        const info = lights[k] = foundry.utils.deepClone(raw);
        rules.light?.(info, k);
        try { Hooks.callAll("foundry3d.lightCheck", k, info); } catch (e) { console.warn("foundry3d.lightCheck hook failed", e); }
      }
      return lights;
    };
    const lights = lightOf(light, t);
    if (areaLights) args = { ...args, lights: targets.map((r, i) => lightOf(areaLights[i], actorOf(r))) }; // one for each in the area
    state = rules[kind]({ ...args, attacker: a, target: t, light: lights });
    for (const f of face || []) {
      const token = game.scenes.get((attacker?.enemy ? attacker : target).sceneId)?.tokens.get(f.tokenId);
      if (token && Number.isFinite(f.rot)) await token.update({ "flags.foundry3d.rot": f.rot });
    }
  }
  // The targets of an ability; one that is gone meanwhile is left out.
  const all = (targets || []).map((r, index) => {
    try { return r.gone ? null : { index, name: r.name, actor: actorOf(r) }; } catch { return null; }
  }).filter(Boolean);
  const names = { attacker: attacker?.name || a?.name || "", target: target?.name || t?.name || "" };
  return rules.flow({ state, choice: choice || null, attacker: a, target: t, targets: all, names, hidden: !!globalThis.foundry3dRolls?.now?.hidden });
}

// How far the own attack of these creatures reaches: [{ id, range }].
async function enemyRanges({ sceneId, ids }) {
  const tokens = game.scenes.get(sceneId)?.tokens;
  return ids.map((id) => ({ id, actor: tokens?.get(id)?.actor })).filter((e) => e.actor)
    .map(({ id, actor }) => ({ id, range: globalThis.foundry3dRules?.range?.({ actor, itemId: "" }) || null }));
}

// What a character or creature can do to somebody, from the game system's rules.
async function abilities({ actorId, sceneId, tokenId, enemy }) {
  const actor = enemy ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  const list = (actor && globalThis.foundry3dRules?.abilities?.({ actor })) || [];
  return list.map((a) => (a.alone ? a : { ...a, ...globalThis.foundry3dArea?.(actor, a.id) }));
}

// The area the GM gives something a character or creature can do, for every use from now on. area:
// { none: true } = none. An item keeps it itself, so it goes along when somebody else gets it.
async function setArea({ actorId, sceneId, tokenId, enemy, ability, area }) {
  const actor = enemy ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  if (!actor) throw new Error("That character isn't here any more.");
  const itemId = ability.replace(/^\w*:/, "");
  const base = actor.isToken ? game.actors.get(actor.id) : null; // new creatures of its kind have it too
  for (const one of base ? [base, actor] : [actor]) {
    const doc = one.items.get(itemId) || one;
    const key = doc === one ? "areas." + ability.replace(/\W/g, "_") : "area";
    if (doc.getFlag("foundry3d", key) !== undefined) await doc.unsetFlag("foundry3d", key); // (or the old one's keys would stay)
    await doc.setFlag("foundry3d", key, area);
  }
}

// A character lost hit points outside a flow: what the rules make of it (or null).
async function hurt({ actorId, before, hp }) {
  const actor = game.actors.get(actorId);
  return (actor && globalThis.foundry3dRules?.hurt?.({ actor, before, hp })) || null;
}

// ---------- Turn-based mode (Foundry's combat tracker keeps the order) ----------

// Start a combat on the sync scene with these tokens, roll initiative with the
// system's own formula (Mörk Borg: 1d6 + Agility) and begin round 1.
// ask: the players' tokens, whose initiative is rolled when they say so (combatRoll).
// Returns what is still to be rolled: "party" (combatPartyRoll) or "each" (combatRoll, then combatBegin).
async function combatStart({ sceneId, tokenIds, initiative, ask }) {
  const scene = game.scenes.get(sceneId);
  if (!scene) throw new Error("The sync scene is missing in Foundry.");
  const tokens = tokenIds.map((id) => scene.tokens.get(id)).filter(Boolean);
  if (tokens.length === 0) throw new Error("Nobody is in this fight: put somebody in with the Combat window, or select creatures on the map first.");
  // How this fight decides who goes when: "party" or "individual" (initiativeMode).
  const combat = await Combat.create({ scene: scene.id, active: true, flags: { foundry3d: { initiative } } });
  await combat.createEmbeddedDocuments(
    "Combatant",
    tokens.map((t) => ({ tokenId: t.id, sceneId: scene.id, actorId: t.actorId, hidden: false }))
  );
  const rules = globalThis.foundry3dRules || {};
  if (initiative === "party" && rules.partyInitiative) {
    await combat.rollAll(); // the order within each side
    await combat.startCombat();
    return { combatId: combat.id, roll: "party" };
  }
  const own = initiative === "individual" ? rules.individualInitiative?.() : null;
  const npcs = combat.combatants.filter((c) => !ask.includes(c.tokenId)).map((c) => c.id);
  if (npcs.length) await combat.rollInitiative(npcs, own ? { formula: own } : {});
  return { combatId: combat.id, roll: "each" };
}

// The roll for which side starts this round.
async function combatPartyRoll({ combatId }) {
  const combat = game.combats.get(combatId);
  if (!combat) throw new Error("Turn-based mode has ended in Foundry.");
  return (await globalThis.foundry3dRules.partyInitiative({ combat }))?.text || "";
}

// One combatant's own initiative. Returns the number.
async function combatRoll({ combatId, tokenId }) {
  const combat = game.combats.get(combatId);
  const c = combat?.combatants.find((o) => o.tokenId === tokenId);
  if (!c) throw new Error("That character isn't in the fight any more.");
  const own = combat.getFlag("foundry3d", "initiative") === "individual" ? globalThis.foundry3dRules?.individualInitiative?.() : null;
  await combat.rollInitiative([c.id], own ? { formula: own } : {});
  return combat.combatants.get(c.id)?.initiative ?? null;
}

// Everybody has rolled: the first turn.
async function combatBegin({ combatId }) {
  const combat = game.combats.get(combatId);
  if (!combat) throw new Error("Turn-based mode has ended in Foundry.");
  if (!combat.started) await combat.startCombat();
}

// The GM's choice for the next fights, kept on the bot's own Foundry user.
// mode: the new choice, or nothing to only read it.
async function initiativeMode({ mode }) {
  if (mode) await game.user.setFlag("foundry3d", "initiative", mode === "individual" ? "individual" : "party");
  return game.user.getFlag("foundry3d", "initiative") === "individual" ? "individual" : "party";
}

// Whose turn it is, and the order, as plain data.
async function combatState({ combatId }) {
  const combat = game.combats.get(combatId);
  if (!combat) return null;
  const c = combat.combatant;
  return {
    round: combat.round,
    turn: combat.turn,
    current: c ? { tokenId: c.tokenId, name: c.token?.name || c.name } : null,
    order: combat.turns.map((t) => ({ tokenId: t.tokenId, name: t.token?.name || t.name })),
  };
}

// Returns { newRound, round, ask }: ask = somebody has to roll for who starts the new round.
async function combatNext({ combatId }) {
  const combat = game.combats.get(combatId);
  if (!combat) throw new Error("Turn-based mode has ended in Foundry.");
  const before = combat.round;
  await combat.nextTurn();
  const newRound = combat.round > before;
  const party = combat.getFlag("foundry3d", "initiative") === "party" && globalThis.foundry3dRules?.partyInitiative;
  return { newRound, round: combat.round, ask: newRound && !!party };
}

// Take tokens out of the fight. If one of them had the turn, the next one in the order has it now.
// Returns { left, moved, newRound, round, ask } (moved: the turn passed on; the rest as combatNext).
async function combatRemove({ combatId, tokenIds }) {
  const combat = game.combats.get(combatId);
  if (!combat) throw new Error("Turn-based mode has ended in Foundry.");
  const gone = (c) => tokenIds.includes(c.tokenId);
  const turns = [...combat.turns], at = combat.started ? combat.turn ?? 0 : -1;
  const moved = at >= 0 && !!turns[at] && gone(turns[at]);
  const later = turns.slice(Math.max(at, 0)).find((c) => !gone(c));
  const next = later || turns.find((c) => !gone(c));
  await combat.deleteEmbeddedDocuments("Combatant", turns.filter(gone).map((c) => c.id));
  const newRound = moved && !later && !!next;
  if (at >= 0 && next) {
    const turn = newRound ? 0 : Math.max(combat.turns.findIndex((c) => c.id === next.id), 0);
    if (newRound) await combat.update({ round: combat.round + 1, turn });
    else if (combat.turn !== turn) await combat.update({ turn });
  }
  const party = combat.getFlag("foundry3d", "initiative") === "party" && globalThis.foundry3dRules?.partyInitiative;
  return { left: combat.turns.length, moved, newRound, round: combat.round, ask: newRound && !!party };
}

// Add a token to a fight that has begun. ask: a player's, who rolls their own
// initiative; true comes back if they have to (until then they are last).
async function combatAdd({ combatId, sceneId, tokenId, ask }) {
  const combat = game.combats.get(combatId);
  const t = game.scenes.get(sceneId)?.tokens.get(tokenId);
  if (!combat || !t || combat.combatants.find((c) => c.tokenId === tokenId)) return false;
  const [cb] = await combat.createEmbeddedDocuments("Combatant", [
    { tokenId, sceneId, actorId: t.actorId, hidden: false },
  ]);
  const mode = combat.getFlag("foundry3d", "initiative");
  if (ask && !(mode === "party" && globalThis.foundry3dRules?.partyInitiative)) return true;
  const own = mode === "individual" ? globalThis.foundry3dRules?.individualInitiative?.() : null;
  if (cb) await combat.rollInitiative([cb.id], own ? { formula: own } : {});
  return false;
}

async function combatEnd({ combatId }) {
  const combat = game.combats.get(combatId);
  if (combat) await combat.delete(); // delete, not endCombat(): that asks in a dialog
}

// A copy of a character's data (HP and so on) and items, taken when their
// turn starts, so "reset turn" can put everything back.
async function actorSnapshot({ actorId }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const data = actor.toObject();
  return { system: data.system, items: data.items };
}

async function actorRestore({ actorId, snap }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const keep = new Set(snap.items.map((i) => i._id));
  const gone = actor.items.filter((i) => !keep.has(i.id)).map((i) => i.id);
  if (gone.length) await actor.deleteEmbeddedDocuments("Item", gone);
  const missing = snap.items.filter((i) => !actor.items.get(i._id));
  if (missing.length) await actor.createEmbeddedDocuments("Item", missing, { keepId: true });
  // Items still there get their old name and data back (quantities, equipped...).
  const present = snap.items
    .filter((i) => !missing.includes(i))
    .map((i) => ({ _id: i._id, name: i.name, system: i.system }));
  if (present.length) await actor.updateEmbeddedDocuments("Item", present);
  await actor.update({ system: snap.system });
  return { hp: Number(actor.system?.hp?.value ?? 0), maxHp: Number(actor.system?.hp?.max ?? 0) };
}

// Where one token stands, in Godot grid units.
async function tokenPosition({ sceneId, tokenId }) {
  const scene = game.scenes.get(sceneId);
  const t = scene?.tokens.get(tokenId);
  if (!t) return null;
  const size = scene.grid.size;
  const d = scene.dimensions;
  const half = (t.width * size) / 2;
  return {
    x: (t.x + half - (d.sceneX + d.sceneWidth / 2)) / size,
    z: (t.y + half - (d.sceneY + d.sceneHeight / 2)) / size,
    y: (Number(t.elevation) || 0) / (scene.grid.distance || 1),
  };
}

// ---------- Character sheet ----------

// Which characters changed since the last call: actor ids, and token ids of creatures (each has its own copy).
async function changedActors() {
  if (!globalThis.f3dChanged) {
    const set = (globalThis.f3dChanged = new Set());
    const mark = (doc) => {
      const actor = ["Item", "ActiveEffect"].includes(doc?.documentName) ? (doc.parent?.documentName === "Item" ? doc.parent.parent : doc.parent) : doc;
      if (actor?.documentName === "Actor") set.add(actor.isToken ? actor.token.id : actor.id);
    };
    for (const hook of ["updateActor", "createItem", "updateItem", "deleteItem", "createActiveEffect", "updateActiveEffect", "deleteActiveEffect"]) Hooks.on(hook, mark);
  }
  const list = [...globalThis.f3dChanged];
  globalThis.f3dChanged.clear();
  return list;
}

// Everything the in-game sheet shows, as plain data.
async function sheetData({ actorId, sceneId, tokenId }) {
  // A possessed enemy is an unlinked token: its own copy of the actor.
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const sys = actor.system || {};
  const num = (v) => Number(v ?? 0) || 0;
  const strip = (html) =>
    String(html || "").replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").trim().slice(0, 700);
  const items = actor.items.contents;
  // How far each weapon reaches, from the game system's rules.
  const rangeOf = (itemId) => globalThis.foundry3dRules?.range?.({ actor, itemId }) || null;
  const cls = items.find((i) => i.type === "class");
  const abilities = {};
  for (const k of ["strength", "agility", "presence", "toughness"]) abilities[k] = num(sys.abilities?.[k]?.value);
  let hud = null; // what the player's screen shows of it, by the game system's rules
  try {
    hud = globalThis.foundry3dRules?.hud?.({ actor }) || null;
  } catch (e) {
    console.error("The rules module's hud failed: " + e.message);
  }
  const setting = (key) => (game.settings.settings.has("morkborg." + key) ? game.settings.get("morkborg", key) : null);
  // What works on an area: "attack:<item id>" or "use:<item id>" -> { shape, size ... }, with how far it reaches.
  const areas = {};
  try {
    for (const a of globalThis.foundry3dRules?.abilities?.({ actor }) || []) {
      const area = a.alone ? null : globalThis.foundry3dArea?.(actor, a.id).area;
      if (area) areas[a.id] = { ...area, name: a.name, range: a.range || null };
    }
  } catch (e) {
    console.error("The rules module's abilities failed: " + e.message);
  }
  return {
    hud,
    areas,
    name: actor.name,
    className: cls ? cls.name : "",
    classText: cls ? strip(cls.system?.description) : "",
    hp: { value: num(sys.hp?.value), max: num(sys.hp?.max) },
    omens: { value: num(sys.omens?.value), max: num(sys.omens?.max) },
    powers: { value: num(sys.powerUses?.value), max: num(sys.powerUses?.max) },
    silver: num(sys.silver),
    abilities,
    // Abilities the GM added in the system's settings.
    moreAbilities: String(setting("additionalAbilities") || "").split(",").map((n) => n.trim()).filter(Boolean).map((name) => ({
      name, key: name.toLowerCase(), value: num(sys.abilities?.[name.toLowerCase()]?.value),
    })),
    encumbered: typeof actor.isEncumbered === "function" ? !!actor.isEncumbered() : false,
    unarmedRange: rangeOf(""), // bare hands, or a creature's own attack
    weapons: items.filter((i) => i.type === "weapon").map((i) => ({
      id: i.id,
      name: i.name,
      damage: String(i.system?.damageDie || ""),
      ranged: i.system?.weaponType === "ranged",
      equipped: !!i.system?.equipped,
      range: rangeOf(i.id),
      usesAmmo: !!i.system?.usesAmmo && !!setting("trackAmmo"),
      ammoId: String(i.system?.ammoId || ""),
    })),
    armor: items.filter((i) => i.type === "armor" || i.type === "shield").map((i) => ({
      id: i.id,
      name: i.name,
      kind: i.type,
      tier: i.type === "armor" ? num(i.system?.tier?.value) : null,
      maxTier: i.type === "armor" ? num(i.system?.tier?.max) : null,
      equipped: !!i.system?.equipped,
    })),
    scrolls: items.filter((i) => i.type === "scroll").map((i) => ({
      id: i.id,
      name: i.name,
      scrollType: String(i.system?.scrollType || ""),
      text: strip(i.system?.description).slice(0, 300),
    })),
    feats: items.filter((i) => i.type === "feat").map((i) => ({
      id: i.id,
      name: i.name,
      rollLabel: String(i.system?.rollLabel || ""),
      text: strip(i.system?.description).slice(0, 300),
    })),
    gear: items.filter((i) => ["misc", "ammo", "container"].includes(i.type)).map((i) => ({
      id: i.id,
      name: i.name,
      kind: i.type,
      qty: num(i.system?.quantity ?? 1),
    })),
  };
}

// A sheet button. Uses the Mörk Borg system's own code where it has it (loaded
// from the system's files, which Foundry already has in the page).
async function sheetAction({ actorId, sceneId, tokenId, action }) {
  // A possessed enemy is an unlinked token: its own copy of the actor.
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const kind = String(action?.kind || "");
  const item = action?.itemId ? actor.items.get(String(action.itemId)) : null;
  if (action?.itemId && !item) throw new Error("That item is no longer on your sheet.");
  const say = (text) =>
    ChatMessage.create({ content: `<p>${text}</p>`, speaker: ChatMessage.getSpeaker({ actor }) });
  // Dice So Nice animations can stall in the headless bot page: switch them off for this call.
  const dice3d = game.dice3d;
  if (dice3d) game.dice3d = undefined;
  try {
  switch (kind) {
    case "equip": {
      if (!["weapon", "armor", "shield"].includes(item?.type)) throw new Error("That can't be equipped.");
      const on = !item.system?.equipped;
      if (on) {
        // One weapon in hand (it's what attacks use), one armor, one shield.
        const others = actor.items.filter((i) => i.type === item.type && i.id !== item.id && i.system?.equipped);
        if (others.length) {
          await actor.updateEmbeddedDocuments("Item", others.map((i) => ({ _id: i.id, "system.equipped": false })));
        }
      }
      await item.update({ "system.equipped": on });
      return { text: (on ? "Equipped " : "Put away ") + item.name + "." };
    }
    case "use": {
      if (!["misc", "ammo"].includes(item?.type)) throw new Error("That can't be used.");
      const qty = Number(item.system?.quantity ?? 1);
      if (qty <= 1) await item.delete();
      else await item.update({ "system.quantity": qty - 1 });
      await say(`${actor.name} uses ${item.name}.`);
      return { text: "Used " + item.name + (qty > 1 ? ` (${qty - 1} left).` : " (none left).") };
    }
    case "omen": {
      const v = Number(actor.system?.omens?.value ?? 0);
      if (v < 1) throw new Error("No Omens left.");
      await actor.update({ "system.omens.value": v - 1 });
      await say(`${actor.name} spends an Omen.`);
      return { text: "Spent an Omen." };
    }
    case "new-day": // an older hotbar's button: a long rest with food
    case "rest":
    case "omens":
    case "broken":
    case "getBetter": {
      const rule = globalThis.foundry3dRules?.[kind === "new-day" ? "rest" : kind];
      if (!rule) throw new Error("There is no such rule for this game system.");
      const how = kind === "new-day" ? { length: "long", food: "eat", infected: false } : action;
      return await rule({ actor, length: how.length, food: how.food, infected: !!how.infected });
    }
    case "tier": {
      if (item?.type !== "armor") throw new Error("Pick an armor.");
      const max = Number(item.system?.tier?.max ?? 0);
      const v = Math.max(0, Math.min(Number(item.system?.tier?.value ?? 0) + Math.sign(Number(action.delta) || 0), max));
      await item.update({ "system.tier.value": v });
      return { text: `${item.name}: tier ${v}/${max}.` };
    }
    case "ammo": {
      if (item?.type !== "weapon") throw new Error("Pick a weapon.");
      const ammo = action.ammoId ? actor.items.get(String(action.ammoId)) : null;
      if (action.ammoId && ammo?.type !== "ammo") throw new Error("That ammo is no longer on your sheet.");
      await item.update({ "system.ammoId": ammo ? ammo.id : "" });
      return { text: `${item.name}: ${ammo ? "loaded with " + ammo.name : "no ammo picked"}.` };
    }
    case "hp": {
      const d = Math.sign(Number(action.delta) || 0);
      const max = Number(actor.system?.hp?.max ?? 0);
      const before = Number(actor.system?.hp?.value ?? 0);
      const low = globalThis.foundry3dRules?.lowestHp?.({ actor }) ?? 0;
      const v = Math.max(low, Math.min(before + d, Math.max(max, 0)));
      await actor.update({ "system.hp.value": v });
      return { text: `HP ${v}/${max}.`, before, hp: v };
    }
    default:
      throw new Error("Unknown sheet button: " + kind);
  }
  } finally {
    if (dice3d) game.dice3d = dice3d;
  }
}

// ---------- Character looks ----------
// How a player's 3D character looks (parts, colours, size) is kept on their
// actor as JSON text in flags.foundry3d.look; client/character_parts.gd reads it.

async function getLook({ actorId }) {
  const actor = game.actors.get(actorId);
  try {
    const look = JSON.parse(actor?.getFlag("foundry3d", "look") || "null");
    if (!look || typeof look !== "object") return null;
    const h = Number(actor.getFlag("foundry3d", "height"));
    if (Number.isFinite(h)) look.height = h;
    return look;
  } catch {
    return null;
  }
}

async function setLook({ actorId, look }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  await actor.update({ "flags.foundry3d.look": JSON.stringify(look), "flags.foundry3d.height": Number(look.height) || 50 });
  return true;
}

// ---------- Macros ----------
// A character's macros live on its actor (flag foundry3d.macros, JSON text).
async function getMacros({ actorId, sceneId, tokenId }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  try {
    const list = JSON.parse(actor?.getFlag("foundry3d", "macros") || "[]");
    return Array.isArray(list) ? list : [];
  } catch {
    return [];
  }
}

async function setMacros({ actorId, sceneId, tokenId, macros }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  await actor.update({ "flags.foundry3d.macros": JSON.stringify(macros) });
  return true;
}

async function actorAbilities({ actorId, sceneId, tokenId, place }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  const a = actor?.system?.abilities || {};
  const out = {};
  out.penalty = {}; // what armor or a heavy load adds to the DR
  for (const k of ["strength", "agility", "presence", "toughness"]) {
    out[k] = Number(a[k]?.value) || 0;
    out.penalty[k] = actor ? globalThis.foundry3dRules?.testPenalty?.({ actor, ability: k, place }) || 0 : 0;
  }
  return out;
}

// Dice for a macro: the result of each die. They are kept for its chat message (run = its number).
async function rollDice({ count, sides, run }) {
  const roll = await new Roll(`${count}d${sides}`).evaluate();
  (globalThis.foundry3dMacroRolls ??= new Map()).set(run, [...(globalThis.foundry3dMacroRolls.get(run) || []), roll]);
  return roll.dice[0].results.map((r) => r.result);
}

// The macro's result in chat: only its text, with the rolls folded underneath.
async function macroChat({ actorId, sceneId, tokenId, title, lines, details, run, what }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  const esc = (t) => String(t).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const content =
    `<p><b>${esc(title)}</b></p>` + lines.map((l) => `<p>${esc(l)}</p>`).join("") +
    (details.length ? `<details><summary>Rolls</summary>${details.map((d) => `<div>${esc(d)}</div>`).join("")}</details>` : "");
  const rolls = globalThis.foundry3dMacroRolls?.get(run) || [];
  globalThis.foundry3dMacroRolls?.delete(run);
  await ChatMessage.create({ content, rolls, speaker: actor ? ChatMessage.getSpeaker({ actor }) : undefined,
    flags: { foundry3d: { roll: { what, text: lines.join("\n") } } } });
}

// ---------- Sheet import ----------
// Writes an imported sheet (PDF or JSON, already checked by the bot) onto a
// player's own character. The name is never changed: players are matched to
// their character by it. Items named like ones in the Mörk Borg compendiums
// are copied from there (full rules text); others are made plain.
async function importApply({ actorId, data, items }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const index = new Map();
  for (const pack of game.packs) {
    if (pack.documentName !== "Item") continue;
    if (pack.metadata.packageName !== game.system.id && pack.metadata.system !== game.system.id) continue;
    try {
      for (const e of await pack.getIndex({ fields: ["type"] })) {
        const k = `${e.type}:${String(e.name).toLowerCase()}`;
        if (!index.has(k)) index.set(k, [pack, e._id]);
      }
    } catch {
      // a pack that can't be read is skipped
    }
  }
  const fromPack = async (type, name) => {
    const hit = index.get(`${type}:${name.toLowerCase()}`);
    if (!hit) return null;
    const doc = await hit[0].getDocument(hit[1]);
    if (!doc) return null;
    const o = doc.toObject();
    delete o._id;
    return o;
  };
  const dieOf = (t) => {
    const m = /(\d{0,2})d(2|3|4|6|8|10|12|20)\s*$/i.exec(t);
    return m ? [t.slice(0, m.index).trim() || t, `${m[1] || "1"}d${m[2]}`] : [t, ""];
  };
  const qtyOf = (t) => { const m = /^(.*?)\s*x(\d{1,3})$/i.exec(t); return m ? [m[1], +m[2]] : [t, 1]; };

  let made = [];
  if (items) {
    // Items from a Foundry file (already cut down to safe fields by the bot):
    // the compendium's own item when one has that name, keeping the file's
    // count and equipped state.
    for (const i of items) {
      const o = (await fromPack(i.type, i.name)) || { name: i.name, type: i.type, system: {} };
      o.system = { ...(o.system || {}), ...i.system };
      if (i.img) o.img = i.img;
      made.push(o);
    }
  } else if (data.replaceItems) {
    if (data.class) made.push((await fromPack("class", data.class)) || { name: data.class, type: "class" });
    for (const w of data.weapons) {
      const [name, d] = dieOf(w);
      const o = (await fromPack("weapon", name)) || { name, type: "weapon", system: { damageDie: d || "1d4", weaponType: /bow|sling|crossbow|gun|musket|slunga/i.test(name) ? "ranged" : "melee" } };
      if (d) o.system = { ...(o.system || {}), damageDie: d };
      o.system = { ...(o.system || {}), equipped: true };
      made.push(o);
    }
    if (data.armor) {
      const dr = { 1: "d2", 2: "d4", 3: "d6" }[data.armorTier] || "d2";
      const o = (await fromPack("armor", data.armor)) || { name: data.armor, type: "armor", system: {} };
      const tier = data.armorTier || Number(o.system?.tier?.max) || 1;
      o.system = { ...(o.system || {}), equipped: true, damageReductionDie: o.system?.damageReductionDie || dr, tier: { min: 0, max: tier, value: tier } };
      made.push(o);
    }
    for (const sc of data.scrolls) {
      const name = sc.replace(/^(unclean|sacred)\s+scroll\s*:\s*/i, "");
      made.push((await fromPack("scroll", name)) || { name, type: "scroll", system: { scrollType: /sacred/i.test(sc) ? "sacred" : "unclean" } });
    }
    for (const e of data.equipment) {
      if (/^\(feat\)\s*/i.test(e)) {
        const name = e.replace(/^\(feat\)\s*/i, "");
        made.push((await fromPack("feat", name)) || { name, type: "feat" });
        continue;
      }
      const [name, q] = qtyOf(e);
      const o = (await fromPack("misc", name)) || (await fromPack("container", name)) || { name, type: "misc", system: {} };
      o.system = { ...(o.system || {}), quantity: q };
      made.push(o);
    }
  }
  if (items || data.replaceItems) {
    // New items first, so a failure never leaves the character with none.
    const old = actor.items.map((i) => i.id);
    if (made.length) await actor.createEmbeddedDocuments("Item", made);
    if (old.length) await actor.deleteEmbeddedDocuments("Item", old);
  }
  const sys = {};
  for (const k of ["strength", "agility", "presence", "toughness"]) {
    if (data.abilities[k] !== null) sys[`system.abilities.${k}.value`] = data.abilities[k];
  }
  if (data.hpMax !== null) sys["system.hp.max"] = data.hpMax;
  if (data.hp !== null) sys["system.hp.value"] = data.hp;
  if (data.omens !== null) { sys["system.omens.value"] = data.omens; sys["system.omens.max"] = data.omens; }
  if (data.powers !== null) { sys["system.powerUses.value"] = data.powers; sys["system.powerUses.max"] = data.powers; }
  if (data.silver !== null) sys["system.silver"] = data.silver;
  if (data.miseries !== null) sys["system.miseries.value"] = data.miseries;
  if (data.description) {
    const esc = (t) => t.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
    sys["system.description"] = data.description.split(/\n\s*\n/).map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("");
  }
  await actor.update(sys);
  return { items: made.length };
}

// ---------- Triggers ----------
// A scene's triggers and checkpoints are kept in a journal entry only GMs can
// see (flags.foundry3d.logicFor = scene file name), so players can't read them.

async function saveLogic({ fileName, logic }) {
  let entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
  if (!entry) {
    entry = await JournalEntry.create({
      name: "3D triggers: " + fileName,
      ownership: { default: 0 },
      flags: { foundry3d: { logicFor: fileName } },
    });
  }
  // Kept as JSON text, so an update replaces it whole instead of merging.
  // Saving a deleted scene's name again brings it back.
  await entry.update({ "flags.foundry3d.logic": JSON.stringify(logic), "flags.foundry3d.deleted": false });
  return true;
}

async function loadLogic({ fileName }) {
  const entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
  try {
    const logic = JSON.parse(entry?.getFlag("foundry3d", "logic") || "null");
    if (logic && typeof logic === "object") return logic;
  } catch {
    // damaged: start empty
  }
  return { triggers: [], checkpoints: [] };
}

// Foundry's file API (FilePicker) can list and upload files but not delete them,
// so a deleted scene is marked on the journal entry that holds its triggers: it
// leaves the scene list and its triggers are emptied. The file stays in the data
// folder until the host removes it; saving under that name brings the scene back.
async function deleteScene({ fileName }) {
  let entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
  if (!entry) {
    entry = await JournalEntry.create({
      name: "3D triggers: " + fileName,
      ownership: { default: 0 },
      flags: { foundry3d: { logicFor: fileName } },
    });
  }
  await entry.update({ "flags.foundry3d.deleted": true, "flags.foundry3d.logic": JSON.stringify({ triggers: [], checkpoints: [] }) });
  return true;
}

// A forced ability test from a trigger: d20 + ability against a DR, posted to chat.
async function triggerTest({ actorId, ability, dr, label, place }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const mod = Number(actor.system?.abilities?.[ability]?.value ?? 0);
  dr += globalThis.foundry3dRules?.testPenalty?.({ actor, ability, place }) || 0; // armor, a heavy load
  const roll = await new Roll("1d20 + @mod", { mod }).evaluate();
  const passed = roll.total >= dr;
  const name = ability[0].toUpperCase() + ability.slice(1);
  await roll.toMessage({
    speaker: ChatMessage.getSpeaker({ actor }),
    flavor: `${label}: test ${name} (DR ${dr}): ${passed ? "passed" : "failed"}`,
    flags: { foundry3d: { roll: { what: `${label}: test ${name}`, dr, result: passed ? "passed" : "failed", good: passed } } },
  });
  return { ability, total: roll.total, formula: roll.formula, dr, passed };
}

// Rolls dice from a trigger and takes (sign -1) or gives (sign 1) that much HP:
// a player's actor (actorId) or an enemy token (sceneId + tokenId).
async function triggerHp({ actorId, sceneId, tokenId, dice, sign, label }) {
  let actor = null, name = "";
  if (actorId) actor = game.actors.get(actorId);
  else {
    const t = game.scenes.get(sceneId)?.tokens.get(tokenId);
    if (t?.flags?.foundry3d?.enemy) {
      actor = t.actor;
      name = t.name;
    }
  }
  if (!actor) throw new Error("The target is gone.");
  const roll = await new Roll(dice).evaluate();
  const amount = Math.max(0, Math.round(roll.total));
  const max = Number(actor.system?.hp?.max ?? 0);
  const hp = Number(actor.system?.hp?.value ?? 0);
  const low = globalThis.foundry3dRules?.lowestHp?.({ actor }) ?? 0;
  const value = Math.max(low, Math.min(hp + sign * amount, Math.max(max, hp)));
  await actor.update({ "system.hp.value": value });
  await roll.toMessage({
    speaker: ChatMessage.getSpeaker({ actor }),
    flavor: `${label}: ${name || actor.name} ${sign < 0 ? "takes" : "regains"} ${amount} HP${name ? "" : ` (now ${value}/${max})`}.`, // (a creature's HP are only in the GM's Selection)
  });
  return { amount, before: hp, hp: value, maxHp: max, dead: value <= 0 };
}

// GIVE "Item" from a trigger: the world's own item with that name, else one from
// the game system's compendiums, else a plain item. Same-named carried items
// that count (quantity) are stacked.
async function giveItem({ actorId, name, count, label, ref }) {
  const actor = game.actors.get(actorId);
  if (!actor) throw new Error("Character not found in Foundry.");
  const low = String(name || "").toLowerCase();
  let o = null;
  if (ref) {
    // An exact item from the content browser: { src: "world" | pack id, id }.
    const doc = ref.src === "world" ? game.items.get(ref.id) : await game.packs.get(ref.src)?.getDocument(ref.id);
    if (!doc || doc.documentName !== "Item") throw new Error("That item is no longer in Foundry.");
    o = doc.toObject();
  }
  const own = o ? null : game.items.find((i) => i.name.toLowerCase() === low);
  if (own) o = own.toObject();
  if (!o && !ref) {
    for (const pack of game.packs) {
      if (pack.documentName !== "Item") continue;
      try {
        const hit = (await pack.getIndex()).find((e) => String(e.name).toLowerCase() === low);
        if (!hit) continue;
        const doc = await pack.getDocument(hit._id);
        if (doc) {
          o = doc.toObject();
          break;
        }
      } catch {
        // a pack that can't be read is skipped
      }
    }
  }
  const types = (globalThis.Item?.TYPES || Object.keys(game.documentTypes?.Item || {})).filter((t) => t !== "base");
  const plain = ["misc", "item", "loot", "equipment", "gear"].find((t) => types.includes(t)) || types[0];
  if (!o && !plain) throw new Error("This game system has no item type to give.");
  if (!o) o = { name, type: plain, system: {} };
  delete o._id;
  const n = Math.max(1, Math.round(Number(count) || 1));
  const counts = o.system && typeof o.system.quantity === "number";
  const have = counts ? actor.items.find((i) => i.name === o.name && i.type === o.type && typeof i.system?.quantity === "number") : null;
  if (have) {
    await have.update({ "system.quantity": have.system.quantity + n });
  } else if (counts) {
    o.system.quantity = n;
    await actor.createEmbeddedDocuments("Item", [o]);
  } else {
    await actor.createEmbeddedDocuments("Item", Array.from({ length: n }, () => foundry.utils.deepClone(o)));
  }
  await ChatMessage.create({
    speaker: ChatMessage.getSpeaker({ actor }),
    content: `<p>${label}: ${actor.name} gets ${n > 1 ? n + " x " : ""}${o.name}.</p>`.replace(/<(?!\/?p>)/g, "&lt;"),
  });
  return { name: o.name };
}

// ---------- Content browser ----------
// The game system's items and creatures, for the DM in the 3D client: the
// world's own documents and every compendium's. Another backend (no Foundry)
// would offer the same five calls: listContent, contentEnemy, giveItem,
// createItem and saveLoot/loadLoot.

async function listContent({ kind, query, source }) {
  const docName = kind === "enemies" ? "Actor" : "Item";
  const q = String(query || "").toLowerCase().trim();
  // Only actors that can fight: in Mörk Borg creatures and followers (containers and
  // misery trackers have no HP); in other systems anything but player characters.
  const skipActor = (t) => (game.system.id === "morkborg" ? !["creature", "follower"].includes(t) : t === "character");
  const out = [];
  let total = 0;
  const add = (src, id, name, type) => {
    if (docName === "Actor" && skipActor(type)) return;
    if (q && !String(name).toLowerCase().includes(q)) return;
    total++;
    out.push({ src, id, name: String(name), type: String(type || "") });
  };
  if (source !== "packs") {
    for (const d of docName === "Actor" ? game.actors : game.items) if (!d.getFlag("foundry3d", "draft")) add("world", d.id, d.name, d.type);
  }
  const packs = {}, unread = [];
  if (source !== "world") {
    for (const pack of game.packs) {
      if (pack.documentName !== docName) continue;
      try {
        for (const e of await pack.getIndex({ fields: ["type"] })) add(pack.collection, e._id, e.name, e.type);
        packs[pack.collection] = String(pack.metadata.label || pack.collection);
      } catch (e) {
        unread.push(String(pack.metadata.label || pack.collection));
        console.warn(`foundry3d: the compendium ${pack.collection} could not be read: ${e.message}`);
      }
    }
  }
  out.sort((a, b) => a.name.localeCompare(b.name));
  const used = new Set(out.map((e) => e.src));
  const types = (globalThis.Item?.TYPES || Object.keys(game.documentTypes?.Item || {})).filter((t) => t !== "base");
  return {
    kind, list: out, total, unread,
    packs: Object.fromEntries(Object.entries(packs).filter(([k]) => used.has(k))),
    itemTypes: kind === "items" ? types : [],
  };
}

// A creature for placing: a world actor as it is, or a compendium one imported
// once into the "3D Enemies" folder (found again by its source). Returns its id.
async function contentEnemy({ src, id }) {
  if (src === "world") {
    const a = game.actors.get(id);
    if (!a) throw new Error("That creature is no longer in Foundry.");
    return { id: a.id, name: a.name };
  }
  const pack = game.packs.get(src);
  if (!pack || pack.documentName !== "Actor") throw new Error("That compendium is gone.");
  const source = `Compendium.${pack.collection}.Actor.${id}`;
  const had = game.actors.find((a) => a.getFlag("foundry3d", "sourceId") === source);
  if (had) return { id: had.id, name: had.name };
  const doc = await pack.getDocument(id);
  if (!doc) throw new Error("That creature is not in the compendium any more.");
  let folder = game.folders.find((f) => f.type === "Actor" && f.name === "3D Enemies");
  if (!folder) folder = await Folder.create({ name: "3D Enemies", type: "Actor" });
  const o = game.actors.fromCompendium(doc); // drops id, folder, sort and ownership; keeps its source
  o.folder = folder.id;
  o.flags = { ...(o.flags || {}), foundry3d: { ...(o.flags?.foundry3d || {}), sourceId: source } };
  const a = await Actor.create(o);
  return { id: a.id, name: a.name };
}

// A new world item made by the DM in the 3D client (folder "3D Items").
async function createItem({ name, type, description }) {
  const types = (globalThis.Item?.TYPES || Object.keys(game.documentTypes?.Item || {})).filter((t) => t !== "base");
  if (!types.includes(type)) throw new Error("Unknown item type: " + type);
  let folder = game.folders.find((f) => f.type === "Item" && f.name === "3D Items");
  if (!folder) folder = await Folder.create({ name: "3D Items", type: "Item" });
  const esc = (t) => t.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const data = { name, type, folder: folder.id };
  if (description) data.system = { description: description.split(/\n\s*\n/).map((p) => `<p>${esc(p).replace(/\n/g, "<br>")}</p>`).join("") };
  let item;
  try {
    item = await Item.create(data);
  } catch {
    delete data.system; // a system without a description field
    item = await Item.create(data);
  }
  return { src: "world", id: item.id, name: item.name, type: item.type };
}

// Items lying in a 3D scene (the DM's "Place in world"), kept with the scene's triggers.
async function saveLoot({ fileName, loot }) {
  let entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
  if (!entry) {
    entry = await JournalEntry.create({
      name: "3D triggers: " + fileName,
      ownership: { default: 0 },
      flags: { foundry3d: { logicFor: fileName } },
    });
  }
  await entry.update({ "flags.foundry3d.loot": JSON.stringify(loot) });
  return true;
}

async function loadLoot({ fileName }) {
  const entry = game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === fileName);
  try {
    const loot = JSON.parse(entry?.getFlag("foundry3d", "loot") || "[]");
    if (Array.isArray(loot)) return loot;
  } catch {
    // damaged: none
  }
  return [];
}

async function checkSession() {
  return {
    ready: !!game.ready,
    isGM: !!game.user?.isGM,
    systemId: game.system?.id,
    world: game.world?.title,
    worldId: game.world?.id,
    moduleActive: !!game.modules.get("foundry3d")?.active,
    noCanvas: (() => {
      try {
        return !!game.settings.get("core", "noCanvas");
      } catch {
        return true; // setting not there in this Foundry version: skip it
      }
    })(),
  };
}

// ---------- Making characters in the 3D client ----------
// rules = rules-bot/characters.json (editable data, per game system id). Nothing
// here knows a game system: a system's own generator is used only when that file
// names one for the system the world runs.

// What a new character can be: the system's actor types, the default type, the
// system's own generator (if any) with its choices, and the player's own characters.
async function charOptions({ userId, rules, npc }) {
  const user = game.users.get(userId);
  if (!user) throw new Error("Unknown Foundry user.");
  const sys = game.system.id;
  const r = { ...(rules?.default || {}), ...(rules?.[sys] || {}) };
  const types = (globalThis.Actor?.TYPES || Object.keys(game.documentTypes?.Actor || {})).filter((t) => t !== "base");
  if (types.length === 0) throw new Error("This game system has no actor types.");
  const playerType = types.includes(r.playerType) ? r.playerType : types.includes("character") ? "character" : types[0];
  const named = (Array.isArray(r.playerTypes) ? r.playerTypes : []).filter((t) => types.includes(t));
  const playerTypes = named.length ? named : [playerType];
  const offered = npc ? types.filter((t) => !(r.notCreatures || []).includes(t)) : playerTypes;
  const npcType = types.includes(r.npcType) ? r.npcType : types.find((t) => t !== playerType) || playerType;
  const label = (t) => {
    const key = CONFIG.Actor?.typeLabels?.[t];
    const l = key ? game.i18n.localize(key) : "";
    return String(l || t).slice(0, 40);
  };
  let builder = null;
  const b = r.builder;
  if (!npc && b && typeof b.module === "string" && typeof b.choices === "string") {
    try {
      const mod = await import(foundry.utils.getRoute(b.module));
      const res = await mod[b.choices]();
      const choices = [];
      const add = (d, group) => {
        if (d && d.uuid) choices.push({ id: d.uuid, name: String(d.name || "?").slice(0, 60), group: String(group || "").slice(0, 40) });
      };
      if (res instanceof Map) for (const [g, ds] of res) for (const d of ds || []) add(d, g);
      else if (Array.isArray(res)) for (const d of res) add(d, "");
      if (choices.length > 0) builder = { label: String(b.label || "The system's generator").slice(0, 60), choices };
    } catch (e) {
      console.warn("foundry3d: the system's character generator could not be loaded: " + e.message);
    }
  }
  const owned = npc ? [] : game.actors
    .filter((a) => (a.testUserPermission(user, "OWNER") || (a.type === "character" && a.name.toLowerCase() === String(user.name).toLowerCase())) && !a.getFlag("foundry3d", "npc") && !a.getFlag("foundry3d", "enemyType") && !a.getFlag("foundry3d", "sourceId"))
    .filter((a) => playerTypes.includes(a.type) || a.id === user.character?.id)
    .map((a) => ({ id: a.id, name: String(a.name), type: a.type, current: a.id === user.character?.id }));
  return {
    npc: !!npc, system: sys, systemTitle: String(game.system.title || sys).slice(0, 60),
    types: offered.map((t) => ({ id: t, label: label(t) })),
    defaultType: npc ? npcType : playerType, builder, owned,
  };
}

// A new actor from the system's own template (Foundry fills in the system's
// defaults), optionally rolled by the system's generator. A player's becomes
// theirs (owner) and, with assign, their assigned character; an NPC goes in folder "3D NPCs".
//
// draft: a rolled character the player is still looking at. It belongs to nobody yet
// (flag foundry3d.draft = "<user id> <roll id>", also on companions the generator makes),
// until charKeep hands it over or charDrop throws it away. Returns what to show of it.
async function charCreate({ userId, name, type, choice, rules, npc, attitude, assign, draft }) {
  const user = game.users.get(userId);
  if (!user) throw new Error("Unknown Foundry user.");
  const types = (globalThis.Actor?.TYPES || Object.keys(game.documentTypes?.Actor || {})).filter((t) => t !== "base");
  if (!types.includes(type)) throw new Error("This game system has no actor type " + type + ".");
  const r = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) };
  // (the same list as in charOptions)
  if (!npc && type !== (r.playerType || "character") && !(r.playerTypes || []).includes(type) && types.includes(r.playerType || "character")) {
    throw new Error("Players can't play the type " + type + ".");
  }
  const D = CONST.TOKEN_DISPOSITIONS;
  const data = { name: name || (npc ? "New NPC" : user.name), type };
  if (npc) {
    let folder = game.folders.find((f) => f.type === "Actor" && f.name === "3D NPCs");
    if (!folder) folder = await Folder.create({ name: "3D NPCs", type: "Actor" });
    data.folder = folder.id;
    data.flags = { foundry3d: { npc: true } };
    data.prototypeToken = { disposition: attitude === "enemy" ? D.HOSTILE : attitude === "neutral" ? D.NEUTRAL : D.FRIENDLY };
  } else {
    if (draft) data.flags = { foundry3d: { draft } };
    data.ownership = { default: 0, ...(draft ? {} : { [userId]: CONST.DOCUMENT_OWNERSHIP_LEVELS.OWNER }) };
    data.prototypeToken = { actorLink: true, disposition: D.FRIENDLY };
  }
  const actor = await Actor.create(data);
  let note = "";
  const b = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) }.builder;
  if (choice && !npc && b && typeof b.module === "string" && typeof b.apply === "string") {
    const dice3d = game.dice3d; // Dice So Nice can stall the headless page
    if (dice3d) game.dice3d = undefined;
    // (Actors with a flag of ours are the bot's other work, not the generator's.)
    const hook = draft && Hooks.on("preCreateActor", (a) => {
      if (!a.flags?.foundry3d) a.updateSource({ "flags.foundry3d.draft": draft });
    });
    try {
      const doc = await fromUuid(String(choice));
      if (!doc) throw new Error("that choice is gone");
      const mod = await import(foundry.utils.getRoute(b.module));
      await mod[b.apply](actor, doc);
      if (name && actor.name !== name) await actor.update({ name }); // the player's name wins over a rolled one
    } catch (e) {
      if (draft) {
        for (const a of game.actors.filter((x) => x.getFlag("foundry3d", "draft") === draft)) await a.delete();
        throw new Error("The system's generator failed: " + e.message);
      }
      note = "The system's generator failed (" + e.message + "), so the character starts blank.";
    } finally {
      if (draft) Hooks.off("preCreateActor", hook);
      if (dice3d) game.dice3d = dice3d;
    }
  }
  if (!npc && assign) await user.update({ character: actor.id });
  const made = { src: "world", id: actor.id, name: actor.name, type: actor.type, note };
  if (!draft) return made;
  let hud = null; // hit points, tests and resources, by the game system's rules
  try {
    hud = globalThis.foundry3dRules?.hud?.({ actor }) || null;
  } catch (e) {
    console.error("The rules module's hud failed: " + e.message);
  }
  const el = document.createElement("div");
  const plain = (html) => {
    el.innerHTML = String(html || "").replace(/\s+/g, " ").replace(/<\/(p|div|li|h\d)>|<br\s*\/?>/gi, "\n");
    return el.textContent.replace(/[^\S\n]+/g, " ").replace(/\s*\n\s*/g, "\n").trim();
  };
  const text = actor.system?.description;
  return {
    ...made,
    health: hud?.health || null,
    tests: (hud?.tests || []).map((x) => String(x.label)),
    resources: (hud?.resources || []).map((x) => `${x.name} ${x.value}`),
    items: actor.items.contents.map((i) => ({ name: String(i.name), type: String(i.type), n: Number(i.system?.quantity) || 1 })),
    companions: game.actors.filter((a) => a !== actor && a.getFlag("foundry3d", "draft") === draft).map((a) => a.name),
    text: plain(typeof text === "string" ? text : text?.value).slice(0, 4000),
  };
}

// The player plays the character they rolled (charCreate with draft): now it is theirs.
async function charKeep({ userId, id, name, assign }) {
  const actor = game.actors.get(id);
  const draft = actor?.getFlag("foundry3d", "draft");
  if (!draft) throw new Error("That roll is gone. Roll again.");
  await actor.update({
    ownership: { ...actor.ownership, [userId]: CONST.DOCUMENT_OWNERSHIP_LEVELS.OWNER },
    ...(name ? { name, "prototypeToken.name": name } : {}),
  });
  for (const a of game.actors.filter((x) => x.getFlag("foundry3d", "draft") === draft)) await a.unsetFlag("foundry3d", "draft");
  if (assign) await game.users.get(userId).update({ character: id });
  return { id, name: actor.name, note: "" };
}

// Throws away rolled characters nobody took: of one player (userId), or all of them;
// keep = the roll that stays.
async function charDrop({ userId = "", keep = "" }) {
  const old = game.actors.filter((a) => {
    const draft = String(a.getFlag("foundry3d", "draft") || "");
    return draft && draft !== keep && (!userId || draft.startsWith(userId + " "));
  });
  for (const a of old) await a.delete();
}

// Every player and what they own: characters of the world, and creatures in this 3D scene.
// Foundry's own ownership decides, so what is shared there counts here. (A creature
// needs the player's own entry: one that is open to everybody is nobody's.)
async function parties({ sceneId, sceneTag, rules }) {
  const r = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) };
  const own = (doc, user) => Number(doc?.ownership?.[user.id] ?? -1);
  const rule = globalThis.foundry3dRules?.fallen;
  const dead = (a) => (a && rule ? rule({ actor: a })?.state === "dead" : Number(a?.system?.hp?.max ?? 0) > 0 && Number(a?.system?.hp?.value ?? 0) <= 0);
  const flag = (a, k) => a.getFlag("foundry3d", k);
  // (the same list as in ownCharacter)
  const types = (globalThis.Actor?.TYPES || Object.keys(game.documentTypes?.Actor || {})).filter((t) => t !== "base");
  const named = [r.playerType || "character", ...(r.playerTypes || [])].filter((t) => types.includes(t));
  const playable = named.length ? named : types.slice(0, 1);
  const actors = game.actors.filter((a) => playable.includes(a.type) && !flag(a, "npc") && !flag(a, "enemyType") && !flag(a, "sourceId"));
  const tokens = (game.scenes.get(sceneId)?.tokens || []).filter((t) => t.flags?.foundry3d?.enemy && !t.flags.foundry3d.body && !t.hidden && t.actor && (t.flags.foundry3d.scene || "") === sceneTag);
  return game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER).map((u) => ({
    userId: u.id,
    list: [
      ...actors.filter((a) => (own(a, u) >= 0 ? own(a, u) : Number(a.ownership?.default ?? 0)) >= 3)
        .map((a) => ({ actorId: a.id, tokenId: "", enemy: false, name: a.name, type: a.type, dead: dead(a) })),
      ...tokens.filter((t) => own(t.actor, u) >= 3)
        .map((t) => ({ actorId: t.actorId, tokenId: t.id, enemy: true, name: t.name, type: t.actor.type, dead: dead(t.actor) })),
    ],
  }));
}

// The players' dead characters, for the gravestones (client graves.gd). busy: actors a
// player is still in, no gravestone yet. how: actor id -> who struck the last blow.
// set: { on } shows them or not in this world, { gone: [actor ids] } takes some away for good.
// Flag foundry3d.grave = { n: its place, how, gone }; it goes when the character lives again.
async function graves({ rules, busy, how, set }) {
  if (typeof set?.on === "boolean") await game.user.setFlag("foundry3d", "graves", set.on);
  const r = { ...(rules?.default || {}), ...(rules?.[game.system.id] || {}) };
  const rule = globalThis.foundry3dRules?.fallen;
  const flag = (a, k) => a.getFlag("foundry3d", k);
  const players = game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER);
  const actors = game.actors.filter((a) => [r.playerType || "character", ...(r.playerTypes || [])].includes(a.type)
    && !flag(a, "npc") && !flag(a, "enemyType") && !flag(a, "sourceId") && !flag(a, "draft")
    && players.some((u) => Number(a.ownership?.[u.id] ?? a.ownership?.default ?? 0) >= 3));
  const used = new Set(actors.map((a) => flag(a, "grave")).filter((g) => g && !g.gone).map((g) => g.n));
  const list = [];
  const down = [];
  for (const a of actors) {
    const hp = a.system?.hp;
    const f = rule ? rule({ actor: a }) : Number(hp?.max ?? 0) > 0 && Number(hp?.value ?? 0) <= 0 ? { state: "dead" } : null;
    if (f) down.push(a.id);
    let g = flag(a, "grave");
    if (f?.state !== "dead") {
      if (g) await a.unsetFlag("foundry3d", "grave");
      continue;
    }
    if (busy.includes(a.id)) continue;
    if (!g) {
      let n = 0;
      while (used.has(n)) n++;
      used.add(n);
      g = { n, how: how[a.id]?.how || "", by: how[a.id]?.by || "" }; // by: a creature
      await a.setFlag("foundry3d", "grave", g);
    }
    if (set?.gone?.includes(a.id)) {
      await a.setFlag("foundry3d", "grave", { gone: true });
      continue;
    }
    if (!g.gone) list.push({ id: a.id, n: g.n, name: a.name, what: String(f.who || ""), how: g.how || "", ...(g.by ? { by: g.by } : {}) });
  }
  return { on: flag(game.user, "graves") !== false, list: list.sort((a, b) => a.n - b.n), down };
}

// Whose a character (actorId) or a creature in the scene (tokenId: its own copy of the actor)
// is: every player with { id, name, active, on }. With userId, first gives it to them or takes it back.
async function charOwners({ sceneId, actorId, tokenId, userId, on }) {
  const actor = tokenId ? game.scenes.get(sceneId)?.tokens.get(tokenId)?.actor : game.actors.get(actorId);
  if (!actor) throw new Error("That character is no longer in Foundry.");
  if (userId) {
    if (!game.users.get(userId)) throw new Error("Unknown Foundry user.");
    // The whole list: a creature's copy starts without one of its own.
    await actor.update({ ownership: { ...actor.ownership, [userId]: on ? CONST.DOCUMENT_OWNERSHIP_LEVELS.OWNER : 0 } });
  }
  return {
    list: game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER)
      .map((u) => ({ id: u.id, name: u.name, active: !!u.active, on: Number(actor.ownership?.[u.id] ?? actor.ownership?.default ?? 0) >= 3 })),
  };
}

// The character a player was in last ("" = the one they join with), for their next join.
async function setPlaying({ userId, id }) {
  await game.users.get(userId)?.update({ "flags.foundry3d.playing": id });
}

// Living creatures in these 3D scenes that belong to a player. (The dead stay where they are.)
async function ownedCreatures({ sceneId, scenes }) {
  const dead = (a) => Number(a?.system?.hp?.max ?? 0) > 0 && Number(a?.system?.hp?.value ?? 0) <= 0;
  const scene = game.scenes.get(sceneId);
  const size = scene.grid.size;
  const d = scene.dimensions;
  const players = game.users.filter((u) => u.role < CONST.USER_ROLES.GAMEMASTER);
  return scene.tokens
    .filter((t) => t.flags?.foundry3d?.enemy && !t.flags.foundry3d.body && !t.hidden && !dead(t.actor) && scenes.includes(t.flags.foundry3d.scene || "") && players.some((u) => t.actor?.ownership?.[u.id] === 3))
    .map((t) => ({
      id: t.id, scene: t.flags.foundry3d.scene || "", rot: Number(t.flags.foundry3d.rot) || 0,
      x: (t.x + (t.width * size) / 2 - d.sceneX - d.sceneWidth / 2) / size,
      z: (t.y + (t.width * size) / 2 - d.sceneY - d.sceneHeight / 2) / size,
      y: (Number(t.elevation) || 0) / (scene.grid.distance || 1),
    }));
}

// A creature goes to another 3D scene.
async function enemyScene({ sceneId, id, scene }) {
  const tokens = game.scenes.get(sceneId)?.tokens;
  // Its number while its name is hidden may be another one's there.
  const there = (tokens || []).filter((t) => t.id !== id && t.flags?.foundry3d?.enemy && (t.flags.foundry3d.scene || "") === scene).map((t) => Number(t.flags.foundry3d.unknown) || 0);
  const clash = there.includes(tokens?.get(id)?.flags?.foundry3d?.unknown);
  await tokens?.get(id)?.update({ "flags.foundry3d.scene": scene, ...(clash ? { "flags.foundry3d.unknown": Math.max(...there) + 1 } : {}) });
}

async function disableCanvas() {
  // The bot never needs to draw the map; skipping it saves a lot of CPU.
  await game.settings.set("core", "noCanvas", true);
}

module.exports = {
  installRolls,
  installAreas,
  setArea,
  rollHistory,
  rollShow,
  rollsHidden,
  uploadLibraryFile,
  loadEyes,
  saveEyes,
  charOptions,
  charCreate,
  charKeep,
  charDrop,
  parties,
  charOwners,
  graves,
  setPlaying,
  ownedCreatures,
  enemyScene,
  saveAsset,
  splash,
  listPictures,
  importApply,
  syncScene,
  enemyPlace,
  kindActors,
  enemyMove,
  behaveSet,
  startNames,
  showNames,
  enemiesMove,
  possessInfo,
  enemyDelete,
  spawnedEnemies,
  deleteScene,
  enemySetHp,
  enemyAdjustHp,
  flowStep,
  abilities,
  enemyRanges,
  hurt,
  changedActors,
  fallen,
  deathSeen,
  combatStart,
  combatPartyRoll,
  combatRoll,
  combatBegin,
  combatState,
  combatNext,
  combatAdd,
  combatRemove,
  combatEnd,
  initiativeMode,
  actorSnapshot,
  actorRestore,
  tokenPosition,
  sheetData,
  sheetAction,
  saveLogic,
  getLook,
  enemySetHeight,
  enemySetLook,
  enemyLooks,
  artPaths,
  setLook,
  loadLogic,
  triggerTest,
  triggerHp,
  giveItem,
  listContent,
  contentEnemy,
  createItem,
  saveLoot,
  loadLoot,
  ABILITIES,
  joinCharacter,
  ownCharacter,
  assignCharacter,
  moveToken,
  setCheckpoint,
  tokenVision,
  getPositions,
  hideToken,
  toggleTorch,
  rollAbility,
  installCards,
  checkSession,
  disableCanvas,
  userInfo,
  listScenes,
  listTextures,
  listSounds,
  browseSounds,
  saveModel,
  getMacros,
  setMacros,
  actorAbilities,
  macroChat,
  actorAdjustHp,
  enemySheet,
  runRule,
  rollDice,
  saveScene,
  loadScene,
  scenePath,
};
