// Asks the GMs before something unusually big goes on.
// d = { send, gms() -> array of GM user ids }

module.exports = (d) => {
  const byId = new Map(); // id -> question record
  const byKey = new Map(); // key -> question record
  let nextId = -3000000000; // ids count down from -3e9

  const choices = [
    { id: "yes", label: "Allow" },
    { id: "no", label: "Don't allow" }
  ];

  // Ask a question for a key.
  // Returns a Promise of true/false.
  const need = (key, opts) => {
    // Already asked for this key: return the same promise.
    if (byKey.has(key)) return byKey.get(key).promise;

    // Only one open question of this kind at a time.
    if (opts && opts.one) {
      for (const rec of byKey.values()) {
        if (rec.open && rec.opts && rec.opts.one === opts.one) return null;
      }
    }

    // New question: id counts down from -3e9 (first -3000000001).
    const id = nextId - 1;
    nextId = id;

    let resolveQ;
    const promise = new Promise(res => { resolveQ = res; });
    const rec = {
      id: id,
      key: key,
      opts: opts,
      open: true,
      answer: undefined, // set when answered: true/false
      promise: promise,
      resolve: resolveQ
    };
    byKey.set(key, rec);
    byId.set(id, rec);

    // Without a GM the question stays open.
    const gms = d.gms() || [];
    if (gms.length > 0) {
      for (const gm of gms) {
        d.send({ to: gm, type: "prompt", id: id, step: 1,
          name: opts.name, title: opts.title, text: opts.text,
          hidden: false, choices: choices });
      }
    }
    return promise;
  };

  // True only after a yes was given.
  const allowed = (key) => {
    const rec = byKey.get(key);
    if (!rec || rec.answer === undefined) return false;
    return rec.answer;
  };

  // True only after a no was given.
  const refused = (key) => {
    const rec = byKey.get(key);
    if (!rec || rec.answer === undefined) return false;
    return rec.answer === false;
  };

  // Is the question with this id open?
  const has = (id) => {
    const rec = byId.get(id);
    if (!rec || !rec.open) return false;
    return true;
  };

  // Answer a question. Unknown id: do nothing.
  const answer = (id, choice) => {
    const rec = byId.get(id);
    if (!rec) return;
    // Close: tell every GM.
    const gms = d.gms() || [];
    for (const gm of gms) {
      d.send({ to: gm, type: "prompt-done", id: id, step: 1 });
    }
    // Keep the answer until the bot ends.
    rec.open = false;
    rec.answer = (choice === "yes");
    if (rec.resolve) rec.resolve(rec.answer);
  };

  // Send an open question to one GM.
  const here = (gm) => {
    for (const rec of byId.values()) {
      if (!rec.open) continue;
      d.send({ to: gm, type: "prompt", id: rec.id, step: 1,
        name: rec.opts.name, title: rec.opts.title, text: rec.opts.text,
        hidden: false, choices: choices });
    }
  };

  return { need: need, allowed: allowed, has: has, answer: answer, refused: refused, here: here };
};
