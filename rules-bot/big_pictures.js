// Oversized character pictures are only downloaded after the GM allows them.
const DEFAULT_LIMIT = 10;
const MIN_ID = -2e9;

async function state({ set, answers, reset, sizes }) {
  const old = JSON.parse(game.user.getFlag("foundry3d", "gameplay") || "{}");
  if (Number.isFinite(set) && set > 0) old.pictureLimit = set;
  if (reset) delete old.pictureLimit;
  await game.user.setFlag("foundry3d", "gameplay", JSON.stringify(old));
  let kept = JSON.parse(game.user.getFlag("foundry3d", "bigPictures") || "{}");
  if (answers) {
    kept = answers;
    await game.user.setFlag("foundry3d", "bigPictures", JSON.stringify(kept));
  }
  let storedSizes = JSON.parse(game.user.getFlag("foundry3d", "bigPictureSizes") || "{}");
  if (sizes) {
    storedSizes = sizes;
    await game.user.setFlag("foundry3d", "bigPictureSizes", JSON.stringify(storedSizes));
  }
  return { limit: Number.isFinite(old.pictureLimit) && old.pictureLimit > 0 ? old.pictureLimit : DEFAULT_LIMIT, answers: kept, sizes: storedSizes };
}

module.exports = (d) => {
  let limit = DEFAULT_LIMIT, answers = {}, last = MIN_ID;
  const known = new Set(), owners = new Map(), asks = new Map();
  let sizes = {};
  const remember = (path, user) => {
    if (typeof path !== "string" || !path) return;
    known.add(path);
    if (user) owners.set(path, user);
  };
  const allowed = () => Object.entries(answers).filter(([, yes]) => yes === true).map(([path]) => path);
  const rule = (to = "all", retry = []) => d.send({ to, type: "pictures-rule", limit, allowed: allowed(), retry,
    refusedCount: Object.values(answers).filter((yes) => yes === false).length });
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
  const question = (path, bytes) => {
    const who = nameFor(path), mb = bytes > 0 ? `${(bytes / (1024 * 1024)).toFixed(1).replace(/\.0$/, "")} MB` : "an unknown size";
    const id = --last;
    const prompt = { type: "prompt", id, step: 1, name: who.name, title: "A large picture?", hidden: false,
      text: `${who.name ? `${who.name}'s ` : "This "}picture is ${mb} (the limit is ${limit} MB). Show it?`,
      choices: [{ id: "yes", label: "Show it" }, { id: "no", label: "Don't show it" }] };
    asks.set(id, { path, userId: who.id, prompt });
    for (const gm of d.gms()) d.send({ ...prompt, to: gm });
    return who;
  };
  const sync = (to = "all", retry = []) => { rule(to, retry); };

  return {
    remember,
    async load() {
      const r = await d.foundry(state, {});
      limit = r.limit; answers = r.answers || {}; sizes = r.sizes || {};
      await d.foundry(state, { answers });
      sync();
    },
    sync,
    here(gm) { sync(gm); for (const a of asks.values()) d.send({ ...a.prompt, to: gm }); },
    has: (id) => id <= MIN_ID,
    async report(user, path, bytes) {
      if (!known.has(path)) {
        return;
      }
      if (bytes > 0) {
        sizes[path] = bytes;
        await d.foundry(state, { sizes });
      }
      if (bytes > 0 && bytes <= limit * 1024 * 1024) {
        answers[path] = true;
        await d.foundry(state, { answers });
        sync();
        return;
      }
      if (Object.hasOwn(answers, path)) {
        const owner = nameFor(path).id;
        if (answers[path] === false && owner) d.send({ to: owner, type: "picture-refused", userId: owner });
        return;
      }
      if ([...asks.values()].some((a) => a.path === path)) return;
      const a = question(path, bytes);
      if (!d.gms().length) return;
    },
    async answer(id, choice) {
      const a = asks.get(id);
      close(id);
      if (!a) return;
      answers[a.path] = choice === "yes";
      await d.foundry(state, { answers });
      sync();
      if (choice !== "yes" && a.userId) d.send({ to: a.userId, type: "picture-refused", userId: a.userId });
    },
    async gm(gm, set) {
      let sent = false;
      if (set === null) {
        const r = await d.foundry(state, { reset: true }); limit = r.limit;
        sync();
        sent = true;
      }
      const next = Number(set?.pictureLimit);
      if (set?.pictureLimit !== undefined && Number.isFinite(next) && next > 0) {
        const r = await d.foundry(state, { set: next }); limit = r.limit;
        for (const [path, bytes] of Object.entries(sizes)) if (bytes > 0 && bytes <= limit * 1024 * 1024) answers[path] = true;
        await d.foundry(state, { answers });
        sync();
        sent = true;
      }
      if (set?.resetPictures) {
        const retry = Object.entries(answers).filter(([, yes]) => yes === false).map(([path]) => path);
        answers = {};
        const r = await d.foundry(state, { answers });
        limit = r.limit;
        sync("all", retry);
        sent = true;
      }
      if (!sent) sync(gm);
    },
  };
};
Object.assign(module.exports, { state });
