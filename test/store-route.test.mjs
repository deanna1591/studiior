// Decision 52a, Decision 127 note (3 Dec 2026): the /.well-known routes on a
// member host. The live apple-app-site-association answered 404 although Reform's
// Store apps settings were filled in; the routes now resolve the host the way the
// middleware does and log one line on every 404.
//
// The route handlers are one line each over storeFileResponse; this drives it
// with a real Request and a stand-in for the studio_by_slug read. Pure, no
// network.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { storeFileResponse } from "../lib/store-route.mjs";
import { requestHost, resolveHost } from "../lib/host.mjs";

const REFORM = {
  android_package: null,
  android_sha256_fingerprints: null,
  ios_team_id: "4K92SXJUZT",
  ios_bundle_id: "app.studiior.reformcollective",
};
const FP = Array.from({ length: 32 }, (_, i) => (i + 16).toString(16).toUpperCase().padStart(2, "0")).join(":");

function req(headers) {
  return new Request("https://placeholder.invalid/.well-known/apple-app-site-association", { headers });
}
function studios(rows) {
  const asked = [];
  const lookup = async (slug) => { asked.push(slug); return { row: rows[slug] ?? null, error: null }; };
  return { lookup, asked };
}
function logger() {
  const lines = [];
  return { lines, log: (l) => lines.push(l) };
}

test("AASA: reformcollective.studiior.app answers 200 application/json with team 4K92SXJUZT and the bundle", async () => {
  const { lookup, asked } = studios({ reformcollective: REFORM });
  const { lines, log } = logger();
  const res = await storeFileResponse("aasa", req({ host: "reformcollective.studiior.app" }), lookup, log);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("content-type"), "application/json");
  assert.equal(res.headers.get("cache-control"), "no-store");
  assert.deepEqual(asked, ["reformcollective"]);
  assert.deepEqual(await res.json(), {
    applinks: { apps: [], details: [{ appID: "4K92SXJUZT.app.studiior.reformcollective", paths: ["*"] }] },
    webcredentials: { apps: ["4K92SXJUZT.app.studiior.reformcollective"] },
  });
  assert.equal(lines.length, 0, "nothing logged on a 200");
});

test("AASA: the Host header wins over a different x-forwarded-host, as in the middleware", async () => {
  const { lookup, asked } = studios({ reformcollective: REFORM });
  const res = await storeFileResponse(
    "aasa",
    req({ host: "reformcollective.studiior.app", "x-forwarded-host": "studiior-dev.vercel.app" }),
    lookup, () => {},
  );
  assert.equal(res.status, 200);
  assert.deepEqual(asked, ["reformcollective"]);
});

test("requestHost: Host first, x-forwarded-host only when there is no Host", () => {
  const h = (o) => new Headers(o);
  assert.equal(requestHost(h({ host: "a.studiior.app", "x-forwarded-host": "b.example" })), "a.studiior.app");
  assert.equal(requestHost(h({ "x-forwarded-host": "reformcollective.studiior.app" })), "reformcollective.studiior.app");
  assert.equal(requestHost(h({})), "");
  assert.deepEqual(resolveHost("reformcollective.studiior.app"), { app: "member", slug: "reformcollective" });
});

test("the middleware and lib/tenant.ts use the same resolveHost as the routes", () => {
  const tenant = readFileSync(new URL("../lib/tenant.ts", import.meta.url), "utf8");
  assert.match(tenant, /import \{ resolveHost \} from "@\/lib\/host"/);
  assert.ok(!/export function resolveHost/.test(tenant), "no second copy in tenant.ts");
  const mw = readFileSync(new URL("../middleware.ts", import.meta.url), "utf8");
  assert.match(mw, /resolveHost\(request\.headers\.get\("host"\)/);
  for (const r of ["apple-app-site-association", "assetlinks.json"]) {
    const src = readFileSync(new URL(`../app/.well-known/${r}/route.ts`, import.meta.url), "utf8");
    assert.match(src, /storeFileResponse\(/, r);
  }
});

test("nothing on the path is cached: no Data Cache fetch, dynamic routes, no-store responses", async () => {
  // Next 14.2 caches a route handler's supabase-js POST for a year even under
  // force-dynamic; the live AASA served a row from before the Store apps save.
  const verify = readFileSync(new URL("../lib/store-verify.ts", import.meta.url), "utf8");
  assert.match(verify, /global: \{ fetch: \(input, init\) => fetch\(input, \{ \.\.\.init, cache: "no-store" \}\) \}/);
  for (const r of ["apple-app-site-association", "assetlinks.json"]) {
    const src = readFileSync(new URL(`../app/.well-known/${r}/route.ts`, import.meta.url), "utf8");
    assert.match(src, /export const dynamic = "force-dynamic";/, r);
    assert.match(src, /export const fetchCache = "force-no-store";/, r);
    assert.match(src, /export const revalidate = 0;/, r);
  }
  const res = await storeFileResponse("aasa", req({ host: "app.studiior.com" }), async () => ({ row: null }), () => {});
  assert.equal(res.headers.get("cache-control"), "no-store", "a 404 is not cached either");
});

test("every 404 logs exactly one line saying why, with the host and slug and no key", async () => {
  const cases = [
    ["not a member host", { host: "app.studiior.com" }, async () => ({ row: REFORM, error: null })],
    ["unknown studio", { host: "nobody.studiior.app" }, async () => ({ row: null, error: null })],
    ["lookup error PGRST202", { host: "reformcollective.studiior.app" }, async () => ({ row: null, error: { code: "PGRST202" } })],
    ["lookup error TypeError", { host: "reformcollective.studiior.app" }, async () => { throw new TypeError("fetch failed"); }],
    ["not configured", { host: "reformcollective.studiior.app" }, async () => ({ row: { ...REFORM, ios_team_id: null }, error: null })],
  ];
  for (const [reason, headers, lookup] of cases) {
    const { lines, log } = logger();
    const res = await storeFileResponse("aasa", req(headers), lookup, log);
    assert.equal(res.status, 404, reason);
    assert.equal(await res.text(), "Not found");
    assert.equal(lines.length, 1, reason);
    assert.match(lines[0], /^apple-app-site-association 404: /);
    assert.ok(lines[0].includes(reason), `${reason}: ${lines[0]}`);
    assert.ok(lines[0].includes(`host=${headers.host}`), lines[0]);
    assert.ok(!/key|token|secret|eyJ/i.test(lines[0]), "no key in the log line");
  }
});

test("assetlinks: 404 with a reason for Reform today, 200 once a package and SHA-256 are set", async () => {
  const { lines, log } = logger();
  const none = await storeFileResponse("assetlinks", req({ host: "reformcollective.studiior.app" }),
    studios({ reformcollective: REFORM }).lookup, log);
  assert.equal(none.status, 404);
  assert.deepEqual(lines, ["assetlinks.json 404: not configured in Settings, Store apps (host=reformcollective.studiior.app slug=reformcollective)"]);

  const set = { ...REFORM, android_package: "app.studiior.reformcollective", android_sha256_fingerprints: FP };
  const ok = await storeFileResponse("assetlinks", req({ host: "reformcollective.studiior.app" }),
    studios({ reformcollective: set }).lookup, () => {});
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get("content-type"), "application/json");
  const body = await ok.json();
  assert.equal(body[0].target.package_name, "app.studiior.reformcollective");
  assert.deepEqual(body[0].target.sha256_cert_fingerprints, [FP]);
});
