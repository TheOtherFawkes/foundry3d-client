// A saved scene gets another name. Its name is its file's and what everything that belongs to it goes by, so all of
// that changes with it: here what Foundry keeps, in bot.js (renameScene) what is going on right now.
// These run in Foundry's page.

// Whether Foundry's data folder has a file of exactly this name. (On Windows "Hall" and "hall" are the same file.)
async function hasFile({ name }) {
  const FP = foundry.applications?.apps?.FilePicker?.implementation ?? globalThis.FilePicker;
  const r = await FP.browse("data", `worlds/${game.world.id}/foundry3d-scenes`);
  return (r?.files || []).some((f) => decodeURIComponent(String(f).split("/").pop()) === name + ".json");
}

// Triggers, laid items and what an import placed go to the new name. The file of the old name can't be deleted
// (foundry.js deleteScene), so an entry marked as deleted stays for it. back: takes that back, as far as it got.
async function entry({ was, to, back = false }) {
  const of = (name) => game.journal.find((j) => j.getFlag("foundry3d", "logicFor") === name);
  const gone = (j) => !j || !!j.getFlag("foundry3d", "deleted");
  const own = of(was), old = of(to);
  if (back && (gone(own) || !gone(old))) return;
  if (own) await own.update({ name: "3D triggers: " + to, "flags.foundry3d.logicFor": to, "flags.foundry3d.deleted": false });
  const empty = { logicFor: was, deleted: true, imported: "[]", loot: "[]", logic: JSON.stringify({ triggers: [], checkpoints: [] }) };
  if (!old) await JournalEntry.create({ name: "3D triggers: " + was, ownership: { default: 0 }, flags: { foundry3d: empty } });
  else await old.update({ name: "3D triggers: " + was, ...Object.fromEntries(Object.entries(empty).map(([k, v]) => ["flags.foundry3d." + k, v])) });
}

// Everything else in Foundry that names the scene: creatures and bodies, where characters stood and which checkpoint
// they reached, and scenes it was laid into (joins.js). Can be done again at any time.
async function tags({ sceneId, was, to }) {
  const scene = game.scenes.get(sceneId);
  const change = [];
  for (const t of scene?.tokens || []) {
    const f = t.flags?.foundry3d, u = {};
    if (f?.scene === was) u["flags.foundry3d.scene"] = to;
    if (f?.spot?.scene === was) u["flags.foundry3d.spot"] = { ...f.spot, scene: to };
    if (Object.keys(u).length) change.push({ _id: t.id, ...u });
  }
  if (change.length) await scene.updateEmbeddedDocuments("Token", change, { animate: false });
  for (const a of game.actors) {
    const c = a.flags?.foundry3d?.checkpoint;
    if (c?.scene === was) await a.update({ "flags.foundry3d.checkpoint": { ...c, scene: to } });
  }
  for (const j of game.journal) {
    const text = j.flags?.foundry3d?.logic;
    if (typeof text !== "string" || !text.includes('"joins"')) continue;
    let logic = null;
    try { logic = JSON.parse(text); } catch { continue; }
    if (!Array.isArray(logic?.joins) || !logic.joins.some((o) => o.from === was)) continue;
    for (const o of logic.joins) if (o.from === was) o.from = to;
    await j.update({ "flags.foundry3d.logic": JSON.stringify(logic) });
  }
}

module.exports = { hasFile, entry, tags };
