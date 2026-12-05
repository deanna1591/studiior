// Decision 126 (b): the Book list kept on the phone (lib/book-cache.mjs).
// Runs with zero deps:  node --test test/book-cache.test.mjs
//
//  - the key is per studio and member;
//  - a cached row carries the class, time, coach, chip state and the member's
//    own booking state, never payment data or photos;
//  - an entry saved on an earlier studio-local day is not painted;
//  - a different member on the phone clears everything;
//  - a new last_action (a booking) drops the entry;
//  - the photo lookup gives each row its coach and class photo.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  BOOK_CACHE_PREFIX, BOOK_CACHE_WHO, bookCacheKey, slimRow, slimBundle, zonedDayKey,
  saveBookCache, readBookCache, clearBookCache, guardMember, dropIfVersionMoved, applyPhotos,
} from "../lib/book-cache.mjs";

function fakeStorage() {
  const m = new Map();
  return {
    get length() { return m.size; },
    key: (i) => [...m.keys()][i] ?? null,
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => { m.set(k, String(v)); },
    removeItem: (k) => { m.delete(k); },
    map: m,
  };
}

const S = "studio-1", M = "member-1", TZ = "Asia/Manila";
const NOON = Date.parse("2026-12-05T04:00:00Z"); // 12:00 in Manila
const row = {
  id: "o1", classTypeId: "ct1", instructorId: "i1", startsAt: "2026-12-05T10:00:00Z", name: "Reformer",
  instructor: "Ana", capacity: 6, bookedCount: 3, flexState: "running", bookingStatus: "booked",
  bookingId: "b-secret", dueFee: 50000, dueDeadline: "x", bookToCheckout: "/pay/1", checkoutHold: { id: 1 },
  heldUntilLabel: "18:00", holdUntil: "x", coachAvatar: "https://x/a.jpg", imageUrl: "https://x/c.jpg",
};
const view = (rows = [row]) => ({ bundle: { offset: 0, rows }, stripDays: [], horizonText: null });

test("the key is per studio and member", () => {
  assert.equal(bookCacheKey(S, M), `${BOOK_CACHE_PREFIX}${S}:${M}`);
  assert.notEqual(bookCacheKey(S, M), bookCacheKey(S, "member-2"));
  assert.notEqual(bookCacheKey(S, M), bookCacheKey("studio-2", M));
});

test("a cached row carries no payment data, ids or photos", () => {
  const r = slimRow(row);
  for (const k of ["bookingId", "dueFee", "dueDeadline", "bookToCheckout", "checkoutHold", "heldUntilLabel", "holdUntil", "coachAvatar", "imageUrl"]) {
    assert.equal(k in r, false, k);
  }
  assert.deepEqual(
    { id: r.id, name: r.name, instructor: r.instructor, startsAt: r.startsAt, bookedCount: r.bookedCount, flexState: r.flexState, bookingStatus: r.bookingStatus },
    { id: "o1", name: "Reformer", instructor: "Ana", startsAt: row.startsAt, bookedCount: 3, flexState: "running", bookingStatus: "booked" });
  assert.equal(slimBundle(null), null);
  assert.equal(slimBundle({ offset: 2, rows: [row] }).rows[0].dueFee, undefined);
});

test("saved, read back, survives a relaunch (a new reader of the same storage)", () => {
  const st = fakeStorage();
  assert.equal(saveBookCache(st, { studioId: S, memberId: M, version: "v1", timeZone: TZ, savedAt: NOON, view: view() }), true);
  const e = readBookCache(st, NOON + 60_000);
  assert.equal(e.studioId, S); assert.equal(e.memberId, M); assert.equal(e.version, "v1");
  assert.equal(e.view.bundle.rows[0].bookingId, undefined);
  assert.equal(JSON.stringify([...st.map.values()]).includes("b-secret"), false);
  assert.equal(JSON.stringify([...st.map.values()]).includes("https://x/a.jpg"), false);
});

test("an entry from an earlier studio-local day is not painted", () => {
  const st = fakeStorage();
  saveBookCache(st, { studioId: S, memberId: M, version: "v1", timeZone: TZ, savedAt: NOON, view: view() });
  // 23:59 Manila the same day: still painted. 00:01 the next day: not.
  assert.ok(readBookCache(st, Date.parse("2026-12-05T15:59:00Z")));
  assert.equal(readBookCache(st, Date.parse("2026-12-05T16:01:00Z")), null);
  assert.equal(zonedDayKey(Date.parse("2026-12-05T16:01:00Z"), TZ), "2026-12-06");
});

test("a different member or studio on the phone clears everything", () => {
  const st = fakeStorage();
  saveBookCache(st, { studioId: S, memberId: M, version: "v1", timeZone: TZ, savedAt: NOON, view: view() });
  st.setItem("other.app.key", "kept");
  assert.equal(guardMember(st, S, M), false);
  assert.ok(readBookCache(st, NOON));
  assert.equal(guardMember(st, S, "member-2"), true);
  assert.equal(readBookCache(st, NOON), null);
  assert.equal(st.getItem(bookCacheKey(S, M)), null);
  assert.equal(st.getItem(BOOK_CACHE_WHO), null);
  assert.equal(st.getItem("other.app.key"), "kept");
});

test("saving as another member drops the first member's entry", () => {
  const st = fakeStorage();
  saveBookCache(st, { studioId: S, memberId: M, version: "v1", timeZone: TZ, savedAt: NOON, view: view() });
  saveBookCache(st, { studioId: S, memberId: "member-2", version: "v9", timeZone: TZ, savedAt: NOON, view: view() });
  assert.equal(st.getItem(bookCacheKey(S, M)), null);
  assert.equal(readBookCache(st, NOON).memberId, "member-2");
});

test("sign-out clears every Book entry and nothing else", () => {
  const st = fakeStorage();
  saveBookCache(st, { studioId: S, memberId: M, version: "v1", timeZone: TZ, savedAt: NOON, view: view() });
  st.setItem("studiior.offline.timetable", "kept");
  clearBookCache(st);
  assert.equal(readBookCache(st, NOON), null);
  assert.deepEqual([...st.map.keys()], ["studiior.offline.timetable"]);
});

test("a new booking (last_action moved) drops the stale list; the same version keeps it", () => {
  const st = fakeStorage();
  saveBookCache(st, { studioId: S, memberId: M, version: "2026-12-05T03:00:00Z", timeZone: TZ, savedAt: NOON, view: view() });
  assert.equal(dropIfVersionMoved(st, S, M, "2026-12-05T03:00:00Z"), false);
  assert.ok(readBookCache(st, NOON));
  assert.equal(dropIfVersionMoved(st, S, M, "2026-12-05T04:10:00Z"), true);
  assert.equal(readBookCache(st, NOON), null);
  // A member with no actions yet (null) and one with a first booking differ too.
  saveBookCache(st, { studioId: S, memberId: M, version: null, timeZone: TZ, savedAt: NOON, view: view() });
  assert.equal(dropIfVersionMoved(st, S, M, null), false);
  assert.equal(dropIfVersionMoved(st, S, M, "2026-12-05T05:00:00Z"), true);
});

test("no storage (private mode) is never an error", () => {
  assert.equal(saveBookCache(null, { studioId: S, memberId: M, version: "v", timeZone: TZ, savedAt: NOON, view: view() }), false);
  assert.equal(readBookCache(null, NOON), null);
  assert.doesNotThrow(() => clearBookCache(null));
  const st = fakeStorage(); st.setItem(BOOK_CACHE_WHO, "{not json");
  assert.equal(readBookCache(st, NOON), null);
});

test("the photo lookup gives each row its coach and class photo", () => {
  const photos = { coaches: { i1: "https://p/coach.jpg" }, class_types: { ct1: "https://p/class.jpg" } };
  const [a, b, c] = applyPhotos([
    { id: "1", instructorId: "i1", classTypeId: "ct1" },
    { id: "2", instructorId: "i2", classTypeId: null },
    { id: "3", instructorId: null, classTypeId: "ct1", imageUrl: "https://own.jpg" },
  ], photos);
  assert.equal(a.coachAvatar, "https://p/coach.jpg"); assert.equal(a.imageUrl, "https://p/class.jpg");
  assert.equal(b.coachAvatar, null); assert.equal(b.imageUrl, null);
  assert.equal(c.coachAvatar, null); assert.equal(c.imageUrl, "https://own.jpg");
  const rows = [{ id: "x" }];
  assert.equal(applyPhotos(rows, null), rows);
});

test("sign-out, the creator sign-out and the login page all clear the list", () => {
  assert.match(readFileSync(new URL("../components/member/sign-out.tsx", import.meta.url), "utf8"), /forgetBook\(\)/);
  assert.match(readFileSync(new URL("../app/member/creator/[token]/sign-out.tsx", import.meta.url), "utf8"), /forgetBook\(\)/);
  assert.match(readFileSync(new URL("../app/member/login/page.tsx", import.meta.url), "utf8"), /<ForgetBook \/>/);
  assert.match(readFileSync(new URL("../app/member/book/loading.tsx", import.meta.url), "utf8"), /CachedBook/);
});
