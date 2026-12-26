// Checks that what Foundry has about a creature reaches the game and counts, as the Mörk Borg system's own
// Zombie has it: armor and attack are { name: ".." } there. Also older creatures, whose text stands alone.
//   node tools/check_creature_data.js
const fs = require("fs");
const path = require("path");
const { check } = require("./stand_in");
const read = (f) => JSON.parse(fs.readFileSync(path.join(__dirname, "../rules-bot/systems/morkborg/data", f + ".json"), "utf8"));

(async () => {
  globalThis.game = { i18n: { localize: (k) => k }, settings: { settings: new Map(), get: () => "" } };
  const rolled = [], said = [];
  globalThis.Roll = class { constructor(f) { this.formula = f; this.total = 1; this.dice = []; this.terms = []; rolled.push(f); this.terms = [{ results: [{ result: this.total }] }]; } async evaluate() { this.total = /d20/.test(this.formula) ? Roll.d20 : 1; this.terms[0].results[0].result = this.total; return this; } toJSON() { return {}; } };
  globalThis.ChatMessage = { getSpeaker: () => ({}), create: async (d) => said.push(d.content) };
  globalThis.foundry3dRolls = { say() {}, show() {}, note() {} };
  globalThis.foundry = { applications: { handlebars: { renderTemplate: async () => "" } } };
  CONFIG.statusEffects = [];
  CONFIG.sounds = {};
  const R = require("../rules-bot/systems/morkborg/rules.js")(Object.fromEntries(["rules", "ranges", "omens", "death", "hud", "effects"].map((f) => [f, read(f)])));
  const system = { hp: { value: 7, max: 7 }, armor: { name: "Leather scraps -d2" }, attack: { name: "Claw/bite d2 + special" }, morale: 12,
    special: "Anyone bitten tests Toughness DR8 or dies within two days before rising as a zombie.", abilities: { agility: { value: 0 }, strength: { value: 0 }, presence: { value: 0 } } };
  const one = (type, more) => ({ documentName: "Actor", name: "Zombie", type, statuses: new Set(), items: Object.assign([], { contents: [], get() {} }), getFlag() {}, getRollData() { return this.system; },
    system: { ...structuredClone(system), ...more }, async update(c) { for (const [k, v] of Object.entries(c)) { const p = k.split("."), l = p.pop(); p.reduce((o, n) => o[n], this)[l] = v; } } });
  for (const [what, zombie] of [["the system's own Zombie", one("creature")], ["an older one", one("creature", { armor: "Leather scraps -d2", attack: "Claw/bite d2 + special" })]]) {
    const lines = R.about({ actor: zombie }).join("\n");
    for (const w of ["Leather scraps -d2", "bite d2", "Morale: 12", "tests Toughness DR8"]) check(lines.includes(w), `${what}: Selection says "${w}"`);
    const list = R.abilities({ actor: zombie }).filter((a) => !a.alone);
    check(list.some((a) => /bite d2/i.test(a.name)) && list.some((a) => a.id === "use:special" && /DR8/.test(a.hint)), `${what}: buttons for the attack and the special (${list.map((a) => a.name).join(", ")})`);
    const fields = R.fields({ doc: zombie });
    const at = (label) => fields.find((f) => f.label === label)?.path.split(".").reduce((o, k) => o?.[k], zombie);
    check(at("Own armor") === "Leather scraps -d2" && /bite d2/.test(at("Own attack")), `${what}: Stats and items shows both`);
    // It bites somebody, and somebody hits it.
    const hero = one("character", { hp: { value: 9, max: 9 }, omens: { value: 0 } });
    const play = async (attacker, target) => {
      let state = R.attack({ attacker, target, itemId: "", sight: { dist: 0.8, los: true } }), out, choice = null;
      for (let i = 0; i < 12; i++) {
        out = await R.flow({ state, choice, attacker, target, names: { attacker: attacker.name, target: target.name } });
        state = out.state;
        if (!out.prompt) return out.result;
        choice = out.prompt.basic ?? out.prompt.choices[0].id;
      }
    };
    rolled.length = 0;
    Roll.d20 = 2;
    const bite = await play(zombie, hero);
    check(bite?.hit && bite.act === "bite" && rolled.includes("d2"), `${what}: it bites for a d2 (${rolled.join(", ")})`);
    rolled.length = 0;
    Roll.d20 = 19;
    const hit = await play(hero, zombie);
    check(hit?.hit && !hit.act && rolled.at(-1) === "d2", `${what}: its armor takes a d2 off (${rolled.join(", ")})`);
  }
  process.exit(require("./stand_in").problems() ? 1 : 0);
})();
