// Decision 126 item 3: the sheet cache — one fetch per class, dropped on any
// booking, cancel, hold or purchase.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createSheetCache } from "../lib/sheet-cache.mjs";

function counter() {
  const calls = [];
  return { calls, fetch: async (id) => { calls.push(id); return { id, n: calls.length }; } };
}

test("a second tap while loading never duplicates work", async () => {
  const c = counter(); const cache = createSheetCache(c.fetch);
  const [a, b] = await Promise.all([cache.load("o1"), cache.load("o1")]);
  assert.equal(c.calls.length, 1);
  assert.deepEqual(a, b);
  assert.deepEqual(cache.peek("o1"), a);
});

test("going back and tapping the same class again reads the cache", async () => {
  const c = counter(); const cache = createSheetCache(c.fetch);
  await cache.load("o1"); await cache.load("o1"); await cache.load("o2");
  assert.deepEqual(c.calls, ["o1", "o2"]);
});

test("booking (the member's last action moves) drops every cached sheet", async () => {
  const c = counter(); const cache = createSheetCache(c.fetch);
  cache.setVersion("2026-12-01T10:00:00Z");
  await cache.load("o1");
  assert.equal(cache.setVersion("2026-12-01T10:00:00Z"), false);   // same action: kept
  assert.ok(cache.peek("o1"));
  assert.equal(cache.setVersion("2026-12-01T10:05:00Z"), true);    // booked: dropped
  assert.equal(cache.peek("o1"), undefined);
  await cache.load("o1");
  assert.equal(c.calls.length, 2);
});

test("cancelling from the sheet itself invalidates at once", async () => {
  const c = counter(); const cache = createSheetCache(c.fetch);
  await cache.load("o1");
  cache.invalidate();
  assert.equal(cache.peek("o1"), undefined);
  await cache.load("o1");
  assert.equal(c.calls.length, 2);
});

test("a failed fetch is not cached", async () => {
  let n = 0;
  const cache = createSheetCache(async () => { n++; if (n === 1) throw new Error("offline"); return { ok: true }; });
  await assert.rejects(cache.load("o1"));
  assert.deepEqual(await cache.load("o1"), { ok: true });
});
