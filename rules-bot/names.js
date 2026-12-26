// What each client may know of creatures: their names only once the GM has shown them, their hit
// points never (both only for the GM, and for whoever plays or owns the creature).
//
// Foundry's own "Display Name" of the token is the state (foundry.js getPositions `ns`): for
// everyone = shown, anything else = hidden. Until a name is shown, players read
// "Unknown creature 2"; the number stays with the creature (token flag foundry3d.unknown).
// Everything the bot sends goes through view() (bot.js send), so texts of the rules modules
// need nothing for it. Nothing in this file knows a game system.

// Messages that can hold creatures or texts about them.
const TYPES = new Set(["positions", "bodies", "turn-state", "attack-result", "hp-changed", "trigger-hp", "waiting", "prompt",
  "roll-log", "body", "body-closed", "trade", "trade-asked", "trade-closed", "shop", "shop-closed", "cargo", "cargo-closed", "away-notice", "char-result", "error", "roll", "graves", "ping"]);
// Texts in them in which a creature's name can stand.
const TEXTS = new Set(["name", "names", "title", "text", "note", "notes", "message", "what", "vs", "result", "label", "how"]);
const HP = ["hp", "maxHp", "hpBefore"];
const UNKNOWN = "Unknown creature";

// folk: () => the names of the players' characters, which are never hidden.
module.exports = (folk = () => []) => {
  const known = new Map(); // token id -> { name, base, scene, n, shown, body, gone, old: Set of earlier names }

  const alias = (k) => (k?.n ? `${UNKNOWN} ${k.n}` : UNKNOWN);

  // Brings a scene's creatures up to date (getPositions). True if players have to be told anew.
  function learn(list, scene) {
    let changed = false;
    const here = new Set();
    for (const e of list) {
      here.add(e.id);
      const k = known.get(e.id);
      const now = { name: e.name, base: e.bn || "", scene, n: e.nn || 0, shown: !!e.ns, body: !!e.body, gone: false, old: k?.old || new Set() };
      if (k && !k.gone && (k.shown !== now.shown || k.name !== now.name)) changed = true;
      if (k && k.name !== now.name) now.old.add(k.name);
      known.set(e.id, now);
    }
    for (const [id, k] of known) if (k.scene === scene && !here.has(id)) k.gone = true;
    return changed;
  }

  // Creatures that a line of the dice log is about: [[id, name, base, n, shown]]. They may be gone.
  function remember(list) {
    for (const [id, name, base, n, shown] of list || []) {
      if (!known.has(id)) known.set(id, { name, base, scene: null, n, shown: !!shown, body: false, gone: true, old: new Set() });
    }
  }

  const hidden = (id, own) => {
    const k = known.get(id);
    return !!k && !k.body && !k.shown && !own.has(id);
  };

  // What to write for each name in a text: a creature that has it now counts more than one that
  // had it or is gone, and its own name more than that of its kind.
  function dictionary(own) {
    const people = new Set(folk());
    const names = new Map(); // name -> { rank, ids }
    const add = (name, rank, id) => {
      if (!name || people.has(name)) return;
      const have = names.get(name);
      if (!have || have.rank < rank) names.set(name, { rank, ids: [id] });
      else if (have.rank === rank) have.ids.push(id);
    };
    for (const [id, k] of known) {
      if (k.body) continue;
      add(k.name, k.gone ? 1 : 3, id);
      for (const o of k.old) add(o, 1, id);
      add(k.base, k.gone ? 0 : 2, id);
    }
    const out = new Map();
    for (const [name, { ids }] of names) {
      // (shown ones stand for themselves, or "Goblin" would be found in "Goblin 2")
      const one = known.get(ids[0]);
      out.set(name, !ids.some((id) => hidden(id, own)) ? name : ids.length === 1 && one.name === name ? alias(one) : UNKNOWN);
    }
    return out;
  }

  const pattern = (names) => new RegExp("(?<![\\p{L}\\p{N}])(" + [...names].sort((a, b) => b.length - a.length)
    .map((n) => n.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|") + ")(?![\\p{L}\\p{N}])", "gu");

  // A message as somebody gets it. own: ids of the creatures they play or own; null = the GM, who
  // gets everything.
  function view(data, own) {
    if (!own || !TYPES.has(data.type) || !known.size) return data;
    let words = null, find = null;
    const text = (t) => {
      if (!words) {
        words = dictionary(own);
        find = words.size ? pattern(words.keys()) : null;
      }
      return find ? t.replace(find, (n) => words.get(n)) : t;
    };
    const walk = (v) => {
      if (Array.isArray(v)) return v.map(walk);
      if (!v || typeof v !== "object") return v;
      const id = typeof v.id === "string" && known.has(v.id) ? v.id : typeof v.who?.id === "string" ? v.who.id : "";
      const out = {};
      for (const [key, x] of Object.entries(v)) {
        if (key === "nn" || key === "ns" || key === "bn" || key === "dp") continue;
        if (v.chat && key !== "name") { out[key] = x; continue; } // what people write is theirs
        if (id && known.has(id) && !own.has(id) && HP.includes(key)) continue;
        if (key === "name" && id && known.has(id)) {
          out.name = hidden(id, own) ? alias(known.get(id)) : x;
          if (hidden(id, own)) out.u = 1; // not to be shown above it
        } else if (key === "name" && v.userId) out.name = x; // a player's character
        else if (!TEXTS.has(key)) out[key] = walk(x);
        else if (typeof x === "string") out[key] = text(x);
        else out[key] = Array.isArray(x) ? x.map((t) => (typeof t === "string" ? text(t) : walk(t))) : walk(x);
      }
      return out;
    };
    const out = walk(data);
    const target = data.type === "attack-result" ? data.target?.id : "";
    if (target && !own.has(target)) for (const k of HP) delete out[k];
    // A gravestone names whoever struck the last blow, also long after they are gone.
    if (data.type === "graves") {
      out.list.forEach((g, i) => {
        const by = data.list[i].by;
        delete g.by;
        if (by) g.how = own.has(by) || known.get(by)?.shown ? data.list[i].how : "an unknown creature";
      });
    }
    return out;
  }

  const mentions = (o) => {
    const names = [...known.values()].filter((k) => !k.body).flatMap((k) => [k.name, k.base, ...k.old]).filter(Boolean);
    return names.length > 0 && pattern(new Set(names)).test(JSON.stringify(o));
  };

  // The scene has another name now.
  const renamed = (was, to) => { for (const k of known.values()) if (k.scene === was) k.scene = to; };

  return { renamed, learn, remember, view, mentions, handles: (type) => TYPES.has(type), get: (id) => known.get(id) };
};
