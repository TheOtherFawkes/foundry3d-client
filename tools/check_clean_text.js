// Checks f3dClean (cut out of ../rules-bot/journal.js) in real Chromium: nothing may execute
// (window.hit must stay 0) and ordinary content must survive unchanged.
// Run it with: node tools/check_clean_text.js
const { chromium } = require("../rules-bot/node_modules/playwright");
const fs = require("fs");
const path = require("path");

// Cut the f3dClean function out of journal.js: from "globalThis.f3dClean =" up to the first
// line that is exactly "  };".
const src = fs.readFileSync(path.join(__dirname, "../rules-bot/journal.js"), "utf8");
const start = src.indexOf("globalThis.f3dClean =");
const end = src.indexOf("\n  };", start);
const fn = src.slice(start, end + "\n  };".length);

// Each attack on its own line: one attack per line.
const bad = [
  `x<noscript><!--</noscript><img src=x onerror=hit()>--></noscript>`,
  `<!--><img src=x onerror=hit()>-->`,
  `<xmp><!--</xmp><img src=x onerror=hit()>--></xmp>`,
  `<img src=x onerror=hit()>`,
  `<svg onload=hit()>`,
  `<noscript><p title="</noscript><img src=x onerror=hit()>"></noscript>`,
  `<xmp><p title="</xmp><img src=x onerror=hit()>"></xmp>`,
  `<math><mtext><table><mglyph><style><!--</style><img title="--&gt;&lt;img src=x onerror=hit()&gt;">`,
  `<noembed><p title="</noembed><img src=x onerror=hit()>"></noembed>`,
  `<textarea><p title="</textarea><img src=x onerror=hit()>">`,
  `<template><img src=x onerror=hit()></template>`,
  `<a href="java&#10;script:hit()">x</a>`,
  `<svg><style><img src=x onerror=hit()></style></svg>`,
  `<IMG SRC=x OnErRoR=hit()>`,
  `<iframe srcdoc="<script>parent.hit()</script>"></iframe>`,
  `<video><source onerror=hit()></video>`,
  `<details open ontoggle=hit()>x</details>`
];

// Ordinary content must come back unchanged.
const good = `<h2>A</h2><p>b <strong>c</strong> <em>d</em></p><img src="worlds/x.png"><ul><li>e</li></ul><section class="secret" id="s1"><p>f</p></section><p>@UUID[Actor.abc]{Bo} [[/r 1d6]]</p><table><tbody><tr><td>g</td></tr></tbody></table>`;

(async () => {
  const br = await chromium.launch();
  const p = await br.newPage();
  await p.setContent("<p>x");
  const r = await p.evaluate(async ({ fn, bad, good }) => {
    eval(fn);
    const out = [];
    for (const h of bad) {
      let n = 0;
      window.hit = () => n++;
      const t = f3dClean(h);
      const d = document.createElement("div");
      d.innerHTML = t;
      document.body.append(d);
      d.querySelectorAll("a").forEach((x) => x.click());
      await new Promise((r) => setTimeout(r, 120));
      out.push((n ? "PROBLEM " : "ok ") + h.slice(0, 60) + " -> " + t.slice(0, 110));
      d.remove();
    }
    out.push((f3dClean(good) === good ? "ok " : "PROBLEM ") + "ordinary content unchanged");
    return out;
  }, { fn, bad, good });
  console.log(r.join("\n"));
  await br.close();
  const problems = r.filter((line) => line.startsWith("PROBLEM ")).length;
  if (problems) {
    console.log("CLEAN TEXT CHECK: " + problems + " problem(s)");
    process.exit(1);
  }
  console.log("CLEAN TEXT CHECK: all right");
})();
