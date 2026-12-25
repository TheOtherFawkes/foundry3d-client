// A small rules module for tools/check_turns.js only, to prove what a module can do with turns: three actions, Dash
// as a button of the sheet without an item, two ways to move, and distances counted along the longer side as on a
// grid. Laid over the Mörk Borg rules. No real game system: never shipped.
module.exports = (base) => ({
  ...base,
  buttons: () => true, // cost is asked about buttons too
  turn({ used }) {
    return {
      speeds: [{ id: "walk", name: "Walk", move: 9 }, { id: "fly", name: "Fly", move: 18 }],
      counts: [{ id: "attacks", name: "Attacks", n: 1 }, { id: "actions", name: "Actions", n: 3 }],
      changes: used.filter((u) => u.action?.id === "dash" || u.cost?.dash).map(() => ({ move: "+9" })), // each Dash of this turn
    };
  },
  cost({ actor, what, itemId, action }) {
    if (what === "use" && actor?.items.get(itemId)?.name === "Dash boots") return { actions: 1, dash: 1 }; // the same as an item
    if (what === "button") return action.id === "dash" ? { actions: 1 } : {};
    return what === "attack" ? { attacks: 1, actions: 1 } : { actions: 1 };
  },
  async act(on) {
    if (on.action.kind !== "basic") return base.act?.(on);
    await on.say(`${on.actor.name} dashes.`);
    return { text: "Dash: 9 m more this turn." };
  },
  abilities: ({ actor }) => [...(base.abilities?.({ actor }) || []), { id: "basic:dash", name: "Dash", group: "Moves", alone: true }],
  distance: ({ points }) => points.reduce((n, p, i) => (i ? n + Math.max(Math.abs(p[0] - points[i - 1][0]), Math.abs(p[1] - points[i - 1][1])) : 0), 0),
});
