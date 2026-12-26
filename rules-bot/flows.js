// Rolls in steps: an attack, a Broken roll and whatever else the game system's
// rules ask somebody for (systems/README.md, "Flows"). Nothing in this file knows
// a game system. The rules say what to ask whom; here the question goes to the
// right people, waits as long as it takes, and the answer goes back to the rules.
//
// - One question at a time per character. Others wait in the order they began.
// - A character's questions go to its player (whichever of their characters they are in)
//   and to whoever plays it (Play as); the first answer counts. A creature's go to whoever started it.
// - Everyone in the scene sees who is waited for and for what ("waiting"); the rolls
//   themselves come from Foundry's chat (the dice log in bot.js).
// - A hidden flow (hide): its rolls, and what is asked, are only for the GMs.
//
// - The GM can make somebody's rolls for them (push): every question whose answer is
//   the plain roll is answered at once, to the end; any other question goes to that GM too.
//
// refs: { attacker, target, targets: [] }, each { key, userId, actorId, sceneId, tokenId, enemy, name }.
// A target can also be several players at once: { key, name, group: () => user ids }; the first answer counts.

module.exports = ({ step, send, sessions, possessed, dms, playersOf, onStep, onEnd, onShow, hiddenNow, onChange = () => {} }) => {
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
    note: flow.prompt.note || "", choices: flow.prompt.choices, hidden: isHidden(flow),
  });

  // Hidden or public: what the GM said for this one, else what they said for all.
  const isHidden = (flow) => flow.hidden ?? hiddenNow();

  function unsend(flow, to) {
    flow.sentTo.delete(to);
    send({ to, type: "prompt-done", id: flow.id, step: flow.step });
  }

  function waitingList(scene) {
    const list = [];
    for (const f of flows.values()) {
      if (f.scene !== scene || !f.prompt) continue;
      const ref = f.refs[f.prompt.who];
      list.push({ id: f.id, name: ref.name, title: f.prompt.title, text: f.prompt.text || "", hidden: isHidden(f), away: recipients(f, ref).size === 0, ...(f.keep ? { keep: true } : {}) });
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
      sendWaiting("all", scene, list);
    }
    onChange();
  }

  // What a hidden roll is about is only for the GMs, who get the whole list after the others.
  function sendWaiting(to, scene, list) {
    const message = (whom, l) => send({ to: whom, type: "waiting", scene, list: l });
    if (dms.has(to)) return message(to, list);
    message(to, list.map((w) => (w.hidden ? { ...w, title: "", text: "" } : w)));
    if (to === "all" && list.some((w) => w.hidden)) for (const gm of dms.keys()) message(gm, list);
  }

  // The GM hides what is still to be rolled in a flow, or lets everyone see it.
  function hide(id, on) {
    const flow = flows.get(id);
    if (!flow) return;
    flow.hidden = on;
    hiddenChanged();
  }
  // Those who are asked are told as well.
  function hiddenChanged() {
    for (const f of flows.values()) f.sentTo.clear();
    refresh();
  }

  // The answer that is the plain roll, or none ("") for a question somebody has to think about.
  const basic = (prompt) => prompt.basic ?? prompt.choices[0]?.id ?? "";

  // Runs the rules until their next question. Throws what the rules throw. from: who answered.
  async function run(flow, choice, from = "") {
    flow.busy = true;
    const asked = flow.prompt;
    flow.prompt = null;
    onChange();
    for (const u of [...flow.sentTo]) unsend(flow, u);
    let r;
    try {
      r = await (flow.own || step)({ hidden: isHidden(flow), name: (flow.refs[asked?.who] || flow.refs.attacker || flow.refs.target)?.name || "", from, of: { scene: flow.scene, turnId: flow.extra.turnId }, kind: flow.kind, args: flow.args, state: flow.state, choice, light: flow.light, areaLights: flow.areaLights, face: flow.face,
        attacker: flow.refs.attacker || null, target: flow.refs.target || null, targets: flow.refs.targets || [] });
    } catch (e) {
      flow.busy = false;
      flow.push = "";
      if (flow.state && asked) flow.prompt = asked; // the question stands: the answer couldn't be carried out
      else flows.delete(flow.id);
      flow.step++;
      refresh();
      throw e;
    }
    flow.busy = false;
    flow.state = r.state;
    if (r.shows.some((s) => !s.start)) flow.rolled = true;
    flow.begun?.();
    flow.begun = null;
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
      Promise.all(follow(flow, r.next)).then(() => flow.finish(true)); // (what comes after it is part of it)
      return;
    }
    if (flow.push && basic(r.prompt)) return run(flow, basic(r.prompt), flow.push);
    refresh();
  }

  // What comes after a flow, such as a Broken roll: [{ state, target, attacker }], target = which of its targets (-1: whoever
  // acted), attacker = whoever acted is the attacker in it (an area: one attack for each in it).
  // Returns a promise for each of them, done when it is over. Those of whoever acted are kept in flow.strikes.
  function follow(flow, list) {
    const all = [];
    if (!list?.length) refresh();
    for (const n of list || []) {
      if (n.target >= 0 && flow.refs.targets[n.target]?.gone) continue; // left the scene meanwhile
      const target = n.target === undefined ? flow.refs.target : n.target < 0 ? flow.refs.attacker : flow.refs.targets[n.target];
      all.push(begin({ kind: n.state.kind, state: n.state, refs: n.attacker ? { attacker: flow.refs.attacker, target } : { target }, scene: flow.scene, extra: { turnId: flow.extra.turnId }, by: flow.by, push: flow.push, hidden: flow.hidden, order: flow.order, after: flow.id })
        .then((f) => { if (n.attacker) flow.strikes.push(f); return f.done; })
        .catch((e) => console.error("Could not go on after a roll: " + e.message)));
    }
    return all;
  }

  // Lines for the log that the rules didn't put there themselves.
  function tell(flow, shows) {
    for (const s of shows) if (!s.logged) onShow(s, isHidden(flow));
  }

  // Starts a flow. The promise is done at its first question (or its end), not when it is answered.
  // begun: called once the rules have let it start. areaLights: the light for each target, for an area.
  // own: runs its steps instead of the rules. keep: it can't be called off by itself.
  function begin({ kind, args, state = null, refs, scene, by = "", light = null, face = [], order, after = 0, extra = {}, push = "", own = null, keep = false, hidden, areaLights = null, begun = null }) {
    const id = nextId++;
    const flow = { id, kind, args, state, refs, scene, by, light, face, order: order || id, after, extra, push, own, keep, hidden, areaLights, begun,
      step: 1, prompt: null, sentTo: new Set(), busy: false, rolled: false, strikes: [] };
    flow.done = new Promise((r) => { flow.finish = r; }); // true once it and what follows it are over, false when it was called off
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
    flow.finish(false);
    follow(flow, flow.later);
    return flow;
  }

  // The open questions in these scenes, to go on with after the rules bot was started anew. Not those that are
  // being carried out this moment, nor initiative, which the fight asks for again.
  const KEPT = ["id", "kind", "args", "state", "refs", "scene", "by", "light", "face", "order", "after", "hidden", "areaLights", "step", "prompt", "rolled", "later", "hit", "worked", "damage", "fall"];
  const save = (scenes) => [...flows.values()].filter((f) => f.prompt && !f.busy && !f.own && scenes.includes(f.scene))
    .map((f) => ({ ...Object.fromEntries(KEPT.map((k) => [k, f[k]])), extra: { turnId: f.extra.turnId || null, gift: f.extra.gift || null } }));
  function restore(list) {
    for (const f of list) {
      const flow = { ...f, push: "", own: null, keep: false, begun: null, sentTo: new Set(), busy: false, strikes: [] };
      flow.done = new Promise((r) => { flow.finish = r; });
      flows.set(flow.id, flow);
      nextId = Math.max(nextId, flow.id + 1);
    }
  }

  return {
    save, restore,
    begin, answer, push, cancel, refresh, tell, hide, hiddenChanged, isHidden,
    list: () => [...flows.values()],
    // This user's client starts from nothing (joined again) or is gone: forget what it was sent.
    forget(userId) {
      for (const f of flows.values()) f.sentTo.delete(userId);
    },
    // A scene has another name now (its flows know already).
    renamed(was, to) {
      if (waitingSent.has(was)) waitingSent.set(to, waitingSent.get(was));
      waitingSent.delete(was);
    },
    sendWaiting: (to, scene) => sendWaiting(to, scene, waitingList(scene)),
  };
};
