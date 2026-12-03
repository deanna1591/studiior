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
console.log(`make-assets: icon and splash sources from ${studio.icon} on ${bg}`);
