// Decision 126 (a): no stale GET routes. In Next 14.2.15 a fetch with no cache
// option is stored in the Data Cache unless the request was already marked
// dynamic; force-dynamic alone does not do it (the AASA 404, 3 Dec 2026). Every
// GET route handler that reads Supabase therefore declares the store routes'
// shape, and this test walks app/ so the NEXT route is caught when written.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const src = (p) => readFileSync(join(root, p), "utf8");

function routes(dir) {
  const out = [];
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) out.push(...routes(p));
    else if (/^route\.tsx?$/.test(name)) out.push(relative(root, p));
  }
  return out;
}

const all = routes(join(root, "app"));
const isGet = (s) => /export (async )?function GET\b/.test(s);
const readsSupabase = (s) => /createClient\(|createServerClient|anonStudio\(|buildManifest\(|lookupStore\b/.test(s);

// Each Supabase-reading GET route and the response cache header it must carry
// (the table in Decision 126 (a)). null: the route answers a redirect.
const EXPECTED = {
  "app/member/class/[id]/ics/route.ts": "private, no-store",
  "app/member/instructor/ics/class/[id]/route.ts": "private, no-store",
  "app/member/instructor/ics/month/[month]/route.ts": "private, no-store",
  "app/member/feed/[token]/route.ts": "public, max-age=300",
  "app/member/receipts/[id]/route.ts": "private, no-store",
  "app/member/get/route.ts": "private, no-store", // Decision 130 (a)
  "app/member/icon/[size]/route.tsx": "public, max-age=31536000, immutable",
  "app/member/giftcard/[id]/[code]/[amount]/route.tsx": "public, max-age=31536000, immutable",
  "app/member/manifest.webmanifest/route.ts": "lib/manifest.ts:public, max-age=300",
  "app/member/instructor/manifest.webmanifest/route.ts": "lib/manifest.ts:public, max-age=300",
  "app/.well-known/apple-app-site-association/route.ts": "lib/store-route.mjs:no-store",
  "app/.well-known/assetlinks.json/route.ts": "lib/store-route.mjs:no-store",
  "app/member/auth/callback/route.ts": null,
  "app/staff/auth/callback/route.ts": null,
  "app/staff/challenges/[id]/export/route.ts": "private, no-store",
  "app/staff/settings/stripe/callback/route.ts": null,
  "app/staff/pay/[periodId]/export/route.ts": "private, no-store",
  "app/staff/sales/export/route.ts": "private, no-store",
  "app/staff/settings/promotions/codes/[id]/export/route.ts": "private, no-store",
};

test("the walk finds the routes the decision lists", () => {
  const found = all.filter((f) => { const s = src(f); return isGet(s) && readsSupabase(s); }).sort();
  assert.deepEqual(found, Object.keys(EXPECTED).sort(),
    "a GET route reading Supabase was added or removed: give it the no-store shape and a row here and in Decision 126 (a)");
});

test("every GET route that reads Supabase never uses the Data Cache", () => {
  for (const f of all) {
    const s = src(f);
    if (!isGet(s) || !readsSupabase(s)) continue;
    assert.match(s, /^export const dynamic = "force-dynamic";$/m, f);
    assert.match(s, /^export const fetchCache = "force-no-store";$/m, f);
    assert.match(s, /^export const revalidate = 0;$/m, f);
  }
});

test("each route carries the cache header its verdict names", () => {
  const cc = (s) => [...s.matchAll(/["'](?:cache-control|Cache-Control)["']\s*:\s*["']([^"']+)["']/g)].map((m) => m[1]);
  for (const [f, want] of Object.entries(EXPECTED)) {
    const s = src(f);
    if (want === null) {
      assert.match(s, /NextResponse\.redirect\(/, f);
      continue;
    }
    if (want.includes(".ts:") || want.includes(".mjs:")) {
      const [lib, header] = want.split(/:(.+)/);
      const l = src(lib);
      assert.ok(cc(l).includes(header) || new RegExp(`NO_STORE = "${header}"`).test(l), `${f} via ${lib}: ${header}`);
      continue;
    }
    const got = cc(s);
    assert.ok(got.length > 0, `${f} sets a cache header`);
    assert.ok(got.every((h) => h === want), `${f}: ${got.join(" | ")} should be ${want}`);
  }
});

test("anonStudio's cookie-less client fetches with cache: no-store", () => {
  const s = src("lib/anon-studio.ts");
  assert.match(s, /global: \{ fetch: \(input, init\) => fetch\(input, \{ \.\.\.init, cache: "no-store" \}\) \}/);
  assert.equal((s.match(/createServerClient</g) ?? []).length, 1, "one client, the no-store one");
});
