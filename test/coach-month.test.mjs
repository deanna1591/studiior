// Decision 139 (b): a month opened early, coaches not yet told.
// The rule the coach availability page and both open-classes screens share,
// and the wiring that makes each screen use it.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  coachesPending, availabilityPublishedLock, monthClosedSentence,
  monthKeyInZone, monthNameOf, hideClosedMonths,
} from "../lib/coach-month.mjs";
import { availabilityStatusLine } from "../lib/availability-line.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

const UNPUBLISHED = null;
const NORMAL = { opened_early: false, coaches_told_at: null };
const EARLY = { opened_early: true, coaches_told_at: null };
const EARLY_TOLD = { opened_early: true, coaches_told_at: "2026-12-21T02:00:00Z" };

test("coaches are pending only for a month opened early and not yet told", () => {
  assert.equal(coachesPending(EARLY), true);
  assert.equal(coachesPending(NORMAL), false);
  assert.equal(coachesPending(EARLY_TOLD), false);
  assert.equal(coachesPending(UNPUBLISHED), false);
  assert.equal(coachesPending(undefined), false);
  assert.equal(coachesPending({ opened_early: null, coaches_told_at: null }), false);
});

test("availability: an unpublished month is open", () => {
  assert.equal(availabilityPublishedLock(UNPUBLISHED), false);
});

test("availability: a normally published month is locked (Decision 46)", () => {
  assert.equal(availabilityPublishedLock(NORMAL), true);
});

test("availability: a month opened early, coaches not told, is open (139 (b) part 10)", () => {
  assert.equal(availabilityPublishedLock(EARLY), false);
});

test("availability: the lock is back once coaches are told", () => {
  assert.equal(availabilityPublishedLock(EARLY_TOLD), true);
});

test("the open wording for an early-opened month is the normal one (part 11)", () => {
  // The page passes state "open" when nothing locks the month and the due day
  // has not passed; this is the sentence the coach then reads.
  const line = availabilityStatusLine({ today: "2026-12-13", shownMonth: "2027-01-01", dueDay: 20, state: "open" });
  assert.equal(line, "January availability is open · submit by 20 December.");
  assert.doesNotMatch(line, /published/i);
});

test("the refusal sentence, word for word", () => {
  assert.equal(monthClosedSentence("January"),
    "January's classes open to coaches soon. You will get your schedule by email.");
});

test("the database raises the same sentence", () => {
  const sql = read("supabase/migrations/20260834290000_decision139b_coach_month_closed.sql");
  const n = sql.split("'''s classes open to coaches soon. You will get your schedule by email.'").length - 1;
  assert.equal(n, 2, "apply_for_shift and accept_cover");
  assert.match(monthClosedSentence("X"), /^X's classes open to coaches soon\. You will get your schedule by email\.$/);
});

test("a class's month is taken in the studio's zone, not UTC", () => {
  // 31 Dec 2026 5:00 PM UTC is 1 Jan 2027 1:00 AM in Manila.
  assert.equal(monthKeyInZone("2026-12-31T17:00:00Z", "Asia/Manila"), "2027-01-01");
  assert.equal(monthKeyInZone("2026-12-31T15:00:00Z", "Asia/Manila"), "2026-12-01");
  assert.equal(monthNameOf("2027-01-01"), "January");
});

test("staff app Open shifts: a closed month's classes are left out, an applied one stays", () => {
  const open = [
    { id: "dec", starts_at: "2026-12-20T01:00:00Z" },
    { id: "jan", starts_at: "2027-01-05T01:00:00Z" },
    { id: "jan-applied", starts_at: "2027-01-06T01:00:00Z" },
    { id: "feb", starts_at: "2027-02-03T01:00:00Z" },
  ];
  const out = hideClosedMonths(open, ["2027-01-01"], new Set(["jan-applied"]), "Asia/Manila");
  assert.deepEqual(out.map((o) => o.id), ["dec", "jan-applied", "feb"]);
  assert.equal(hideClosedMonths(open, [], new Set(), "Asia/Manila"), open);
});

test("the coach availability page uses the shared lock and reads the two columns", () => {
  const src = read("app/member/instructor/availability/page.tsx");
  assert.match(src, /select\("id, opened_early, coaches_told_at"\)/);
  assert.match(src, /const publishedLock = availabilityPublishedLock\(pub\);/);
  assert.doesNotMatch(src, /const publishedLock = !!pub;/);
  // The "already published" sentence and the read-only editor hang off the lock.
  assert.match(src, /\{publishedLock \? \(/);
  assert.match(src, /const locked = status === "approved" \|\| publishedLock \|\| patternMode;/);
});

test("the staff app's own availability page has no published lock of its own", () => {
  const src = read("app/staff/my/availability/page.tsx");
  assert.doesNotMatch(src, /schedule_publications/);
  assert.match(src, /const locked = status === "approved";/);
});

test("the coach open-classes screen shows the sentence for each month kept back", () => {
  const src = read("app/member/instructor/shifts/page.tsx");
  assert.match(src, /closed_months\?: string\[\]/);
  assert.match(src, /monthClosedSentence\(m\)/);
  assert.equal(src.split("{closedNote}").length - 1, 2, "claiming and assigned layouts");
});

test("the staff app Open shifts screen follows the same rule", () => {
  const src = read("app/staff/shifts/page.tsx");
  assert.match(src, /from\("schedule_publications"\)/);
  assert.match(src, /hideClosedMonths\(openAll \?\? \[\], closedKeys, applied, ctx\.timeZone\)/);
  assert.match(src, /monthClosedSentence\(m\)/);
});

test("the migration touches only the seven functions it names and month_coaches_pending is always in coalesce", () => {
  const sql = read("supabase/migrations/20260834290000_decision139b_coach_month_closed.sql");
  const defs = [...sql.matchAll(/^CREATE OR REPLACE FUNCTION public\.(\w+)\(/gm)].map((m) => m[1]).sort();
  assert.deepEqual(defs, ["accept_cover", "apply_for_shift", "approve_shift_application",
    "cover_available_to", "decline_shift_application", "instructor_open_classes", "submit_availability"]);
  const code = sql.split("\n").filter((l) => !l.trimStart().startsWith("--")).join("\n");
  const uses = code.split("month_coaches_pending(").length - 1;
  const wrapped = code.split("coalesce(month_coaches_pending(").length - 1;
  assert.equal(uses, wrapped);
  assert.equal(uses, 9);
});
