// Rules bot: logs into Foundry as its own GM user in a headless browser and
// does everything for the players. Godot clients talk to it through Foundry's
// own connection (the "foundry3d" module's messages), so no extra port is needed.
//
//   node bot.js     (needs Foundry running, the world launched, and the foundry3d module enabled)

const fs = require("fs");
const path = require("path");
const zlib = require("zlib");
const F = require("./foundry.js");
const Stats = require("./stats.js");
const Files = require("./files.js");
const Bodies = require("./bodies.js");
const CleanUp = require("./cleanup.js");
const Chat = require("./chat.js");
const Journal = require("./journal.js");
const Story = require("./story.js");
const Trade = require("./trade.js");
const Placing = require("./placing.js");
const Throwing = require("./throwing.js");
const Clock = require("./clock.js");
const Campaign = require("./campaign.js");
const Fill = require("./fill.js");
const Joins = require("./joins.js");
const Rename = require("./rename.js");
const Turns = require("./turns.js");
const Acts = require("./acts.js");
const { Keep } = require("./keep.js");
const Ground = require("./ground.js");
const Looks = require("./looks.js");
const Status = require("./status.js");
const T = require("./triggers.js");
const Behave = require("./behave.js");
const Groups = require("./groups.js");
const Riders = require("./riders.js");
const Companions = require("./companions.js");
const NewCharacters = require("./new_characters.js");
const BigPictures = require("./big_pictures.js");
const SharedModels = require("./shared_models.js");
const Followers = require("./followers.js");
const Travel = require("./travel.js");
const Mac = require("./macros.js");
const Buttons = require("./buttons.js");
const Imp = require("./sheet_import.js");
const { Library } = require("./library.js");
const Models = require("./models");
const Permits = require("./permits.js");
const { PlayerLogs } = require("./player_logs.js");
const Systems = require("./systems.js");
const { Music, cleanMix, cleanCombat } = require("./music.js");

const MODULE_EVENT = "module.foundry3d";
const configPath = path.join(__dirname, "config.json");

// The game client can start this bot itself (Join as GM). It then passes the
// server and the bot's login in FOUNDRY3D_* environment variables, which win over
// config.json; config.json is only needed when the bot is started by hand.
function loadConfig() {
  const defaults = JSON.parse(
    fs.readFileSync(path.join(__dirname, "config.example.json"), "utf8")
  );
  const file = fs.existsSync(configPath) ? JSON.parse(fs.readFileSync(configPath, "utf8")) : null;
  const env = {};
  if (process.env.FOUNDRY3D_URL) env.foundryUrl = process.env.FOUNDRY3D_URL;
  if (process.env.FOUNDRY3D_BOT_USER) env.botUser = process.env.FOUNDRY3D_BOT_USER;
  if (process.env.FOUNDRY3D_BOT_PASSWORD !== undefined) env.botPassword = process.env.FOUNDRY3D_BOT_PASSWORD;
  if (!file && !env.foundryUrl) {
    console.error(
      "Missing config.json. Copy config.example.json to config.json and fill in the bot's Foundry user and password."
    );
    process.exit(1);
  }
  return { ...defaults, ...(file || {}), ...env };
}

const config = loadConfig();

// Started by the game client: stop when the client closes (its pipe to us ends).
if (process.env.FOUNDRY3D_CHILD) {
  process.stdin.on("end", () => process.exit(0));
  process.stdin.on("error", () => process.exit(0));
  process.stdin.resume();
}
// Told to stop: without this the browser would close and be opened again (comeBack).
for (const s of ["SIGINT", "SIGTERM", "SIGHUP"]) process.on(s, () => process.exit(0));

// ---------- Foundry side ----------

// tab = the bot's browser tab. page = the same while Foundry is in it with everything set up;
// null while the connection is lost (see "The connection to Foundry").
let tab = null;
let page = null;
let gameSystem = { id: "", title: "", can: [], data: {}, importer: null }; // the rules module in use (systems.js start); can = the rules it has
let initiative = "party"; // or "individual": the GM's choice for the next fight

const foundryBase = () => config.foundryUrl.replace(/\/+$/, "");

async function startFoundry() {
  await openTab();
  console.log("Opening Foundry at " + foundryBase());
  // Foundry can be slow to answer right after it starts (or while it is busy),
  // so the join page gets a long wait and a few more tries.
  await gotoWithRetry(foundryBase() + "/join");
  await logIn();
  await install();
}

// The browser and its one tab.
async function openTab() {
  const { chromium } = require("playwright");
  const profileDir = path.join(__dirname, ".browser-profile");
  let context;
  try {
    context = await chromium.launchPersistentContext(profileDir, {
      headless: !config.showBrowser,
      chromiumSandbox: true,
    });
  } catch (e) {
    // The browser's own protection can't start on this computer, so try without it.
    console.warn("The browser's own protection can't be used on this computer: " + (e && e.message ? e.message.split("\n")[0] : String(e)));
    context = await chromium.launchPersistentContext(profileDir, {
      headless: !config.showBrowser,
    });
  }
  try {
    await useTab(context, context.pages()[0] || (await context.newPage()));
  } catch (e) {
    await context.close().catch(() => {}); // or the next try couldn't open it
    throw e;
  }
}

async function useTab(context, mine) {
  // Messages and connection changes inside the Foundry tab are passed to this script.
  await mine.exposeFunction("__f3dIncoming", (data, sender) => onMessage(data, sender));
  await mine.exposeFunction("__f3dRoll", (entry) => onRoll(entry));
  await mine.exposeFunction("__f3dJournal", () => tellHandouts().catch((e) => console.warn("Could not read the journal: " + e.message)));
  await mine.exposeFunction("__f3dClock", (r) => clock.heard(r));
  await mine.exposeFunction("__f3dUser", (userId, connected) => onUserConnection(userId, connected));
  await mine.exposeFunction("__f3dGone", (n, why) => { if (n === visit) lost("connection closed: " + why); });

  const closed = (why) => () => {
    if (tab !== mine) return;
    tab = null; // the next try opens a new one
    lost(why);
    context.close().catch(() => {});
  };
  tab = mine;
  mine.on("close", closed("its tab was closed"));
  mine.on("crash", closed("its tab crashed"));
  // Foundry's own page goes elsewhere when it gives up on the connection, and when its world is closed.
  // (Also said for a step within the same page, where everything of ours is still there.)
  mine.on("framenavigated", async (frame) => {
    if (!page || frame !== mine.mainFrame()) return;
    const n = visit;
    const still = await mine.evaluate((v) => window.f3dVisit === v, n).catch(() => false);
    if (!still && n === visit) lost("its page went elsewhere");
  });
}

// From Foundry's join page (or its game page, when it still knows us) to the running game.
async function logIn() {
  const base = foundryBase(), page = tab;
  if (!page.url().includes("/join") && !page.url().includes("/game")) {
    throw new Error(
      "Foundry did not show its join page (it showed " +
        page.url() +
        "). Launch your world in Foundry first."
    );
  }

  if (page.url().includes("/join")) {
    // Foundry v14 builds the join form with JavaScript after the page loads, and
    // the user field has changed between builds: a text box on some (e.g. 14.367),
    // a dropdown on others. Wait for it, then handle whichever is there.
    const USER_FIELD =
      '#join-username, select[name="userId"], select[name="userid"], input[name="username"]';
    let field;
    try {
      field = page.locator(USER_FIELD).first();
      await field.waitFor({ state: "visible", timeout: 30000 });
    } catch {
      throw new Error(
        "Foundry's join form did not appear within 30 seconds. Check that the world is launched and that " +
          base + "/join shows the join form in a normal browser."
      );
    }

    const tag = await field.evaluate((el) => el.tagName.toLowerCase());
    if (tag === "select") {
      // Dropdown builds: wait until it has users, then pick ours by name.
      await page.waitForFunction(
        (sel) => {
          const s = document.querySelector(sel);
          return !!s && [...s.options].some((o) => o.value);
        },
        USER_FIELD,
        { timeout: 30000 }
      ).catch(() => {});
      const users = await field.evaluate((s) =>
        [...s.options]
          .filter((o) => o.value)
          .map((o) => ({ value: o.value, name: o.textContent.trim(), disabled: o.disabled }))
      );
      const wanted = String(config.botUser || "").trim().toLowerCase();
      const match = users.find((u) => u.name.toLowerCase() === wanted);
      if (!match) {
        throw new Error(
          "Foundry has no user named '" + config.botUser + "'. Users found: " +
            (users.map((u) => u.name).join(", ") || "none") +
            ". Create it (Gamemaster role) or fix botUser in config.json."
        );
      }
      if (match.disabled) {
        throw new Error(
          "'" + match.name + "' is already logged into Foundry somewhere else. Log that session out, then start the bot again."
        );
      }
      await field.selectOption(match.value);
    } else {
      // Text-box builds: type the name.
      await field.fill(String(config.botUser || ""));
    }

    const form = field.locator("xpath=ancestor::form");
    await form.locator('input[type="password"]').first().fill(config.botPassword || "");
    await form.locator('button[name="join"], button[type="submit"]').first().click();
    await page.waitForURL(/\/game/, { timeout: 30000 }).catch(() => {
      throw new Error(
        "Could not log in as '" + config.botUser + "'. Check the name and password in config.json, and that this user isn't already logged in somewhere else."
      );
    });
  }

  await waitForGame();
}

// Puts everything of ours into Foundry's page. All of it is gone with the page, so this is done anew
// after every lost connection.
async function install() {
  const n = ++visit;
  entering = true;
  broke = false;
  let s = await tab.evaluate(F.checkSession);
  if (!s.isGM) throw new Error("'" + config.botUser + "' must be a Gamemaster user in Foundry.");
  if (!s.noCanvas) {
    await tab.evaluate(F.disableCanvas);
    await tab.reload({ waitUntil: "domcontentloaded", timeout: 90000 });
    await waitForGame();
    s = await tab.evaluate(F.checkSession);
  }
  if (!s.moduleActive) {
    throw new Error(
      "The 'foundry3d' module is not enabled in this world. Install it (see README) and enable it under Manage Modules."
    );
  }
  if (worldId && s.worldId !== worldId) {
    // Everything we know belongs to the world we were in.
    console.error(`Foundry runs another world now ('${s.world}'). Join as GM again.`);
    process.exit(3); // (the game starts us again after anything else)
  }
  worldId = s.worldId;
  await tab.evaluate(({ n }) => {
    window.f3dVisit = n;
    game.socket.on("disconnect", (why) => window.__f3dGone(n, String(why)));
    if (!game.socket.connected) throw new Error("The connection to Foundry was lost again.");
  }, { n });
  // The rules of the world's game system: systems/<system id>/ (systems.js).
  gameSystem = await Systems.start(tab, s.systemId, config.lightRules ? { rules: { light: config.lightRules } } : {});
  await learnSystem(tab);
  await tab.evaluate((torch) => Object.assign(foundry3dCore.plainTorch, torch), { bright: TORCH.bright * Systems.METRES, dim: TORCH.dim * Systems.METRES, color: TORCH.color.slice(1) });
  await tab.evaluate(F.installRolls);
  await tab.evaluate(F.installAreas, Systems.METRES);
  await tab.evaluate(F.installCards);
  await tab.evaluate(Turns.install, Systems.METRES);
  await tab.evaluate(Acts.install);
  turnRules = readTurnRules(await tab.evaluate(Turns.rulesKept, {}));
  if (!ready && !kept) { // fights that were on when the rules bot was last stopped (takeUpFights)
    kept = keep.read(worldId);
    if (kept?.battle) [battle, music.war] = [kept.battle, kept.war]; // its music plays on
  }
  if (!fights.size && !kept) await tab.evaluate(Turns.sweep).catch((e) => console.warn("Could not end old changes of turns: " + e.message));
  await tab.evaluate(Journal.install);
  await tab.evaluate(Story.install);
  await tab.evaluate(Trade.install);
  await tab.evaluate(Placing.install);
  await tab.evaluate(Throwing.install);
  await tab.evaluate(Fill.install, Array.isArray(gameSystem.data.encounters?.levels) ? gameSystem.data.encounters.levels : Fill.LEVELS);
  await tab.evaluate(Clock.install);
  // A trade, or things taken from a body, cut off halfway: everybody has their things back, before anybody looks.
  await tab.evaluate(Trade.run, { what: "repair" }).catch((e) => console.warn("Could not put a trade back: " + e.message));
  hideRolls = await tab.evaluate(F.rollsHidden, {});
  for (const [id, e] of [...rollLog]) if (!e.kept) rollLog.delete(id); // (lines that aren't in Foundry's chat stay)
  for (const e of await tab.evaluate(F.rollHistory, { count: ROLLS_ON_JOIN })) {
    names.remember(e.c);
    rollLog.set(e.id, e);
  }
  initiative = await tab.evaluate(F.initiativeMode, {});

  senderTold = false; // (it may be another version of Foundry now)
  // Listen for the clients' messages and for players connecting or leaving.
  await tab.evaluate((event) => {
    // Foundry's server adds the id of the user who really sent it, after everything the sender put in.
    game.socket.on(event, (data, ...more) => {
      const sender = more.at(-1);
      window.__f3dIncoming(data, typeof sender === "string" && game.users.get(sender) ? sender : "");
    });
    Hooks.on("userConnected", (user, connected) => window.__f3dUser(user.id, connected));
  }, MODULE_EVENT);

  if (n !== visit) throw new Error("The connection to Foundry was lost again.");
  page = tab;
  music.state ??= musicKeep.read(worldId); // what played when the rules bot was last stopped
  await music.start(page);
  resting = await foundry(F.resting);
  groups = await foundry(Groups.stored);
  if (page !== tab) throw new Error("The connection to Foundry was lost again.");
  worldName = s.world;
  entering = false;
}

// Opens a page, trying again (up to 4 times, waiting longer each time) when
// Foundry doesn't answer in time.
async function gotoWithRetry(url) {
  let last;
  for (let attempt = 1; attempt <= 4; attempt++) {
    try {
      return await goto(url);
    } catch (e) {
      last = e;
      console.warn(`Foundry didn't open in time (try ${attempt} of 4): ${e.message.split("\n")[0]}`);
      await new Promise((r) => setTimeout(r, 3000 * attempt));
    }
  }
  throw new Error("Foundry did not answer at " + url + " (" + (last ? last.message.split("\n")[0] : "no answer") + "). Is it running?");
}

// Something else can answer in Foundry's place, such as a tunnel's or proxy's error page.
async function goto(url) {
  const res = await tab.goto(url, { waitUntil: "domcontentloaded", timeout: 60000 });
  if (res && res.status() >= 400) throw new Error("the server answered with error " + res.status());
}

async function waitForGame() {
  const there = await tab.waitForFunction(() => (window.game && window.game.ready ? "yes" : /\/game\/?$/.test(location.pathname) ? "" : "no"), null, {
    timeout: 90000,
  });
  if ((await there.jsonValue()) !== "yes") throw new Error("Foundry left its game page while it was loading.");
}

// ---------- The connection to Foundry ----------
// When Foundry's own page loses the server, it tries again for a few seconds and then leaves for good.
// So as soon as the connection drops, for whatever reason, the bot goes back in by itself, for as
// long as it takes: with its old session if Foundry still knows it, else through the join form.
// Everything about the running game is kept here meanwhile (players, fights, scenes). What has
// to be done in Foundry waits; what was under way fails.

let visit = 0;       // counts the times we came into Foundry
let entering = false; // install is at work
let cutShort = null;  // ends waiting for it (comeBack)
let broke = false;    // ... and the connection was lost again meanwhile
let worldId = "";
let kept = null; // what was kept of the fights that were on when the rules bot was last stopped, until takeUpFights
let away = null;     // while the connection is lost: { since, back: a promise, done }

function lost(why) {
  visit++; // what the old page still says doesn't count
  if (!page) return; // known already
  page = null;
  if (entering) { // install notices
    broke = true;
    cutShort?.(new Error("The connection to Foundry was lost again."));
    return;
  }
  let done;
  away = { since: Date.now(), back: new Promise((r) => { done = r; }), done };
  console.warn(`Lost the connection to Foundry (${why}). Going back in as soon as it answers.`);
  comeBack();
}

async function comeBack() {
  let said = "";
  for (let attempt = 0; ; attempt++) {
    try {
      if (!tab) await openTab();
      await goto(foundryBase() + "/game");
      await logIn();
      // Something asked of Foundry just before the connection broke is never answered: don't wait for it.
      let over;
      await Promise.race([install(), new Promise((_, no) => {
        cutShort = no;
        over = setTimeout(() => { visit++; no(new Error("Foundry's page didn't get ready in time.")); }, 120000);
      })]).finally(() => { clearTimeout(over); cutShort = null; });
      break;
    } catch (e) {
      page = null;
      broke = false;
      const text = e.message.split("\n")[0];
      if (text !== said) console.warn("Not back in Foundry yet: " + text);
      said = text;
      await new Promise((r) => setTimeout(r, Math.min(10000, 1000 + 1000 * attempt)));
    }
  }
  console.log(`Back in Foundry after ${Math.round((Date.now() - away.since) / 1000)} seconds.`);
  const { done } = away;
  away = null;
  done();
  await resume().catch((e) => console.error("Could not bring everybody up to date: " + e.message));
}

// Back after a lost connection: who left meanwhile is gone, everybody else hears how things stand now.
async function resume() {
  const active = new Set(await foundry(() => game.users.filter((u) => u.active).map((u) => u.id)));
  const here = [...sessions.keys()].filter(isHere);
  for (const id of new Set([...here, ...dms.keys(), ...making.keys(), ...rolled.keys()])) if (!active.has(id)) onUserConnection(id, false);
  await goOnFights().catch((e) => console.warn("The fight can't go on yet: " + e.message));
  peopleSent.clear();
  partySent.clear();
  groupsTold.clear();
  for (const id of new Set([...dms.keys(), ...[...sessions.keys()].filter(isHere)])) {
    send({ to: id, type: "back" }); // what they asked for meanwhile didn't reach us
    send(levelsMessage(id));
    sendResting(id);
    send(mixMessage(id));
    send({ to: id, type: "hush", on: hushed });
    sendRollLog(id);
    send({ to: id, type: "looks", list: [...sessions].filter(([key]) => key !== id).map(([key, s]) => lookOf(key, s)) });
    flows.forget(id);
  }
  for (const id of dms.keys()) send({ to: id, type: "music-changed", list: [...music.all.values()], gone: [], fade: music.usual, combat: music.combat, lists: music.lists });
  combatMusic(true);
  if (!battle) music.run("fight", { on: false }).catch((e) => console.warn("Combat music: " + e.message)); // it may have ended just then
  await clock.back().catch((e) => console.warn("Could not read Foundry's world time: " + e.message));
  for (const sc of states.values()) if (isLive(sc.name)) await sendSceneState("all", sc);
  sendGraves("all");
  for (const [gm, d] of dms) {
    if (!d.view) continue;
    if (!isLive(d.view)) await sendSceneState(gm, stateNow(d.view));
    else tellBehave(stateNow(d.view), gm);
  }
  for (const key of sessions.keys()) if (!isAway(key)) await sendSheets(key).catch(() => {});
  flows.refresh();
  await tellHandouts().catch(() => {});
}

// Runs a function in Foundry's page. Without a connection it waits until there is one again.
async function foundry(fn, arg) {
  return foundryLong(fn, arg, 20000);
}

// Uploads can take a while (big model files): their own, longer time limit.
// An error that comes from the connection, not from what was asked, has cut = true.
async function foundryLong(fn, arg, ms) {
  const cut = (text) => Object.assign(new Error(text), { cut: true });
  while (away && !page && !broke) await away.back; // (install itself comes through here: it must not wait for its own end)
  if (!page) throw cut("The rules bot is not connected to Foundry.");
  const mine = visit;
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(cut("Foundry did not answer in time.")), ms);
  });
  try {
    return await Promise.race([page.evaluate(fn, arg), timeout]);
  } catch (e) {
    if (mine !== visit || /Execution context was destroyed|Target (page|crashed)|has been closed|Page crashed/.test(e.message)) {
      throw cut("The connection to Foundry was lost just then. Try again in a moment.");
    }
    throw e;
  } finally {
    clearTimeout(timer);
  }
}

// ---------- The dice log ----------
// Every roll of Foundry's chat, whoever made it there or here (foundry.js installRolls), goes to
// everyone who may see its chat message: all, or for a hidden one the GMs. Lines without dice are
// only kept here.
const ROLLS_ON_JOIN = 300; // how far back somebody who joins can read
const rollLog = new Map(); // id -> { id, t, to: null (all) or user ids, name, what, vs, dr, result, good, rolls, ... }
let hideRolls = false; // new rolls are only for the GMs, unless they say otherwise for one

// Runs something of foundry.js that rolls. One at a time in the page, so each chat message gets its own dice.
const withDice = (fn, arg, { hidden = hideRolls, name = "", as } = {}) =>
  foundryLong(`globalThis.foundry3dRolls.job(${JSON.stringify({ hidden, name, as })}, () => (${fn.toString()})(${JSON.stringify(arg)}))`, undefined, 60000);

const rollMessage = (to, list, more = {}) => ({ to, type: "roll-log", list: list.map(({ to: only, c, kept, ...e }) => ({ ...e, hidden: !!only, ...(only && !dms.has(to) ? { own: 1 } : {}) })), ...more }); // own: hidden, but not from them

function onRoll(e) {
  const old = rollLog.get(e.id);
  if (e.gone || (old && !old.to && e.to)) send({ to: "all", type: "roll-gone", id: e.id });
  if (e.gone) return void rollLog.delete(e.id);
  names.remember(e.c);
  if (old && JSON.stringify(old) === JSON.stringify(e)) return;
  rollLog.set(e.id, e);
  // fresh: whoever gets it for the first time sees the dice roll.
  const more = { fresh: !old || (!!old.to && !e.to) };
  if (!e.to) return void send(rollMessage("all", [e], more));
  for (const id of new Set([...dms.keys(), ...sessions.keys()])) if (e.to.includes(id)) send(rollMessage(id, [e], more));
}

// What went before, for somebody who joins: only what they may see, in pieces Godot can read.
// again: only the lines that name creatures, in place of those they have (names.js).
function sendRollLog(to, again = false) {
  const list = [...rollLog.values()].filter((e) => (!e.to || e.to.includes(to)) && (!again || names.mentions(e))).sort((a, b) => a.t - b.t).slice(-ROLLS_ON_JOIN);
  let part = [], size = 0;
  const out = [];
  for (const e of list) {
    const n = Buffer.byteLength(JSON.stringify(e));
    if (part.length && size + n > MAX_MESSAGE * 0.8) { out.push(part); part = []; size = 0; }
    part.push(e);
    size += n;
  }
  out.push(part);
  out.forEach((l, i) => send(rollMessage(to, l, again ? {} : { start: i === 0 })));
}

// ---------- Chat and dice of one's own (chat.js) ----------

// How Foundry names whoever writes or rolls: the character they are in, or a GM by their own name.
async function speakerOf(from) {
  const s = actingSession(from);
  if (!s && !dms.has(from)) throw new Error("Join first.");
  return s ? { scene: s.sceneId, actor: s.actorId, token: s.tokenId, alias: s.character.name } : { scene: null, actor: null, token: null, alias: dms.get(from).name };
}

// fn: Chat.roll or Chat.draw. show: who sees it (Chat.SHOW); while the GM hides new rolls, only the GMs.
async function ownDice(from, fn, arg, show) {
  const speaker = await speakerOf(from);
  const how = hideRolls ? "blind" : Object.values(Chat.SHOW).includes(show) ? show : "all";
  const gms = (await foundry(Chat.people)).filter((p) => p.gm).map((p) => p.id);
  const as = { author: from, speaker, whisper: how === "all" ? [] : how === "self" ? [from] : gms, blind: how === "blind" };
  await withDice(fn, arg, { hidden: false, as });
  if (how === "blind" && !dms.has(from)) send({ to: from, type: "roll", hidden: true });
}

// Whom one can whisper to: everybody in the world, with the character they are in.
const peopleSent = new Map(); // user id -> as text
const userNames = new Map(); // user id -> their name in Foundry
async function tellPeople() {
  const people = await foundry(Chat.people);
  for (const p of people) userNames.set(p.id, p.name);
  const list = people.map((p) => ({ ...p, who: p.gm ? "" : actingSession(p.id)?.character.name || "" }));
  const text = JSON.stringify(list);
  for (const id of [...dms.keys(), ...[...sessions.keys()].filter(isHere)]) {
    if (peopleSent.get(id) === text) continue;
    peopleSent.set(id, text);
    send({ to: id, type: "chat-people", list: list.filter((p) => p.id !== id) });
  }
}

// Foundry's journal, to whoever has opened the handouts in the game: again whenever it changes.
const handoutsOpen = new Set(); // user ids
async function tellHandouts(only = "") {
  for (const id of only ? [only] : handoutsOpen) {
    if (!dms.has(id) && !(sessions.has(id) && isHere(id))) continue;
    const list = Bodies.parts(await foundry(Journal.list, { userId: id, gm: dms.has(id) }), MAX_MESSAGE);
    list.forEach((part, i) => send({ to: id, type: "handouts", list: part, first: i === 0, last: i === list.length - 1 }));
  }
}

const gmIds = () => [...dms.keys()];
const logLine = (text, good, hidden) => onRoll({ kept: 1, id: "bot" + Date.now() + "-" + rollLog.size, t: Date.now(), text, good, rolls: [], to: hidden ? gmIds() : null });

// A player whose own roll is hidden is told that much.
function tellHidden(userId) {
  if (hideRolls && !dms.has(userId)) send({ to: userId, type: "roll", hidden: true });
}

// The asset library players download from (library.js).
const models = new Models.Models((arg) => foundryLong(F.saveModel, arg, 300000), (arg) => foundry(F.modelFiles, arg));
models.clean("", 24 * 3600 * 1000);
const library = new Library(config.foundryUrl, (arg) => foundryLong(F.uploadLibraryFile, arg, 300000));

// Music and ambience (music.js): everyone hears the mix, GMs see the playlists.
const musicKeep = new Keep(path.join(__dirname, "music.json"));
const mixMessage = (to, fades) => ({ to, type: "mix", ...music.mix(fades, soundScene(to)) });
// Where groups are in different scenes, each hears its own (`w` of music.js).
const soundScene = (user) => { const at = sceneSeen(user); return isLive(at) ? at : shownName(); };
// The scene a change of the music is for, for music.js.
const whereOf = (name) => ({ here: name, others: peopled().filter((n) => n !== name) });
function sendMix(fades) {
  const heard = Object.fromEntries([...music.playing.values()].filter((e) => e.w).map((e) => [e.id, e.w]));
  const text = JSON.stringify(heard);
  if (text === "{}" && !splitMix) return send(mixMessage("all", fades));
  splitMix = text !== "{}";
  for (const id of new Set([...dms.keys(), ...[...sessions.keys()].filter(isHere)])) send(mixMessage(id, fades));
}
let splitMix = false; // (after a split everybody hears once more, each their own, what stopped)
const music = new Music({
  foundry,
  onChange: (changed, gone) => { for (const id of dms.keys()) send({ to: id, type: "music-changed", list: changed, gone, fade: music.usual, combat: music.combat, lists: music.lists }); },
  onMix: sendMix,
  onLevels: () => send(levelsMessage("all")),
  onState: (state) => musicKeep.write(worldId, state),
});

// How things lie on floors, walls and ceilings (client resting.gd): kind -> { floor, wall, ceiling }.
let resting = {};
function sendResting(to) {
  const all = Object.entries(resting);
  for (let i = 0; i === 0 || i < all.length; i += 100) send({ to, type: "resting", first: i === 0, kinds: Object.fromEntries(all.slice(i, i + 100)) });
}

// The groups the GM made (groups.js): { id: name }.
let groups = {};
// Tells the GMs which there are, and who in the scene they look at is in them; only if that changed.
const groupsTold = new Map(); // GM -> what they were told last
function tellGroups() {
  for (const [gm, d] of dms) {
    if (!d.view) continue;
    const sc = states.get(d.view), who = [];
    const add = (key, list) => { const l = Groups.ids(groups, list); if (l.length) who.push([key, l]); };
    for (const b of sc?.beings.values() || []) if (!b.body) add("e:" + b.id, b.groups);
    for (const [key, s] of sessions) if (s.scene === d.view) add("p:" + key, s.groups);
    const text = JSON.stringify([d.view, groups, who]);
    if (groupsTold.get(gm) === text) continue;
    groupsTold.set(gm, text);
    const list = Object.entries(groups).sort((a, b) => a[1].localeCompare(b[1]));
    Bodies.parts(who, MAX_MESSAGE - JSON.stringify(list).length).forEach((part, i) => send({ to: gm, type: "groups", scene: d.view, first: i === 0, list, who: part }));
  }
}
const levelsMessage = (to) => ({ to, type: "levels", ...music.levels }); // the GM's volumes for everyone

// The world clock (clock.js): Foundry's world time.
const clock = new Clock.Clock({
  page: (what, arg) => foundry(({ what, arg }) => globalThis.f3dClock[what](arg), { what, arg }),
  onChange: () => send(clock.message("all")),
  onPass: (from, to) => {
    for (const sc of states.values()) {
      if (!isLive(sc.name)) continue;
      for (const t of sc.logic.triggers) {
        if (t.program.on !== "time" || !clock.passed(t.program.at, from, to)) continue;
        fireTrigger(sc, t, "scene", { kind: "scene", name: "the clock" }, 0, 0).catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`));
      }
    }
  },
});
setInterval(() => page && clock.tick(), 1000);

// "Stop all": besides the playlists, the sounds placed in scenes and the rain are silent on every
// screen too, until the GM has them back or a scene is shown. Until then nothing starts by itself:
// no sound or music of a trigger, macro or fight. cut = also what triggers play now.
let hushed = false;
function hush(on) {
  hushed = on;
  send({ to: "all", type: "hush", on, cut: on });
  if (!on) combatMusic(); // of a fight that began meanwhile
}

// Things that happen in a scene: each says which one, so a client looking at
// another scene leaves it out (client/main.gd SCENE_ONLY).
const SCENE_EVENTS = new Set(["path", "enemy-path", "teleport", "attack-result", "hp-changed", "waiting", "door-state", "door-states",
  "sticker-state", "sticker-states", "weather", "use-spots", "loot", "loot-at", "thrown", "world-props", "world-prop", "prop-move", "prop-moves",
  "trigger-sound", "trigger-effect", "trigger-shoot", "trigger-hp", "trigger-say", "sound-level", "scene-level"]);

// Send a message to the clients through Foundry. `to` is a user id, or "all".
// Foundry is asked to hand it only to whoever it is for; clients leave alone what isn't for them.
// Creatures' names and hit points: everyone gets their own version (names.js), if it differs.
// What happens in one scene only goes to those who have it on their screen, once people are in several.
let bigPictures = null;
function rememberPictures(value, owner = "") {
  if (Array.isArray(value)) {
    for (const item of value) rememberPictures(item, owner);
  } else if (value && typeof value === "object") {
    const user = typeof value.userId === "string" ? value.userId : owner;
    if (typeof value.art === "string") bigPictures?.remember(value.art, user);
    if (value.look && typeof value.look.pic === "string") bigPictures?.remember(value.look.pic, user);
    for (const item of Object.values(value)) rememberPictures(item, user);
  }
}
function send(data) {
  if (SCENE_EVENTS.has(data.type) && data.scene === undefined) data = { ...data, scene: shownName() };
  let only = null;
  if (data.to === "all" && typeof data.scene === "string") {
    const all = watchers();
    only = all.filter((u) => sceneSeen(u) === data.scene);
    if (data.type === "path" || data.type === "enemy-path") only = only.filter((u) => seesMoving(u, stateNow(data.scene), data.userId ? playerKey(data.userId) : enemyKey(data.id), !!data.led));
    if (!only.length) return;
    if (only.length === all.length) only = null;
  }
  rememberPictures(data);
  if (!names.handles(data.type)) return emit(only ? { ...data, only } : data);
  if (data.to !== "all") return emit(names.view(data, creaturesOf(data.to)));
  const all = names.view(data, new Set());
  const text = JSON.stringify(all);
  const not = []; // those who get another version
  for (const u of only || watchers()) {
    const own = names.view(data, creaturesOf(u));
    if (JSON.stringify(own) === text) continue;
    not.push(u);
    emit({ ...own, to: u });
  }
  if (only) only = only.filter((u) => !not.includes(u));
  if (!only) emit(not.length ? { ...all, not } : all);
  else if (only.length) emit({ ...all, only });
}
// Everybody who is in the game, and the scene each has on their screen ("" = none).
const watchers = () => [...new Set([...dms.keys(), ...possessed.keys(), ...sessions.keys()])].filter((u) => dms.has(u) || isHere(u));
const sceneSeen = (u) => possessed.get(u)?.scene ?? (dms.has(u) ? dms.get(u).view || "" : sessions.get(u)?.scene || "");

// Who walks where goes only to the players who are near enough to see it: as far as they see at all in this scene
// (its draw distance and fog), and some way more, so nobody pops up. Where everybody is still goes to all of them once
// a second. GMs, who can look anywhere, get everything.
const EARLY = 10, LATE = 16; // squares beyond what they see: from here on they hear of somebody, and here no longer
const nearby = new Map(); // user id -> { scene, keys: whose steps they get, "p:<user>" / "e:<token>" }
function sightRange(sc) { // squares; the client makes the same out of these (scene_fog.gd _set_haze)
  if (!sc.scene) return Infinity;
  const d = sc.scene.distance || { on: 1, d: 150 }, f = sc.scene.fog; // (scene_sky.gd DEFAULTS)
  return Math.min(d.on && d.d > 0 ? d.d : Infinity, f?.on && f.dd > 0 ? (f.st > 0 ? f.st + 2.1 / f.dd : 4.6 / f.dd) : Infinity);
}
function seesMoving(user, sc, key, led = true) { // led: whoever it is may not know it themselves
  if (dms.has(user)) return true;
  const range = sightRange(sc), p = possessed.get(user);
  const me = p?.enemy ? enemyKey(p.tokenId) : playerKey(p?.ownerId || user);
  if (key === me) return led || !!p; // (their own steps are what they sent)
  if (range === Infinity) return true;
  let n = nearby.get(user);
  if (n?.scene !== sc.name) nearby.set(user, (n = { scene: sc.name, keys: new Set() }));
  const a = riders.vehicleOf(sc, me)?.at || whereIs(sc, me) || sessions.get(user)?.at || sessions.get(user)?.position, b = whereIs(sc, key);
  if (!a || !b) return true;
  const near = Math.hypot(a.x - b.x, a.z - b.z) <= range + (n.keys.has(key) ? LATE : EARLY);
  if (near) n.keys.add(key); else n.keys.delete(key);
  return near;
}
// Creatures on their way that a player has come near to meanwhile: from where they are now, with the rest of their way.
function lookAround(user) {
  const sc = states.get(sceneSeen(user));
  if (!sc || dms.has(user) || !isHere(user) || sightRange(sc) === Infinity) return;
  for (const b of sc.beings.values()) {
    const key = enemyKey(b.id), n = nearby.get(user), knew = n?.scene === sc.name && n.keys.has(key);
    if (knew === seesMoving(user, sc, key) || knew) continue;
    const way = behave.rest(b);
    if (way) send({ to: user, type: "enemy-path", scene: sc.name, id: b.id, ...way });
  }
}

// Foundry's server may cut the connection of whoever sends more than a megabyte at once (Socket.IO's usual
// limit), so anything longer goes in pieces; client/foundry_link.gd puts them together.
const PIECE = 600000; // bytes (as base64 it is a third more)
let nextPiece = 1;
function emit(data) {
  if (!page) return;
  const text = data.type === "part" ? "" : JSON.stringify(data);
  if (text.length > PIECE / 4 && Buffer.byteLength(text) > PIECE) {
    const all = Buffer.from(text), of = Math.ceil(all.length / PIECE), id = String(nextPiece++);
    for (let i = 0; i < of; i++) emit({ to: data.to, ...(data.not ? { not: data.not } : {}), ...(data.only ? { only: data.only } : {}), type: "part", id, i, of, data: all.subarray(i * PIECE, (i + 1) * PIECE).toString("base64") });
    return;
  }
  page
    .evaluate(([event, d]) => {
      if (d.only) return game.socket.emit(event, d, { recipients: d.only });
      if (d.to === "all" && !d.not) return game.socket.emit(event, d);
      const recipients = d.to === "all" ? game.users.filter((u) => u.active && u.id !== game.user.id && !d.not.includes(u.id)).map((u) => u.id) : [d.to];
      if (recipients.length) game.socket.emit(event, d, { recipients });
    }, [MODULE_EVENT, data])
    .catch((e) => console.error("Could not send to clients: " + e.message));
}

// ---------- Names of creatures ----------

const names = require("./names.js")(() => [...sessions.values()].map((s) => s.character.name));

// Ids of the creatures whose names and hit points this user knows anyway: those they play or own.
// null = all of them: a GM, but not while they play somebody (then they see what that player sees).
function creaturesOf(userId) {
  const p = possessed.get(userId);
  if (dms.has(userId) && !p) return null;
  const own = new Set(p?.enemy ? [p.tokenId] : []);
  for (const u of dms.has(userId) ? sessions.get(p.ownerId)?.players || [] : [userId]) {
    for (const c of parties.get(u) || []) if (c.enemy) own.add(c.tokenId);
  }
  return own;
}

// Everything on screens that has names in it, once more: to one user, or (no id) to everyone.
// Positions and bodies come by themselves.
function tellNames(userId = "") {
  const users = userId ? [userId] : [...new Set([...dms.keys(), ...[...sessions.keys()].filter(isHere)])];
  for (const u of users) {
    sendRollLog(u, true);
    const open = looking.get(u);
    if (open) send({ ...JSON.parse(open.text), note: "" });
  }
  if (userId) return;
  for (const name of fights.keys()) if (turnIn(name)) send(turnStateMessage("all", name));
  flows.hiddenChanged();
  for (const name of states.keys()) flows.sendWaiting("all", name);
  sendGraves("all");
}

// ---------- Players ----------

// Every player character in the game: { actorId, sceneId, tokenId, character, ... }. The key is the
// Foundry user id for the character a player joins with, and the actor id for every further one
// (extra: true). Clients know characters by this key ("userId" in the messages).
// players: ids of the Foundry users who own it (refreshParties).
const sessions = new Map();
// "Play as": user id -> the token they play instead of the character they joined with, shaped like
// a session plus { enemy, ownerId } (ownerId = the key of that character in sessions, else null).
// A GM plays anyone; a player their other characters and the creatures given to them.
const possessed = new Map();
let syncSceneId = null; // the blank Foundry scene that holds every token

// The game's own creature kinds. Each becomes an actor in Foundry (folder "3D Enemies") the first time
// it is used; change the stats there. What it starts with is the rules module's (data/creatures.json).
// The client picks the 3D model by the kind's id.
const ENEMY_TYPES = {
  "skeleton-minion": { name: "Skeleton Minion" },
  "skeleton-warrior": { name: "Skeleton Warrior" },
  "skeleton-rogue": { name: "Skeleton Rogue" },
  "skeleton-mage": { name: "Skeleton Mage" },
};

// What everything here has to know of the game system, once its rules module is loaded.
let abilities = []; // [{ id, name }]
async function learnSystem(tab) {
  const own = isRecord(gameSystem.data.system) ? gameSystem.data.system : {};
  const creatures = isRecord(gameSystem.data.creatures) ? gameSystem.data.creatures : {};
  for (const [id, kind] of Object.entries(ENEMY_TYPES)) Object.assign(kind, creatures[id]);
  abilities = (await tab.evaluate(() => foundry3dCore.abilityList())).map(({ id, name }) => ({ id, name }));
  const rules = { abilities: abilities.map((a) => a.id), dr: Number(own.testDR) || 12 };
  T.setRules(rules);
  Mac.setRules(rules);
}
const isRecord = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const useKinds = () => gameSystem.data.system?.useKinds || ["use"]; // the sheet's buttons that use something on somebody
const anytimeKinds = () => gameSystem.data.system?.anytimeKinds || []; // ... and those that also work when it is somebody else's turn
const macroExample = () => [gameSystem.data.system?.macroExample || Mac.EXAMPLE].flat().join("\n");
// The message "system": what a client has to know of the game system.
function systemMessage() {
  const own = gameSystem.data.system || {};
  const rolls = (list) => (Array.isArray(list) ? list : []).filter((r) => gameSystem.can.includes(r.rule));
  return { type: "system", id: gameSystem.id, title: gameSystem.title, can: gameSystem.importer ? [...gameSystem.can, "import"] : gameSystem.can, hud: isRecord(gameSystem.data.hud) ? gameSystem.data.hud : null,
    initiative, hideRolls, abilities, testDR: Number(own.testDR) || 12, useKinds: useKinds(), anytimeKinds: anytimeKinds(), initiativeWords: own.initiative || null, gmRolls: rolls(own.gmRolls), creatureRolls: rolls(own.creatureRolls) };
}

// The light of a plain torch: radii in grid squares. Editable data: put "torch": {...} in
// config.json to change it. Every item can have a light of its own (core.js lightSettings).
const TORCH = (() => {
  const t = config.torch && typeof config.torch === "object" ? config.torch : {};
  const radius = (v, or) => (Number.isFinite(Number(v)) && Number(v) >= 0 ? Number(v) : or);
  const bright = radius(t.bright, 2);
  const color = String(t.color || "").replace("#", "");
  return { bright, dim: Math.max(bright, radius(t.dim, 4), 0.5), color: "#" + (/^[0-9a-f]{6}$/i.test(color) ? color : "ffa04a") };
})();

const LIGHT_NAMES = ["dark", "dim", "bright"];

// Who is lit and who sees whom. raw comes from the client that saw the scene:
// {a: attacker's light 0-2, b: target's, los: no wall between, dark: a darkness source hides
// them from each other, dist: squares}.
// Vision is Foundry's (token sight / detection modes, see foundry.js visionOf).
// lighting: whether their scene uses lighting.
function lightInfo(raw, attackerVision, targetVision, lighting) {
  const r = raw && typeof raw === "object" ? raw : {};
  // (Without lighting everything is bright, except in a darkness source.)
  const lvl = (v) => (Number.isFinite(v) ? Math.max(0, Math.min(2, Math.round(v))) : lighting ? 0 : 2);
  const a = lvl(r.a), b = lvl(r.b);
  const los = r.los !== false;
  const dist = Number.isFinite(Number(r.dist)) ? Math.max(0, Number(r.dist)) : 1;
  const sees = (v, other) => {
    if (r.dark === true) return !!v && Number(v.pierce) >= dist && (los || Number(v.senses) >= dist);
    if (v && Number(v.senses) >= dist) return true; // tremorsense, blindsight and the like
    if (!los) return false;
    if (other > 0) return true;
    return !!(v && v.mode === "darkvision" && Number(v.range) >= dist);
  };
  const aSees = sees(attackerVision, b);
  const bSees = sees(targetVision, a);
  return {
    lighting, los, distance: Math.round(dist * 100) / 100,
    attacker: { light: LIGHT_NAMES[a], sees: aSees }, target: { light: LIGHT_NAMES[b], sees: bSees },
    drMod: 0, note: "", // filled in by the game system's rules (their light())
  };
}
const attackLog = new Map(); // attack id -> { changes: [{ target (ref), damage }], attacker, targetName, userId, turnId, flowId }
let nextAttackId = 1;

// Players send their path 5 times a second; their token in Foundry is written at
// most once a second (each write is a database write).
const pendingMoves = new Map(); // user id -> { x, z }

const isHere = (userId) => !!sessions.get(userId) && !sessions.get(userId).extra && !sessions.get(userId).away;
// The connected players a character (its key) belongs to: whoever joined with it, else its other owners.
function playersOf(key) {
  const s = sessions.get(key);
  if (!s) return [];
  if (isHere(key)) return [key];
  return [...(s.players || [])].filter(isHere);
}
// None of its players are connected.
const isAway = (key) => playersOf(key).length === 0;
// The player (not a GM) who is in this character right now, or "".
function playerIn(key, tokenId) {
  for (const [u, p] of possessed) if (!dms.has(u) && (key ? p.ownerId === key : p.tokenId === tokenId)) return u;
  return key && isHere(key) && !possessed.has(key) ? key : "";
}
// To everyone a character belongs to, and to whoever plays it.
function sendTo(key, data) {
  const to = new Set(playersOf(key));
  for (const [u, p] of possessed) if (p.ownerId === key) to.add(u);
  for (const u of to) send({ ...data, to: u });
}
// A character was put somewhere else: steps of whoever plays it that are still on their way don't count.
function jumped(key, at, seated = false) { // seated: they stay on what they ride
  if (!seated) fallsOff(playerKey(key), sessions.get(key)?.scene);
  led.delete(key); // nor does the walk the GM sent it on
  const playing = [...possessed].filter(([, p]) => p.ownerId === key);
  for (const u of new Set([...(possessed.has(key) ? [] : [key]), ...playing.map(([id]) => id)])) {
    pendingMoves.delete(u);
    teleportedAt.set(u, Date.now());
  }
  for (const [, p] of playing) p.at = at;
  if (sessions.has(key)) sessions.get(key).at = at;
  setTimeout(() => watchers().forEach(lookAround), 50); // whoever walks near there now
}
const dms = new Map(); // Foundry user id -> { name } for Gamemaster users using the DM client
const left = new Map(); // user id -> { dm, playing } of those who left: a late notice of an older connection may say so of one who is here

// Scenes are saved in Foundry's data folder (worlds/<world>/foundry3d-scenes/) and
// copied to rules-bot/scenes/ on the host.
const localScenesDir = path.join(__dirname, "scenes");
const MAX_SCENE_BYTES = 256 * 1024 * 1024; // a safety limit only (client/scene_upload.gd MAX_BYTES)
// What each kind of file must start with (a renamed file of another kind is refused).
const ASSET_TYPES = {
  png: { kind: "texture", mime: "image/png", ok: (b) => b.toString("latin1", 0, 4) === "\x89PNG" },
  jpg: { kind: "texture", mime: "image/jpeg", ok: (b) => b[0] === 0xff && b[1] === 0xd8 },
  jpeg: { kind: "texture", mime: "image/jpeg", ok: (b) => b[0] === 0xff && b[1] === 0xd8 },
  webp: { kind: "texture", mime: "image/webp", ok: (b) => b.toString("latin1", 0, 4) === "RIFF" && b.toString("latin1", 8, 12) === "WEBP" },
  ogg: { kind: "sound", mime: "audio/ogg", ok: (b) => b.toString("latin1", 0, 4) === "OggS" },
  wav: { kind: "sound", mime: "audio/wav", ok: (b) => b.toString("latin1", 0, 4) === "RIFF" && b.toString("latin1", 8, 12) === "WAVE" },
  mp3: { kind: "sound", mime: "audio/mpeg", ok: (b) => b.toString("latin1", 0, 3) === "ID3" || (b[0] === 0xff && (b[1] & 0xe0) === 0xe0) },
};

// The scene the DM is showing to players: { name, path, version }. Kept in
// current-scene.json so a bot restart doesn't forget it.
const currentScenePath = path.join(__dirname, "current-scene.json");
// Players the GM sent to other scenes (sendPeople): character (actor id) -> scene name. Kept in the same file.
let currentScene = null;
let apart = {};
try {
  const { apart: a, heard: _old, ...c } = JSON.parse(fs.readFileSync(currentScenePath, "utf8"));
  if (c && typeof c.name === "string" && typeof c.path === "string") {
    currentScene = c;
    if (isRecord(a)) apart = a;
  }
} catch {
  // no scene shown yet
}

// What goes on in one scene. Every scene that players are on, or a GM looks at, has
// its own, so nothing that happens in one touches another.
// doors: key -> { kind, lock, name, x, z, y }; the keys match the clients' (two decimals).
function newState(name) {
  return {
    name, doors: new Map(), doorOpen: new Set(),
    lockChanged: new Map(), // door key -> locked, as scripts left it (until the scene is shown anew)
    stickers: new Set(),    // names (lower case) of its stickers
    stickerShown: new Map(), // sticker name (lower case) -> shown, as scripts left it (until the scene is shown anew)
    weather: null,          // what a script or a GM in Play mode made of it, null = the scene's own (until the scene is shown anew)
    spawn: null,            // where players start: [x, z, level], or null
    lighting: false,        // the scene uses lighting (else everything counts as bright)
    props: [],              // its objects (names for MOVE / PATROL)
    acts: new Map(),        // "p:<user>" / "e:<token>" -> the animation it goes on with until told to stop
    worldProps: [],         // objects that scripts placed (PLACE), until it is shown anew
    logic: { triggers: [], checkpoints: new Map() }, // runtime form of its triggers and checkpoints
    zones: new Map(),       // entity key -> Set of trigger ids it stands in
    fired: new Set(),       // "triggerId" or "triggerId|entityKey" for ONCE / ONCE EACH
    ran: new Map(),         // trigger id -> { n: how often it went off, who: names (ONCE EACH) }, for the GM's list
    movedFrom: new Map(),   // creature id -> where it stood before scripts moved it { x, z, y, rot }
    musicBefore: null,      // what played before a script changed the music: promise of { list, fight } (Music "now")
    places: new Map(),      // token id -> whether it is inside, and what its token was told (notePlaces)
    beings: new Map(),      // its creatures: where they are, what they do by themselves (behave.js)
    trip: null,             // the party on the road of a travel scene (travel.js)
    near: new Map(),        // distance triggers: trigger id -> who was within that distance at the last look (behave.js)
    glides: new Map(),      // object name (lower case) -> where it glides { from: [x, z], to: [x, z], began, dur }
    movers: new Map(),      // name (lower case) -> token object of an object's running loop
    moverGen: 0,
    propPos: new Map(),     // object name (lower case) -> [name, x, z, facing] after scripted moves
    // Live editing: the scene as players have it, and what the GM's client last sent.
    path: "", // where Foundry serves its file, once somebody was sent here (openScene)
    scene: null, version: 0, // cleaned scene; the version goes up with every change
    cleanLogic: null, logicText: "",
    raw: null, rawId: "",   // {scene, logic} as sent, and that upload's id (the next change builds on it)
    dirty: false, logicDirty: false, saving: null, // still to be stored in Foundry
  };
}

// Puts a scene file (and its triggers) into its state.
function fillState(sc, file, clean) {
  sc.scene = cleanScene(file);
  const { version, ...rest } = file;
  // -1: players have the file, and it isn't exactly this scene, so a change can't build on it (they fetch it again).
  sc.version = Object.keys(diffScene(rest, sc.scene)).length ? -1 : Number(version) || 0;
  sc.cleanLogic = clean;
  sc.logicText = JSON.stringify(clean);
  const was = kept?.scenes[sc.name]; // a fight is on in it since before the rules bot was started
  if (was) Object.assign(sc, was, { started: true });
  applyScene(sc, sc.scene);
  setLogic(sc, clean);
}

// What differs between two scenes, key by key: a new value ({set}), a removed key
// ({del}) or, for a list, the part that changed ({at, cut, add}).
function diffScene(a, b) {
  const patch = {};
  for (const k of Object.keys(b)) {
    if (!(k in a)) { patch[k] = { set: b[k] }; continue; }
    if (!Array.isArray(a[k]) || !Array.isArray(b[k])) {
      if (JSON.stringify(a[k]) !== JSON.stringify(b[k])) patch[k] = (k === "terrain" && terrainDifference(a[k], b[k])) || (k === "rock" && rockDifference(a[k], b[k])) || { set: b[k] };
      continue;
    }
    const x = a[k].map((v) => JSON.stringify(v)), y = b[k].map((v) => JSON.stringify(v));
    let at = 0, end = 0;
    const least = Math.min(x.length, y.length);
    while (at < least && x[at] === y[at]) at++;
    while (end < least - at && x[x.length - 1 - end] === y[y.length - 1 - end]) end++;
    if (at + end < Math.max(x.length, y.length)) patch[k] = { at, cut: x.length - at - end, add: b[k].slice(at, y.length - end) };
  }
  for (const k of Object.keys(a)) if (!(k in b)) patch[k] = { del: 1 };
  return patch;
}

// Terrain patches, as client/terrain.gd difference() and patched(): only the blocks that
// changed, {blocks: {"i,j": the new block, or null for one that is flat now}}.
function terrainDifference(a, b) {
  if (!a?.blocks || !b?.blocks || a.cell !== b.cell || JSON.stringify(a.at) !== JSON.stringify(b.at)) return null;
  const blocks = {};
  for (const [k, v] of Object.entries(b.blocks)) if (a.blocks[k] !== v) blocks[k] = v;
  for (const k of Object.keys(a.blocks)) if (!(k in b.blocks)) blocks[k] = null;
  return { blocks };
}

// The same for a carved cave (client carved.gd), whose blocks are kept the same way.
function rockDifference(a, b) {
  const { blocks: x, ...restA } = a || {}, { blocks: y, ...restB } = b || {};
  if (!x || !y || JSON.stringify(restA) !== JSON.stringify(restB)) return null;
  return { blocks: Object.fromEntries([...new Set([...Object.keys(x), ...Object.keys(y)])].filter((k) => x[k] !== y[k]).map((k) => [k, y[k] ?? null])) };
}

const rockChecked = new Set(); // blocks known to be good: a cave has hundreds, and most stay as they are
function rockBlock(text) {
  if (typeof text !== "string" || text.length > 8192) return false;
  if (rockChecked.has(text)) return true;
  try {
    if (zlib.inflateSync(Buffer.from(text, "base64"), { maxOutputLength: 4096 }).length !== 4096) return false;
  } catch {
    return false;
  }
  if (rockChecked.size > 5000) rockChecked.clear();
  rockChecked.add(text);
  return true;
}

function terrainPatched(a, p) {
  if (!a?.blocks) throw new Error("A terrain change doesn't fit the terrain.");
  const blocks = { ...a.blocks };
  for (const [k, v] of Object.entries(p.blocks)) {
    if (v === null) delete blocks[k];
    else blocks[k] = v;
  }
  return { ...a, blocks };
}

function applyPatch(a, patch) {
  const out = { ...a };
  for (const [k, p] of Object.entries(patch || {})) {
    if (p.set !== undefined) out[k] = p.set;
    else if (p.del) delete out[k];
    else if (p.blocks) out[k] = terrainPatched(out[k], p);
    else {
      const list = Array.isArray(out[k]) ? out[k] : [];
      out[k] = list.slice(0, p.at).concat(p.add || [], list.slice(p.at + p.cut));
    }
  }
  return out;
}

// The GM changed a scene: its state takes over what is new, and players on it get
// just that ("scene-patch"). Open doors, sprung traps, running scripts and movers go
// on. Returns the triggers' errors when those changed, else null. Not stored yet.
function changeScene(sc, raw) {
  const scene = cleanScene(raw.scene);
  const { logic, errors } = T.cleanLogic(raw.logic, knownKinds());
  for (const j of logic.joins || []) j.from = renamed.get(j.from) || j.from;
  const old = sc.scene || {};
  const patch = diffScene(old, scene);
  if (patch.doors) {
    // A lock the GM changed wins over what scripts did.
    const was = new Map((old.doors || []).map((d) => [doorKey(d[0], d[1], d[5]), !!d[3]]));
    const before = sc.lockChanged.size;
    for (const d of scene.doors) {
      const key = doorKey(d[0], d[1], d[5]);
      if (was.has(key) && was.get(key) !== !!d[3]) sc.lockChanged.delete(key);
    }
    if (sc.lockChanged.size !== before) send(doorStatesMessage("all", sc));
  }
  if (patch.weather && sc.weather) {
    sc.weather = null; // what the GM saves with the scene wins over what was made of it
    send(weatherMessage("all", sc, 2));
  }
  if (patch.props) {
    // An object the GM changed stands where they put it, not where a script moved it.
    const text = (list, low) => JSON.stringify((list || []).find((o) => typeof o[9] === "string" && o[9].toLowerCase() === low));
    for (const low of [...sc.propPos.keys()]) if (text(old.props, low) !== text(scene.props, low)) sc.propPos.delete(low);
  }
  let unhidden = false;
  if (patch.stickers) {
    // "Shown at start" changed by the GM wins over what scripts did.
    const off = (list) => new Map((list || []).filter((s) => s.name).map((s) => [s.name.toLowerCase(), !!s.off]));
    const was = off(old.stickers);
    for (const [name, o] of off(scene.stickers)) if (was.has(name) && was.get(name) !== o && sc.stickerShown.delete(name)) unhidden = true;
  }
  applyScene(sc, scene);
  sc.scene = scene;
  if (patch.combat && battle === sc.name) combatMusic(true);
  const from = sc.version;
  if (Object.keys(patch).length) {
    sc.version = Math.max(Date.now(), from + 1);
    sc.dirty = true;
    if ([...sessions.values(), ...possessed.values()].some((s) => s.scene === sc.name)) {
      // Foundry's socket takes 4 MB per message at the clients: more than that, and they fetch the scene again.
      const fits = JSON.stringify(patch).length < 3000000;
      send({ to: "all", type: "scene-patch", scene: sc.name, from, version: sc.version, patch: fits ? patch : null });
      if (unhidden) send(stickerStatesMessage("all", sc));
    }
  }
  const logicText = JSON.stringify(logic);
  if (logicText === sc.logicText) return null;
  joins.sync(sc.name, sc.cleanLogic?.joins || [], logic.joins || []);
  sc.cleanLogic = logic;
  sc.logicText = logicText;
  setLogic(sc, logic, true);
  sc.dirty = sc.logicDirty = true;
  send(useSpotsMessage("all", sc));
  return errors;
}

// Stores a changed scene in Foundry; its triggers apart, where players can't read them.
async function storeScene(sc) {
  const version = sc.version;
  const fileName = sc.name;
  const logic = sc.logicDirty ? sc.cleanLogic : null;
  sc.dirty = sc.logicDirty = false;
  try {
    const json = JSON.stringify({ ...sc.scene, version });
    if (json.length > MAX_SCENE_BYTES) throw new Error(`That scene is too big to save (${MAX_SCENE_BYTES / 1048576} MB at most).`);
    // A big scene takes a while to store: the longer time limit that uploads use.
    await foundryLong(F.saveScene, { fileName, json }, 300000);
    if (logic) await foundry(F.saveLogic, { fileName, logic });
    try {
      fs.mkdirSync(localScenesDir, { recursive: true });
      fs.writeFileSync(path.join(localScenesDir, fileName + ".json"), json);
    } catch (e) {
      console.warn("Saved in Foundry, but the local copy failed: " + e.message);
    }
  } catch (e) {
    sc.dirty = true;
    if (logic) sc.logicDirty = true;
    throw e;
  }
  if (currentScene && currentScene.name === fileName) {
    currentScene.version = String(version);
    rememberCurrentScene();
  }
}

// A file of an older version, or written by hand, isn't quite the scene as we have it. Stored
// the way it is now, the GM's first change reaches players without them loading it anew.
async function storeExact(sc) {
  if (sc.version !== -1) return;
  const mine = (sc.version = Date.now());
  sc.dirty = true;
  await flushScene(sc.name).catch((e) => {
    if (sc.version !== mine) return; // changed meanwhile: that still has to be stored
    sc.version = -1;
    sc.dirty = false;
    console.warn(`Could not store '${sc.name}' in today's form: ${e.message}`);
  });
}

// Waits until everything changed in this scene is stored.
async function flushScene(name) {
  const sc = states.get(name);
  while (sc && (sc.saving || sc.dirty)) {
    if (!sc.saving) sc.saving = storeScene(sc).finally(() => { sc.saving = null; });
    await sc.saving;
  }
}

// Scenes imported anew (runImports) -> the GMs whose copy may still be the old one, until they open it again.
const outdated = new Map();

// A change from the GM's client: a patch on what it sent last, or the whole scene.
async function liveUpdate(from, name, id, data) {
  const answer = (more) => send({ to: from, type: "scene-live", uploadId: id, ...more });
  try {
    const fileName = renamed.get(sceneFileName(name)) || sceneFileName(name);
    const sc = await stateOf(fileName);
    if (outdated.get(fileName)?.has(from)) return answer({ replaced: true });
    if (data.patch && (!sc.raw || sc.rawId !== String(data.base))) return answer({ resend: true });
    const raw = data.patch
      ? { scene: applyPatch(sc.raw.scene, data.patch.scene), logic: data.patch.logic || sc.raw.logic }
      : { scene: data.scene, logic: data.logic };
    const errors = changeScene(sc, raw);
    sc.raw = raw;
    sc.rawId = id;
    answer(errors ? { errors } : {});
    const stored = (more) => send({ to: from, type: "scene-stored", name: sc.name, uploadId: id, ...more });
    flushScene(fileName).then(() => stored({}), (e) => stored({ error: e.message }));
  } catch (e) {
    console.error("Live change failed: " + e.message);
    answer({ error: e.message });
  }
}
const states = new Map(); // scene name -> its state
const stateLoads = new Map(); // scene name -> Promise, while it is read from Foundry
// The state as far as it is known here (an unknown scene has nothing going on).
const stateNow = (name) => states.get(name) || newState(name);

// The state of a saved scene, read from Foundry the first time.
function stateOf(name) {
  if (!name || states.has(name)) return Promise.resolve(stateNow(name));
  if (!stateLoads.has(name)) {
    stateLoads.set(name, (async () => {
      const file = await foundry(F.loadScene, { fileName: name });
      const clean = T.cleanLogic(await foundry(F.loadLogic, { fileName: name })).logic;
      if (!states.has(name)) {
        const sc = newState(name);
        fillState(sc, file, clean);
        states.set(name, sc);
      }
      return states.get(name);
    })().finally(() => stateLoads.delete(name)));
  }
  return stateLoads.get(name);
}

// ---- A scene gets another name (rename.js). Whatever goes on in it goes on: players, fights, scripts, music.

const renamed = new Map(); // earlier name -> what the scene is called now, until another one gets that name
let renaming = false;      // Foundry and the bot don't call it the same for a moment: nobody looks what is where

// A client that didn't know of it yet still says the old name.
function nowCalled(msg) {
  if (!renamed.size) return;
  const keys = ["scene", "source", "into"];
  if (["scene-show", "scene-reload", "scene-load", "scene-piece", "scene-delete", "scene-rename"].includes(msg.type)) keys.push("name");
  for (const k of keys) {
    const to = typeof msg[k] === "string" && renamed.get(msg[k]);
    if (!to) continue;
    send({ to: msg.from, type: "scene-renamed", was: msg[k], name: to });
    msg[k] = to;
  }
}

async function renameScene(was, to) {
  if (was === to) return;
  if (renaming || Date.now() < sceneMovingUntil) throw new Error("The players are just going to another scene. Try it again in a moment.");
  const all = await foundry(F.listScenes);
  if (!all.includes(was)) throw new Error(`There is no saved scene '${was}'.`);
  const same = all.find((n) => n !== was && n.toLowerCase() === to.toLowerCase());
  if (same) throw new Error(`There is a scene '${same}' already. Choose another name.`);
  const sc = await openScene(was);
  await flushScene(was);
  while (sc.saving || sc.dirty) await flushScene(was); // (changed again meanwhile)
  let free;
  sc.saving = new Promise((r) => { free = r; }); // the GM's changes wait until it is over
  renaming = true;
  let moved = false;
  try {
    while (broadcasting || ticking) await new Promise((r) => setTimeout(r, 20));
    await foundryLong(F.saveScene, { fileName: to, json: JSON.stringify({ ...sc.scene, version: sc.version }) }, 300000);
    if (!(await foundry(Rename.hasFile, { name: to }))) throw new Error(`On Foundry's computer '${to}' is the same file as an older scene, which differs only in capital letters. Choose another name.`);
    const path = await foundry(F.scenePath, { fileName: to });
    moved = true;
    await foundry(Rename.entry, { was, to });
    await foundry(Rename.tags, { sceneId: syncSceneId, was, to });
    callIt(sc, was, to, path);
    await music.renamed(was, to).catch((e) => console.warn("Music: " + e.message));
    moved = false;
    await foundry(Rename.tags, { sceneId: syncSceneId, was, to }).catch(() => {}); // what was put there in the meantime
    sc.dirty = sc.logicDirty = true;
  } catch (e) {
    if (moved) { // halfway: back to how it was
      await foundry(Rename.entry, { was: to, to: was, back: true }).catch(() => {});
      await foundry(Rename.tags, { sceneId: syncSceneId, was: to, to: was }).catch(() => {});
    }
    throw e;
  } finally {
    renaming = false;
    sc.saving = null;
    free();
  }
  await flushScene(to);
  await lootChanged(to);
  if (turnRules[was]) {
    turnRules[to] = turnRules[was];
    delete turnRules[was];
    await foundry(Turns.rulesKept, { set: JSON.stringify(turnRules) });
  }
  fs.rmSync(path.join(localScenesDir, was + ".json"), { force: true });
  keepFights();
  console.log(`Scene renamed: ${was} is now ${to}`);
  const scenes = await foundry(F.listScenes);
  for (const gm of dms.keys()) send({ to: gm, type: "scene-list", scenes });
  await broadcastPositions();
}

// Everything here that goes by the scene's name, in one go. Never waits in between.
function callIt(sc, was, to, path) {
  sc.name = to;
  sc.path = path;
  const key = (map) => {
    if (!map.has(was)) return map.delete(to);
    map.set(to, map.get(was));
    map.delete(was);
  };
  for (const map of [states, fights, lootLists, doubts, bodiesSeen, outdated]) key(map);
  const tag = (o) => { if (o?.scene === was) o.scene = to; };
  for (const map of [sessions, possessed, nearby, attackLog, lootGone, behaveTold]) for (const o of map.values()) tag(o);
  for (const o of [...flows.list(), ...jobs]) tag(o);
  for (const u of statViews.values()) tag(u);
  for (const list of parties.values()) list.forEach(tag);
  for (const turn of fights.values()) {
    tag(turn);
    for (const one of [turn, ...turn.waiting]) for (const k of ["lootTaken", "placed", "lootMoved"]) (one.player?.[k] || []).forEach(tag);
  }
  for (const d of dms.values()) {
    if (d.view === was) d.view = to;
    if (d.turnRules === was) d.turnRules = to;
  }
  for (const { dm, playing } of left.values()) {
    if (dm?.view === was) dm.view = to;
    tag(playing);
  }
  for (const [id, at] of heardAt) if (at === was) heardAt.set(id, to);
  for (const id of Object.keys(apart)) if (apart[id] === was) apart[id] = to;
  for (const [k, v] of [...joins.gone]) {
    if (!k.startsWith(was + "/")) continue;
    joins.gone.delete(k);
    joins.gone.set(to + k.slice(was.length), v);
  }
  for (const o of states.values()) {
    if (!o.cleanLogic?.joins?.some((j) => j.from === was)) continue;
    for (const j of [...o.cleanLogic.joins, ...(o.raw?.logic?.joins || [])]) if (j.from === was) j.from = to;
    o.logicText = JSON.stringify(o.cleanLogic);
  }
  if (battle === was) battle = to;
  music.called(was, to);
  names.renamed(was, to);
  trades.renamed(was, to);
  flows.renamed(was, to);
  renamed.delete(to);
  for (const [k, v] of renamed) if (v === was) renamed.set(k, to);
  renamed.set(was, to);
  if (currentScene?.name === was) Object.assign(currentScene, { name: to, path });
  rememberCurrentScene();
  send({ to: "all", type: "scene-renamed", was, name: to });
  tellWhere();
}

// Whether players are on a scene: only there do triggers run.
const isLive = (name) => !!name && (name === shownName() || [...sessions.values()].some((s) => s.scene === name));

// The scenes that characters are on, those of players who are away too.
const peopled = () => [...new Set([...sessions.values()].map((s) => s.scene))].filter(Boolean);

// Nobody plays there any more: its scripts and scripted movement stop.
function restScene(sc) {
  if (isLive(sc.name)) return;
  stopMovers(sc);
  sc.logic = { ...sc.logic }; // running scripts notice and stop (runBlock)
}
// "x,z,y" with two decimals, the level included so doors stacked on levels differ.
const doorKey = (x, z, y) => (x + 0).toFixed(2) + "," + (z + 0).toFixed(2) + "," + ((y || 0) + 0).toFixed(2);

const shownName = () => (currentScene ? currentScene.name : "");
// The scene a GM's message is about (the one they view); without one, the players' scene.
const sceneOf = (msg) => (typeof msg.scene !== "string" ? shownName() : msg.scene ? sceneFileName(msg.scene) : "");

// The parts of a scene file its state needs. Open doors stay open where they still exist.
function applyScene(sc, scene) {
  sc.spawn = scene && Array.isArray(scene.spawn) ? scene.spawn : null;
  sc.lighting = !!(scene && scene.lighting && scene.lighting.on);
  sc.props = scene && Array.isArray(scene.props) ? scene.props : [];
  sc.stickers = new Set(((scene && scene.stickers) || []).filter((s) => s.name).map((s) => s.name.toLowerCase()));
  sc.doors = new Map();
  for (const d of (scene && scene.doors) || []) {
    const key = doorKey(d[0], d[1], d[5]);
    sc.doors.set(key, { kind: d[2] || 0, lock: sc.lockChanged.has(key) ? sc.lockChanged.get(key) : !!d[3], name: d[4] || "", x: d[0], z: d[1], y: d[5] || 0 });
  }
  for (const k of [...sc.doorOpen]) if (!sc.doors.has(k)) sc.doorOpen.delete(k);
}

// Every real door (not a doorway) with that name; doors may share a name (double doors).
function doorsNamed(sc, name) {
  const n = String(name || "").toLowerCase();
  return [...sc.doors].filter(([, d]) => d.kind > 0 && d.name.toLowerCase() === n).map(([key, d]) => ({ key, d }));
}

const usesRunning = new Set(); // "triggerId|userId" while a USES trigger runs for that player
// Object kinds the clients know (client/props.gd KINDS); keep in step when adding objects.
const PROP_KINDS = ["table", "chair", "stool", "bench", "bed", "chest", "barrel", "crate", "bookshelf", "cupboard", "door", "doorway",
  "pillar", "statue", "altar", "coffin", "gravestone", "well", "fence", "brazier", "rug", "rock", "boulder", "tree", "pine",
  "dead_tree", "tree_gen", "bush_gen", "stalagmite_gen", "stalactite_gen", "column_gen", "bush", "mushrooms", "grass", "flowers", "fern",
  "torch", "candles", "lantern", "campfire"];
const knownKinds = () => ({ enemies: Object.keys(ENEMY_TYPES), objects: PROP_KINDS, sound: (a) => music.knows(a), groups: (name) => !Groups.ids(groups, [name]).length });

function doorStatesMessage(to, sc) {
  // locks: what scripts locked or unlocked, unlike the scene file says
  return { to, type: "door-states", scene: sc.name, open: [...sc.doorOpen], locks: Object.fromEntries(sc.lockChanged) };
}

// Stickers that scripts showed or hid, by name.
function stickerStatesMessage(to, sc) {
  return { to, type: "sticker-states", scene: sc.name, list: Object.fromEntries(sc.stickerShown) };
}

// The weather in a scene now (client scene_weather.gd). null in the message = the scene's own.
const CLEAR = { k: "clear", a: 100, w: 1, dir: 90, v: 1 };
function cleanWeather(w) {
  const n = (v, d) => (Number.isFinite(v) ? Math.round(v * 1e4) / 1e4 : d);
  return { k: ["rain", "snow"].includes(w.k) ? w.k : "clear", a: Math.max(0, n(w.a, CLEAR.a)), w: Math.max(0, n(w.w, CLEAR.w)), dir: n(w.dir, CLEAR.dir), v: Math.max(0, n(w.v, CLEAR.v)) };
}
const ownWeather = (sc) => ({ ...CLEAR, ...(sc.scene?.weather || {}) });
const weatherMessage = (to, sc, fade = 0) => ({ to, type: "weather", scene: sc.name, weather: sc.weather, fade });
function setWeather(sc, weather, fade) {
  sc.weather = weather;
  send(weatherMessage("all", sc, fade));
}
// The same for the rules: nothing here has an effect by itself.
function weatherInfo(sc) {
  const w = sc.weather || ownWeather(sc);
  return { kind: w.k, strength: w.k === "clear" ? 0 : w.a, wind: w.w, direction: w.dir };
}
const yesNo = (v) => (typeof v === "boolean" ? v : null);

// Whether a character is inside: only the clients know the roofs, so the player's own
// answers, else another one that shows the scene. null = nobody could say.
async function isInside(sc, ref, from = "") {
  if (!ref.userId && !ref.tokenId) return null;
  const own = from || (isHere(ref.userId) ? ref.userId : "");
  const msg = await askClient(sc, { type: "place-get", userId: ref.userId || "", id: ref.userId ? "" : ref.tokenId }, 3000, own);
  return msg ? yesNo(msg.inside) : null;
}

// The same kept for whatever runs in Foundry (rules modules, macros, other modules): the flag foundry3d.place
// of every token in a scene, { inside, weather, strength, wind, direction }. Once a second, only for who moved
// since, or for all when the scene changed; written only where it is different.
async function notePlaces() {
  for (const sc of states.values()) {
    if (!isLive(sc.name)) continue;
    const who = [...sessions].filter(([, s]) => s.scene === sc.name && s.tokenId && !s.bodyElsewhere && (s.at || s.position))
      .map(([key, s]) => ({ id: s.tokenId, ask: { userId: key }, at: s.at || s.position }))
      .concat([...sc.beings.values()].filter((b) => !b.body && b.at).map((b) => ({ id: b.id, ask: { id: b.id }, at: behave.where(b) })));
    const settled = sc.placeVersion === sc.version; // while the GM builds, not at every change
    sc.placeVersion = sc.version;
    const asks = [];
    for (const w of who) {
      const now = [w.at.x, w.at.z, w.at.y || 0].map((v) => Math.round(v * 10)).join(), p = sc.places.get(w.id) || { inside: null, told: "" };
      sc.places.set(w.id, p);
      // (once more after the last step: the screens show it a moment later)
      if (p.at !== now || p.again || (settled && p.version !== sc.version)) asks.push([w, p, p.at !== now]);
      p.at = now;
    }
    for (const id of sc.places.keys()) if (!who.some((w) => w.id === id)) sc.places.delete(id);
    if (asks.length) {
      const msg = await askClient(sc, { type: "place-get", list: asks.map(([w]) => w.ask) }, 3000);
      asks.forEach(([, p, moved], i) => {
        const inside = yesNo(msg?.list?.[i]);
        p.again = moved || inside === null;
        if (inside === null) return;
        p.inside = inside;
        p.version = sc.version;
      });
    }
    const { kind, ...rest } = weatherInfo(sc), list = [];
    for (const [id, p] of sc.places) {
      const place = { inside: p.inside, weather: kind, ...rest }, text = JSON.stringify(place);
      if (p.inside === null || p.told === text) continue;
      p.told = text;
      list.push({ id, place });
    }
    if (list.length) await foundry(F.placesSet, { sceneId: syncSceneId, list });
  }
}

function setDoor(sc, key, open) {
  if (open) sc.doorOpen.add(key);
  else sc.doorOpen.delete(key);
  send({ to: "all", type: "door-state", scene: sc.name, key, open });
  if (!open) behave.shut(sc).catch((e) => console.warn("Creatures could not stop at the door: " + e.message));
}

// How things stand in a scene, for one who just came to look at it (or "all" on it).
async function sendSceneState(to, sc) {
  send(doorStatesMessage(to, sc));
  send(stickerStatesMessage(to, sc));
  send(weatherMessage(to, sc));
  if (sc.trip || travel.road(sc)) send(travel.message(to, sc));
  send({ to, type: "world-props", scene: sc.name, props: sc.worldProps });
  send({ to, type: "prop-moves", scene: sc.name, list: propMoveList(sc) });
  send(useSpotsMessage(to, sc));
  send(lootMessage(to, sc.name, await lootOf(sc.name).catch(() => [])));
  await sendBodies(to, sc.name).catch((e) => console.warn("Could not read the bodies: " + e.message));
  tellGround(to, sc);
  send(turnStateMessage(to, sc.name));
  tellTriggers(sc);
  if (to !== "all") sendGraves(to);
  if (to !== "all") tellBehave(sc, to);
  flows.sendWaiting(to, sc.name);
}

// The scene file a client has to fetch. name: a scene players were sent to (sendPeople), else the one shown to all.
function loadSceneMessage(to, name = shownName()) {
  if (name === shownName()) return { to, type: "load-scene", name, path: currentScene.path, version: currentScene.version };
  const sc = stateNow(name);
  return { to, type: "load-scene", name, path: sc.path, version: String(sc.version) };
}
// The state of a scene that players come to; its file is where loadSceneMessage says.
async function openScene(name) {
  const sc = await stateOf(name);
  if (!sc.path) sc.path = await foundry(F.scenePath, { fileName: name });
  await storeExact(sc);
  return sc;
}

function rememberCurrentScene() {
  try {
    if (!currentScene) return;
    fs.writeFileSync(currentScenePath + ".new", JSON.stringify({ ...currentScene, apart })); // (in one go: being stopped halfway leaves the old one)
    fs.renameSync(currentScenePath + ".new", currentScenePath);
  } catch (e) {
    console.warn("Could not remember the current scene: " + e.message);
  }
}

// Scene names become file names: letters, numbers, - and _ only; spaces become -.
function sceneFileName(name) {
  const clean = String(name || "")
    .trim()
    .replace(/\s+/g, "-")
    .replace(/[^A-Za-z0-9_-]/g, "")
    .slice(0, 120);
  if (!clean) throw new Error("Give the scene a name made of the letters a to z, numbers, - or _.");
  return clean;
}

// A character's look (client/character_parts.gd): only the expected keys, short
// part ids, colours as hex, numbers in range. Unknown part ids are fine: a client
// without that pack just leaves the part off.
const LOOK_SLOTS = ["head", "body", "arms", "legs", "hat", "back", "right", "left"];
// Modular characters (client/modular_chars.gd): slots of a look that has a "base".
const MODULAR_SLOTS = ["head", "body", "arms", "legs", "feet", "headwear", "hair", "beard", "brows", "right", "left"];
const LOOK_ID = /^[\w .-]{1,40}\/[\w .-]{1,60}$/;
function cleanLook(look) {
  if (!look || typeof look !== "object") return null;
  const out = { v: Number(look.v) >= 2 ? 2 : 1, parts: {}, tint: {}, size: 1, width: 1 };
  const parts = look.parts && typeof look.parts === "object" ? look.parts : {};
  const tint = look.tint && typeof look.tint === "object" ? look.tint : {};
  const modular = typeof look.base === "string" && LOOK_ID.test(look.base);
  if (modular) {
    out.base = look.base;
    out.extras = (Array.isArray(look.extras) ? look.extras : []).filter((e) => typeof e === "string" && LOOK_ID.test(e));
  }
  for (const slot of modular ? MODULAR_SLOTS : LOOK_SLOTS) {
    const id = String(parts[slot] || "");
    out.parts[slot] = LOOK_ID.test(id) ? id : "";
  }
  for (const slot of [...(modular ? [...MODULAR_SLOTS, "skin", "extras"] : LOOK_SLOTS), "object"]) {
    const c = String(tint[slot] || "").toLowerCase();
    if (/^[0-9a-f]{6}$/.test(c)) out.tint[slot] = c;
  }
  const clamp = (v, lo, hi) => (Number.isFinite(Number(v)) ? Math.min(hi, Math.max(lo, Number(v))) : 1);
  // Body proportions and the custom face: short keys, numbers or short words/colours.
  // The client checks each value's range itself.
  const small = (obj, max, ok) => {
    const res = {};
    if (!obj || typeof obj !== "object") return res;
    for (const [k, v] of Object.entries(obj).slice(0, max)) {
      if (!/^[a-z_]{1,20}$/.test(k)) continue;
      if (typeof v === "number" && Number.isFinite(v)) res[k] = Math.round(v * 100) / 100;
      else if (ok && typeof v === "string" && /^[a-z0-9_-]{1,20}$/.test(v)) res[k] = v;
    }
    return res;
  };
  out.shape = small(look.shape, 20, false);
  out.face = small(look.face, 80, true);
  // The model's own head, shaped and coloured (client/head_shape.gd).
  const head = small(look.head, 40, false);
  const hex = (c) => typeof c === "string" && /^[0-9a-f]{6}$/i.test(c);
  const colors = Object.fromEntries(Object.entries(look.colors ?? {}).filter(([k, v]) => hex(k) && hex(v)));
  if (Object.keys(head).length) out.head = head;
  if (Object.keys(colors).length) out.colors = colors;
  // How what each hand holds sits in it (client/character_parts.gd HOLD).
  for (const hand of ["right", "left"]) {
    const h = small(look.hold?.[hand], 10, false);
    if (Object.keys(h).length) (out.hold ??= {})[hand] = h;
  }
  // An imported, auto-rigged model (client/custom_models.gd): file id = 16 hex digits.
  if (typeof look.model === "string" && /^[0-9a-f]{16}$/.test(look.model)) out.model = look.model;
  if (look.flat) out.flat = 1; // one flat picture (client/flat_figure.gd): pic, else its actor's avatar
  if (isPicture(look.pic)) out.pic = look.pic;
  if (isObjectKind(look.obj)) out.obj = look.obj; // an object instead of a body
  if (out.obj && typeof look.spec?.t === "string" && look.spec.t) { // ... with a texture of its own
    out.spec = { t: look.spec.t.slice(0, 300), s: clamp(look.spec.s, 0.01, Infinity), r: Math.round(clamp(look.spec.r ?? 0, 0, 3)), c: /^[0-9a-f]{6}$/i.test(look.spec.c) ? look.spec.c : "ffffff" };
  }
  // How a body without a skeleton stands and gets along (client/character_parts.gd clean checks the values).
  for (const k of ["turn", "tip", "lift"]) if (Number(look[k])) out[k] = Math.round(clamp(look[k], -360, 360) * 100) / 100;
  if (typeof look.walk === "string" && /^[a-z]{1,20}$/.test(look.walk)) out.walk = look.walk;
  if (look.whole) out.whole = 1;
  out.size = Math.round(clamp(look.size, 0.01, Infinity) * 100) / 100;
  out.width = Math.round(clamp(look.width, 0.01, Infinity) * 100) / 100;
  // Height 1-100 (50 = normal); also kept in actor flag foundry3d.height (foundry.js setLook).
  out.height = Number.isFinite(Number(look.height)) ? Math.round(Number(look.height)) : 50;
  return out;
}

// A picture in Foundry's data folder (client/character_parts.gd is_picture).
const isPicture = (p) => typeof p === "string" && p.length <= 400 && !/\.\.|[:\u0000-\u001f]/.test(p) && /\.(png|jpe?g|webp|bmp|svg)$/i.test(p);

// A character's look as the clients get it, with where its Foundry avatar is.
const lookOf = (userId, s) => {
  bigPictures?.remember(s.art || "", userId);
  bigPictures?.remember(s.look?.pic || "", userId);
  return { userId, look: s.look || null, art: s.art || "" };
};
const artOf = async (actorId) => (await foundry(F.artPaths, { list: [{ actorId }] }).catch(() => [""]))[0];

// Eye heights clicked on 3D models (client/eyes.gd): model key -> height in the model's
// own units. One list for all worlds, next to the imported models in Foundry's data folder.
const EYE_KEY = /^(part|model|base|face|flat|obj):/; // any name: it is only a key inside eyes.json, never a file path
let eyeHeights = null; // Promise of the list, read once
let eyeLock = Promise.resolve(); // changes are saved one at a time
function eyesOf() {
  if (!eyeHeights) {
    const p = foundry(F.loadEyes).then((raw) => Object.fromEntries(Object.entries(raw || {}).filter(([k, y]) => EYE_KEY.test(k) && Number.isFinite(y))));
    p.catch(() => { eyeHeights = null; }); // not read: the next one asks again
    eyeHeights = p;
  }
  return eyeHeights;
}
async function sendEyes(to) {
  // In parts, so that no message gets big.
  const parts = [{}];
  let size = 0;
  for (const [k, y] of Object.entries(await eyesOf())) {
    const n = Buffer.byteLength(JSON.stringify(k)) + 24;
    if (size > 0 && size + n > 30000) {
      parts.push({});
      size = 0;
    }
    parts[parts.length - 1][k] = y;
    size += n;
  }
  parts.forEach((list, i) => send({ to, type: "eyes", all: i === 0, list }));
}

// Effect kinds the client can draw (client/effects.gd SCENE_EFFECTS).
const SCENE_EFFECTS = ["fire", "smoke", "waterfall", "sparkles"];

// Keep only well-formed floors, walls and effects, so a bad message can't store junk.
function cleanScene(scene) {
  if (!scene || typeof scene !== "object") throw new Error("No scene data.");
  const num = (v) => typeof v === "number" && Number.isFinite(v);
  const r2 = (v) => Math.round(v * 100) / 100;
  // Texture palette (step 9): [{t, s, r, c}]. Ids are checked again by the clients.
  // "file:<name>" in Foundry's folder or "file:<source>/<name>" from the asset library (client textures.gd).
  const texId = (t) => (t.startsWith("file:") ? Files.isPicture(t.slice(5).replace(/^[a-z0-9-]{1,60}\//i, "")) : /^_?[a-z_]{1,20}$/i.test(t));
  const textures = (Array.isArray(scene.textures) ? scene.textures : []).map((t) =>
    t && typeof t === "object" && typeof t.t === "string" && texId(t.t)
      ? {
          t: t.t,
          s: num(t.s) ? Math.max(0.01, r2(t.s)) : 1,
          r: num(t.r) ? ((Math.round(t.r) % 4) + 4) % 4 : 0,
          c: typeof t.c === "string" && /^[0-9a-f]{6}$/i.test(t.c) ? t.c.toLowerCase() : "ffffff",
        }
      : { t: "stone", s: 1, r: 0, c: "ffffff" }
  );
  const pal = (v) => {
    const i = num(v) ? Math.round(v) : -1;
    return i >= 0 && i < textures.length ? i : -1;
  };
  const withTex = (arr, v) => (pal(v) >= 0 ? [...arr, pal(v)] : arr);
  const group = (v) => (num(v) ? Math.max(0, Math.round(v)) : 0);
  const floors = (Array.isArray(scene.floors) ? scene.floors : [])
    .filter((f) => Array.isArray(f) && num(f[0]) && num(f[1]))
    .map((f) => withTex([Math.round(f[0]), Math.round(f[1])], f[2]));
  const walls = (Array.isArray(scene.walls) ? scene.walls : [])
    .filter((w) => Array.isArray(w) && num(w[0]) && num(w[1]) && (w[2] === "x" || w[2] === "z"))
    .map((w) => withTex([Math.round(w[0] * 2) / 2, Math.round(w[1] * 2) / 2, w[2]], w[3]));
  // Effects on squares: [x, z, kind, facing, group, height of the cave floor]. Unknown kinds are dropped.
  const effects = (Array.isArray(scene.effects) ? scene.effects : [])
    .filter((e) => Array.isArray(e) && num(e[0]) && num(e[1]) && SCENE_EFFECTS.includes(e[2]))
    .map((e) => [Math.round(e[0]), Math.round(e[1]), e[2], num(e[3]) ? Math.round(e[3] * 1e5) / 1e5 : 0, ...(num(e[5]) && e[5] > 0 ? [num(e[4]) ? Math.max(0, Math.round(e[4])) : 0, Math.round(e[5] * 100) / 100] : num(e[4]) && e[4] > 0 ? [Math.round(e[4])] : [])]);
  // Objects anywhere on the map: [kind, x, z, facing, size, texture or -1].
  // Level heights (builder update 2): 0 = ground.
  const lvl = (v) => (num(v) ? Math.max(0, r2(v)) : 0);
  // A model from the asset library (client/models.gd): "asset:<library>/<path>".
  const assetKind = (k) => /^asset:(bundled|external)\/[A-Za-z0-9_.\/-]{1,200}\.(gltf|glb|obj|fbx)$/i.test(k) && !k.includes("..");
  // A picture as scenery (client/picture_piece.gd).
  const pictureKind = (k) => /^pic:[0-9.]{1,9},-?[0-9.]{1,7},[v-],[0-9a-f]{6}\|(file:)?[^|"\\<>\x00-\x1f]{1,300}$/.test(k) && !k.includes("..");
  const props = (Array.isArray(scene.props) ? scene.props : [])
    .filter((o) => Array.isArray(o) && typeof o[0] === "string" && (/^[a-z_]{1,24}$/.test(o[0]) || assetKind(o[0]) || pictureKind(o[0])) && num(o[1]) && num(o[2]))
    .map((o) => {
      const out = [o[0], r2(o[1]), r2(o[2]), num(o[3]) ? Math.round(o[3] * 1e5) / 1e5 : 0, num(o[4]) ? Math.max(0.01, r2(o[4])) : 1, pal(o[5]),
        group(o[6]), num(o[7]) && o[7] >= 0 ? Math.min(2147483647, Math.round(o[7])) : -1];
      const name = typeof o[9] === "string" ? o[9].replace(/[\u0000-\u001f"]/g, "").trim() : "";
      const blk = o[10] === 0 || o[10] === 1 ? o[10] : -1; // the DM's "Blocks movement" (missing = the kind's own)
      // Free place (client scene_view.gd "h"): height above the object's floor.
      const hh = num(o[11]) ? r2(o[11]) : 0;
      // -1 = sits on the ground and follows the terrain; lvl() alone would make it 0.
      const oy = num(o[8]) && o[8] < 0 ? -1 : lvl(o[8]);
      // Tilt (client "rx", "rz", radians): objects placed against walls and ceilings.
      const ang = (v) => (num(v) ? Math.round(v * 1e5) / 1e5 : 0);
      const tx = ang(o[12]), tz = ang(o[13]);
      const tilt = tx !== 0 || tz !== 0;
      // Attachment (client "u" persistent id, "p" the parent's id): kept only for linked objects.
      const uid = Number.isInteger(o[14]) && o[14] > 0 ? Math.min(2147483647, o[14]) : 0;
      const par = Number.isInteger(o[15]) && o[15] > 0 ? Math.min(2147483647, o[15]) : 0;
      // Mount side (client "m"): kept only when the DM overrode the kind's own.
      const mnt = isSide(o[16]) ? o[16] : "";
      // Stretched in height (client "v"), 1 = not.
      const tall = num(o[17]) && o[17] > 0 ? Math.max(0.001, Math.round(o[17] * 1000) / 1000) : 1;
      const far = o[18] ? 1 : 0; // always visible: the players' draw distance doesn't hide it
      const fog = far && num(o[19]) ? Math.min(1, Math.max(0, Math.round(o[19] * 1000) / 1000)) : 0; // ... and how much fog lies on it, near or far
      const soft = num(o[20]) && o[20] > 0 ? Math.round(o[20] * 1000) / 1000 : 0; // how wide the ground fades up on it (client soft_joins.gd)
      const sit = [-1, 1, 2].includes(o[21]) ? o[21] : 0; // on uneven ground: 1 level, 2 tilted; -1 = put on the ground when loaded (client footing.gd)
      const like = [1, 2, 3].includes(o[22]) ? o[22] : 0; // a floor, wall or ceiling for what is put on it (client resting.gd)
      const plain = !!o[23]; // casts no shadow
      const last = like > 0 || plain;
      const link = uid > 0 || mnt !== "" || tall !== 1 || far === 1 || soft > 0 || sit !== 0 || last;
      if (oy !== 0 || name || blk >= 0 || hh || tilt || link) out.push(oy);
      if (name || blk >= 0 || hh || tilt || link) out.push(name); // a name scripts use (MOVE, PATROL) and lights/sounds attach to
      if (blk >= 0 || hh || tilt || link) out.push(blk);
      if (hh || tilt || link) out.push(hh);
      if (tilt || link) out.push(tx, tz);
      if (link) out.push(uid, par);
      if (mnt || tall !== 1 || far || soft || sit || last) out.push(mnt);
      if (tall !== 1 || far || soft || sit || last) out.push(tall);
      if (far || soft || sit || last) out.push(far);
      if (fog || soft || sit || last) out.push(fog);
      if (soft || sit || last) out.push(soft);
      if (sit || last) out.push(sit);
      if (last) out.push(like);
      if (plain) out.push(1);
      return out;
    });
  // Shape rooms (step 7): polygons drawn in order; they merge in the clients.
  const coord = (v) => r2(v);
  const height = (v) => (num(v) ? Math.max(0.01, r2(v)) : 2);
  const bump = (v) => (Array.isArray(v) && num(v[0]) && num(v[1]) ? [Math.max(0, r2(v[0])), Math.max(0.01, r2(v[1]))] : [0, 1]);
  const pt = (q) => Array.isArray(q) && num(q[0]) && num(q[1]);
  // Wall styles (client scene_view.gd WALL_STYLES); "plain" is left out.
  const WALL_STYLES = ["arch", "framed", "battlement", "pillars", "kit_plaster", "kit_plaster_arch", "kit_brick", "kit_brick_arch"];
  const style = (o, v) => (WALL_STYLES.includes(v) || (typeof v === "string" && /^kit:[a-z0-9.]{1,80}$/.test(v)) ? { ...o, st: v } : o);
  // The GM's own textures on a kit wall's face (kf) and base (kb).
  const kitTex = (o, v) => ({ ...o, ...(pal(v.kf) >= 0 ? { kf: pal(v.kf) } : {}), ...(pal(v.kb) >= 0 ? { kb: pal(v.kb) } : {}) });
  const lines = (Array.isArray(scene.lines) ? scene.lines : [])
    .filter((l) => l && typeof l === "object" && pt(l.a) && pt(l.b))
    .map((l) => kitTex(style({ a: [coord(l.a[0]), coord(l.a[1])], b: [coord(l.b[0]), coord(l.b[1])], h: height(l.h), w: pal(l.w), bump: bump(l.bump), g: group(l.g), y: lvl(l.y) }, l.st), l));
  const rooms = (Array.isArray(scene.rooms) ? scene.rooms : [])
    .filter((r) => r && typeof r === "object" && Array.isArray(r.p))
    .map((r) => kitTex(style({
      p: r.p.filter((q) => Array.isArray(q) && num(q[0]) && num(q[1])).map((q) => [coord(q[0]), coord(q[1])]),
      cut: r.cut ? 1 : 0,
      roof: r.roof ? 1 : 0,
      f: pal(r.f), w: pal(r.w), r: pal(r.r),
      h: height(r.h), b: bump(r.b), g: group(r.g), y: lvl(r.y),
      ...(pt(r.sd) ? { sd: [coord(r.sd[0]), coord(r.sd[1])] } : {}), // where its bumps come from, once it was moved
    }, r.st), r))
    .filter((r) => r.p.length >= 3);
  // Doors: [x, z] (an open doorway) or [x, z, kind 0-2, locked 0/1, "name", level].
  const doors = (Array.isArray(scene.doors) ? scene.doors : [])
    .filter((q) => Array.isArray(q) && num(q[0]) && num(q[1]))
    .map((q) => {
      const kind = num(q[2]) ? Math.max(0, Math.min(2, Math.round(q[2]))) : 0;
      const lock = q[3] ? 1 : 0;
      const name = typeof q[4] === "string" ? q[4].replace(/[\u0000-\u001f]/g, "").trim() : "";
      const y = lvl(q[5]);
      // A kit door's own look (client models.gd door_style): "shape.frame.leaf".
      const kd = typeof q[6] === "string" && /^[a-z0-9]{1,12}\.[a-z0-9]{1,12}\.[a-z0-9]{1,12}$/.test(q[6]) ? q[6] : "";
      // A door of the scene's 3D model: its part there (client scene_model.gd).
      const leaf = typeof q[7] === "string" ? q[7].replace(/[\u0000-\u001f]/g, "").trim() : "";
      if (leaf) return [coord(q[0]), coord(q[1]), kind, lock, name, y, kd, leaf];
      if (kd) return [coord(q[0]), coord(q[1]), kind, lock, name, y, kd];
      return kind === 0 && !lock && !name && !y ? [coord(q[0]), coord(q[1])] : [coord(q[0]), coord(q[1]), kind, lock, name, y];
    });
  // Wall pieces: a whole edge of a room or line wall with its own type and face textures.
  const WALL_TYPES = ["wall", "none", "window", "glass", "force", "phantom", "invisible"];
  const pieces = (Array.isArray(scene.pieces) ? scene.pieces : [])
    .filter((v) => v && typeof v === "object" && pt(v.a) && pt(v.b) && WALL_TYPES.includes(v.t))
    .map((v) => ({
      a: [coord(v.a[0]), coord(v.a[1])], b: [coord(v.b[0]), coord(v.b[1])], t: v.t,
      f: [0, 1, 2, 3, 4, 5].map((i) => (Array.isArray(v.f) ? pal(v.f[i]) : -1)),
      y: lvl(v.y),
      // Kit walls: texture of the inside, outside and base; -1 = as the wall, -2 = the kit's own.
      ...(Array.isArray(v.k) && v.k.some((i) => i === -2 || pal(i) >= 0) ? { k: [0, 1, 2].map((i) => (v.k[i] === -2 ? -2 : pal(v.k[i]))) } : {}),
      // How wide its look fades into the next one at its ends: front a, b, back a, b (0 = a sharp edge).
      ...(Array.isArray(v.s) && v.s.length === 4 && v.s.every(num) && v.s.some((w) => w > 0) ? { s: v.s.map((w) => Math.max(0, r2(w))) } : {}),
      // ... and on which side of that end: 0 both, 1 only on this piece, 2 only on the next one.
      ...(Array.isArray(v.s) && Array.isArray(v.e) && v.e.length === 4 && v.e.every((x) => [0, 1, 2].includes(x)) && v.e.some((x) => x > 0) ? { e: v.e } : {}),
      // Light / sound blocked (1) or passing (0); missing = the wall type's own default.
      ...(v.lb === 0 || v.lb === 1 ? { lb: v.lb } : {}),
      ...(v.sb === 0 || v.sb === 1 ? { sb: v.sb } : {}),
      ...(v.vb === 0 || v.vb === 1 ? { vb: v.vb } : {}),
      // A window's own kit style ("window.shutters").
      ...(v.t === "window" && typeof v.ws === "string" && /^[a-z0-9]{1,16}\.[a-z0-9]{1,16}$/.test(v.ws) ? { ws: v.ws } : {}),
    }));
  // Ramps and stairs: from a (level y0) to b (level y1), w wide.
  const ramps = (Array.isArray(scene.ramps) ? scene.ramps : [])
    .filter((v) => v && typeof v === "object" && pt(v.a) && pt(v.b))
    .map((v) => ({
      a: [coord(v.a[0]), coord(v.a[1])], b: [coord(v.b[0]), coord(v.b[1])],
      w: num(v.w) ? Math.max(0.01, r2(v.w)) : 1, y0: lvl(v.y0), y1: lvl(v.y1),
      k: ["stairs", "spiral"].includes(v.k) ? v.k : "ramp", s: pal(v.s),
      // 1 = solid down to the floor, 0 = floating; missing (older scenes) = only spirals float.
      fill: v.fill === undefined ? (v.k === "spiral" ? 0 : 1) : v.fill ? 1 : 0,
      ...(v.h ? { h: 1 } : {}), // walkable only (a model shows the steps)
      ...(group(v.g) ? { g: group(v.g) } : {}),
      ...(num(v.se) && v.se > 0 ? { se: Math.round(v.se * 1000) / 1000 } : {}), // how wide the floor fades up on them (client soft_joins.gd)
    }));
  const roofs = (Array.isArray(scene.roofs) ? scene.roofs : [])
    .filter((f) => Array.isArray(f) && num(f[0]) && num(f[1]))
    .map((f) => withTex([Math.round(f[0]), Math.round(f[1])], f[2]));
  const skyIn = scene.sky && typeof scene.sky === "object" ? scene.sky : {};
  const SKIES = ["dark", "day", "dusk", "night", "overcast"];
  const skyPicture = (t) => typeof t === "string" && texId(t) && t.startsWith("file:") && !t.includes("..");
  const sky = skyIn.k === "image" && skyPicture(skyIn.t)
    ? { k: "image", t: skyIn.t }
    : { k: SKIES.includes(skyIn.k) ? skyIn.k : "dark" };
  // Time of day (hour 0-24); missing = the sky's own fixed light.
  if (num(skyIn.h) && skyIn.h >= 0 && skyIn.h <= 24) sky.h = Math.round(skyIn.h * 4) / 4;
  // The sky and the light follow the world clock (clock.js).
  if (skyIn.c) { sky.c = 1; delete sky.h; }
  // Its own pictures for dusk and night; missing = the usual ones.
  if (sky.k !== "dark") for (const time of ["dusk", "night"]) if (skyPicture(skyIn[time])) sky[time] = skyIn[time];
  // The players' draw distance and what stands on the horizon (client scene_sky.gd DEFAULTS).
  // Missing (older scenes) stays missing: the clients then choose the sky.
  const distIn = scene.distance && typeof scene.distance === "object" ? scene.distance : null;
  const seen = (k) => (distIn[k] === undefined || distIn[k] ? 1 : 0);
  const distance = distIn && {
    on: seen("on"), d: num(distIn.d) ? Math.max(0, r2(distIn.d)) : 150,
    trees: seen("trees"), hills: seen("hills"), mountains: seen("mountains"), clouds: seen("clouds"),
    size: num(distIn.size) ? Math.max(0, r2(distIn.size)) : 100,
  };
  // Lighting (off = evenly lit, as before). amb = the light where no lamp shines.
  const li = scene.lighting && typeof scene.lighting === "object" ? scene.lighting : {};
  // In percent; older scenes have a word (client/scene_fx.gd BASE_WORDS).
  const amb = num(li.amb) ? Math.max(0, Math.min(100, Math.round(li.amb))) : { dark: 0, dim: 27, bright: 100 }[li.amb] || 0;
  const lighting = { on: li.on ? 1 : 0, amb };
  const attach = (v) => (typeof v === "string" ? v.replace(/[\u0000-\u001f"]/g, "").trim() : "");
  const colour = (v) => (typeof v === "string" && /^[0-9a-f]{6}$/i.test(v) ? v.toLowerCase() : "ffcc88");
  // Lights: bright and dim radius in squares; neg = 1 darkness, 2 smoke; on = an object's name (follows it).
  const lights = (Array.isArray(scene.lights) ? scene.lights : [])
    .filter((l) => l && typeof l === "object" && num(l.x) && num(l.z))
    .map((l) => {
      const b = num(l.b) ? Math.max(0, r2(l.b)) : 2;
      const out = { x: r2(l.x), z: r2(l.z), y: lvl(l.y), b, d: num(l.d) ? Math.max(b, r2(l.d)) : b * 2, c: colour(l.c), neg: l.neg === 2 ? 2 : l.neg ? 1 : 0 };
      if (attach(l.on)) out.on = attach(l.on);
      if (num(l.h)) out.h = r2(l.h); // own height above its level (default 1.5)
      if (num(l.e)) out.e = Math.max(0, r2(l.e)); // brightness in percent (default 100)
      if (l.sh === 0) out.sh = 0; // objects cast no shadow in it
      if (l.off) out.off = 1; // switched off
      if (group(l.g)) out.g = group(l.g);
      return out;
    });
  // Objects that give another light than usual (client asset_roles.gd): [kind, bright, dim,
  // colour, height, brightness %]; [kind] = no light.
  const propLights = (Array.isArray(scene.propLights) ? scene.propLights : [])
    .filter((v) => Array.isArray(v) && typeof v[0] === "string" && (/^[a-z_]{1,24}$/.test(v[0]) || assetKind(v[0])) && (v.length === 1 || [v[1], v[2], v[4]].every(num)))
    .map((v) => (v.length === 1 ? [v[0]] : [v[0], Math.max(0, r2(v[1])), Math.max(0, r2(v[2])), colour(v[3]), r2(v[4]), num(v[5]) ? Math.max(0, r2(v[5])) : 100]));
  // Sounds: built-in loop or a sound file in Foundry's data folder; r = how far it carries.
  const SOUND_LOOPS = ["fire", "wind", "drip", "water", "hum", "crowd", "rain"];
  const sounds = (Array.isArray(scene.sounds) ? scene.sounds : [])
    .filter((v) => v && typeof v === "object" && num(v.x) && num(v.z) && typeof v.s === "string")
    .filter((v) => SOUND_LOOPS.includes(v.s) || Files.isSound(v.s))
    .map((v) => {
      const out = { x: coord(v.x), z: coord(v.z), y: lvl(v.y), s: v.s, r: num(v.r) ? Math.max(0.05, r2(v.r)) : 8, v: num(v.v) ? Math.max(0, r2(v.v)) : 0.8 };
      if (attach(v.on)) out.on = attach(v.on);
      if (num(v.h)) out.h = r2(v.h); // own height above its level (default 1.0)
      if (group(v.g)) out.g = group(v.g);
      return out;
    });
  // Ground areas (client ground.gd): outline p, holes h, texture f, level y,
  // u = 1 rooms show their own floor over it, 0 it lies on their floors too.
  const r3 = (v) => Math.round(v * 1000) / 1000;
  const ring = (list) => (Array.isArray(list) ? list.filter(pt).map((q) => [r3(q[0]), r3(q[1])]) : []);
  const grounds = (Array.isArray(scene.grounds) ? scene.grounds : [])
    .filter((v) => v && typeof v === "object" && Array.isArray(v.p))
    .map((v) => {
      const out = { p: ring(v.p), f: pal(v.f), y: lvl(v.y), u: v.u ? 1 : 0 };
      const holes = (Array.isArray(v.h) ? v.h : []).map(ring).filter((h) => h.length >= 3);
      if (holes.length) out.h = holes;
      return out;
    })
    .filter((v) => v.p.length >= 3);
  // A mask (client paint_mask.gd): m 0 off, 1 only these textures may change, 2 these never; t their ids ("" = no texture).
  const maskOf = (v) =>
    v && typeof v === "object" && [0, 1, 2].includes(v.m) && Array.isArray(v.t)
      ? { m: v.m, t: v.t.filter((id) => id === "" || (typeof id === "string" && texId(id) && !id.includes(".."))) }
      : null;
  const mask = maskOf(scene.mask);
  // Where the edges between two textures are soft (client soft_edges.gd): area p, holes h, level y, w how
  // wide, mask: the textures that stay whole there, k: which edges (soft_joins.gd; none = textures side by side).
  const soft = (Array.isArray(scene.soft) ? scene.soft : [])
    .filter((v) => v && typeof v === "object" && num(v.w) && v.w > 0)
    .map((v) => {
      const holes = (Array.isArray(v.h) ? v.h : []).map(ring).filter((h) => h.length >= 3);
      const kept = maskOf(v.mask);
      return { p: ring(v.p), y: lvl(v.y), w: r3(v.w), ...(holes.length ? { h: holes } : {}), ...(["floor", "foot", "corner", "roof", "eave"].includes(v.k) ? { k: v.k } : {}), ...(kept && kept.m ? { mask: kept } : {}) };
    })
    .filter((v) => v.p.length >= 3 && v.w > 0);
  // Where players start (DM's Spawn point tool): [x, z, level].
  const sp = scene.spawn;
  const spawn = pt(sp) ? [coord(sp[0]), coord(sp[1]), lvl(sp[2])] : null;
  const out = { format: 1, floors, walls, effects, props, textures, rooms, lines, doors, roofs, sky, ...(distance ? { distance } : {}), pieces, ramps, lighting, lights, sounds };
  // Kit windows placed one per wall section: [x, z, level, "window.shutters"].
  const windows = (Array.isArray(scene.windows) ? scene.windows : [])
    .filter((v) => Array.isArray(v) && v.length >= 4 && num(v[0]) && num(v[1]) && typeof v[3] === "string" && /^[a-z0-9]{1,16}\.[a-z0-9]{1,16}$/.test(v[3]))
    .map((v) => [coord(v[0]), coord(v[1]), lvl(v[2]), v[3]]);
  if (windows.length) out.windows = windows;
  if (spawn) out.spawn = spawn;
  if (propLights.length) out.propLights = propLights;
  // How loud music, ambience and effects are in it (client scene_view.gd clean_vol); missing = 1.
  const vol = {};
  for (const k of ["music", "ambience", "effects"]) if (num(scene.vol?.[k]) && scene.vol[k] !== 1) vol[k] = Math.min(1, Math.max(0, Math.round(scene.vol[k] * 1e4) / 1e4));
  if (Object.keys(vol).length) out.vol = vol;
  if (Array.isArray(scene.mix)) out.mix = cleanMix(scene.mix); // its music and ambience (music.js); [] = silence
  if (scene.combat && typeof scene.combat === "object") out.combat = cleanCombat(scene.combat); // its own combat music
  if (grounds.length) out.grounds = grounds;
  if (soft.length) out.soft = soft;
  if (mask && (mask.m || mask.t.length)) out.mask = mask;
  // What the world is made of where nothing else lies; missing = grass, -1 = plain.
  if (num(scene.base)) out.base = pal(scene.base);
  // Stickers, later ones on top (client stickers.gd): t picture, p where, n which way the surface
  // faces, r turn, w / h size; left out when usual: c tint, a how solid, name, off (hidden at the
  // start), o (also over objects), g group, u the object it is on (p, n, w, h in its own space).
  const vec = (v, k) => (Array.isArray(v) && v.length === 3 && v.every(num) ? v.map((x) => Math.round(x * k) / k) : null);
  const stickers = (Array.isArray(scene.stickers) ? scene.stickers : []).flatMap((s) => {
    const p = s && vec(s.p, 1e3);
    const n = s && vec(s.n, 1e4);
    if (!p || !n || !n.some((x) => x !== 0) || typeof s.t !== "string" || !texId(s.t) || s.t.includes("..")) return [];
    const size = (v) => (num(v) ? Math.max(0.001, Math.round(v * 1e3) / 1e3) : 1);
    const v = { t: s.t, p, n, r: num(s.r) ? Math.round(s.r * 1e4) / 1e4 : 0, w: size(s.w), h: size(s.h) };
    if (typeof s.c === "string" && /^[0-9a-f]{6}$/i.test(s.c) && s.c.toLowerCase() !== "ffffff") v.c = s.c.toLowerCase();
    if (num(s.a) && s.a < 1) v.a = Math.max(0, r2(s.a));
    const name = typeof s.name === "string" ? s.name.replace(/[\u0000-\u001f"]/g, "").trim() : "";
    if (name) v.name = name;
    if (s.off === 1) v.off = 1;
    if (s.o === 1) v.o = 1;
    if (group(s.g)) v.g = group(s.g);
    if (group(s.u)) v.u = group(s.u);
    return [v];
  });
  if (stickers.length) out.stickers = stickers;
  // Sheets of water in hollows of the terrain (client water.gd): outline p, holes h, height of the surface y, tint c.
  const water = (Array.isArray(scene.water) ? scene.water : [])
    .filter((v) => v && typeof v === "object" && Array.isArray(v.p) && num(v.y))
    .map((v) => {
      const w = { p: ring(v.p), y: r2(v.y) };
      const holes = (Array.isArray(v.h) ? v.h : []).map(ring).filter((h) => h.length >= 3);
      if (holes.length) w.h = holes;
      if (typeof v.c === "string" && /^[0-9a-f]{6}$/i.test(v.c)) w.c = v.c.toLowerCase();
      return w;
    })
    .filter((v) => v.p.length >= 3);
  if (water.length) out.water = water;
  // Caves dug out of solid rock (client carved.gd): blocks "i,j,k" of 16 * 16 * 16 bytes, deflated;
  // textures w (walls, ceilings) and f (floors); open: [x, y, z, radius] where the crust is open.
  // A 3D model that is the scene (client scene_model.gd): its file, name, size, place and turn.
  const hull = scene.model;
  if (hull && typeof hull === "object" && Models.valid(String(hull.id))) {
    const n4 = (v, d) => (num(v) ? Math.round(v * 1e4) / 1e4 : d);
    out.model = { id: String(hull.id), n: String(hull.n || "").replace(/[\u0000-\u001f]/g, ""), s: num(hull.s) && hull.s > 0 ? hull.s : 1,
      x: n4(hull.x, 0), y: n4(hull.y, 0), z: n4(hull.z, 0), r: n4(hull.r, 0) };
    if (Number.isInteger(hull.u) && hull.u > 0 && hull.u < 6) out.model.u = hull.u; // which way is up in the file
  }
  if (scene.rock && typeof scene.rock === "object" && scene.rock.blocks && typeof scene.rock.blocks === "object") {
    const blocks = {};
    for (const [k, v] of Object.entries(scene.rock.blocks)) if (/^-?\d{1,6},-?\d{1,6},-?\d{1,6}$/.test(k) && rockBlock(v)) blocks[k] = v;
    if (Object.keys(blocks).length)
      out.rock = {
        blocks, w: pal(scene.rock.w), f: pal(scene.rock.f),
        open: (Array.isArray(scene.rock.open) ? scene.rock.open : []).filter((o) => Array.isArray(o) && o.length >= 4 && o.every(num)).map((o) => [r2(o[0]), r2(o[1]), r2(o[2]), Math.max(0.05, r2(o[3]))]),
      };
  }
  // Fog (client scene_fog.gd DEFAULTS); missing = the scene never had any. lo / hi = storeys, missing = all.
  const fg = scene.fog;
  if (fg && typeof fg === "object" && Object.keys(fg).length) {
    const r4 = (v) => Math.round(v * 1e4) / 1e4;
    const atLeast0 = (v, d) => (num(v) ? Math.max(0, r4(v)) : d);
    out.fog = {
      on: fg.on ? 1 : 0, c: typeof fg.c === "string" && /^[0-9a-f]{6}$/i.test(fg.c) ? fg.c.toLowerCase() : "c4ccd4",
      dd: atLeast0(fg.dd, 0.03), st: atLeast0(fg.st, 30), md: atLeast0(fg.md, 0.6), h: atLeast0(fg.h, 1),
      sp: num(fg.sp) ? r4(fg.sp) : 0.3, dir: num(fg.dir) ? r4(fg.dir) : 90,
      in: fg.in === 0 ? 0 : 1, out: fg.out === 0 ? 0 : 1,
      ...(num(fg.lo) ? { lo: r4(fg.lo) } : {}), ...(num(fg.hi) ? { hi: r4(fg.hi) } : {}),
    };
  }
  // Rain or snow (client scene_weather.gd DEFAULTS); missing = the scene never had any.
  if (scene.weather && typeof scene.weather === "object" && Object.keys(scene.weather).length) out.weather = cleanWeather(scene.weather);
  // The road of a travel scene; missing = none.
  const road = Travel.clean(scene.travel, pal, num, (k) => /^[a-z_]{1,24}$/.test(k) || assetKind(k));
  if (road) out.travel = road;
  // Terrain: the heights of the ground storey, checked as the clients read it (client
  // terrain.gd): {cell, at: [x, z], blocks: {"i,j": base64 of 32 * 32 little-endian 32-bit
  // floats, x fastest}}, or as older scenes have it, in one sheet: {origin: [x, z], cell,
  // w, h, heights: base64 of w * h of them}. A bad one is dropped, as the clients would.
  const tr = scene.terrain;
  const heights = (text, n) => {
    const raw = typeof text === "string" ? Buffer.from(text, "base64") : Buffer.alloc(0);
    if (raw.length !== n * 4) return null;
    for (let k = 0; k < n; k++) if (!Number.isFinite(raw.readFloatLE(k * 4))) raw.writeFloatLE(0, k * 4);
    return raw.toString("base64");
  };
  const cell = tr && num(tr.cell) ? Math.max(0.25, Math.min(10, tr.cell)) : 0;
  if (cell && tr.blocks && typeof tr.blocks === "object" && pt(tr.at)) {
    const blocks = {};
    for (const [k, v] of Object.entries(tr.blocks)) {
      const ok = /^-?\d{1,6},-?\d{1,6}$/.test(k) && heights(v, 1024);
      if (ok) blocks[k] = ok;
    }
    if (Object.keys(blocks).length) out.terrain = { at: [r2(tr.at[0]), r2(tr.at[1])], cell, blocks };
  } else if (cell && pt(tr.origin) && num(tr.w) && num(tr.h)) {
    const [w, h] = [Math.trunc(tr.w), Math.trunc(tr.h)];
    const all = w >= 2 && h >= 2 && heights(tr.heights, w * h);
    if (all) out.terrain = { origin: [r2(tr.origin[0]), r2(tr.origin[1])], cell, w, h, heights: all };
  }
  return out;
}

// Places enemies in the shown scene (DM's Place tool or a SPAWN script line).
// A fight goes on without them until the GM (or TURNS START WITH) puts them in.
async function placeEnemies(list) {
  // (spawned: true marks those of a script, which Reset all triggers takes away again)
  const own = [...new Set(list.map((e) => e.type))].filter((t) => ENEMY_TYPES[t]);
  if (own.length) await contentLocked(() => foundry(F.kindActors, { types: Object.fromEntries(own.map((t) => [t, ENEMY_TYPES[t]])), rules: characterRules() }));
  // draw: with a look of their kind's list; without one that fits, as they are.
  const kinds = [...new Set(list.filter((e) => e.draw).map((e) => e.type))];
  const looks = kinds.length ? await foundry(Looks.read, { kinds }) : [];
  for (const e of list) {
    const one = e.draw && Looks.pick(Looks.parse(looks[kinds.indexOf(e.type)]?.looks));
    if (one) Object.assign(e, drawn(one, e.tall && e));
  }
  const newIds = (await contentLocked(() => foundry(F.enemyPlace, { sceneId: syncSceneId, list, types: ENEMY_TYPES }))) || [];
  newIds.forEach((id, i) => list[i] && zoneUpdate(stateNow(list[i].scene), enemyKey(id), list[i].x, list[i].z, list[i].y, null));
  await broadcastPositions();
  return newIds;
}

// A look as a creature's token has it: the height goes where Selection > Height has it, so
// there is only one.
const bodyLook = (look, own = []) => (look ? { look: JSON.stringify({ ...look, height: 50 }), h: look.height, own } : { look: "" });

// A look the GM gave to that creature, as its token has it (looks.js standing).
async function lookFor(id, look, raw) {
  if (!look) return bodyLook(null);
  const [kind] = await foundry(Looks.read, { sceneId: syncSceneId, kinds: [{ token: id }] });
  const s = Looks.standing(look, raw, Looks.parseStand(kind?.stand));
  return bodyLook(s.look, s.own);
}

// An entry of a kind's list (looks.js) as a token has it.
const drawn = (one, now) => ({ model: cleanModel(one.model), h: undefined, own: [], ...bodyLook(one.look && cleanLook(one.look), one.own), drawn: true, from: one.id, ...keepHeight(one, now) });
// now = the creature as it is ({ h, tall }): a height set by hand (Selection) stays.
const keepHeight = (one, now) => (now?.tall ? { h: now.h, tall: true, own: [...(one.own || []).filter((k) => k !== "height"), ...(now.h === 50 ? ["height"] : [])] } : {});

// Tells a GM the looks of a kind: who = as they asked, { type }, { ref } or { id } of a placed one.
async function sendLooks(to, who, change) {
  const type = String(who?.type || ""), ref = cleanRef(who?.ref);
  if (change && ENEMY_TYPES[type]) await contentLocked(() => foundry(F.kindActors, { types: { [type]: ENEMY_TYPES[type] }, rules: characterRules() }));
  // (a compendium's creature comes into the world with its first look)
  const kind = change && ref ? "actor:" + (await contentLocked(() => foundry(F.contentEnemy, ref))).id
    : ref || (who?.id ? { token: String(who.id) } : type);
  const actor = (await foundry(Looks.read, { sceneId: syncSceneId, kinds: [kind] }))[0];
  let o = Looks.parse(actor?.looks), stand = Looks.parseStand(actor?.stand);
  if (change?.op === "stand") {
    if (!actor) throw new Error("That creature is no longer in Foundry.");
    stand = Looks.changedStand(stand, change.stand);
    await foundry(Looks.write, { actorId: actor.actorId, stand: JSON.stringify(stand) });
    await broadcastPositions();
  } else if (change) {
    if (!actor) throw new Error("That creature is no longer in Foundry.");
    const look = change.look ? cleanLook(change.look) : null;
    o = Looks.changed(o, { ...change, model: cleanModel(change.model), look, own: [], ...(look ? Looks.standing(look, change.look, stand) : {}), name: cleanText(change.name, 60) });
    await foundry(Looks.write, { actorId: actor.actorId, looks: JSON.stringify(o) });
  }
  const parts = Bodies.parts(o.list, MAX_MESSAGE);
  const [art] = actor ? await foundry(F.artPaths, { list: [{ actorId: actor.actorId }] }).catch(() => []) : []; // its avatar, for flat ones
  parts.forEach((list, i) => send({ to, type: "looks", who, name: actor?.name || "", art: art || "", draw: o.draw, stand, list, first: i === 0, last: i === parts.length - 1 }));
}
let looksLock = Promise.resolve(); // changes one after another

// "Save as default for this kind" (character editor), one creature per message as looks are big;
// save = the same for all of one press, last = the last of them. placed: also those already there.
const defaultSaves = new Map(); // GM -> { save, picked: ids, kinds: actorId -> { was, done, ids } }
async function saveDefault(from, msg) {
  const look = cleanLook(msg.look);
  const [now] = await foundry(Looks.tokens, { sceneId: syncSceneId, ids: [String(msg.id || "")] });
  const [actor] = await foundry(Looks.read, { sceneId: syncSceneId, kinds: [{ token: String(msg.id || "") }] });
  if (!look) throw new Error("That look is damaged.");
  let s = defaultSaves.get(from);
  if (s?.save !== msg.save) defaultSaves.set(from, (s = { save: msg.save, picked: [], kinds: new Map() }));
  if (now && actor) {
    const o = Looks.parse(actor.looks);
    if (!s.kinds.has(actor.actorId)) s.kinds.set(actor.actorId, { was: o, done: new Set(), id: now.id });
    const k = s.kinds.get(actor.actorId);
    const s2 = Looks.standing(look, msg.look, Looks.parseStand(actor.stand));
    const r = Looks.asDefault(o, now, { model: now.model, ...s2, name: actor.name }, k.done);
    k.done.add(r.id);
    s.picked.push(now.id);
    await foundry(Looks.write, { actorId: actor.actorId, looks: JSON.stringify(r.o) });
    await foundry(F.enemySetLook, { sceneId: syncSceneId, id: now.id, ...bodyLook(s2.look, s2.own), from: r.id });
  }
  if (!msg.last) return;
  defaultSaves.delete(from);
  for (const [actorId, k] of msg.placed ? s.kinds : []) {
    const o = Looks.parse((await foundry(Looks.read, { kinds: ["actor:" + actorId] }))[0]?.looks);
    const set = [];
    for (const t of await foundry(Looks.tokens, { sceneId: syncSceneId, actorId })) {
      if (s.picked.includes(t.id)) continue;
      // The kind had one look (or none): all of them. Several: those that have the changed ones.
      const had = k.was.list.find((e) => e.id === t.from) || k.was.list.find((e) => Looks.isLike(e, t));
      const one = k.was.list.length <= 1 && k.done.size > 1 ? Looks.pick({ draw: "both", list: o.list.filter((e) => k.done.has(e.id)) })
        : o.list.find((e) => k.done.has(e.id) && (k.was.list.length <= 1 || e.id === had?.id));
      if (one) set.push({ id: t.id, ...drawn(one) });
    }
    if (set.length) await foundry(Looks.tokens, { sceneId: syncSceneId, set });
  }
  await broadcastPositions();
  if (!s.kinds.size) throw new Error("That creature is no longer in Foundry.");
  for (const k of s.kinds.values()) await sendLooks(from, { id: k.id });
}

// Creatures as a GM's client sends them (enemy-place, fill-place). Returns the ids of their tokens, in the same order.
async function placeFor(enemies, sceneName) {
  const list = (Array.isArray(enemies) ? enemies : [])
    .map((e) => ({
      type: String(e?.type || ""),
      ref: cleanRef(e?.ref),
      model: cleanModel(e?.model),
      attitude: ["enemy", "neutral", "friendly"].includes(e?.attitude) ? e.attitude : "",
      look: e?.look ? cleanLook(e.look) : null,
      h: Math.round(Number(e?.look ? e.look.height : e?.h)) || 0, // 0 = as its actor has it
      tall: !!e?.tall,
      raw: e?.look || { height: e?.h },
      draw: !!e?.draw,
      ...(e?.name ? { name: cleanText(e.name, 200) } : {}),
      ...(e?.known ? { known: true } : {}),
      ...(typeof e?.lively === "boolean" ? { lively: e.lively } : {}),
      groups: Groups.ids(groups, Array.isArray(e?.groups) ? e.groups.map(String) : []),
      behave: e?.behave ? JSON.stringify(Behave.clean({ ...e.behave, centre: [Number(e?.x), Number(e?.z), Number(e?.y) || 0] })) : "",
      x: Math.round(Number(e?.x) * 100) / 100,
      z: Math.round(Number(e?.z) * 100) / 100,
      rot: Math.round((Number(e?.rot) || 0) * 100) / 100,
      y: Math.max(0, Math.round((Number(e?.y) || 0) * 100) / 100),
      scene: sceneName,
    }))
    .filter((e) => (ENEMY_TYPES[e.type] || ACTOR_TYPE.test(e.type) || e.ref) && Number.isFinite(e.x) && Number.isFinite(e.z));
  if (!sceneName) throw new Error("Save the scene first: creatures belong to a saved scene.");
  if (list.length === 0) throw new Error("Nothing to place.");
  // Creatures from the content browser: a compendium one is copied into the world once.
  const resolved = new Map();
  for (const e of list) {
    if (!e.ref) continue;
    const k = e.ref.src + "|" + e.ref.id;
    if (!resolved.has(k)) resolved.set(k, (await contentLocked(() => foundry(F.contentEnemy, e.ref))).id);
    e.type = "actor:" + resolved.get(k);
  }
  const kinds = [...new Set(list.map((e) => e.type))];
  const stands = (await foundry(Looks.read, { kinds })).map((k) => Looks.parseStand(k?.stand));
  for (const e of list) {
    const s = Looks.standing(e.look || { height: e.h || 50 }, e.raw, stands[kinds.indexOf(e.type)]);
    Object.assign(e, { look: e.look ? bodyLook(s.look).look : "", h: e.h && s.look.height, own: s.own });
    delete e.ref;
    delete e.raw;
  }
  return placeEnemies(list);
}

// Takes creatures out of the game (ids null = all of that scene).
async function removeEnemies(ids, sceneName) {
  const gone = (id, name) => (ids ? ids.includes(id) : sceneName === name);
  for (const sc of states.values()) {
    for (const k of [...sc.zones.keys()]) {
      if (k.startsWith("e:") && gone(k.slice(2), sc.name)) sc.zones.delete(k);
    }
    for (const k of [...sc.acts.keys()]) if (k.startsWith("e:") && gone(k.slice(2), sc.name)) sc.acts.delete(k);
  }
  // First out of their fights, so that the turn goes on to the right one.
  for (const turn of [...fights.values()]) {
    const list = [...new Set([...turn.order, ...[turn, ...turn.waiting].map((f) => f.enemy)].map((o) => o?.tokenId))].filter((id) => id && !sessionByToken(id)[0] && gone(id, turn.scene));
    if (list.length) await changeFighters(turn.scene, [], list).catch((e) => console.warn("Could not take somebody out of the fight: " + e.message));
  }
  await foundry(F.enemyDelete, { sceneId: syncSceneId, ids, sceneTag: sceneName });
  for (const [gm, p] of [...possessed]) {
    if (p.enemy && gone(p.tokenId, p.scene)) endPossession(gm, "That enemy was removed.");
  }
}

// ---------- Content browser helpers ----------
const ACTOR_TYPE = /^actor:[A-Za-z0-9]{16}$/;
const MAX_MESSAGE = 50000; // bytes: long lists go in parts of about this size, so that no message holds up the others
const BIG_MESSAGE = 3000000; // bytes: more than that the game can't take at once (client/foundry_link.gd: 4 MB)
// Items lying in a scene: {id, ref, name, count, x, z, y, look} (lootOf).
let nextLootId = 1;
const lootGone = new Map(); // item id -> { l, scene }: what a GM took away, for undo

// What scenes that were laid into others brought along.
const joins = new Joins.Joins({
  tokens: (name) => foundry(Joins.tokens, { sceneId: syncSceneId, name: renamed.get(name) || name }),
  whole: (ids) => foundry(Joins.whole, { sceneId: syncSceneId, ids }),
  apply: (list) => foundry(Joins.apply, { sceneId: syncSceneId, list }),
  lootOf: (name) => lootOf(renamed.get(name) || name),
  lootChanged,
  nextId: () => String(nextLootId++),
  moved: (name, list) => { for (const c of list) creatureJumped(stateNow(name), c.id, c); },
  calm: (name) => { stateNow(name).calm = Date.now() + 3000; },
  removed: (ids) => removeEnemies(ids),
  positions: () => broadcastPositions(),
});

// Imports and folder creation run one at a time (two GMs at once would duplicate them).
let contentLock = Promise.resolve();
function contentLocked(fn) {
  const run = contentLock.then(fn);
  contentLock = run.catch(() => {});
  return run;
}

// { src: "world" | compendium id, id } from a client, or null.
function cleanRef(r) {
  if (!r || typeof r !== "object") return null;
  const src = String(r.src || ""), id = String(r.id || "");
  if (!(src === "world" || /^[\w.-]{1,80}$/.test(src)) || !/^[A-Za-z0-9]{16}$/.test(id)) return null;
  return { src, id };
}

// A 3D model id for an enemy (client/avatar.gd MODEL_CHOICES); unknown ids fall back in the client.
function cleanModel(m) {
  return typeof m === "string" && (/^[a-z0-9_-]{1,30}$/.test(m) || isObjectKind(m)) ? m : "";
}

// An object as a body (client/object_figure.gd): one of the library, an imported model or a
// built-in object. The client knows which there are.
function isObjectKind(m) {
  return typeof m === "string" && !m.includes("..") && (/^asset:(bundled|external)\/[A-Za-z0-9_.\/-]{1,200}\.(gltf|glb|obj|fbx)$/i.test(m)
    || /^model:[0-9a-f]{16}$/.test(m) || /^[a-z0-9_]{1,30}$/.test(m));
}

// Which side of a thing lies on the surface: a name, or the direction away from it (client resting.gd).
const isSide = (m) => ["base", "back", "top"].includes(m) || (typeof m === "string" && /^-?\d(\.\d{1,3})?(,-?\d(\.\d{1,3})?){2}$/.test(m));

// How a laid item lies, if not as usual: turned, how high over the floor, its size, on which side.
function lies(l) {
  const out = {};
  if (Array.isArray(l.r) && l.r.length === 3 && l.r.every(Number.isFinite)) out.r = l.r.map((n) => Math.round(n * 1e5) / 1e5);
  if (Number.isFinite(l.h)) out.h = Math.round(l.h * 1000) / 1000;
  if (Number.isFinite(l.s) && l.s > 0 && l.s !== 1) out.s = Math.max(0.001, Math.round(l.s * 1000) / 1000);
  if (isSide(l.m)) out.m = l.m;
  return out;
}

// What a laid item looks like: an object of the game, or a model of the asset library.
function laidLook(k) {
  return PROP_KINDS.includes(k) || (isObjectKind(k) && k.startsWith("asset:")) ? k : "chest";
}

function cleanText(t, max, multiline) {
  const re = multiline ? /[\u0000-\u0009\u000b-\u001f]/g : /[\u0000-\u001f]/g;
  return typeof t === "string" ? t.replace(re, "").trim().slice(0, max) : "";
}

// shown: these lie in the players' scene (else in one that only a GM views).
function lootMessage(to, scene, list) {
  return { to, type: "loot", scene, shown: isLive(scene), reach: placed.reach(),
    items: list.map((l) => ({ id: l.id, name: l.name, count: l.count, x: l.x, z: l.z, y: l.y, look: placed.shown(l).look, ...(placed.shown(l).act ? { act: placed.shown(l).act } : {}), ...(l.own ? { own: 1 } : {}), ...(l.money ? { money: 1 } : {}), ...lies(l),
      ...(l.doc ? { by: l.by, who: l.who } : {}), ...(l.lt ? { lt: l.lt } : {}), ...(l.lit === undefined ? {} : { lit: l.lit }) })) };
}

// Items that players put down themselves (placing.js).
let lootLine = Promise.resolve(); // changes of the stored lists, one after the other
const inLootLine = (work) => {
  const run = lootLine.then(work);
  lootLine = run.catch(() => {});
  return run;
};
const laying = {
  foundry, send, reach: () => newChars.reach(), metres: Systems.METRES, lies, list: lootOf, changed: lootChanged,
  nextId: () => String(nextLootId++),
  doubt(scene, k, then, key) {
    if (sessions.has(key)) sessions.get(key).importSnap = null; // (as in done: undoing an import could double it)
    doubts.set(scene, [...(doubts.get(scene) || []), { k, then: (there) => { then?.(there); if (sessions.has(key)) sendSheets(key).catch(() => {}); } }]);
    const tell = () => lootChanged(scene).catch((e) => { // everybody sees it as it is, as soon as Foundry answers
      console.warn("Could not read what lies in the scene: " + e.message);
      if (doubts.has(scene)) setTimeout(tell, 5000);
    });
    tell();
  },
  gm: (from) => dms.has(from),
  body(from) {
    const s = actingSession(from);
    if (!s) throw new Error("Join first.");
    return { s, ref: actorRef(s), key: s.enemy ? "" : s.ownerId || from, by: s.actorId };
  },
  may: mayAct,
  turn(from) {
    const s = actingSession(from), turn = s && !s.enemy && turnIn(s.scene);
    return turn && turn.player && turn.player.userId === (s.ownerId || from) ? turn.player : null;
  },
  one(work) {
    const run = bodyLock.then(() => inLootLine(work));
    bodyLock = run.catch(() => {});
    return run;
  },
  async done(from, b) {
    if (b.key) {
      sessions.get(b.key).importSnap = null; // undoing an import would double it
      return sendSheets(b.key);
    }
    const sheet = await foundry(F.sheetData, b.ref).catch(() => null);
    if (sheet) send({ to: from, type: "sheet", sheet });
  },
  passing(scene, list) {
    const msg = { type: "loot-at", scene, items: list.map((l) => ({ id: l.id, x: l.x, z: l.z, y: l.y, ...lies(l) })) };
    if (isLive(scene)) send({ to: "all", ...msg });
    else for (const [gm, d] of dms) if (d.view === scene) send({ to: gm, ...msg });
  },
  forget(k) { for (const [id, g] of lootGone) if (g.l.k === k) lootGone.delete(id); },
};
const placed = Placing.placing(laying);

// Things that are thrown (throwing.js).
const throws = Throwing.throwing({
  ...laying, placed, far: () => newChars.throwFar(), can: () => gameSystem.can.includes("throwing"),
  target: (scene, who) => targetRef(scene, { targetUserId: who?.userId, targetId: who?.id }),
  askGm: (from, item) => askThrow(from, item),
  async start(from, { scene, b, itemId, target, on, light, hurt, thrown }) {
    const attacker = refOf(from, b.s), one = turnOneOf(from);
    const unpay = await pay(one, { scene, ref: attacker, what: hurt ? "attack" : "use", itemId: "" });
    try {
      await dropsIt(scene, attacker, itemId);
      const vision = (ref) => foundry(F.tokenVision, { sceneId: syncSceneId, tokenId: ref.tokenId }).catch(() => null);
      await flows.begin({ kind: "throwing", args: { itemId, on }, scene, by: from, refs: { attacker, ...(target ? { target } : {}) },
        light: target ? lightInfo(light, b.s.vision, await vision(target), stateNow(scene).lighting) : null,
        extra: { unpay, turnId: turnIn(scene)?.turnId || null, thrown } });
    } catch (e) {
      unpay?.();
      throw e;
    }
    if (unpay) await tellPaid(one, scene);
  },
  async strike(flow, target, args, light) {
    const { attacker } = flow.refs, vision = (ref) => (ref.userId ? sessions.get(ref.userId)?.vision : foundry(F.tokenVision, { sceneId: syncSceneId, tokenId: ref.tokenId }).catch(() => null));
    await flows.begin({ kind: "struck", args, scene: flow.scene, by: flow.by, refs: { attacker, target }, face: await facing(flow.scene, attacker, target),
      light: lightInfo(light, await vision(attacker), await vision(target), stateNow(flow.scene).lighting), extra: { turnId: flow.extra.turnId } });
  },
  async land(scene, q) {
    return (await askClient(stateNow(scene), { type: "place-get", land: q }, 3000))?.land || null;
  },
  whose(ref, by) {
    const s = ref.userId ? sessions.get(ref.userId) : null;
    if (ref.userId && !s) throw new Error("They have left.");
    return { s: s || { character: { name: ref.name } }, ref: ref.userId ? actorRef(s) : { sceneId: ref.sceneId, tokenId: ref.tokenId, enemy: true }, key: ref.userId || "", by };
  },
  turnOf: (scene, ref) => (ref.userId ? turnOfRef(scene, ref) : null),
  // As tradeSide, but nobody is asked: it was thrown to them.
  side(scene, ref) {
    const user = [...possessed].find(([, p]) => (ref.userId ? p.ownerId === ref.userId : p.enemy && p.tokenId === ref.tokenId))?.[0] || (ref.userId && isHere(ref.userId) ? ref.userId : "");
    const at = ref.userId ? actorRef(sessions.get(ref.userId)) : { sceneId: ref.sceneId, tokenId: ref.tokenId };
    return { user, key: ref.userId || "", ref: at, name: ref.name, tag: ref.userId || ref.tokenId, tokenId: ref.userId ? "" : ref.tokenId, scene };
  },
  traded: tradeDone,
});

// Thrown things the GM is asked about: one open question per key.
const throwAsks = new Map(); // item name -> number of questions about it so far; "open" while one is in flight
const throwOpen = new Set(); // item names with a question in flight
async function askThrow(from, { name, key }) {
  if (throwOpen.has(key)) return; // one open question per key: a second try does nothing
  const count = (throwAsks.get(key) || 0) + 1;
  const who = userNames.get(from) || "";
  let p;
  try {
    p = permits.need(`throw ${key} ${count}`, {
      name: who,
      title: `Throw ${name}?`,
      text: `${who} wants to throw ${name}. The answer counts for every item of that name.`,
    });
  } catch (e) {
    console.warn(e.message);
    return;
  }
  if (p === null) return; // the GM is already asked about this throw
  throwAsks.set(key, count);
  throwOpen.add(key);
  try {
    const ok = await p;
    await throws.say(key, ok ? "" : "none");
    await tellNoThrow();
    for (const to of dms.keys()) send({ to, type: "item-weight", item: null, name: key, set: ok ? "" : "none" });
    send({ to: from, type: "trigger-say", text: ok ? `The GM allows it: ${name} can be thrown.` : `The GM says no: ${name} can't be thrown.` });
  } catch (e) {
    console.warn(e.message);
  } finally {
    throwOpen.delete(key);
  }
}
async function tellNoThrow(to = "all") {
  if (gameSystem.can.includes("throwing")) {
    send({ to, type: "no-throw", names: await throws.never() });
  }
}

// Every scene's items, read from Foundry once.
const lootLists = new Map(); // scene name -> Promise of its list
const doubts = new Map(); // scene name -> [{ k, then }]: items of which Foundry didn't answer whether they went (laying.doubt)
async function lootOf(name) {
  if (!lootLists.has(name)) {
    const list = readLoot(name);
    list.catch(() => lootLists.delete(name)); // not read: the next one asks again
    lootLists.set(name, list);
  }
  const list = await lootLists.get(name);
  while (doubts.has(name)) await (settlingDoubts ||= settleDoubts(name, list).finally(() => (settlingDoubts = null)));
  return list;
}

// Looks up the items in doubt, once whatever Foundry is still doing with items is over (placing.js), and what was cut
// off in the middle is put back (trade.js). Only these: what else lies here may be on its way to somebody, which Foundry doesn't know yet.
let settlingDoubts = null;
async function settleDoubts(name, list) {
  const asked = doubts.get(name);
  await foundry(Placing.run, { what: "over" });
  await foundry(Trade.run, { what: "repair" });
  const there = await readLoot(name);
  for (const { k, then } of asked) {
    const l = there.find((o) => o.k === k), i = list.findIndex((o) => o.k === k);
    if (l && i < 0) list.push(l);
    if (!l && i >= 0) list.splice(i, 1);
    then?.(!!l);
  }
  const more = (doubts.get(name) || []).filter((d) => !asked.includes(d));
  if (more.length) doubts.set(name, more);
  else doubts.delete(name);
}

async function lootChanged(name) {
  if (!name) return;
  const list = await lootOf(name);
  if (isLive(name)) {
    send(lootMessage("all", name, list));
  } else {
    for (const [gm, d] of dms) if (d.view === name) send(lootMessage(gm, name, list));
  }
  // (the list as it is then: it may have been read again meanwhile)
  await inLootLine(async () => foundry(F.saveLoot, { fileName: name, loot: (await lootOf(name)).map(({ lt, as, ...l }) => l) })).catch((e) => {
    console.warn("Could not save the scene's items: " + e.message);
    tellGms(`The items lying in '${name}' could not be saved in Foundry (${pageError(e)}): they are gone when the rules bot starts anew.`);
  });
}

async function readLoot(fileName) {
  const list = [];
  const raw = await foundry(F.loadLoot, { fileName });
  for (const l of (Array.isArray(raw) ? raw : [])) {
    const ref = cleanRef(l && l.ref), money = l && typeof l.money === "string" ? l.money : ""; // money: where it goes on a character
    if (!(ref || money || isRecord(l?.doc)) || !Number.isFinite(l.x) || !Number.isFinite(l.z)) continue;
    list.push({ id: String(nextLootId++), ...(money ? { money } : ref ? { ref } : {}), name: cleanText(l.name, 200) || "Item", count: Math.max(1, Math.round(Number(l.count) || 1)),
      x: l.x, z: l.z, y: Number.isFinite(l.y) ? l.y : 0, look: laidLook(l.look), ...(l.own === 1 ? { own: 1 } : {}), ...(Placing.cleanAct(l.act) ? { act: Placing.cleanAct(l.act) } : {}), ...lies(l), ...(typeof l.join === "string" ? { join: l.join } : {}),
      ...(isRecord(l.doc) ? { doc: l.doc, by: String(l.by || ""), who: cleanText(l.who, 200) } : {}), ...(typeof l.k === "string" ? { k: l.k } : {}), ...(l.lit === 0 || l.lit === 1 ? { lit: l.lit } : {}) });
  }
  await placed.shine(list).catch((e) => console.warn("Could not read what light the items give: " + e.message));
  return list;
}

// Gives a character (its key) an item (content browser ref) and tells them.
// A creature gets it too (its own copy of the actor); userId is then whoever plays it.
async function giveTo(userId, s, ref, count, label, money = null) {
  const say = (text) => { const m = { type: "trigger-say", text }; if (s.enemy) send({ to: userId, ...m }); else sendTo(userId, m); };
  const sheets = async () => {
    if (!s.enemy) return sendSheets(userId);
    const sheet = await foundry(F.sheetData, actorRef(s)).catch(() => null);
    if (sheet) send({ to: userId, type: "sheet", sheet });
  };
  // (cut: nobody knows whether it still went through)
  const notGiven = (e) => { throw Object.assign(e, { notGiven: !e.cut }); };
  if (money) { // { path, name }
    await foundry(Fill.run, { what: "pay", arg: { ...actorRef(s), path: money.path, n: count } }).catch(notGiven);
    say(`${s.character.name} got ${count} ${money.name}.`);
    return sheets();
  }
  const r = await foundry(F.giveItem, { ...actorRef(s), ref, count, label: escapeHtml(label) }).catch(notGiven);
  say(`${s.character.name} got ${count > 1 ? count + " x " : ""}${r.name}.`);
  await sheets();
  return r;
}

// Where a joining player starts in the shown scene: the exact spot they last
// stood on (kept by the client, which checks walls every step), else the last
// checkpoint they reached, else the scene's spawn point, else their token.
// fallbacks: the later choices, for the client to use if the spot turns out
// to be inside a wall or off the floor once the scene has loaded.
function startSpot(j, sc) {
  const name = sc.name;
  const mine = (p) => name && p && typeof p === "object" && p.scene === name && Number.isFinite(p.x) && Number.isFinite(p.z)
    ? { x: p.x, z: p.z, y: Number.isFinite(p.y) ? p.y : 0 } : null;
  const spot = mine(j.spot);
  const cp = mine(j.checkpoint);
  const spawn = sc.spawn ? { x: sc.spawn[0], z: sc.spawn[1], y: sc.spawn[2] || 0 } : null;
  // On the road: beside the party, unless they are with it (or never set off).
  const along = travel.beside(sc, [...sessions.values()].filter((s) => s.scene === name).length);
  const near = along && !(spot && Math.abs(spot.z - along.z) < 30) ? along : null;
  const order = [near, spot, cp, spawn].filter(Boolean);
  const checkpointName = cp && j.checkpoint ? String(j.checkpoint.name || "") : "";
  if (order.length === 0) return { pos: { ...j.position, y: j.position.y || 0 }, fallbacks: [], moved: false, checkpointName };
  return { pos: order[0], fallbacks: order.slice(1), moved: order[0] !== spot, checkpointName };
}

// The checkpoint (fast-travel point) within a square of p, if any.
function checkpointAt(sc, x, z, y) {
  for (const c of sc.logic.checkpoints.values()) {
    if (Math.hypot(c.x - x, c.z - z) <= 1 && Math.abs((c.y || 0) - (y || 0)) < 1.5) return c;
  }
  return null;
}

// Remembers the last checkpoint a player reached (walked onto or was teleported to).
function reachCheckpoint(s, c) {
  if (!c || s.checkpointName === c.name) return;
  s.checkpointName = c.name;
  foundry(F.setCheckpoint, { actorId: s.actorId, cp: { x: c.x, z: c.z, y: c.y || 0, scene: s.scene, name: c.name } })
    .catch((e) => console.warn("Could not store the checkpoint: " + e.message));
}

// Plays a scene's own mix in place of what plays now.
async function startMix(from, list, name, shown = false) {
  if (hushed) hush(false);
  const failed = await music.run("mix", { list, shown, where: whereOf(name) }).catch((e) => [e.message]);
  if (failed.length) send({ to: from, type: "error", message: "Part of the scene's music and ambience didn't start. " + failed.join(" ") });
}

// Combat music while a fight is on where players are (music.js). same: only its list has changed.
let battle = null; // the scene whose fight it plays for
function combatMusic(same = false) {
  const on = [...fights.keys()].filter((name) => turnIn(name));
  const want = on.includes(battle) ? battle : on[0] || null;
  if ((want === battle && !(same && want)) || (want && !battle && hushed)) return;
  same = want === battle;
  battle = want;
  music.run("fight", { on: !!want, where: want ? whereOf(want) : null, own: (want && stateNow(want).scene?.combat) || null, same })
    .catch((e) => console.warn("Combat music: " + e.message));
}

// A MUSIC, AMBIENCE or MIX line of a trigger or macro in that scene.
async function scriptMusic(a, sceneName) {
  if (hushed && a.what !== "silence" && a.what !== "stop") return; // Stop all
  const where = isLive(sceneName) ? whereOf(sceneName) : undefined;
  if (a.what === "silence") return music.run("mix", { list: [], fade: a.fade, script: true, where });
  if (a.what !== "scene") return music.run("script", { ...a, where });
  const { scene } = sceneName ? await stateOf(sceneName) : {};
  if (!scene || !scene.mix) throw new Error("This scene has no music or ambience of its own (Music window).");
  const failed = await music.run("mix", { list: scene.mix, fade: a.fade, script: true, where });
  if (failed.length) throw new Error("Part of the scene's music and ambience didn't start. " + failed.join(" "));
}

function requireDm(from) {
  if (!dms.has(from)) throw new Error("Only a DM (Gamemaster user) can do that.");
}

// Joins run one at a time, so two quick joins can't create the same character twice.
let joinLock = Promise.resolve();
function lockedJoin(userId, actorId) {
  const run = joinLock.then(() =>
    foundry(F.joinCharacter, { userId, actorId, sceneName: config.syncSceneName })
  );
  joinLock = run.catch(() => {});
  return run;
}

// Who sent a message: the user Foundry's server names, whatever the message itself says. If this
// Foundry doesn't name them, the message has to be believed, or nobody could play.
let senderTold = false; // this Foundry names them, so from now on it always has to
const warned = new Set();
function warnOnce(key, text) {
  if (warned.has(key)) return;
  warned.add(key);
  console.warn(text);
}
function senderOf(data, sender) {
  const says = String(data.from || "");
  if (sender) {
    senderTold = true;
    if (says && says !== sender) warnOnce("posed " + sender + " " + says, `Foundry user ${sender} sent a message in the name of ${says}. It counts as their own.`);
    return sender;
  }
  if (senderTold) {
    warnOnce("nameless", "Left out a message that came without its sender.");
    return "";
  }
  warnOnce("untold", "This Foundry doesn't say who sent a message, so the rules bot believes what the message says. Everything works, but somebody who changes their client could pose as another user.");
  return says;
}

// Logs that players' games send, for those who want that (client/log_sender.gd).
const playerLogs = new PlayerLogs(process.env.FOUNDRY3D_LOGS || path.join(__dirname, "player-logs"), { send, people: () => foundry(Chat.people), need: (key, q) => permits.need(key, q) });

// Each player's messages are handled in the order they arrive.
const queues = new Map(); // user id -> Promise
const joining = new Set(); // users whose join is queued or running (clients ask again while they wait)
function onMessage(data, sender) {
  if (!data || typeof data !== "object" || data.to !== "bot") return;
  const from = senderOf(data, sender);
  if (!from) return;
  data.from = from;
  nowCalled(data);
  if (data.type === "overheard") { // a client got what was only for somebody else (client/foundry_link.gd)
    warnOnce("overheard", "This Foundry server hands every message to everyone. The game shows nobody what isn't for them, but somebody who changes their client could read hidden names and rolls.");
    return;
  }
  if (playerLogs.message(from, data)) return; // (also from somebody who has just left: it changes nothing in the game)
  if (data.type === "route" || data.type === "place") {
    const ask = routeAsks.get(String(data.req || "")); // not in the queue: a script waits for it
    if (ask && ask.who === from) ask.done(data);
    return;
  }
  // They haven't heard from us for a while: a GM in a scene without a name isn't told anything, for one. At once, whatever we do.
  if (data.type === "here") send({ to: from, type: "here" });
  if (data.type === "music-level") { // a step of a volume slider: at once, whatever else is being done
    if (dms.has(from)) music.level(data);
    return;
  }
  if (left.has(from)) {
    const was = left.get(from);
    left.delete(from);
    if (data.type !== "join") { // the same
      if (was.dm) dms.set(from, was.dm);
      if (was.playing && ![...possessed.values()].some((p) => p.tokenId === was.playing.tokenId)) possessed.set(from, was.playing);
    }
  }
  const own = sessions.get(from);
  if (own && own.away && data.type !== "join") {
    own.away = false; // they are here after all (a late notice of an older connection)
    if (turnIn(own.scene)) broadcastTurn(own.scene);
  }
  if (data.type === "join") {
    if (joining.has(from)) return; // already on its way
    joining.add(from);
    leftEarly.delete(from);
  }
  const line = data.type === "music-do" || data.type === "sound-files" ? from + " " + data.type : from; // these hold up nothing else
  const prev = queues.get(line) || Promise.resolve();
  const next = prev.then(() => handle(from, data)).catch(() => {}).finally(() => {
    if (data.type === "join") joining.delete(from);
  });
  queues.set(line, next);
}

// A player's character comes into the game: token placed and shown, start spot,
// looks, scene and turn order. replyType: "joined" (first join) or
// "character-changed" (they made or picked another character in the game).
async function joinPlayer(from, replyType, actorId, group = "") { // group: the scene the character before was in
  const j = await lockedJoin(from, actorId);
  // Where they are: where they stood when they left, else where the GM had sent this character.
  let place = sessions.get(from)?.scene || group || apart[j.actorId] || shownName(), sc = null;
  if (place !== shownName()) sc = await openScene(place).catch((e) => void console.warn(`${place} can't be opened any more: ${e.message}`));
  if (!sc) {
    place = shownName();
    sc = await stateOf(place).catch(() => newState(place));
  }
  // They join with another character than before (changed in Foundry): the old one stays, as one more of theirs.
  if (sessions.has(from) && sessions.get(from).actorId !== j.actorId) rekey(from, sessions.get(from).actorId);
  // It was in the game already as somebody's further character.
  if (sessions.has(j.actorId)) rekey(j.actorId, from);
  let played = giveBack(from);
  // Back after a disconnect: their character goes on from where it stands now.
  const prior = sessions.get(from);
  const at = prior && prior.tokenId === j.tokenId ? prior.at || prior.position : null;
  if (at) j.spot = { ...at, scene: prior.scene, rot: prior.rot };
  else if (prior) await foundry(F.hideToken, { sceneId: prior.sceneId, tokenId: prior.tokenId }).catch(() => {});
  const start = startSpot(j, sc);
  j.rot = !start.moved && j.spot ? Number(j.spot.rot) || 0 : 0;
  if (start.moved || at) {
    await foundry(F.moveToken, { scene: sc.name, sceneId: j.sceneId, tokenId: j.tokenId, x: start.pos.x, z: start.pos.z, y: start.pos.y })
      .catch((e) => console.warn("Could not move the token to its start: " + e.message));
  }
  j.position = start.pos;
  j.at = start.pos;
  j.checkpointName = start.checkpointName;
  if (!j.vision) j.vision = { mode: "basic", range: 0, senses: 0, pierce: 0 };
  j.look = cleanLook(await foundry(F.getLook, { actorId: j.actorId }).catch(() => null));
  j.art = await artOf(j.actorId);
  j.scene = place; // the scene this player is on
  j.players = new Set([from]);
  j.away = leftEarly.delete(from);
  sessions.set(from, j);
  noteApart();
  if (place !== shownName() && !sc.started) runStarts(sc); // the bot was started anew with the group elsewhere
  if (giveBack(from)) played = true;
  zoneUpdate(stateNow(j.scene), playerKey(from), j.position ? j.position.x : 0, j.position ? j.position.z : 0, j.position?.y, null);
  console.log("Player joined as " + j.character.name);
  fallenSent.delete(from);
  send({ to: from, type: replyType, character: j.character, position: j.position, fallbacks: start.fallbacks,
    vision: j.vision || null, light: j.light || null, rot: j.rot });
  // Everyone sees how the newcomer looks; the newcomer gets everyone else's looks.
  send({ to: "all", type: "look", ...lookOf(from, j) });
  send({ to: from, type: "looks", list: [...sessions].filter(([id]) => id !== from).map(([userId, s]) => lookOf(userId, s)) });
  if (currentScene) {
    await flushScene(j.scene).catch(() => {}); // the file they fetch has the GM's latest changes
    send(loadSceneMessage(from, j.scene));
    await sendSceneState(from, stateNow(j.scene));
  }
  if (turnIn(j.scene)) await joinFight(j);
  else send(turnStateMessage(from, j.scene));
  if (played) send({ to: from, type: "away-notice", text: "The GM played your character while you were away. You control it again." });
  flows.forget(from); // a question that waited for them comes (again)
  flows.refresh();
}

// Joining mid-fight: they are in it, unless the GM took them out.
async function joinFight(j) {
  if (!turnIn(j.scene)) return;
  await withTurnLock(async () => {
    const turn = turnIn(j.scene);
    if (turn && !turn.out.has(j.tokenId)) await addFighters(turn, [j.tokenId]);
  }).catch((e) => console.warn("Could not add a player to the fight: " + e.message));
  broadcastTurn(j.scene);
}

// ---------- Several characters for one player ----------
// Whose they are is Foundry's own ownership, so sharing a character there works the same as
// "Give to player" here. Creatures of theirs follow them unless told otherwise (behave.js); player
// characters nobody is in stand still, unless told to follow (session.follow, "Followers" below).

let parties = new Map(); // user id -> [{ actorId, tokenId, enemy, name, type, dead }], all they own
const partySent = new Map(); // user id -> what their client was last told, as text
let sceneMovingUntil = 0; // the players are on their way to another scene: their creatures aren't there yet

// The character a player is in ("" = none): what they are given belongs to that one.
function characterNow(userId) {
  const p = possessed.get(userId);
  return (p && !p.enemy ? p.actorId : sessions.get(userId)?.actorId) || "";
}

// Creatures whose character died or was deleted are nobody's again (followers.js).
let sweeping = null;
function sweepFollowers() {
  return (sweeping ??= (async () => {
    const now = Object.fromEntries([...sessions].filter(([, s]) => !s.extra).map(([u]) => [u, characterNow(u)]));
    const { free, back } = await foundry(Followers.sweep, { sceneId: syncSceneId, now, rules: characterRules() });
    for (const [list, on] of [[free, false], [back, true]]) {
      for (const f of list) {
        await foundry(F.charOwners, { sceneId: syncSceneId, actorId: "", tokenId: f.tokenId, userId: f.userId, on, ...(on ? { character: f.actorId } : { lost: f.actorId }) });
        const text = on ? `${f.name} belongs to ${f.whose} again.` : `${f.name} is nobody's any more: ${f.whose ? f.whose + " is dead" : "its character is dead or deleted"}.`;
        console.log(text);
        for (const gm of dms.keys()) send({ to: gm, type: "away-notice", text });
      }
    }
  })().catch((e) => console.warn("Could not read whose the creatures are: " + e.message)).finally(() => { sweeping = null; }));
}

// Reads who owns what, tells the players, and ends what somebody may no longer play.
async function refreshParties() {
  if (!syncSceneId) return;
  await sweepFollowers();
  const raw = await foundry(F.parties, { sceneId: syncSceneId, sceneTags: [...new Set([shownName(), ...peopled()])], rules: characterRules() });
  if (Date.now() < sceneMovingUntil || renaming) return;
  // (a creature counts where its player is)
  parties = new Map(raw.map((u) => [u.userId, u.list.filter((c) => !c.enemy || c.scene === (sessions.get(u.userId)?.scene || shownName()))]));
  for (const [key, s] of sessions) {
    s.players = new Set(raw.filter((u) => u.list.some((c) => !c.enemy && c.actorId === s.actorId)).map((u) => u.userId));
    if (!s.extra) s.players.add(key);
  }
  for (const [u, p] of [...possessed]) {
    if (dms.has(u) || p.since > Date.now() - 1000) continue;
    const mine = (raw.find((o) => o.userId === u)?.list || []).some((c) => (p.enemy ? c.tokenId === p.tokenId : !c.enemy && c.actorId === p.actorId));
    if (!mine) endPossession(u, p.character.name + " is no longer yours.");
  }
  for (const userId of [...sessions.keys()]) if (isHere(userId)) tellParty(userId);
}

// The creature with this token, as behave.js knows it.
const creature = (tokenId) => { for (const sc of states.values()) if (sc.beings.has(tokenId)) return sc.beings.get(tokenId); };

// A player's characters, the one they joined with first.
function partyOf(userId) {
  const me = sessions.get(userId);
  const p = possessed.get(userId);
  const all = parties.get(userId) || [];
  // (a cart is nobody to be: it is in the world and on the sheet, not among the characters)
  const list = all.filter((c) => (c.enemy ? !states.has(c.scene) || !riders.isHauled(states.get(c.scene), c.tokenId) : c.actorId !== me.actorId));
  list.unshift({ actorId: me.actorId, tokenId: me.tokenId, enemy: false, name: me.character.name, type: "", dead: false,
    ...all.find((c) => !c.enemy && c.actorId === me.actorId) });
  return list.map((c) => {
    const [key] = c.enemy ? [""] : [...sessions].find(([, s]) => s.actorId === c.actorId) || [""];
    const by = playerIn(key, c.enemy ? c.tokenId : "");
    return {
      actorId: c.actorId, tokenId: c.enemy ? c.tokenId : "", userId: key, name: c.name, type: c.type, dead: c.dead,
      here: c.enemy || (!!key && sessions.get(key).scene === me.scene), // stands in the scene
      current: p ? (p.enemy ? c.enemy && p.tokenId === c.tokenId : !c.enemy && p.actorId === c.actorId) : key === userId,
      follow: c.enemy ? !!creature(c.tokenId) && behave.isFollowing(creature(c.tokenId)) : !!key && !!sessions.get(key).follow,
      by: by && by !== userId ? sessions.get(by)?.character.name || "" : "", // another player is in it
    };
  });
}

function tellParty(userId) {
  const list = partyOf(userId);
  const text = JSON.stringify(list);
  if (partySent.get(userId) === text) return;
  partySent.set(userId, text);
  send({ to: userId, type: "party", list });
}

// The same character under another key: a player joins with one that was a further one until now, or the other way round.
function rekey(from, to) {
  const s = sessions.get(from);
  sessions.delete(from);
  sessions.set(to, s);
  s.extra = to === s.actorId;
  s.away = false;
  for (const p of possessed.values()) if (p.ownerId === from) p.ownerId = to;
  if (pendingMoves.has(from) && !possessed.has(from)) {
    pendingMoves.set(to, pendingMoves.get(from));
    pendingMoves.delete(from);
  }
  for (const sc of states.values()) {
    riders.rekey(sc, playerKey(from), playerKey(to));
    if (!sc.zones.has(playerKey(from))) continue;
    sc.zones.set(playerKey(to), sc.zones.get(playerKey(from)));
    sc.zones.delete(playerKey(from));
  }
  const fix = (ref) => {
    if (ref?.userId !== from || ref.actorId !== s.actorId) return;
    ref.userId = to;
    ref.key = "p:" + to;
  };
  for (const f of flows.list()) for (const ref of [f.refs.attacker, f.refs.target, ...(f.refs.targets || [])]) fix(ref);
  for (const a of attackLog.values()) {
    for (const c of a.changes) fix(c.target);
    if (a.userId === from) a.userId = to;
  }
  for (const turn of fights.values()) {
    for (const one of [turn, ...turn.waiting]) if (one.player?.userId === from) one.player.userId = one.current.userId = to;
    if (turn.spots.has(from)) {
      turn.spots.set(to, turn.spots.get(from));
      turn.spots.delete(from);
    }
  }
  if (moveGrace?.userId === from) moveGrace.userId = to;
  send({ to: "all", type: "look", ...lookOf(to, s) });
}

// One more character of a player comes into the scene: where it last stood in it, else beside them (near).
async function bringIn(userId, actorId, near = null) {
  const me = sessions.get(userId);
  const j = await lockedJoin(userId, actorId);
  const sc = stateNow(me?.scene || shownName());
  const start = startSpot(j, sc);
  const at = (start.moved || !j.spot) && me ? near || me.at || me.position : start.pos;
  j.rot = !start.moved && j.spot ? Number(j.spot.rot) || 0 : 0;
  await foundry(F.moveToken, { scene: sc.name, sceneId: j.sceneId, tokenId: j.tokenId, x: at.x, z: at.z, y: at.y || 0 });
  j.position = at;
  j.at = at;
  j.checkpointName = start.checkpointName;
  if (!j.vision) j.vision = { mode: "basic", range: 0, senses: 0, pierce: 0 };
  j.look = cleanLook(await foundry(F.getLook, { actorId: j.actorId }).catch(() => null));
  j.art = await artOf(j.actorId);
  j.scene = sc.name;
  j.extra = true;
  j.away = false; // (isAway says it for these)
  j.players = new Set([userId]);
  sessions.set(actorId, j);
  noteApart();
  zoneUpdate(sc, playerKey(actorId), at.x, at.z, at.y, null);
  send({ to: "all", type: "look", ...lookOf(actorId, j) });
  await joinFight(j);
  await broadcastPositions();
}

// A character leaves the scene; Foundry keeps all its data. A dead one leaves its body (body: false = the GM removes it).
async function leaveScene(key, reason, body = true) {
  await flushMoves();
  const s = sessions.get(key);
  if (body) await leaveBodies([s]);
  for (const [u, p] of [...possessed]) if (p.ownerId === key) endPossession(u, reason);
  const theirs = turnIn(s.scene)?.player?.userId === key;
  sessions.delete(key);
  noteApart(s.actorId);
  for (const f of flows.list()) if ([f.refs.attacker, f.refs.target].some((r) => r?.userId === key)) flows.cancel(f.id);
  for (const f of flows.list()) for (const r of f.refs.targets || []) if (r.userId === key) r.gone = true; // (what follows leaves them out)
  pendingMoves.delete(key);
  teleportedAt.delete(key);
  stateNow(s.scene).zones.delete(playerKey(key));
  const pulls = riders.hauls(stateNow(s.scene), playerKey(key));
  if (pulls) riders.unhook(stateNow(s.scene), pulls.id);
  await foundry(F.hideToken, { sceneId: s.sceneId, tokenId: s.tokenId });
  await broadcastPositions();
  if (fights.has(s.scene)) await changeFighters(s.scene, [], [s.tokenId]);
  else if (theirs) await nextTurn(s.scene, key);
}

// What somebody plays when it is a player character of the game, shaped for `possessed`.
const playedCharacter = (key, s) => ({
  actorId: s.actorId, sceneId: s.sceneId, scene: s.scene, tokenId: s.tokenId, character: s.character,
  enemy: false, ownerId: key, at: s.at || s.position, vision: s.vision, light: s.light || null,
  look: s.look || null, rot: s.rot, model: "", kind: "",
});

// ... and when it is a creature.
async function playedCreature(e, scene) {
  const info = await foundry(F.possessInfo, { sceneId: syncSceneId, tokenId: e.id });
  return {
    actorId: info.actorId, sceneId: syncSceneId, scene, tokenId: e.id, character: info.character,
    enemy: true, ownerId: null, at: { x: e.x, z: e.z, y: e.y }, rot: Number(e.rot) || 0,
    vision: (await foundry(F.tokenVision, { sceneId: syncSceneId, tokenId: e.id }).catch(() => null)) || { mode: "basic", range: 0, senses: 0, pierce: 0 },
    light: info.light, look: null, model: e.model || "", kind: e.type || "",
  };
}

// A player goes into another of their characters: { tokenId } for a creature, else { actorId }.
async function playCharacter(from, want, near = null) {
  await flushMoves(); // the one they leave keeps its last steps
  await refreshParties();
  const me = sessions.get(from);
  if (!me) throw new Error("Join first.");
  const entry = partyOf(from).find((c) => (want.tokenId ? c.tokenId === want.tokenId : !c.tokenId && c.actorId === want.actorId));
  if (!entry) throw new Error("That character isn't yours.");
  const by = playerIn(entry.userId, entry.tokenId);
  if (by && by !== from) {
    // Whoever joined with a character gets it back; otherwise one player at a time.
    if (entry.userId !== from) throw new Error(`${sessions.get(by)?.character.name || "Another player"}'s player is in ${entry.name} right now.`);
    endPossession(by, entry.name + "'s player is here and controls the character again.");
  }
  if (entry.actorId === me.actorId && !entry.tokenId) {
    if (led.get(from)?.follow) led.delete(from);
    possessed.delete(from);
  } else {
    let p;
    if (entry.tokenId) {
      await stayHere(entry.tokenId);
      const e = (await shownEnemies(me.scene)).find((en) => en.id === entry.tokenId);
      if (!e) throw new Error(entry.name + " isn't in this scene.");
      p = await playedCreature(e, me.scene);
    } else {
      if (entry.userId && sessions.get(entry.userId).scene !== me.scene) throw new Error(entry.name + " is in another scene.");
      if (!entry.userId) await bringIn(from, entry.actorId, near);
      const key = entry.userId || entry.actorId;
      p = playedCharacter(key, sessions.get(key));
    }
    p.since = Date.now();
    if (p.ownerId && led.get(p.ownerId)?.follow) led.delete(p.ownerId); // it was following: now it is led
    possessed.set(from, p);
  }
  teleportedAt.delete(from);
  foundry(F.setPlaying, { userId: from, id: entry.tokenId ? "t:" + entry.tokenId : entry.userId === from ? "" : entry.actorId })
    .catch((e) => console.warn("Could not store who is played: " + e.message));
  tellPlaying(from, "");
  tellParty(from);
  flows.refresh();
  await broadcastPositions(); // the body they left is seen at once
  return entry;
}

// ---------- Bodies ----------
// The dead stay where they fell, looted or not, until the GM removes them (bodies.js). They don't
// change, so clients get them apart from "positions", and only what is new: message "bodies".

const bodiesSeen = new Map(); // scene name -> Map: token id -> its entry as text
const looking = new Map(); // user id -> { who, text }: the body they have open, and what they were last told
let bodyLock = Promise.resolve(); // one at a time: an item can't go to two people

async function leaveBodies(list) {
  return foundry(Bodies.leaveBodies, { sceneId: syncSceneId, list: list.map((s) => {
    const at = s.at || s.position || { x: 0, z: 0, y: 0 };
    return { actorId: s.actorId, tokenId: s.tokenId, scene: s.scene, x: at.x, z: at.z, y: at.y || 0, rot: Number(s.rot) || 0, look: s.look || null };
  }) });
}

const bodyMessage = (to, scene, list, gone, more) => ({ to, type: "bodies", scene, list, gone, ...more });
// What changed since the last time goes to everyone in audience. Returns the living.
function shareBodies(scene, enemies, audience) {
  if (!bodiesSeen.has(scene)) bodiesSeen.set(scene, new Map());
  const { fresh, gone } = Bodies.changes(bodiesSeen.get(scene), enemies.filter((e) => e.dead));
  if (fresh.length || gone.length) {
    Bodies.parts(fresh, MAX_MESSAGE).forEach((list, i) => audience.forEach((to) => send(bodyMessage(to, scene, list, i ? [] : gone))));
  }
  return enemies.filter((e) => !e.dead);
}
// All of a scene's bodies, for somebody who comes to it ("all" when it is shown).
async function sendBodies(to, scene) {
  if (!scene) return;
  shareBodies(scene, await shownEnemies(scene), audienceOf(scene));
  const all = Bodies.parts([...bodiesSeen.get(scene).values()].map((t) => JSON.parse(t)), MAX_MESSAGE);
  all.forEach((list, i) => send(bodyMessage(to, scene, list, [], { all: true, first: i === 0 })));
}
// Who is told what goes on in a scene: everyone, or the GMs who look at it.
const audienceOf = (scene) => (isLive(scene) ? ["all"] : [...dms].filter(([, d]) => d.view === scene).map(([gm]) => gm));

// A character that lives again (healed, or its death undone) gets up where its body lies.
async function raiseBodies() {
  for (const b of await foundry(Bodies.risen, { sceneId: syncSceneId })) {
    const [key, s] = [...sessions].find(([, one]) => one.actorId === b.actorId) || [];
    const owner = [...parties].find(([u, list]) => isHere(u) && list.some((c) => !c.enemy && c.actorId === b.actorId))?.[0];
    if (!s && !(owner && b.scene === sessions.get(owner).scene)) continue; // nobody to play it: it stands there like any creature
    await foundry(F.enemyDelete, { sceneId: syncSceneId, ids: [b.tokenId] });
    const at = { x: b.x, z: b.z, y: b.y };
    if (!s) await bringIn(owner, b.actorId, at);
    else if (s.scene === b.scene) {
      jumped(key, at);
      await foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, ...at });
      send({ to: "all", type: "teleport", scene: s.scene, userId: key, ...at });
    }
  }
}

// A body as a client names it, { userId } or { id }, for bodies.js.
function bodyRef(who) {
  const s = who?.userId ? sessions.get(String(who.userId)) : null;
  if (who?.userId && !s) throw new Error("That body is gone.");
  return s ? { actorId: s.actorId, at: { ...(s.at || s.position), scene: s.scene } } : { tokenId: String(who?.id || "") };
}

// Looks at a body (take = null) or takes from it, and tells everyone who has it open.
function openBody(from, who, take) {
  const run = bodyLock.then(async () => {
    const s = actingSession(from);
    if (!s) throw new Error("Join first.");
    const ref = bodyRef(who);
    if (ref.at && ref.at.scene !== s.scene) throw new Error("That body is gone.");
    const near = { scene: s.scene, ...(s.at || s.position) };
    const r = await foundry(Bodies.body, { sceneId: syncSceneId, who: ref, taker: actorRef(s), near, take });
    if (take && r.taken) {
      const turn = turnIn(s.scene);
      if (!s.enemy && turn?.player && turn.player.userId === (s.ownerId || from)) turn.player.bodyTaken.push({ who: ref, taken: r.taken });
    }
    return r;
  });
  bodyLock = run.catch(() => {});
  return run;
}
function tellBody(to, who, r, note) {
  const msg = { to, type: "body", who, name: r.name, items: r.items, money: r.money };
  // One message has to stay small: then without the texts.
  if (Buffer.byteLength(JSON.stringify(msg)) > BIG_MESSAGE) msg.items = r.items.map((i) => ({ ...i, text: "" }));
  const text = JSON.stringify(msg);
  const open = looking.get(to);
  if (!note && open?.text === text) return;
  looking.set(to, { who, text });
  send({ ...msg, note });
}
// Whoever has one of these bodies open sees what is on it now. changed: ids of actors and tokens.
async function refreshBodies(changed) {
  for (const [to, { who }] of [...looking]) {
    try {
      const ref = bodyRef(who);
      if (!changed.has(ref.tokenId || ref.actorId)) continue;
      const r = await openBody(to, who, null);
      if (looking.has(to)) tellBody(to, who, r, "");
    } catch (e) {
      looking.delete(to);
      send({ to, type: "body-closed", text: pageError(e) });
    }
  }
  for (const [to, id] of [...carriers]) {
    const s = actingSession(to);
    if (changed.has(id) || changed.has(s?.enemy ? s.tokenId : s?.actorId)) await tellCargo(to, id);
  }
  for (const [to, id] of [...shoppers]) {
    const s = actingSession(to);
    if (changed.has(id) || changed.has(s?.enemy ? s.tokenId : s?.actorId)) await tellShop(to, id);
  }
}

// ---------- Fights, treasure and shops (fill.js) ----------

const fill = (what, arg = {}, ms = 120000) => foundryLong(Fill.run, { what, arg }, ms); // (a big compendium takes a while the first time)
const KINDS_SOURCE = "kinds"; // the game's own creatures

// What one GM's window asks for, of the scene they view.
async function fillInfo(to, scene) {
  const here = [...sessions.values()].filter((s) => s.scene === scene);
  const actorIds = [...new Set(here.map((s) => s.actorId))];
  const r = await fill("info", { actorIds });
  if (Object.keys(ENEMY_TYPES).length) r.sources.unshift({ id: KINDS_SOURCE, of: "Actor", kind: "built-in", name: "The game's own creatures" });
  const parts = Bodies.parts(r.sources, MAX_MESSAGE);
  if (!parts.length) parts.push([]);
  parts.forEach((sources, i) => send({ to, type: "fill-info", scene, ...(i ? {} : { party: r.party, strength: r.strength, money: r.money, levels: r.levels }), sources, first: i === 0, last: i === parts.length - 1 }));
}

async function fillSuggest(msg) {
  const what = ["fight", "treasure", "shop"].includes(msg.what) ? msg.what : "fight", of = what === "fight" ? "Actor" : "Item";
  const ids = [...new Set((Array.isArray(msg.sources) ? msg.sources : []).map(String))];
  const budget = Math.max(0, Number(msg.budget) || 0), count = Math.max(0, Math.round(Number(msg.count) || 0));
  if (ids.includes(KINDS_SOURCE)) await contentLocked(() => foundry(F.kindActors, { types: ENEMY_TYPES, rules: characterRules() }));
  const kinds = ids.includes(KINDS_SOURCE) ? (await foundry(Looks.read, { kinds: Object.keys(ENEMY_TYPES) })).filter(Boolean).map((k) => k.actorId) : [];
  const { pool, rolls } = await fill("draw", { ids: ids.filter((i) => i !== KINDS_SOURCE), of, rolls: what === "shop" ? count : what === "fight" ? 12 : count || 3 });
  for (const id of kinds) if (!pool.some((e) => e.ref.id === id)) pool.push(await fill("one", { ref: { src: "world", id }, of }));
  const all = [...pool, ...rolls.flat()];
  if (!all.length) return { what, list: [], note: ids.length ? `There is nothing to draw from in what is ticked${of === "Actor" ? ": no creatures with hit points." : "."}` : "Tick where it should come from first." };
  let list, note = "";
  if (what === "fight") {
    list = Fill.fight({ pool, rolls, budget, count, size: Math.max(1, Math.round(Number(msg.size) || 1)) });
    const weakest = Math.min(...all.map((e) => e.strength).filter((n) => n > 0));
    if (list.length && weakest > budget * 1.05) note = "Even the weakest of them is stronger than what you asked for.";
  } else if (what === "treasure") {
    list = Fill.treasure({ pool, rolls, budget, count, money: msg.money });
    if (pool.length && pool.every((e) => e.price === null)) note = "None of these items has a price, so their worth is not counted.";
  } else {
    list = Fill.wares({ pool, rolls, count: count || 8 });
    if (list.length < count) note = `Only ${list.length} different things are to be had there.`;
  }
  return { what, list, note };
}

// What the GM left of the suggestions goes into the scene: creatures (some carry things), what lies about, shopkeepers.
async function fillPlace(from, msg) {
  const scene = sceneOf(msg);
  if (!scene) throw new Error("Save the scene first: its creatures and items are kept with it.");
  const records = (v) => (Array.isArray(v) ? v.filter(isRecord) : []);
  const spot = (e) => [e.x, e.z].every((n) => Number.isFinite(Number(n)));
  const creatures = records(msg.creatures).filter(spot), shops = records(msg.shops).filter(spot), laid = records(msg.loot).filter(spot);
  if (!creatures.length && !shops.length && !laid.length) throw new Error("There is nothing to place.");
  const things = (list) => records(list).map((l) => ({ ...(l.id ? { id: String(l.id) } : {}), ref: cleanRef(l.ref), name: cleanText(l.name, 200) || "Item", n: Math.max(1, Math.round(Number(l.n) || 1)),
    ...(l.price === undefined ? {} : { price: l.price === null ? null : Math.max(0, Number(l.price) || 0) }) }));
  const moneyPath = msg.money && typeof msg.money.path === "string" && /^system(\.\w+)+$/.test(msg.money.path) ? msg.money.path : "";
  const moneyName = cleanText(msg.money?.label, 60) || "Coins";
  const ids = [], lootIds = [], troubles = [];
  const loot = await lootOf(scene);
  const lay = (at, what, count, look) => {
    const l = { id: String(nextLootId++), ...what, count, x: Math.round(Number(at.x) * 100) / 100, z: Math.round(Number(at.z) * 100) / 100,
      y: Math.max(0, Math.round((Number(at.y) || 0) * 100) / 100), look: laidLook(look) };
    loot.push(l);
    lootIds.push(l.id);
  };
  // Whatever goes wrong with one of them, the others are still put up, and the GM is told.
  const attempt = async (name, work) => {
    try {
      await work();
    } catch (e) {
      troubles.push(`${name}: ${pageError(e)}`);
    }
  };
  if (creatures.length) {
    await attempt("The creatures", async () => {
      const made = await placeFor(creatures, scene);
      ids.push(...made);
      for (const [i, c] of creatures.entries()) {
        const items = things(c.items), n = Math.max(0, Math.round(Number(c.money) || 0));
        if (!made[i] || (!items.length && !n)) continue;
        await attempt(cleanText(c.label, 60) || "A creature", async () => {
          await fill("stock", { sceneId: syncSceneId, id: made[i], items, money: n && moneyPath ? [[moneyPath, n]] : [] });
        });
      }
    });
  }
  for (const s of shops) {
    await attempt(cleanText(s.name, 60) || "The shop", async () => {
      const rules = characterRules();
      const { defaultType } = await foundry(F.charOptions, { userId: from, rules, npc: true });
      const name = cleanText(s.name, 60) || "Shopkeeper";
      const npc = await contentLocked(() => foundry(F.charCreate, { userId: from, name, type: defaultType, rules, npc: true, attitude: "friendly" }));
      const [id] = await placeFor([{ ref: { src: "world", id: npc.id }, name, known: true, model: s.model, look: s.look, attitude: "friendly", x: s.x, z: s.z, y: s.y, rot: s.rot }], scene);
      ids.push(id);
      await fill("stock", { sceneId: syncSceneId, id, items: things(s.stock), shop: cleanShop(s.shop) });
    });
  }
  for (const l of laid) {
    const name = cleanText(l.name, 200) || "Item", n = Math.max(1, Math.round(Number(l.n) || 1));
    await attempt(name, async () => {
      if (l.money) {
        if (!moneyPath) throw new Error("the rules module doesn't say where characters keep money.");
        return lay(l, { money: moneyPath, name: moneyName }, n, l.look);
      }
      lay(l, { ref: cleanRef(l.ref) || await contentLocked(() => fill("named", { name })), name }, n, l.look);
    });
  }
  if (lootIds.length) await lootChanged(scene);
  await broadcastPositions();
  send({ to: from, type: "fill-placed", scene, ids, loot: lootIds, troubles });
}

const cleanShop = (s) => {
  const share = (v, d) => (Number.isFinite(Number(v)) && v !== null ? Math.max(0, Math.round(Number(v) * 100) / 100) : d);
  return { open: s?.open !== false, sell: share(s?.sell, 1), buy: share(s?.buy, 0.5), endless: !!s?.endless };
};

const shoppers = new Map(); // Foundry user id -> the token id of the shop they have open

// Who somebody is and whether the shop is in reach: { s, id }.
function atShop(user, id) {
  const s = actingSession(user);
  if (!s) throw new Error("Join first.");
  const b = states.get(s.scene)?.beings.get(id), at = b && behave.where(b), me = s.at || s.position;
  if (!at || !me) throw new Error("They are gone.");
  if (Math.hypot(at.x - me.x, at.z - me.z) > 3 || Math.abs((at.y || 0) - (me.y || 0)) > 1.5) throw new Error("You are too far away.");
  return s;
}

async function tellShop(to, id, note = "") {
  try {
    const s = atShop(to, id);
    const r = await fill("shop", { sceneId: syncSceneId, id, customer: actorRef(s) }, 20000);
    shoppers.set(to, id);
    const msg = { to, type: "shop", id, ...r, note };
    if (Buffer.byteLength(JSON.stringify(msg)) > BIG_MESSAGE) for (const l of [...r.wares, ...r.mine]) l.text = "";
    send(msg);
  } catch (e) {
    shoppers.delete(to);
    send({ to, type: "shop-closed", id, text: pageError(e) });
  }
}

// ---------- What a vehicle or an animal carries ----------
// Anybody beside it can put things on it and take them off; they move as in a trade.

const carriers = new Map(); // Foundry user id -> the token id of the one they have open
function atCarrier(from, id) {
  const s = actingSession(from);
  if (!s) throw new Error("Join first.");
  const sc = stateNow(s.scene), b = sc.beings.get(id);
  if (!b || b.dead || !riders.get(sc, id)) throw new Error("It isn't here any more.");
  if (s.enemy && s.tokenId === id) throw new Error("That is you.");
  const at = behave.where(b), me = s.at || s.position;
  if (flatly(at, me) > 6) throw new Error("It is too far away.");
  return { s, b };
}
async function tellCargo(to, id, note = "") {
  try {
    const { s, b } = atCarrier(to, id);
    const look = (ref) => foundry(Trade.run, { what: "things", arg: ref });
    const [theirs, mine] = [await look({ sceneId: syncSceneId, tokenId: id }), await look(actorRef(s))];
    carriers.set(to, id);
    const side = (a, o) => ({ items: a.items, money: a.money.filter((m) => o.purse.includes(m.path)) });
    const msg = { to, type: "cargo", id, name: b.name, theirs: side(theirs, mine), mine: side(mine, theirs), note };
    if (Buffer.byteLength(JSON.stringify(msg)) > BIG_MESSAGE) for (const i of [...msg.theirs.items, ...msg.mine.items]) i.text = "";
    send(msg);
  } catch (e) {
    carriers.delete(to);
    send({ to, type: "cargo-closed", id, text: pageError(e) });
  }
}
async function cargoMove(from, msg) {
  const id = String(msg.id || ""), { s, b } = atCarrier(from, id);
  if (!mayAct(from)) throw new Error("Wait for your turn.");
  const n = Number(msg.n), gives = { items: msg.item ? [[String(msg.item), n]] : [], money: msg.money ? [[String(msg.money), n]] : [] }, none = { items: [], money: [] };
  const key = s.enemy ? "" : s.ownerId || from;
  const sides = [
    { ref: actorRef(s), name: s.character.name, key, tokenId: s.tokenId, scene: s.scene, gives: msg.way === "in" ? gives : none },
    { ref: { sceneId: syncSceneId, tokenId: id }, name: b.name, key: "", tokenId: id, scene: s.scene, gives: msg.way === "in" ? none : gives },
  ];
  const run = bodyLock.then(() => foundry(Trade.run, { what: "move", arg: { sides, quiet: true } }));
  bodyLock = run.catch(() => {});
  let result;
  try {
    result = await run;
  } catch (e) {
    return tellCargo(from, id, pageError(e));
  }
  if (key) {
    sessions.get(key).importSnap = null; // undoing an import would bring back what was put on it
    const turn = turnIn(s.scene);
    if (turn?.player?.userId === key) turn.player.traded.push({ sides, result, i: 0 });
    await sendSheets(key);
  } else {
    const sheet = await foundry(F.sheetData, actorRef(s)).catch(() => null);
    if (sheet) send({ to: from, type: "sheet", sheet });
  }
  for (const [to, at] of [...carriers]) if (at === id) await tellCargo(to, id);
}

async function shopDeal(from, msg) {
  const id = String(msg.id || "");
  const s = atShop(from, id);
  if (!mayAct(from)) throw new Error("Wait for your turn.");
  const run = bodyLock.then(() => fill("deal", { sceneId: syncSceneId, id, customer: actorRef(s), item: String(msg.item || ""), n: Number(msg.n) || 0, price: Number(msg.price), sell: !!msg.sell }));
  bodyLock = run.catch(() => {});
  let done;
  try {
    done = await run;
  } catch (e) {
    return tellShop(from, id, pageError(e));
  }
  const key = s.enemy ? "" : s.ownerId || from;
  const own = key && sessions.get(key);
  if (own) own.importSnap = null; // undoing an import would bring back what was sold
  const turn = turnIn(s.scene);
  if (key && turn?.player?.userId === key) turn.player.traded.push({ sides: done.sides, result: done.result, i: 0 });
  if (key) await sendSheets(key);
  await tellShop(from, id, done.text);
  for (const [to, at] of [...shoppers]) if (at === id && to !== from) await tellShop(to, id);
}

async function tellGmShop(to, id) {
  const r = await fill("shopFor", { sceneId: syncSceneId, id });
  send({ to, type: "shop-stock", id, ...r });
}

// ---------- The log-in picture ----------

// The rules module's own (its splash.jpg, .png or .webp) goes to Foundry, for everybody whose world has no other.
async function shareSplash() {
  const file = Systems.splash(gameSystem.id);
  let system = "";
  if (file) {
    const ext = path.extname(file).slice(1).toLowerCase();
    system = await foundryLong(F.saveAsset, { folder: "foundry3d-splash", name: `${gameSystem.id}.${ext}`, base64: fs.readFileSync(file).toString("base64"), mime: ASSET_TYPES[ext].mime }, 300000);
  }
  await foundryLong(F.splash, { system }, 60000);
}

// ---------- Trading (trade.js) ----------

// Who somebody plays right now, as one side of a trade.
function tradeSide(user) {
  const s = isHere(user) || dms.has(user) ? actingSession(user) : null;
  if (!s) return null;
  const key = s.enemy ? "" : s.ownerId || user;
  return { user, key, ref: actorRef(s), name: s.character.name, tag: key || s.tokenId, tokenId: s.enemy ? s.tokenId : "", scene: s.scene };
}
// A creature that is there and lives, or undefined.
function standing(scene, id) {
  const b = states.get(scene)?.beings.get(id);
  return b && !b.dead && !b.body ? b : undefined;
}
// The character somebody points at, { userId } or { id }, with whoever plays it. Nobody: a GM answers for it.
function tradeWith(from, who) {
  const at = [...possessed].find(([, p]) => (who?.userId ? p.ownerId === String(who.userId) : p.enemy && p.tokenId === String(who?.id || "")));
  if (at) return tradeSide(at[0]);
  // A creature: its owner needs no asking, for others the GM answers.
  if (who?.id) {
    const id = String(who.id), scene = actingSession(from)?.scene, b = standing(scene, id);
    if (!b) return null;
    const own = b.owners.includes(from) || dms.has(from);
    if (!own && !dms.size) throw new Error(`There is no GM here to answer for ${b.name}.`);
    return { user: "", gm: !own, key: "", ref: { sceneId: syncSceneId, tokenId: id }, name: b.name, tag: id, tokenId: id, scene };
  }
  const key = String(who?.userId || ""), s = sessions.get(key);
  if (!s) return null;
  if (isHere(key) && !possessed.has(key)) return tradeSide(key);
  const own = playersOf(key).includes(from) || dms.has(from);
  if (!own && !dms.size) throw new Error(`Nobody is playing ${s.character.name} right now, and there is no GM here to answer for them.`);
  return { user: "", gm: !own, key, ref: actorRef(s), name: s.character.name, tag: key, tokenId: "", scene: s.scene };
}
// Something has changed hands: sheets, and what Reset turn takes back.
async function tradeDone(sides, result) {
  for (const [i, side] of sides.entries()) {
    const s = side.key && sessions.get(side.key);
    if (s) s.importSnap = null; // undoing an import would bring back what was given away
    const turn = turnIn(side.scene);
    if (side.key && turn?.player?.userId === side.key) turn.player.traded.push({ sides, result, i });
    if (side.key) await sendSheets(side.key);
    else if (!side.gm && side.user) {
      const sheet = await foundry(F.sheetData, side.ref).catch(() => null);
      if (sheet) send({ to: side.user, type: "sheet", sheet });
    }
  }
}
const trades = Trade.trades({
  send, foundry, max: MAX_MESSAGE, side: tradeSide, find: tradeWith, gms: () => [...dms.keys()],
  // Still there, and nobody plays it.
  idle: (s) => s.tokenId ? standing(s.scene, s.tokenId) && ![...possessed.values()].some((p) => p.enemy && p.tokenId === s.tokenId) : sessions.get(s.key)?.scene === s.scene && !(isHere(s.key) && !possessed.has(s.key)) && ![...possessed.values()].some((p) => p.ownerId === s.key),
  // In a fight, on the turn of one of the two.
  mayTrade: (a, b) => mayAct(a.user) || (b.user !== "" && !b.gm && mayAct(b.user)) || (b.gm && turnIn(b.scene)?.player?.userId === b.key),
  // While the other one's messages wait (using up what is just being handed over), and like the bodies one at a time.
  alone(user, work) {
    const before = user ? queues.get(user) || Promise.resolve() : Promise.resolve();
    const run = before.then(() => {
      const next = bodyLock.then(work);
      bodyLock = next.catch(() => {});
      return next;
    });
    if (user) queues.set(user, run.catch(() => {}));
    return run;
  },
  done: tradeDone,
});
// A turn that is reset: its trades go back. One that can't (they used it up, or passed it on) stays as it is.
async function tradesBack(p) {
  const stay = [];
  for (const t of p.traded.splice(0).reverse()) {
    try {
      const back = bodyLock.then(() => trades.back(t.sides, t.result));
      bodyLock = back.catch(() => {});
      await back;
      const other = t.sides[1 - t.i];
      if (other.key) await sendSheets(other.key);
    } catch {
      stay.unshift(t);
    }
  }
  for (const t of stay) Trade.stayGone(Trade.keepIn(p.snap, t.result[t.i]), p.bodyTaken, p.lootTaken);
}

// ---------- Gravestones ----------
// Only for game systems whose rules module has them (rule "graves").
// The players' dead characters, once their player has gone on to another one (or their body
// was taken away). Every client puts the stones near the scene's spawn point (graves.gd).

const lastBlow = new Map(); // actor id -> who brought them down
let gravesNow = null; // { on, list }
let gravesSent = "";
let gravesBusy = Promise.resolve();
// by: the attacker, or in words what it was.
function noteBlow(ref, hp, by) {
  if (ref?.userId && hp <= 0 && !lastBlow.has(sessions.get(ref.userId)?.actorId)) {
    lastBlow.set(sessions.get(ref.userId)?.actorId, typeof by === "string" ? { how: by } : { how: by.name.replace(/ \d+$/, ""), by: by.tokenId || "" }); // "Skeleton Warrior 2"
  }
}

function sendGraves(to) {
  if (!gravesNow || !gameSystem.can.includes("graves")) return;
  // In parts: a message has to stay small.
  const parts = [[]];
  let size = 0;
  for (const g of gravesNow.list) {
    size += Buffer.byteLength(JSON.stringify(g));
    if (size > MAX_MESSAGE - 1000) {
      parts.push([]);
      size = 0;
    }
    parts.at(-1).push(g);
  }
  parts.forEach((list, i) => send({ to, type: "graves", on: gravesNow.on, first: i === 0, last: i === parts.length - 1, list }));
}

// ---------- Cleaning up ----------
// The GM's list of characters, gravestones and bodies, and removing what they ticked (cleanup.js).

async function cleanupList() {
  await refreshGraves();
  const { characters, bodies } = await foundry(CleanUp.list, { sceneId: syncSceneId, rules: characterRules() });
  const list = characters.map((c) => {
    const [key, s] = [...sessions].find(([, one]) => one.actorId === c.id) || [];
    // A dead one that still stands in its scene is its own body.
    if (s && c.dead && !s.bodyElsewhere) bodies.push({ id: "p:" + c.id, name: c.name, scene: s.scene, actorId: c.id });
    return { ...c, kind: "character", scene: s ? s.scene : "", by: s ? sessions.get(playerIn(key, ""))?.character.name || "" : "" };
  });
  return [...list, ...gravesNow.list.map((g) => ({ kind: "grave", id: g.id, name: g.name, how: g.how })), ...bodies.map((b) => ({ kind: "body", ...b }))];
}
async function sendCleanup(to, text = "") {
  const parts = Bodies.parts(await cleanupList(), MAX_MESSAGE);
  parts.forEach((list, i) => send({ to, type: "cleanup", list, first: i === 0, last: i === parts.length - 1, text }));
}

// Every id as the GM's window had it. living: characters that were alive there. What has changed
// since (somebody lives again, or died) is left alone. Returns what was done, in words.
let cleaning = Promise.resolve(); // one at a time
function cleanUp(want) {
  const run = cleaning.then(async () => {
    const now = await cleanupList();
    const find = (kind, ids) => now.filter((e) => e.kind === kind && ids.includes(e.id));
    const chars = [...find("character", want.dead).filter((c) => c.dead), ...find("character", want.living).filter((c) => !c.dead)];
    const ids = chars.map((c) => c.id);
    const graves = now.filter((e) => e.kind === "grave" && (ids.includes(e.id) || want.graves.includes(e.id)));
    const bodies = now.filter((e) => e.kind === "body" && (ids.includes(e.actorId) || want.bodies.includes(e.id)));

    // Bodies: of creatures and characters that left, then of those that still stand in their scene.
    const tokens = new Set(bodies.map((b) => b.id).filter((id) => !id.startsWith("p:")));
    if (ids.length) for (const id of await foundry(CleanUp.tokensOf, { sceneId: syncSceneId, ids })) tokens.add(id);
    if (tokens.size) await removeEnemies([...tokens], "");
    for (const b of bodies) {
      const s = [...sessions.values()].find((one) => one.actorId === b.actorId);
      if (!b.id.startsWith("p:") || ids.includes(b.actorId) || !s) continue;
      if (await foundry(Bodies.removeBody, { actorId: s.actorId })) s.bodyElsewhere = true;
    }
    const stones = graves.map((g) => g.id).filter((id) => !ids.includes(id));
    if (stones.length) await refreshGraves({ gone: stones });

    // Characters: first out of the scene, their fight and whoever plays them, then out of Foundry.
    const without = []; // connected players whose own character goes
    const failed = [];
    let done = 0;
    for (const c of chars) {
      try {
        const [key, s] = [...sessions].find(([, one]) => one.actorId === c.id) || [];
        if (s) {
          if (!s.extra && !s.away) without.push(key);
          await leaveScene(key, c.name + " was deleted by the GM.", false);
        }
        await lockedChar(() => foundry(CleanUp.deleteCharacter, { sceneId: syncSceneId, id: c.id }));
        done++;
      } catch (e) {
        console.warn(`Could not delete ${c.name}: ${e.message}`);
        failed.push(c.name);
      }
    }
    for (const player of without) if (!sessions.has(player)) await goOn(player).catch((e) => console.warn("Could not bring a player on: " + e.message));
    await refreshParties();
    if (done) await refreshGraves();
    await broadcastPositions();

    const n = (count, one, many) => (count ? [`${count} ${count === 1 ? one : many}`] : []);
    const parts = [...n(done, "character", "characters"), ...n(graves.length, "gravestone", "gravestones"), ...n(bodies.length, "body", "bodies")];
    const kept = want.dead.length + want.living.length - chars.length;
    const text = [
      parts.length ? "Removed: " + parts.join(", ") + "." : "Nothing was removed.",
      ...(kept ? [`${kept} ${kept === 1 ? "character has" : "characters have"} died, come back to life or gone since the list was made, and ${kept === 1 ? "was" : "were"} left alone.`] : []),
      ...(failed.length ? ["Foundry could not delete " + failed.join(", ") + "."] : []),
    ].join(" ");
    console.log("Clean up. " + text);
    return text;
  });
  cleaning = run.catch(() => {});
  return run;
}

// One at a time: each gives new graves their places.
function refreshGraves(set) {
  if (!gameSystem.can.includes("graves")) { // this game system has none
    gravesNow = { on: false, list: [] };
    return Promise.resolve();
  }
  const run = gravesBusy.then(async () => {
    // The one a player joined with, while they are in no other; and whoever is played right now.
    const busy = [...sessions].filter(([key, s]) => (!s.extra && !possessed.has(key)) || [...possessed.values()].some((p) => p.ownerId === key)).map(([, s]) => s.actorId);
    const r = await foundry(F.graves, { rules: characterRules(), busy, how: Object.fromEntries(lastBlow), set });
    for (const id of [...lastBlow.keys()]) if (!r.down.includes(id)) lastBlow.delete(id);
    gravesNow = { on: r.on, list: r.list };
    const text = JSON.stringify(gravesNow);
    if (text === gravesSent) return;
    gravesSent = text;
    sendGraves("all");
  });
  gravesBusy = run.catch(() => {});
  return run;
}

// ---------- Down and dead ----------
// The game system's rules say who is (rule "fallen"). Everyone sees the body on the ground; the
// player who is in that character gets what their screen needs for the rest (message "fallen").

const fallenSent = new Map(); // user id -> what their client was last told, as text
const readFallen = (list) => (list.length && gameSystem.can.includes("fallen") ? foundry(F.fallen, { sceneId: syncSceneId, list }) : Promise.resolve(list.map(() => null)));

// However somebody fell (an attack, a trap, a change in Foundry, joining like that): when the rules
// still want a roll for it, the question is asked, once for each fall. ref: who; flow: the roll, or null.
const flowEnded = new Map(); // character key -> when a flow of theirs last ended
const calledOff = new Set(); // character keys whose roll the GM called off, for as long as they are down
const askedFor = (key, kind) => flows.list().find((f) => f.kind === kind && f.refs.target?.key === key);
function askFallen(ref, flow, scene, by, readAt) {
  if (!ready) return; // the questions that were open may still come back (takeUpFights)
  if (!flow) {
    calledOff.delete(ref.key);
    // Up again, dead, or rolled on the sheet meanwhile: the question is out of date.
    for (const f of flows.list()) if (f.fall && f.refs.target.key === ref.key && f.prompt && !f.rolled) flows.cancel(f.id);
    return;
  }
  const open = askedFor(ref.key, flow.kind);
  if (open) open.fall = true;
  if (open || calledOff.has(ref.key) || (flowEnded.get(ref.key) || 0) >= readAt) return;
  // A step that is being carried out right now, or what follows from it, may ask by itself.
  if (flows.list().some((f) => (!f.prompt || f.later?.length) && [f.refs.attacker, f.refs.target, ...(f.refs.targets || [])].some((r) => r?.key === ref.key))) return;
  flows.begin({ kind: flow.kind, state: flow, refs: { target: ref }, scene, by }).then((f) => { f.fall = true; }).catch((e) => {
    if (!e.cut) calledOff.add(ref.key); // not again every second
    console.error("Could not ask for the roll of " + ref.name + ": " + e.message);
  });
}

const passing = new Set(); // characters that die for a new one right now: no death screen for them
// Reads who is down and tells the players. Returns Map: key in `sessions` -> its state.
async function refreshFallen() {
  const readAt = Date.now();
  const list = [...sessions].filter(([key]) => !passing.has(key)).map(([key, s]) => ({ key, actorId: s.actorId, id: s.tokenId, user: playerIn(key, "") }));
  for (const [u, p] of possessed) if (p.enemy && !dms.has(u)) list.push({ key: "", actorId: p.actorId, tokenId: p.tokenId, id: p.tokenId, user: u });
  const read = await readFallen(list.map(({ actorId, tokenId }) => ({ actorId, tokenId })));
  const states = read.map((r) => r && { ...r, flow: undefined, gone: undefined });
  list.forEach(({ key }, i) => {
    if (sessions.has(key)) sessions.get(key).bodyElsewhere = !!read[i]?.gone;
  });
  list.forEach(({ key, id, user }, i) => {
    const s = key ? sessions.get(key) : possessed.get(user);
    if (s?.tokenId === id) askFallen(key ? playerRef(key) : enemyRef(id, s.character.name), read[i]?.flow, s.scene || shownName(), key ? "" : user, readAt);
  });
  list.forEach(({ id, user }, i) => {
    const as = possessed.get(user)?.tokenId || "";
    if (!user || (as || sessions.get(user)?.tokenId) !== id) return; // they went into another one meanwhile
    const text = JSON.stringify([id, states[i]]);
    if ((fallenSent.get(user) ?? JSON.stringify([id, null])) === text) return;
    fallenSent.set(user, text);
    send({ to: user, type: "fallen", as, down: states[i] });
  });
  return (downNow = new Map(list.map(({ key }, i) => [key, states[i]?.state || ""])));
}

// Who a player is in now, for their client.
function tellPlaying(userId, reason) {
  fallenSent.delete(userId);
  const p = possessed.get(userId);
  const s = p || sessions.get(userId);
  if (!s) return;
  send({
    to: userId, type: "playing", main: !p, tokenId: p ? p.tokenId : "", enemy: !!p?.enemy, ownerId: p ? p.ownerId || "" : "",
    character: s.character, position: s.at || s.position || { x: 0, z: 0, y: 0 }, rot: Number(s.rot) || 0,
    vision: s.vision || null, light: s.light || null, hotbar: s.enemy ? "actor_" + s.actorId : s.character.name, reason,
  });
  send(turnStateMessage(userId, s.scene));
}

// Creatures of players go along to the scene the players are shown.
// What players' characters are on in these scenes, and the creatures on it with them.
// So does what they or their creatures pull, with whoever is on that.
function ridden(left, keys, users) {
  const out = new Set();
  for (const name of left) {
    if (!states.has(name)) continue;
    const sc = states.get(name), all = [...riders.list(sc).values()];
    const goes = (k) => (k[0] === "p" ? keys.includes(k.slice(2)) : out.has(k.slice(2))
      || (!riders.isHauled(sc, k.slice(2)) && !sc.beings.get(k.slice(2))?.dead && (sc.beings.get(k.slice(2))?.owners || []).some((u) => !users || users.includes(u))));
    for (let n = -1; n !== out.size;) {
      n = out.size;
      for (const v of all) {
        if (!v.keys.some((k) => k[0] === "p" && goes(k)) && !(v.by && goes(v.by))) continue;
        for (const id of [v.id, ...v.keys.filter((k) => k[0] === "e").map((k) => k.slice(2))]) out.add(id);
      }
    }
  }
  return [...out];
}
// users = whose creatures (null: everybody's). A vehicle that has to be pulled stays where it was left.
// also = what they ride or pull, and who is on it with them (ridden).
async function moveCreatures(left, sc, spots, users, also) {
  const list = await foundry(F.ownedCreatures, { sceneId: syncSceneId, scenes: [...left], also, users });
  for (const c of list) {
    fights.get(c.scene)?.spots.set(enemyKey(c.id), { x: c.x, z: c.z, y: c.y });
    if (states.has(c.scene)) states.get(c.scene).zones.delete(enemyKey(c.id));
    const at = spots.get(enemyKey(c.id)) || (sc.spawn ? { x: sc.spawn[0], z: sc.spawn[1], y: sc.spawn[2] || 0 } : { x: c.x, z: c.z, y: c.y });
    await foundry(F.enemyScene, { sceneId: syncSceneId, id: c.id, scene: sc.name });
    await foundry(F.enemyMove, { sceneId: syncSceneId, id: c.id, x: at.x, z: at.z, rot: c.rot, y: at.y });
    creatureJumped(sc, c.id, at);
  }
  const ids = list.map((c) => c.id);
  forgetCreatures(left, ids);
  return ids;
}

// They are in another scene now: the old ones know nothing of them any more.
function forgetCreatures(scenes, ids) {
  for (const name of scenes) for (const id of ids) {
    states.get(name)?.beings.delete(id);
    if (states.has(name)) riders.forget(states.get(name), id);
  }
}

// ... and once they are back where they stood, what they pulled is behind them again.
async function pullsBack(sc, key, p) {
  const v = p?.hauls && riders.get(sc, p.hauls.id);
  if (!v || (v.by && v.by !== key)) return; // (somebody else has it by now)
  const { id, gap, at } = p.hauls;
  await placeBeing(sc, enemyKey(id), at);
  riders.hook(sc, id, key, gap, at);
}

// Somebody takes up a vehicle or lets go of it: { id, by: "me", "e:<token id>", "p:<character>" or "" = nobody,
// gap (squares from whoever pulls it to its middle), at { x, z, y, rot } (letting go: where they see it) }.
async function haulSet(from, msg) {
  const gm = dms.has(from) && !(possessed.has(from) && msg.by === "me"), s = actingSession(from);
  if (!gm && !s) throw new Error("Join first.");
  const sc = await stateOf(gm ? sceneOf(msg) : s.scene), id = String(msg.id || ""), b = sc.beings.get(id), v = riders.get(sc, id);
  if (!b || !v) throw new Error("It isn't here any more.");
  const me = gm ? "" : actorKey(from, s);
  const mine = (key) => gm || key === me || (key[0] === "e" && !!sc.beings.get(key.slice(2))?.owners.includes(from));
  const key = msg.by === "me" ? me : String(msg.by || "");
  if (!gm && !mayMove(from)) throw new Error("Wait for your turn.");
  await flushMoves();
  if (!key) {
    if (!v.by) return;
    if (!mine(v.by) && !b.owners.includes(from)) throw new Error("Somebody else pulls it.");
    const p = msg.at, nums = p && ["x", "z", "y", "rot"].every((k) => Number.isFinite(p[k]));
    const turn = turnOneOf(from), at = { ...(v.at || behave.where(b)) };
    if (turn?.rode && !turn.rode.has(id) && turn.hauls?.id !== id) turn.rode.set(id, at);
    riders.unhook(sc, id, nums ? { x: p.x, z: p.z, y: Math.max(0, p.y), rot: p.rot } : null);
    return ridesChanged(sc);
  }
  if (!mine(key)) throw new Error("That isn't yours to tell.");
  if (v.by === key) return;
  if (v.by && !mine(v.by) && !b.owners.includes(from)) throw new Error("Somebody else pulls it.");
  const at = behave.where(b), who = whereIs(sc, key);
  if (!who) throw new Error("They can't pull it now.");
  if (!gm && s) {
    const here = s.at || s.position;
    if (flatly(at, here) > 6 || flatly(at, who) > 6) throw new Error("It is too far away.");
  }
  riders.checkHook(sc, id, key);
  // Both hands free, by the game system's rules.
  const away = v.f ? await foundry(F.freeHands, { ...bodyRefOf(sc, key), free: true }) : null;
  await stayHere(id);
  const turn = turnOneOf(from);
  if (turn?.rode && !turn.rode.has(id)) turn.rode.set(id, { ...at, rot: b.rot || 0 }); // (Reset turn: it goes back there)
  riders.hook(sc, id, key, Number(msg.gap), { x: at.x, z: at.z, y: at.y || 0, rot: b.rot || 0 });
  riders.tick(sc);
  await ridesChanged(sc);
  if (away?.length) {
    const text = `${nameOfKey(sc, key)} put away ${away.join(" and ")} to pull ${b.name}.`;
    send({ to: from, type: "away-notice", text });
    if (key[0] === "p") await sendSheets(key.slice(2));
  }
}
const flatly = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);
const bodyRefOf = (sc, key) => (key[0] === "e" ? { sceneId: syncSceneId, tokenId: key.slice(2) } : { actorId: sessions.get(key.slice(2)).actorId });
const nameOfKey = (sc, key) => (key[0] === "e" ? sc.beings.get(key.slice(2))?.name : sessions.get(key.slice(2))?.character.name) || "Somebody";

// Something in their hands after all, or an attack: a character lets go of what they pull with both hands.
async function letsGo(sc, key) {
  const v = sc && riders.hauls(sc, key);
  if (!v || !v.f) return;
  riders.unhook(sc, v.id);
  await ridesChanged(sc);
  const text = `${nameOfKey(sc, key)} let go of ${sc.beings.get(v.id)?.name || "it"}.`;
  if (key[0] === "p") sendTo(key.slice(2), { type: "away-notice", text });
  else for (const [u, p] of possessed) if (p.tokenId === key.slice(2)) send({ to: u, type: "away-notice", text });
}
// Nobody fights with both hands on a cart. ref: who attacks.
// itemId: the weapon. What it leaves no hand for (a torch beside a bow) is put away.
async function dropsIt(scene, ref, itemId) {
  const sc = stateNow(scene), key = ref.userId ? playerKey(ref.userId) : enemyKey(ref.tokenId);
  if (riders.hauls(sc, key) && await foundry(F.freeHands, bodyRefOf(sc, key))) await letsGo(sc, key);
  if (!itemId || itemId === "special" || !whereIs(sc, key)) return;
  const away = await foundry(F.freeHands, { ...bodyRefOf(sc, key), itemId, free: true });
  if (away?.length && key[0] === "p") sendTo(key.slice(2), { type: "away-notice", text: `${nameOfKey(sc, key)} put away ${away.join(" and ")}.` });
}
// The same for everybody who changed in Foundry (ids of actors and tokens).
async function handsFull(changed) {
  for (const sc of states.values()) {
    for (const v of [...riders.list(sc).values()]) {
      if (!v.by || !v.f) continue;
      const id = v.by.slice(2), s = v.by[0] === "p" ? sessions.get(id) : null;
      if (v.by[0] === "p" ? !s || !changed.has(s.actorId) : !changed.has(id)) continue;
      const held = await foundry(F.freeHands, bodyRefOf(sc, v.by)).catch(() => null);
      if (held?.length) await letsGo(sc, v.by);
    }
  }
}

// Somebody (their key) is put at a place at once, and everybody sees it.
async function placeBeing(sc, key, at) {
  const id = key.slice(2), to = { x: Number(at.x), z: Number(at.z), y: Number(at.y) || 0 };
  if (key[0] === "e") {
    creatureJumped(sc, id, to);
    await writeTokens([{ id, ...to, rot: sc.beings.get(id)?.rot || 0 }]);
    return;
  }
  const s = sessions.get(id);
  jumped(id, to);
  send({ to: "all", type: "teleport", scene: s.scene, userId: id, ...to });
  await foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, ...to, rot: s.rot });
}
// Reset turn: what they got on this turn goes back where it stood, and they sit again where they sat (p = their turn).
async function ridesBack(sc, key, p) {
  const pulls = riders.hauls(sc, key);
  if (pulls && pulls.id !== p.hauls?.id) riders.unhook(sc, pulls.id);
  const now = riders.vehicleOf(sc, key);
  if (now && now.id !== p.rides?.id) riders.getOff(sc, key);
  for (const [id, at] of p.rode) {
    if (id === p.rides?.id || id === p.hauls?.id || riders.driverOf(sc, id) || riders.get(sc, id)?.by || !sc.beings.has(id)) continue; // (somebody else has it by now)
    sc.beings.get(id).rot = at.rot;
    await placeBeing(sc, "e:" + id, at);
  }
  p.rode.clear();
  if (p.rides && !riders.vehicleOf(sc, key)) riders.sitBack(sc, key, p.rides);
}

// One who was carried is somewhere else now (teleported, dragged by the GM).
function fallsOff(key, scene) {
  const sc = states.get(scene);
  if (sc && riders.carried(sc, key)) riders.getOff(sc, key);
}

// What they pull right now, for Reset turn.
function pulledBy(sc, key) {
  const v = riders.hauls(sc, key);
  return v && { id: v.id, gap: v.gap, at: { ...(v.at || behave.where(sc.beings.get(v.id))) } };
}

// A creature was put somewhere else: whoever plays it goes with it.
function creatureJumped(sc, id, at) {
  soon.delete(id);
  fallsOff(enemyKey(id), sc.name);
  riders.unhook(sc, id, false);
  behave.put(sc, id, at);
  send({ to: "all", type: "teleport", scene: sc.name, id, x: at.x, z: at.z, y: at.y || 0 });
  const driver = riders.driverOf(sc, id);
  if (driver) placeBeing(sc, driver, at).catch((e) => console.warn("Could not move a driver: " + e.message));
  for (const [u, p] of possessed) {
    if (p.tokenId !== id) continue;
    pendingMoves.delete(u);
    teleportedAt.set(u, Date.now());
    p.scene = sc.name;
    p.at = at;
  }
}

const leftEarly = new Set(); // users who left while their join was still running

// This character's player is here: a GM playing it goes back to the GM view. True if one was.
function giveBack(userId) {
  let played = false;
  for (const [gm, p] of [...possessed]) {
    if (p.ownerId !== userId) continue;
    endPossession(gm, p.character.name + "'s player is here and controls the character again.");
    played = true;
  }
  return played;
}

// The first thing any client gets, always before "joined": the game system, its rules and the look
// of the player's screen (its skin).
function greet(from) {
  send({ to: from, ...systemMessage(), boot: BOOT });
  sharedModels.tell(from);
  // Without a module the abilities are read off the characters: the first one may only just have been made.
  tellNoThrow(from).catch((e) => console.warn("Could not read what can't be thrown: " + e.message));
  if (gameSystem.data.system?.abilities) return;
  const was = JSON.stringify(abilities);
  learnSystem(page).then(() => JSON.stringify(abilities) !== was && send({ to: "all", ...systemMessage() })).catch(() => {});
}

// What a player gets once they are in: music, the dice log, their characters, and on with the last one.
async function settle(from) {
  send(levelsMessage(from));
  sendResting(from);
  send(mixMessage(from));
  if (clock.ready) send(clock.message(from));
  send({ to: from, type: "hush", on: hushed }); // (also "off": they may have left while it was on)
  sendRollLog(from);
  partySent.delete(from);
  await refreshParties().catch((e) => console.warn("Could not read whose the characters are: " + e.message));
  // On with the character they were in last.
  const last = sessions.get(from)?.playing;
  const mine = last && isHere(from) && partyOf(from).find((c) => (c.tokenId ? "t:" + c.tokenId : c.actorId) === last && !c.by && !c.current);
  if (mine) await playCharacter(from, mine).catch((e) => console.warn("Could not go on with another character: " + e.message));
  await sendEyes(from).catch((e) => console.warn("Could not read the eye heights: " + e.message));
  await heldLights([from]);
}

// The bot starts: the characters that were in the scene when it last stopped come back,
// marked as disconnected if their player isn't here (joinCharacter notes the player on the token).
async function restorePlayers() {
  const list = await foundry(({ sceneId }) => {
    const tokens = game.scenes.get(sceneId).tokens.filter((t) => t.flags?.foundry3d?.player);
    return [...new Set(tokens.map((t) => t.flags.foundry3d.player))].map((id) => game.users.get(id))
      .filter((u) => u && u.role < CONST.USER_ROLES.GAMEMASTER)
      .map((u) => ({ userId: u.id, active: !!u.active,
        actors: tokens.filter((t) => t.flags.foundry3d.player === u.id && !t.hidden && t.actor).map((t) => t.actorId) }));
  }, { sceneId: syncSceneId });
  for (const { userId, active, actors } of list) {
    if (sessions.has(userId) || joining.has(userId)) continue;
    try {
      const own = await ownCharacter(userId, actors);
      if (own.blank) actors.splice(0, actors.length, ...actors.filter((id) => id !== own.blank));
      if (!own.actorId) continue; // the answer to their join is the creation screen
      if (active) greet(userId); // they may be waiting for us already: this is the answer to their join
      await joinPlayer(userId, "joined", own.actorId);
      sessions.get(userId).away = !active;
    } catch (e) {
      console.warn("Could not bring back a disconnected character: " + e.message);
    }
  }
  // Their further characters, once everyone has the one they join with.
  for (const { userId, actors } of list) {
    for (const actorId of actors) {
      if ([...sessions.values()].some((s) => s.actorId === actorId)) continue;
      await bringIn(userId, actorId).catch((e) => console.warn("Could not bring back a character: " + e.message));
    }
  }
  await refreshParties();
  for (const { userId, active } of list) if (active && isHere(userId)) await settle(userId);
}

// ---------- Players without a character ----------
// They get the creation screen in place of the world (client char_creator.gd) and come in with the
// character they make or choose there. Nothing is made for them, so nothing is left if they go.

const making = new Map(); // user id -> { name: their Foundry user, told: what their screen last heard, as text }

const ownCharacter = (userId, were = []) => foundry(F.ownCharacter, { userId, rules: characterRules(), sceneId: syncSceneId, were });

async function startMaking(from, name) {
  // The character they had here is gone from Foundry, or no longer theirs.
  const old = sessions.get(from);
  if (old && (await foundry(({ id }) => !!game.actors.get(id), { id: old.actorId }))) rekey(from, old.actorId);
  else if (old) await leaveScene(from, "That character is gone.", false).catch((e) => console.warn("Could not clear a deleted character: " + e.message));
  if (leftEarly.delete(from)) return;
  if (!making.has(from)) console.log(name + " has no character yet and is making one.");
  making.set(from, { name, told: "" });
  send({ to: from, type: "making" });
  if (currentScene) {
    await flushScene(shownName()).catch(() => {});
    send(loadSceneMessage(from)); // its files download meanwhile
  }
  tellMaking();
}

// The character a connected player joined with is no longer theirs, or was deleted: on with another
// of theirs, or without one to the start, where joining leads to the creation screen.
async function goOn(player) {
  possessed.delete(player);
  const own = await ownCharacter(player);
  if (own.actorId) {
    await joinPlayer(player, "character-changed", own.actorId);
    flows.refresh();
  } else await startMaking(player, (await foundry(F.userInfo, { userId: player })).name);
}

// The GMs see who isn't in yet.
function tellMaking(to = "") {
  for (const gm of to ? [to] : dms.keys()) send({ to: gm, type: "making-list", names: [...making.values()].map((m) => m.name) });
}

// A message about characters from somebody who hasn't joined: the bot was started anew while they were at it.
async function needMaking(from) {
  if (sessions.has(from) || making.has(from)) return;
  const info = await foundry(F.userInfo, { userId: from });
  if (info.isGM || (await ownCharacter(from)).actorId) throw new Error("Join first.");
  await startMaking(from, info.name);
}

// The characters they could go in with. ready: the one the GM assigned them meanwhile.
async function charactersFor(from) {
  const own = await ownCharacter(from);
  const list = (parties.get(from) || []).filter((c) => !c.enemy);
  if (own.actorId && !list.some((c) => c.actorId === own.actorId)) list.unshift({ ...own, dead: false });
  return { ready: own.actorId, owned: list.map((c) => {
    const [key, s] = [...sessions].find(([, one]) => one.actorId === c.actorId) || ["", null];
    return { actorId: c.actorId, tokenId: "", userId: key, name: c.name, type: c.type, dead: !!c.dead, here: !!key, current: false,
      by: s && (!s.extra || playerIn(key, "")) ? s.character.name : "" };
  }) };
}

// Every second: what the GM gave or took away while they are at it.
async function refreshMaking() {
  for (const [userId, m] of making) {
    const r = await charactersFor(userId);
    const text = JSON.stringify(r);
    if (m.told === text || making.get(userId) !== m) continue;
    if (m.told) send({ to: userId, type: "char-owned", ...r });
    m.told = text;
  }
}

// Into the world, with the character get() makes or finds.
async function enterWorld(from, get) {
  joining.add(from);
  leftEarly.delete(from);
  try {
    const r = await get();
    await foundry(F.setPlaying, { userId: from, id: "" }); // not on into another one of before
    greet(from);
    await joinPlayer(from, "joined", r.id);
    making.delete(from);
    tellMaking();
    await settle(from);
    return r;
  } finally {
    joining.delete(from);
  }
}

// Character changes run one at a time with joins, so they can't race each other.
function lockedChar(fn) {
  const run = joinLock.then(fn);
  joinLock = run.catch(() => {});
  return run;
}

// How new characters are made: rules-bot/characters.json (editable data; read on each use, so edits
// apply without a restart), over the rules module's own data/characters.json.
function characterRules() {
  let all = {};
  try {
    all = JSON.parse(fs.readFileSync(path.join(__dirname, "characters.json"), "utf8"));
  } catch (e) {
    console.warn("characters.json could not be read: " + e.message);
    tellGms("rules-bot/characters.json could not be read, so new characters are made the plain way: " + e.message);
  }
  return { ...all, [gameSystem.id]: { ...gameSystem.data.characters, ...all[gameSystem.id] } };
}

function importer() {
  if (!gameSystem.importer) throw new Error("Sheets can't be imported for this game system.");
  return gameSystem.importer;
}

// The character a player imports a sheet onto: the one they are in.
function sheetSession(from) {
  const p = possessed.get(from);
  if (p && p.enemy) throw new Error("A sheet can only be imported onto a player character.");
  const s = sessions.get(p ? p.ownerId : from);
  if (!s) throw new Error("Join first.");
  return s;
}

// Whom a new character of theirs replaces: the one they are in, or while they play a creature (which stays) or
// somebody else's character, the one they joined with. Its key in `sessions`.
function replacedBy(from) {
  const p = possessed.get(from);
  return p && !p.enemy && sessions.get(p.ownerId)?.extra ? p.ownerId : from;
}
const newChars = NewCharacters({
  usualReach: Placing.REACH,
  usualThrow: Throwing.FAR,
  foundry,
  send,
  gms: () => [...dms.keys()],
  usualRerolls: () => { const r = characterRules(); return ({ ...r.default, ...r[gameSystem.id] }).rerolls !== false; },
  playing: (user) => { const s = making.has(user) ? null : sessions.get(replacedBy(user)); return s ? { actorId: s.actorId, name: s.character.name } : null; },
  who: (user) => userNames.get(user) || sessions.get(user)?.character.name || "A player",
  here: isHere,
  busy: () => [...making.keys(), ...[...sessions.keys()].filter(isHere)],
});
const MODEL_ASK = 100 * 1048576;
const EYES_ASK = 5000;
const permits = Permits({ send, gms: () => [...dms.keys()] });
bigPictures = BigPictures({
  foundry, send,
  gms: () => [...dms.keys()],
  sessions: () => sessions,
  who: (user) => userNames.get(user) || sessions.get(user)?.character.name || "",
  players: (id) => playersOf(id),
});
const sharedModels = SharedModels({ foundry, send, gms: () => [...dms.keys()], players: () => [...sessions.keys()].filter(isHere) });
const modelNames = new Map(); // "user id" -> { name, whole } of the model a GM is storing

// A new character (make(assign) makes it) enters the scene, with its player in it, in place of the one they
// had. That one, if it lives, dies for it, unless the GM lets it live (new_characters.js): then it leaves the
// scene and stays theirs.
async function enterNew(from, make) {
  if (making.has(from)) {
    const r = await enterWorld(from, () => lockedChar(() => make(true)));
    r.note = [r.note, await bringCompanions(from, r.id)].filter(Boolean).join(" ");
    console.log(`Player made their first character: ${r.name}`);
    send({ to: from, type: "char-result", text: `You now play ${r.name}.${r.note ? " " + r.note : ""}` });
    return;
  }
  const { old, keep } = await newChars.need(from);
  const key = replacedBy(from), main = key === from;
  const r = await lockedChar(() => make(main));
  newChars.used(from);
  passing.add(key);
  try {
    if (old && !keep) {
      await foundry(NewCharacters.end, { actorId: old.actorId }).catch((e) => {
        console.error(`${old.name} could not be ended: ${e.message}`);
        r.note = [r.note, `${old.name} could not be ended: ${pageError(e)}`].filter(Boolean).join(" ");
      });
      console.log(`${old.name} died for a new character.`);
    }
    if (main) {
      const group = sessions.get(from)?.scene;
      if (possessed.delete(from)) await foundry(F.setPlaying, { userId: from, id: "" });
      await leaveScene(from, "That character left.");
      await joinPlayer(from, "character-changed", r.id, group);
    } else {
      await playCharacter(from, { actorId: r.id });
      await leaveScene(key, "That character left.");
    }
  } finally {
    passing.delete(key);
  }
  r.note = [r.note, await bringCompanions(from, r.id)].filter(Boolean).join(" ");
  await refreshParties();
  console.log(`Player made a new character: ${r.name}`);
  send({ to: from, type: "char-result", text: `You now play ${r.name}.${r.note ? " " + r.note : ""}` });
}

// The animals and vehicles a new character starts with (companions.js) come into the scene beside it, as
// its player's own. Returns what to tell them.
async function bringCompanions(from, actorId) {
  try {
    const s = [...sessions.values()].find((o) => o.actorId === actorId);
    if (!s) return "";
    const rules = characterRules(), all = { ...rules.default, ...rules[gameSystem.id] }, c = all.companions;
    const { items, types } = await foundry(Companions.startingItems, { actorId });
    const turned = items.filter((i) => c?.items?.includes(i.type)).map((i) => ({ id: i.id, type: Companions.entryFor(c, i.name)?.type }))
      .filter((i) => types.includes(i.type));
    const made = await contentLocked(() => foundry(Companions.take, { actorId, userId: from, items: turned, inside: c?.inside || "" }));
    // (what the generator makes besides may be no creature at all)
    const list = made.map((m) => ({ ...m, is: Companions.entryFor(c, m.kind) })).filter((m) => m.is || !(all.notCreatures || []).includes(m.type));
    if (!list.length) return "";
    const at = s.at || s.position;
    const spots = await freeSpots(stateNow(s.scene), list.map((_m, i) => besideOf(at, i)), at);
    await placeEnemies(list.map((m, i) => ({
      type: "actor:" + m.id, name: m.name, known: true, attitude: "friendly", ...spots[i], rot: s.rot || 0, scene: s.scene,
      // Without a model of the game's own: its picture in Foundry.
      ...bodyLook(cleanLook(m.is?.look || { flat: 1 })), h: undefined, model: "",
      ...(m.is?.vehicle ? { ride: Riders.clean(m.is.vehicle) } : {}),
    })));
    await refreshParties();
    return `With you: ${list.map((m) => m.name).join(", ")}.`;
  } catch (e) {
    console.warn("Could not bring what a new character starts with: " + e.message);
    return "Its animals or vehicles could not be brought in: " + e.message;
  }
}

// Characters players rolled and haven't taken yet. They are in Foundry (the system's
// generator needs that) and are deleted by the next roll, when the player leaves, and
// when the bot starts.
const rolled = new Map(); // user id -> actor id
// Without re-rolls the first one stands: then it is kept until they play it.
function dropRolls(userId) {
  rolled.delete(userId);
  if (!newChars.rerolls()) return;
  lockedChar(() => foundry(F.charDrop, { userId })).catch((e) => console.warn("Could not delete a rolled character: " + e.message));
}

async function handle(from, msg) {
  // Sent for the character they were in a moment ago (as = its token, "" = the one they joined with).
  if (typeof msg.as === "string" && msg.as !== (possessed.get(from)?.tokenId || "")) return;
  try {
    switch (msg.type) {
      case "join": {
        const info = await foundry(F.userInfo, { userId: from });
        bigPictures.sync(from);
        greet(from);
        peopleSent.delete(from);
        if (possessed.has(from)) {
          await flushMoves();
          possessed.delete(from); // their client starts from nothing
        }
        if (info.isGM) {
          // Gamemaster users get the DM layer: no character or token.
          dms.set(from, { name: info.name });
          whereSent.delete(from);
          groupsTold.delete(from);
          console.log("DM joined: " + info.name);
          send({ to: from, type: "joined", role: "dm", name: info.name }); // what goes on in a scene comes with "scene-view"
          permits.here(from);
          bigPictures.here(from);
          sharedModels.tell(from);
          send({ to: from, type: "looks", list: [...sessions].map(([userId, s]) => lookOf(userId, s)) });
          send({ to: from, type: "turn-state", active: false });
          send(levelsMessage(from));
          sendResting(from);
          send(mixMessage(from));
          if (clock.ready) send(clock.message(from));
          send({ to: from, type: "hush", on: hushed });
          sendRollLog(from);
          tellMaking(from);
          flows.forget(from);
          flows.refresh();
          trades.gmHere(from);
          newChars.gmHere(from);
          await sendEyes(from).catch((e) => console.warn("Could not read the eye heights: " + e.message));
          break;
        }
        const own = await ownCharacter(from, sessions.has(from) ? [sessions.get(from).actorId] : []);
        if (!own.actorId || making.has(from)) { // (asked again from the creation screen: it stays)
          await startMaking(from, info.name);
          break;
        }
        if (making.delete(from)) tellMaking();
        await joinPlayer(from, "joined", own.actorId);
        await settle(from);
        break;
      }
      case "move": {
        const s = actingSession(from);
        if (!s && dms.has(from)) break; // a last step after the GM let go of a character
        if (!s) throw new Error("Join first.");
        const x = Number(msg.x), z = Number(msg.z);
        if (!Number.isFinite(x) || !Number.isFinite(z)) throw new Error("Bad position.");
        if (typeof msg.scene === "string" && msg.scene !== s.scene) break; // a step from the scene they just left
        const sc = stateNow(s.scene);
        if (!s.enemy && led.has(s.ownerId || from)) break; // the GM walks this character (leadPlayer)
        if (riders.carried(sc, actorKey(from, s))) break; // whoever drives takes them along
        const mount = ownTurnMount(from); // on a mount with its own turn it is that turn that counts
        if (mount ? !maySteer(from, mount) : !mayMove(from)) break; // not their turn: their character stays put
        if (teleportedAt.has(from) && Date.now() - teleportedAt.get(from) < 600) break; // steps from before a jump
        // The client records its path 10 times a second and sends it 5 times a second.
        // Pass it straight on so other clients can replay the exact movement; only
        // the latest position is written to Foundry, at most once a second.
        const points = (Array.isArray(msg.path) ? msg.path : [])
          .slice(-30)
          .map((p) => (Array.isArray(p) ? [Number(p[0]), Number(p[1]), Number(p[2]), Number(p[3])] : null))
          .filter((p) => p && Number.isFinite(p[0]) && Number.isFinite(p[1]))
          // [x, z] plus, when the client sends them, the way the character
          // faces and their height (levels, ramps).
          .map((p) => (Number.isFinite(p[3]) ? [p[0], p[1], Number.isFinite(p[2]) ? p[2] : 0, Math.max(0, p[3])]
            : Number.isFinite(p[2]) ? p.slice(0, 3) : p.slice(0, 2)).map((n) => Math.round(n * 100) / 100));
        if (points.length > 0) {
          // A possessed enemy walks the enemy way; a character the player way.
          if (s.enemy) send({ to: "all", type: "enemy-path", scene: sc.name, id: s.tokenId, points: points.map((p) => [p[0], p[1]]) });
          else send({ to: "all", type: "path", scene: sc.name, userId: s.ownerId || from, points });
        }
        const y = Number.isFinite(Number(msg.y)) ? Math.max(0, Number(msg.y)) : undefined;
        const last = points.length > 0 ? points[points.length - 1] : null;
        if (last && last.length >= 3) s.rot = last[2]; // which way a possessed enemy faces
        pendingMoves.set(from, { x, z, y });
        const owner = s.ownerId ? sessions.get(s.ownerId) : null;
        countSteps(sc, from, s, mount, (owner || s).at || s.position, points.concat([[x, z, 0, y]]), msg);
        s.at = { x, z, y }; // last known spot, for USES triggers and SPAWN/PLACE at the player
        lookAround(from);
        if (owner) {
          owner.at = s.at; // the GM walks a joined player's character
          owner.rot = s.rot;
        }
        if (!s.enemy) reachCheckpoint(owner || s, checkpointAt(sc, x, z, y));
        // Every recorded step counts, so a quick dash can't skip over a trigger.
        const who = whoOf(from, s);
        const key = actorKey(from, s);
        // A trigger that teleports them stops the rest of this batch counting.
        const jumped = teleportedAt.get(from);
        for (const p of points.concat([[x, z, 0, y]])) {
          if (teleportedAt.get(from) !== jumped) break;
          zoneUpdate(sc, key, p[0], p[1], p[3] ?? y, who);
        }
        break;
      }
      case "roll": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        await testAbility(from, s, String(msg.ability), msg.light);
        break;
      }
      case "scene-list": {
        requireDm(from);
        await runImports();
        const scenes = await foundry(F.listScenes);
        send({ to: from, type: "scene-list", scenes });
        break;
      }
      case "texture-list": {
        requireDm(from);
        const textures = await foundry(F.listTextures);
        send({ to: from, type: "texture-list", textures });
        break;
      }
      case "scene-save": {
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        // Under a new name (New, Save as) or in place of a saved scene.
        outdated.get(fileName)?.delete(from);
        renamed.delete(fileName); // (another scene has this name from now on)
        const sc = states.get(fileName) || newState(fileName);
        const errors = changeScene(sc, { scene: msg.scene, logic: msg.logic }) || [];
        states.set(fileName, sc);
        sc.raw = null;
        sc.dirty = sc.logicDirty = true;
        await flushScene(fileName);
        console.log("Scene saved: " + fileName);
        send({ to: from, type: "scene-saved", name: fileName, errors, uploadId: String(msg.uploadId || "") });
        break;
      }
      case "logic-check": {
        // The DM's "Check script" button: read one script, with the scene's checkpoints.
        requireDm(from);
        const { errors } = T.cleanLogic({
          checkpoints: msg.checkpoints,
          triggers: [{ id: "check", name: String(msg.name || "trigger"), cells: [], script: String(msg.script || "") }],
        }, knownKinds());
        send({ to: from, type: "logic-checked", errors });
        break;
      }
      case "triggers-reset": {
        // The GM arms one trigger again (id), or puts everything scripts did in the scene back (resetTriggers).
        requireDm(from);
        const name = sceneOf(msg);
        if (!name) throw new Error("Open or show a scene first.");
        const sc = await stateOf(name);
        let text;
        if (msg.id) {
          const t = sc.logic.triggers.find((o) => o.id === String(msg.id));
          if (!t) throw new Error("That trigger isn't in this scene, or its script has a mistake.");
          armTrigger(sc, t.id);
          tellTriggers(sc);
          text = `Trigger '${t.name}' is reset: it can go off again` + (t.program.on === "starts" ? " when the scene starts (Reset all triggers starts it now)." : ".");
        } else {
          text = await resetTriggers(sc);
        }
        console.log(`Triggers of ${name}: ${text}`);
        send({ to: from, type: "triggers-reset", scene: name, text });
        break;
      }
      case "scene-show": {
        requireDm(from);
        // who: only these players (user ids), the others stay where they are.
        await sendPeople(from, sceneFileName(msg.name), Array.isArray(msg.who) ? msg.who.map(String) : null);
        break;
      }
      case "music-list": {
        requireDm(from);
        send({ to: from, type: "music-list", ...(await music.run("list")), fade: music.usual, combat: music.combat, files: await foundry(F.listSounds) });
        break;
      }
      case "music-do": {
        // The GM's mixer: {what: play | stop | stopAll | hush | set | add | list-new | ... | usual | combat, ...} (music.js).
        requireDm(from);
        if (msg.what === "stopAll") hush(true);
        if (msg.what === "hush") hush(!!msg.on);
        if (msg.what === "usual" && Number.isFinite(msg.v)) await music.setUsual(msg.v);
        if (msg.what === "combat") {
          const c = cleanCombat({ ...music.combat, ...msg });
          await music.run("combat", { on: typeof msg.on === "boolean" ? msg.on : music.combat.on, ...c });
        }
        if (!["play", "stop", "stopAll", "set", "add", "remove", "list-play", "list-stop", "list-new", "list-set", "list-delete", "list-order", "list-copy", "list-add"].includes(msg.what)) break;
        // What the GM starts is for the group whose scene they look at; from anywhere else, for everyone.
        const at = sceneSeen(from);
        const e = await music.run(msg.what, { ...msg, where: isLive(at) ? whereOf(at) : undefined });
        if (msg.what === "list-new") send({ to: from, type: "music-made", id: e, ask: msg.ask });
        if (msg.what === "add") send({ to: from, type: "music-added", entry: e, ask: msg.ask });
        break;
      }
      case "music-scene": {
        // Back to the mix saved with the scene that players are on.
        requireDm(from);
        const at = isLive(sceneSeen(from)) ? sceneSeen(from) : shownName();
        const { scene } = Array.isArray(msg.mix) ? { scene: { mix: cleanMix(msg.mix) } } : await stateOf(at); // (just chosen, and not saved yet)
        if (!scene || !scene.mix) throw new Error("The scene the players are on has no music or ambience of its own (Music window).");
        await startMix(from, scene.mix, at);
        break;
      }
      case "sound-files": {
        // Every sound file in Foundry's data folder, for the GM to pick from; sent as they are found.
        requireDm(from);
        let dirs = [""], first = true;
        while (dirs.length) {
          const found = await foundry(F.browseSounds, dirs.splice(0, 12)).catch(() => ({ files: [], dirs: [] }));
          dirs.push(...found.dirs);
          for (let i = 0; i < found.files.length || i === 0; i += 200) {
            if (!found.files.length && !first && dirs.length) break;
            send({ to: from, type: "sound-files", list: found.files.slice(i, i + 200), first, last: !dirs.length && i + 200 >= found.files.length });
            first = false;
          }
        }
        break;
      }
      case "sound-level": {
        // The GM drags the volume of a sound placed in the scene: heard at once, saved with the scene's next change.
        requireDm(from);
        const scene = String(msg.scene || "");
        if (Number.isInteger(msg.i) && Number.isFinite(msg.v)) send({ to: "all", type: "sound-level", scene, i: msg.i, s: String(msg.s || ""), v: Math.max(0, msg.v) });
        break;
      }
      case "scene-level": {
        // The same for how loud music, ambience or effects are in that scene, or its rain ("weather").
        requireDm(from);
        if (["music", "ambience", "effects", "weather", "weather-now"].includes(msg.kind) && Number.isFinite(msg.v))
          send({ to: "all", type: "scene-level", scene: String(msg.scene || ""), kind: msg.kind, v: Math.max(0, msg.v) });
        break;
      }
      case "weather-set": {
        // The GM changes the weather during play (null = the scene's own again).
        requireDm(from);
        const name = sceneOf(msg);
        if (!name) throw new Error("Open or show a scene first.");
        setWeather(await stateOf(name), msg.weather && typeof msg.weather === "object" ? cleanWeather(msg.weather) : null, Number(msg.fade) || 0);
        break;
      }
      case "clock-set": {
        // The GM sets the world clock, stops it, or says how it runs (clock.js).
        requireDm(from);
        if (!clock.ready) throw new Error("Foundry's world time could not be read.");
        await clock.set(msg);
        break;
      }
      case "travel-set": {
        // The party sets off along the road of a travel scene, stops, or goes at another speed.
        // A player may only set off, in the scene they are in, if the GM lets them.
        if (!dms.has(from)) {
          const s = msg.on ? actingSession(from) : null;
          if (!s || !travel.playersMay()) throw new Error("The GM says when the party sets off.");
          if (stateNow(s.scene).trip?.on) break;
          if (downNow.get(s.ownerId || from)) throw new Error("You can't do that now.");
          msg.scene = s.scene;
          delete msg.v;
        }
        const sc = await stateOf(dms.has(from) ? sceneOf(msg) : msg.scene);
        if (msg.on && !isLive(sc.name)) throw new Error("The players aren't in this scene: show it to them first.");
        if (msg.on && turnIn(sc.name)) throw new Error("End the fight first, then the party can go on.");
        await travel.set(sc, !!msg.on, Number.isFinite(msg.v) ? msg.v : undefined);
        break;
      }
      case "travel-players": {
        requireDm(from);
        await travel.players(!!msg.on);
        break;
      }
      case "graves-set": {
        // The GM shows or hides the gravestones.
        requireDm(from);
        await refreshGraves({ on: !!msg.on });
        break;
      }
      case "cleanup-get": {
        requireDm(from);
        await sendCleanup(from);
        break;
      }
      case "cleanup-do": {
        // The GM ticked these and said yes: characters (by actor id), gravestones and bodies.
        requireDm(from);
        const ids = (k) => (Array.isArray(msg[k]) ? msg[k].map(String) : []);
        const text = await cleanUp({ dead: ids("dead"), living: ids("living"), graves: ids("graves"), bodies: ids("bodies") })
          .catch((e) => "That didn't work: " + pageError(e));
        await sendCleanup(from, text);
        break;
      }
      case "door-use": {
        // A player (or the DM) opens or closes a door; locked ones only for the DM.
        const key = String(msg.key || "");
        // A GM playing a character opens doors by that character's rules.
        const isDm = dms.has(from) && !possessed.has(from);
        if (!isDm && !actingSession(from)) break;
        if (!isDm && typeof msg.scene === "string" && msg.scene !== actingSession(from).scene) break; // the scene they just left
        const sc = isDm ? await stateOf(sceneOf(msg)) : stateNow(actingSession(from).scene);
        const d = sc.doors.get(key);
        if (!d || d.kind === 0) throw new Error("There is no door there.");
        if (!isDm) {
          // Players must stand near the door (and on its level).
          const s = actingSession(from);
          const at = s.at || s.position;
          if (!at || Math.hypot(at.x - d.x, at.z - d.z) > 2.5 || Math.abs((at.y || 0) - d.y) > 1.5) {
            send({ to: from, type: "away-notice", text: "You are too far away from the door." });
            break;
          }
        }
        if (d.lock && !isDm) {
          send({ to: from, type: "door-locked", key });
          break;
        }
        setDoor(sc, key, typeof msg.open === "boolean" ? msg.open : !sc.doorOpen.has(key));
        break;
      }
      case "use": {
        // A player pressed E inside a zone that has a WHEN ... USES trigger.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (typeof msg.scene === "string" && msg.scene !== s.scene) break;
        const sc = stateNow(s.scene);
        const inside = sc.zones.get(actorKey(from, s));
        if (!inside) break;
        const at = s.at || s.position || null;
        if (!at) break;
        const x = Number(at.x), z = Number(at.z);
        if (!Number.isFinite(x) || !Number.isFinite(z)) break;
        // One use per player every 0.7 s, and never while the same trigger still runs for them.
        if (Date.now() - (s.lastUse || 0) < 700) break;
        s.lastUse = Date.now();
        const who = whoOf(from, s);
        for (const t of sc.logic.triggers) {
          if (t.program.on !== "uses" || !inside.has(t.id)) continue;
          const runKey = t.id + "|" + from;
          if (usesRunning.has(runKey)) continue;
          usesRunning.add(runKey);
          fireTrigger(sc, t, actorKey(from, s), { ...who }, x, z)
            .catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`))
            .finally(() => usesRunning.delete(runKey));
        }
        break;
      }
      case "scene-again": {
        // A player missed a change: the whole scene once more.
        const s = actingSession(from);
        if (!s || !currentScene || !isLive(s.scene)) break;
        await flushScene(s.scene);
        await openScene(s.scene);
        send(loadSceneMessage(from, s.scene));
        await sendSceneState(from, stateNow(s.scene));
        break;
      }
      case "scene-reload": {
        // The scene anew for all players in it; the GM's own screen asks for it itself. Nothing in it changes.
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        if (!isLive(fileName)) break; // nobody is there
        await flushScene(fileName);
        const sc = await openScene(fileName);
        for (const id of [...sessions.keys()].filter((key) => isHere(key) && !sessions.get(key).extra && actingSession(key).scene === fileName)) {
          send({ ...loadSceneMessage(id, fileName), reload: true });
          send({ to: id, type: "looks", list: [...sessions].filter(([key]) => key !== id).map(([key, s]) => lookOf(key, s)) });
          await sendSceneState(id, sc);
          send(mixMessage(id));
        }
        break;
      }
      case "scene-load": {
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        await flushScene(fileName);
        outdated.get(fileName)?.delete(from);
        const scene = cleanScene(await foundry(F.loadScene, { fileName }));
        const logic = T.cleanLogic(await foundry(F.loadLogic, { fileName })).logic;
        send({ to: from, type: "scene", name: fileName, scene, logic });
        break;
      }
      case "scene-piece": {
        // A saved scene to lay into the open one (client dm_join.gd); nothing changes yet.
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        await flushScene(fileName);
        const scene = cleanScene(await foundry(F.loadScene, { fileName }));
        const logic = T.cleanLogic(await foundry(F.loadLogic, { fileName })).logic;
        const of = async (name) => (name ? await foundry(Joins.tokens, { sceneId: syncSceneId, name }) : []);
        const creatures = (await of(fileName)).filter((t) => !t.flags.body && !t.flags.spawned).map(({ name, x, z }) => ({ name, x, z }));
        const items = (await lootOf(fileName)).filter((l) => !l.doc).length;
        const taken = (await of(msg.into ? sceneFileName(msg.into) : "")).map((t) => t.name);
        send({ to: from, type: "scene-piece", name: fileName, scene, logic, creatures, items, taken });
        break;
      }
      case "time-get": {
        // Their game stood still when it last heard how far the music and the world's time are.
        send(mixMessage(from));
        if (clock.ready) send(clock.message(from));
        break;
      }
      case "scene-view": {
        // The scene a GM looks at: how it stands now goes to them, wherever the players are.
        requireDm(from);
        const name = sceneOf(msg);
        dms.get(from).view = name;
        if (name) await sendSceneState(from, await stateOf(name));
        else send({ to: from, type: "turn-state", active: false });
        await broadcastPositions();
        break;
      }
      case "scene-copy": {
        // Save as: the scene's creatures and items go along to the new name, in
        // place of what a replaced scene had. source "" = it was never saved.
        requireDm(from);
        const name = sceneFileName(msg.name);
        const source = msg.source ? sceneFileName(msg.source) : "";
        if (source === name) break;
        // What came with an added scene while this one had no name yet belongs to it already.
        const kept = source ? [] : ((await stateOf(name)).cleanLogic?.joins || []).map((j) => j.id);
        await joins.line;
        await foundry(async ({ sceneId, source, name, kept }) => {
          const scene = game.scenes.get(sceneId);
          if (!scene) throw new Error("The sync scene is missing in Foundry.");
          const of = (tag) => scene.tokens.filter((t) => t.flags?.foundry3d?.enemy && (t.flags.foundry3d.scene || "") === tag);
          const old = of(name).filter((t) => !kept.includes(t.flags.foundry3d.join)).map((t) => t.id);
          const copies = (source ? of(source) : []).filter((t) => !t.flags.foundry3d.body).map((t) => { // (a player's body lies in one scene)
            const o = t.toObject();
            delete o._id;
            o.flags.foundry3d.scene = name;
            return o;
          });
          if (old.length) await scene.deleteEmbeddedDocuments("Token", old).catch((e) => { if (old.some((id) => scene.tokens.get(id))) throw e; }); // (as in foundry.js enemyDelete)
          if (copies.length) await scene.createEmbeddedDocuments("Token", copies);
        }, { sceneId: syncSceneId, source, name, kept });
        const items = source ? await lootOf(source) : [];
        const list = await lootOf(name);
        list.splice(0, list.length, ...list.filter((l) => kept.includes(l.join)), ...items.filter((l) => !l.doc).map((l) => ({ ...l, id: String(nextLootId++) }))); // (what players put down is there only once)
        await lootChanged(name);
        await broadcastPositions();
        break;
      }
      case "scene-rename": {
        requireDm(from);
        await renameScene(sceneFileName(msg.name), sceneFileName(msg.to_name));
        break;
      }
      case "scene-delete": {
        requireDm(from);
        const fileName = sceneFileName(msg.name);
        if (isLive(fileName)) throw new Error("Players are in that scene. Show them another scene before deleting it.");
        await flushScene(fileName).catch(() => {}); // nothing may store it again afterwards
        await stopTurnMode(fileName); // a paused fight goes with it
        await foundry(F.deleteScene, { fileName });
        // Its creatures and items go with it.
        await foundry(F.enemyDelete, { sceneId: syncSceneId, ids: null, sceneTag: fileName });
        if (turnRules[fileName]) {
          delete turnRules[fileName];
          await foundry(Turns.rulesKept, { set: JSON.stringify(turnRules) });
        }
        states.delete(fileName);
        await placed.giveBack(fileName); // (what players put down is theirs)
        (await lootOf(fileName)).length = 0;
        for (const [id, g] of lootGone) if (g.scene === fileName) lootGone.delete(id);
        await lootChanged(fileName);
        try {
          fs.rmSync(path.join(localScenesDir, fileName + ".json"), { force: true });
        } catch (e) {
          console.warn("Deleted in Foundry, but the local copy stayed: " + e.message);
        }
        console.log("Scene deleted: " + fileName);
        send({ to: from, type: "scene-deleted", name: fileName });
        break;
      }
      case "attack": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        if (msg.area) {
          await startArea({ scene: s.scene, by: from, kind: "attack", itemId: String(msg.itemId || ""), msg, attacker: refOf(from, s), turnPlayer: turnOneOf(from) });
          break;
        }
        if (s.enemy && msg.targetUserId) {
          // A possessed enemy attacks a player the enemy way.
          const notes = [];
          const at = s.at || { x: 0, z: 0 };
          await enemyAttack(stateNow(s.scene), s.tokenId, s.character.name, { x: Math.round(at.x), z: Math.round(at.z) },
            String(msg.targetUserId || ""), notes, msg.light, from);
          if (notes.length) send({ to: from, type: "error", message: notes.join(" ") });
          break;
        }
        const target = await targetRef(s.scene, msg);
        await startAttack({
          scene: s.scene, by: from, itemId: String(msg.itemId || ""), light: msg.light, target,
          attacker: refOf(from, s),
          turnPlayer: turnOneOf(from),
          face: await facing(s.scene, refOf(from, s), target),
        });
        break;
      }
      case "abilities-get": {
        // What a character or creature the GM picked can do.
        requireDm(from);
        const ref = await targetRef(sceneOf(msg), { targetUserId: msg.userId, targetId: msg.id });
        send({ to: from, type: "abilities", userId: ref.userId || "", id: ref.enemy ? ref.tokenId : "", list: await foundry(F.abilities, ref) });
        break;
      }
      case "act": {
        // The GM has a character or creature do something to whoever they clicked.
        requireDm(from);
        const scene = sceneOf(msg);
        const by = msg.by && typeof msg.by === "object" ? msg.by : {};
        const attacker = await targetRef(scene, { targetUserId: by.userId, targetId: by.id });
        const [kind, ...rest] = String(msg.ability || "").split(":");
        const itemId = rest.join(":");
        if (attacker.enemy && kind !== "test" && waitsOutside(scene, attacker.tokenId)) throw new Error(attacker.name + OUTSIDE);
        const mine = turnOfRef(scene, attacker);
        const own = (await foundry(Buttons.kept, attacker))[String(msg.ability || "")];
        if (own?.s) {
          await startScript({ from, ref: attacker, scene, free: true, what: own.n || String(msg.name || "That ability"), script: own.s, key: String(msg.ability), msg });
          break;
        }
        if (msg.area && ["attack", "use"].includes(kind)) {
          await startArea({ scene, by: from, kind, itemId, msg, attacker, turnPlayer: mine || null, free: true });
          break;
        }
        const targets = await targetRefs(scene, msg.targets);
        if (kind === "test") {
          await payButton(mine, { ref: attacker, action: { kind, ability: itemId }, free: true }, () => withDice(F.rollAbility, { ...attacker, ability: itemId, light: null }));
        } else if (kind === "use") {
          await startUse({ scene, by: from, itemId, msg, attacker, targets, turnPlayer: mine || null, free: true });
        } else if (kind === "attack") {
          const lights = Array.isArray(msg.light) ? msg.light : [];
          const notes = [];
          for (const [i, target] of targets.entries()) {
            // The GM decides how often: a used up attack doesn't stop them.
            // One target out of reach doesn't stop the others.
            await startAttack({ scene, by: from, itemId, light: lights[i], attacker, target, face: await facing(scene, attacker, target),
              turnPlayer: mine || null, free: true }).catch((e) => notes.push(`${target.name}: ${pageError(e)}`));
          }
          if (notes.length) throw new Error(notes.join(" "));
        } else await sheetButton(from, attacker, { kind, id: itemId }, mine, true); // (a button of the module's own)
        break;
      }
      case "area-set": {
        // The GM gives something a character or creature can do its area for good, or takes it away.
        requireDm(from);
        const ref = await targetRef(sceneOf(msg), { targetUserId: msg.by?.userId, targetId: msg.by?.id });
        await foundry(F.setArea, { ...ref, ability: String(msg.ability || ""), area: areaOf(msg.area) || { none: true } });
        send({ to: from, type: "abilities", userId: ref.userId || "", id: ref.enemy ? ref.tokenId : "", list: await foundry(F.abilities, ref) });
        if (ref.userId) await sendSheets(ref.userId);
        break;
      }
      case "prompt-answer": {
        if (permits.has(Number(msg.id))) {
          requireDm(from);
          permits.answer(Number(msg.id), String(msg.choice || ""));
        } else if (bigPictures.has(Number(msg.id))) {
          requireDm(from);
          await bigPictures.answer(Number(msg.id), String(msg.choice || ""));
        } else if (newChars.has(Number(msg.id))) {
          requireDm(from);
          await newChars.answer(Number(msg.id), String(msg.choice || ""));
        } else if (Number(msg.id) < 0) await trades.answer(from, Number(msg.id), String(msg.choice || ""));
        else await flows.answer(from, Number(msg.id), Number(msg.step), String(msg.choice || ""));
        break;
      }
      case "flow-roll": {
        // The GM makes the rolls that somebody is waited for: one, or (without id) all of the scene.
        requireDm(from);
        const id = Number(msg.id) || 0;
        for (const f of flows.list()) if (id ? f.id === id : f.scene === sceneOf(msg)) await flows.push(f.id, from);
        break;
      }
      case "flow-hide": {
        // Whether the players see what is still to be rolled here.
        requireDm(from);
        flows.hide(Number(msg.id), msg.on === true);
        break;
      }
      case "rolls-hide": {
        // The same for all new rolls.
        requireDm(from);
        hideRolls = await foundry(F.rollsHidden, { hidden: msg.on === true });
        for (const id of dms.keys()) send({ to: id, type: "rolls-hidden", on: hideRolls });
        flows.hiddenChanged();
        break;
      }
      case "chat-say": {
        // Something typed: said to all or whispered (to: "" / "gm" / a user), or one of Foundry's commands.
        const list = (await foundry(Chat.people)).map((p) => ({ ...p, who: sessions.get(p.id)?.character.name || "" }));
        const what = Chat.parse(msg.text, String(msg.whom || ""), list, from);
        if (what.formula) await ownDice(from, Chat.roll, { ...what, ...actorRef(actingSession(from) || {}) }, what.show);
        else await foundry(Chat.say, { author: from, speaker: await speakerOf(from), ...what });
        break;
      }
      case "dice-roll": {
        await ownDice(from, Chat.roll, { ...Chat.dice(msg.formula), ...actorRef(actingSession(from) || {}) }, msg.show);
        break;
      }
      case "table-list": {
        await speakerOf(from);
        const parts = Bodies.parts(await foundry(Chat.tables, { userId: from }), MAX_MESSAGE);
        parts.forEach((list, i) => send({ to: from, type: "table-list", list, first: i === 0, last: i === parts.length - 1 }));
        break;
      }
      case "table-roll": {
        await ownDice(from, Chat.draw, { id: String(msg.id || ""), userId: from }, msg.show);
        break;
      }
      case "roll-hide": {
        // One roll that was made: in Foundry's chat as well.
        requireDm(from);
        const e = rollLog.get(String(msg.id || ""));
        if (!e) throw new Error("That roll is no longer in the log.");
        if (/^(say|bot)/.test(e.id)) onRoll({ ...e, to: msg.on === true ? gmIds() : null });
        else await foundry(F.rollShow, { id: e.id, hidden: msg.on === true });
        break;
      }
      case "flow-cancel": {
        // The GM calls off an attack (or another roll) that waits for somebody.
        requireDm(from);
        const flow = flows.cancel(Number(msg.id));
        if (!flow) break;
        if (!flow.refs.attacker) calledOff.add(flow.refs.target.key);
        const who = (flow.refs.attacker || flow.refs.target).name;
        flows.tell(flow, [{ who: "target", text: flow.refs.attacker ? `The GM called off ${who}'s attack.` : `The GM called off ${who}'s roll.`, good: true }]);
        break;
      }
      case "ping": {
        // Somebody points at a spot: everybody who has that scene on the screen sees it.
        const s = actingSession(from);
        const scene = s ? s.scene : dms.get(from)?.view;
        const at = [msg.x, msg.y, msg.z].map(Number);
        if (!scene || msg.scene !== scene || !at.every(Number.isFinite)) break;
        const { name: player, color } = await foundry(F.userInfo, { userId: from });
        // Whoever is played gives it their name, with the player's beside it. A GM's ping only says
        // GM while they play nobody. (id: a creature whose name is hidden stays unknown.)
        send({ to: "all", type: "ping", scene, x: at[0], y: at[1], z: at[2], color, userId: from, ...(s?.enemy ? { id: s.tokenId } : {}),
          name: s ? s.character.name : "GM", ...(dms.has(from) ? {} : { player }) });
        break;
      }
      case "torch": {
        // Takes the torch of whoever they play in the hand, or puts it away (any time, even off-turn).
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        await toggleTorch(from, s);
        break;
      }
      case "look-set": {
        // A player saved their look in the character editor (any time, even off-turn);
        // the GM playing a token ("Play as") saves the look of the character played.
        const pz = possessed.get(from);
        if (pz && pz.enemy) {
          const elook = cleanLook(msg.look);
          if (!elook) throw new Error("That look is damaged.");
          await foundry(F.enemySetLook, { sceneId: pz.sceneId, id: pz.tokenId, ...(await lookFor(pz.tokenId, elook, msg.look)) });
          await broadcastPositions();
          break;
        }
        const ownerId = pz ? pz.ownerId : from;
        const s = sessions.get(ownerId);
        if (!s) throw new Error("Join first.");
        const look = cleanLook(msg.look);
        if (!look) throw new Error("That look is damaged.");
        if (JSON.stringify(look) === JSON.stringify(s.look)) {
          send({ to: from, type: "look", ...lookOf(ownerId, s) }); // nothing changed: just confirm
          break;
        }
        await foundry(F.setLook, { actorId: s.actorId, look });
        s.look = look;
        send({ to: "all", type: "look", ...lookOf(ownerId, s) });
        break;
      }
      case "eye-set": {
        // Someone clicked a model's eyes in the character editor (y null = automatic again).
        if (!sessions.has(from) && !dms.has(from)) throw new Error("Join first.");
        const key = String(msg.key || "");
        const y = msg.y === null ? null : Number(msg.y);
        if (!EYE_KEY.test(key) || (y !== null && !Number.isFinite(y))) throw new Error("That eye height is damaged.");
        const run = (async () => {
          // A new eye height, when the list is full (or the key is too long), needs the GM's say-so.
          const all = { ...(await eyesOf()) };
          if (!dms.has(from) && y !== null && !(key in all) && (Object.keys(all).length >= EYES_ASK || key.length > 300)) {
            const name = (sessions.get(from) || {}).character?.name || "A player";
            if (!(await permits.need(`eyes ${from}`, {
              name,
              title: "More eye heights?",
              text: `${name} wants to add another eye height; ${Object.keys(all).length} are stored already. Allow it?`,
            }))) {
              send({ to: from, type: "error", message: "The GM didn't allow another eye height." });
              return;
            }
          }
          const inner = eyeLock.then(async () => {
            const all = { ...(await eyesOf()) };
            if (y === null) delete all[key];
            else all[key] = Math.round(y * 10000) / 10000;
            await foundry(F.saveEyes, { eyes: all });
            eyeHeights = Promise.resolve(all);
            send({ to: "all", type: "eyes", all: false, list: { [key]: y === null ? null : all[key] } });
          });
          eyeLock = inner.catch(() => {});
          await inner;
        })();
        run.catch((e) => send({ to: from, type: "error", message: e.message }));
        break;
      }
      case "death-seen": {
        // They saw the end of this character: joining again goes straight to what follows.
        const s = actingSession(from);
        if (s) await foundry(F.deathSeen, { ...actorRef(s), sceneId: syncSceneId });
        break;
      }
      case "sheet-get": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, actorRef(s)) });
        break;
      }
      case "item-read": {
        // What an item of theirs is, for the Character window.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const itemId = String(msg.itemId || "");
        const list = await foundry(Story.item, { ...actorRef(s), itemId, gm: dms.has(from), reader: from }).catch((e) => (console.warn("Could not read an item: " + pageError(e)), [])); // (used up a moment ago)
        await sendBlocks({ to: from, type: "item-text", itemId }, list);
        break;
      }
      case "about-get": {
        // Something in the world was clicked: what Foundry says about it (thing_card.gd).
        // who: { id } or { userId }, or { laid, scene }; nothing to say = an empty list.
        const gm = dms.has(from) && !possessed.has(from), who = msg.who || {};
        let what = null;
        if (who.laid !== undefined) {
          const seen = gm ? sceneOf({ scene: who.scene }) : actingSession(from)?.scene;
          const l = seen && (await lootOf(seen)).find((i) => i.id === String(who.laid));
          if (l) what = l.doc ? { doc: l.doc } : l.ref ? { item: l.ref } : null;
        } else if (who.userId) {
          const s = sessions.get(String(who.userId));
          if (s) what = { actorId: s.actorId };
        } else if (who.id && names.knows(String(who.id), creaturesOf(from))) what = { sceneId: syncSceneId, tokenId: String(who.id) };
        const list = what ? await foundry(Story.about, { ...what, gm, reader: from }).catch((e) => (console.warn("Could not read about something: " + pageError(e)), [])) : [];
        await sendBlocks({ to: from, type: "about", key: String(msg.key || "").slice(0, 300) }, list);
        break;
      }
      case "story-get": {
        // Who their character is, and their notes about it.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const r = await foundry(Story.read, { ...actorRef(s), gm: dms.has(from), reader: from });
        const of = s.enemy ? "t:" + s.tokenId : "a:" + s.actorId;
        await sendBlocks({ to: from, type: "story", of, who: r.who, notes: r.notes, rich: !!r.list, fixed: !!r.fixed }, r.list || []);
        break;
      }
      case "story-set": {
        // of: whose it is. They may be in another character by now, so it is kept apart from the one they play.
        const [, what, id] = /^([at]):(\w+)$/.exec(String(msg.of || "")) || [];
        const answer = { to: from, type: "story-saved", of: msg.of, field: msg.field, n: msg.n };
        try {
          if (!what || !["who", "notes"].includes(msg.field)) throw new Error("There is nothing to save there.");
          const ref = what === "t" ? { sceneId: syncSceneId, tokenId: id } : { actorId: id };
          const base = Array.isArray(msg.base) ? msg.base.map(String) : [];
          const done = await foundry(Story.write, { ...ref, userId: from, field: msg.field, text: String(msg.text ?? ""), base, flat: !!msg.flat });
          send(done ? answer : { ...answer, clash: true }); // clash: somebody else changed it meanwhile
        } catch (e) {
          send({ ...answer, error: pageError(e) });
        }
        break;
      }
      case "sheet-action": {
        // A button on the character sheet (or the hotbar). Locked off-turn.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const a = msg.action && typeof msg.action === "object" ? msg.action : {};
        if (!mayAct(from) && !anytimeKinds().includes(String(a.kind))) throw new Error("Wait for your turn.");
        if (useKinds().includes(String(a.kind)) && gameSystem.can.includes("use")) {
          if (msg.area) {
            await startArea({ scene: s.scene, by: from, kind: "use", itemId: String(a.itemId || ""), msg, attacker: refOf(from, s), turnPlayer: turnOneOf(from) });
            send({ to: from, type: "sheet-result", text: "" });
            break;
          }
          // A scroll, a feat or an item, on whoever they picked (or nobody).
          await startUse({ scene: s.scene, by: from, itemId: String(a.itemId || ""), msg, attacker: refOf(from, s), targets: await targetRefs(s.scene, msg.targets),
            turnPlayer: turnOneOf(from) });
          send({ to: from, type: "sheet-result", text: "" });
          break;
        }
        const result = await sheetButton(from, refOf(from, s), a, turnOneOf(from));
        const secret = hideRolls && !dms.has(from) && result.rolled;
        send({ to: from, type: "sheet-result", text: secret ? "Only the GM sees this roll." : result.text });
        break;
      }
      case "turn-start": {
        requireDm(from);
        await startTurnMode(sceneOf(msg), "DM", await fightersOf(sceneOf(msg), msg.members));
        break;
      }
      case "turn-members": {
        // The GM puts characters in the fight or takes them out, also while it runs.
        requireDm(from);
        const scene = sceneOf(msg);
        await changeFighters(scene, await fightersOf(scene, msg.add), await fightersOf(scene, msg.remove, true));
        break;
      }
      case "turn-rules-get": {
        requireDm(from);
        dms.get(from).turnRules = sceneOf(msg);
        send(await turnRulesMessage(from, sceneOf(msg)));
        break;
      }
      case "turn-rules-set": {
        // The GM changes what characters or creatures have in a turn: everywhere, in this scene, or in this fight.
        requireDm(from);
        const scene = sceneOf(msg), key = String(msg.key || ""), value = String(msg.value ?? "").trim().slice(0, 40);
        const where = msg.where === "fight" ? null : msg.where === "scene" ? scene : "*";
        if (!["character", "creature"].includes(msg.kind) || !/^[\w-]{1,40}$/.test(key) || (where !== "*" && !scene)) break;
        if (!Turns.readable(value)) {
          send(await turnRulesMessage(from, scene)); // (the field shows what counts)
          throw new Error(`"${value}" can't be read. Write a number, +2, -2, x2 or: no limit.`);
        }
        const fight = fights.get(scene);
        if (!where && !fight) throw new Error("There is no fight in this scene any more.");
        const all = where ? (turnRules[where] ??= {}) : (fight.rules ??= {});
        const one = (all[msg.kind] ??= {});
        if (value) one[key] = value;
        else delete one[key];
        if (where) await foundry(Turns.rulesKept, { set: JSON.stringify(turnRules) });
        for (const turn of fights.values()) if (await readBudget(turn)) broadcastTurn(turn.scene);
        for (const [gm, d] of dms) if (d.turnRules !== undefined) send(await turnRulesMessage(gm, d.turnRules));
        break;
      }
      case "initiative-mode": {
        // Counts from the next fight on.
        requireDm(from);
        initiative = await foundry(F.initiativeMode, { mode: msg.mode === "individual" ? "individual" : "party" });
        for (const id of dms.keys()) {
          send({ to: id, ...systemMessage() });
        }
        break;
      }
      case "turn-stop": {
        requireDm(from);
        await stopTurnMode(sceneOf(msg));
        break;
      }
      case "turn-next": {
        // The DM moves on at any time (also ends enemies' turns).
        requireDm(from);
        const rolling = turnIn(sceneOf(msg));
        if (rolling?.roll && !rolling.current) for (const f of [...rolling.asking]) await flows.push(f.id, from); // on past the initiative: the GM rolls it
        else {
          const saw = Number(msg.turnId) || 0; // (Done pressed twice ends one turn, not two)
          if (rolling && saw) await rollsDone(rolling, from);
          await nextTurn(sceneOf(msg), null, null, saw);
        }
        break;
      }
      case "turn-act": {
        // The GM lets somebody act now; whoever's turn it is waits. free: without the limits of a turn.
        requireDm(from);
        await actNow(sceneOf(msg), msg.who, !!msg.free, from);
        break;
      }
      case "turn-left": {
        // The GM sets how far whoever has the turn can still go: left (metres), or without a limit (off true / false).
        requireDm(from);
        const turn = turnIn(sceneOf(msg)), one = turn?.player || turn?.enemy;
        if (!one || (msg.turnId && Number(msg.turnId) !== turn.turnId)) break;
        if (typeof msg.off === "boolean") one.noLimit = msg.off;
        else {
          const left = Number(msg.left) / Systems.METRES;
          if (!(left >= 0)) throw new Error("Write how many metres they have left.");
          one.noLimit = false;
          if (one.base >= NO_LIMIT) one.fixed = one.moved + left;
          else one.adjust = one.moved + left - one.base * moveFactor(turn);
        }
        limitTurn(turn);
        broadcastTurn(turn.scene);
        break;
      }
      case "turn-speed": {
        // Which of their ways to move they use (walk, fly): a player on their own turn, the GM for anybody's.
        const s = actingSession(from), mount = ownTurnMount(from), gm = dms.has(from);
        const turn = turnIn(gm ? sceneOf(msg) : s?.scene), one = turn?.player || turn?.enemy;
        if (!one || !(gm || (mount ? maySteer(from, mount) : mayAct(from)))) throw new Error("Wait for your turn.");
        if (!one.speeds?.some((v) => v.id === String(msg.id))) break;
        one.speed = String(msg.id);
        await readBudget(turn);
        broadcastTurn(turn.scene);
        break;
      }
      case "own-turn": {
        // The GM gives creatures their own turn in fights (a mount, a follower), or not. In a fight that is on at once.
        requireDm(from);
        const scene = sceneOf(msg), ids = (Array.isArray(msg.ids) ? msg.ids : []).map(String);
        await foundry(F.setTick, { sceneId: syncSceneId, ids, key: "ownTurn", on: !!msg.on });
        const alive = (await shownEnemies(scene)).filter((e) => ids.includes(e.id) && !e.dead).map((e) => e.id);
        const turn = fights.get(scene), inIt = (id) => turn.order.some((o) => o.tokenId === id);
        if (turn) {
          const add = msg.on ? alive.filter((id) => !inIt(id)) : [];
          const out = msg.on ? [] : ids.filter((id) => inIt(id) && riders.driverOf(stateNow(scene), id)); // it goes with its rider again
          if (add.length || out.length) await changeFighters(scene, add, out);
          if (turnIn(scene)?.current && (await readBudget(turn))) broadcastTurn(scene);
        }
        await broadcastPositions();
        break;
      }
      case "lively-set": {
        // Creatures breathe and walk as a whole, or not (kind: all of their kinds).
        requireDm(from);
        await foundry(F.setLively, { sceneId: syncSceneId, ids: (Array.isArray(msg.ids) ? msg.ids : []).map(String), kind: !!msg.kind, on: !!msg.on });
        await broadcastPositions();
        break;
      }
      case "easy-ground": {
        // Difficult ground is nothing to them (flying, swimming ...), or it is again.
        requireDm(from);
        const tokenId = tokenOf(msg.who);
        if (!tokenId) break;
        await foundry(F.setTick, { sceneId: syncSceneId, ids: [tokenId], key: "easy", on: !!msg.on });
        await broadcastPositions();
        break;
      }
      case "turn-order": {
        // The GM moves an entry of the order up or down, gives one more turn a round (again) or takes a turn out (drop).
        requireDm(from);
        await changeOrder(sceneOf(msg), String(msg.entry || ""), String(msg.how || ""));
        break;
      }
      case "turn-end": {
        // A player ends their own turn (or the GM the turn of what they play). turnId: which one they saw.
        const p = possessed.get(from);
        const mount = ownTurnMount(from);
        const turn = mount ? turnIn(actingSession(from).scene) : turnOf(from);
        const saw = Number(msg.turnId) || 0;
        if (turn?.current && saw && saw !== turn.turnId) break; // over already
        if (mount && turn?.enemy?.id === mount.id) { // whoever drives ends the mount's turn
          await nextTurn(turn.scene, null, mount.id, saw);
          break;
        }
        if (p && p.enemy) {
          if (!turn || !turn.enemy || turn.enemy.id !== p.tokenId) throw new Error("It isn't your turn.");
          await nextTurn(turn.scene, null, p.tokenId, saw);
          break;
        }
        const uid = p ? p.ownerId : from;
        if (!turn || !turn.player || turn.player.userId !== uid) throw new Error("It isn't your turn.");
        await nextTurn(turn.scene, uid, null, saw);
        break;
      }
      case "here":
        // Hearing from them is enough: they are back. Unless they joined with a rules bot before this one.
        if (ready && !sessions.has(from) && !dms.has(from) && !making.has(from)) send({ to: from, type: "started", boot: BOOT });
        break;
      case "turn-reset": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (s.enemy) throw new Error("An enemy's turn can't be reset.");
        const uid = s.ownerId || from; // whose character it is
        const start = await withTurnLock(async () => {
          const turn = turnIn(s.scene);
          if (!turn || !turn.player || turn.player.userId !== uid) throw new Error("It isn't your turn.");
          const p = turn.player;
          endScripts(playerRef(uid));
          await lootOf(s.scene); // (what Foundry didn't answer about is in their turn's list by then)
          // Their character: HP, items, everything as at the start of the turn.
          await tradesBack(p);
          await foundry(F.actorRestore, { actorId: s.actorId, snap: p.snap, story: true });
          // Enemies whose HP changed this turn get it back.
          const r = await foundry(F.getPositions, { sceneId: syncSceneId, tokens: [], sceneTag: s.scene });
          for (const e of r.enemies) {
            if (e.id in p.enemyHp && e.hp !== p.enemyHp[e.id]) {
              await foundry(F.enemySetHp, { sceneId: syncSceneId, id: e.id, hp: p.enemyHp[e.id] });
            }
          }
          // Back to where they stood.
          pendingMoves.delete(from);
          pendingMoves.delete(uid);
          await ridesBack(stateNow(s.scene), playerKey(uid), p);
          await foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, x: p.start.x, z: p.start.z, y: p.start.y });
          p.used = [];
          Object.assign(p, { moved: 0, extra: 0, parts: [], seen: null });
          await readBudget(turn); // (what they did may have changed how far they get)
          for (const g of p.given.splice(0)) await foundry(Turns.fade, { refs: [g.ref], ids: [g.id] }); // what they used on somebody's turns
          // Items picked up this turn go back on the floor (the restore took them away again).
          const back = new Set();
          for (const { l, scene } of p.lootTaken || []) {
            const items = await lootOf(scene);
            items.push(l);
            back.add(scene);
          }
          p.lootTaken = [];
          for (const scene of await placed.back(p)) back.add(scene);
          for (const scene of back) await lootChanged(scene);
          for (const t of p.bodyTaken.splice(0)) await foundry(Bodies.putBack, { sceneId: syncSceneId, ...t });
          for (const f of flows.list()) {
            if (f.refs.attacker?.userId === uid && f.extra.turnId === turn.turnId) {
              f.later = null;
              flows.cancel(f.id);
            }
          }
          // Attacks of this turn are undone already: the DM can't undo them again.
          for (const [id, a] of [...attackLog]) {
            if (a.userId !== uid || a.turnId !== turn.turnId) continue;
            attackLog.delete(id);
            // Other players this turn hurt or healed.
            for (const { target, damage } of a.changes) {
              if (!target.userId || target.userId === uid) continue;
              await foundry(F.actorAdjustHp, { actorId: target.actorId, delta: damage });
              await sendSheets(target.userId);
            }
            for (const f of flows.list()) if (f.after === a.flowId) flows.cancel(f.id);
          }
          await foundry(
            async ({ text }) => { await ChatMessage.create({ content: `<p>${text}</p>` }); },
            { text: `${s.character.name} reset their turn.` }
          );
          return p.start;
        });
        jumped(uid, start, !!riders.vehicleOf(stateNow(s.scene), playerKey(uid)));
        await pullsBack(stateNow(s.scene), playerKey(uid), turnIn(s.scene)?.player).catch((e) => console.warn("Could not hook it up again: " + e.message));
        zoneUpdate(stateNow(s.scene), playerKey(uid), start.x, start.z, start.y || 0, null);
        send({ to: "all", type: "teleport", scene: s.scene, userId: uid, x: start.x, z: start.z, y: start.y || 0 });
        send({ to: from, type: "turn-reset", x: start.x, z: start.z, y: start.y || 0 });
        broadcastTurn(s.scene);
        await broadcastPositions();
        break;
      }

      case "possess": {
        // "Play as": the GM takes over one token of the scene they view (an enemy or
        // a joined player's character) and plays it by the usual rules.
        requireDm(from);
        // A player character is picked by its player (the GM client knows them by user id).
        const byUser = sessions.get(String(msg.userId || ""));
        const tokenId = byUser ? byUser.tokenId : String(msg.tokenId || "");
        const fileName = byUser ? byUser.scene : sceneOf(msg);
        if (!fileName) throw new Error("Give the scene a name first.");
        await flushMoves(); // a token played until now keeps its last steps
        await stayHere(tokenId);
        await flushScene(fileName).catch(() => {}); // the GM fetches the scene as players have it
        const sc = await stateOf(fileName);
        const scenePath = await foundry(F.scenePath, { fileName });
        possessed.delete(from);
        const [ownerId, owner] = sessionByToken(tokenId);
        let p;
        if (owner) p = playedCharacter(ownerId, owner);
        else {
          const e = (await shownEnemies(fileName)).find((en) => en.id === tokenId);
          if (!e) throw new Error("That character isn't in this scene.");
          if (e.dead) throw new Error(e.name + " is dead.");
          p = await playedCreature(e, fileName);
        }
        possessed.set(from, p);
        console.log("DM plays as " + p.character.name);
        send({
          to: from, type: "possessed", tokenId, enemy: p.enemy, ownerId: p.ownerId || "",
          character: p.character, position: p.at || { x: 0, z: 0, y: 0 }, rot: p.rot || 0,
          vision: p.vision, light: p.light, look: p.look, model: p.model, kind: p.kind,
          hotbar: "actor_" + p.actorId,
          // The scene as players get it: the GM's client shows it while playing (not the GM's working copy).
          scene: fileName, scenePath, sceneVersion: String(sc.version || Date.now()),
          warning: playerIn(ownerId, tokenId) ? `${p.character.name}'s player is in the game too: both of you control this character.` : "",
        });
        await sendSceneState(from, sc);
        flows.refresh(); // its questions come to the GM now
        tellNames(from);
        broadcastPositions();
        break;
      }
      case "player-remove": {
        // The GM takes a disconnected player's character out of the scene. Foundry keeps
        // its data; it comes back when the player rejoins.
        requireDm(from);
        const uid = String(msg.userId || "");
        const s = sessions.get(uid);
        if (!s) throw new Error("That character isn't in the game.");
        const dead = await foundry(Bodies.removeBody, { actorId: s.actorId });
        if (!s.extra && !s.away) {
          if (!dead) throw new Error("That player joined with this character and is connected: only a disconnected player's character, a further one or a dead one can be removed.");
          await broadcastPositions(); // the player looks on; only the body goes
          break;
        }
        await leaveScene(uid, "That character was removed.", false);
        await refreshParties();
        break;
      }
      case "char-owners": {
        // Selection, "Give to player": whose a character or creature is, and changing it (player, on).
        // It is Foundry's own ownership of the actor.
        requireDm(from);
        const ref = await targetRef(sceneOf(msg), { targetUserId: msg.userId, targetId: msg.id });
        const player = String(msg.player || "");
        const key = ref.userId || "";
        const r = await foundry(F.charOwners, { sceneId: syncSceneId, actorId: ref.enemy ? "" : ref.actorId, tokenId: ref.tokenId || "", userId: player, on: !!msg.on, character: characterNow(player) });
        send({ to: from, type: "char-owners", userId: key, id: ref.enemy ? ref.tokenId : "", list: r.list });
        if (!player) break;
        if (msg.on && ref.enemy) await followAnew(ref.tokenId, player);
        const who = r.list.find((u) => u.id === player)?.name || "?";
        const note = msg.on ? `${ref.name} now belongs to ${who} too.` : `${ref.name} no longer belongs to ${who}.`;
        console.log(note);
        send({ to: from, type: "away-notice", text: note });
        const main = sessions.get(player);
        if (!msg.on && main && !main.extra && !ref.enemy && main.actorId === ref.actorId) {
          // The one they joined with: it stays where it is, and they go on with another of theirs.
          await flushMoves();
          const there = isHere(player);
          rekey(player, main.actorId);
          if (there) await goOn(player);
        }
        await refreshParties();
        if (isHere(player)) send({ to: player, type: "away-notice", text: msg.on ? `${ref.name} is now yours to play.` : `${ref.name} is no longer yours.` });
        await broadcastPositions();
        flows.refresh();
        break;
      }
      case "char-play": {
        // The player's bar (or the Characters window): go into another of their characters.
        // near: a free spot beside them, for one that isn't in the scene yet.
        if (dms.has(from)) throw new Error("The GM plays characters with Play as.");
        await needMaking(from);
        if (making.has(from)) {
          const one = (await charactersFor(from)).owned.find((o) => o.actorId === String(msg.actorId || ""));
          if (!one) throw new Error("That character isn't yours.");
          if (one.by) throw new Error(`Another player is in ${one.name}. Pick another character, or make a new one.`);
          await enterWorld(from, async () => {
            await foundry(F.assignCharacter, { userId: from, id: one.actorId });
            return { id: one.actorId };
          });
          break;
        }
        const n = msg.near && typeof msg.near === "object" ? { x: Number(msg.near.x), z: Number(msg.near.z), y: Math.max(0, Number(msg.near.y) || 0) } : null;
        const c = await playCharacter(from, { actorId: String(msg.actorId || ""), tokenId: String(msg.tokenId || "") },
          n && Number.isFinite(n.x) && Number.isFinite(n.z) ? n : null);
        send({ to: from, type: "char-result", text: `You now play ${c.name}.` });
        break;
      }
      case "ride-on":
      case "ride-off": {
        // E at a vehicle or mount: get on (the first one on it drives), or off, to { x, z, y } beside it.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (!mayMove(from)) throw new Error("Wait for your turn.");
        const sc = stateNow(s.scene), key = actorKey(from, s);
        await flushMoves();
        if (msg.type === "ride-on") {
          const id = String(msg.id || ""), b = sc.beings.get(id), at = b && behave.where(b), me = s.at || s.position;
          if (!at) throw new Error("It isn't here any more.");
          if (me && Math.hypot(at.x - me.x, at.z - me.z) > 6) throw new Error("It is too far away.");
          const free = !riders.check(sc, id, key).keys.length;
          const turn = turnOneOf(from);
          const unpay = await pay(turn, { scene: s.scene, ref: refOf(from, s), what: "use", itemId: "" });
          try {
            await placeBeing(sc, key, at);
            if (turn?.rode && !turn.rode.has(id)) turn.rode.set(id, { ...at, rot: b.rot || 0 }); // (Reset turn: it goes back there)
            if (free) await stayHere(id);
            const pulls = riders.hauls(sc, key);
            if (pulls) riders.unhook(sc, pulls.id); // (its reins, or its own seat, take the hands)
            riders.getOn(sc, id, key);
          } catch (e) { unpay?.(); throw e; }
          if (unpay) await tellPaid(turn, s.scene);
        } else {
          const v = riders.getOff(sc, key);
          if (!v) break;
          const x = Number(msg.x), z = Number(msg.z), y = Number(msg.y) || 0, at = v.at || s.at || s.position;
          const good = Number.isFinite(x) && Number.isFinite(z) && Math.hypot(x - at.x, z - at.z) < 6;
          await placeBeing(sc, key, good ? { x, z, y } : at);
        }
        riders.tick(sc);
        await ridesChanged(sc);
        break;
      }
      case "ride-set": {
        // What kind of vehicle or mount creatures are (change: riders.js clean), or everybody gets off (empty).
        // The GM for any, players for their own.
        const sc = await stateOf(dms.has(from) ? sceneOf(msg) : actingSession(from)?.scene || shownName());
        await shownEnemies(sc.name);
        const ids = (Array.isArray(msg.ids) ? msg.ids : []).map(String).filter((o) => sc.beings.has(o));
        if (!ids.every((id) => dms.has(from) || sc.beings.get(id).owners.includes(from))) requireDm(from);
        for (const id of ids) {
          if (msg.empty) for (const k of [...(riders.get(sc, id)?.keys || [])]) riders.getOff(sc, k);
          else {
            const v = riders.get(sc, id);
            await foundry(F.setRide, { sceneId: syncSceneId, list: [{ id, ride: Riders.clean(msg.change, v && { m: v.m, r: v.r, n: v.n, s: v.s, h: v.h, f: v.f, c: v.c }) }] });
          }
        }
        await ridesChanged(sc);
        break;
      }
      case "seat-set": {
        // How they sit on what they ride: at = [right, up, back, turn].
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        riders.setSeat(stateNow(s.scene), actorKey(from, s), msg.at);
        await broadcastPositions();
        break;
      }
      case "haul-set": {
        await haulSet(from, msg);
        break;
      }
      case "party-order": {
        // A player tells their characters: follow, stay, go (each its own way) or give (to another player).
        if (!isHere(from)) throw new Error("Join first.");
        await partyOrder(from, msg);
        break;
      }
      case "unpossess": {
        requireDm(from);
        await flushMoves(); // the last steps land before the GM lets go
        endPossession(from, "");
        break;
      }
      case "char-options": {
        // The "Characters" window (players) or the Content panel's New NPC (GM).
        const npc = !!msg.npc;
        if (npc) requireDm(from);
        else if (!dms.has(from)) await needMaking(from);
        const r = await foundry(F.charOptions, { userId: from, rules: characterRules(), npc });
        if (!npc && isHere(from)) {
          await refreshParties();
          r.owned = partyOf(from);
        } else if (!npc && making.has(from)) {
          await refreshParties();
          const c = await charactersFor(from);
          Object.assign(r, c);
          if (making.has(from)) making.get(from).told = JSON.stringify(c);
        }
        if (!npc) {
          r.roll = await foundry(F.charShow, { userId: from }); // the one they can still take
          r.rolled = r.roll?.id || "";
          if (r.roll) rolled.set(from, r.roll.id);
          const { old: _old, ...own } = await newChars.rules(from);
          r.rules = own;
        }
        send({ to: from, type: "char-options", ...r });
        break;
      }
      case "char-new": {
        if (dms.has(from)) throw new Error("The GM makes NPCs in the Content panel (Creatures).");
        const name = cleanText(msg.name, 60);
        await needMaking(from);
        await newChars.need(from);
        if (!newChars.mayAgain(from) && (await foundry(F.charShow, { userId: from }))) throw new Error("Your roll stands: play that one.");
        await enterNew(from, (assign) => foundry(F.charCreate, {
          userId: from, name, type: String(msg.actorType || ""),
          rules: characterRules(), npc: false, assign,
        }));
        break;
      }
      case "char-roll": {
        // A character from the system's own generator, drawn from the choices in msg.pool
        // (none given = all there are). The player sees it first: char-keep plays it.
        if (dms.has(from)) throw new Error("Players roll characters.");
        await needMaking(from);
        await newChars.need(from);
        const before = await foundry(F.charShow, { userId: from });
        if (before && !newChars.mayAgain(from)) throw new Error("Your roll stands. Only the GM can let you roll again.");
        const rules = characterRules();
        const want = (Array.isArray(msg.pool) ? msg.pool : []).map(String);
        const roll = await lockedChar(async () => {
          const { builder } = await foundry(F.charOptions, { userId: from, rules, npc: false });
          const pool = (builder?.choices || []).filter((c) => want.length === 0 || want.includes(c.id));
          if (pool.length === 0) throw new Error("There is nothing to draw from.");
          const pick = pool[Math.floor(Math.random() * pool.length)];
          const draft = from + " " + crypto.randomUUID();
          const made = await foundry(F.charCreate, { userId: from, name: "", type: String(msg.actorType || ""), choice: pick.id, rules, npc: false, draft, what: pick.name });
          await foundry(F.charDrop, { userId: from, keep: draft }); // the roll before this one
          return { ...(await foundry(F.charShow, { userId: from })), note: made.note };
        });
        if (before) await newChars.rolledAgain(from);
        if (!isHere(from) && !making.has(from)) {
          dropRolls(from); // left while it was rolled
          break;
        }
        rolled.set(from, roll.id);
        send({ ...roll, to: from, type: "char-rolled" });
        await newChars.tell(from);
        break;
      }
      case "char-keep": {
        const id = String(msg.id || "");
        if (!id || rolled.get(from) !== id) throw new Error("That roll is gone. Roll again.");
        await enterNew(from, (assign) => foundry(F.charKeep, { userId: from, id, name: cleanText(msg.name, 60), assign }));
        rolled.delete(from);
        break;
      }
      case "char-ask": {
        // They have read what a new character does to the one they play, and want it: the GM says.
        if (dms.has(from) || !isHere(from)) break;
        await newChars.ask(from);
        break;
      }
      case "gameplay-get":
      case "gameplay-set": {
        // Settings > Gameplay: { set: { newCharacter, rerolls } or null (the usual) } or { player, on } (one more roll).
        requireDm(from);
        // Also { switches: { id: on or a number } }: those of the game system's rules.
        await newChars.gm(from, msg.type === "gameplay-set" ? { ...msg, switches: isRecord(msg.switches) ? msg.switches : undefined } : {});
        if (msg.type === "gameplay-set") await bigPictures.gm(from, msg.set);
        if (msg.type === "gameplay-set" && (msg.set === null || msg.set?.reach !== undefined)) await looksChanged(); // (how far they reach comes along)
        if (msg.switches || msg.set === null) for (const key of sessions.keys()) await sendSheets(key);
        break;
      }
      case "pictures-forget": {
        requireDm(from);
        await bigPictures.gm(from, { resetPictures: true });
        break;
      }
      case "picture-big": {
        const path = String(msg.path || "");
        const bytes = Number(msg.bytes) || 0;
        await bigPictures.report(from, path, bytes);
        break;
      }
      case "npc-new": {
        // A non-monster NPC (friendly or neutral) for the GM to place and dress.
        requireDm(from);
        const name = cleanText(msg.name, 60);
        if (!name) throw new Error("Give the NPC a name.");
        const r = await contentLocked(() => foundry(F.charCreate, {
          userId: from, name, type: String(msg.actorType || ""), rules: characterRules(), npc: true,
          attitude: ["neutral", "enemy"].includes(msg.attitude) ? msg.attitude : "friendly",
        }));
        send({ to: from, type: "npc-created", item: { src: r.src, id: r.id, name: r.name, type: r.type } });
        break;
      }
      case "object-ride": {
        // Objects of the scene become vehicles: a creature that looks the same (client dm_object_ride.gd).
        requireDm(from);
        const scene = sceneOf(msg), rules = characterRules(), all = { ...rules.default, ...rules[gameSystem.id] };
        const objects = (Array.isArray(msg.objects) ? msg.objects : []).filter((o) => o && cleanLook(o.look)?.obj && [o.x, o.y, o.z].every(Number.isFinite));
        if (!scene) throw new Error("Save the scene first: animals and vehicles belong to a saved scene.");
        if (!objects.length) throw new Error("Those objects can't be vehicles.");
        const list = [], r2 = (v) => Math.round(v * 100) / 100;
        for (const o of objects) {
          const name = cleanText(o.name, 60) || "Vehicle";
          const a = await contentLocked(() => foundry(F.charCreate, { userId: from, name, type: all.companions?.vehicleType || all.npcType || "", rules, npc: true, attitude: "neutral" }));
          list.push({ type: "actor:" + a.id, name, known: true, attitude: "neutral", x: r2(o.x), z: r2(o.z), y: Math.max(0, r2(o.y)), rot: r2(Number(o.rot) || 0), scene,
            ...bodyLook(cleanLook(o.look)), h: undefined, model: "", ride: Riders.clean({ m: "self", r: 1 }) });
        }
        send({ to: from, type: "object-rode", scene, ids: await placeEnemies(list), objects: objects.map((o) => o.u) });
        break;
      }
      case "enemy-types": {
        requireDm(from);
        send({
          to: from,
          type: "enemy-types",
          types: Object.entries(ENEMY_TYPES).map(([id, t]) => ({ id, name: t.name })),
        });
        break;
      }
      case "enemy-place": {
        requireDm(from);
        const ids = await placeFor(msg.enemies, sceneOf(msg));
        send({ to: from, type: "enemy-placed", ids }); // the DM's New NPC opens the new one
        break;
      }
      case "fill-info": {
        // The GM's window "Fill the scene": the party's strength, and what there is to draw from.
        requireDm(from);
        await fillInfo(from, sceneOf(msg));
        break;
      }
      case "fill-suggest": {
        requireDm(from);
        send({ to: from, type: "fill-list", ask: msg.ask, ...await fillSuggest(msg) });
        break;
      }
      case "fill-one": {
        // Something picked in the Library: { ref } or the id of one of the game's own creatures.
        requireDm(from);
        const of = msg.of === "Actor" ? "Actor" : "Item", kind = String(msg.kind || "");
        let ref = cleanRef(msg.ref);
        if (of === "Actor" && ENEMY_TYPES[kind]) {
          await contentLocked(() => foundry(F.kindActors, { types: { [kind]: ENEMY_TYPES[kind] }, rules: characterRules() }));
          ref = { src: "world", id: (await foundry(Looks.read, { kinds: [kind] }))[0].actorId };
        }
        if (!ref) throw new Error("Pick something in the Library first.");
        send({ to: from, type: "fill-list", ask: msg.ask, add: true, list: [await fill("one", { ref, of })], note: "" });
        break;
      }
      case "fill-place": {
        requireDm(from);
        await fillPlace(from, msg);
        break;
      }
      case "shop-get": {
        requireDm(from);
        await tellGmShop(from, String(msg.id || ""));
        break;
      }
      case "shop-set": {
        // The GM changed a shop: its prices, and everything it has.
        requireDm(from);
        const id = String(msg.id || "");
        const items = (Array.isArray(msg.stock) ? msg.stock : []).filter(isRecord).map((l) => ({ k: Number(l.k) || 0, ...(l.id ? { id: String(l.id), was: Number(l.was) || 1 } : {}), ref: cleanRef(l.ref), name: cleanText(l.name, 200) || "Item",
          n: Math.max(1, Math.round(Number(l.n) || 1)), price: l.price === null || l.price === undefined ? null : Math.max(0, Number(l.price) || 0) }));
        const run = bodyLock.then(() => fill("stock", { sceneId: syncSceneId, id, items, shop: cleanShop(msg.shop), save: String(msg.save || ""), gone: (Array.isArray(msg.gone) ? msg.gone : []).map(String) }));
        bodyLock = run.catch(() => {});
        await run;
        await broadcastPositions();
        await tellGmShop(from, id);
        for (const [to, at] of [...shoppers]) if (at === id) await tellShop(to, id);
        break;
      }
      case "cargo-look": {
        // What the vehicle or animal beside them carries.
        await tellCargo(from, String(msg.id || ""));
        break;
      }
      case "cargo-move": {
        // { id, way: "in" or "out", item or money, n }
        await cargoMove(from, msg);
        break;
      }
      case "cargo-close": {
        carriers.delete(from);
        break;
      }
      case "shop-look": {
        // E at somebody who sells what they carry.
        atShop(from, String(msg.id || ""));
        await tellShop(from, String(msg.id || ""));
        break;
      }
      case "shop-deal": {
        await shopDeal(from, msg);
        break;
      }
      case "shop-close": {
        shoppers.delete(from);
        break;
      }
      case "content-list": {
        // The DM's content browser: items or creatures from the world and the compendiums.
        requireDm(from);
        const kind = msg.kind === "enemies" ? "enemies" : "items";
        const source = ["world", "packs"].includes(msg.source) ? msg.source : "all";
        const r = await foundry(F.listContent, { kind, query: String(msg.query || ""), source, rules: characterRules() });
        const parts = Bodies.parts(r.list, MAX_MESSAGE);
        parts.forEach((list, i) => send({ to: from, type: "content-list", for: String(msg.for || ""), ...(i ? { kind } : r), list, first: i === 0, last: i === parts.length - 1 }));
        break;
      }
      case "item-create": {
        requireDm(from);
        const name = cleanText(msg.name, 60);
        if (!name) throw new Error("Give the item a name.");
        const item = await contentLocked(() => foundry(F.createItem, { name, type: String(msg.itemType || ""), description: cleanText(msg.description, 2000, true) }));
        send({ to: from, type: "content-created", item });
        break;
      }
      case "item-give": {
        requireDm(from);
        const ref = cleanRef(msg.ref);
        if (!ref) throw new Error("Pick an item first.");
        const target = sessions.get(String(msg.userId || ""));
        if (!target) throw new Error("That player isn't in the game.");
        const count = Math.max(1, Math.round(Number(msg.count) || 1));
        const r = await giveTo(String(msg.userId), target, ref, count, "Gift from the DM");
        send({ to: from, type: "content-result", text: `Gave ${count > 1 ? count + " x " : ""}${r.name} to ${target.character.name}.` });
        break;
      }
      case "item-light-get":
      case "item-light-set": {
        // How far an item of this name lights up the place when it is held, in metres.
        requireDm(from);
        const laid = msg.item?.laid && sceneOf(msg.item) ? (await lootOf(sceneOf(msg.item))).find((i) => i.id === String(msg.item.laid)) : null;
        const ref = cleanRef(laid ? laid.ref : msg.item?.ref), l = msg.type === "item-light-set" && isRecord(msg.light) ? msg.light : null;
        if (!ref) break; // (such as silver, which is no item)
        const far = (v) => Math.max(0, Math.round((Number(v) || 0) * 100) / 100);
        if (l && !/^[0-9a-f]{6}$/i.test(l.color)) throw new Error("That is no colour.");
        const { name, light } = await foundry(F.itemLight, { ...ref, light: l && { on: l.on === true, bright: far(l.bright), dim: Math.max(far(l.bright), far(l.dim)), color: l.color.toLowerCase() } });
        for (const to of l ? dms.keys() : [from]) send({ to, type: "item-light", item: msg.item, name, light });
        if (l) await lightsChanged();
        break;
      }
      case "item-look-get":
      case "item-look-set": {
        // The GM: what an item looks like in the world, and how it moves there. all: every item of that name.
        requireDm(from);
        const scene = msg.item?.laid ? sceneOf(msg.item) : "";
        const l = scene ? (await lootOf(scene)).find((i) => i.id === String(msg.item.laid)) : null;
        const ref = cleanRef(l ? l.ref : msg.item?.ref);
        if (!ref && !l?.doc) break; // (such as silver, which is no item)
        const change = msg.type === "item-look-set";
        const r = await placed.look({ l, ref, ...(change ? { set: msg.usual === true ? null : { look: laidLook(msg.look), act: Placing.cleanAct(msg.act) } } : {}) });
        if (l && change) { // (this one is like all of its name now)
          delete l.own;
          delete l.act;
          l.look = r.usual.look;
        }
        for (const to of change ? dms.keys() : [from]) send({ to, type: "item-look", item: msg.item, ...r, ...(change ? { ...r.usual, saved: 1 } : {}) });
        if (change) await looksChanged();
        if (l && change) await lootChanged(scene);
        break;
      }
      case "loot-look": {
        // Only these laid ones. own 0: like all of their name again.
        requireDm(from);
        const scene = sceneOf(msg), items = scene ? await lootOf(scene) : [];
        for (const to of Array.isArray(msg.items) ? msg.items : []) {
          const l = items.find((i) => i.id === String(to?.id));
          if (!l) continue;
          l.look = laidLook(to.look);
          l.act = Placing.cleanAct(to.act);
          if (to.own) l.own = 1;
          else delete l.own;
        }
        await lootChanged(scene);
        break;
      }
      case "resting-set": {
        // The GM's Place surface window. set: null = as usual again.
        requireDm(from);
        const kind = String(msg.kind);
        if (!isObjectKind(kind)) throw new Error("No such object.");
        const set = {};
        for (const k of ["floor", "wall", "ceiling"]) {
          const e = isRecord(msg.set) ? msg.set[k] : null;
          if (Array.isArray(e) && e.length === 5 && e.every(Number.isFinite) && Math.hypot(...e.slice(0, 4)) > 0.5) set[k] = e;
        }
        if (Object.keys(set).length) resting[kind] = set;
        else delete resting[kind];
        send({ to: "all", type: "resting", kinds: { [kind]: set } });
        await foundry(F.resting, { list: resting });
        break;
      }
      case "loot-place": {
        requireDm(from);
        const sceneName = sceneOf(msg);
        if (!sceneName) throw new Error("Save the scene first: items lie in a saved scene.");
        const ref = cleanRef(msg.ref);
        const x = Number(msg.x), z = Number(msg.z);
        if (!ref || !Number.isFinite(x) || !Number.isFinite(z)) throw new Error("Pick an item and a spot.");
        const items = await lootOf(sceneName), id = String(nextLootId++);
        items.push({
          id, ref, name: cleanText(msg.name, 200) || "Item",
          count: Math.max(1, Math.round(Number(msg.count) || 1)),
          x: Math.round(x * 100) / 100, z: Math.round(z * 100) / 100,
          y: Math.round((Number(msg.y) || 0) * 100) / 100, // (below 0 in dug-out ground)
          look: laidLook(msg.look), ...(msg.own === true ? { own: 1 } : {}), ...(Placing.cleanAct(msg.act) ? { act: Placing.cleanAct(msg.act) } : {}), ...lies(msg),
        });
        await placed.shine(items.slice(-1)).catch(() => {});
        send({ to: from, type: "loot-laid", scene: sceneName, id }); // (so that the GM's game can undo it)
        await lootChanged(sceneName);
        break;
      }
      case "loot-move": {
        requireDm(from);
        const sceneName = sceneOf(msg);
        if (!sceneName) break;
        const items = await lootOf(sceneName), round = (n) => Math.round(Number(n) * 100) / 100;
        let moved = false;
        for (const to of Array.isArray(msg.items) ? msg.items : []) {
          const l = items.find((i) => i.id === String(to?.id)), at = [to?.x, to?.z, to?.y].map(round);
          if (!l || !at.every(Number.isFinite)) continue;
          if (to.lies === true) for (const k of ["r", "h", "s", "m"]) delete l[k]; // (all of it comes along)
          Object.assign(l, { x: at[0], z: at[1], y: at[2] }, to.lies === true ? lies(to) : {});
          moved = true;
        }
        if (moved && msg.live === true) placed.passing(sceneName, items.filter((l) => msg.items.some((to) => String(to?.id) === l.id))); // (on the way)
        else if (moved) await placed.settle(sceneName);
        break;
      }
      case "place-ask": {
        await placed.ask(from, msg);
        break;
      }
      case "item-place": {
        await placed.place(from, msg);
        break;
      }
      case "item-move": {
        try {
          await placed.move(from, msg);
        } catch (e) {
          const s = sceneSeen(from); // it lies where it was: their screen has moved it already
          if (s) send(lootMessage(from, s, await lootOf(s)));
          throw e;
        }
        break;
      }
      case "throw-ask": {
        await throws.ask(from, msg);
        break;
      }
      case "item-throw": {
        await throws.go(from, msg);
        break;
      }
      case "item-weight-get":
      case "item-weight-set": {
        // The GM: how heavy an item of this name counts when it is thrown. size "" = by its weight.
        requireDm(from);
        const scene = msg.item?.laid ? sceneOf(msg.item) : "";
        const l = scene ? (await lootOf(scene)).find((i) => i.id === String(msg.item.laid)) : null, ref = cleanRef(l ? l.ref : msg.item?.ref);
        if ((!ref && !l?.doc) || !gameSystem.can.includes("throwing")) break;
        const change = msg.type === "item-weight-set";
        const r = await throws.size({ ref, doc: l?.doc, ...(change ? { set: Throwing.SIZES.includes(msg.size) ? msg.size : null } : {}) });
        for (const to of change ? dms.keys() : [from]) send({ to, type: "item-weight", item: msg.item, ...r });
        if (change) await tellNoThrow();
        break;
      }
      case "loot-lit": {
        const sceneName = dms.has(from) ? sceneOf(msg) : actingSession(from)?.scene;
        if (sceneName) await placed.light(from, msg, sceneName);
        break;
      }
      case "loot-back": {
        // Undo: what the GM took away lies there again, under its old number.
        requireDm(from);
        const sceneName = sceneOf(msg);
        const back = (Array.isArray(msg.ids) ? msg.ids : []).map(String).filter((id) => lootGone.get(id)?.scene === sceneName);
        if (!back.length) break;
        const items = await lootOf(sceneName);
        for (const id of back) {
          if (!lootGone.has(id)) continue; // (asked twice)
          items.push(lootGone.get(id).l);
          lootGone.delete(id);
        }
        await lootChanged(sceneName);
        break;
      }
      case "loot-remove": {
        requireDm(from);
        const sceneName = sceneOf(msg);
        const items = sceneName ? await lootOf(sceneName) : [];
        let gone = false;
        for (const id of (Array.isArray(msg.ids) ? msg.ids : [msg.id]).map(String)) {
          const i = items.findIndex((l) => l.id === id);
          if (i < 0) continue;
          lootGone.set(id, { l: items.splice(i, 1)[0], scene: sceneName });
          gone = true;
        }
        if (gone) await lootChanged(sceneName);
        break;
      }
      case "loot-take": {
        // A player presses E next to an item lying in the scene.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (typeof msg.scene === "string" && msg.scene !== s.scene) break;
        const items = await lootOf(s.scene);
        const i = items.findIndex((l) => l.id === String(msg.id));
        if (i < 0) {
          if (!(s.tookLoot || []).includes(String(msg.id))) send({ to: from, type: "away-notice", text: "Somebody else has taken it already." }); // (their own second press says nothing)
          break;
        }
        const l = items[i];
        const at = s.at || s.position;
        if (l.doc) { // somebody put it down: the very same item goes back
          if (!mayAct(from)) throw new Error("Wait for your turn.");
          s.tookLoot = [...(s.tookLoot || []).slice(-20), l.id];
          await placed.take(from, { s, ref: actorRef(s), key: s.enemy ? "" : s.ownerId || from, by: s.actorId }, l.id);
          break;
        }
        if (!at || Math.hypot(at.x - l.x, at.z - l.z) > Math.max(2, placed.reach()) || Math.abs((at.y || 0) - Math.max(0, Number.isFinite(msg.y) ? msg.y : l.y)) > 1.5) { // (y: the floor it lies on, which only games know)
          send({ to: from, type: "away-notice", text: "You are too far away from it." });
          break;
        }
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        // Off the floor before anything slow, so two players can't both take it.
        // It goes back only if Foundry said no (a slow one could otherwise
        // hand it out and leave it lying too).
        items.splice(i, 1);
        s.tookLoot = [...(s.tookLoot || []).slice(-20), l.id];
        const scene = s.scene;
        await lootChanged(scene);
        const turn = turnIn(scene);
        const taken = !s.enemy && turn && turn.player && turn.player.userId === (s.ownerId || from) ? turn.player.lootTaken : null;
        taken?.push({ l, scene });
        try {
          await giveTo(s.enemy ? from : s.ownerId || from, s, l.ref, l.count, "Picked up", l.money ? { path: l.money, name: l.name } : null);
        } catch (e) {
          if (e.notGiven) {
            const t = taken ? taken.findIndex((o) => o.l === l) : -1;
            if (t >= 0) taken.splice(t, 1);
            s.tookLoot = s.tookLoot.filter((id) => id !== l.id);
            (await lootOf(scene)).push(l);
            await lootChanged(scene);
          }
          throw e;
        }
        break;
      }
      case "body-look": {
        // E at a body: what it carries (bodies.js). who: { userId } or { id }.
        const r = await openBody(from, msg.who, null);
        looking.delete(from);
        tellBody(from, msg.who, r, "");
        break;
      }
      case "body-take": {
        // all, or items (ids) and money (paths). Bound by turns, like items lying about.
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        const ids = (v) => (Array.isArray(v) ? v.map(String) : []);
        const r = await openBody(from, msg.who, msg.all === true ? { all: true } : { items: ids(msg.items), money: ids(msg.money) });
        tellBody(from, msg.who, r, r.note);
        if (!r.taken) break;
        const s = actingSession(from);
        if (s.enemy) {
          const sheet = await foundry(F.sheetData, actorRef(s)).catch(() => null);
          if (sheet) send({ to: from, type: "sheet", sheet });
        } else await sendSheets(s.ownerId || from);
        const ref = bodyRef(msg.who);
        await refreshBodies(new Set([ref.tokenId || ref.actorId]));
        break;
      }
      case "trade-ask": {
        // E at another character: { userId } or { id }.
        await trades.ask(from, msg.who);
        break;
      }
      case "trade-offer": {
        await trades.offer(from, msg);
        break;
      }
      case "trade-agree": {
        await trades.agree(from, msg);
        break;
      }
      case "trade-close": {
        trades.cancel(from);
        break;
      }
      case "body-close": {
        looking.delete(from);
        break;
      }
      case "enemy-move": {
        requireDm(from);
        const id = String(msg.id || ""), rot = Number(msg.rot) || 0;
        let x = Number(msg.x), z = Number(msg.z);
        if (!Number.isFinite(x) || !Number.isFinite(z)) throw new Error("Bad position.");
        let y = Number.isFinite(Number(msg.y)) ? Math.max(0, Number(msg.y)) : undefined;
        const home = [...states.values()].find((sc) => sc.beings.has(id));
        const b = home?.beings.get(id);
        if (msg.turn && b?.walk) ({ x, z, y } = behave.where(b)); // only turned: it stays where it is seen
        const its = await foundry(F.enemyMove, { sceneId: syncSceneId, id, x, z, rot, y });
        // It stays there, and the area it wanders in goes along.
        const own = b && (msg.turn ? behave.held(home, id) && null : behave.moved(home, id, { x, z, y: y ?? b.at.y }));
        if (b && !msg.turn) creatureJumped(home, id, { x, z, y: y ?? b.at.y }); // it stands there at once: nobody sees it walk
        if (own) await foundry(F.behaveSet, { sceneId: syncSceneId, list: [{ id, behave: JSON.stringify(own) }] });
        stateNow(its).movedFrom.delete(String(msg.id || "")); // the GM's own place for it counts now
        await broadcastPositions();
        // Triggers run only in the scene the players are on.
        zoneUpdate(stateNow(its), enemyKey(String(msg.id || "")), x, z, y ?? b?.at.y, { kind: "enemy", id: String(msg.id || ""), name: null });
        break;
      }
      case "player-move": {
        // The GM puts a player's character somewhere, on anybody's turn and through anything.
        requireDm(from);
        const key = String(msg.userId || "");
        const s = sessions.get(key);
        const x = Number(msg.x), z = Number(msg.z), y = Math.max(0, Number(msg.y) || 0);
        if (!s) throw new Error("That character isn't in the game.");
        if (!Number.isFinite(x) || !Number.isFinite(z)) throw new Error("Bad position.");
        if (s.scene !== sceneOf(msg)) throw new Error(s.character.name + " is in another scene.");
        const sc = stateNow(s.scene);
        jumped(key, { x, z, y });
        turnStartsAt(key, s);
        await foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, x, z, y, rot: s.rot });
        send({ to: "all", type: "teleport", scene: s.scene, userId: key, x, z, y });
        reachCheckpoint(s, checkpointAt(sc, x, z, y));
        zoneUpdate(sc, playerKey(key), x, z, y, whoOf(key, s));
        await broadcastPositions();
        break;
      }
      case "behave-set": {
        // What the picked creatures do by themselves: the changed settings (behave.js clean).
        requireDm(from);
        const sc = await stateOf(sceneOf(msg));
        await shownEnemies(sc.name);
        const change = msg.change && typeof msg.change === "object" ? msg.change : {};
        const list = (Array.isArray(msg.ids) ? msg.ids : []).map((id) => sc.beings.get(String(id))).filter(Boolean);
        for (const b of list) {
          const at = behave.where(b);
          // It wanders around where it stands when that is chosen.
          if (change.move === "follow" && change.whom === undefined) change.whom = "";
          b.own = Behave.clean(change.move === "wander" && b.own?.move !== "wander" ? { ...change, centre: [at.x, at.z, at.y] } : change, b.own);
          // A route starts where each of them stood when it was drawn.
          const start = msg.starts?.[b.id];
          if (Array.isArray(change.points) && Array.isArray(start) && start.every(Number.isFinite)) b.own.points = [start, ...b.own.points.slice(1)];
          b.text = JSON.stringify(b.own);
        }
        await foundry(F.behaveSet, { sceneId: syncSceneId, list: list.map((b) => ({ id: b.id, behave: b.text })) });
        if (Object.keys(change).join() !== "doors") await behave.changed(sc, list);
        else {
          await behave.doors(sc, list);
          await broadcastPositions(); // (the games find the ways of the GM's orders)
        }
        break;
      }
      case "group-set": {
        // A new group (no id; who: they are in it at once), or another name for one.
        requireDm(from);
        const name = cleanText(msg.name, 200).trim(), id = String(msg.id || "");
        if (!name) throw new Error("Give the group a name.");
        if (id && !Object.hasOwn(groups, id)) throw new Error("That group is gone.");
        if (Object.entries(groups).some(([k, n]) => k !== id && n.toLowerCase() === name.toLowerCase())) throw new Error(`There is a group named "${name}" already.`);
        const key = id || "g" + Date.now().toString(36) + Math.floor(Math.random() * 1296).toString(36);
        groups[key] = name;
        await foundry(Groups.stored, { list: groups });
        if (!id) await putInGroup(msg.who, key, true);
        await broadcastPositions();
        break;
      }
      case "group-delete": {
        requireDm(from);
        delete groups[String(msg.id)];
        await foundry(Groups.stored, { list: groups });
        await broadcastPositions();
        break;
      }
      case "group-put": {
        // The picked creatures and characters are in a group from now on, or no longer.
        requireDm(from);
        if (!Object.hasOwn(groups, String(msg.id))) throw new Error("That group is gone.");
        await putInGroup(msg.who, String(msg.id), !!msg.on);
        await broadcastPositions();
        break;
      }
      case "behave-go": {
        // on: they go on with what they do by themselves; else they stop where they are.
        requireDm(from);
        const sc = await stateOf(sceneOf(msg));
        const list = (Array.isArray(msg.ids) ? msg.ids : []).map((id) => sc.beings.get(String(id))).filter((b) => b && behave.busy(b));
        if (msg.on) behave.release(sc, list);
        else {
          await behave.halt(sc, list);
          for (const b of list) behave.held(sc, b.id);
          await broadcastPositions();
        }
        break;
      }
      case "enemy-delete": {
        requireDm(from);
        // ids missing: remove every enemy of the scene the GM views.
        const ids = Array.isArray(msg.ids) ? msg.ids.map(String) : null;
        const sceneName = sceneOf(msg);
        await removeEnemies(ids, sceneName);
        await broadcastPositions();
        break;
      }
      case "enemy-hp": {
        requireDm(from);
        // hp = the hit points now, max = the most it can have; either may be left out.
        const hp = msg.hp === undefined ? null : Number(msg.hp);
        const max = msg.max === undefined ? null : Number(msg.max);
        if ((hp === null && max === null) || Number.isNaN(hp) || Number.isNaN(max)) throw new Error("Give a number of HP.");
        await foundry(F.enemySetHp, { sceneId: syncSceneId, id: String(msg.id || ""), hp, max });
        await broadcastPositions();
        break;
      }
      case "enemy-name": {
        // The GM renames one creature (its token) in the inspector.
        requireDm(from);
        const name = String(msg.name || "").replace(/[\u0000-\u001f"]/g, "").trim();
        if (!name) throw new Error("Give a name.");
        await foundry(async ({ sceneId, id, name }) => {
          const t = game.scenes.get(sceneId)?.tokens.get(id);
          if (!t || !t.flags?.foundry3d?.enemy) throw new Error("That enemy no longer exists.");
          await t.update({ name });
        }, { sceneId: syncSceneId, id: String(msg.id || ""), name });
        await broadcastPositions();
        break;
      }
      case "enemy-names": {
        // The GM shows creatures' names to the players or hides them: ids, or all of a scene.
        requireDm(from);
        await foundry(F.showNames, { sceneId: syncSceneId, ids: Array.isArray(msg.ids) ? msg.ids.map(String) : null, sceneTag: sceneOf(msg), on: msg.on === true });
        await broadcastPositions();
        break;
      }
      case "enemy-attitude": {
        // How creatures stand towards the players: Foundry's own disposition of their tokens.
        requireDm(from);
        await foundry(F.setAttitude, { sceneId: syncSceneId, ids: (Array.isArray(msg.ids) ? msg.ids : []).map(String), attitude: String(msg.attitude) });
        await broadcastPositions();
        break;
      }
      case "enemy-look": {
        // The GM dresses an NPC / enemy in the character editor (null = back to its model).
        requireDm(from);
        const look = msg.look ? cleanLook(msg.look) : null;
        if (msg.look && !look) throw new Error("That look is damaged.");
        await foundry(F.enemySetLook, { sceneId: syncSceneId, id: String(msg.id || ""), ...(await lookFor(String(msg.id || ""), look, msg.look)) });
        await broadcastPositions();
        break;
      }
      case "looks-get": {
        requireDm(from);
        await sendLooks(from, msg.who);
        break;
      }
      case "looks-change": {
        requireDm(from);
        const run = looksLock.then(() => sendLooks(from, msg.who, msg.change || {}));
        looksLock = run.catch(() => {});
        await run;
        break;
      }
      case "looks-default": {
        requireDm(from);
        const run = looksLock.then(() => saveDefault(from, msg));
        looksLock = run.catch(() => {});
        await run;
        break;
      }
      case "enemy-draw": {
        // Another look from their kinds' lists for these.
        requireDm(from);
        const ids = (Array.isArray(msg.ids) ? msg.ids : []).map(String);
        const now = await foundry(Looks.tokens, { sceneId: syncSceneId, ids });
        const kinds = await foundry(Looks.read, { sceneId: syncSceneId, kinds: now.map((t) => ({ token: t.id })) });
        const set = [], none = new Set();
        now.forEach((t, i) => {
          const one = Looks.pick(Looks.parse(kinds[i]?.looks), t);
          if (one) set.push({ id: t.id, ...drawn(one, t) });
          else none.add(kinds[i]?.name || t.name);
        });
        if (set.length) await foundry(Looks.tokens, { sceneId: syncSceneId, set });
        await broadcastPositions();
        if (none.size) throw new Error(`No looks to draw from for ${[...none].join(", ")}: make a list with "Looks of its kind...".`);
        break;
      }
      case "enemy-looks-get": {
        // A client saw a look key (positions "lk") it doesn't have yet.
        if (!sessions.has(from) && !dms.has(from)) throw new Error("Join first.");
        const ids = (Array.isArray(msg.ids) ? msg.ids : []).map(String).filter((id) => /^[A-Za-z0-9]{1,32}$/.test(id));
        if (ids.length === 0) break;
        const art = await foundry(F.artPaths, { list: ids.map((tokenId) => ({ sceneId: syncSceneId, tokenId })) }).catch(() => []);
        const looks = (await foundry(F.enemyLooks, { sceneId: syncSceneId, ids }))
          .map((e, i) => {
            const look = e.look ? cleanLook(e.look) : null;
            return { id: e.id, lk: look ? e.lk : "", look, art: art[i] || "" }; // a damaged flag = no look (no re-asking)
          });
        for (const list of Bodies.parts(looks, MAX_MESSAGE)) send({ to: from, type: "enemy-looks", list });
        break;
      }
      case "enemy-height": {
        requireDm(from);
        const h = Number(msg.h);
        if (!Number.isFinite(h)) throw new Error("Give a number for the height.");
        await foundry(F.enemySetHeight, { sceneId: syncSceneId, id: String(msg.id || ""), h });
        await broadcastPositions();
        break;
      }
      case "macro-list": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const macros = Mac.cleanMacros(await foundry(F.getMacros, actorRef(s)));
        send({ to: from, type: "macro-list", macros, example: macroExample(), names: await buttonNames(refOf(from, s)) });
        break;
      }
      case "macro-check": {
        const ref = await buttonOwner(from, msg);
        send({ to: from, type: "macro-checked", ...checkScript(String(msg.script || ""), await buttonNames(ref)) });
        break;
      }
      case "macro-save": {
        // Saves one macro (new or changed) or, with delete, removes it.
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (Date.now() - (s.macroSavedAt || 0) < 1000) throw new Error("Wait a moment before saving again.");
        s.macroSavedAt = Date.now();
        let macros = Mac.cleanMacros(await foundry(F.getMacros, actorRef(s)));
        const m = Mac.cleanMacros([msg.macro])[0];
        if (!m) throw new Error("A macro needs a name.");
        const names = await buttonNames(refOf(from, s));
        const { errors, notes } = msg.delete ? { errors: [], notes: [] } : checkScript(m.script, names);
        if (msg.delete) macros = macros.filter((x) => x.id !== m.id);
        else {
          const i = macros.findIndex((x) => x.id === m.id);
          if (i >= 0) macros[i] = m;
          else if (macros.length >= Mac.MAX_MACROS) throw new Error(`At most ${Mac.MAX_MACROS} macros.`);
          else macros.push(m);
          if (macros.reduce((n, x) => n + x.script.length, 0) > Mac.MAX_TOTAL) {
            throw new Error(`All your macros together can be at most ${Mac.MAX_TOTAL} characters.`);
          }
        }
        await foundry(F.setMacros, { ...actorRef(s), macros });
        send({ to: from, type: "macro-list", macros, example: macroExample(), saved: msg.delete ? "" : m.id, deleted: !!msg.delete, errors, notes, names });
        break;
      }
      case "button-get": {
        // What a button of the sheet, or an ability of whoever the GM picked, does (buttons.js).
        const ref = await buttonOwner(from, msg);
        const key = String(msg.key || "");
        const e = (await foundry(Buttons.kept, ref))[key];
        send({ to: from, type: "button", key, by: msg.by || null, label: e?.n || "", script: e?.s || "", names: await buttonNames(ref) });
        break;
      }
      case "button-save": {
        // Another name and a script for it, or (both empty) as it was.
        const ref = await buttonOwner(from, msg);
        const key = String(msg.key || ""), script = String(msg.script || ""), label = cleanText(msg.label, 60);
        if (script.length > Mac.MAX_SCRIPT) throw new Error(`A script can be at most ${Mac.MAX_SCRIPT} characters.`);
        const entry = script.trim() || label ? { n: label, s: script.trim() ? script : "" } : null;
        await foundry(Buttons.kept, { ...ref, kind: dms.has(from), set: { key, entry } });
        const names = await buttonNames(ref);
        send({ to: from, type: "button", key, by: msg.by || null, label, script, names, saved: true, ...(entry?.s ? checkScript(script, names) : { errors: [], notes: [] }) });
        if (msg.by) send({ to: from, type: "abilities", userId: ref.userId || "", id: ref.enemy ? ref.tokenId : "", list: await foundry(F.abilities, ref) });
        if (ref.userId) await sendSheets(ref.userId);
        else if (!msg.by) send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, ref) });
        break;
      }
      case "macro-aimed": {
        // Where the player put the area that a script asked for (area null = nowhere).
        const a = aims.get(from);
        if (a && a.run === String(msg.run || "")) a.done(msg.area ? msg : null);
        break;
      }
      case "animate": { // the GM's Animate menu ("act" is an ability, above)
        requireDm(from);
        const move = String(msg.act || "");
        if (!/^[a-z]{0,20}$/.test(move)) throw new Error("There is no such animation.");
        const who = (Array.isArray(msg.who) ? msg.who : []).map((w) => (w?.userId ? { userId: String(w.userId) } : { id: String(w?.id || "") }))
          .filter((w) => w.userId || w.id);
        act(stateNow(sceneOf(msg)), who, move, 0, !!msg.keep && move !== "");
        break;
      }
      case "my-act": { // an animation of whoever they play, for show: any time, also off-turn. Those that go on do so until "".
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        const move = String(msg.act || "");
        if (move !== "" && !T.ACTS.includes(move)) throw new Error("There is no such animation.");
        if (move !== "" && Date.now() - (s.actAt || 0) < 300) break;
        s.actAt = Date.now();
        act(stateNow(s.scene), [s.enemy ? { id: s.tokenId } : { userId: s.ownerId || from }], move, 0, T.ACT_LOOPS.includes(move));
        break;
      }
      case "macro-run": {
        const s = actingSession(from);
        if (!s) throw new Error("Join first.");
        if (!mayAct(from)) throw new Error("Wait for your turn.");
        const ref = refOf(from, s);
        if (msg.button) {
          // A button of the sheet that has a script of its own.
          const key = String(msg.button);
          const own = (await foundry(Buttons.kept, ref))[key];
          if (!own?.s) {
            send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, actorRef(s)) });
            throw new Error("That button does the usual again. Press it once more.");
          }
          await startScript({ from, ref, scene: s.scene, what: own.n || String(msg.name || "That button").slice(0, 60), script: own.s, key, msg });
          break;
        }
        if (Date.now() - (s.macroRanAt || 0) < 1000) throw new Error("Wait a moment before the next macro.");
        s.macroRanAt = Date.now();
        const m = Mac.cleanMacros(await foundry(F.getMacros, actorRef(s))).find((x) => x.id === String(msg.id || ""));
        if (!m) throw new Error("That macro no longer exists.");
        await startScript({ from, ref, scene: s.scene, what: m.name, script: m.script, msg });
        break;
      }
      case "asset-need": {
        // A client lacks asset library files (a scene's objects, textures, wall
        // kits, a character's body): upload them to Foundry if they aren't there.
        // Runs on its own, so this client's moves don't wait for the uploads.
        // (Also before the join is answered: clients fetch the library lists at login.
        // Only files the library's index lists are ever uploaded.)
        const req = String(msg.req || "").slice(0, 40);
        const files = (Array.isArray(msg.files) ? msg.files : []).map(String);
        if (!library.available()) {
          send({ to: from, type: "asset-ready", req, ok: 0, missing: files, missingCount: files.length,
            note: "The rules bot has no asset library next to it (start it from the GM's game folder)." });
          break;
        }
        library.ensure(files)
          .then((r) => send({ to: from, type: "asset-ready", req, ok: r.ok, missing: r.missing, missingCount: r.missing.length, none: library.lacks() }))
          .catch((e) => send({ to: from, type: "asset-ready", req, ok: 0, missing: [], missingCount: files.length, note: e.message }));
        break;
      }
      case "shared-model-set": {
        requireDm(from);
        await sharedModels.set(String(msg.id || ""), msg.hidden === true);
        break;
      }
      case "model-save":
      case "model-chunk": {
        // An imported model, however big (models.js): "model-save" asks for it to be in Foundry.
        // From the game beside this bot it is read from its file; else "model-want" asks for it
        // in 30 KB pieces. Answers: model-progress, model-saved or model-failed.
        const id = String(msg.id || "");
        const failed = (e) => { console.error("Model " + id + ": " + e.message); send({ to: from, type: "model-failed", id, message: pageError(e) }); };
        try {
          const s = sessions.get(from) || dms.get(from); // (a GM: for a creature or a scene)
          if (!s) throw new Error("Join first.");
          if (!Models.valid(id)) throw new Error("That model has a bad name.");
          // Not waited for: other messages go on meanwhile.
          const share = () => { const n = modelNames.get(`${from} ${id}`); modelNames.delete(`${from} ${id}`); if (n && dms.has(from)) sharedModels.add(id, n.name, n.whole).catch((e) => console.warn("Could not share the model: " + e.message)); };
          const store = (file, temp) => {
            let last = 0;
            const tell = (part) => { if (part >= 1 || Date.now() - last > 300) { last = Date.now(); send({ to: from, type: "model-progress", id, part }); } };
            tell(0);
            models.store(id, file, tell).then((bytes) => {
              console.log(`${s.character?.name || "The GM"} shared an imported model (${id}, ${Math.round(bytes / 1024)} KB)`);
              send({ to: from, type: "model-saved", id });
              share();
            }).catch(failed).finally(() => { if (temp) fs.rm(file, { force: true }, () => {}); });
          };
          if (msg.type === "model-save") {
            if (dms.has(from)) modelNames.set(`${from} ${id}`, { name: msg.name, whole: msg.whole === true });
            const file = models.local(id);
            if (await models.has(id)) {
              send({ to: from, type: "model-saved", id });
              share();
            }
            else if (file) store(file, false);
            else {
              const size = Number(msg.bytes) || 0;
              if (!dms.has(from) && size > MODEL_ASK) {
                const name = s?.character?.name || "A player";
                const p = permits.need(`model ${from} ${id}`, {
                  name,
                  title: "A large model?",
                  text: `${name} wants to share a 3D model of ${Math.round(size / 1048576)} MB (above ${MODEL_ASK / 1048576} MB the GM is asked). Allow it?`,
                  one: "model " + from,
                });
                if (p === null) failed(new Error("The GM is already asked about another large model. Try again after that."));
                else {
                  send({ to: from, type: "model-waiting", id });
                  p.then((ok) => {
                    if (ok) send({ to: from, type: "model-want", id });
                    else failed(new Error("The GM didn't allow this model."));
                  });
                }
              } else send({ to: from, type: "model-want", id });
            }
            break;
          }
          const total = Math.round(Number(msg.total));
          const index = Math.round(Number(msg.index));
          const file = models.tempFile(id, from);
          if (index === 0) {
            if (!dms.has(from) && total * 30000 > MODEL_ASK + 30000) {
              if (permits.refused(`model ${from} ${id}`)) throw new Error("The GM didn't allow this model.");
              if (!permits.allowed(`model ${from} ${id}`)) {
                const name = s?.character?.name || "A player";
                permits.need(`model ${from} ${id}`, {
                  name,
                  title: "A large model?",
                  text: `${name} wants to share a 3D model of ${Math.round(total * 30000 / 1048576)} MB (above ${MODEL_ASK / 1048576} MB the GM is asked). Allow it?`,
                  one: "model " + from,
                });
                throw new Error("The GM is asked first, because the model is large. Try again once they have allowed it.");
              }
            }
            models.clean(from);
            fs.writeFileSync(file, "");
            s.modelUpload = { id: String(msg.uploadId || ""), model: id, next: 0, total };
          }
          const up = s.modelUpload;
          if (!up || up.id !== String(msg.uploadId || "") || up.model !== id || up.total !== total || index !== up.next || !(index < up.total)) {
            s.modelUpload = null;
            if (!up || up.id === String(msg.uploadId || "")) models.clean(from);
            throw new Error("Part of the model got lost. Try again.");
          }
          const part = Buffer.from(String(msg.data || ""), "base64");
          if (part.length > 30000) {
            s.modelUpload = null;
            models.clean(from);
            throw new Error("Part of the model got lost. Try again.");
          }
          fs.appendFileSync(file, part);
          if (++up.next < up.total) break;
          s.modelUpload = null;
          store(file, true);
        } catch (e) {
          failed(e);
        }
        break;
      }
      case "scene-chunk": {
        // Changes and Save as send the scene in 30 KB pieces (client/scene_upload.gd): Godot
        // sends at most 64 KB per message, so a big scene sent in one message never
        // arrived. Put together, it is a live change or a "scene-save".
        requireDm(from);
        const s = dms.get(from); // the DM's own entry holds the upload in progress
        const total = Math.round(Number(msg.total));
        const index = Math.round(Number(msg.index));
        const id = String(msg.uploadId || "");
        const tooBig = `That scene is too big to save (${MAX_SCENE_BYTES / 1048576} MB at most).`;
        if (!(total >= 1 && total <= Math.ceil(MAX_SCENE_BYTES / 30000) && index >= 0 && index < total)) throw new Error(tooBig);
        if (index === 0) s.sceneUpload = { id, name: String(msg.name || ""), total, parts: [], bytes: 0 };
        const up = s.sceneUpload;
        if (!up || up.id !== id || up.total !== total || index !== up.parts.length) {
          s.sceneUpload = null;
          throw new Error("Part of the scene got lost on the way. Try saving again.");
        }
        const part = Buffer.from(String(msg.data || ""), "base64");
        up.bytes += part.length;
        if (up.bytes > MAX_SCENE_BYTES) { s.sceneUpload = null; throw new Error(tooBig); }
        up.parts.push(part);
        if (up.parts.length < up.total) break;
        s.sceneUpload = null;
        let data = null;
        try { data = JSON.parse(Buffer.concat(up.parts).toString("utf8")); } catch { data = null; }
        if (!data || typeof data !== "object") throw new Error("The scene arrived damaged. Try saving again.");
        send({ to: from, type: "scene-received", uploadId: id, name: up.name });
        if (data.live) {
          await liveUpdate(from, up.name, id, data);
          break;
        }
        await handle(from, { type: "scene-save", name: up.name, scene: data.scene, logic: data.logic, uploadId: id });
        break;
      }
      case "asset-chunk": {
        // A picture or sound from the DM's computer, in 30 KB pieces, saved in
        // Foundry's data folder (foundry3d-textures/ or foundry3d-sounds/). Or a picture for
        // a flat character, from anybody, in a folder of their own (client/pictures.gd).
        const picture = msg.kind === "picture";
        const own = { handout: "foundry3d-handouts", splash: "foundry3d-splash" }[msg.kind]; // pictures to show to players (client/dm_handouts.gd), behind the log-in screens (client/dm_splash.gd)
        if (!picture) requireDm(from);
        // Which file it was: others may be waiting behind it.
        const failed = (e) => send({ to: from, type: "asset-failed", kind: msg.kind, uploadId: String(msg.uploadId || ""), message: pageError(e) });
        try {
          const s = dms.get(from) || sessions.get(from); // holds the upload in progress
          if (!s) throw new Error("Join first.");
          const slot = picture ? "pictureUpload" : "assetUpload";
          const name = String(msg.name || "");
          const ext = name.split(".").pop().toLowerCase();
          const type = ASSET_TYPES[ext];
          if (!type || (picture ? ext !== "png" : type.kind !== (own ? "texture" : msg.kind)) || !Files.isFile(name))
            throw new Error("That file can't be used (pictures: png, jpg, webp; sounds: ogg, mp3, wav).");
          const total = Math.round(Number(msg.total));
          const index = Math.round(Number(msg.index));
          if (!(index >= 0 && index < total)) throw new Error("Part of the file got lost. Try again.");
          const key = picture ? `picture ${from} ${name} ${total}` : null;
          if (index === 0) {
            const most = bigPictures.limitBytes();
            if (picture && !dms.has(from) && total * 30000 > most + 30000) {
              if (permits.refused(key)) throw new Error("The GM didn't allow this picture.");
              if (!permits.allowed(key)) {
                const who = s?.character?.name || "A player";
                const p = permits.need(key, {
                  name: who,
                  title: "A large picture?",
                  text: `${who} wants to share a picture of ${Math.round(total * 30000 / 1048576)} MB (above ${Math.round(most / 1048576)} MB the GM is asked). Allow it?`,
                  one: "picture " + from,
                });
                if (p === null) throw new Error("The GM is already asked about another large picture. Try again after that.");
                throw new Error("The GM is asked first, because the file is large. Try again once they have allowed it.");
              }
            }
            s[slot] = { id: String(msg.uploadId || ""), name, total, parts: [], bytes: 0 };
          }
          const up = s[slot];
          if (!up || up.id !== String(msg.uploadId || "") || up.name !== name || up.total !== total || index !== up.parts.length) {
            s[slot] = null;
            throw new Error("Part of the file got lost. Try again.");
          }
          const part = Buffer.from(String(msg.data || ""), "base64");
          if (part.length > 30000) {
            s[slot] = null;
            throw new Error("Part of the file got lost. Try again.");
          }
          up.bytes += part.length;
          up.parts.push(part);
          if (up.parts.length < up.total) break;
          s[slot] = null;
          const buffer = Buffer.concat(up.parts);
          if (!type.ok(buffer)) throw new Error(`That file isn't really a .${ext} file.`);
          const folder = picture ? "foundry3d-pictures/" + from : own ? own : type.kind === "texture" ? "foundry3d-textures" : "foundry3d-sounds";
          // Not waited for: the GM's other messages go on meanwhile.
          foundryLong(F.saveAsset, { folder, name, base64: buffer.toString("base64"), mime: type.mime }, 300000).then((where) => {
            console.log(`${picture ? s.character?.name || "The GM" : "The DM"} saved ${where} (${Math.round(buffer.length / 1024)} KB)`);
            if (picture && permits.allowed(key)) {
              bigPictures.allow(where).catch((e) => console.warn("Could not note the allowed picture: " + e.message));
            }
            send({ to: from, type: "asset-saved", kind: msg.kind, uploadId: up.id, name, path: where });
          }).catch(failed);
        } catch (e) {
          failed(e);
        }
        break;
      }
      case "splash-get":
      case "splash-set": {
        // The GM's own picture behind the log-in screens (client/dm_splash.gd), "" = none.
        requireDm(from);
        const set = msg.type === "splash-set";
        const r = await foundryLong(F.splash, set ? { picture: String(msg.picture || "") } : {}, 60000);
        send({ to: from, type: "splash", ...r, saved: set });
        break;
      }
      case "handouts-get": {
        if (!dms.has(from) && !sessions.has(from)) throw new Error("Join first.");
        handoutsOpen.add(from);
        await tellHandouts(from);
        break;
      }
      case "handout-get": {
        if (!dms.has(from) && !sessions.has(from)) throw new Error("Join first.");
        const h = await foundry(Journal.read, { id: String(msg.id || ""), userId: from, gm: dms.has(from) });
        await sendBlocks({ to: from, type: "handout", id: h.id, name: h.name }, h.list);
        break;
      }
      case "handout-show": {
        // The GM lets players read it, and it opens on their screens. Or (on false) they no longer can.
        requireDm(from);
        const id = String(msg.id || ""), on = msg.on !== false;
        const people = (await foundry(Chat.people)).filter((p) => !p.gm);
        const who = msg.who === "all" ? "all" : (Array.isArray(msg.who) ? msg.who : []).map(String).filter((u) => people.some((p) => p.id === u));
        if (!who.length) throw new Error("Tick the players first.");
        const name = await foundry(Journal.share, { id, who, on });
        const to = people.filter((p) => who === "all" || who.includes(p.id));
        if (on) for (const p of to) if (p.on) send({ to: p.id, type: "handout-shown", id, name });
        const names = who === "all" ? "everyone" : to.map((p) => p.name).join(", ");
        send({ to: from, type: "handout-done", id, text: on ? `Shown to ${names}: ${name}` : `No longer open to ${names}: ${name}` });
        break;
      }
      case "handout-edit": {
        requireDm(from);
        const h = await foundry(Journal.plain, { id: String(msg.id || "") });
        const parts = h.text.match(/[\s\S]{1,12000}/g) || [""];
        parts.forEach((text, i) => send({ to: from, type: "handout-edit", id: msg.id, name: h.name, img: h.img, text, first: i === 0, last: i === parts.length - 1 }));
        break;
      }
      case "handout-save": {
        // Long texts come in pieces (first, last).
        requireDm(from);
        const s = dms.get(from);
        s.handoutText = (msg.first ? "" : s.handoutText || "") + String(msg.text || "");
        if (!msg.last) break;
        const name = String(msg.name || "").trim(), img = String(msg.img || "").trim();
        if (!name) throw new Error("Give it a name first.");
        if (!img && !s.handoutText.trim()) throw new Error("Pick a picture or write something first.");
        const id = await foundry(Journal.save, { id: String(msg.id || ""), name, img, text: s.handoutText });
        await tellHandouts(from);
        send({ to: from, type: "handout-saved", id, name });
        break;
      }
      case "handout-delete": {
        requireDm(from);
        const name = await foundry(Journal.remove, { id: String(msg.id || "") });
        send({ to: from, type: "handout-done", id: "", text: "Deleted: " + name });
        break;
      }
      case "pictures-list": {
        // Pictures to choose from for a flat character: one's own uploads; for a GM everybody's,
        // those of Foundry's actors, or a folder of Foundry's files.
        const gm = dms.has(from);
        if (!gm && !sessions.has(from)) throw new Error("Join first.");
        const source = gm && ["actors", "folder"].includes(msg.source) ? msg.source : "uploads";
        const dir = source === "folder" ? String(msg.dir || "").replace(/^\/+/, "") : "";
        if (dir.includes("..")) throw new Error("Bad folder.");
        const list = (await foundry(F.listPictures, { source, dir, user: from, all: gm })).filter((e) => e.d || isPicture(e.p));
        const parts = Bodies.parts(list, MAX_MESSAGE);
        parts.forEach((part, i) => send({ to: from, type: "pictures", source, dir, list: part, first: i === 0, last: i === parts.length - 1 }));
        break;
      }
      case "import-chunk": {
        // A sheet file (PDF or JSON) arrives in pieces of 40 KB (every Foundry
        // client sees each piece, and Godot clients read at most 64 KB at once).
        const s = sheetSession(from);
        const kind = msg.kind === "json" ? "json" : "pdf";
        const total = Math.round(Number(msg.total));
        const index = Math.round(Number(msg.index));
        const max = kind === "json" ? Imp.MAX_JSON_BYTES : Imp.MAX_PDF_BYTES;
        if (!(total >= 1 && total <= Math.ceil(max / 30000) && index >= 0 && index < total)) throw new Error("That file is too big.");
        if (index === 0) s.upload = { id: String(msg.uploadId || ""), kind, total, parts: [], bytes: 0 };
        const up = s.upload;
        if (!up || up.id !== String(msg.uploadId || "") || index !== up.parts.length) {
          s.upload = null;
          throw new Error("Part of the file got lost. Try again.");
        }
        const part = Buffer.from(String(msg.data || ""), "base64");
        up.bytes += part.length;
        if (up.bytes > max) { s.upload = null; throw new Error(`That file is too big (${max / 1048576} MB at most).`); }
        up.parts.push(part);
        if (up.parts.length < up.total) break;
        s.upload = null;
        const buffer = Buffer.concat(up.parts);
        const result = kind === "json" ? importer().readJson(Imp.readJson(buffer)) : importer().readPdf(await Imp.extractSafely(buffer));
        s.importPreview = result;
        const preview = { ...result };
        delete preview.items;
        preview.exactItems = Array.isArray(result.items) ? result.items.length : 0;
        preview.character = s.character.name;
        preview.form = gameSystem.data.import?.form || [];
        if (JSON.stringify(preview).length > BIG_MESSAGE) throw new Error("That sheet holds too much text to import.");
        send({ to: from, type: "import-preview", result: preview });
        break;
      }
      case "import-apply": {
        const s = sheetSession(from);
        if (turnOf(from)) throw new Error("Import a sheet outside turn-based mode.");
        if (!s.importPreview) throw new Error("Open a sheet file first.");
        const data = importer().clean(msg.data);
        const items = data.replaceItems && msg.data?.exactItems !== false && Array.isArray(s.importPreview.items) ? s.importPreview.items : null;
        const snap = await foundry(F.actorSnapshot, { actorId: s.actorId });
        let r;
        try {
          r = await foundry(F.importApply, { actorId: s.actorId, data, items });
        } catch (e) {
          // Put back whatever was half written.
          await foundry(F.actorRestore, { actorId: s.actorId, snap }).catch(() => {});
          throw new Error("The import failed, nothing was changed: " + e.message);
        }
        // Undo is for fixing a bad import straight away, not for healing later.
        s.importSnap = { snap, until: Date.now() + 120000 };
        s.importPreview = null;
        send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, { actorId: s.actorId }) });
        send({ to: from, type: "import-done", undo: true, text: `Sheet imported onto ${s.character.name}` + (data.replaceItems ? ` (${r.items} items).` : ".") });
        break;
      }
      case "import-undo": {
        const s = sheetSession(from);
        if (turnOf(from)) throw new Error("Undo the import outside turn-based mode.");
        if (!s.importSnap || Date.now() > s.importSnap.until) {
          s.importSnap = null;
          throw new Error("There is no import to undo (undo works for 2 minutes after an import).");
        }
        await foundry(F.actorRestore, { actorId: s.actorId, snap: s.importSnap.snap });
        s.importSnap = null;
        send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, { actorId: s.actorId }) });
        send({ to: from, type: "import-done", undo: false, text: "Import undone: your character is back as it was." });
        break;
      }
      case "enemy-orders": {
        requireDm(from);
        // { id } = a creature, { userId } = a player's character.
        const all = (Array.isArray(msg.orders) ? msg.orders : []).filter((o) => o && typeof o === "object");
        const sc = await stateOf(sceneOf(msg));
        const notes = [];
        for (const o of all) { // one that somebody drives: the driver goes
          const driver = o.id ? riders.driverOf(sc, String(o.id)) : "";
          if (driver[0] !== "p") continue;
          Object.assign(o, { speed: riders.get(sc, String(o.id)).s, ...(hasOwnTurn(sc.name, String(o.id)) ? { lead: driver.slice(2) } : { userId: driver.slice(2) }) });
        }
        const orders = all.filter((o) => {
          if (o.userId) return false;
          if (!riders.isHauled(sc, String(o.id))) return true;
          notes.push(`${sc.beings.get(String(o.id))?.name || "It"} has to be pulled.`);
          return false;
        });
        for (const o of all) if (o.userId) leadPlayer(sc, String(o.userId), o, notes);
        if (orders.length) {
          const positions = await foundry(F.getPositions, {
            sceneId: syncSceneId, tokens: [], sceneTag: sc.name,
          });
          await withTurnLock(() => runEnemyOrders(sc, orders, positions, notes));
          await broadcastPositions();
        }
        if (turnIn(sc.name)) broadcastTurn(sc.name);
        if (notes.length) console.log("Enemy orders: " + notes.join(" "));
        send({ to: from, type: "orders-done", scene: sc.name, notes });
        break;
      }
      case "enemy-ranges": {
        // How far the selected creatures can attack: their client finds them a spot.
        requireDm(from);
        const ids = (Array.isArray(msg.ids) ? msg.ids : []).map(String);
        send({ to: from, type: "enemy-ranges", list: await foundry(F.enemyRanges, { sceneId: syncSceneId, ids }) });
        break;
      }
      case "enemy-sheet": {
        requireDm(from);
        const sheet = await foundry(F.enemySheet, { sceneId: syncSceneId, id: String(msg.id || "") });
        send({ to: from, type: "enemy-sheet", sheet });
        break;
      }
      case "stats-get":
      case "stats-set": {
        // The GM's editor of everything Foundry keeps of a character or creature (stats.js).
        // A player has it for the character they are in ({ me: true }); in a fight on their own turn, as with the sheet.
        const mine = Array.isArray(msg.who) && msg.who.length === 1 && msg.who[0]?.me ? actingSession(from) : null;
        if (!mine) requireDm(from);
        else if (msg.type === "stats-set" && !mayAct(from)) throw new Error("Wait for your turn.");
        const refOne = (o) => (o?.me && mine ? actorRef(mine) : o?.userId ? { actorId: playerRef(String(o.userId)).actorId } : { sceneId: syncSceneId, tokenId: String(o?.id || "") });
        const view = { asked: msg.who, all: msg.all === true && !mine, item: String(msg.item || ""), who: (Array.isArray(msg.who) ? msg.who : []).map(refOne) };
        let change = null, error = "";
        if (msg.type === "stats-set") {
          const c = msg.change && typeof msg.change === "object" ? msg.change : {};
          change = { ...c, item: String(c.item || ""), ...(c.to ? { to: refOne(c.to) } : {}) };
          if (c.op === "new") change.name = cleanText(c.name, 200);
          if (c.op === "add") Object.assign(change, cleanRef(c) || {});
          if (!dms.has(from) && !["set", "new", "delete"].includes(c.op)) throw new Error("Only a GM can do that.");
          // A player finds their character by its name, unless Foundry has it as theirs.
          if (mine && !mine.enemy && c.op === "set" && c.p === "name" && !c.item) await foundry(({ userId, actorId }) => { const u = game.users.get(userId); return u && !u.character ? u.update({ character: actorId }).then(() => 1) : 0; }, { userId: mine.ownerId || from, actorId: mine.actorId });
        }
        try {
          await sendStats(from, view, change);
        } catch (e) {
          if (!change) throw e;
          error = pageError(e);
        }
        if (error) await sendStats(from, view, null, error); // it shows what is true again
        if (change) {
          for (const o of [...view.asked, change.to && msg.change.to]) if (o?.userId) await sendSheets(String(o.userId));
          if (mine) {
            if (mine.enemy) send({ to: from, type: "sheet", sheet: await foundry(F.sheetData, actorRef(mine)) });
            else await sendSheets(mine.ownerId || from);
          }
          await broadcastPositions();
        }
        break;
      }
      case "status-list": {
        // Foundry's status effects, for the GM's window (client/status_window.gd).
        requireDm(from);
        const list = await foundry(Status.list, { who: statusRefs(msg.who) });
        await gameIcons(list.map((e) => ({ img: e.img })));
        gameIcons(list);
        const parts = Bodies.parts(list, MAX_MESSAGE);
        (parts.length ? parts : [[]]).forEach((part, i, all) => send({ to: from, type: "status-list", list: part, first: i === 0, last: i === all.length - 1 }));
        break;
      }
      case "status-set": {
        requireDm(from);
        const who = statusRefs(msg.who);
        const id = String(msg.id || ""), name = String(msg.name || "");
        if (!who.length || !(id || (name && msg.on === false))) break;
        const failed = await foundry(Status.set, { who, id, name, on: msg.on === true });
        await broadcastPositions();
        if (failed.length) throw new Error(`Foundry didn't ${msg.on === true ? "put that effect on" : "take that effect off"}: ${failed.join(", ")}.`);
        break;
      }
      case "stats-close": {
        statViews.delete(from);
        break;
      }
      case "gm-roll": {
        // One of the module's rolls for the GM (data/system.json "gmRolls", "creatureRolls").
        requireDm(from);
        const { gmRolls, creatureRolls } = systemMessage();
        const rule = String(msg.rule || "");
        // who (or id): for whom the GM picked; without them it is one of Combat's: "party" = for all the players' characters.
        const picked = msg.who || msg.id, r0 = (picked ? creatureRolls : gmRolls).find((r) => r.rule === rule);
        if (!r0) throw new Error(creatureRolls.some((r) => r.rule === rule) ? "Select a creature first." : "There is no such rule for this game system.");
        const party = () => [...new Set([...sessions.values()].filter((s) => !s.enemy).map((s) => s.actorId))].map((actorId) => ({ actorId }));
        const r = await withDice(F.runRule, r0.many || r0.party ? { rule, who: r0.party ? party() : statusRefs(msg.who) } : picked ? { rule, sceneId: syncSceneId, id: String(msg.id) } : { rule });
        send({ to: from, type: "orders-done", notes: [r.text.replace(/\n/g, ", ")] });
        break;
      }
      case "attack-undo": {
        // The DM overrides a roll: the target gets back the HP that attack took
        // (other attacks and HP the DM set since then stay).
        requireDm(from);
        const a = attackLog.get(String(msg.attackId || ""));
        if (!a) throw new Error("That can't be undone any more: it was undone already, or the rules bot was started anew since.");
        for (const f of flows.list()) if (f.after === a.flowId) flows.cancel(f.id); // what followed from it, such as a Broken roll
        await aside({ scene: a.scene, turnId: a.turnId }, async () => {
          for (const { target, damage } of a.changes) {
            if (target.userId) {
              await foundry(F.actorAdjustHp, { actorId: target.actorId, delta: damage });
              await sendSheets(target.userId);
            } else await foundry(F.enemyAdjustHp, { sceneId: syncSceneId, id: target.tokenId, delta: damage });
          }
        });
        attackLog.delete(String(msg.attackId));
        await foundry(
          ({ text }) => ChatMessage.create({ content: `<p>${text}</p>` }),
          { text: `DM undid what ${a.attacker} did to ${a.targetName}.` }
        );
        send({ to: "all", type: "attack-undone", attackId: String(msg.attackId) });
        await broadcastPositions();
        break;
      }
      default:
        throw new Error("Unknown request: " + msg.type);
    }
  } catch (e) {
    console.error("Error handling '" + msg.type + "': " + e.message);
    send({ to: from, type: "error", message: pageError(e) });
  }
}

// ---------- Turn-based mode ----------
// Started by the DM's hotkey (and, later, by triggers: call startTurnMode()).
// Foundry's combat tracker keeps the order (the system's initiative roll).
// On a player's turn they may move and act as far as their turn allows (turns.js); the
// rest of the game is locked for them. "Reset turn" puts back their position,
// their character (HP, items) and the HP of enemies changed during that turn.

// Each scene has its own fight. It goes on while players are in the scene; when
// they leave it waits (paused), and goes on when they are back (resumeFight).
const fights = new Map(); // scene name -> { scene, combatId, turnId, round, current, order, player, enemy, spots, out, roll, asking, waiting }
// Only the characters in the order are in the fight; everyone else in the scene is free.
// out: tokens of players the GM took out: they don't come back in by joining again.
// roll: initiative that has to be rolled before anyone's turn ("party" or "each"), else null;
// asking: the open initiative rolls (flows).
// waiting: turns that were interrupted ("Act now"), the last one at the end: { turnId, current, player, enemy, was, dead }.
// The first is the one that has the turn in Foundry; its current is null if nobody had (initiative is still rolled).
// was: how things were when it was interrupted (howIs), dead: that one was dead already.
let lastTurnId = 0; // every turn of every fight gets its own number
// spots: user id -> where they stood when they left a fight that waits
// player: { userId, start: {x, z}, snap, enemyHp: {id: hp}, given, ... }, enemy: { id, ... }, both also with what they have
// this turn (turns.js): { tokenId, base, allowance, moved, counts, used }; base = squares without status effects;
// free = the GM lifted the limits for this one
let turnLock = Promise.resolve();
function withTurnLock(fn) {
  const run = turnLock.then(fn);
  turnLock = run.catch(() => {});
  return run;
}

function turnStateMessage(to, name) {
  const turn = turnIn(name);
  if (!turn || !turn.current) {
    const paused = !turn && fights.has(name);
    if (turn?.roll) {
      return { to, type: "turn-state", scene: name, trigger: turn.trigger, active: true, rolling: true, turnId: turn.turnId || 0, round: turn.round || 1, current: {}, order: orderList(turn) };
    }
    return { to, type: "turn-state", scene: name, trigger: paused ? fights.get(name).trigger : "", active: false, paused, round: paused ? fights.get(name).round : 0, order: paused ? orderList(fights.get(name)) : [] };
  }
  const p = turn.player;
  return {
    to,
    type: "turn-state",
    scene: name,
    trigger: turn.trigger,
    active: true,
    turnId: turn.turnId,
    round: turn.round,
    current: p && isAway(p.userId) ? { ...turn.current, away: true } : turn.current,
    order: orderList(turn),
    allowance: p ? p.allowance : turn.enemy ? turn.enemy.allowance : 0,
    used: Math.min((p || turn.enemy)?.moved || 0, (p || turn.enemy)?.allowance || 0), // squares walked so far
    // What they can do how often, as far as there is a limit: [{ id, name, n, left }].
    // Whose turns wait while this one acts in between, the first one first.
    waiting: turn.waiting.map((f) => f.current || { name: "" }),
    // Ways to move, if there are several: [{ id, name, move (squares) }]; speed = the one in use.
    ...(((p || turn.enemy)?.speeds || []).length > 1 ? { speeds: (p || turn.enemy).speeds, speed: (p || turn.enemy).speed } : {}),
    noLimit: !!(p || turn.enemy)?.noLimit,
    free: !!(p || turn.enemy)?.free,
    counts: ((p || turn.enemy)?.counts || []).filter((c) => c.n !== null).map((c) => ({ id: c.id, name: c.name, n: c.n,
      left: Math.max(0, c.n - (p || turn.enemy).used.reduce((sum, u) => sum + (Number(u.cost[c.id]) || 0), 0)) })),
  };
}

// The fight going on in this scene (null: none, or it is paused).
const turnIn = (name) => (isLive(name) && fights.get(name)) || null;
// The fight this token is in (null: none, or it stands outside it).
const turnFor = (scene, tokenId) => {
  const turn = turnIn(scene);
  if (!turn) return null;
  // (also one from outside that acts now, or waits)
  return turn.order.some((o) => o.tokenId === tokenId) || [turn, ...turn.waiting].some((f) => (f.player || f.enemy)?.tokenId === tokenId) ? turn : null;
};

// A fight is on in this scene and this creature isn't in it: it waits.
const waitsOutside = (scene, tokenId) => !!turnIn(scene) && !turnFor(scene, tokenId);
const OUTSIDE = " isn't in this fight. Press \"Act now\", or add it to the fight.";
// The fight that this user's character (or the token the GM plays) is in.
const turnOf = (userId) => {
  const s = actingSession(userId);
  return s ? turnFor(s.scene, s.tokenId) : turnIn(shownName());
};
// Who is in it, in order, as the clients know them: [{ userId or id, name }].
const orderList = (turn) => turn.order.map((o) => {
  const [userId] = sessionByToken(o.tokenId);
  return { ...(userId ? { userId } : { id: o.tokenId }), name: o.name, entry: o.entry };
});

// Nobody's turn for now: nobody in this fight can act.
function holdTurn(turn) {
  turn.player = null;
  turn.current = null;
  turn.enemy = null;
  turn.waiting = [];
}

function broadcastTurn(name) {
  send(turnStateMessage("all", name));
  combatMusic();
  keepFights();
}

// The turn of a character whose player is gone waits for the GM, whatever scene they view.
function tellAwayTurn(userId, s) {
  for (const gm of dms.keys()) {
    if (possessed.get(gm)?.ownerId === userId) continue; // they play it already
    send({
      to: gm, type: "away-notice",
      text: `It's ${s.character.name}'s turn in ${s.scene}, but ${s.players?.size ? "the player is disconnected" : "it belongs to no player"}. Click the character and press Play as, or press Next turn.`,
    });
  }
}

// Squares walked this turn, whoever plays the character: its player back again, or the
// GM, goes on with what is left.
// mount: the one they drive, if it has its own turn. told: what their client believes: { u: used, r: a count of its
// own that only grows, f: factor of the ground } (tellSteps).
function countSteps(sc, userId, s, mount, from, points, told) {
  const turn = turnIn(sc.name);
  if (!turn || !from) return;
  const mine = (f) => (mount ? f.enemy?.id === mount.id : s.enemy ? f.enemy?.id === s.tokenId : f.player?.userId === (s.ownerId || userId));
  // (somebody acts in between: their last steps before that)
  const f = mine(turn) ? turn : turn.waiting.findLast(mine);
  if (!f) return;
  const t = f.player || f.enemy;
  if (f.was && points.length) Object.assign(f.was.at, { x: points.at(-1)[0], z: points.at(-1)[1], y: points.at(-1)[3] ?? f.was.at.y });
  const key = riders.drives(sc, actorKey(userId, s)) ? enemyKey(riders.drives(sc, actorKey(userId, s)).id) : actorKey(userId, s);
  const map = groundFor(sc, key), y = from.y || 0;
  walked(t, map, [from.x, from.z, y], points.map((p) => [p[0], p[1], p[3] ?? y]));
  if (f !== turn) return;
  const [x, z, , h] = points.at(-1), at = Ground.factor(map, x, z, h ?? y);
  t.f = map && at !== Ground.factor(map, x, z, h ?? y, !dms.has(userId)) ? at : 0; // (what they know of, they count themselves)
  if (Number.isFinite(told.r)) t.seen = { user: userId, used: Number(told.u) || 0, raw: told.r, f: Number(told.f) || 0 };
  tellSteps(turn, t);
  measureWay(turn, t);
}

// Difficult ground (ground.js) for whoever this is: null = none, or it is nothing to them.
const easy = new Set(); // keys of those
const groundFor = (sc, key) => (sc.ground?.size && !easy.has(key) ? sc.ground : null);

// They went this way: moved = squares used up, extra = what the ground added to it, parts = their ways this turn, for
// a rules module that counts distance its own way.
function walked(t, map, from, path) {
  for (const { len, cost } of Ground.pieces(map, from, path)) {
    t.moved += cost;
    t.extra = (t.extra || 0) + cost - len;
  }
  if (!gameSystem.can.includes("distance")) return;
  const last = (t.parts ??= []).at(-1)?.at(-1);
  if (!last || Math.hypot(last[0] - from[0], last[1] - from[1]) > 0.02) t.parts.push([from]);
  t.parts.at(-1).push(...path);
}
const inMetres = (points) => points.map((p) => p.map((n) => n * Systems.METRES));
async function measureWay(turn, t) {
  if (!gameSystem.can.includes("distance") || t.measuring) return void (t.again = true);
  t.measuring = true;
  try {
    do {
      t.again = false;
      const parts = t.parts || [], n = parts.flat().length, extra = t.extra || 0;
      const metres = await foundry(Turns.measure, { ref: turnRef(t), parts: parts.map(inMetres), speed: t.speed });
      if (parts === t.parts && n === parts.flat().length) t.moved = metres / Systems.METRES + extra;
      else t.again = true;
    } while (t.again);
    if ((turn.player || turn.enemy) === t) tellSteps(turn, t);
  } catch (e) {
    console.warn("The rules module couldn't count a distance: " + e.message);
  } finally {
    t.measuring = false;
  }
}

// How much of the movement is used up: to the GMs, and to whoever walks if their screen counts something else (there
// is ground they don't know of, or the module counts its own way).
function tellSteps(turn, t) {
  const m = { type: "turn-moved", scene: turn.scene, turnId: turn.turnId, used: t.moved }, w = t.seen;
  for (const gm of dms.keys()) if (gm !== w?.user) send({ to: gm, ...m });
  if (w && (Math.abs(t.moved - w.used) > 0.05 || w.f !== t.f)) send({ to: w.user, ...m, raw: w.raw, f: t.f });
}

function sessionByToken(tokenId) {
  for (const [userId, s] of sessions) if (s.tokenId === tokenId) return [userId, s];
  return [null, null];
}

// "Play as": what a user acts as. The GM's possessed token, else their own character.
function actingSession(userId) {
  return possessed.get(userId) || sessions.get(userId);
}

// The actor for Foundry calls. A possessed enemy is an unlinked token: its own copy.
function actorRef(s) {
  return s.enemy ? { actorId: s.actorId, sceneId: s.sceneId, tokenId: s.tokenId } : { actorId: s.actorId };
}

// Trigger zones: a possessed enemy stands in them as that enemy, a possessed
// character as its own player.
function actorKey(userId, s) {
  return s.enemy ? enemyKey(s.tokenId) : playerKey(s.ownerId || userId);
}

function whoOf(userId, s) {
  return s.enemy ? { kind: "enemy", id: s.tokenId, name: null }
    : { kind: "player", userId: s.ownerId || userId, name: s.character.name };
}

// The GM stops playing a token (asked, or it went away); their client goes back to the GM view.
function endPossession(gm, reason) {
  possessed.delete(gm);
  pendingMoves.delete(gm);
  if (dms.has(gm)) {
    send({ to: gm, type: "unpossessed", reason });
    const view = dms.get(gm).view;
    if (view) stateOf(view).then((sc) => sendSceneState(gm, sc)).catch((e) => console.warn("Could not bring the GM's view up to date: " + e.message));
    tellNames(gm);
    broadcastPositions();
  } else tellPlaying(gm, reason); // a player goes back to the character they joined with
  flows.refresh();
}

function shownEnemies(name = shownName()) {
  return readPositions({ sceneId: syncSceneId, tokens: [], sceneTag: name }).then((r) => r.enemies);
}

// ---------- Status effects (status.js) ----------

const moveFactors = new Map(); // "p:<user id>" or "e:<token id>" -> what their effects do to walking (1 = nothing)
const icons = new Map(); // picture in Foundry -> where the game finds one it can read

// Whom the GM means, [{ userId } or { id }]; one that is gone is left out.
const statusRefs = (list) => (Array.isArray(list) ? list : []).flatMap((o) => (o?.id ? [{ sceneId: syncSceneId, tokenId: String(o.id) }]
  : sessions.has(String(o?.userId)) ? [{ actorId: sessions.get(String(o.userId)).actorId }] : []));

// Pictures of effects [{ img }] as the game can read them, as far as they are known. Those that aren't
// yet are looked up one by one meanwhile: never wait for that where positions are read, as a
// picture can lie on a server that doesn't answer. Returns a promise for the end of the search.
const seeking = new Map(); // picture -> promise
function gameIcons(list) {
  for (const { img: src } of list) {
    if (!src || icons.has(src) || seeking.has(src)) continue;
    seeking.set(src, foundry(F.artPaths, { list: [{ src }] }).then(([path]) => icons.set(src, path)).catch(() => {}).finally(() => seeking.delete(src)));
  }
  const wait = Promise.all(list.map((e) => seeking.get(e.img)));
  for (const e of list) e.img = icons.get(e.img) || "";
  return wait;
}

const moveFactor = (turn) => moveFactors.get(turn.player ? "p:" + turn.player.userId : "e:" + turn.enemy.id) ?? 1;
// How far whoever has the turn may walk, with the effects they have now. True if that changed. The GM may have
// changed it (turn-left): noLimit, adjust = squares more or less, fixed = squares where there was no limit.
function limitTurn(turn) {
  const one = turn.player || turn.enemy;
  if (!one) return false;
  const squares = one.noLimit ? NO_LIMIT : one.base >= NO_LIMIT ? one.fixed ?? NO_LIMIT : Math.max(0, one.base * moveFactor(turn) + (one.adjust || 0));
  if (squares === one.allowance) return false;
  one.allowance = squares;
  return true;
}

let namesChanged = false; // a name was shown, hidden or changed, here or in Foundry (broadcastPositions tells)
async function readPositions(arg) {
  const r = await foundry(F.getPositions, arg);
  const sc = states.get(arg.sceneTag);
  if (sc) behave.learn(sc, r.enemies);
  if (sc) riders.learn(sc, r.enemies);
  for (const p of r.players) moveFactors.set("p:" + p.userId, p.mv ?? 1);
  for (const e of r.enemies) moveFactors.set("e:" + e.id, e.mv ?? 1);
  for (const [key, on] of [...r.players.map((p) => ["p:" + p.userId, p.eg]), ...r.enemies.map((e) => ["e:" + e.id, e.eg])]) easy[on ? "add" : "delete"](key);
  gameIcons([...(r.fxs || []), ...r.enemies.flatMap((e) => (e.dead && e.fx) || [])]);
  for (const p of r.players) {
    const s = sessions.get(p.userId);
    if (s) s.groups = p.gr;
    delete p.gr;
  }
  for (const e of r.enemies) { // what they do by themselves and what groups they are in is the GM's business
    if (Behave.opensNone(e.bh)) e.nd = 1; // (whoever sends it somewhere has to know that shut doors are walls to it)
    delete e.bh;
    delete e.gr;
  }
  if (names.learn(r.enemies, arg.sceneTag)) namesChanged = true;
  return r;
}

// ---------- What everybody has in a turn (turns.js) ----------

// What the GM set: { "*": rules for everybody, "<scene>": rules for that scene }, each { character: change,
// creature: change }. Those of a single fight are on the fight (turn.rules).
let turnRules = {};
function readTurnRules(text) {
  try { return JSON.parse(text) || {}; } catch { return {}; }
}
const NO_LIMIT = 1e6; // squares

// Everything that changes a turn in this scene, the widest first.
function turnLayers(name) {
  const c = Number(config.turnMoveSquares);
  const move = Number.isFinite(c) && c > 0 ? { move: c * Systems.METRES } : {};
  return [{ character: move, creature: move }, turnRules["*"], turnRules[name], fights.get(name)?.rules].filter(Boolean);
}

// The turn that this user's character is in, if it is theirs now.
const turnOneOf = (userId) => { const t = turnOf(userId); return t ? t.player || t.enemy : null; };
const turnRef = (one) => (one.id ? enemyRef(one.id, "") : playerRef(one.userId));

function setBudget(one, b) {
  one.base = b.move === null ? NO_LIMIT : b.move / Systems.METRES;
  one.speeds = b.speeds.map((s) => ({ ...s, move: s.move === null ? NO_LIMIT : s.move / Systems.METRES }));
  one.speed = b.speed;
  one.counts = one.free ? b.counts.map((c) => ({ ...c, n: null })) : b.counts;
}
// Reads anew what whoever has the turn has (an item, an effect or the GM may have changed it).
async function readBudget(turn) {
  const one = turn.player || turn.enemy;
  if (!one) return;
  const now = () => JSON.stringify([one.base, one.counts, one.speeds, one.speed]), was = now(), speed = one.speed;
  setBudget(one, await foundry(Turns.read, { ref: turnRef(one), layers: turnLayers(turn.scene), used: one.used, speed }));
  const sc = stateNow(turn.scene), v = riders.drives(sc, one.id ? enemyKey(one.id) : playerKey(one.userId));
  if (v && !hasOwnTurn(turn.scene, v.id)) { // who drives gets as far as the vehicle does
    const its = await foundry(Turns.read, { ref: enemyRef(v.id, ""), layers: turnLayers(turn.scene), used: [], speed });
    setBudget(one, { ...its, counts: one.counts });
  }
  return limitTurn(turn) || was !== now();
}

// Whoever has the turn does something ("attack" or "use"): it counts from now on, so a second click can't slip in.
// Returns what gives it back (nothing was rolled), or throws if they can't any more. free: the GM does it, who
// decides how often: then it only counts as long as something is left.
async function pay(one, { scene, ref, what, itemId, action = null, free = false }) {
  if (!one) return null;
  const run = (one.paying || Promise.resolve()).then(async () => {
    const used = one.used;
    const { budget, cost } = await foundry(Turns.spend, { ref, what, itemId: itemId || "", action: action || { kind: what, itemId: itemId || "" }, used, layers: turnLayers(scene), speed: one.speed });
    one.counts = one.free ? budget.counts.map((c) => ({ ...c, n: null })) : budget.counts; // (the movement may be a mount's: readBudget)
    const entry = { what, itemId: itemId || "", action: action || { kind: what, itemId: itemId || "" }, cost };
    used.push(entry);
    return () => {
      if (used.includes(entry)) used.splice(used.indexOf(entry), 1);
      tellPaid(one, scene);
    };
  });
  one.paying = run.catch(() => {});
  return run.catch((e) => { if ((free || one.free) && !e.cut) return null; throw e; });
}

// What was done may give more movement in the same turn, or no longer does.
async function tellPaid(one, scene) {
  const turn = turnIn(scene);
  if (!turn || (turn.player || turn.enemy) !== one) return;
  await readBudget(turn).catch(() => false);
  if ((turn.player || turn.enemy) === one) broadcastTurn(scene);
}

// Any other button of the sheet (an ability test, one of the module's own such as Dash): the module says whether it
// takes something, and may give more movement for it in the same turn. Only modules that ask for it (`buttons`).
async function payButton(one, { ref, action, free = false }, work) {
  const scene = [...fights.values()].find((t) => [t, ...t.waiting].some((f) => one && (f.player || f.enemy) === one))?.scene;
  if (!scene || !gameSystem.can.includes("buttons")) return work();
  const unpay = await pay(one, { scene, ref, what: "button", itemId: action.itemId, action, free });
  try {
    return await work();
  } catch (e) {
    unpay?.();
    throw e;
  } finally {
    const turn = turnIn(scene);
    if (turn && (turn.player || turn.enemy) === one && (await readBudget(turn).catch(() => false) || one.used.at(-1)?.what === "button")) broadcastTurn(scene);
  }
}

// What using this item would change about turns, in a fight.
const giftOf = (scene, from, itemId) => (turnIn(scene) && itemId ? foundry(Turns.gift, { from, itemId }) : null);

// Something worked that changes how its targets' turns are (an item with a change "when it is used").
async function giveTurns(flow) {
  const turn = turnIn(flow.scene);
  if (!turn || flow.extra.gave || !flow.extra.gift) return;
  flow.extra.gave = true;
  const turns = [turn, ...turn.waiting.toReversed()]; // (Act now: one who isn't in the fight, or whose turn waits)
  const inFight = (ref) => [...turn.order, ...turns.map((f) => f.player || f.enemy)].some((o) => o && o.tokenId === (ref.tokenId || sessions.get(ref.userId)?.tokenId));
  const to = (flow.refs.targets?.length ? flow.refs.targets : [flow.refs.attacker]).filter((r) => !r.gone && inFight(r));
  const made = await foundry(Turns.give, { gift: flow.extra.gift, to });
  if (!made.length) return;
  for (const { ref } of made) turn.given.add(ref.tokenId || sessions.get(ref.userId)?.tokenId);
  const its = turns.filter((f) => f.player && f.player.userId === flow.refs.attacker.userId);
  (its.find((f) => f.turnId === flow.extra.turnId) || its[0])?.player.given.push(...made); // for Reset turn
  await broadcastPositions();
  await readBudget(turn);
  broadcastTurn(turn.scene);
}

// For the GM's window (client/turn_rules.gd).
async function turnRulesMessage(to, scene) {
  return { to, type: "turn-rules", scene, usual: await foundry(Turns.usualWords), all: turnRules["*"] || {}, here: turnRules[scene] || {}, fight: fights.has(scene) ? fights.get(scene).rules || {} : null,
    config: Number(config.turnMoveSquares) > 0 ? Number((Number(config.turnMoveSquares) * Systems.METRES).toFixed(2)) : null };
}

// ---------- Enemy orders (the DM's RTS controls) ----------
// The DM's client finds each way (client/pathfind.gd: around walls and solid objects,
// through doors, up and down stairs) and sends its corners as [x, z, height]. Here it
// is cut at the enemy's turn distance in turn-based mode, shut doors on it open as the
// creature gets there (a locked one stops it), the tokens move, and attacks at the end
// of a way run.

// This one's way as far as the movement left goes, or null if all of it does.
async function reachable(t, map, from, path) {
  const own = gameSystem.can.includes("distance"), left = Math.max(0, t.allowance - t.moved); // (slowed on the way: less than it has walked)
  const list = Ground.pieces(map, from, path, own ? 0.25 : Infinity);
  let sum = 0;
  for (const p of list) p.sum = sum += p.cost;
  if (own && list.length) {
    const parts = t.parts || [], last = parts.at(-1)?.at(-1), goesOn = last && Math.hypot(last[0] - from[0], last[1] - from[1]) <= 0.02;
    const all = await foundry(Turns.measure, { ref: turnRef(t), parts: [...parts, ...(goesOn ? [] : [[from]])].map(inMetres), speed: t.speed, tail: inMetres(list.map((p) => p.p)) });
    const base = t.moved - (t.extra || 0);
    let extra = 0;
    list.forEach((p, i) => { extra += p.cost - p.len; p.sum = all[i] / Systems.METRES - base + extra; });
  }
  const at = list.findIndex((p) => p.sum > left + 0.01);
  if (at < 0) return null;
  const a = at ? list[at - 1] : { p: from, sum: 0 }, b = list[at];
  const part = own ? 0 : Math.max(0, (left - a.sum) / (b.sum - a.sum));
  const out = list.slice(0, at).filter((p) => p.corner).map((p) => p.p);
  const end = a.p.map((n, i) => Math.round((n + (b.p[i] - n) * part) * 100) / 100), prev = out.at(-1) || from;
  if (Math.hypot(end[0] - prev[0], end[1] - prev[1]) > 0.05) out.push(end);
  return out;
}

const DOOR_REACH = 0.15; // ways lead through the middle of a door: this close to it = through it
const ENEMY_WALK_SPEED = 4; // squares a second, as the clients' ENEMY_SPEED (main.gd)
const DOOR_AHEAD = 0.35; // seconds a door opens before the creature is in it

function cleanPath(path) {
  const out = [];
  for (const p of Array.isArray(path) ? path : []) {
    const x = Number(p?.[0]), z = Number(p?.[1]), y = Number(p?.[2]);
    if (!Array.isArray(p) || !Number.isFinite(x) || !Number.isFinite(z)) break;
    out.push([x, z, Number.isFinite(y) ? Math.max(0, y) : 0]);
  }
  return out;
}

// Distance from (x, z) to the segment a..b.
function segDist(x, z, ax, az, bx, bz) {
  const dx = bx - ax, dz = bz - az;
  const l2 = dx * dx + dz * dz;
  const t = l2 > 0 ? Math.max(0, Math.min(1, ((x - ax) * dx + (z - az) * dz) / l2)) : 0;
  return Math.hypot(x - (ax + dx * t), z - (az + dz * t));
}

// The shut doors on a way from `from` ([x, z, y]): [{ key, d, i: the point after it, at:
// squares walked until there }].
function doorsOn(sc, from, path) {
  const out = [];
  let [px, pz, py] = from, along = 0;
  path.forEach(([qx, qz, qy], i) => {
    const step = Math.hypot(qx - px, qz - pz);
    for (const [key, d] of sc.doors) {
      if (d.kind === 0 || sc.doorOpen.has(key) || out.some((o) => o.key === key)) continue;
      if (d.y < Math.min(py, qy) - 0.6 || d.y > Math.max(py, qy) + 0.6) continue; // another level
      if (segDist(d.x, d.z, px, pz, qx, qz) > DOOR_REACH) continue;
      out.push({ key, d, i, at: along + Math.min(step, Math.hypot(d.x - px, d.z - pz)) });
    }
    along += step;
    px = qx; pz = qz; py = qy;
  });
  return out.sort((a, b) => a.at - b.at);
}

// The first `far` squares of a way.

// Everybody sees the creature walk; doors open and triggers go off on the way.
const doorTimers = new Map(); // enemy id -> timers of the doors on its way
function walkEnemy(sc, id, from, path, speed) {
  (doorTimers.get(id) || []).forEach(clearTimeout); // it goes another way now
  speed = riders.slowed(sc, enemyKey(id), speed);
  behave.walks(sc, id, from, path, speed);
  send({ to: "all", type: "enemy-path", scene: sc.name, id, points: path, speed });
  const b = sc.beings.get(id);
  doorTimers.set(id, b && !behave.opens(b) ? [] : doorsOn(sc, from, path).filter((o) => !o.d.lock).map((o) => setTimeout(() => {
    const d = sc.doors.get(o.key);
    if (d && !d.lock && !sc.doorOpen.has(o.key)) setDoor(sc, o.key, true);
  }, Math.max(0, o.at / speed - DOOR_AHEAD) * 1000)));
}

// ---------- The GM walks a player's character ----------
// The bot takes the steps in the player's place, ten a second as their client would, so
// everybody (their own client too: `led`) replays them and doors and triggers go off on the
// way. Meanwhile what the player's client sends about their place doesn't count. Turns
// don't matter: it costs no movement.
const led = new Map(); // character key -> its walk; anything that puts it elsewhere ends it (jumped)
const LED_SEND = 200; // ms between two messages, as the clients send theirs

// Points [x, z, facing, y] a tenth of a second apart along a way, the last one at its end.
function walkSamples(from, path, speed) {
  const out = [], step = speed / 10;
  let [px, pz, py] = from, along = 0, next = step, face = 0;
  for (const [x, z, y] of path) {
    const l = Math.hypot(x - px, z - pz);
    if (l > 0) face = Math.atan2(-(x - px), -(z - pz));
    for (; l > 0 && next < along + l; next += step) {
      const t = (next - along) / l;
      out.push([px + (x - px) * t, pz + (z - pz) * t, face, py + (y - py) * t]);
    }
    along += l;
    px = x; pz = z; py = y;
  }
  if (path.length) out.push([px, pz, face, py]);
  return out.map((p) => p.map((n) => Math.round(n * 100) / 100));
}

// Where the GM puts the character whose turn it is counts for "Reset turn".
function turnStartsAt(key, s) {
  const p = turnIn(s.scene)?.player;
  if (p && p.userId === key) p.start = { x: s.at.x, z: s.at.z, y: s.at.y };
}

function leadPlayer(sc, key, order, notes) {
  const s = sessions.get(key);
  if (!s) { notes.push("That character isn't in the game."); return; }
  if (s.scene !== sc.name) { notes.push(s.character.name + " is in another scene."); return; }
  const seen = cleanPath([order.from])[0];
  let path = cleanPath(order.path);
  if (!path.length) { notes.push(s.character.name + " got no usable way."); return; }
  // The GM sees them a moment late; a token moved in Foundry is where the GM sees it.
  const at = s.at || s.position;
  const from = at && (!seen || Math.hypot(at.x - seen[0], at.z - seen[1]) < 3) ? [at.x, at.z, at.y || 0] : seen;
  if (!from) return;
  const doors = doorsOn(sc, from, path);
  const locked = doors.find((o) => o.d.lock);
  if (locked) {
    notes.push(s.character.name + " stopped at a locked door" + (locked.d.name ? ' ("' + locked.d.name + '").' : "."));
    path = path.slice(0, locked.i);
    if (!path.length) return;
  }
  jumped(key, { x: from[0], z: from[1], y: from[2] });
  const speed = riders.slowed(sc, playerKey(key), order.speed || ENEMY_WALK_SPEED);
  const points = walkSamples(from, path, speed), who = whoOf(key, s), me = { follow: !!order.follow }, began = Date.now();
  led.set(key, me);
  let done = 0, written = began;
  const step = () => {
    if (led.get(key) !== me) return clearInterval(timer);
    if (sessions.get(key) !== s || s.scene !== sc.name) { // left, or shown another scene
      led.delete(key);
      return clearInterval(timer);
    }
    const now = Date.now();
    const upTo = Math.min(points.length, (Math.floor((now - began) / LED_SEND) + 1) * (LED_SEND / 100));
    const part = points.slice(done, upTo);
    if (!part.length) return;
    done = upTo;
    const last = done >= points.length;
    send({ to: "all", type: "path", scene: sc.name, userId: key, points: part, led: last ? 2 : 1 });
    for (const o of doors) {
      const d = sc.doors.get(o.key);
      if (o.at <= (done / 10 + DOOR_AHEAD) * speed && d && !d.lock && !sc.doorOpen.has(o.key)) setDoor(sc, o.key, true);
    }
    for (const [x, z, face, y] of part) {
      s.at = { x, z, y };
      s.rot = face;
      zoneUpdate(sc, playerKey(key), x, z, y, who);
      if (led.get(key) !== me) return clearInterval(timer); // a trigger put them elsewhere
    }
    for (const p of possessed.values()) if (p.ownerId === key) { p.at = s.at; p.rot = s.rot; }
    turnStartsAt(key, s);
    reachCheckpoint(s, checkpointAt(sc, s.at.x, s.at.z, s.at.y));
    if (last) {
      led.delete(key);
      clearInterval(timer);
    }
    if (last || now - written >= 1000) {
      written = now;
      foundry(F.moveToken, { scene: sc.name, sceneId: s.sceneId, tokenId: s.tokenId, ...s.at, rot: s.rot })
        .catch((e) => console.warn(`Could not move ${s.character.name}: ${e.message}`));
    }
  };
  const timer = setInterval(step, LED_SEND);
  step();
}

// What an order comes to: { path, from, end, spent, short } or null (then notes say why).
async function planOrder(sc, order, positions, notes) {
  const id = String(order.id || "");
  const turn = turnFor(sc.name, id); // one that isn't in the fight goes where it likes
  const e = positions.enemies.find((en) => en.id === id);
  if (!e) { notes.push("That creature isn't in this scene."); return null; }
  if (e.dead && !(turn?.waiting.length && turn.enemy?.id === id)) { notes.push(e.name + " is dead."); return null; } // (the GM may let it act now)
  if (turn && !(turn.enemy && turn.enemy.id === id)) {
    notes.push("It isn't " + e.name + "'s turn.");
    return null;
  }
  // From where the DM sees it: it may still be on its way somewhere.
  const from = cleanPath([order.from])[0] || [e.x, e.z, e.y || 0];
  let path = cleanPath(order.path);
  if ((order.attack || order.strike) && waitsOutside(sc.name, id)) {
    notes.push(e.name + OUTSIDE);
    if (!path.length) return null; else order = { ...order, attack: null, strike: null };
  }
  if (!path.length && !order.attack && !order.strike) { notes.push(e.name + " got no usable way."); return null; }
  let short = false;
  const b = sc.beings.get(id), opens = !b || behave.opens(b);
  const locked = doorsOn(sc, from, path).find((o) => o.d.lock || !opens);
  if (locked) {
    notes.push(e.name + (locked.d.lock ? " stopped at a locked door" : " stopped at a shut door (it doesn't open doors)") + (locked.d.name ? ' ("' + locked.d.name + '").' : "."));
    path = path.slice(0, locked.i);
    short = true;
  }
  if (turn && turn.enemy) {
    const cut = await reachable(turn.enemy, groundFor(sc, enemyKey(id)), from, path);
    if (cut) {
      path = cut;
      notes.push(e.name + " stopped: no movement left this turn.");
      short = true;
    }
  }
  const at = path.length ? path[path.length - 1] : [e.x, e.z, e.y || 0];
  const prev = path.length > 1 ? path[path.length - 2] : from;
  const rot = path.length ? Math.round(Math.atan2(-(at[0] - prev[0]), -(at[1] - prev[1])) * 100) / 100 : Number(e.rot) || 0;
  return { id, e, order, turn, from, path, at, rot, short };
}

// ---------- Followers ----------
// Creatures are behave.js's; here the player characters nobody is in that were told to follow,
// and what players tell the ones that belong to them.

// Where the player among `users` is whom a creature or character of theirs follows: in whoever they
// play right now. A character whose player is gone is followed while a GM plays it. last goes first.
// of: the characters it belongs to (followers.js). While its player is in another character it stays with its own.
function leaderAmong(sc, users, last, but = "", of = "") {
  const its = of ? JSON.parse(of) : {};
  for (const u of [...users].sort((a, b) => (b === last) - (a === last))) {
    let s = isHere(u) ? actingSession(u) : [...possessed.values()].some((p) => p.ownerId === u) ? sessions.get(u) : null;
    let own = "";
    if (its[u] && s && !s.enemy && s.actorId !== its[u]) {
      [own, s] = [...sessions].find(([, o]) => o.actorId === its[u] && !o.bodyElsewhere) || ["", null];
    }
    const at = s && s.scene === sc.name && (s.at || s.position);
    if (at) {
      const key = own ? playerKey(own) : isHere(u) ? actorKey(u, s) : playerKey(u);
      return key === but ? null : { key, x: at.x, z: at.z, y: at.y || 0 };
    }
  }
  return null;
}

// A free spot beside a character, as good as the bot knows (the walls only the clients know).
// (freeSpots asks one of them.)
const besideOf = (at, i = 0) => ({ x: Math.round((at.x + Math.cos(i * 2.4) * 0.5) * 100) / 100, z: Math.round((at.z + Math.sin(i * 2.4) * 0.5) * 100) / 100, y: at.y || 0 });

// Whom a creature follows was put somewhere else (teleported, dragged by the GM): it goes along.
let brought = 0;
async function bringAlong(sc, b, lead) {
  if (b.bringing) return;
  b.bringing = true;
  const [at] = await freeSpots(sc, [besideOf(lead, ++brought)], lead).finally(() => { b.bringing = false; });
  if (sc.beings.get(b.id) !== b || b.dead) return;
  creatureJumped(sc, b.id, at);
  zoneUpdate(sc, enemyKey(b.id), at.x, at.z, at.y, null);
  writeTokens([{ id: b.id, ...at, rot: b.rot }]).then(broadcastPositions).catch((e) => console.warn(b.name + " could not go along: " + e.message));
}

// Where those who are put at these places really come to stand: on the floor there, and beside `from` not in
// a cave's wall. Only a client knows that; if none answers, the places stay as they are.
async function freeSpots(sc, list, from = null) {
  const r2 = (n) => Math.round((n || 0) * 100) / 100;
  const msg = await askClient(sc, { type: "place-get", spots: list.map((p) => ({ x: r2(p.x), z: r2(p.z), y: r2(p.y), ...(from ? { from: [r2(from.x), r2(from.z), r2(from.y)] } : {}) })) }, 3000);
  return list.map((p, i) => {
    const a = msg?.spots?.[i];
    return Array.isArray(a) && a.length === 3 && a.every(Number.isFinite) ? { ...p, x: a[0], z: a[1], y: Math.max(0, a[2]) } : p;
  });
}

// The characters nobody is in that follow; every tick.
async function followTick(sc) {
  if (!isLive(sc.name) || turnIn(sc.name) || sc.pausing || sc.trip?.on || (sc.calm || 0) > Date.now()) return;
  const asks = [];
  for (const [key, s] of sessions) {
    if (!s.follow || s.scene !== sc.name || riders.vehicleOf(sc, playerKey(key)) || s.asking || s.bodyElsewhere || downNow.get(key) || playerIn(key, "") || [...possessed.values()].some((p) => p.ownerId === key)) continue;
    const walk = led.get(key);
    if (walk && !walk.follow) continue; // the GM walks it
    const lead = leaderAmong(sc, s.extra ? s.players || [] : [key], s.lead, playerKey(key));
    const at = s.at || s.position;
    if (!lead || !at) continue;
    const what = Behave.follows((s.after = s.after || {}), { ...at, y: at.y || 0 }, lead, Date.now(), !!walk, (s.keep = Behave.place(sc, lead.key, playerKey(key))));
    if (what === "jump") {
      s.asking = true;
      const [to] = await freeSpots(sc, [besideOf(lead, ++brought)], lead).finally(() => { s.asking = false; });
      if (sessions.get(key) !== s || s.scene !== sc.name || playerIn(key, "")) continue;
      jumped(key, to);
      zoneUpdate(sc, playerKey(key), to.x, to.z, to.y, null);
      foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, ...to, rot: s.rot }).catch(() => {});
      send({ to: "all", type: "teleport", scene: s.scene, userId: key, ...to });
    }
    if (what === "go") asks.push({ key, s, lead, at });
  }
  if (!asks.length) return;
  for (const a of asks) a.s.asking = true;
  const r2 = (n) => Math.round(n * 100) / 100;
  const list = await askRoutes(sc, asks.map(({ key, s, lead, at }) => ({ id: "p:" + key, userId: key, from: [r2(at.x), r2(at.z), r2(at.y || 0)], follow: [r2(lead.x), r2(lead.z), r2(lead.y)], lead: lead.key, keep: s.keep })))
    .finally(() => { for (const a of asks) a.s.asking = false; });
  for (const { key, s } of asks) {
    const r = list.find((o) => o.id === "p:" + key);
    if (!r?.start || !r.points.length || sessions.get(key) !== s || !s.follow || turnIn(sc.name) || playerIn(key, "") || (led.has(key) && !led.get(key).follow)) continue;
    const far = Behave.wayLength(r.start, r.points);
    if (far >= 0.2) leadPlayer(sc, key, { from: r.start, path: r.points, speed: Behave.pace(far), follow: true }, []);
  }
}

// They stop following where they are (a fight begins, or they were told to stay).
function haltFollower(key) {
  const s = sessions.get(key);
  if (!s || !led.get(key)?.follow) return;
  led.delete(key);
  if (s.at) foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, ...s.at, rot: s.rot }).catch(() => {});
}

// What a creature does by itself is changed, and kept on its token.
async function setBehave(sc, b, change) {
  b.own = Behave.clean(change, b.own);
  b.text = JSON.stringify(b.own);
  await foundry(F.behaveSet, { sceneId: syncSceneId, list: [{ id: b.id, behave: b.text }] });
  await behave.changed(sc, [b]);
}
// It has a new owner: one that was told to stay follows again.
async function followAnew(tokenId, userId) {
  for (const sc of states.values()) {
    const b = sc.beings.get(tokenId);
    if (!b) continue;
    b.lead = userId;
    if (b.own?.move === "stay") await setBehave(sc, b, { move: "" });
    else if (b.held) behave.release(sc, [b]);
  }
}

// msg: { do: follow | stay | go | give, who: [{ tokenId } or { actorId, path? }] (none = all of them), player: a user id }
async function partyOrder(from, msg) {
  await refreshParties();
  const sc = stateNow(sessions.get(from)?.scene || shownName());
  const what = String(msg.do || "");
  const want = Array.isArray(msg.who) ? msg.who : null;
  const mine = partyOf(from).filter((c) => c.here && !c.dead && (want ? !c.by && want.some((w) => (c.tokenId ? w?.tokenId === c.tokenId : !w?.tokenId && w?.actorId === c.actorId)) : !c.current && !c.by));
  if (!mine.length) throw new Error(want ? "That character isn't yours to tell, or isn't in this scene." : "You have no followers here.");
  if (what === "give") {
    const to = String(msg.player || "");
    if (!isHere(to) || to === from) throw new Error("That player isn't here.");
    if (sessions.get(to).scene !== sc.name) throw new Error(sessions.get(to).character.name + " is in another scene.");
    const notes = [];
    for (const c of mine) {
      if (!c.tokenId) throw new Error("A player's character can only be given away by the GM.");
      if (c.current) throw new Error("Go back to your own character first.");
      await foundry(F.charOwners, { sceneId: syncSceneId, actorId: "", tokenId: c.tokenId, userId: to, on: true, character: characterNow(to) });
      await foundry(F.charOwners, { sceneId: syncSceneId, actorId: "", tokenId: c.tokenId, userId: from, on: false });
      await followAnew(c.tokenId, to);
      notes.push(c.name);
    }
    const names = notes.join(", "), giver = sessions.get(from).character.name, taker = sessions.get(to).character.name;
    console.log(`${giver} gave ${names} to ${taker}.`);
    send({ to: from, type: "char-result", text: `${names} now follows ${taker}.` });
    send({ to, type: "away-notice", text: `${giver} gave you ${names}: yours to play and to tell what to do.` });
    for (const gm of dms.keys()) send({ to: gm, type: "away-notice", text: `${giver} gave ${names} to ${taker}.` });
    await refreshParties();
    await broadcastPositions();
    return;
  }
  if (what === "ranges") { // how far the picked ones can attack: their player's game finds them a spot
    const list = await foundry(F.enemyRanges, { sceneId: syncSceneId, ids: mine.map((c) => c.tokenId || c.actorId) });
    send({ to: from, type: "party-ranges", list });
    return;
  }
  if (!["follow", "stay", "go", "attack"].includes(what)) return;
  const goes = what === "go" || what === "attack", fight = goes && turnIn(sc.name);
  const asked = (c) => want?.find((w) => (c.tokenId ? w.tokenId === c.tokenId : w.actorId === c.actorId)) || {};
  // In a fight a creature goes and attacks on its own turn, as far as it can; a character has to be played.
  if (fight) for (const c of mine) if (!c.tokenId || !turnFor(sc.name, c.tokenId)) throw new Error(c.name + " can't be told that in a fight: play them on their turn.");
  const target = what === "attack" ? await targetRef(sc.name, { targetUserId: msg.target?.userId, targetId: msg.target?.id }) : null;
  const strike = (c, attacker, turnPlayer) => async () => {
    if (asked(c).reached !== true) { notes.push(c.name + " can't get close enough."); return; }
    try {
      await startAttack({ scene: sc.name, by: from, itemId: "", light: asked(c).light, attacker, target, turnPlayer, face: await facing(sc.name, attacker, target) });
    } catch (e) {
      notes.push(c.name + " can't attack: " + pageError(e).replace(c.name + ": ", ""));
    }
  };
  const notes = [], orders = [];
  for (const c of mine) {
    const b = c.tokenId ? sc.beings.get(c.tokenId) : null;
    const s = c.tokenId ? null : sessions.get(c.userId);
    if (b) {
      b.lead = from;
      if (!fight) await setBehave(sc, b, what === "follow" ? { move: "follow", whom: "" } : { move: "stay" });
    } else if (s) {
      s.lead = from;
      s.after = null;
      if (s.follow !== (what === "follow")) {
        s.follow = what === "follow";
        await foundry(F.setFollow, { actorId: s.actorId, on: s.follow });
      }
      if (!s.follow) haltFollower(c.userId);
    }
    if (goes) {
      const path = asked(c).path || [];
      if (b) orders.push({ id: b.id, path, from: (({ x, z, y }) => [x, z, y || 0])(behave.where(b)), strike: target && strike(c, enemyRef(b.id, c.name), turnFor(sc.name, b.id)?.enemy) });
      else if (s) {
        if (path.length) leadPlayer(sc, c.userId, { path, from: [] }, notes);
        if (target) await strike(c, playerRef(c.userId), null)();
      }
    }
  }
  if (orders.length) await runEnemyOrders(sc, orders, await readPositions({ sceneId: syncSceneId, tokens: [], sceneTag: sc.name }), notes);
  const names = mine.map((c) => c.name).join(", ");
  send({ to: from, type: "char-result", text: notes.length ? notes.join(" ") : names + (what === "follow" ? (mine.length > 1 ? " follow you." : " follows you.") : what === "stay" ? (mine.length > 1 ? " stay here." : " stays here.") : target ? (mine.length > 1 ? " attack." : " attacks.") : " on the way there.") });
  for (const u of [...sessions.keys()]) if (isHere(u)) tellParty(u);
}

async function runEnemyOrders(sc, orders, positions, notes) {
  const plans = [];
  for (const o of orders) plans.push(await planOrder(sc, o, positions, notes));
  for (const p of plans.splice(0)) if (p) plans.push(p);
  for (const p of plans) { // a mount on its own turn: its rider is taken along
    if (!p.order.lead || !p.path.length) continue;
    if (p.turn?.enemy) {
      const t = p.turn.enemy, w = t.seen?.user === p.order.lead ? t.seen : { user: p.order.lead, raw: 0 };
      walked(t, groundFor(sc, enemyKey(p.id)), p.from, p.path);
      t.seen = { ...w, used: -1 }; // their screen doesn't know of these steps
      tellSteps(p.turn, t);
      measureWay(p.turn, t);
    }
    leadPlayer(sc, p.order.lead, { from: p.from, path: p.path, speed: p.order.speed }, notes);
  }
  const walks = plans.filter((p) => p.path.length && !p.order.lead);
  for (const p of plans) soon.delete(p.id);
  await behave.halt(sc, plans.filter((p) => !p.path.length).map((p) => sc.beings.get(p.id)).filter(Boolean));
  for (const p of plans) behave.held(sc, p.id); // the GM leads it now
  if (walks.length) {
    const gone = await foundry(F.enemiesMove, {
      sceneId: syncSceneId, list: walks.map((p) => ({ id: p.id, x: p.at[0], z: p.at[1], y: p.at[2], rot: p.rot })),
    });
    for (const p of walks) {
      if (gone.includes(p.id)) { notes.push(p.e.name + " no longer exists."); p.gone = true; continue; }
      riders.getOff(sc, enemyKey(p.id)); // it walks: off its seat
      if (p.turn && p.turn.enemy) { // paid once the move worked
        walked(p.turn.enemy, groundFor(sc, enemyKey(p.id)), p.from, p.path);
        measureWay(p.turn, p.turn.enemy);
      }
      sc.movedFrom.delete(p.id); // the GM's own place for it counts now
      walkEnemy(sc, p.id, p.from, p.path, ENEMY_WALK_SPEED);
      // Trigger zones go by square: count every square the way passes.
      let [zx, zz, zy = p.path[0]?.[2]] = p.from;
      for (const [x, z, y] of p.path) {
        const n = Math.max(1, Math.ceil(Math.hypot(x - zx, z - zz) / 0.25));
        for (let k = 1; k <= n; k++) {
          zoneUpdate(sc, enemyKey(p.id), zx + ((x - zx) * k) / n, zz + ((z - zz) * k) / n, zy + ((y - zy) * k) / n, { kind: "enemy", id: p.id, name: null });
        }
        zx = x; zz = z; zy = y;
      }
    }
  }
  for (const p of plans) {
    if (!(p.order.attack || p.order.strike) || p.gone) continue;
    // Stopped short: what was measured for the end of the way doesn't hold there.
    if (p.short) notes.push(p.e.name + " didn't get there, so no attack yet.");
    else if (p.order.strike) await p.order.strike();
    else await enemyAttack(sc, p.id, p.e.name, { x: p.at[0], z: p.at[1] }, p.order.attack, notes, p.order.light);
  }
}

async function enemyAttack(sc, id, name, at, victim, notes, rawLight, by) {
  const turn = turnIn(sc.name);
  const turnPlayer = turn && turn.enemy && turn.enemy.id === id ? turn.enemy : null;
  let pos = null;
  if (victim && typeof victim === "object") {
    if (victim.id === id) { notes.push(name + " can't attack itself."); return; }
  } else {
    const s = sessions.get(String(victim || ""));
    if (!s) { notes.push("That player has left."); return; }
    if (s.scene !== sc.name) { notes.push(s.character.name + " is in another scene."); return; }
    await flushMoves(); // the player's latest steps
    pos = await foundry(F.tokenPosition, { sceneId: s.sceneId, tokenId: s.tokenId });
    if (!pos) { notes.push("That player has left."); return; }
  }
  try {
    if (victim && typeof victim === "object") {
      const attacker = enemyRef(id, name), target = await targetRef(sc.name, { targetId: victim.id });
      await startAttack({
        scene: sc.name, by, itemId: "", light: rawLight, attacker, target, turnPlayer,
        face: await facing(sc.name, attacker, target),
      });
    } else {
      await startAttack({
        scene: sc.name, by, itemId: "", light: rawLight, attacker: enemyRef(id, name), target: playerRef(String(victim || "")),
        turnPlayer,
        face: [{ tokenId: id, rot: Math.round(Math.atan2(-(pos.x - at.x), -(pos.z - at.z)) * 100) / 100 }],
      });
    }
  } catch (e) {
    notes.push(name + " can't attack: " + pageError(e).replace(name + ": ", ""));
  }
}

// ---------- Attacks and other rolls in steps (flows.js) ----------

const playerRef = (userId) => {
  const s = sessions.get(userId);
  if (!s) throw new Error("That player has left.");
  return { key: "p:" + userId, userId, actorId: s.actorId, name: s.character.name };
};
const enemyRef = (tokenId, name) => ({ key: "e:" + tokenId, tokenId, sceneId: syncSceneId, enemy: true, name });

// Whom a message is aimed at: a player's character (targetUserId) or a creature (targetId) of this scene.
async function targetRef(scene, msg) {
  if (msg.targetUserId) {
    const ref = playerRef(String(msg.targetUserId));
    if (sessions.get(ref.userId).scene !== scene) throw new Error(ref.name + " is in another scene.");
    return ref;
  }
  const e = (await shownEnemies(scene)).find((en) => en.id === String(msg.targetId || ""));
  if (!e) throw new Error("That character isn't in this scene.");
  return enemyRef(e.id, e.name);
}

// The targets of an ability, [{ userId } or { id }]; one that is no longer here is left out.
async function targetRefs(scene, list) {
  const out = [];
  for (const o of Array.isArray(list) ? list : []) {
    const ref = await targetRef(scene, { targetUserId: o?.userId, targetId: o?.id }).catch(() => null);
    if (ref && !out.some((r) => r.key === ref.key)) out.push(ref);
  }
  return out;
}

// How far and how clear the way to each target is, as the client that saw the scene measured it.
const sightOf = (raw) => ({ dist: Number.isFinite(raw?.dist) ? raw.dist : null, los: raw?.los !== false });
const sights = (msg) => (Array.isArray(msg.light) ? msg.light : []).map(sightOf);

// Weather, and who is inside, for the rules (attack and use).
const usePlace = (scene, msg) => ({ weather: weatherInfo(stateNow(scene)), attacker: { inside: yesNo(msg.inside) },
  targets: (Array.isArray(msg.light) ? msg.light : []).map((l) => ({ inside: yesNo(l?.in?.[1]) })) });

// What Foundry's page threw comes with a prefix and a stack: only the sentence is for the screen.
const pageError = (e) => String(e.message).replace(/^page\.evaluate: (\w*Error: )?/, "").split("\n    at ")[0];

// The character or creature that this user acts as.
const refOf = (userId, s) => (s.enemy ? enemyRef(s.tokenId, s.character.name) : playerRef(s.ownerId || userId));

// Creatures turn to whoever they fight: [{ tokenId, rot }].
async function facing(scene, a, b) {
  const enemies = await shownEnemies(scene);
  const at = (ref) => (ref.userId ? sessions.get(ref.userId)?.at || sessions.get(ref.userId)?.position : enemies.find((e) => e.id === ref.tokenId));
  const p = at(a), q = at(b);
  if (!p || !q || Math.hypot(q.x - p.x, q.z - p.z) < 0.01) return [];
  const rot = (x, z) => Math.round(Math.atan2(-x, -z) * 100) / 100;
  return [[a, q.x - p.x, q.z - p.z], [b, p.x - q.x, p.z - q.z]].filter(([ref]) => ref.enemy).map(([ref, x, z]) => ({ tokenId: ref.tokenId, rot: rot(x, z) }));
}

const flows = require("./flows.js")({
  send, sessions, possessed, dms, playersOf,
  hiddenNow: () => hideRolls,
  onChange: () => keepFights(),
  onShow: (s, hidden) => logLine(s.text, !!s.good, hidden),
  step: ({ hidden, name, of, ...arg }) => aside(of, () => withDice(F.flowStep, arg, { hidden, name })),
  onStep: onFlowStep,
  // Called off before anything was rolled: the attack isn't used up.
  onEnd: (flow, r) => {
    for (const ref of [flow.refs.attacker, flow.refs.target, ...(flow.refs.targets || [])]) if (ref) flowEnded.set(ref.key, Date.now());
    if (flow.extra.fight) return void initiativeDone(flow);
    if (!r && !flow.rolled) flow.extra.unpay?.();
  },
});

// Somebody attacks somebody. turnPlayer: whose turn it is in turn-based mode (pay).
// Returns once the first question is out (or the attack is over); throws if it can't be made.
async function startAttack({ scene, by, attacker, target, itemId, light, face, turnPlayer, free }) {
  const unpay = await pay(turnPlayer, { scene, ref: attacker, what: "attack", itemId, free });
  let flow;
  try {
    const vision = async (ref) => (ref.userId ? sessions.get(ref.userId)?.vision
      : foundry(F.tokenVision, { sceneId: syncSceneId, tokenId: ref.tokenId }).catch(() => null));
    await dropsIt(scene, attacker, itemId);
    flow = await flows.begin({
      kind: "attack", args: { itemId, sight: sightOf(light), place: { weather: weatherInfo(stateNow(scene)),
        attacker: { inside: yesNo(light?.in?.[0]) }, target: { inside: yesNo(light?.in?.[1]) } } }, refs: { attacker, target }, scene, by, face,
      light: lightInfo(light, await vision(attacker), await vision(target), stateNow(scene).lighting),
      extra: { unpay, turnId: turnIn(scene)?.turnId || null },
    });
  } catch (e) {
    unpay?.(); // no roll was made: keep the attack
    throw e;
  }
  if (unpay) await tellPaid(turnPlayer, scene);
  return flow;
}

// Somebody uses a power, a feat or an item, on others or on nobody.
async function startUse({ scene, by, itemId, msg, attacker, targets, turnPlayer, free }) {
  const unpay = await pay(turnPlayer, { scene, ref: attacker, what: "use", itemId, free });
  let flow;
  try {
    flow = await flows.begin({ kind: "use", args: { itemId, sight: sights(msg), place: usePlace(scene, msg) }, scene, by, refs: { attacker, targets },
      extra: { unpay, gift: await giftOf(scene, attacker, itemId), turnId: turnIn(scene)?.turnId || null } });
  } catch (e) {
    unpay?.();
    throw e;
  }
  if (unpay) await tellPaid(turnPlayer, scene);
  return flow;
}

// ---- Areas (client/area.gd draws and aims them) ----

// An area as a client sends it, or null: its shape in squares, and what is known of the spot it was aimed at.
function areaOf(raw) {
  const n = (v, or) => (Number.isFinite(v) ? v : or);
  const shape = ["circle", "cone", "line"].find((k) => k === raw?.shape);
  if (!shape || !(n(raw.size, 0) > 0)) return null;
  return { shape, size: raw.size, self: !!raw.self, walls: raw.walls !== false,
    ...(shape === "cone" ? { angle: Math.max(1, Math.min(360, n(raw.angle, 53))) } : {}), ...(shape === "line" ? { width: Math.max(0, n(raw.width, 1)) } : {}) };
}

// Somebody attacks, or uses something, on an area. Who is in it is worked out by the client that saw the scene
// (msg.targets), as are the walls. The rules make one flow of it, and one for each in it after that.
async function startArea({ scene, by, kind, attacker, itemId, msg, turnPlayer = null, free }) {
  const area = areaOf(msg.area);
  if (!area) throw new Error("That area has no size.");
  if (!gameSystem.can.includes("area")) throw new Error("The rules for this game system know no areas.");
  const unpay = await pay(turnPlayer, { scene, ref: attacker, what: kind, itemId, free });
  let flow;
  try {
    const raws = Array.isArray(msg.light) ? msg.light : [];
    const targets = [], lights = [];
    for (const [i, o] of (Array.isArray(msg.targets) ? msg.targets : []).entries()) {
      const ref = await targetRef(scene, { targetUserId: o?.userId, targetId: o?.id }).catch(() => null);
      if (!ref || targets.some((t) => t.key === ref.key)) continue; // gone a moment ago
      targets.push(ref);
      lights.push(raws[i] || {});
    }
    const visionOf = async (ref) => (ref.userId ? sessions.get(ref.userId)?.vision
      : foundry(F.tokenVision, { sceneId: syncSceneId, tokenId: ref.tokenId }).catch(() => null));
    if (kind === "attack") await dropsIt(scene, attacker, itemId);
    const mine = await visionOf(attacker);
    const infos = [];
    for (const [i, t] of targets.entries()) infos.push(lightInfo(lights[i], mine, await visionOf(t), stateNow(scene).lighting));
    flow = await flows.begin({
      kind, args: { itemId, area: { ...area, ...sightOf(msg.area) }, sight: lights.map(sightOf), place: usePlace(scene, { ...msg, light: lights }) },
      refs: { attacker, targets }, scene, by, areaLights: infos, extra: { unpay, gift: kind === "use" ? await giftOf(scene, attacker, itemId) : null, turnId: turnIn(scene)?.turnId || null },
      // Everybody sees where it went, once the rules have let it happen.
      begun: () => send({ to: "all", type: "area", scene, by: { userId: attacker.userId || "", id: attacker.enemy ? attacker.tokenId : "" }, area,
        at: [0, 1, 2].map((i) => Number(msg.area.at?.[i]) || 0), way: Number(msg.area.way) || 0, attack: kind === "attack" }),
    });
  } catch (e) {
    unpay?.();
    throw e;
  }
  if (unpay) await tellPaid(turnPlayer, scene);
  return flow;
}

// A hidden attack: everyone sees the blow and what it did, not what was rolled for it.
const whatIsSeen = ({ weapon, ranged, act, area, hit, damage, hp, maxHp, dead }) => ({ hidden: true, weapon, ranged, act, area, hit, damage, hp, maxHp, dead });

// After every step: sheets change (Omens, ammo, HP), and an attack may be decided.
async function onFlowStep(flow, r) {
  if (flow.own) return; // initiative
  // For a script that waits for it (startScript).
  if (r.result) flow.hit = !!r.result.hit;
  if (r.worked) flow.worked = true;
  flow.damage = (flow.damage || 0) + (Number(r.result?.damage) || 0) + (r.changes || []).reduce((n, c) => n + Math.abs(c.amount), 0);
  const { attacker, target } = flow.refs;
  const side = (ref) => ({ userId: ref.userId || "", id: ref.enemy ? ref.tokenId : "", name: ref.name });
  const log = (changes, targetName) => {
    const attackId = String(nextAttackId++);
    attackLog.set(attackId, {
      changes, attacker: attacker.name, targetName, userId: attacker.userId || "", scene: flow.scene, turnId: flow.extra.turnId, flowId: flow.id,
    });
    return attackId;
  };
  if (r.thrown) await throws.land(flow, r.thrown).catch((e) => send({ to: flow.by, type: "error", message: pageError(e) }));
  if (r.result) {
    const attackId = log([{ target, damage: r.result.hpBefore - r.result.hp }], target.name);
    noteBlow(target, r.result.hp, attacker);
    console.log(`${attacker.name} attacks ${target.name}: ${r.result.hit ? "hit for " + r.result.damage : "miss"}`);
    send({ to: "all", type: "attack-result", scene: flow.scene, attackId, attacker: side(attacker), target: side(target),
      ...(flows.isHidden(flow) ? whatIsSeen(r.result) : r.result) });
    broadcastPositions();
  }
  if (r.changes?.length) {
    // An ability changed hit points, one or many.
    const list = r.changes.map((c) => ({ ...c, ref: c.target < 0 ? attacker : flow.refs.targets[c.target] }));
    const names = list.map((c) => c.ref.name).join(", ");
    for (const c of list) if (c.amount < 0) noteBlow(c.ref, c.hp, attacker);
    const attackId = log(list.map((c) => ({ target: c.ref, damage: -c.amount })), names);
    send({ to: "all", type: "hp-changed", scene: flow.scene, attackId, attacker: side(attacker), names,
      list: list.map((c) => ({ ...side(c.ref), amount: c.amount, hp: c.hp, maxHp: c.maxHp, dead: c.dead })) });
    broadcastPositions();
  }
  if (r.worked && flow.kind === "use") await giveTurns(flow).catch((e) => console.warn("Could not change a turn: " + pageError(e)));
  for (const uid of new Set([attacker, target, ...(flow.refs.targets || [])].map((ref) => ref?.userId).filter(Boolean))) await sendSheets(uid);
}

// ---------- Macros, and buttons with a script of their own (macros.js, buttons.js) ----------

// Whether it is this character's or creature's turn: whoever has the turn, or null.
function turnOfRef(scene, ref) {
  const turn = turnIn(scene);
  return (turn && (ref.userId ? turn.player?.userId === ref.userId && turn.player : turn.enemy?.id === ref.tokenId && turn.enemy)) || null;
}

async function testAbility(from, s, ability, light) {
  return payButton(turnOneOf(from), { ref: refOf(from, s), action: { kind: "test", ability } }, () => rollTest(from, s, ability, light));
}
async function rollTest(from, s, ability, light) {
  const lt = light && typeof light === "object" ? lightInfo({ a: light.a, b: light.a, los: true, dist: 0 }, s.vision, s.vision, stateNow(s.scene).lighting) : null;
  const r = await withDice(F.rollAbility, { ...actorRef(s), ability,
    light: lt ? { lighting: lt.lighting, self: { light: lt.attacker.light }, place: { weather: weatherInfo(stateNow(s.scene)), inside: yesNo(light.in?.[0]) } } : null });
  tellHidden(from);
  return r;
}

// L: their torch in the hand, or away.
async function toggleTorch(from, s) {
  const key = s.ownerId || (s.enemy ? "" : from);
  await showLight(s, key, from, await foundry(F.tokenTorch, { sceneId: s.sceneId, tokenId: s.tokenId, metres: Systems.METRES, press: true }));
  if (key) await sendSheets(key);
}

// The light of these characters (keys of sessions) is that of what they hold now.
async function heldLights(keys) {
  for (const key of keys) {
    const s = sessions.get(key);
    const r = s && await foundry(F.tokenTorch, { sceneId: s.sceneId, tokenId: s.tokenId, metres: Systems.METRES }).catch(() => null);
    if (r?.changed && sessions.get(key) === s) await showLight(s, key, "", r);
  }
}

// The GM changed what gives how much light.
async function lightsChanged() {
  await heldLights([...sessions.keys()]);
  for (const key of sessions.keys()) await sendSheets(key);
  await looksChanged();
}

// What lies in the scenes gives another light, or looks different.
async function looksChanged() {
  for (const [name, p] of lootLists) {
    const list = await p.catch(() => []);
    if (!list.length) continue;
    await placed.shine(list);
    if (isLive(name)) send(lootMessage("all", name, list));
    else for (const [gm, d] of dms) if (d.view === name) send(lootMessage(gm, name, list));
  }
}

async function showLight(s, key, from, { light, name }) {
  s.light = light;
  const owner = sessions.get(key);
  if (owner) owner.light = light;
  for (const p of possessed.values()) if (key && !p.enemy && p.ownerId === key) p.light = light;
  const msg = { type: "torch", light, name };
  if (key) sendTo(key, msg);
  else send({ to: from, ...msg });
  await broadcastPositions();
}

// A button of the sheet that is no attack, test or use.
async function sheetButton(from, ref, a, one = null, free = false) {
  const action = {
    kind: String(a.kind || ""), id: String(a.id || "").slice(0, 80),
    itemId: a.itemId ? String(a.itemId) : null,
    delta: Number(a.delta) || 0,
    ammoId: String(a.ammoId || ""),
    hand: String(a.hand || ""),
    value: String(a.value ?? "").slice(0, 40), // what was typed in a field of numbers
    length: String(a.length || ""), food: String(a.food || ""), infected: a.infected === true, // a rest
  };
  let result;
  try {
    result = await payButton(one, { ref, action, free }, () => withDice(F.sheetAction, { ...ref, action }));
  } finally {
    // The sheet changes either way (or shows why not): send it fresh.
    if (ref.userId) await sendSheets(ref.userId);
    else if (possessed.get(from)?.tokenId === ref.tokenId) {
      const sheet = await foundry(F.sheetData, ref).catch(() => null);
      if (sheet) send({ to: from, type: "sheet", sheet });
    }
  }
  if (ref.userId && Number.isFinite(result.hp)) await afterHurt(ref.userId, result.before, result.hp);
  return result;
}

// Whose buttons a message is about: whoever the GM picked (by), else the character this user is in.
async function buttonOwner(from, msg) {
  if (msg.by && typeof msg.by === "object") {
    requireDm(from);
    return targetRef(sceneOf(msg), { targetUserId: msg.by.userId, targetId: msg.by.id });
  }
  const s = actingSession(from);
  if (!s) throw new Error("Join first.");
  return refOf(from, s);
}

const buttonsOf = async (ref) => {
  const sheet = await foundry(F.sheetData, ref);
  return { sheet, buttons: Buttons.list(sheet, await foundry(F.abilities, ref)) };
};
const buttonNames = async (ref) => (await buttonsOf(ref)).buttons.map((b) => ({ name: b.name, key: Buttons.keyOf(b.action, useKinds()) }));

// errors: it can't run. notes: what the sheet doesn't have right now.
function checkScript(script, names) {
  const { errors, prog } = Mac.parseMacro(script);
  const gone = [...new Set(Mac.pressed(prog))].filter((n) => !names.some((b) => Buttons.plain(b.name) === Buttons.plain(n)));
  return { errors, notes: gone.map((n) => `There is no button "${n}" on the sheet now.`) };
}

const scripts = new Map(); // who and which script -> the ones that are running
const aims = new Map(); // user id -> { run, done }: a script waits until they have put its area somewhere
const jobs = new Set(); // the scripts that are running, as startScript made them
let scriptRuns = 0;
class CalledOff extends Error {}

// Starts a script as a character or creature. It goes on by itself, as it may have to wait for somebody's roll, and their
// messages must get through meanwhile. msg: what the client saw when it was pressed (targets, light, inside, self, area,
// action). free: the GM does it from Selection, on anybody's turn. key: the button it belongs to.
async function startScript({ from, ref, scene, free = false, what, script, key = "", msg }) {
  const { ok, errors, prog } = Mac.parseMacro(script);
  if (!ok) throw new Error(`"${what}" has errors: ${errors[0]}`);
  const id = `${from} ${ref.key} ${key || what}`;
  if (scripts.has(id)) {
    if (aims.get(from)?.id !== id) throw new Error(`"${what}" isn't over yet: somebody still has to roll.`);
    aims.get(from).done(null);
    await scripts.get(id);
  }
  const refs = [], light = [];
  for (const [i, o] of (Array.isArray(msg.targets) ? msg.targets : []).entries()) {
    const t = await targetRef(scene, { targetUserId: o?.userId, targetId: o?.id }).catch(() => null);
    if (t && !refs.some((r) => r.key === t.key)) { refs.push(t); light.push((Array.isArray(msg.light) ? msg.light : [])[i] || {}); }
  }
  const job = { id, from, ref, scene, free, msg, refs, light, off: false, presses: 0, turnId: turnIn(scene)?.turnId || null };
  jobs.add(job);
  scripts.set(id, doScript(job, prog, what, key ? [key] : [])
    .catch((e) => { if (!(e instanceof CalledOff)) send({ to: from, type: "error", message: pageError(e) }); })
    .finally(() => { scripts.delete(id); jobs.delete(job); }));
}

// Ends what a character's scripts still have to do (Reset turn takes back what they did).
function endScripts(ref) {
  for (const job of jobs) {
    if (job.ref.key !== ref.key) continue;
    job.off = true;
    if (aims.get(job.from)?.id === job.id) aims.get(job.from).done(null);
  }
}

// stack: the buttons whose scripts are running, which PRESS presses as they are by themselves.
// Returns what it did, as pressButton does: whether its own button hit or worked, if it pressed that, else any of those it pressed.
async function doScript(job, prog, what, stack) {
  const { from, ref } = job;
  const sc = stateNow(job.scene);
  const place = { weather: weatherInfo(sc), inside: await isInside(sc, ref, from) };
  const abilities = await foundry(F.actorAbilities, { ...ref, place });
  let run = `${from}-${Date.now()}-${++scriptRuns}`;
  const post = async (lines, details) => {
    if (!lines.length && !details.length) return;
    await withDice(F.macroChat, { ...ref, title: `${ref.name}: ${what}`, what, lines, details, run });
    tellHidden(from);
    run = `${from}-${Date.now()}-${++scriptRuns}`;
  };
  // They may have been given somebody else to play, or their turn may be over, since it began.
  const may = async () => {
    const off = () => { if (job.off) throw new CalledOff(); };
    off();
    if (job.free) return requireDm(from);
    while (turnIn(job.scene)?.waiting.some((f) => f.turnId === job.turnId)) await new Promise((r) => setTimeout(r, 250)); // somebody acts in between
    off();
    const s = actingSession(from);
    if (!s || refOf(from, s).key !== ref.key) throw new CalledOff();
    if (!mayAct(from)) throw new Error(`"${what}" stopped: it isn't your turn any more.`);
  };
  const field = async (name, of) => {
    const who = [ref.enemy ? { sceneId: ref.sceneId, tokenId: ref.tokenId } : { actorId: ref.actorId }];
    let r = await foundry(Stats.stats, { who, all: false, item: "", change: null });
    let item = "";
    if (of) {
      item = r.items.find((i) => Buttons.plain(i.name) === Buttons.plain(of))?.key;
      if (!item) throw new Error(`${ref.name} has no "${of}".`);
      r = await foundry(Stats.stats, { who, all: false, item, change: null });
    }
    const list = (item ? r.item?.fields || [] : r.fields).filter((f) => item || f.p !== "name");
    const f = list.find((e) => Buttons.plain(e.l) === Buttons.plain(name)) || list.find((e) => [e.p, e.p.replace(/^system\./, "")].some((p) => Buttons.plain(p) === Buttons.plain(name)));
    if (!f) throw new Error(`${of || ref.name} has no field "${name}" (their names are in Edit...).`);
    return { who, item, f };
  };
  const did = [];
  let hurt = 0;
  const can = {
    targets: job.refs.map((r) => r.name),
    post,
    press: async (name, withs) => {
      await may();
      const r = await pressButton(job, name, withs, stack);
      if (job.off) throw new CalledOff();
      did.push(r);
      hurt += r.damage;
      return r;
    },
    hp: async (amount, me) => { await may(); hurt += await scriptHp(job, amount, me); },
    get: async (name, of) => { const { f } = await field(name, of); return f.k === "bool" ? (f.v ? "yes" : "no") : f.v ?? ""; },
    change: async (name, of, how, value) => {
      await may();
      const { who, item, f } = await field(name, of);
      const v = how === "by" ? (Number(f.v) || 0) + Number(value) : f.k === "bool" ? /^(yes|on|true|1)$/i.test(value) : value;
      if (how === "by" && !Number.isFinite(v)) throw new Error(`"${name}" can't be changed by "${value}".`);
      await foundry(Stats.stats, { who, all: false, item, change: { op: "set", item, p: f.p, v, raw: false } });
      if (ref.userId) await sendSheets(ref.userId);
    },
  };
  const r = await Mac.runMacro(prog, abilities, (count, sides) => foundry(F.rollDice, { count, sides, run }),
    (a) => a.op === "act" ? act(sc, [ref.enemy ? { id: ref.tokenId } : { userId: ref.userId }], a.act, a.seconds, false) : scriptMusic(a, job.scene), place, can);
  await post(r.lines, r.details);
  const mine = did.filter((d) => d.key === stack.at(-1));
  return { ok: !did.length || (mine.length ? mine : did).some((d) => d.ok), damage: hurt };
}

// What the client saw when the script was started may have changed while it waited for a roll: who stands where, light, walls.
async function lookAgain(job) {
  if (!job.presses++) return;
  const side = (r) => (r.userId ? { userId: r.userId } : { id: r.tokenId });
  const msg = await askClient(stateNow(job.scene), { type: "place-get", ...side(job.ref), them: job.refs.map(side) }, 3000, job.from);
  if (!Array.isArray(msg?.light)) return;
  job.light = job.light.map((l, i) => msg.light[i] || l);
  job.msg = { ...job.msg, inside: msg.inside, self: msg.self };
}

// PRESS: { key, ok: it hit or worked, damage: hit points it changed }, once every roll it asks for is over.
async function pressButton(job, name, withs, stack) {
  const { from, ref, scene, free } = job;
  await lookAgain(job);
  const { sheet, buttons } = await buttonsOf(ref);
  let { action } = Buttons.find(buttons, name, withs, (a) => stack.at(-1) === Buttons.keyOf(a, useKinds()));
  const key = Buttons.keyOf(action, useKinds());
  if (!stack.includes(key)) {
    const own = (await foundry(Buttons.kept, ref))[key];
    if (own?.s) {
      const p = Mac.parseMacro(own.s);
      if (!p.ok) throw new Error(`"${name}" has errors: ${p.errors[0]}`);
      return { ...(await doScript(job, p.prog, own.n || name, [...stack, key])), key };
    }
  } else if (stack[0] === key && !withs.length && job.msg.action?.kind === action.kind) action = { ...action, ...job.msg.action }; // (what was picked beside it)
  const kind = useKinds().includes(action.kind) ? "use" : action.kind;
  const itemId = String(action.itemId || "");
  if (kind === "test") {
    const r = free ? await payButton(turnOfRef(scene, ref), { ref, action, free }, () => withDice(F.rollAbility, { ...ref, ability: action.ability, light: null }))
      : await testAbility(from, actingSession(from), action.ability, job.msg.self);
    // Unless the rules say it: as a TEST that names no DR.
    const { penalty } = await foundry(F.actorAbilities, { ...ref, place: { weather: weatherInfo(stateNow(scene)), inside: yesNo(job.msg.inside) } });
    const ok = typeof r?.passed === "boolean" ? r.passed : !Number.isFinite(r?.total) || r.total >= systemMessage().testDR + (Number(penalty?.[action.ability]) || 0);
    return { key, ok, damage: 0 };
  }
  if (kind === "torch") {
    if (free) throw new Error("PRESS \"Torch\" is for whoever plays them.");
    await toggleTorch(from, actingSession(from));
    return { key, ok: true, damage: 0 };
  }
  if (kind !== "attack" && !(kind === "use" && gameSystem.can.includes("use"))) {
    const result = await sheetButton(from, ref, action, turnOfRef(scene, ref), free);
    if (result.text && !free) send({ to: from, type: "sheet-result", text: hideRolls && !dms.has(from) && result.rolled ? "Only the GM sees this roll." : result.text });
    return { key, ok: true, damage: 0 };
  }
  const turnPlayer = turnOfRef(scene, ref);
  // A creature's plain attack is the weapon it holds, else its own.
  const which = kind === "attack" && !itemId && ref.enemy ? sheet.weapons?.find((w) => w.equipped)?.id || "#0" : itemId;
  const area = sheet.areas?.[`${kind}:${which}`];
  const going = [];
  if (area) {
    const msg = job.msg.area ? job.msg : await aimFor(job, area);
    going.push(await startArea({ scene, by: from, kind, itemId, msg, attacker: ref, turnPlayer, free }));
  } else if (kind === "use") {
    going.push(await startUse({ scene, by: from, itemId, msg: { inside: job.msg.inside, light: job.light }, attacker: ref, targets: job.refs, turnPlayer, free }));
  } else {
    if (!job.refs.length) throw new Error("Click a character first: that is your target.");
    for (const [i, target] of job.refs.entries()) {
      if (i && !free) break; // (a player's attack is for the first of them)
      going.push(await startAttack({ scene, by: from, itemId, light: job.light[i], attacker: ref, target, face: await facing(scene, ref, target), turnPlayer, free }));
    }
  }
  const over = await Promise.all(going.map((f) => f.done));
  if (over.includes(false)) throw new CalledOff();
  // An area: one flow for each in it came after its own.
  const hit = (f) => f.hit ?? (kind === "attack" ? f.strikes.some((s) => s.hit) : !!f.worked);
  const damage = (f) => (f.damage || 0) + f.strikes.reduce((n, s) => n + (s.damage || 0), 0);
  return { key, ok: going.some(hit), damage: going.reduce((n, f) => n + damage(f), 0) };
}

// The player puts the area of something where they want it (client/area.gd).
async function aimFor(job, area) {
  if (job.free) throw new Error("It works on an area: play them (Play as) to put it somewhere.");
  aims.get(job.from)?.done(null);
  const run = String(++scriptRuns);
  const where = await new Promise((done) => {
    aims.set(job.from, { run, id: job.id, done });
    send({ to: job.from, type: "macro-aim", run, area });
  });
  if (aims.get(job.from)?.run === run) aims.delete(job.from); // (else another script waits for its area now)
  if (!where) throw new CalledOff();
  return where;
}

// DAMAGE and HEAL: as with an ability, the GM can undo it, and so does Reset turn. Returns the hit points it changed.
async function scriptHp(job, amount, me) {
  const { ref, scene } = job;
  const refs = me || (amount >= 0 && !job.refs.length) ? [ref] : job.refs;
  if (!refs.length) throw new Error("Click a character first: that is your target.");
  const done = await aside(job, () => foundry(Buttons.hitPoints, { who: refs, delta: amount }));
  if (!done.length) return 0;
  const side = (r) => ({ userId: r.userId || "", id: r.enemy ? r.tokenId : "", name: r.name });
  const list = done.map((d) => ({ ...d, ref: refs[d.i], amount: d.hp - d.before }));
  const names = list.map((c) => c.ref.name).join(", ");
  for (const c of list) if (c.amount < 0) noteBlow(c.ref, c.hp, ref);
  const attackId = String(nextAttackId++);
  attackLog.set(attackId, { changes: list.map((c) => ({ target: c.ref, damage: -c.amount })), attacker: ref.name, targetName: names, userId: ref.userId || "",
    scene, turnId: job.turnId, flowId: -1 });
  send({ to: "all", type: "hp-changed", scene, attackId, attacker: side(ref), names, list: list.map((c) => ({ ...side(c.ref), amount: c.amount, hp: c.hp, maxHp: c.maxHp, dead: c.dead })) });
  await broadcastPositions();
  for (const c of list) {
    if (!c.ref.userId) continue;
    await sendSheets(c.ref.userId);
    await afterHurt(c.ref.userId, c.before, c.hp);
  }
  return list.reduce((n, c) => n + Math.abs(c.amount), 0);
}

// What stands in Foundry as formatted text (journal.js f3dBlocks), in parts: the pictures as the game can load them.
async function sendBlocks(msg, list) {
  const pics = list.filter((b) => b.img);
  if (pics.length) (await foundry(F.artPaths, { list: pics.map((b) => ({ src: b.img })) })).forEach((p, i) => { pics[i].img = p; });
  const parts = Bodies.parts(list, MAX_MESSAGE);
  parts.forEach((part, i) => send({ ...msg, list: part, first: i === 0, last: i === parts.length - 1 }));
}

// A character's sheet, fresh, to whoever is in it.
async function sendSheets(userId) {
  const s = sessions.get(userId);
  const sheet = s && (await foundry(F.sheetData, { actorId: s.actorId }).catch(() => null));
  if (!sheet) return;
  if (isHere(userId) && !possessed.has(userId)) send({ to: userId, type: "sheet", sheet });
  for (const [gm, p] of possessed) if (p.ownerId === userId) send({ to: gm, type: "sheet", sheet });
}

// What each GM has open in the editor of characters and creatures: Foundry user id -> { asked, who, all, item }.
const statViews = new Map();
async function sendStats(to, view, change = null, error = "") {
  const live = statViews.get(to) === view; // a refresh of what is open
  if (!live) statViews.set(to, view);
  const r = await foundry(Stats.stats, { who: view.who, all: view.all, item: view.item, change });
  if (live && statViews.get(to) !== view) return; // something else was opened meanwhile
  view.item = r.item?.key || "";
  if (change?.op === "set" && change.p === "name" && !change.item) {
    for (const o of view.asked) {
      const s = o?.me ? actingSession(to) : sessions.get(o?.userId);
      if (s) s.character.name = String(change.v);
    }
  }
  send(Stats.fit({ to, type: "stats", who: view.asked, changed: !!change, error, ...r }, BIG_MESSAGE));
}

// Whoever plays a character that changed in Foundry (also by hand there) gets its sheet, so what
// their screen shows of it is always true.
async function refreshSheets() {
  const changed = new Set(await foundry(F.changedActors));
  await weigh(changed).catch((e) => console.warn("Could not weigh what they carry: " + e.message));
  if (!changed.size) return;
  for (const turn of fights.values()) {
    const id = turn.player ? sessions.get(turn.player.userId)?.actorId : turn.enemy?.id;
    if (id && (turn.enemy || changed.has(id)) && await readBudget(turn).catch(() => false)) broadcastTurn(turn.scene);
  }
  for (const [key, s] of sessions) {
    if (!changed.has(s.actorId)) continue;
    const art = await artOf(s.actorId);
    if (art === s.art || sessions.get(key) !== s) continue;
    s.art = art; // a new avatar in Foundry
    send({ to: "all", type: "look", ...lookOf(key, s) });
  }
  for (const [key, s] of sessions) if (changed.has(s.actorId)) await sendSheets(key);
  await handsFull(changed);
  await heldLights([...sessions].filter(([, s]) => changed.has(s.actorId)).map(([key]) => key));
  await refreshBodies(changed);
  await trades.changed(changed);
  for (const [from, p] of possessed) {
    if (!p.enemy || !(changed.has(p.tokenId) || changed.has(p.actorId))) continue;
    const sheet = await foundry(F.sheetData, actorRef(p)).catch(() => null);
    if (sheet && possessed.get(from) === p) send({ to: from, type: "sheet", sheet });
  }
  for (const [gm, view] of statViews) {
    if (!dms.has(gm) && !sessions.has(gm)) statViews.delete(gm);
    // (creatures of a kind that changed can't be told from here: any change of an actor counts)
    else if (view.who.some((r) => r.tokenId || changed.has(r.actorId))) await sendStats(gm, view).catch(() => statViews.get(gm) === view && statViews.delete(gm));
  }
}

// A player's character lost HP some other way (a trap, the sheet): the rules may ask for a roll.
async function afterHurt(userId, before, hp) {
  const s = sessions.get(userId);
  const r = s && hp < before ? await foundry(F.hurt, { actorId: s.actorId, before, hp }) : null;
  if (!r) return;
  const refs = { target: playerRef(userId) };
  if (r.shows) flows.tell({ refs, scene: s.scene }, r.shows);
  if (r.flow && !askedFor(refs.target.key, r.flow.kind)) await flows.begin({ kind: r.flow.kind, state: r.flow, refs, scene: s.scene });
}

// What a new turn of this character or creature starts with: { current, player, enemy, dead }. Null: it isn't here.
async function turnOfToken(turn, tokenId) {
  const [userId, s] = sessionByToken(tokenId);
  if (userId && s.scene === turn.scene) {
    const dead = (await readFallen([{ actorId: s.actorId }]))[0]?.state === "dead";
    await flushMoves();
    const start = (await foundry(F.tokenPosition, { sceneId: s.sceneId, tokenId })) || { x: 0, z: 0 };
    const snap = await foundry(F.actorSnapshot, { actorId: s.actorId });
    const enemyHp = {};
    for (const e of await shownEnemies(turn.scene)) enemyHp[e.id] = e.hp;
    return { dead, current: { kind: "player", userId, name: s.character.name }, enemy: null,
      player: { userId, tokenId, start, snap, enemyHp, used: [], given: [], counts: [], moved: 0, base: 0, lootTaken: [], placed: [], lootMoved: [], bodyTaken: [], traded: [],
        rides: riders.seatOf(stateNow(turn.scene), playerKey(userId)), hauls: pulledBy(stateNow(turn.scene), playerKey(userId)), rode: new Map() } }; // what they sit on; what they pull; what they got on or took up this turn -> where it stood
  }
  const e = (await shownEnemies(turn.scene)).find((en) => en.id === tokenId);
  if (!e) return null; // removed, or a player who left
  return { dead: !!e.dead, current: { kind: "enemy", id: e.id, name: e.name }, player: null, enemy: { id: e.id, tokenId, used: [], counts: [], moved: 0, base: 0 } };
}

// From now on it is this one's turn (made: turnOfToken). entry: which one of the order.
function takeTurn(turn, { current, player, enemy }, entry = "") {
  turn.turnId = ++lastTurnId;
  Object.assign(turn, { current: entry ? { ...current, entry } : current, player, enemy });
}

// ---- Act now: the GM lets somebody act in between. The turn that is on waits (turn.waiting) and
// goes on where it was. In Foundry's order nothing changes meanwhile.

const tokenOf = (o) => (o?.userId ? sessions.get(String(o.userId))?.tokenId : o?.id && String(o.id)) || "";

// What whoever has the turn has already begun (an attack, taking something) is carried out first. by: whose
// message this is; it can't wait for itself.
async function rollsDone(turn, by) {
  const users = [...new Set([...sessions.keys(), ...possessed.keys()])].filter((u) => u !== by && (actingSession(u)?.tokenId === (turn.player || turn.enemy)?.tokenId || (turn.enemy && ownTurnMount(u)?.id === turn.enemy.id)));
  await Promise.race([Promise.all([asideLock, ...users.map((u) => queues.get(u))]), new Promise((r) => setTimeout(r, 4000))]);
}

async function actNow(name, who, free, by = "") {
  const on = turnIn(name);
  if (on?.current) {
    // Nothing new from them now, but their last steps.
    lastSteps(on, 6000);
    on.hold = true;
    await rollsDone(on, by).finally(() => { on.hold = false; });
  }
  return withTurnLock(async () => {
    const turn = turnIn(name);
    if (!turn) throw new Error(fights.has(name) ? "This fight is paused until players are back in the scene." : "Turn-based mode is off.");
    if (turn.cut || (!turn.current && !turn.roll)) throw new Error("The connection to Foundry is gone right now. Try again in a moment.");
    const tokenId = tokenOf(who);
    if (tokenId && (turn.player || turn.enemy)?.tokenId === tokenId) throw new Error(`It is ${turn.current.name}'s turn already.`);
    const made = tokenId && (await turnOfToken(turn, tokenId));
    if (!made) throw new Error("They aren't in this scene any more.");
    const dead = !!turn.current && (await isGone(turn, turn)) !== "";
    const was = turn.player ? await howIs(turn, turn.player) : null;
    const s = was && sessions.get(turn.player.userId);
    if (s) was.at = { ...(s.at || s.position) }; // (they walked on meanwhile)
    const f = { turnId: turn.turnId, current: turn.current, player: turn.player, enemy: turn.enemy, was, dead };
    lastSteps(f, 1500); // on the way
    turn.waiting.push(f);
    Object.assign(made.player || made.enemy, { free, noLimit: free });
    takeTurn(turn, made);
    (turn.mixed ??= new Set()).add(f.turnId).add(turn.turnId);
    try {
      await readBudget(turn);
    } catch (e) {
      turn.waiting.pop();
      Object.assign(turn, { turnId: f.turnId, current: f.current, player: f.player, enemy: f.enemy });
      throw e;
    }
    console.log(`${turn.current.name} acts now${f.current ? ", " + f.current.name + " waits" : ""}.`);
    broadcastTurn(name);
    if (turn.player && isAway(turn.player.userId)) tellAwayTurn(turn.player.userId, sessions.get(turn.player.userId));
  });
}

// Why whoever has this turn can't go on with it ("gone", "dead"), or "".
async function isGone(turn, f) {
  if (f.player) {
    const s = sessions.get(f.player.userId);
    if (s?.scene !== turn.scene || s.tokenId !== f.player.tokenId) return "gone";
    return (await readFallen([{ actorId: s.actorId }]))[0]?.state === "dead" ? "dead" : "";
  }
  const e = (await shownEnemies(turn.scene)).find((en) => en.id === f.enemy?.id);
  return !e ? "gone" : e.dead ? "dead" : "";
}

// How the things are that Reset turn of this player (p = their turn) puts back.
async function howIs(turn, p) {
  const s = sessions.get(p.userId), sc = stateNow(turn.scene), hp = {}, most = {}, rode = {};
  await flushMoves();
  for (const e of await shownEnemies(turn.scene)) [hp[e.id], most[e.id]] = [e.hp, e.maxHp];
  for (const id of p.rode.keys()) if (sc.beings.has(id)) rode[id] = { ...behave.where(sc.beings.get(id)), rot: sc.beings.get(id).rot || 0 };
  return { actor: await foundry(F.actorSnapshot, { actorId: s.actorId }), hp, most, rode, seat: riders.seatOf(sc, playerKey(p.userId)), pulls: pulledBy(sc, playerKey(p.userId)), at: { ...(s.at || s.position) } };
}

// What others did between a and b (howIs) stays when this player's turn is reset later.
function keepOthers(p, a, b) {
  const money = [...p.bodyTaken.flatMap((t) => t.taken.money.map((m) => m[0])), ...p.lootTaken.map((t) => t.l.money).filter(Boolean)];
  const { snap, more } = Acts.shiftActor(p.snap, a.actor, b.actor, money);
  p.snap = snap;
  Trade.stayGone(more, p.bodyTaken, p.lootTaken);
  p.enemyHp = Acts.shiftHp(p.enemyHp, a.hp, b.hp, b.most);
}

// Work that belongs to a turn that isn't the one going on: a question that is answered late, or an attack that the GM
// takes back. For Reset turn it counts as part of the turn it began in, and of no other. Only in fights where
// somebody acted in between; else everything counts to the turn that is on.
let asideLock = Promise.resolve();
async function aside({ scene, turnId }, work) {
  const turn = fights.get(scene);
  if (!turn?.mixed) return work();
  const run = asideLock.then(async () => { // (one at a time, or one would be counted to the other)
    if (!turnId || !turn.mixed.has(turnId) || turnId === turn.turnId) return work();
    const f = turn.waiting.find((o) => o.turnId === turnId && o.was), p = turn.player;
    const see = async (one) => (one && sessions.has(one.userId) ? howIs(turn, one) : null);
    const a = await see(f?.player), b = await see(p);
    try {
      return await work();
    } finally {
      try {
        if (a) {
          const now = await see(f.player);
          f.was.actor = Acts.shiftActor(f.was.actor, a.actor, now.actor).snap;
          f.was.hp = Acts.shiftHp(f.was.hp, a.hp, now.hp); // (only to compare with later: may be above the most)
        }
        if (b) keepOthers(p, b, await see(p));
      } catch (e) {
        console.warn("Reset turn may put back too much: " + e.message);
      }
    }
  });
  asideLock = run.catch(() => {});
  return run;
}

// Whoever acted in between is done: the turn that waited goes on (inside the turn lock).
async function goBack(turn) {
  const f = turn.waiting.at(-1);
  // First everything that needs Foundry: if that fails, nothing has changed.
  const why = f.current ? await isGone(turn, f) : "gone";
  const now = f.was && why !== "gone" ? await howIs(turn, f.player) : null;
  turn.waiting.pop();
  Object.assign(turn, { turnId: f.turnId, current: f.current, player: f.player, enemy: f.enemy });
  if (why && (why === "gone" || !f.dead)) { // it left or died meanwhile
    if (turn.waiting.length) return goBack(turn);
    holdTurn(turn);
    if (f.current) {
      await fadeTurns([(f.player || f.enemy).tokenId]);
      await stepTurn(turn).catch((e) => abortTurnMode(turn, e));
    }
    return beginTurn(turn).catch((e) => abortTurnMode(turn, e));
  }
  if (now) {
    const p = f.player, far = (a, b) => Math.hypot(a.x - b.x, a.z - b.z) > 0.05 || Math.abs((a.y || 0) - (b.y || 0)) > 0.05;
    keepOthers(p, f.was, now);
    if (far(now.at, f.was.at)) p.start = { ...now.at }; // somebody moved them: that is where they begin now
    if (now.seat?.id !== f.was.seat?.id) p.rides = now.seat;
    if (now.pulls?.id !== f.was.pulls?.id) p.hauls = now.pulls;
    for (const [id, at] of Object.entries(now.rode)) if (f.was.rode[id] && far(at, f.was.rode[id])) p.rode.set(id, at);
  }
  console.log(`${turn.current.name}'s turn goes on.`);
  await readBudget(turn).finally(() => broadcastTurn(turn.scene));
  if (turn.player && isAway(turn.player.userId)) tellAwayTurn(turn.player.userId, sessions.get(turn.player.userId));
}

// The GM changes the order (turn-order).
async function changeOrder(name, entry, how) {
  if (how === "drop") return changeFighters(name, [], [], true, [entry]);
  if (!["up", "down", "again"].includes(how)) return;
  return withTurnLock(async () => {
    const turn = fights.get(name);
    if (!turn) throw new Error("Turn-based mode is off.");
    if (turn.roll) throw new Error("Wait until initiative is rolled.");
    await foundry(Acts.change, { combatId: turn.combatId, id: entry, how });
    await readOrder(turn);
    broadcastTurn(name);
  });
}

// Read whose turn it is from Foundry and set it up. Skips dead enemies and
// characters the GM removed; a disconnected player's turn waits for the GM.
async function beginTurn(turn) {
  let rounds = 0;
  for (let guard = 0; guard < 2 * turn.order.length + 2; guard++) {
    if (turn.roll && !(await initiativeReady(turn))) {
      broadcastTurn(turn.scene);
      return; // initiativeDone goes on from here
    }
    const st = await foundry(F.combatState, { combatId: turn.combatId });
    if (!st || !st.current) throw new Error("Turn-based mode has ended in Foundry.");
    turn.round = st.round;
    turn.order = st.order;
    turn.entry = st.current.entry;
    const made = await turnOfToken(turn, st.current.tokenId);
    if (made && !made.dead) {
      takeTurn(turn, made, st.current.entry);
      await readBudget(turn);
      console.log(`Round ${turn.round}: ${turn.current.name}'s turn.`);
      broadcastTurn(turn.scene);
      if (turn.player && isAway(turn.player.userId)) tellAwayTurn(turn.player.userId, sessions.get(turn.player.userId));
      return;
    }
    turn.player = null;
    turn.enemy = null;
    // A whole round without anyone: stop, don't keep rolling for the next.
    if ((await stepTurn(turn)) && ++rounds > 1) break;
  }
  throw new Error("Nobody left who can take a turn.");
}

// On to the next in Foundry's order. True if that starts a new round.
async function stepTurn(turn) {
  const r = await foundry(F.combatNext, { combatId: turn.combatId, after: turn.entry, round: turn.round });
  turn.round = r.round;
  if (r.ask) turn.roll = "party";
  return r.newRound;
}

// ---- Initiative: the players roll it (prompts, flows.js), or the GM for them.
// "party": one roll, by whichever player answers first. "each": every player in
// the fight for their own character; creatures were rolled for when it began.

const fightingPlayers = (turn) => [...sessions].filter(([, s]) => s.scene === turn.scene && turn.order.some((o) => o.tokenId === s.tokenId));

// True once everything is rolled. Otherwise the questions are out.
async function initiativeReady(turn) {
  if (turn.asking.size) return false;
  const players = fightingPlayers(turn);
  if (turn.roll === "party") {
    const enemies = await shownEnemies(turn.scene);
    if (!players.length && !turn.order.some((o) => enemies.some((e) => e.id === o.tokenId && !e.dead))) {
      throw new Error("Nobody left who can take a turn.");
    }
    if (!players.length) {
      await rollParty(turn);
      return true;
    }
    await askInitiative(turn, {
      key: "party:" + turn.scene, name: "the players", group: () => fightingPlayers(turn).map(([id]) => id),
    }, "The first of you to press this rolls for everyone.", (how) => rollParty(turn, how));
    return false;
  }
  for (const tokenId of turn.toRoll.splice(0)) await askOwnInitiative(turn, tokenId);
  if (turn.asking.size) return false;
  await foundry(F.combatBegin, { combatId: turn.combatId });
  turn.roll = null;
  return true;
}

async function rollParty(turn, { name = "", hidden = hideRolls } = {}) {
  await withDice(F.combatPartyRoll, { combatId: turn.combatId }, { name, hidden });
  turn.roll = null;
}

async function askOwnInitiative(turn, tokenId) {
  const [userId, s] = sessionByToken(tokenId);
  if (!s) return;
  await askInitiative(turn, playerRef(userId), "", async (how) => {
    await withDice(F.combatRoll, { combatId: turn.combatId, tokenId }, how);
    await readOrder(turn);
    broadcastTurn(turn.scene);
  });
}

// roll({ name: who pressed it, hidden }) makes the roll.
async function askInitiative(turn, ref, text, roll) {
  const step = async ({ choice, from, hidden }) => {
    const r = { state: { kind: "initiative" }, shows: [], prompt: null, result: null, changes: [], next: [] };
    if (choice) await roll({ name: (dms.has(from) ? null : actingSession(from))?.character.name || "The GM", hidden });
    else r.prompt = { who: "target", title: "Initiative", text, note: "", choices: [{ id: "roll", label: "Roll initiative" }] };
    return r;
  };
  turn.asking.add(await flows.begin({ kind: "initiative", refs: { target: ref }, scene: turn.scene, own: step, keep: true, extra: { fight: turn } }));
}

// One of them is over: rolled, or the character was taken out. After the last one the fight goes on.
function initiativeDone(flow) {
  const turn = flow.extra.fight;
  turn.asking.delete(flow);
  withTurnLock(async () => {
    if (fights.get(turn.scene) !== turn || turn.asking.size || turn.current || turnIn(turn.scene) !== turn) return;
    await beginTurn(turn).catch((e) => abortTurnMode(turn, e));
  }).catch((e) => {
    console.error("The fight ended: " + e.message);
    for (const gm of dms.keys()) send({ to: gm, type: "error", message: pageError(e) });
  });
}

// ---- Who is in the fight.

// Tokens of [{ userId } or { id }] that are in this scene. all: dead ones and leftovers too.
// followers: the players' creatures that are with them too (a trigger starts the fight; the GM's list has them already).
const comesAlong = (scene, id) => { const b = stateNow(scene).beings.get(id); return (!!b?.ownTurn && !b.dead) || !!b?.owners?.length && !b.dead && !riders.driverOf(stateNow(scene), id) && (behave.isFollowing(b) || !!playerIn("", id)); };
async function fightersOf(scene, list, all = false, followers = false) {
  if (!Array.isArray(list)) return [];
  const enemies = await shownEnemies(scene);
  if (!all && followers) list = list.concat(enemies.filter((e) => comesAlong(scene, e.id)).map((e) => ({ id: e.id })));
  return [...new Set(list.map((o) => {
    if (o?.userId) return sessions.get(String(o.userId))?.scene === scene ? sessions.get(String(o.userId)).tokenId : null;
    const id = String(o?.id || "");
    return all || enemies.some((e) => e.id === id && !e.dead) ? id : null;
  }).filter(Boolean))];
}

async function readOrder(turn) {
  const st = await foundry(F.combatState, { combatId: turn.combatId });
  if (st) turn.order = st.order;
}

// Puts tokens in the order (inside the turn lock). Players roll their own initiative.
async function addFighters(turn, tokenIds) {
  const ask = [];
  for (const tokenId of tokenIds) {
    turn.out.delete(tokenId);
    const mine = !!sessionByToken(tokenId)[0];
    if (await withDice(F.combatAdd, { combatId: turn.combatId, sceneId: syncSceneId, tokenId, ask: mine })) ask.push(tokenId);
  }
  await readOrder(turn);
  for (const tokenId of ask) await askOwnInitiative(turn, tokenId);
}

// stayOut: players taken out don't get in again by themselves (the GM did it; false: they went to another scene).
// entries: single turns that are taken out of the order, of those who have several.
async function changeFighters(name, add, remove, stayOut = true, entries = []) {
  return withTurnLock(async () => {
    const turn = fights.get(name);
    if (!turn) throw new Error("Turn-based mode is off.");
    await addFighters(turn, add);
    if (remove.length || entries.length) {
      if (stayOut) for (const id of remove) if (sessionByToken(id)[0]) turn.out.add(id);
      await fadeTurns(remove, true);
      const r = await foundry(F.combatRemove, { combatId: turn.combatId, tokenIds: remove, entries });
      await readOrder(turn);
      if (!r.left) {
        await endFight(turn);
        return;
      }
      if (r.moved) {
        turn.round = r.round;
        if (r.ask) turn.roll = "party";
        // Somebody acts now: the next one's turn begins after that.
        if (turn.waiting.length) Object.assign(turn.waiting[0], { current: null, player: null, enemy: null, was: null });
        else holdTurn(turn);
      }
      turn.waiting = turn.waiting.filter((f, i) => !i || !remove.includes((f.player || f.enemy).tokenId));
      // Initiative nobody needs any more: theirs, or the party's without players.
      for (const f of [...turn.asking]) {
        const ref = f.refs.target;
        if (ref.group ? !ref.group().length : !turn.order.some((o) => o.tokenId === sessions.get(ref.userId)?.tokenId)) flows.cancel(f.id);
      }
      if (turn.waiting.length) {
        if (remove.includes((turn.player || turn.enemy).tokenId)) await goBack(turn);
      } else if (r.moved && turnIn(name)) await beginTurn(turn).catch((e) => abortTurnMode(turn, e));
    }
    broadcastTurn(name);
    flows.refresh();
  });
}

// Changes of somebody's turns that were given for a number of turns: one of theirs is over, or (all) the fight is.
async function fadeTurns(tokenIds, all = false) {
  const refs = tokenIds.filter(Boolean).map((id) => { const [userId] = sessionByToken(id); return userId ? playerRef(userId) : enemyRef(id, ""); });
  if (refs.length) await foundry(Turns.fade, { refs, all }).catch((e) => console.warn("Could not end a change of a turn: " + e.message));
}

// After a failure mid-turn-change, end the mode cleanly instead of hanging. If only the connection
// failed, the fight waits and goes on once it is back.
async function abortTurnMode(turn, e) {
  if (e.cut && fights.get(turn.scene) === turn) {
    turn.cut = true;
    if (page) setTimeout(() => goOnFights().catch((err) => console.warn("The fight can't go on yet: " + err.message)), 5000);
    throw e;
  }
  await endFight(turn);
  throw e;
}

async function endFight(turn) {
  fights.delete(turn.scene);
  for (const f of [...turn.asking]) flows.cancel(f.id);
  await fadeTurns([...new Set([...[...turn.order, ...[turn, ...turn.waiting].map((f) => f.player || f.enemy)].map((o) => o?.tokenId), ...turn.given])], true);
  await foundry(F.combatEnd, { combatId: turn.combatId }).catch((e) => console.warn("Could not end the combat: " + e.message));
  broadcastTurn(turn.scene);
}

// The entry point for starting turn-based mode (DM hotkey now, triggers later).
// tokenIds: who is in it (fightersOf).
// trigger = the name of the trigger that starts it ("" = the GM does): resetting the triggers ends it again.
async function startTurnMode(name, reason, tokenIds, trigger = "") {
  return withTurnLock(async () => {
    if (fights.has(name)) throw new Error("Turn-based mode is already on.");
    if (!isLive(name)) throw new Error("Turn-based mode starts only in a scene that players are on.");
    if (!syncSceneId) throw new Error("The rules bot isn't ready yet.");
    await flushMoves();
    const here = [...sessions.values()].filter((s) => s.scene === name);
    for (const s of here) s.importSnap = null; // no undoing an import mid-fight
    const ask = here.map((s) => s.tokenId).filter((id) => tokenIds.includes(id));
    if (stateNow(name).trip?.on) await travel.set(stateNow(name), false); // nobody walks on through a fight
    for (const [key, s] of sessions) if (s.scene === name) haltFollower(key);
    await behave.pause(stateNow(name)); // those that move by themselves stop where they are
    const { combatId, roll } = await withDice(F.combatStart, { sceneId: syncSceneId, tokenIds, initiative, ask })
      .catch((e) => { stateNow(name).pausing = false; throw e; });
    const turn = { scene: name, trigger, combatId, spots: new Map(), order: [], round: 1, roll, toRoll: [...ask], asking: new Set(), waiting: [],
      given: new Set(), // tokens whose turns an item changed, also of those who aren't in the fight
      out: new Set(here.map((s) => s.tokenId).filter((id) => !ask.includes(id))) };
    holdTurn(turn);
    await readOrder(turn);
    fights.set(name, turn);
    console.log("Turn-based mode started in " + name + " (" + reason + ").");
    await beginTurn(turn).catch((e) => abortTurnMode(turn, e));
  });
}

async function stopTurnMode(name) {
  return withTurnLock(async () => {
    const turn = fights.get(name);
    if (!turn) return;
    await endFight(turn);
    console.log("Turn-based mode ended in " + name + ".");
  });
}

// Players are back in a scene whose fight waited for them: same order and round,
// newcomers at the end. The turn it stopped in starts over from how things are now.
async function resumeFight(name) {
  return withTurnLock(async () => {
    const turn = turnIn(name);
    if (!turn) return;
    await addFighters(turn, [...sessions.values()].filter((s) => s.scene === name && !turn.out.has(s.tokenId)).map((s) => s.tokenId));
    console.log("Turn-based mode goes on in " + name + ".");
    await beginTurn(turn).catch((e) => abortTurnMode(turn, e));
  });
}

// Fights that the lost connection stopped between two turns: whoever's turn it is in Foundry begins it.
async function goOnFights() {
  for (const turn of [...fights.values()]) {
    if (!turn.cut || !turnIn(turn.scene)) continue; // (one that waits for its players: resumeFight)
    await withTurnLock(async () => {
      if (!turn.cut || fights.get(turn.scene) !== turn) return;
      turn.cut = false;
      await beginTurn(turn).catch((e) => abortTurnMode(turn, e));
    });
  }
}

// ---- Fights go on when the rules bot is started anew (it broke down, or the game was closed). All that makes up a
// fight is kept in a file: whose turn it is and what they have used of it, what Reset turn puts back, open questions,
// what the GM can undo, and what scripts and players changed in the scene (doors, sprung traps).

const keep = new Keep(path.join(__dirname, "fights.json"));
// Of a scene's state (newState). The rest is read from Foundry anyway.
const KEPT_OF_SCENE = ["doorOpen", "lockChanged", "stickerShown", "weather", "worldProps", "propPos", "fired", "ran", "movedFrom"];

// After every change of a fight, and once a second for what has no moment of its own (steps, things taken).
function keepFights() {
  if (!ready) return; // what was kept isn't taken up yet
  const names = [...fights.keys()];
  keep.write(worldId, !names.length ? null : {
    lastTurnId, nextAttackId, battle, war: battle ? music.war : null,
    // (unrolled: tokens whose question for their own initiative is open)
    fights: [...fights.values()].map((t) => ({ ...t, unrolled: [...t.asking].map((f) => sessions.get(f.refs.target.userId)?.tokenId).filter(Boolean) })),
    flows: flows.save(names),
    attacks: [...attackLog].filter(([, a]) => names.includes(a.scene)).slice(-50),
    scenes: Object.fromEntries(names.filter((n) => states.has(n)).map((n) => [n, Object.fromEntries(KEPT_OF_SCENE.map((k) => [k, states.get(n)[k]]))])),
  });
}
setInterval(keepFights, 1000);
process.on("exit", keepFights);

// At the start, once the characters are back in their scenes.
async function takeUpFights() {
  if (!kept) return;
  const was = kept;
  lastTurnId = was.lastTurnId;
  nextAttackId = was.nextAttackId;
  // A character may be known by another key than before (the one its player joined with, or a further one).
  const keyOf = (actorId) => [...sessions].find(([, s]) => s.actorId === actorId)?.[0];
  const fix = (ref) => {
    const key = ref?.userId && keyOf(ref.actorId);
    if (key) Object.assign(ref, { userId: key, key: "p:" + key });
  };
  const on = [];
  for (const { unrolled, ...t } of was.fights) {
    await stateOf(t.scene).catch((e) => console.warn(`${t.scene} can't be opened: ${e.message}`)); // (with what was kept of it: fillState)
    await withTurnLock(async () => {
      const st = await foundry(F.combatState, { combatId: t.combatId });
      if (!st) return void console.log(`The fight in ${t.scene} was ended in Foundry meanwhile.`);
      const turn = { ...t, asking: new Set(), order: st.order };
      for (const one of [turn, ...turn.waiting]) {
        const [key] = one.player ? sessionByToken(one.player.tokenId) : [];
        if (key) one.player.userId = one.current.userId = key;
      }
      fights.set(turn.scene, turn);
      on.push(turn.scene);
      if (!turnIn(turn.scene)) return; // it waits for its players (resumeFight)
      console.log(`The fight in ${turn.scene} goes on: round ${turn.round}${turn.current ? ", " + turn.current.name + "'s turn" : ""}.`);
      try {
        if (turn.roll) turn.toRoll = [...new Set([...turn.toRoll, ...unrolled])];
        else for (const id of unrolled) await askOwnInitiative(turn, id);
        // Somebody went on with it in Foundry meanwhile, or whoever had the turn is gone.
        if (turn.current && !turn.roll && st.current?.entry !== turn.entry) holdTurn(turn);
        if (turn.current && (await isGone(turn, turn)) === "gone") {
          if (turn.waiting.length) return await goBack(turn);
          holdTurn(turn);
        }
        if (!turn.current) return await beginTurn(turn);
        await readBudget(turn);
      } catch (e) {
        if (!e.cut) await endFight(turn);
        else if (!turn.current) turn.cut = true; // goOnFights
        console.warn(`The fight in ${turn.scene} can't go on${e.cut ? " yet" : ""}: ${e.message}`);
      }
    });
  }
  for (const f of was.flows) {
    if (!on.includes(f.scene)) continue;
    for (const ref of [f.refs.attacker, f.refs.target, ...(f.refs.targets || [])]) fix(ref);
    // Called off before anything was rolled: it isn't used up.
    const turn = fights.get(f.scene), one = [turn, ...(turn?.waiting || [])].find((o) => o?.turnId === f.extra.turnId);
    const paid = (one?.player || one?.enemy)?.used.findLast((u) => u.what === f.kind && u.itemId === (f.args?.itemId || ""));
    if (paid) {
      const its = one.player || one.enemy;
      f.extra.unpay = () => {
        if (its.used.includes(paid)) its.used.splice(its.used.indexOf(paid), 1);
        tellPaid(its, f.scene);
      };
    }
  }
  flows.restore(was.flows.filter((f) => on.includes(f.scene)));
  for (const [id, a] of was.attacks) {
    if (!on.includes(a.scene)) continue;
    for (const c of a.changes) fix(c.target);
    attackLog.set(id, a);
  }
  kept = null;
  if (!fights.size) await foundry(Turns.sweep).catch((e) => console.warn("Could not end old changes of turns: " + e.message));
  for (const name of on) if (turnIn(name)) send(turnStateMessage("all", name));
  combatMusic(true);
}

// Move on to the next turn. With `userId`, only if it is still that player's
// turn (checked inside the lock), so a late "end turn" can't skip the next one.
async function nextTurn(name, userId, enemyId, turnId = 0) {
  return withTurnLock(async () => {
    const turn = turnIn(name);
    if (!turn) throw new Error(fights.has(name) ? "This fight is paused until players are back in the scene." : "Turn-based mode is off.");
    if (userId != null && !(turn.player && turn.player.userId === userId)) return;
    if (enemyId != null && !(turn.enemy && turn.enemy.id === enemyId)) return;
    if (turnId && turn.current && turn.turnId !== turnId) return;
    if (turn.roll && !turn.waiting.length) return; // initiative first
    // Nobody may act while the turn changes. The player whose turn ends still
    // gets their last movement (already on its way) stored for a moment.
    lastSteps(turn, 1500);
    if (turn.waiting.length) return goBack(turn);
    await fadeTurns([(turn.player || turn.enemy)?.tokenId]);
    holdTurn(turn);
    turn.cut = false;
    await stepTurn(turn).catch((e) => abortTurnMode(turn, e));
    await beginTurn(turn).catch((e) => abortTurnMode(turn, e));
  });
}

// Is it this player's turn (or is turn-based mode off)?
// Somebody plays a creature that isn't in the fight.
const playsOutsider = (userId) => { const s = actingSession(userId); return !!s?.enemy && waitsOutside(s.scene, s.tokenId); };
function mayAct(userId) {
  const turn = turnOf(userId);
  if (!turn) return !playsOutsider(userId);
  if (turn.hold) return false; // the GM is just letting somebody else act
  // The GM playing a token acts on that token's turn: an enemy's, or its player's.
  const p = possessed.get(userId);
  if (p) return p.enemy ? !!(turn.enemy && turn.enemy.id === p.tokenId) : !!(turn.player && turn.player.userId === p.ownerId);
  return !!(turn.player && turn.player.userId === userId);
}

// Movement also counts briefly after a player's turn ended (see nextTurn).
let moveGrace = null; // { userId, until }, or { mount: id, until } for whoever steers one on its own turn
function lastSteps(turn, ms) {
  if (turn.player) moveGrace = { userId: turn.player.userId, until: Date.now() + ms };
  else if (turn.enemy && riders.driverOf(stateNow(turn.scene), turn.enemy.id)) moveGrace = { mount: turn.enemy.id, until: Date.now() + ms };
}
// A creature with its own place in the fight that is on, though it has a rider or follows somebody.
const hasOwnTurn = (scene, id) => !!stateNow(scene).beings.get(id)?.ownTurn && !!turnFor(scene, id);
// The mount or vehicle this user drives, if it has its own turn: then they steer it on that one, not on theirs.
function ownTurnMount(userId) {
  const s = actingSession(userId), v = s && riders.drives(stateNow(s.scene), actorKey(userId, s));
  return v && hasOwnTurn(s.scene, v.id) ? v : null;
}
function maySteer(userId, v) {
  const turn = turnIn(actingSession(userId).scene);
  return !!turn && ((turn.enemy?.id === v.id && !turn.hold) || !!(moveGrace && moveGrace.mount === v.id && Date.now() < moveGrace.until));
}
function mayMove(userId) {
  const uid = possessed.get(userId)?.ownerId || userId;
  return mayAct(userId) || !!(dms.has(userId) && playsOutsider(userId)) || !!(moveGrace && moveGrace.userId === uid && Date.now() < moveGrace.until);
}

// ---------- Triggers ----------
// Each scene's trigger zones (painted squares) and checkpoints. The bot
// watches every player's steps and the enemies the DM moves; when someone walks
// into (or out of) a zone, that trigger's script runs here. See triggers.js.

const teleportedAt = new Map(); // user id -> time of the last jump (late steps are ignored)
const playerKey = (userId) => "p:" + userId;
const enemyKey = (id) => "e:" + id;

// live: the GM edits the scene that is being played; running scripts and movers go on.
// Difficult ground: the GMs get every area, players only those that are shown.
function tellGround(to, sc) {
  const list = sc.cleanLogic?.ground || [];
  const shown = list.filter((a) => a.show).map(({ f, y, cells }) => ({ f, y, cells, show: true }));
  for (const u of to === "all" ? watchers().filter((u) => sceneSeen(u) === sc.name) : [to]) send({ to: u, type: "ground", scene: sc.name, areas: dms.has(u) ? list : shown });
}

function setLogic(sc, clean, live = false) {
  const triggers = [];
  for (const t of clean.triggers || []) {
    let program;
    try {
      program = T.parseScript(t.script);
    } catch (e) {
      console.warn(`Trigger '${t.name}' is off: ${e.message}`);
      continue;
    }
    triggers.push({ id: t.id, name: t.name, cells: new Map(t.cells.map((c) => [c[0] + "," + c[1], c[2]])), program, lo: t.lo, hi: t.hi });
  }
  const checkpoints = new Map();
  for (const c of clean.checkpoints || []) checkpoints.set(c.name.toLowerCase(), { x: c.x, z: c.z, y: c.y || 0, name: c.name });
  if (live) {
    Object.assign(sc.logic, { triggers, checkpoints });
  } else {
    sc.logic = { triggers, checkpoints };
    stopMovers(sc);
  }
  // The DM re-saved the scene: sprung ONCE traps stay sprung.
  const ids = new Set(triggers.map((t) => t.id));
  for (const k of [...sc.fired]) if (!ids.has(k.split("|")[0])) sc.fired.delete(k);
  for (const id of [...sc.ran.keys()]) if (!ids.has(id)) sc.ran.delete(id);
  const ground = JSON.stringify(clean.ground || []);
  if (ground !== sc.groundText) {
    sc.groundText = ground;
    sc.ground = Ground.index(clean.ground || []);
    tellGround("all", sc);
  }
  tellTriggers(sc);
  if (triggers.length) console.log(`Triggers of ${sc.name}: ${triggers.map((t) => t.name).join(", ")}`);
}

// Which triggers went off, for the GMs who look at the scene. spent = it won't go off
// again (ONCE), who = for whom it won't (ONCE EACH).
function tellTriggers(sc) {
  const ran = {};
  for (const t of sc.logic.triggers) {
    const r = sc.ran.get(t.id);
    if (r) ran[t.id] = { n: r.n, spent: t.program.once && sc.fired.has(t.id), who: t.program.onceEach ? r.who : [] };
  }
  for (const [gm, d] of dms) if (d.view === sc.name) send({ to: gm, type: "trigger-state", scene: sc.name, ran });
}

function armTrigger(sc, id) {
  sc.ran.delete(id);
  for (const k of [...sc.fired]) if (k.split("|")[0] === id) sc.fired.delete(k);
}

// Reset all triggers: the scene is as it was when it was first shown. Players keep their
// place, hit points and items; creatures the GM placed and items lying about stay too.
// Whoever stands in a zone sets it off again by leaving it and coming back. Returns what
// was reset, in words.
async function resetTriggers(sc) {
  const did = [];
  const count = (n, one, many) => n && did.push(n === 1 ? "1 " + one : n + " " + many);
  sc.logic = { ...sc.logic }; // running scripts notice and stop (runBlock)
  await stopMovers(sc);
  for (const t of sc.logic.triggers) {
    for (const k of [...usesRunning]) if (k.startsWith(t.id + "|")) usesRunning.delete(k);
  }
  count(sc.ran.size, "trigger armed again", "triggers armed again");
  sc.ran.clear();
  sc.fired.clear();

  const fight = fights.get(sc.name);
  if (fight && fight.trigger) {
    await stopTurnMode(sc.name);
    did.push("the fight ended");
  }

  // Doors, stickers, weather and objects.
  count(new Set([...sc.doorOpen, ...sc.lockChanged.keys()]).size, "door", "doors");
  sc.doorOpen.clear();
  sc.lockChanged.clear();
  applyScene(sc, sc.scene); // the locks as they are saved
  count(sc.stickerShown.size, "sticker", "stickers");
  sc.stickerShown.clear();
  sc.acts.clear();
  if (sc.weather) did.push("the weather");
  sc.weather = null;
  count(sc.worldProps.length + sc.propPos.size, "object", "objects");
  sc.worldProps = [];
  // (clients turn the front of a gliding object along its way, half a turn from how the scene keeps it)
  const home = [...sc.propPos.keys()].map((low) => sc.props.find((o) => typeof o[9] === "string" && o[9].toLowerCase() === low))
    .filter(Boolean).map((o) => [o[9], o[1], o[2], (o[3] || 0) - Math.PI]);
  sc.propPos.clear();
  send(doorStatesMessage("all", sc));
  send(stickerStatesMessage("all", sc));
  send(weatherMessage("all", sc, 2));
  send({ to: "all", type: "world-props", scene: sc.name, props: [] });
  if (home.length) send({ to: "all", type: "prop-moves", scene: sc.name, list: home });

  // Creatures: a script's own go, those that scripts moved go back. (contentLocked: after a SPAWN still being done.)
  const spawned = await contentLocked(() => foundry(F.spawnedEnemies, { sceneId: syncSceneId, sceneTag: sc.name }));
  if (spawned.length) {
    if (fights.has(sc.name)) await changeFighters(sc.name, [], spawned);
    await removeEnemies(spawned, sc.name);
    count(spawned.length, "spawned creature removed", "spawned creatures removed");
  }
  const back = [];
  for (const e of await shownEnemies(sc.name)) {
    (doorTimers.get(e.id) || []).forEach(clearTimeout); // it opens no more doors on its way
    if (!e.dead && sc.movedFrom.has(e.id)) back.push({ id: e.id, ...sc.movedFrom.get(e.id) });
  }
  sc.movedFrom.clear();
  if (back.length) {
    await foundry(F.enemiesMove, { sceneId: syncSceneId, list: back });
    for (const c of back) {
      creatureJumped(sc, c.id, c);
      zoneUpdate(sc, enemyKey(c.id), c.x, c.z, c.y, null);
    }
    count(back.length, "creature back in place", "creatures back in place");
  }

  const before = await sc.musicBefore;
  sc.musicBefore = null;
  if (before && !hushed) {
    const list = sc.scene?.mix || before.list;
    // (shown: the music of a fight that is still on goes on, or comes back if a script had replaced it)
    const failed = await music.run("mix", { list, shown: battle === sc.name, again: true, where: whereOf(sc.name) }).catch((e) => [e.message]);
    did.push(failed.length ? "the music only in part (" + failed.join(" ") + ")" : "the music");
  }
  if (isLive(sc.name)) runStarts(sc);
  tellTriggers(sc);
  await broadcastPositions();
  return "All triggers are reset" + (did.length ? ": " + did.join(", ") + "." : "; nothing had changed.");
}

// Where a creature stood before the first script moved it.
function noteSpot(sc, e) {
  if (!sc.movedFrom.has(e.id)) sc.movedFrom.set(e.id, { x: e.x, z: e.z, y: e.y || 0, rot: e.rot || 0 });
}

// WHEN scene STARTS: run once the rest of the scene (doors, objects) is set up.
function runStarts(sc) {
  sc.started = true;
  const starts = sc.logic.triggers.filter((t) => t.program.on === "starts");
  if (!starts.length) return;
  const mine = sc.logic;
  setTimeout(() => {
    if (sc.logic !== mine) return;
    for (const t of starts) fireTrigger(sc, t, "scene", { kind: "scene", name: "scene" }, 0, 0).catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`));
  }, 300);
}

// Squares where a player can press E (WHEN ... USES triggers), with the hint text.
// Names are listed once; each spot is [x, z, index into names, height in a carved cave].
function useSpotsMessage(to, sc) {
  const names = [];
  const spots = [];
  for (const t of sc.logic.triggers) {
    if (t.program.on !== "uses") continue;
    names.push(t.name);
    for (const [c, h] of t.cells) {
      const [x, z] = c.split(",").map(Number);
      const high = h === undefined && t.hi > t.lo ? t.lo : h;
      spots.push([x, z, names.length - 1, ...(high === undefined ? [] : [high])]);
    }
  }
  return { to, type: "use-spots", scene: sc.name, names, spots };
}

async function loadShownLogic() {
  if (!currentScene) return;
  try {
    const sc = await stateOf(currentScene.name);
    await storeExact(sc);
    if (!sc.started) runStarts(sc);
  } catch (e) {
    console.warn("Could not load the shown scene's doors and triggers: " + e.message);
  }
}

// Someone came within (or got beyond) the distance a trigger watches; `that` = of whom or what.
function distanceTrigger(sc, t, w, that) {
  const who = w.kind === "player" ? { kind: "player", userId: w.userId, name: w.name } : { kind: "enemy", id: w.id, name: w.name };
  fireTrigger(sc, t, w.key, who, w.x, w.z, that).catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`));
}

// A square painted in a carved cave has a height: whoever passes above or below it isn't in the zone.
const ZONE_NEAR = 1.2;
// A bottom and a top set by the GM (lo, hi).
const inSpan = (t, y) => !(t.hi > t.lo) || !Number.isFinite(y) || (y > t.lo - 0.05 && y < t.hi);
const inZone = (t, cell, y) => t.cells.has(cell) && inSpan(t, y) && (t.cells.get(cell) === undefined || !Number.isFinite(y) || Math.abs(t.cells.get(cell) - y) < ZONE_NEAR);

// Someone stands at (x, z), at height y. `who` = { kind: "player"|"enemy", userId|id, name }, or
// null to update silently (joining, being placed, jumping): no trigger fires.
// Triggers run only in scenes players are on.
function zoneUpdate(sc, key, x, z, y, who) {
  if (!who) behave.forget(sc, key);
  if (!Number.isFinite(x) || !Number.isFinite(z)) return;
  const cell = Math.round(x) + "," + Math.round(z);
  const now = new Set(sc.logic.triggers.filter((t) => inZone(t, cell, y)).map((t) => t.id));
  const before = sc.zones.get(key);
  sc.zones.set(key, now);
  if (!who || !before || !isLive(sc.name)) return;
  for (const t of sc.logic.triggers) {
    const entered = now.has(t.id) && !before.has(t.id);
    const left = !now.has(t.id) && before.has(t.id);
    const fire = t.program.on === "enters" ? entered : t.program.on === "leaves" ? left : false; // USES fires on E only
    if (!fire) continue;
    fireTrigger(sc, t, key, who, x, z).catch((e) => console.error(`Trigger '${t.name}' failed: ${e.message}`));
  }
}

// Is whoever set a trigger off one of these (groups.js means)?
const inGroups = (sc, sel, who) => Groups.means(groups, sel, { kind: who.kind, groups: (who.id ? sc.beings.get(who.id) : sessions.get(who.userId))?.groups });
// The creatures and characters of a scene that are in the groups a script names, as { id } or { userId }.
function groupHere(sc, sel) {
  const list = [...sessions].filter(([userId, s]) => s.scene === sc.name && inGroups(sc, sel, { kind: "player", userId })).map(([userId]) => ({ userId }))
    .concat(behave.members(sc, sel).map((b) => ({ id: b.id })));
  if (!list.length) throw new Error(`nobody here is ${sel.name}.`);
  return list;
}

async function fireTrigger(sc, t, key, who, x, z, that = null) {
  const p = t.program;
  if ((p.who.kind === "scene") !== (who.kind === "scene")) return;
  if (p.who.kind === "player" && who.kind !== "player") return;
  if (p.who.kind === "enemy" && who.kind !== "enemy") return;
  if (who.kind === "enemy" && who.name == null) {
    const e = (await shownEnemies(sc.name)).find((en) => en.id === who.id);
    if (!e || e.dead) return; // the dead don't spring traps
    who.name = e.name;
  }
  if (p.who.groups && !inGroups(sc, p.who, who)) return;
  if (p.who.name && !p.who.groups && !p.near && p.who.name.toLowerCase() !== String(who.name || "").toLowerCase()) return;
  if (p.once) {
    if (sc.fired.has(t.id)) return;
    sc.fired.add(t.id);
  }
  if (p.onceEach) {
    if (sc.fired.has(t.id + "|" + key)) return;
    sc.fired.add(t.id + "|" + key);
  }
  const ran = sc.ran.get(t.id) || { n: 0, who: [] };
  ran.n++;
  if (p.onceEach) ran.who.push(who.name);
  sc.ran.set(t.id, ran);
  tellTriggers(sc);
  console.log(`Trigger '${t.name}' fired by ${who.name}.`);
  const at = who.kind === "player" ? sessions.get(who.userId)?.at : null;
  const ctx = { sc, trigger: t, key, who, x, z, y: at && Number.isFinite(at.y) ? at.y : 0, test: null, stopped: false, logic: sc.logic,
    that: that || (who.kind === "scene" ? null : { ...who, key }) };
  await runBlock(p.body, ctx);
}

// Something that nobody asked for just now went wrong: a line at the GMs' screens, the same one
// at most every 20 seconds (a trigger can go off with every step).
const toldGms = new Map(); // text -> when
function tellGms(text) {
  const now = Date.now();
  for (const [t, at] of toldGms) if (now - at > 20000) toldGms.delete(t);
  if (toldGms.has(text)) return;
  toldGms.set(text, now);
  for (const gm of dms.keys()) send({ to: gm, type: "away-notice", text });
}

async function runBlock(list, ctx) {
  for (const st of list) {
    if (ctx.stopped || ctx.logic !== ctx.sc.logic) return; // STOP, or the players left the scene
    try {
      if (st.op === "if") {
        await runBlock((await checkCondition(st.cond, ctx)) ? st.then : st.else || [], ctx);
      } else {
        await runAction(st, ctx);
      }
    } catch (e) {
      // One failed step (say, a player who left) doesn't stop the rest.
      const text = `Trigger '${ctx.trigger.name}' line ${st.line}: ${pageError(e)}`;
      console.warn(text);
      tellGms(text);
    }
  }
}

async function checkCondition(c, ctx) {
  let r;
  switch (c.kind) {
    case "passed": r = ctx.test === true; break;
    case "failed": r = ctx.test === false; break;
    case "turn-based": r = !!turnIn(ctx.sc.name); break;
    case "player": r = ctx.who.kind === "player"; break;
    case "enemy": r = ctx.who.kind === "enemy"; break;
    case "in": r = inGroups(ctx.sc, c.who, ctx.who); break;
    case "chance": r = Math.random() * 100 < c.percent; break;
    case "named": r = String(ctx.who.name || "").toLowerCase() === c.name.toLowerCase(); break;
    case "open": r = doorsNamed(ctx.sc, c.door).some(({ key }) => ctx.sc.doorOpen.has(key)); break;
    case "locked": r = doorsNamed(ctx.sc, c.door).some(({ d }) => d.lock); break;
    case "weather": r = weatherInfo(ctx.sc).kind === c.weather; break;
    case "time": r = clock.between(c.from, c.to); break;
    case "near": {
      r = behave.check(ctx.sc, c, ctx.key, ctx.that);
      if (r === null) return false; // nobody to measure: neither within nor beyond
      break;
    }
    case "inside":
    case "outside": {
      const inside = await placeOf(ctx);
      if (inside === null) return false; // nobody can say: neither inside nor outside
      r = inside === (c.kind === "inside");
      break;
    }
    default: r = false;
  }
  return c.not ? !r : r;
}

const placeOf = (ctx) => isInside(ctx.sc, { userId: ctx.who.userId, tokenId: ctx.who.id });

// Where the one who set it off stands now (they may have been moved since).
function whereNow(ctx) {
  if (ctx.who.kind === "player") {
    const p = pendingMoves.get(ctx.who.userId);
    if (p) return { x: p.x, z: p.z };
  }
  return { x: ctx.x, z: ctx.z };
}

const chat = (text) =>
  foundry(({ text }) => ChatMessage.create({ content: `<p>${text}</p>` }), { text }).catch(() => {});
const escapeHtml = (t) => String(t).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

// Characters and creatures do one of the moves every body can (client/whole_moves.gd); "" = stop.
// keep: they go on until told to stop, for those who come later too.
function act(sc, who, move, seconds, keep) {
  if (!who.length) return;
  for (const w of who) {
    const key = w.userId ? "p:" + w.userId : "e:" + w.id;
    if (keep) sc.acts.set(key, move);
    else if (move === "") sc.acts.delete(key);
  }
  if (!keep) send({ to: "all", type: "act", scene: sc.name, who, act: move, s: seconds || 0 });
  if (keep || move === "") broadcastPositions();
}

async function runAction(a, ctx) {
  const who = ctx.who;
  const sc = ctx.sc;
  const label = escapeHtml(ctx.trigger.name);
  switch (a.op) {
    case "turns-start": {
      // The players, whoever set it off, and the creatures the script names
      // ("Skeleton Minion" is every one of them, "Skeleton Minion 2" only that one).
      const names = a.with || [];
      const named = (name) => names.includes(name.toLowerCase()) || names.includes(name.toLowerCase().replace(/ \d+$/, ""));
      const here = await shownEnemies(sc.name);
      const also = (a.also || []).flatMap((sel) => groupHere(sc, sel));
      const members = [...sessions].map(([userId]) => ({ userId })).concat(here
        .filter((e) => names === "all" || named(String(e.name)) || also.some((o) => o.id === e.id) || (who.kind === "enemy" && who.id === e.id))
        .map((e) => ({ id: e.id })));
      const ids = await fightersOf(sc.name, members, false, !fights.has(sc.name));
      if (!fights.has(sc.name)) {
        await startTurnMode(sc.name, "trigger " + ctx.trigger.name, ids, ctx.trigger.name).catch((e) => {
          if (!fights.has(sc.name)) throw e; // "already on" from a race is fine
        });
      } else if (names.length || also.length) {
        await changeFighters(sc.name, ids.filter((id) => !sessionByToken(id)[0]), []); // reinforcements
      }
      // The fight is on, but the GM has to know who is missing in it.
      const gone = names === "all" ? [] : names.filter((n) => ![...here, ...[...sessions.values()].map((s) => s.character)]
        .some((e) => [String(e.name).toLowerCase(), String(e.name).toLowerCase().replace(/ \d+$/, "")].includes(n)));
      if (gone.length) throw new Error(`the fight began without "${gone.join('", "')}": nobody here is called that.`);
      break;
    }
    case "turns-end":
      await stopTurnMode(sc.name);
      break;
    case "sound": {
      const at = whereNow(ctx);
      send({ to: "all", type: "trigger-sound", scene: sc.name, sound: a.sound, ...(a.v === undefined ? {} : { v: a.v }), x: at.x, z: at.z });
      break;
    }
    case "music":
      sc.musicBefore ??= music.run("now", { where: whereOf(sc.name) }).catch(() => null);
      await scriptMusic(a, sc.name);
      break;
    case "weather":
      // What the line doesn't say stays as the scene has it.
      setWeather(sc, a.kind ? cleanWeather({ ...ownWeather(sc), k: a.kind, ...(a.kind === "clear" ? { w: CLEAR.w } : {}), ...a.set }) : null, a.fade);
      break;
    case "effect": {
      const at = a.at || whereNow(ctx);
      send({ to: "all", type: "trigger-effect", scene: sc.name, kind: a.kind, x: at.x, z: at.z, seconds: a.seconds });
      break;
    }
    case "shoot": {
      const at = whereNow(ctx);
      send({ to: "all", type: "trigger-shoot", scene: sc.name, kind: a.kind, fromX: a.from.x, fromZ: a.from.z, x: at.x, z: at.z });
      break;
    }
    case "test": {
      if (who.kind !== "player") {
        ctx.test = null; // enemies have no abilities: neither IF passed nor IF failed
        break;
      }
      const s = sessions.get(who.userId);
      if (!s) throw new Error("that player left.");
      const place = { weather: weatherInfo(sc), inside: await placeOf(ctx) };
      const r = await withDice(F.triggerTest, { actorId: s.actorId, ability: a.ability, dr: a.dr, label, place });
      ctx.test = r.passed;
      if (hideRolls) sendTo(who.userId, { type: "roll", hidden: true });
      break;
    }
    case "damage":
    case "heal": {
      const sign = a.op === "damage" ? -1 : 1;
      let r;
      if (who.kind === "player") {
        const s = sessions.get(who.userId);
        if (!s) throw new Error("that player left.");
        r = await withDice(F.triggerHp, { actorId: s.actorId, dice: a.dice, sign, label });
        await sendSheets(who.userId);
      } else {
        r = await withDice(F.triggerHp, { sceneId: syncSceneId, tokenId: who.id, dice: a.dice, sign, label });
      }
      const at = whereNow(ctx);
      if (sign < 0) noteBlow(who, r.hp, "a trap");
      send({ to: "all", type: "trigger-hp", scene: sc.name, userId: who.userId || "", id: who.id || "", x: at.x, z: at.z, amount: sign * r.amount, hp: r.hp, maxHp: r.maxHp });
      if (who.kind === "player") await afterHurt(who.userId, r.before, r.hp);
      await broadcastPositions();
      break;
    }
    case "teleport": {
      const c = ctx.logic.checkpoints.get(a.checkpoint.toLowerCase());
      if (!c) throw new Error(`no checkpoint named "${a.checkpoint}".`);
      if (who.kind === "player") {
        const s = sessions.get(who.userId);
        if (!s) throw new Error("that player left.");
        jumped(who.userId, { x: c.x, z: c.z, y: c.y || 0 });
        reachCheckpoint(s, c);
        zoneUpdate(sc, ctx.key, c.x, c.z, c.y || 0, null);
        await foundry(F.moveToken, { scene: sc.name, sceneId: s.sceneId, tokenId: s.tokenId, x: c.x, z: c.z, y: c.y || 0 });
        send({ to: "all", type: "teleport", scene: sc.name, userId: who.userId, x: c.x, z: c.z, y: c.y || 0 });
      } else {
        const e = (await shownEnemies(sc.name)).find((en) => en.id === who.id);
        if (!e) throw new Error("that enemy is gone.");
        noteSpot(sc, e);
        zoneUpdate(sc, ctx.key, c.x, c.z, c.y || 0, null);
        await foundry(F.enemyMove, { sceneId: syncSceneId, id: who.id, x: c.x, z: c.z, y: c.y || 0, rot: e.rot || 0 });
        creatureJumped(sc, who.id, { x: c.x, z: c.z, y: c.y || 0 });
        await broadcastPositions();
      }
      ctx.x = c.x;
      ctx.z = c.z;
      ctx.y = c.y || 0; // what the script brings after this comes there
      break;
    }
    case "act": {
      // As with TURNS: "Goblin" is every one of them, "Goblin 2" only that one.
      const name = (a.name || "").toLowerCase();
      const is = (n) => [n.toLowerCase(), n.toLowerCase().replace(/ \d+$/, "")].includes(name);
      const that = a.that && ctx.that;
      if (a.groups) await shownEnemies(sc.name);
      const list = a.groups ? groupHere(sc, a) : !a.name || a.that ? [that ? { userId: that.userId, id: that.id } : who.kind === "player" ? { userId: who.userId } : { id: who.id }].filter((w) => w.userId || w.id)
        : [...sessions].filter(([, s]) => s.scene === sc.name && is(String(s.character.name))).map(([userId]) => ({ userId }))
          .concat((await shownEnemies(sc.name)).filter((e) => is(String(e.name))).map((e) => ({ id: e.id })));
      for (const w of list) delete w[w.userId ? "id" : "userId"];
      if (!list.length) throw new Error(a.name ? `nobody here is called "${a.name}".` : 'nobody set this off: write a name, ACT "Name" talk.');
      act(sc, list, a.act, a.seconds, a.keep);
      break;
    }
    case "say":
      send({ to: "all", type: "trigger-say", scene: sc.name, text: a.text });
      await chat(`<b>${label}:</b> ${escapeHtml(a.text)}`);
      break;
    case "door-open":
    case "door-close":
    case "door-toggle":
    case "door-lock":
    case "door-unlock": {
      const found = doorsNamed(sc, a.door);
      if (!found.length) throw new Error(`no door named "${a.door}" (name it with the Door tool).`);
      for (const { key, d } of found) {
        if (a.op === "door-lock" || a.op === "door-unlock") {
          d.lock = a.op === "door-lock";
          sc.lockChanged.set(key, d.lock);
          send(doorStatesMessage("all", sc));
        } else {
          setDoor(sc, key, a.op === "door-open" ? true : a.op === "door-close" ? false : !sc.doorOpen.has(key));
        }
      }
      break;
    }
    case "sticker-show":
    case "sticker-hide": {
      const name = a.name.toLowerCase();
      if (!sc.stickers.has(name)) throw new Error(`no sticker named "${a.name}" (pick it with Select and name it).`);
      const shown = a.op === "sticker-show";
      sc.stickerShown.set(name, shown);
      send({ to: "all", type: "sticker-state", scene: sc.name, name, shown });
      break;
    }
    case "spawn": {
      const type = T.resolveKind(a.kind, Object.keys(ENEMY_TYPES));
      if (!type) throw new Error(`no enemy type '${a.kind}'.`);
      const at = a.at || whereNow(ctx);
      const y = a.y != null ? a.y : ctx.y || 0;
      const list = [];
      for (let i = 0; i < a.count; i++) {
        // The first on the spot, the rest in a ring around it.
        const ang = (i / Math.max(1, a.count - 1)) * Math.PI * 2;
        const r = i === 0 ? 0 : 1 + Math.floor((i - 1) / 8) * 0.8;
        list.push({ type, x: Math.round((at.x + Math.cos(ang) * r) * 100) / 100, z: Math.round((at.z + Math.sin(ang) * r) * 100) / 100,
          rot: 0, y, scene: sc.name, spawned: true, draw: true, groups: Groups.ids(groups, a.groups) });
      }
      // On the floor there, however high it is; the others beside the first.
      const [first] = a.y == null ? await freeSpots(sc, [list[0]]) : list;
      const rest = list.length > 1 ? await freeSpots(sc, list.slice(1).map((e) => ({ ...e, y: first.y })), first) : [];
      const ids = await placeEnemies([first, ...rest]);
      if (a.mine) {
        const player = who.kind === "player" && (sessions.get(who.userId)?.extra ? playersOf(who.userId)[0] : who.userId);
        if (!player) throw new Error("FOR player needs a player who sets it off.");
        for (const tokenId of ids) await foundry(F.charOwners, { sceneId: syncSceneId, actorId: "", tokenId, userId: player, on: true, character: characterNow(player) });
        await refreshParties();
        await broadcastPositions();
      }
      break;
    }
    case "place": {
      if (!PROP_KINDS.includes(a.kind)) throw new Error(`no object '${a.kind}'.`);
      const at = a.at || whereNow(ctx);
      const y = a.y != null ? a.y : (await freeSpots(sc, [{ x: at.x, z: at.z, y: ctx.y || 0 }]))[0].y;
      const o = [a.kind, Math.round(at.x * 100) / 100, Math.round(at.z * 100) / 100, 0, a.size, -1, 0, -1, y];
      sc.worldProps.push(o);
      send({ to: "all", type: "world-prop", scene: sc.name, prop: o });
      break;
    }
    case "give": {
      if (who.kind !== "player") throw new Error("only players get items.");
      const s = sessions.get(who.userId);
      if (!s) throw new Error("that player left.");
      const r = await foundry(F.giveItem, { actorId: s.actorId, name: a.name, count: a.count, label });
      sendTo(who.userId, { type: "trigger-say", text: `${s.character.name} got ${a.count > 1 ? a.count + " x " : ""}${r.name}.` });
      await sendSheets(who.userId);
      break;
    }
    case "wait":
      await new Promise((r) => setTimeout(r, a.seconds * 1000));
      break;
    case "move":
    case "patrol":
    case "wander":
    case "flee":
    case "follow":
    case "halt": {
      // An object with that name, else creatures.
      const that = a.that ? ctx.that : null;
      const o = a.groups ? null : objectNamed(sc, that ? (that.kind === "object" ? that.name : "") : a.name);
      if (o && ["wander", "flee", "follow"].includes(a.op)) throw new Error("only creatures wander, flee and follow.");
      if (o) return a.op === "halt" ? haltObject(sc, o) : startMover(sc, a, o);
      await shownEnemies(sc.name); // (one that was placed just now)
      const list = that ? [sc.beings.get(that.id)].filter(Boolean) : a.groups ? behave.members(sc, a) : behave.find(sc, a.name);
      if (!list.length) throw new Error(a.groups ? `no creature here is ${a.name}.` : a.that ? "THAT is no creature or object here." : `nothing named "${a.name}" to move (name an object with the Object tool, or use an enemy's name).`);
      if (a.op === "halt") await behave.stop(sc, list);
      else if (a.op === "follow" && !a.whom && !who.name) throw new Error('nobody set this off: write whom, FOLLOW "Goblin" "Mike".');
      else behave.command(sc, list, a.op === "follow" ? { ...a, whom: a.whom || who.name } : a);
      break;
    }
    case "stop":
      ctx.stopped = true;
      break;
  }
}

// ---------- Scripted movement (MOVE, PATROL, HALT) ----------
// Named objects glide (clients animate "prop-move"); named enemies/NPCs walk
// (their Foundry token moves, clients replay "enemy-path"). One mover per name.
// The clients know the walls, so one that shows the scene finds the way: a GM's,
// else a player's. While nobody shows the scene, creatures wait.
const routeAsks = new Map(); // request id -> { who, done }: what clients were asked (askClient)
let routeCount = 0;
const ROUTE_WAIT = 20000; // ms: a client still loading the scene answers when it is done

// Asks one client that shows the scene (`first`, if it is given) and waits for the answer; null = none came.
function askClient(sc, question, wait, first = "") {
  const who = first || [...dms].find(([, d]) => d.view === sc.name)?.[0]
    || [...sessions].find(([key, s]) => s.scene === sc.name && !s.extra && !isAway(key))?.[0];
  if (!who) return Promise.resolve(null);
  const req = "r" + ++routeCount;
  return new Promise((resolve) => {
    const done = (msg) => {
      clearTimeout(timer);
      routeAsks.delete(req);
      resolve(msg);
    };
    const timer = setTimeout(done, wait, null);
    routeAsks.set(req, { who, done });
    send({ ...question, to: who, scene: sc.name, req });
  });
}

// The ways creatures need (behave.js): [{ id, start, points }] as the client sees them.
async function askRoutes(sc, list) {
  const msg = await askClient(sc, { type: "route-get", list }, ROUTE_WAIT);
  return (Array.isArray(msg?.list) ? msg.list : []).map((r) => ({ id: String(r?.id), dead: !!r?.dead, unseen: !!r?.unseen, short: !!r?.short, start: cleanPath([r?.start])[0], points: cleanPath(r?.points) }));
}

function stopMovers(sc) {
  sc.moverGen++;
  sc.movers.clear();
  return behave.reset(sc);
}

function propMoveList(sc) {
  return [...sc.propPos].map(([, v]) => v);
}

// An object of the scene by its name: where it is now, on its way too.
function objectNamed(sc, name) {
  const low = String(name || "").toLowerCase();
  const p = low && sc.props.find((o) => typeof o[9] === "string" && o[9].toLowerCase() === low);
  if (!p) return null;
  const at = sc.propPos.get(low), g = sc.glides.get(low);
  const t = g && at ? Math.min(1, (Date.now() - g.began) / g.dur) : 1;
  const [x, z] = !at ? [p[1], p[2]] : g ? [g.from[0] + (at[1] - g.from[0]) * t, g.from[1] + (at[2] - g.from[1]) * t] : [at[1], at[2]];
  return { kind: "object", key: "o:" + low, low, name: p[9], x, z, y: Number(p[8]) || 0, rot: at ? at[3] : p[3] };
}

function glide(sc, o, x, z, rot, dur) {
  sc.glides.set(o.low, { from: [o.x, o.z], began: Date.now(), dur: dur * 1000 });
  sc.propPos.set(o.low, [o.name, x, z, rot]);
  send({ to: "all", type: "prop-move", scene: sc.name, name: o.name, x, z, rot, dur: Math.round(dur * 100) / 100 });
}

function haltObject(sc, o) {
  if (!sc.movers.delete(o.low)) return;
  glide(sc, o, Math.round(o.x * 100) / 100, Math.round(o.z * 100) / 100, o.rot, 0.1);
}

// MOVE and PATROL of an object: it glides. (Creatures: behave.js.)
function startMover(sc, a, o) {
  const me = {};
  sc.movers.set(o.low, me);
  const gen = sc.moverGen;
  const alive = () => sc.movers.get(o.low) === me && gen === sc.moverGen;
  const sleep = (sec) => new Promise((r) => setTimeout(r, Math.max(0, sec) * 1000));
  (async () => {
    let i = 0, dir = 1;
    const pts = a.points;
    while (alive()) {
      const now = objectNamed(sc, o.name);
      if (!now) break; // removed meanwhile
      const [tx, tz] = pts[i];
      const dur = Math.max(0.1, Math.hypot(tx - now.x, tz - now.z) / a.speed);
      glide(sc, now, tx, tz, Math.round(Math.atan2(-(tx - now.x), -(tz - now.z)) * 100) / 100, dur);
      await sleep(dur);
      if (a.op === "move" || !alive()) break;
      if (a.wait) await sleep(a.wait);
      if (a.pingpong) {
        if (i + dir >= pts.length || i + dir < 0) dir = -dir;
        i += dir;
      } else i = (i + 1) % pts.length;
    }
    if (sc.movers.get(o.low) === me) sc.movers.delete(o.low);
  })().catch((e) => console.warn(`Moving "${o.name}" stopped: ${e.message}`));
}

// ---------- Creatures that move by themselves (behave.js) ----------
let writing = Promise.resolve(), toWrite = [];
// Followers walk on and on: where they are goes to Foundry once a second, all together (flushSoon).
const soon = new Map(); // token id -> { id, x, z, y, rot }
function flushSoon() {
  if (!soon.size) return;
  const list = [...soon.values()];
  soon.clear();
  return writeTokens(list).catch((e) => console.warn("Could not store where followers are: " + e.message));
}
// Tokens to be moved are written together, one write after the other. Returns the ids that are gone.
function writeTokens(list) {
  for (const o of list) soon.delete(o.id);
  toWrite.push(...list);
  const run = writing.then(async () => {
    const now = toWrite;
    toWrite = [];
    return now.length ? foundry(F.enemiesMove, { sceneId: syncSceneId, list: now }) : [];
  });
  // (whoever comes while a write waits is in it, and has to hear what it found)
  const mine = run.then((gone) => (lastGone = lastGone.concat(gone).slice(-500)));
  writing = mine.catch(() => {});
  return mine;
}
let lastGone = [];

const behave = Behave({
  isLive,
  idle: (sc, b) => riders.isHauled(sc, b.id), // a vehicle that has to be pulled
  inFight: (name) => !!turnIn(name) || !!kept?.fights.some((t) => t.scene === name), // (one that is about to go on)
  playedAt: (b) => {
    const ride = ridePlace(b.id);
    if (ride) return ride;
    for (const p of possessed.values()) if (p.enemy && p.tokenId === b.id) return p.at || b.at;
    return null;
  },
  people: (sc) => [...sessions].filter(([key, s]) => s.scene === sc.name && !s.bodyElsewhere && downNow.get(key) !== "dead" && (s.at || s.position))
    .map(([key, s]) => ({ key: playerKey(key), userId: key, name: s.character.name, groups: s.groups || [], y: 0, ...(s.at || s.position) })),
  leader: (sc, users, last, of) => leaderAmong(sc, users, last, "", of),
  bring: bringAlong,
  places: (sc) => sc.props.filter((o) => typeof o[9] === "string" && o[9]).map((o) => objectNamed(sc, o[9]))
    .concat([...sc.logic.checkpoints].map(([low, c]) => ({ kind: "place", key: "c:" + low, name: c.name, x: c.x, z: c.z, y: c.y || 0 }))),
  askRoutes,
  write: writeTokens,
  writeSoon: (list) => list.forEach((o) => soon.set(o.id, o)),
  walk: walkEnemy,
  groups: () => groups,
  lockedAt: (sc, b, from, path) => doorsOn(sc, from, path).find((o) => o.d.lock || !behave.opens(b))?.i ?? -1,
  zone: (sc, b, x, z, y) => zoneUpdate(sc, enemyKey(b.id), x, z, y, { kind: "enemy", id: b.id, name: b.name }),
  near: distanceTrigger,
  noteSpot,
  tell: tellBehave,
});
// Vehicles and mounts, and who is on them.
// Where someone ("p:<user>" or "e:<token>") is now; false = dead, null = not in this scene.
function whereIs(sc, key) {
  const id = key.slice(2);
  if (key[0] === "e") {
    const b = sc.beings.get(id);
    return !b ? null : b.dead ? false : { ...behave.where(b), rot: [...possessed.values()].find((p) => p.enemy && p.tokenId === id)?.rot ?? b.rot };
  }
  const s = sessions.get(id);
  if (!s || s.scene !== sc.name || !(s.at || s.position)) return null;
  return s.bodyElsewhere || downNow.get(id) === "dead" ? false : { y: 0, ...(s.at || s.position), rot: s.rot || 0 };
}
const riders = Riders({
  // Behind whoever was put somewhere with it: not in a cave's wall.
  spot: (sc, from, at) => freeSpots(sc, [at], from).then(([p]) => p),
  place: whereIs,
  playedBy: (sc, key) => (key[0] === "e" ? [...possessed].find(([, p]) => p.enemy && p.tokenId === key.slice(2))?.[0] || ""
    : playerIn(key.slice(2), "") || [...possessed].find(([, p]) => p.ownerId === key.slice(2))?.[0] || (led.has(key.slice(2)) ? "led" : "")),
  set(sc, key, at) {
    const id = key.slice(2), to = { x: at.x, z: at.z, y: at.y };
    for (const p of possessed.values()) if (key[0] === "e" ? p.enemy && p.tokenId === id : p.ownerId === id) Object.assign(p, { at: to, rot: p.rot });
    if (key[0] === "e") Object.assign(sc.beings.get(id) || {}, { at: to, rot: at.rot, walk: null });
    else if (sessions.has(id)) sessions.get(id).at = to;
  },
  write(sc, keys, at) {
    const bad = (e) => console.warn("Could not store where riders are: " + e.message);
    const tokens = keys.filter((k) => k[0] === "e").map((k) => ({ id: k.slice(2), x: at.x, z: at.z, y: at.y, rot: at.rot }));
    const written = tokens.length ? writeTokens(tokens).catch(bad) : null;
    for (const k of keys) {
      const s = k[0] === "p" && sessions.get(k.slice(2));
      if (s) foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, x: at.x, z: at.z, y: at.y, rot: at.rot }).catch(bad);
    }
    return written;
  },
  save: (id, keys) => foundry(F.setRide, { sceneId: syncSceneId, list: [{ id, riders: keys }] }).catch((e) => console.warn("Could not store who rides: " + e.message)),
  who: (sc, key) => (key[0] === "e" ? key.slice(2) : sessions.get(key.slice(2))?.actorId || ""),
  seats: (id, seats) => foundry(F.setRide, { sceneId: syncSceneId, list: [{ id, seats }] }).catch((e) => console.warn("Could not store how they sit: " + e.message)),
  hook: (id, hauler) => foundry(F.setRide, { sceneId: syncSceneId, list: [{ id, hauler }] }).catch((e) => console.warn("Could not store who pulls it: " + e.message)),
  changed: (sc) => ridesChanged(sc).catch(() => {}),
  zone(sc, key, x, z, y) {
    const id = key.slice(2);
    if (key[0] === "e") zoneUpdate(sc, key, x, z, y, { kind: "enemy", id, name: sc.beings.get(id)?.name || null });
    else zoneUpdate(sc, key, x, z, y, whoOf(id, sessions.get(id)));
  },
});
// Where a creature is that goes along with others: on somebody's back, or with a driver.
function ridePlace(id) {
  for (const sc of states.values()) {
    if (!sc.beings.has(id)) continue;
    const v = riders.vehicleOf(sc, enemyKey(id));
    return v && v.driver !== enemyKey(id) ? v.at : riders.driverOf(sc, id) || riders.get(sc, id)?.by ? riders.get(sc, id).at : null;
  }
  return null;
}
// Somebody got on or off, or another one drives: all screens, and the turn's distance.
async function ridesChanged(sc) {
  for (let i = 0; broadcasting && i < 20; i++) await new Promise((ok) => setTimeout(ok, 50));
  await broadcastPositions();
  const turn = turnIn(sc.name);
  if (turn && await readBudget(turn)) broadcastTurn(sc.name);
}

// ---------- What they carry, all in all ----------
// Vehicles and players' creatures with whoever is on them: weighed again when somebody gets on or off, or anything
// they have changes. Too much is only told, it never keeps anybody from anything.
const loadOf = new Map(); // token id -> [weight, most (0 = nobody knows), unit]
let weighed = "";
const tooMuch = (l) => l[1] > 0 && l[0] > l[1];
const withOwn = (l, v) => (v?.c ? [l[0], v.c, l[2]] : l); // the GM's own number goes before the rules'
async function weigh(changed) {
  const list = [], where = new Map();
  for (const sc of states.values()) for (const b of sc.beings.values()) {
    const v = riders.get(sc, b.id);
    if (b.dead || !(v || b.owners?.length)) continue;
    where.set(b.id, { b, v });
    list.push({ id: b.id, riders: (v?.keys || []).map((k) => (k[0] === "e" ? { tokenId: k.slice(2) } : { actorId: sessions.get(k.slice(2))?.actorId })).filter((r) => r.tokenId || r.actorId) });
  }
  const now = JSON.stringify(list);
  if (now === weighed && !changed.size) return;
  const all = list.length ? await foundry(F.loads, { sceneId: syncSceneId, list }) : {};
  weighed = now;
  for (const id of [...loadOf.keys()]) if (!all[id]) loadOf.delete(id);
  for (const [id, l] of Object.entries(all)) {
    const { b, v } = where.get(id), was = loadOf.get(id), is = withOwn(l, v);
    loadOf.set(id, l);
    if (!was || !tooMuch(is) || tooMuch(withOwn(was, v))) continue;
    const to = new Set([...dms.keys(), ...(b.owners || []).filter((u) => isHere(u))]);
    for (const k of v?.keys || []) if (k[0] === "p") for (const u of playersOf(k.slice(2))) to.add(u);
    for (const u of to) send({ to: u, type: "away-notice", text: `${b.name} carries too much: ${is[0]} of ${is[1]}${is[2] ? " " + is[2] : ""}.` });
  }
}
function loadEntry(scene, id) {
  const l = loadOf.get(id);
  return l && states.has(scene) ? { ld: withOwn(l, riders.get(states.get(scene), id)) } : {};
}

// The party on the road of a travel scene.
const travel = Travel({
  send,
  foundry,
  scenes: () => states.values(),
  behave,
  walk: walkEnemy,
  write: writeTokens,
  follows: (sc, b) => !!b.owners?.length && !b.dead && !b.body && !riders.driverOf(sc, b.id) && !riders.carried(sc, enemyKey(b.id)) && (behave.isFollowing(b) || !!playerIn("", b.id)),
  put(sc, key, id, at) {
    const who = key ? playerKey(key) : enemyKey(id);
    const moved = placeBeing(sc, who, at);
    zoneUpdate(sc, who, at.x, at.z, at.y, null); // (nothing goes off because of it)
    return moved;
  },
  playedAt: (b) => !!ridePlace(b.id) || [...possessed.values()].some((p) => p.enemy && p.tokenId === b.id),
  walkers: (sc) => [...sessions].filter(([key, s]) => s.scene === sc.name && !s.bodyElsewhere && !downNow.get(key) && (s.at || s.position) && !riders.carried(sc, playerKey(key)))
    .map(([key, s]) => ({ key, s, alone: !led.has(key) && !playerIn(key, "") && ![...possessed.values()].some((p) => p.ownerId === key) })),
  // A character nobody is in walks along; doors aside, like one the GM leads.
  step(sc, key, s, points, write) {
    if (points.length) send({ to: "all", type: "path", scene: sc.name, userId: key, points });
    const who = whoOf(key, s), jumps = teleportedAt.get(key);
    for (const [x, z, face, y] of points) {
      s.at = { x, z, y };
      s.rot = face;
      zoneUpdate(sc, playerKey(key), x, z, y, who);
      if (teleportedAt.get(key) !== jumps) break; // a trigger put them elsewhere
    }
    if (write && s.at) {
      foundry(F.moveToken, { scene: sc.name, sceneId: s.sceneId, tokenId: s.tokenId, ...s.at, rot: s.rot })
        .catch((e) => console.warn(`Could not move ${s.character.name}: ${e.message}`));
    }
  },
});
let downNow = new Map(); // character key -> "dead", "out" ... (refreshFallen)

setInterval(() => {
  if (!page) return; // no connection: they stand still
  for (const sc of states.values()) {
    if (sessions.size) followTick(sc).catch((e) => console.warn("Followers could not go on: " + e.message));
    if (sc.beings.size || sc.near.size || sessions.size) behave.tick(sc);
    travel.tick(sc);
    riders.tick(sc);
  }
}, 200);

// Stops a creature where it is seen, before somebody takes it over.
async function stayHere(tokenId) {
  for (const sc of states.values()) if (sc.beings.has(tokenId)) await behave.halt(sc, [sc.beings.get(tokenId)]);
}

// Creatures ({ id }) and characters ({ userId }) are in a group from now on, or no longer.
async function putInGroup(who, group, on) {
  const list = Array.isArray(who) ? who : [];
  await foundry(Groups.put, { sceneId: syncSceneId, group, on, tokens: list.filter((w) => w?.id).map((w) => String(w.id)),
    actors: list.map((w) => sessions.get(String(w?.userId))?.actorId).filter(Boolean) });
}

// Tells the GMs who look at the scene what its creatures do by themselves: only what changed since the last time.
const behaveTold = new Map(); // GM -> { scene, ids: Map of creature id -> text }
function tellBehave(sc, to = "") {
  for (const [gm, d] of dms) {
    if (d.view !== sc.name || (to && gm !== to)) continue;
    let told = behaveTold.get(gm);
    const first = to || !told || told.scene !== sc.name;
    if (first) behaveTold.set(gm, (told = { scene: sc.name, ids: new Map() }));
    const list = [];
    for (const b of sc.beings.values()) {
      const o = behave.state(b), text = JSON.stringify(o);
      if (told.ids.get(b.id) === text || (!told.ids.has(b.id) && !o.own && !o.doing)) continue;
      told.ids.set(b.id, text);
      list.push(o);
    }
    if (!list.length && !first) continue;
    Bodies.parts(list, MAX_MESSAGE).forEach((part, i) => send({ to: gm, type: "behaviours", scene: sc.name, first: !!first && i === 0, list: part }));
  }
}

// ---------- Import folder (for maps written by people or AI, see LLM.md) ----------
// rules-bot/import/*.json: a whole scene ({name, scene, logic}) is saved into the
// world as if the DM pressed Save; {name, generate: {...}} asks the DM's client to
// run the dungeon generator with those settings and save the result.
const importDir = path.join(__dirname, "import");
let pendingGenerate = [];

// Actors, items and journal entries of a file; how many of each are new.
async function importContent(raw) {
  const c = Campaign.content(raw, { look: cleanLook, model: cleanModel });
  const made = await contentLocked(() => foundry(Campaign.make, { ...c, rules: characterRules() }));
  console.log(`Import: ${made.actors} actors, ${made.items} items, ${made.journal} journal entries.`);
  return made;
}

// A scene, and what its file places in it; how many of those. folder = of the campaign it belongs to.
async function importScene(raw, f, folder) {
  const fileName = sceneFileName(raw.name || f.replace(/\.json$/i, ""));
  if (raw.generate && typeof raw.generate === "object") {
    pendingGenerate.push({ name: fileName, settings: raw.generate });
    console.log("Import: " + fileName + " will be generated by the next DM client.");
    return 0;
  }
  const json = JSON.stringify(cleanScene(raw.scene && typeof raw.scene === "object" ? raw.scene : raw));
  if (json.length > MAX_SCENE_BYTES) throw new Error("too big");
  const { logic, errors } = T.cleanLogic(raw.logic, knownKinds());
  await stateLoads.get(fileName)?.catch(() => {});
  const sc = states.get(fileName);
  outdated.set(fileName, new Set(dms.keys()));
  if (sc) {
    // Known here: whoever is in it gets the change like one that the GM makes.
    const scene = JSON.parse(json);
    changeScene(sc, { scene, logic: raw.logic });
    sc.raw = null; // a GM's next change can't build on what they sent before
    sc.dirty = sc.logicDirty = true;
    await flushScene(fileName);
  } else {
    await foundry(F.saveScene, { fileName, json });
    await foundry(F.saveLogic, { fileName, logic });
  }
  const placed = await importPlaced(raw, fileName, folder);
  for (const gm of dms.keys()) send({ to: gm, type: "scene-replaced", name: fileName });
  console.log("Import: saved scene " + fileName + (errors.length ? " (" + errors.join("; ") + ")" : ""));
  return placed;
}

// The creatures and items of a scene's file, each only once ever.
async function importPlaced(raw, fileName, folder) {
  const { creatures, loot } = Campaign.placed(raw);
  if (!creatures.length && !loot.length) return 0;
  const had = await foundry(Campaign.find, { folder, fileName, actors: [...new Set(creatures.map((c) => c.actor))], items: [...new Set(loot.map((l) => l.item))] });
  const missing = [...creatures.filter((c) => !had.actors[c.actor]).map((c) => c.actor), ...loot.filter((l) => !had.items[l.item]).map((l) => l.item)];
  if (missing.length) throw new Error("it places what no import has brought: " + [...new Set(missing)].join(", "));
  const isNew = (e) => !had.done.includes(e.mark);
  const placeNow = creatures.filter(isNew).map((c) => {
    const a = had.actors[c.actor], look = c.look ? cleanLook(c.look) : null;
    return { type: "actor:" + a.id, ref: null, model: "", attitude: c.attitude, h: 0, ...(look ? bodyLook(look) : { look: "", draw: true }),
      name: c.name || (c.once ? a.name : ""), known: c.known === undefined ? a.known : !!c.known, behave: c.behave, x: c.x, z: c.z, y: c.y, rot: c.rot, scene: fileName };
  });
  const lay = loot.filter(isNew);
  if (placeNow.length) await placeEnemies(placeNow);
  if (lay.length) {
    const items = await lootOf(fileName);
    for (const l of lay)
      items.push({ id: String(nextLootId++), ref: { src: "world", id: had.items[l.item].id }, name: had.items[l.item].name, count: l.count, x: l.x, z: l.z, y: l.y, look: laidLook(l.look) });
    await lootChanged(fileName);
  }
  if (placeNow.length || lay.length) await foundry(Campaign.remember, { fileName, done: [...had.done, ...[...creatures, ...loot].filter(isNew).map((e) => e.mark)] });
  return placeNow.length + lay.length;
}

// One at a time: a second GM who asks meanwhile waits for the same one.
let importing = null;
const runImports = () => (importing ??= readImports().finally(() => { importing = null; }));

// What was read but couldn't be moved away (on Windows a program that has the folder open is enough): never read
// again, or it would overwrite what the GM has changed since. Kept over restarts: { what it is: where it belongs }.
const stuckFile = path.join(importDir, "already-imported.txt");
function readStuck() {
  try { return JSON.parse(fs.readFileSync(stuckFile, "utf8")) || {}; } catch { return {}; }
}
let stuck = null;
// This very file or folder, as it is now: a changed or newly copied one counts as new.
function importId(f) {
  const at = path.join(importDir, f), one = fs.statSync(at);
  const files = one.isDirectory() ? fs.readdirSync(at).filter((n) => n.toLowerCase().endsWith(".json")).sort().map((n) => [n, fs.statSync(path.join(at, n))]) : [["", one]];
  return [one.ino, ...files.map(([n, s]) => `${n}:${s.size}:${Math.round(s.mtimeMs)}`)].join("|");
}

async function readImports() {
  try {
    fs.mkdirSync(importDir, { recursive: true });
  } catch {
    return;
  }
  stuck ??= readStuck();
  const move = (f, sub, note) => {
    let id = "";
    try {
      id = importId(f);
      fs.mkdirSync(path.join(importDir, sub), { recursive: true });
      let name = f;
      if (fs.statSync(path.join(importDir, f)).isDirectory()) for (let n = 2; ["done", "failed"].some((s) => fs.existsSync(path.join(importDir, s, name))); n++) name = `${f} (${n})`;
      fs.renameSync(path.join(importDir, f), path.join(importDir, sub, name));
      if (note) fs.writeFileSync(path.join(importDir, sub, name + ".error.txt"), note);
      if (!(id in stuck)) return;
      delete stuck[id];
    } catch (e) {
      if (id in stuck) return;
      console.warn("Could not move " + f + ": " + e.message);
      stuck[id || f] = sub;
      tellGms(`${f} was read, but can't be moved out of the import folder (is it open in another program?). It won't be read again unless it changes.`);
    }
    try { fs.writeFileSync(stuckFile, JSON.stringify(stuck)); } catch { /* until the bot ends, then */ }
  };
  // Read before, and still there: only try to move it.
  const wasRead = (f) => {
    const sub = stuck[importId(f)];
    if (sub) move(f, sub);
    return !!sub;
  };
  const jsons = (dir) => fs.readdirSync(dir).filter((n) => n.toLowerCase().endsWith(".json"));
  const read = (...at) => JSON.parse(fs.readFileSync(path.join(importDir, ...at), "utf8"));
  for (const f of jsons(importDir)) {
    if (wasRead(f)) continue;
    try {
      const raw = read(f);
      if (Campaign.hasContent(raw)) await importContent(raw);
      if (raw.scene || !Campaign.hasContent(raw)) await importScene(raw, f, "");
      move(f, "done");
    } catch (e) {
      console.warn("Import of " + f + " failed: " + e.message);
      tellGms(`The scene file ${f} in the import folder can't be used: ${e.message}`);
      move(f, "failed", e.message);
    }
  }
  // A folder = a campaign: first who and what is in it, then its scenes.
  for (const dir of fs.readdirSync(importDir, { withFileTypes: true }).filter((d) => d.isDirectory() && !["done", "failed"].includes(d.name)).map((d) => d.name)) {
    if (!jsons(path.join(importDir, dir)).length) continue; // (still being copied, or something else)
    if (wasRead(dir)) continue;
    const wrong = [], scenes = [], sum = { actors: 0, items: 0, journal: 0 };
    let folder = "", placed = 0;
    for (const f of jsons(path.join(importDir, dir))) {
      try {
        const raw = read(dir, f);
        if (Campaign.hasContent(raw)) {
          const made = await importContent(raw);
          for (const k in sum) sum[k] += made[k];
          folder = String(raw.folder || folder);
        }
        if (raw.scene || !Campaign.hasContent(raw)) scenes.push([f, raw]);
      } catch (e) {
        wrong.push(f + ": " + pageError(e));
      }
    }
    for (const [f, raw] of scenes) {
      try {
        placed += await importScene(raw, f, folder);
      } catch (e) {
        wrong.push(f + ": " + pageError(e));
      }
    }
    for (const w of wrong) console.warn("Import of " + dir + ": " + w);
    move(dir, wrong.length ? "failed" : "done", wrong.join("\n"));
    tellGms(wrong.length ? `The import of ${dir} went wrong in part: ${wrong.join("; ")}`
      : `${dir} is imported: ${scenes.length} scenes, ${sum.actors} new actors, ${sum.items} new items, ${sum.journal} new journal entries, ${placed} placed.`);
  }
  if (pendingGenerate.length) {
    const dm = [...dms.keys()][0];
    if (dm) {
      send({ to: dm, type: "generate-request", list: pendingGenerate });
      pendingGenerate = [];
    }
  }
}

// The GM shows a scene to everyone (who = null), or sends some players there, with all that is theirs: their
// further characters, their creatures, what they ride. Everybody else stays where they are, and what
// happens in one scene reaches only those who are in it (send, music.js `w`). Newcomers join in the scene
// shown to all; if everybody has left it, that is the one where most are.
async function sendPeople(from, fileName, who) {
  // Make sure Foundry really has the file before telling players to fetch it.
  await flushScene(fileName);
  const old = shownName();
  // One that another player is in goes where that one goes.
  const goes = ([key, s]) => !who || (s.extra ? [playerIn(key, "") || [...(s.players || [])].find((u) => sessions.get(u)?.scene === s.scene) || ""] : [key]).some((u) => who.includes(u));
  let going = [...sessions].filter((o) => goes(o) && o[1].scene !== fileName);
  if (who && !going.length) throw new Error(who.some((u) => sessions.has(u)) ? "They are in that scene already." : "Choose who is to go there.");
  // Shown to everyone again, and all are there: it is read anew. Else the others come to those who are there.
  const again = !who && old === fileName && !going.length;
  const lived = !again && (fileName === old || peopled().includes(fileName)); // others are there already: it goes on as it is
  // The players come back to a paused fight: everything there is as they left it.
  const resumed = again || lived ? null : fights.get(fileName) || null;
  let sc;
  if (lived) sc = await openScene(fileName);
  else {
    const file = await foundry(F.loadScene, { fileName });
    const logic = T.cleanLogic(await foundry(F.loadLogic, { fileName })).logic;
    // A newly shown scene starts afresh; shown again, sprung ONCE traps stay sprung.
    sc = again || resumed ? stateNow(fileName) : newState(fileName);
    if (!resumed) {
      sc.doorOpen.clear(); // every door shut
      sc.lockChanged.clear();
      sc.stickerShown.clear();
      sc.weather = null;
      sc.worldProps = [];
    }
    fillState(sc, file, logic);
    if (states.has(fileName) && states.get(fileName) !== sc) stopMovers(states.get(fileName));
    states.set(fileName, sc);
    sc.path = await foundry(F.scenePath, { fileName });
    await storeExact(sc);
  }
  if (resumed) holdTurn(resumed); // until resumeFight
  const show = async () => {
    currentScene = { name: fileName, path: sc.path || (await foundry(F.scenePath, { fileName })), version: String(sc.version || Date.now()), worldId: await foundry(() => game.world.id) };
    rememberCurrentScene();
  };
  const before = who ? going[0][1].scene : old;
  const left = new Set(going.map(([, s]) => s.scene));
  if (!who) left.add(old);
  left.delete(fileName);
  const moves = !again && (going.length > 0 || !who);
  if (moves) sceneMovingUntil = Date.now() + 20000;
  try {
    if (!who) await show();
    if (moves) {
      // The dead stay behind. One that nobody is in goes no further.
      await flushMoves();
      const dead = await leaveBodies(going.map(([, s]) => s));
      for (const [key, s] of going) if (s.extra && dead.includes(s.actorId) && !playerIn(key, "")) await leaveScene(key, "");
      going = going.filter(([key, s]) => sessions.get(key) === s);
    }
    const spots = resumed ? resumed.spots : new Map();
    const stay = who ? new Set([...sessions.values()].filter((s) => !going.some(([, g]) => g === s)).map((s) => s.scene)) : new Set();
    const users = who ? going.filter(([, s]) => !s.extra).map(([key]) => key) : null; // whose creatures go too
    const mounts = ridden(left, going.map(([key]) => key), users);
    for (const [userId, s] of going) {
      led.delete(userId); // the GM's walk ends here
      stateNow(s.scene).zones.delete(playerKey(userId));
      // Those they leave behind fight on without them; else the fight waits for them (where they stand then).
      const fight = fights.get(s.scene);
      if (fight && stay.has(s.scene)) await changeFighters(s.scene, [], [s.tokenId], false).catch((e) => console.warn("Could not take somebody out of the fight: " + e.message));
      else fight?.spots.set(userId, s.at || s.position);
      s.scene = fileName;
    }
    for (const name of left) if (states.has(name)) for (const id of mounts) riders.forget(states.get(name), id);
    noteApart(who ? "" : "all");
    if (!peopled().includes(shownName()) && peopled().length) await showMost();
    for (const name of left) {
      if (states.has(name)) restScene(states.get(name));
      if (fights.has(name) && !turnIn(name)) {
        holdTurn(fights.get(name)); // nobody left to fight: it waits for them
        broadcastTurn(name);
      }
    }
    // What they heard goes on where they come to, unless others are there already.
    await music.run("groups", { names: peopled(), here: fileName, from: lived ? "" : before }).catch((e) => console.warn("Music: " + e.message));
    console.log(who ? `Sent to ${fileName}: ${going.map(([, s]) => s.character.name).join(", ")}` : "Showing scene to players: " + fileName);
    // Players stay in whoever they play; a GM's Play as ends when that one goes, or its scene rests.
    for (const [u, p] of [...possessed]) {
      if (!dms.has(u)) {
        if (going.some(([key]) => key === u)) p.scene = fileName;
      } else if (moves && (p.ownerId ? going.some(([key]) => key === p.ownerId) : left.has(p.scene) && !isLive(p.scene))) endPossession(u, "The players were shown another scene.");
    }
    if (!who && !lived) {
      send(loadSceneMessage("all"));
      await sendSceneState("all", sc);
    } else {
      for (const [key] of going) {
        if (!isHere(key)) continue;
        send(loadSceneMessage(key, fileName));
        await sendSceneState(key, sc);
      }
      if (!who) for (const key of making.keys()) send(loadSceneMessage(key)); // (they fetch it ahead)
    }
    if (!resumed && !lived) runStarts(sc);
    if (moves) {
      await sendAllToSpawn(sc, spots, going.map(([, s]) => s));
      const moved = left.size ? await moveCreatures(left, sc, spots, users, mounts) : [];
      for (const [u, p] of [...possessed]) {
        if (!p.enemy) continue;
        if (dms.has(u)) {
          if (moved.includes(p.tokenId) && p.scene !== fileName) endPossession(u, "The players were shown another scene.");
        } else if (going.some(([key]) => key === u) && !moved.includes(p.tokenId)) endPossession(u, p.character.name + " is dead.");
      }
      sceneMovingUntil = 0;
      await refreshParties();
      forgetCreatures(left, moved); // (a look at the old scene may still have been on its way)
      if (lived && turnIn(fileName)) for (const [, s] of going) await joinFight(s);
    }
  } finally {
    sceneMovingUntil = 0;
  }
  send({ to: from, type: "scene-shown", name: fileName, who: who ? going.filter(([, s]) => !s.extra).map(([, s]) => s.character.name) : null });
  if (!lived && sc.scene.mix) await startMix(from, sc.scene.mix, fileName, true);
  else if (hushed && !who) hush(false);
  combatMusic(true); // others hear it than before
  sendMix({});
  if (resumed) await resumeFight(fileName);
  flows.refresh(); // who can be asked has changed with the scene
  if (moves) await broadcastPositions();
}

// Nobody is on the scene shown to all any more: the one where most are takes its place, for whoever comes new.
async function showMost() {
  const n = new Map();
  for (const s of sessions.values()) n.set(s.scene, (n.get(s.scene) || 0) + 1);
  const name = [...n].sort((a, b) => b[1] - a[1])[0][0];
  const sc = await openScene(name);
  currentScene = { name, path: sc.path, version: String(sc.version), worldId: await foundry(() => game.world.id) };
  noteApart();
}

// Keeps who is in another scene than the one shown to all, for when they or the rules bot come back.
// gone: an actor that is out of the game; "all": everybody was called together.
function noteApart(gone = "") {
  const was = JSON.stringify(apart);
  if (gone === "all") apart = {};
  else delete apart[gone];
  for (const s of sessions.values()) {
    if (s.scene && s.scene !== shownName()) apart[s.actorId] = s.scene;
    else delete apart[s.actorId];
  }
  if (JSON.stringify(apart) !== was) rememberCurrentScene();
}

// The GMs see who is where: { userId, name, player, scene, away, extra } of every character of the players.
const heardAt = new Map(); // GM -> the scene whose music they hear
const whereSent = new Map(); // GM -> what they were last told, as text
function tellWhere() {
  const list = [...sessions].map(([userId, s]) => ({ userId, name: s.character.name, player: userNames.get(userId) || "", scene: s.scene, away: isAway(userId), ...(s.extra ? { extra: true } : {}) }))
    .sort((a, b) => a.name.localeCompare(b.name));
  const msg = { type: "where", shown: shownName(), list }, text = JSON.stringify(msg);
  for (const gm of dms.keys()) {
    if (whereSent.get(gm) === text) continue;
    whereSent.set(gm, text);
    send({ to: gm, ...msg });
  }
}

// A newly shown scene: every player who comes starts at its spawn point, or where
// they stood when they left the fight there (spots).
async function sendAllToSpawn(sc, spots, going) {
  let i = 0;
  for (const [userId, s] of sessions) {
    if (!going.includes(s)) continue;
    let at = spots.get(userId) || (sc.spawn ? { x: sc.spawn[0], z: sc.spawn[1], y: sc.spawn[2] } : null);
    if (travel.road(sc) && !spots.has(userId)) { // two abreast on the road
      const [x, z] = travel.place(sc, i++);
      at = { x: at ? at.x + x : x, z: at ? at.z + z : z, y: at ? at.y : 0 };
    }
    if (!at) continue;
    const { x, z, y } = at;
    jumped(userId, { x, z, y });
    s.checkpointName = "";
    sc.zones.delete(playerKey(userId));
    await foundry(F.moveToken, { scene: sc.name, sceneId: s.sceneId, tokenId: s.tokenId, x, z, y }).catch(() => {});
    send({ to: "all", type: "teleport", scene: sc.name, userId, x, z, y });
  }
}

// A player who leaves: their character stays where it stands, marked as disconnected,
// until they rejoin or the GM removes it. A GM may play it meanwhile ("Play as").
function onUserConnection(userId, connected) {
  if (connected) return;
  models.clean(userId);
  aims.get(userId)?.done(null);
  if (rolled.has(userId)) dropRolls(userId);
  if (making.delete(userId)) tellMaking();
  const playing = possessed.get(userId);
  left.set(userId, { dm: dms.get(userId), playing });
  if (dms.delete(userId)) queues.delete(userId);
  if (playing && playing.ownerId && pendingMoves.has(userId)) {
    pendingMoves.set(playing.ownerId, pendingMoves.get(userId)); // a GM who left: the last steps still count
  }
  const last = pendingMoves.get(userId);
  if (playing && playing.enemy && last) {
    foundry(F.enemyMove, { sceneId: playing.sceneId, id: playing.tokenId, x: last.x, z: last.z, rot: Number(playing.rot) || 0, y: last.y }).catch(() => {});
  }
  if (playing) pendingMoves.delete(userId);
  possessed.delete(userId);
  looking.delete(userId);
  shoppers.delete(userId);
  carriers.delete(userId);
  const before = new Map([...sessions.keys()].map((key) => [key, isAway(key)]));
  if (joining.has(userId)) leftEarly.add(userId);
  flows.forget(userId);
  const s = sessions.get(userId);
  if (s) s.away = true;
  flows.refresh();
  if (!s) return;
  queues.delete(userId);
  console.log(s.character.name + " disconnected.");
  broadcastPositions();
  for (const [key, c] of sessions) {
    if (before.get(key) || !isAway(key) || turnIn(c.scene)?.player?.userId !== key) continue;
    broadcastTurn(c.scene);
    tellAwayTurn(key, c);
  }
}

// Once a second, tell every client where all the joined players' tokens and the
// shown scene's enemies are. Also called right after the DM changes enemies.
let broadcasting = false;
// Foundry has a walking creature at the end of its way already. Where it is now is for those who
// weren't told the way (seesMoving, or they came later).
function onItsWay(scene, id) {
  const b = states.get(scene)?.beings.get(id), way = b && behave.rest(b);
  return way ? { w: way.from.map((n) => Math.round(n * 100) / 100) } : {};
}

async function broadcastPositions() {
  if (broadcasting || renaming || !page || !syncSceneId) return;
  if (sessions.size === 0 && dms.size === 0) return;
  broadcasting = true;
  try {
    await flushSoon();
    // One list for each scene that players are on or a GM looks at.
    const list = [...sessions.entries()].map(([userId, s]) => ({ userId, tokenId: s.tokenId, scene: s.scene }));
    const down = await refreshFallen().catch((e) => (console.warn("Could not read who is down: " + e.message), new Map()));
    const views = [...dms.values()].map((d) => d.view).filter(Boolean);
    for (const scene of new Set([shownName(), ...list.map((s) => s.scene), ...views])) {
      const tokens = list.filter((s) => s.scene === scene);
      const r = await readPositions({ sceneId: syncSceneId, tokens, sceneTag: scene });
      const living = shareBodies(scene, r.enemies, tokens.length || scene === shownName() ? ["all"] : audienceOf(scene));
      const msg = { type: "positions", players: r.players.filter((p) => !sessions.get(p.userId)?.bodyElsewhere).map((p) => {
        const s = sessions.get(p.userId);
        return { ...p, away: !!s && isAway(p.userId) && (!s.extra || s.players.size > 0), extra: !!s?.extra, rot: s?.rot, down: down.get(p.userId) || "", ac: states.get(scene)?.acts.get("p:" + p.userId) };
      }), enemies: living.map((e) => ({ ...e, ...(states.has(scene) ? riders.entry(states.get(scene), e) : {}), ...loadEntry(scene, e.id), ...onItsWay(scene, e.id), ...((e.ow || e.ot) && comesAlong(scene, e.id) ? { fo: 1 } : {}), ac: states.get(scene)?.acts.get("e:" + e.id) })), ...(r.fxs?.length ? { fxs: r.fxs } : {}), scene };
      const turn = turnIn(scene);
      if (turn && limitTurn(turn)) broadcastTurn(scene);
      if (isLive(scene)) send({ to: "all", ...msg });
      else for (const [gm, d] of dms) if (d.view === scene) send({ to: gm, ...msg });
    }
    tellWhere();
    tellGroups();
    for (const gm of dms.keys()) { // one who looks at another scene now hears what is heard there
      const at = soundScene(gm);
      if (heardAt.has(gm) && heardAt.get(gm) !== at) send(mixMessage(gm));
      heardAt.set(gm, at);
    }
    watchers().forEach(lookAround);
    if (namesChanged) {
      namesChanged = false;
      tellNames();
    }
  } catch (e) {
    console.error("Could not read token positions: " + e.message);
  } finally {
    broadcasting = false;
  }
}

// Write each moving player's latest position to their Foundry token. One run after the other: they reach
// Foundry in the order they were walked, and whoever waits for it knows that all of them are written.
function flushMoves() {
  return (flushMoves.last = (flushMoves.last || Promise.resolve()).catch(() => {}).then(writeMoves));
}

async function writeMoves() {
  for (const userId of [...pendingMoves.keys()]) {
    const pos = pendingMoves.get(userId); // (as of now: they walked on while the others were written)
    if (!pos) continue;
    pendingMoves.delete(userId);
    const s = actingSession(userId);
    if (!s) continue;
    const jumped = teleportedAt.get(userId);
    try {
      if (s.enemy) {
        await foundry(F.enemyMove, { sceneId: s.sceneId, id: s.tokenId, x: pos.x, z: pos.z, rot: Number(s.rot) || 0, y: pos.y });
        stateNow(s.scene).movedFrom.delete(s.tokenId); // whoever plays it decides where it stands
      } else await foundry(F.moveToken, { scene: s.scene, sceneId: s.sceneId, tokenId: s.tokenId, x: pos.x, z: pos.z, y: pos.y, rot: s.rot });
    } catch (e) {
      if (e.cut && teleportedAt.get(userId) !== jumped) continue; // (put elsewhere meanwhile)
      if (e.cut && !pendingMoves.has(userId) && sessions.has(userId)) pendingMoves.set(userId, pos); // later
      else send({ to: userId, type: "error", message: e.message });
    }
  }
}

let noting = false;
setInterval(() => {
  if (noting || !page || !(sessions.size || dms.size)) return;
  noting = true;
  notePlaces().catch((e) => console.warn("Could not note who is inside: " + e.message)).finally(() => (noting = false));
}, 1000);

let ticking = false;
setInterval(async () => {
  if (ticking || !page || renaming) return;
  ticking = true;
  try {
    await flushMoves();
    if (sessions.size || dms.size) await raiseBodies().catch((e) => console.warn("Could not read who lives again: " + e.message));
    if (making.size || dms.size || [...sessions.keys()].some(isHere)) await refreshParties().catch((e) => console.warn("Could not read whose the characters are: " + e.message));
    if (making.size) await refreshMaking().catch((e) => console.warn("Could not read whose the characters are: " + e.message));
    await broadcastPositions();
    trades.check();
    await newChars.check().catch((e) => console.warn("Could not look after a question for the GM: " + e.message));
    if (sessions.size || dms.size) await refreshGraves().catch((e) => console.warn("Could not read the dead characters: " + e.message));
    if (sessions.size || dms.size) await tellPeople().catch((e) => console.warn("Could not read who is here: " + e.message));
    await refreshSheets().catch((e) => console.warn("Could not read the changed sheets: " + e.message));
  } finally {
    ticking = false;
  }
}, 1000);

let worldName = "";
let ready = false; // players can join
const BOOT = Date.now().toString(36) + Math.random().toString(36).slice(2, 8); // which start of the rules bot this is

(async () => {
  // The whole start is tried up to 3 times: a slow or busy Foundry (page load
  // or join form timing out) usually works on the next try.
  for (let attempt = 1; ; attempt++) {
    try {
      await startFoundry();
      break;
    } catch (e) {
      if (attempt >= 3 || /no user named|already logged into|must be a Gamemaster|not enabled in this world|Could not log in/.test(e.message)) {
        console.error("Rules bot could not start: " + e.message);
        process.exit(1);
      }
      console.warn(`Start failed (try ${attempt} of 3): ${e.message} Trying again ...`);
      page = null;
      const old = tab;
      tab = null;
      if (old) await old.context().close().catch(() => {});
      await new Promise((r) => setTimeout(r, 4000));
    }
  }
  try {
    syncSceneId = await foundry(F.syncScene, { sceneName: config.syncSceneName });
    await foundry(F.startNames, { sceneId: syncSceneId });
    // A remembered scene from another world would only give players a 404.
    if (currentScene && currentScene.worldId !== (await foundry(() => game.world.id))) {
      currentScene = null;
    }
    await loadShownLogic();
    await shareSplash().catch((e) => console.warn("Could not share the log-in picture: " + e.message));
    // The asset library's lists, for players without the library (library.js).
    if (library.available()) {
      await library.syncIndexes().catch((e) => console.error("Could not share the asset library list: " + e.message));
    } else {
      console.warn("No asset library next to the rules bot: players will see placeholders for library objects.");
    }
    await clock.start().catch((e) => console.warn("Could not read Foundry's world time: " + e.message));
    await travel.players().catch((e) => console.warn("Could not read who may set off: " + e.message));
    await newChars.load().catch((e) => console.warn("Could not read the settings for new characters: " + e.message));
    await bigPictures.load().catch((e) => console.warn("Could not read the picture rule: " + e.message));
    await sharedModels.load().catch((e) => console.warn("Could not read the shared models: " + e.message));
    await foundry(F.charDrop, { finished: !newChars.rerolls() }).catch((e) => console.warn("Could not delete old rolled characters: " + e.message));
    await restorePlayers().catch((e) => console.warn("Could not bring back the disconnected characters: " + e.message));
    await takeUpFights().catch((e) => console.error("Could not go on with a fight: " + e.message));
    kept = null;
    ready = true;
    flows.refresh();
    send({ to: "all", type: "started", boot: BOOT }); // whoever was in the game with a rules bot before us joins again
    // Only now can players join (the game waits for this line before the GM logs in).
    console.log("Logged into world '" + worldName + "' as " + config.botUser + ". Waiting for players.");
  } catch (e) {
    console.error("Rules bot could not start: " + e.message);
    process.exit(1);
  }
})();
