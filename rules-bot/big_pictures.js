// Oversized character pictures are only downloaded after the GM allows them.
const DEFAULT_LIMIT = 10;
const MIN_ID = -2e9;
const PENDING_MAX = 200;

// A picture's path may arrive encoded: "://" is already a plain web address, otherwise "+" is a space,
// the rest is percent-decoded, cut at "?", and no leading "/" is kept.
const plain = (path) => {
  if (typeof path !== "string") return path;
  if (path.includes("://")) return path;
  let text = path.replace(/\+/g, " ");
  try {
    text = decodeURIComponent(text);
  } catch (e) {
    // keep the text as it is
  }
  const cut = text.indexOf("?");
  if (cut >= 0) text = text.slice(0, cut);
  return text.replace(/^\//, "");
};

async function state({ set, reset, answers }) {
  const gameplayText = game.user.getFlag("foundry3d", "gameplay") || "{}";
  const gameplay = JSON.parse(gameplayText);
  if (Number.isFinite(set) && set > 0) gameplay.pictureLimit = set;
  if (reset) delete gameplay.pictureLimit;
  const nextGameplay = JSON.stringify(gameplay);
  if (nextGameplay !== gameplayText) await game.user.setFlag("foundry3d", "gameplay", nextGameplay);

  const savedAnswers = JSON.parse(game.user.getFlag("foundry3d", "bigPictures") || "{}");
  const nextAnswers = answers === undefined ? savedAnswers : answers;
  if (answers !== undefined && JSON.stringify(nextAnswers) !== JSON.stringify(savedAnswers)) {
    await game.user.setFlag("foundry3d", "bigPictures", JSON.stringify(nextAnswers));
  }
  return {
    limit: Number.isFinite(gameplay.pictureLimit) && gameplay.pictureLimit > 0 ? gameplay.pictureLimit : DEFAULT_LIMIT,
    answers: nextAnswers,
  };
}

module.exports = (d) => {
  let limit = DEFAULT_LIMIT, answers = {}, last = MIN_ID;
  const known = new Set(), owners = new Map(), asks = new Map(), reported = new Set(), pending = new Map();
  const withinSeen = new Set(); // "user\u0000path" for sizes within the limit
  const pendingReports = [];
  const allowed = () => Object.entries(answers).filter(([, yes]) => yes === true).map(([path]) => path);
  const refusedCount = () => Object.values(answers).filter((yes) => yes === false).length;
  const rule = (to = "all", retry = []) => d.send({ to, type: "pictures-rule", limit, allowed: allowed(), retry, refusedCount: refusedCount() });
  const nameFor = (path) => {
    const set = owners.get(path);
    if (set && set.size > 0) {
      const first = set.values().next().value;
      return { id: first, name: d.who(first) };
    }
    for (const [id, s] of d.sessions()) if (plain(s.art) === path || plain(s.look?.pic) === path) return { id, name: d.who(id) };
    return { id: "", name: "" };
  };
  // Everyone hears a "no": every owner of the path, or the id nameFor finds without owners.
  const refuseHear = (path) => {
    const ids = owners.has(path) ? [...owners.get(path)] : [nameFor(path).id];
    const users = new Set();
    for (const id of ids) {
      if (!id) continue;
      const people = d.players ? d.players(id) : [id];
      for (const user of people) if (user) users.add(user);
    }
    for (const user of users) d.send({ to: user, type: "picture-refused", userId: user });
  };
  const close = (id) => {
    asks.delete(id);
    for (const gm of d.gms()) d.send({ to: gm, type: "prompt-done", id, step: 1 });
  };
  const closeAll = () => { for (const id of [...asks.keys()]) close(id); };
  const retryPaths = () => [...reported].filter((path) => answers[path] !== true);
  const ask = (path, bytes) => {
    const who = nameFor(path), size = bytes > 0 ? `${(bytes / (1024 * 1024)).toFixed(1).replace(/\.0$/, "")} MB` : "an unknown size";
    const id = --last;
    const prompt = { type: "prompt", id, step: 1, name: who.name, title: "A large picture?", hidden: false,
      text: `${who.name ? `${who.name}'s ` : "This "}picture is ${size} (the limit is ${limit} MB). Show it?`,
      choices: [{ id: "yes", label: "Show it" }, { id: "no", label: "Don't show it" }] };
    asks.set(id, { path, userId: who.id, prompt });
    for (const gm of d.gms()) d.send({ ...prompt, to: gm });
  };
  const reportKnown = (user, path, bytes) => {
    reported.add(path);
    if (answers[path] === true) {
      rule(user, [path]);
      return;
    }
    if (answers[path] === false) {
      refuseHear(path);
      return;
    }
    if ([...asks.values()].some((a) => a.path === path)) return;
    if (bytes > 0 && bytes <= limit * 1024 * 1024) {
      const key = `${user}\u0000${path}`;
      if (withinSeen.has(key)) {
        ask(path, 0); // already tried within this limit for this user and path
        return;
      }
      withinSeen.add(key);
      rule(user, [path]); // the client had an older limit; let it try its current one
      return;
    }
    ask(path, bytes);
  };
  const remember = (path, user = "") => {
    if (typeof path !== "string" || !path) return;
    path = plain(path);
    known.add(path);
    if (user) {
      let set = owners.get(path);
      if (!set) {
        set = new Set();
        owners.set(path, set);
      }
      set.add(user);
    }
    if (pending.has(path)) {
      const report = pending.get(path);
      pending.delete(path);
      const i = pendingReports.indexOf(path);
      if (i >= 0) pendingReports.splice(i, 1);
      reportKnown(report.user, path, report.bytes);
    }
  };
  const syncForLimit = () => {
    closeAll();
    withinSeen.clear();
    rule("all", retryPaths());
  };

  return {
    remember,
    async load() {
      const r = await d.foundry(state, {});
      limit = r.limit;
      answers = r.answers || {};
      rule();
    },
    sync: rule,
    limitBytes: () => limit * 1024 * 1024,
    // The GM already allowed this picture elsewhere: close any open question for it, mark it allowed, persist.
    async allow(path) {
      path = plain(path);
      if (answers[path] === true) return;
      for (const id of [...asks.keys()]) if (asks.get(id).path === path) close(id);
      answers[path] = true;
      await d.foundry(state, { answers });
      rule();
    },
    here(gm) { rule(gm); for (const a of asks.values()) d.send({ ...a.prompt, to: gm }); },
    has: (id) => id <= MIN_ID,
    async report(user, path, bytes) {
      path = plain(path);
      if (!known.has(path)) {
        if (pending.has(path)) {
          if (bytes > pending.get(path).bytes) pending.set(path, { user, bytes });
          return;
        }
        if (pending.size >= PENDING_MAX) pending.delete(pendingReports.shift());
        pending.set(path, { user, bytes });
        pendingReports.push(path);
        return;
      }
      reportKnown(user, path, bytes);
    },
    async answer(id, choice) {
      const a = asks.get(id);
      close(id);
      if (!a) return;
      answers[a.path] = choice === "yes";
      await d.foundry(state, { answers });
      rule();
      if (choice !== "yes") refuseHear(a.path);
    },
    async gm(gm, set) {
      if (set === null) {
        const r = await d.foundry(state, { reset: true });
        limit = r.limit;
        syncForLimit();
        return;
      }
      const next = Number(set?.pictureLimit);
      if (set?.pictureLimit !== undefined && Number.isFinite(next) && next > 0) {
        const r = await d.foundry(state, { set: next });
        limit = r.limit;
        syncForLimit();
      } else if (set?.resetPictures) {
        const kept = Object.fromEntries(Object.entries(answers).filter(([, yes]) => yes === true));
        await d.foundry(state, { answers: kept });
        answers = kept;
        syncForLimit();
      } else rule(gm);
    },
  };
};
Object.assign(module.exports, { state });
