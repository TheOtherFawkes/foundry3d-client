// Character sheet import from a PDF or a JSON file (roadmap step 11).
//
// A player picks a file in the client; it arrives here in pieces over the
// Foundry socket. This reads the form fields and the text of a PDF (PDF.js), or the JSON. What they mean is
// the rules module's business (systems/<id>/import.js, systems/README.md "Importing sheets"): fields
// are matched by meaning, and what is only guessed from the text is marked.
// The result goes back to the player's review screen; nothing changes in
// Foundry until they press Apply (and Undo puts the character back).

const path = require("path");

const MAX_PDF_BYTES = 4 * 1024 * 1024; // sent in 40 KB pieces, which every client sees
const MAX_JSON_BYTES = 2 * 1024 * 1024;

let pdfjs = null;
async function lib() {
  if (!pdfjs) pdfjs = await import("pdfjs-dist/legacy/build/pdf.mjs");
  return pdfjs;
}

// Reads every form field and the text of each page.
async function extract(buffer) {
  if (!buffer || buffer.length < 8 || buffer.subarray(0, 5).toString("latin1") !== "%PDF-") {
    throw new Error("That file isn't a PDF.");
  }
  if (buffer.length > MAX_PDF_BYTES) throw new Error("That PDF is too big (4 MB at most).");
  const pdf = await lib();
  let fontDir;
  try {
    fontDir = path.join(path.dirname(require.resolve("pdfjs-dist/package.json")), "standard_fonts") + path.sep;
  } catch {
    fontDir = undefined;
  }
  const task = pdf.getDocument({
    data: new Uint8Array(buffer),
    isEvalSupported: false,
    disableFontFace: true,
    standardFontDataUrl: fontDir,
    verbosity: 0,
  });
  const doc = await task.promise;
  const fields = {};
  const lines = [];
  const columns = [];
  try {
    for (let i = 1; i <= Math.min(doc.numPages, 10); i++) {
      const page = await doc.getPage(i);
      for (const a of await page.getAnnotations()) {
        if (a.subtype !== "Widget" || !a.fieldName) continue;
        let v;
        if (a.checkBox || a.radioButton) {
          v = a.fieldValue && a.fieldValue !== "Off" && (!a.exportValue || a.fieldValue === a.exportValue);
          if (a.radioButton && fields[a.fieldName]) continue; // keep the chosen one
        } else if (Array.isArray(a.fieldValue)) v = a.fieldValue.join(", ");
        else v = a.fieldValue == null ? "" : String(a.fieldValue);
        if (fields[a.fieldName] === undefined || (v && !fields[a.fieldName])) fields[a.fieldName] = v;
      }
      // Page text, grouped into rows by height. A wide gap splits a row into
      // cells, and cells are also sorted into the page's left and right column,
      // so two-column sheets read in order.
      const width = page.getViewport({ scale: 1 }).width || 600;
      const tc = await page.getTextContent();
      const rows = new Map();
      for (const it of tc.items) {
        if (!it.str || !it.str.trim()) continue;
        const y = Math.round(it.transform[5] / 3);
        if (!rows.has(y)) rows.set(y, []);
        rows.get(y).push({ x: it.transform[4], w: it.width || 0, s: it.str });
      }
      const left = [];
      const right = [];
      for (const y of [...rows.keys()].sort((a, b) => b - a)) {
        const items = rows.get(y).sort((a, b) => a.x - b.x);
        const cells = [];
        let cur = null;
        for (const it of items) {
          const gap = cur ? it.x - cur.end : 0;
          if (!cur || gap > 18) {
            cur = { x: it.x, end: it.x + it.w, s: it.s };
            cells.push(cur);
          } else {
            // Pieces of one word sit right against each other; words have a gap.
            cur.s += (gap > 1.2 && !/\s$/.test(cur.s) && !/^\s/.test(it.s) ? " " : "") + it.s;
            cur.end = it.x + it.w;
          }
        }
        const clean = (t) => t.replace(/\s+/g, " ").trim();
        lines.push(clean(cells.map((c) => c.s).join("  ")));
        const l = cells.filter((c) => c.x < width * 0.45).map((c) => c.s);
        const r = cells.filter((c) => c.x >= width * 0.45).map((c) => c.s);
        if (l.length) left.push(clean(l.join("  ")));
        if (r.length) right.push(clean(r.join("  ")));
      }
      columns.push(...left, "", ...right, "");
    }
  } finally {
    await task.destroy();
  }
  return { fields, lines: lines.slice(0, 2000), columns: columns.slice(0, 2000) };
}

// The same, in a worker thread with a time limit, so a slow or hostile PDF
// can't stall the bot for everyone.
function extractSafely(buffer, ms = 15000) {
  const { Worker } = require("worker_threads");
  return new Promise((resolve, reject) => {
    const code = `const { parentPort, workerData } = require("worker_threads");
require(${JSON.stringify(__filename)}).extract(Buffer.from(workerData))
  .then((r) => parentPort.postMessage({ r }), (e) => parentPort.postMessage({ e: String(e && e.message || e) }));`;
    const w = new Worker(code, { eval: true, workerData: buffer, resourceLimits: { maxOldGenerationSizeMb: 256 } });
    const timer = setTimeout(() => { w.terminate(); reject(new Error("Reading that PDF took too long.")); }, ms);
    w.once("message", (m) => { clearTimeout(timer); w.terminate(); m.e ? reject(new Error(m.e)) : resolve(m.r); });
    w.once("error", (e) => { clearTimeout(timer); reject(new Error("Could not read that PDF: " + e.message)); });
    w.once("exit", (c) => { clearTimeout(timer); if (c !== 0) reject(new Error("Could not read that PDF.")); });
  });
}

const norm = (s) => String(s || "").toLowerCase().replace(/[^a-z0-9]/g, "");
const toInt = (v) => {
  const m = /[+-]?\d+/.exec(String(v ?? "").replace(/[–−]/g, "-"));
  return m ? parseInt(m[0], 10) : null;
};

const num = (v) => (Number.isFinite(Number(v)) && v !== null && v !== "" ? Math.round(Number(v)) : null);
const plain = (html) => String(html || "")
  .replace(/<\/(p|li|h\d|div)>|<br\s*\/?>/gi, "\n").replace(/<[^>]*>/g, "")
  .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&rsquo;|&lsquo;/g, "'").replace(/&quot;/g, '"')
  .replace(/[ \t]+/g, " ").replace(/\n\s*\n+/g, "\n\n").trim();
const DIE = /^\s*(\d{0,2})d(2|3|4|6|8|10|12|20)\s*$/i;
const die = (d) => { const m = DIE.exec(String(d || "")); return m ? `${m[1] || "1"}d${m[2]}` : ""; };
const clampNum = (v, lo, hi, dflt) => { const x = Number(v); return Number.isFinite(x) ? Math.max(lo, Math.min(hi, Math.round(x * 100) / 100)) : dflt; };


// A character file as an object.
function readJson(buffer) {
  if (!buffer || buffer.length > MAX_JSON_BYTES) throw new Error("That file is too big (2 MB at most).");
  let d;
  try {
    d = JSON.parse(buffer.toString("utf8").replace(/^\uFEFF/, ""));
  } catch {
    throw new Error("That file isn't readable JSON.");
  }
  if (!d || typeof d !== "object") throw new Error("That file holds no character.");
  return d;
}

// What a rules module's import.js gets besides its data.
const tools = { norm, toInt, num, plain, die, clampNum };

module.exports = { extract, extractSafely, readJson, tools, MAX_PDF_BYTES, MAX_JSON_BYTES };
