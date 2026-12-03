#!/usr/bin/env node
// Decision 127 part 4: the source images @capacitor/assets turns into every
// icon and splash size, made from the studio's one icon (studio.json "icon").
//
//   assets/icon-only.png        the icon itself (iOS, legacy Android)
//   assets/icon-background.png  solid studio background (Android adaptive)
//   assets/icon-foreground.png  the icon at 62%, edges feathered into the
//                               background so no square seam shows
//   assets/splash.png           2732 x 2732: the icon centred on the background
//   assets/splash-dark.png      the same (the studio has one look)
//   android res/drawable-*/ic_stat_notify.png
//                               Decision 128: the white Android notification
//                               icon, the icon's shape (its strongly coloured
//                               and chrome parts, small gaps closed) on
//                               transparent, 24dp at every density
//
// sharp comes with @capacitor/assets. Run from native/.

import { readFileSync, mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { validateStudio } from "../lib/shell.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const require = createRequire(join(root, "node_modules/@capacitor/assets/package.json"));
const sharp = require("sharp");

const studio = validateStudio(JSON.parse(readFileSync(join(root, "studio.json"), "utf8")));
const iconPath = resolve(root, studio.icon);
const bg = studio.background;
const out = join(root, "assets");
mkdirSync(out, { recursive: true });

// The icon scaled to `size`, its outer `feather` fraction faded to transparent.
async function feathered(size, feather) {
  const f = Math.round(size * feather);
  const mask = Buffer.from(
    `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}">` +
      `<defs><filter id="b"><feGaussianBlur stdDeviation="${f / 2}"/></filter></defs>` +
      `<rect x="${f}" y="${f}" width="${size - 2 * f}" height="${size - 2 * f}" rx="${f}" fill="#fff" filter="url(#b)"/></svg>`,
  );
  return sharp(iconPath).resize(size, size).ensureAlpha()
    .composite([{ input: mask, blend: "dest-in" }]).png().toBuffer();
}

function canvas(size) {
  return sharp({ create: { width: size, height: size, channels: 4, background: bg } });
}

await sharp(iconPath).resize(1024, 1024).png().toFile(join(out, "icon-only.png"));
await canvas(1024).png().toFile(join(out, "icon-background.png"));

const fg = await feathered(634, 0.18);
await sharp({ create: { width: 1024, height: 1024, channels: 4, background: { r: 0, g: 0, b: 0, alpha: 0 } } })
  .composite([{ input: fg, gravity: "centre" }]).png().toFile(join(out, "icon-foreground.png"));

const sp = await feathered(1100, 0.18);
for (const name of ["splash.png", "splash-dark.png"]) {
  await canvas(2732).composite([{ input: sp, gravity: "centre" }]).png().toFile(join(out, name));
}
// ------------------------------------------- Decision 128: ic_stat_notify

// The shape: pixels well away from the pale background, either strongly
// coloured (red well above green) or neutral grey (the chrome). Closed with a
// radius-3 max/min filter at 1024 px so the chrome highlights fill in while
// letter counters stay open.
async function silhouette() {
  const { data, info } = await sharp(iconPath).resize(1024, 1024).removeAlpha().raw()
    .toBuffer({ resolveWithObject: true });
  const W = info.width, H = info.height, R = 3;
  let m = new Uint8Array(W * H);
  for (let i = 0; i < W * H; i++) {
    const r = data[3 * i], g = data[3 * i + 1], b = data[3 * i + 2];
    m[i] = (r - g > 70) || (Math.abs(r - g) < 6 && Math.abs(g - b) < 10 && r < 245) ? 1 : 0;
  }
  const pass = (a, max, horizontal) => {
    const o = new Uint8Array(W * H);
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
      let v = max ? 0 : 1;
      for (let k = -R; k <= R; k++) {
        const xx = horizontal ? Math.min(W - 1, Math.max(0, x + k)) : x;
        const yy = horizontal ? y : Math.min(H - 1, Math.max(0, y + k));
        v = max ? (v | a[yy * W + xx]) : (v & a[yy * W + xx]);
      }
      o[y * W + x] = v;
    }
    return o;
  };
  m = pass(pass(pass(pass(m, true, true), true, false), false, true), false, false);
  let x0 = W, y0 = H, x1 = -1, y1 = -1;
  const rgba = Buffer.alloc(W * H * 4);
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const i = y * W + x;
    rgba.fill(255, 4 * i, 4 * i + 3);
    rgba[4 * i + 3] = m[i] * 255;
    if (m[i]) { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); }
  }
  if (x1 < 0) throw new Error("make-assets: the icon has no shape to make a notification icon from");
  const shape = await sharp(rgba, { raw: { width: W, height: H, channels: 4 } })
    .extract({ left: x0, top: y0, width: x1 - x0 + 1, height: y1 - y0 + 1 }).png().toBuffer();
  const side = Math.round(Math.max(x1 - x0, y1 - y0) * 1.08);
  return sharp({ create: { width: side, height: side, channels: 4, background: { r: 0, g: 0, b: 0, alpha: 0 } } })
    .composite([{ input: shape, gravity: "centre" }]).png().toBuffer();
}

const res = join(root, "android/app/src/main/res");
const stat = await silhouette();
for (const [dir, px] of [["mdpi", 24], ["hdpi", 36], ["xhdpi", 48], ["xxhdpi", 72], ["xxxhdpi", 96]]) {
  mkdirSync(join(res, `drawable-${dir}`), { recursive: true });
  await sharp(stat).resize(px, px).png().toFile(join(res, `drawable-${dir}`, "ic_stat_notify.png"));
}

console.log(`make-assets: icon and splash sources from ${studio.icon} on ${bg}`);
