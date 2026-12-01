// Decision 126 item 1: the sheet's first paint needs no fetched data.
import { test } from "node:test";
import assert from "node:assert/strict";
import { seedProps, CHECKING_LINE, SEED_KEYS } from "../lib/sheet-seed.mjs";

const seed = {
  id: "o1", name: "Barre", starts_at: "2026-12-03T10:30:00Z", ends_at: "2026-12-03T11:15:00Z",
  capacity: 12, booked_count: 2, waitlist_count: 0, room: "Mat Studio", instructor: "Bo Fictitious",
  coach_avatar: null, image_url: "https://x/p.jpg", image_focus_x: 30, image_focus_y: 70,
  always_runs: true, flex_state: null,
};
const clock = { timeZone: "Asia/Manila", timeFormat: "12h", waitlistEnabled: true };

test("first paint is built from the list's own data alone", () => {
  const p = seedProps(seed, clock);
  assert.equal(p.checking, true);
  assert.equal(p.occ.name, "Barre");
  assert.equal(p.occ.capacity - p.occ.booked_count, 10);
  assert.deepEqual(p.occ.rooms, { name: "Mat Studio" });
  assert.equal(p.occ.instructors.display_name, "Bo Fictitious");
  assert.equal(p.type.image_url, "https://x/p.jpg");
  assert.equal(p.type.image_focus_x, 30);
  assert.equal(p.alwaysRuns, true);
  assert.equal(p.timeZone, "Asia/Manila");
  assert.equal(p.timeFormat, "12h");
});

test("nothing that needs the server is guessed: no booking, no free class, no guest block", () => {
  const p = seedProps(seed, clock);
  assert.equal(p.booking, null);
  assert.equal(p.freeFirst.eligible, false);
  assert.equal(p.guest.enabled, false);
  assert.equal(p.pending, null);
});

test("it reads only the seed's own fields", () => {
  const extra = { ...seed, booking: { status: "booked" }, cover: true, waiver: { signed: false } };
  assert.deepEqual(seedProps(extra, clock), seedProps(seed, clock));
  for (const k of Object.keys(seed)) assert.ok(SEED_KEYS.includes(k), k);
});

test("no seed, no first paint from it (the sheet shows only the checking line)", () => {
  assert.equal(seedProps(null, clock), null);
  assert.equal(seedProps({ id: "o1" }, clock), null);
  assert.equal(CHECKING_LINE, "Checking your booking…");
});
