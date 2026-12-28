// Oversized character pictures are only downloaded after the GM allows them.
const DEFAULT_LIMIT = 10;
const MIN_ID = -2e9;
const PENDING_MAX = 200;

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
  const pendingReports = [];
  const allowed = () => Object.entries(answers).filter(([, yes]) => yes === true).map(([path]) => path);
  const refusedCount = () => Object.values(answers).filter((yes) => yes === false).length;
  const rule = (to = "all", retry = []) => d.send({ to, type: "pictures-rule", limit, allowed: allowed(), retry, refusedCount: refusedCount() });
  const nameFor = (path) => {
    const owner = owners.get(path);
    if (owner) return { id: owner, name: d.who(owner) };
    for (const [id, s] of d.sessions()) if (s.art === path || s.look?.pic === path) return { id, name: d.who(id) };
    return { id: "", name: "" };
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
      const owner = nameFor(path).id;
      if (owner) d.send({ to: owner, type: "picture-refused", userId: owner });
      return;
    }
    if (bytes > 0 && bytes <= limit * 1024 * 1024) {
      rule(user, [path]); // the client had an older limit; let it try its current one
      return;
    }
    if ([...asks.values()].some((a) => a.path === path)) return;
    ask(path, bytes);
  };
  const remember = (path, user = "") => {
    if (typeof path !== "string" || !path) return;
    known.add(path);
    if (user) owners.set(path, user);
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
    here(gm) { rule(gm); for (const a of asks.values()) d.send({ ...a.prompt, to: gm }); },
    has: (id) => id <= MIN_ID,
    async report(user, path, bytes) {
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
      if (choice !== "yes" && a.userId) d.send({ to: a.userId, type: "picture-refused", userId: a.userId });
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
