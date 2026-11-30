// Decision 123 (2): the embed's retry and saved-copy fallback.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { makeScheduleLoader } from "../lib/schedule-fetch.mjs";
import { fetchBlock } from "../scripts/build-embed.mjs";

const ok = { found: true, classes: [{ id: "c1" }] };
function store(init) {
  const m = new Map(init ? [["k", JSON.stringify(init)]] : []);
  return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, v), m };
}
function harness(results, storage) {
  const calls = { fetch: 0, waits: [], data: [], fail: 0 };
  let bg;
  const loader = makeScheduleLoader({
    fetchOnce: () => { const r = results[calls.fetch++]; return r instanceof Error ? Promise.reject(r) : Promise.resolve(r); },
    storage, key: "k", maxBackground: 1, now: () => 42,
    wait: (ms) => { calls.waits.push(ms); return Promise.resolve(); },
    onData: (d, meta) => calls.data.push({ d, meta }),
    onFail: () => { calls.fail++; },
    onBackground: (p) => { bg = p; },
  });
  return { calls, start: () => loader.start(), bg: () => bg };
}

test("fails then succeeds: one retry after 1.5 s, fresh data, saved", async () => {
  const s = store();
  const h = harness([new Error("x"), ok], s);
  assert.equal(await h.start(), "fresh");
  assert.deepEqual(h.calls.waits, [1500]);
  assert.equal(h.calls.data.length, 1);
  assert.equal(h.calls.data[0].meta.stale, false);
  assert.deepEqual(JSON.parse(s.m.get("k")), { at: 42, data: ok });
});

test("fails twice with a saved copy: shows it as stale, then recovers in the background", async () => {
  const saved = { at: 7, data: { found: true, classes: [] } };
  const h = harness([new Error("a"), new Error("b"), ok], store(saved));
  assert.equal(await h.start(), "saved");
  assert.equal(h.calls.fail, 0);
  assert.deepEqual(h.calls.data[0], { d: saved.data, meta: { stale: true, savedAt: 7 } });
  assert.equal(await h.bg(), "recovered");
  assert.equal(h.calls.data[1].meta.stale, false);
  assert.deepEqual(h.calls.waits, [1500, 30000]);
});

test("fails twice with no saved copy: Could not load, and keeps trying", async () => {
  const h = harness([new Error("a"), new Error("b"), new Error("c")], store());
  assert.equal(await h.start(), "failed");
  assert.equal(h.calls.fail, 1);
  assert.equal(h.calls.data.length, 0);
  assert.equal(await h.bg(), "gave_up");
  assert.equal(h.calls.fetch, 3);
});

test("a storage that throws never breaks the schedule", async () => {
  const bad = { getItem() { throw new Error("blocked"); }, setItem() { throw new Error("full"); } };
  const h = harness([ok], bad);
  assert.equal(await h.start(), "fresh");
  const h2 = harness([new Error("a"), new Error("b"), new Error("c")], bad);
  assert.equal(await h2.start(), "failed");
});

test("the embed carries exactly the module's block", () => {
  const html = readFileSync(new URL("../embed/schedule-embed.html", import.meta.url), "utf8");
  const a = html.indexOf("// @@schedule-fetch begin"), b = html.indexOf("// @@schedule-fetch end");
  assert.ok(a > 0 && b > a);
  assert.equal(html.slice(a, b + "// @@schedule-fetch end".length), fetchBlock());
});
