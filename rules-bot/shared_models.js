async function state({ list }) {
  if (list) {
    await game.user.setFlag("foundry3d", "sharedModels", JSON.stringify(list));
  }
  return JSON.parse(game.user.getFlag("foundry3d", "sharedModels") || "{}");
}

module.exports = (d) => {
  let models = {};

  async function load() {
    models = await d.foundry(state, {});
  }

  function tell(to) {
    const showAll = d.gms().includes(to);
    const list = Object.entries(models)
      .map(([id, model]) => ({
        id,
        name: model.name,
        whole: model.whole,
        hidden: model.hidden,
      }))
      .filter((model) => showAll || !model.hidden)
      .sort((a, b) => a.name.localeCompare(b.name));
    d.send({ to, type: "shared-models", list });
  }

  function tellAll() {
    const ids = new Set([...d.gms(), ...d.players()]);
    for (const id of ids) {
      tell(id);
    }
  }

  async function add(id, name, whole) {
    name = String(name || "").trim().slice(0, 80);
    let changed = false;

    if (!models[id]) {
      models[id] = {
        name: name || "Model " + id.slice(0, 6),
        whole: whole === true,
        hidden: false,
      };
      changed = true;
    } else if (name && models[id].name !== name) {
      models[id].name = name;
      changed = true;
    }

    if (changed) {
      await d.foundry(state, { list: models });
      tellAll();
    }
  }

  async function set(id, hidden) {
    if (!models[id]) {
      return;
    }
    hidden = hidden === true;
    if (models[id].hidden === hidden) {
      return;
    }
    models[id].hidden = hidden;
    await d.foundry(state, { list: models });
    tellAll();
  }

  return { load, add, set, tell };
};
