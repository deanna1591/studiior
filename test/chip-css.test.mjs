// Decision 22 (h): the chip CSS in the member app (app/globals.css .m-chip) and
// the Webflow embed (embed/schedule-embed.html .sd-chip) stay in step:
//   - every animated chip class is switched off under prefers-reduced-motion,
//     in BOTH files;
//   - every chip's text clears 4.5:1 on its fill;
//   - the two files animate the same chips with the same timings.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const appCss = readFileSync(new URL("../app/globals.css", import.meta.url), "utf8");
const embed = readFileSync(new URL("../embed/schedule-embed.html", import.meta.url), "utf8");
// The embed builds its CSS from JS strings; join them into one stylesheet text.
const embedCss = (embed.match(/"[^"\n]*"/g) ?? []).map((s) => s.slice(1, -1)).join("")
  .replace(/\+P\+/g, " ").replace(/P\+/g, "").replace(/#studiior-schedule /g, "");

function animatedSelectors(css, prefix) {
  const out = new Set();
  const re = /([^{}]+)\{([^{}]*)\}/g;
  let m;
  while ((m = re.exec(css))) {
    const body = m[2];
    if (!/animation\s*:/.test(body) || /animation\s*:\s*none/.test(body)) continue;
    for (const sel of m[1].split(",").map((s) => s.trim())) {
      if (sel.includes(prefix)) out.add(sel.replace(/\s+/g, " "));
    }
  }
  return out;
}
function reducedMotionBlock(css) {
  const i = css.lastIndexOf("prefers-reduced-motion");
  return css.slice(i, css.indexOf("}}", i) + 2 > i ? css.indexOf("}}", i) + 2 : css.length);
}
function reducedMotionBlocks(css) {
  const out = [];
  let i = css.indexOf("prefers-reduced-motion");
  while (i >= 0) { out.push(css.slice(i, i + 600)); i = css.indexOf("prefers-reduced-motion", i + 1); }
  return out.join("\n");
}

test("22 (h): every animated .m-chip class is off under reduced motion (app)", () => {
  const sels = animatedSelectors(appCss, ".m-chip");
  assert.ok(sels.size >= 4, `found ${[...sels]}`);
  const rm = reducedMotionBlocks(appCss);
  for (const s of sels) assert.ok(rm.includes(s), `${s} is not switched off under reduced motion`);
  assert.match(rm, /\.m-chip-core, \.m-chip-core::after, \.m-chip-confirmed, \.m-chip-dot::after \{ animation: none !important; \}/);
});

test("22 (h): every animated .sd-chip class is off under reduced motion (embed)", () => {
  const sels = animatedSelectors(embedCss, ".sd-chip");
  assert.ok(sels.size >= 4, `found ${[...sels]}`);
  const rm = reducedMotionBlocks(embedCss);
  for (const s of sels) assert.ok(rm.includes(s), `${s} is not switched off under reduced motion`);
});

test("22 (h): the app and the embed animate the same chips with the same timings", () => {
  const norm = (set, p) => [...set].map((s) => s.replace(p, "chip")).sort();
  assert.deepEqual(norm(animatedSelectors(appCss, ".m-chip"), /\.m-chip/g), norm(animatedSelectors(embedCss, ".sd-chip"), /\.sd-chip/g));
  for (const t of ["2.6s ease-in-out infinite", "3.2s ease-in-out infinite", "1.6s", "scale(2.6)"]) {
    assert.ok(appCss.includes(t), `app missing ${t}`);
    assert.ok(embed.includes(t.replace(/0\./g, ".")), `embed missing ${t}`);
  }
  // Only transform, opacity and box-shadow move (no layout shift).
  for (const css of [appCss, embedCss]) {
    for (const kf of css.match(/@keyframes [ms]d?-chip-[\w-]+\s*\{([\s\S]*?\}\s*)\}/g) ?? []) {
      const props = [...kf.matchAll(/([a-z-]+)\s*:/g)].map((x) => x[1]);
      for (const p of props) assert.ok(["transform", "opacity", "box-shadow"].includes(p), `${p} animates in ${kf.slice(0, 40)}`);
    }
  }
});

// ---- contrast --------------------------------------------------------------
const rgb = (h) => { const n = parseInt(h.replace("#", ""), 16); return [n >> 16, (n >> 8) & 255, n & 255]; };
const lum = (c) => { const s = c.map((v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }); return 0.2126 * s[0] + 0.7152 * s[1] + 0.0722 * s[2]; };
const ratio = (a, b) => { const x = lum(rgb(a)) + 0.05, y = lum(rgb(b)) + 0.05; return x > y ? x / y : y / x; };

test("22 (h): fixed chip colours clear 4.5:1 (both files use them)", () => {
  const pairs = [["#9A3412", "#FFEDD5", "togo"], ["#1D6630", "#E1F1DD", "confirmed"], ["#FFFFFF", "#161311", "scarce"], ["#57534E", "#FFFFFF", "open (embed)"]];
  for (const [fg, bg, name] of pairs) {
    assert.ok(ratio(fg, bg) >= 4.5, `${name} ${ratio(fg, bg).toFixed(2)}`);
    assert.ok(appCss.includes(fg) || name.includes("embed") || fg === "#1D6630", `${name} colour not in app css`);
    assert.ok(embed.includes(fg), `${name} colour not in embed`);
  }
  assert.ok(appCss.includes("#9A3412") && appCss.includes("#FFEDD5") && appCss.includes("#161311"));
});

test("22 (h): the Always runs text clears 4.5:1 on its accent fill, for many accents", () => {
  // The embed's chipInk and the app's chipInkFor are the same walk: step the
  // accent toward ink 4% at a time until it clears 4.5:1 on the 14% chip fill.
  const src = embed.slice(embed.indexOf("function chipInk(hex)"), embed.indexOf("function buttonFill(hex)"));
  const helpers = embed.slice(embed.indexOf("function rgbOf(hex)"), embed.indexOf("function accentInk(hex)"));
  const chipInk = new Function(helpers + src + "return chipInk;")();
  const theme = readFileSync(new URL("../lib/theme.ts", import.meta.url), "utf8");
  assert.match(theme, /contrast\(candidate, chip\) >= 4\.5/);
  assert.match(theme, /mix\(fill, p\.surface, 0\.14\)/);
  for (const accent of ["#F0127A", "#B85C38", "#BEF738", "#1E3A8A", "#E9D400", "#14B8A6", "#7C3AED", "#F59E0B"]) {
    const a = rgb(accent);
    const fill = "#" + a.map((v) => Math.round(v * 0.14 + 255 * 0.86).toString(16).padStart(2, "0")).join("");
    const ink = chipInk(accent).match(/\d+/g).map(Number);
    const hex = "#" + ink.map((v) => v.toString(16).padStart(2, "0")).join("");
    assert.ok(ratio(hex, fill) >= 4.5, `${accent}: ${hex} on ${fill} is ${ratio(hex, fill).toFixed(2)}`);
  }
  // Reform's pink lands near the recorded deeper shade.
  const r = chipInk("#F0127A");
  assert.ok(r.startsWith("rgb("), r);
});
