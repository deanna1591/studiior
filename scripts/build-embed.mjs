#!/usr/bin/env node
// Decision 123: keep the website embed's fetch block identical to
// lib/schedule-fetch.mjs, and optionally write a ready-to-paste copy for one
// studio.
//
//   node scripts/build-embed.mjs                       refresh embed/schedule-embed.html
//   node scripts/build-embed.mjs --out FILE --url U --key K --slug S
//                                                      also write a configured copy
//
// The configured copy carries the PUBLISHABLE key (public by design). It is
// written outside the repo; nothing secret is ever read or written here.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const BEGIN = "// @@schedule-fetch begin", END = "// @@schedule-fetch end";

export function fetchBlock() {
  const src = readFileSync(join(root, "lib/schedule-fetch.mjs"), "utf8");
  return src.slice(src.indexOf(BEGIN), src.indexOf(END) + END.length);
}

export function refresh(html) {
  const a = html.indexOf(BEGIN), b = html.indexOf(END);
  if (a < 0 || b < 0) throw new Error("embed has no @@schedule-fetch markers");
  return html.slice(0, a) + fetchBlock() + html.slice(b + END.length);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const path = join(root, "embed/schedule-embed.html");
  const html = refresh(readFileSync(path, "utf8"));
  writeFileSync(path, html);
  const arg = (k) => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : null; };
  const out = arg("--out");
  if (out) {
    const url = arg("--url"), key = arg("--key"), slug = arg("--slug");
    if (!url || !key || !slug) throw new Error("--out needs --url, --key and --slug");
    const copy = html
      .replace('"https://YOUR-PROJECT.supabase.co"', JSON.stringify(url))
      .replace('"YOUR-PUBLISHABLE-KEY"', JSON.stringify(key))
      .replace('"your-studio-slug"', JSON.stringify(slug));
    writeFileSync(out, copy);
    console.log(`wrote ${out}`);
  }
  console.log("embed/schedule-embed.html refreshed");
}
