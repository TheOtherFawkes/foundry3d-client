// Rolls in steps: an attack, a Broken roll and whatever else the game system's
// rules ask somebody for (systems/README.md, "Flows"). Nothing in this file knows
// a game system. The rules say what to ask whom; here the question goes to the
// right people, waits as long as it takes, and the answer goes back to the rules.
//
// - One question at a time per character. Others wait in the order they began.
// - A character's questions go to its player (whichever of their characters they are in)
//   and to whoever plays it (Play as); the first answer counts. A creature's go to whoever started it.
// - Everyone in the scene sees each roll ("rolls") and who is waited for ("waiting").
//
// - The GM can make somebody's rolls for them (push): every question whose answer is
//   the plain roll is answered at once, to the end; any other question goes to that GM too.
//
// refs: { attacker, target, targets: [] }, each { key, userId, actorId, sceneId, tokenId, enemy, name }.
// A target can also be several players at once: { key, name, group: () => user ids }; the first answer counts.

module.exports = ({ step, send, sessions, possessed, dms, playersOf, onStep, onEnd }) => {
  const flows = new Map(); // id -> flow
  const asking = new Map(); // character key -> id of the flow that is asking it
  let nextId = 1;
  const waitingSent = new Map(); // scene -> what it was last told

  // Whom a question for this character goes to.
  function recipients(flow, ref) {
    const out = new Set();
    if (flow.push) out.add(flow.push);
    if (ref.userId || ref.group) {
      for (const userId of ref.group ? ref.group() : [ref.userId]) {
        for (const u of playersOf(userId)) out.add(u); // also while they are in another of their characters
        for (const [gm, p] of possessed) if (p.ownerId === userId) out.add(gm);
      }
      if (ref === flow.refs.attacker && dms.has(flow.by)) out.add(flow.by); // the GM does this with their character
    } else {
      if (flow.by && (dms.has(flow.by) || sessions.has(flow.by))) out.add(flow.by);
      else for (const gm of dms.keys()) out.add(gm);
    }
    return out;
  }

  const promptMessage = (flow, to) => ({
    to, type: "prompt", id: flow.id, step: flow.step, scene: flow.scene,
    name: flow.refs[flow.prompt.who].name, title: flow.prompt.title, text: flow.prompt.text || "",
    note: flow.prompt.note || "", choices: flow.prompt.choices,
  });

  function unsend(flow, to) {
    flow.sentTo.delete(to);
    send({ to, type: "prompt-done", id: flow.id, step: flow.step });
  }

  function waitingList(scene) {
    const list = [];
    for (const f of flows.values()) {
      if (f.scene !== scene || !f.prompt) continue;
      const ref = f.refs[f.prompt.who];
      list.push({ id: f.id, name: ref.name, title: f.prompt.title, away: recipients(f, ref).size === 0, ...(f.keep ? { keep: true } : {}) });
    }
    return list;
  }

  // Brings what everyone sees in line: after a question, an answer, somebody
  // leaving or coming back, and a GM taking a character over or letting go.
  function refresh() {
    for (const [key, id] of [...asking]) {
      const f = flows.get(id);
      if (!f || !(f.busy || (f.prompt && f.refs[f.prompt.who].key === key))) asking.delete(key);
    }
    for (const f of [...flows.values()].sort((a, b) => a.order - b.order)) {
      if (!f.prompt) continue;
      const ref = f.refs[f.prompt.who];
      if (!asking.has(ref.key)) asking.set(ref.key, f.id);
      const to = asking.get(ref.key) === f.id ? recipients(f, ref) : new Set();
      for (const u of [...f.sentTo]) if (!to.has(u)) unsend(f, u);
      for (const u of to) {
        if (f.sentTo.has(u)) continue;
        f.sentTo.add(u);
        send(promptMessage(f, u));
      }
    }
    for (const scene of new Set([...waitingSent.keys(), ...[...flows.values()].map((f) => f.scene)])) {
      const list = waitingList(scene);
      const text = JSON.stringify(list);
      if ((waitingSent.get(scene) || "[]") === text) continue;
      if (list.length) waitingSent.set(scene, text);
      else waitingSent.delete(scene);
      send({ to: "all", type: "waiting", scene, list });
    }
  }

  // The answer that is the plain roll, or none ("") for a question somebody has to think about.
  const basic = (prompt) => prompt.basic ?? prompt.choices[0]?.id ?? "";

  // Runs the rules until their next question. Throws what the rules throw. from: who answered.
  async function run(flow, choice, from = "") {
    flow.busy = true;
    const asked = flow.prompt;
    flow.prompt = null;
    for (const u of [...flow.sentTo]) unsend(flow, u);
    let r;
    try {
      r = await (flow.own || step)({ from, kind: flow.kind, args: flow.args, state: flow.state, choice, light: flow.light, face: flow.face,
        attacker: flow.refs.attacker || null, target: flow.refs.target || null, targets: flow.refs.targets || [] });
    } catch (e) {
      flow.busy = false;
      flow.push = "";
      if (flow.state) flow.prompt = asked; // the question stands: the answer couldn't be carried out
      else flows.delete(flow.id);
      flow.step++;
      refresh();
      throw e;
    }
    flow.busy = false;
    flow.state = r.state;
    if (r.shows.length) flow.rolled = true;
    tell(flow, r.shows);
    if (flow.cancelled && !r.result && !r.changes?.length) return void cancel(flow.id); // cancelled during the step
    flow.step++;
    flow.prompt = r.prompt;
    await onStep(flow, r);
    if (r.prompt && r.next?.length) flow.later = (flow.later || []).concat(r.next); // what follows waits for the end
    if (!r.prompt) {
      r.next = (flow.later || []).concat(r.next || []);
      flows.delete(flow.id);
      onEnd(flow, r);
      follow(flow, r.next);
      return;
    }
    if (flow.push && basic(r.prompt)) return run(flow, basic(r.prompt), flow.push);
    refresh();
  }

  // What comes after a flow, such as a Broken roll: [{ state, target }], target = which of its targets (-1: whoever acted).
  function follow(flow, list) {
    if (!list?.length) return refresh();
    for (const n of list) {
      const target = n.target === undefined ? flow.refs.target : n.target < 0 ? flow.refs.attacker : flow.refs.targets[n.target];
      begin({ kind: n.state.kind, state: n.state, refs: { target }, scene: flow.scene, by: flow.by, push: flow.push, order: flow.order, after: flow.id })
        .catch((e) => console.error("Could not go on after a roll: " + e.message));
    }
  }

  function tell(flow, shows) {
    if (!shows.length) return;
    send({ to: "all", type: "rolls", scene: flow.scene, list: shows.map((s) => {
      const ref = flow.refs[s.who] || flow.refs.target;
      return { userId: ref.userId || "", id: ref.enemy ? ref.tokenId : "", text: s.text, good: !!s.good };
    }) });
  }

  // Starts a flow. The promise is done at its first question (or its end), not when it is answered.
  // own: runs its steps instead of the rules. keep: it can't be called off by itself.
  function begin({ kind, args, state = null, refs, scene, by = "", light = null, face = [], order, after = 0, extra = {}, push = "", own = null, keep = false }) {
    const id = nextId++;
    const flow = { id, kind, args, state, refs, scene, by, light, face, order: order || id, after, extra, push, own, keep,
      step: 1, prompt: null, sentTo: new Set(), busy: false, rolled: false };
    flows.set(id, flow);
    return run(flow, null).then(() => flow);
  }

  async function answer(from, id, stepNo, choice) {
    const flow = flows.get(id);
    if (!flow || !flow.prompt || flow.step !== stepNo || !flow.sentTo.has(from)) return; // answered or cancelled a moment ago
    if (!flow.prompt.choices.some((c) => c.id === choice)) throw new Error("That isn't one of the choices.");
    await run(flow, choice, from);
  }

  // This GM makes the rolls of a flow, whoever they are for.
  async function push(id, gm) {
    const flow = flows.get(id);
    if (!flow) return;
    flow.push = gm;
    if (flow.busy) return; // run() goes on by itself
    if (flow.prompt && basic(flow.prompt)) await run(flow, basic(flow.prompt), gm);
    else refresh();
  }

  // Ends a flow without a result. Returns it, or null if there is no such flow.
  function cancel(id) {
    const flow = flows.get(id);
    if (!flow) return null;
    if (flow.busy) {
      flow.cancelled = true; // run() ends it, unless this very step decides it
      return flow;
    }
    flows.delete(id);
    flow.prompt = null;
    for (const u of [...flow.sentTo]) unsend(flow, u);
    onEnd(flow, null);
    follow(flow, flow.later);
    return flow;
  }

  return {
    begin, answer, push, cancel, refresh, tell,
    list: () => [...flows.values()],
    // This user's client starts from nothing (joined again) or is gone: forget what it was sent.
    forget(userId) {
      for (const f of flows.values()) f.sentTo.delete(userId);
    },
    waitingMessage: (to, scene) => ({ to, type: "waiting", scene, list: waitingList(scene) }),
  };
};
