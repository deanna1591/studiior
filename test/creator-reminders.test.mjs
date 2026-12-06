// Step 42: Decision 134 (j), creators are reminded, and a late cancel forfeits the free class.
// Runs with zero deps:  node --test test/creator-reminders.test.mjs
//
//  - the session card: Cancel by and the button before the cut-off, the closed
//    sentence and no button after it, the waitlist always free;
//  - the status line: Free class used for a late cancel and a no-show;
//  - the Intro Offer card drops "Loved your class?" for a creator who never came;
//  - the staff chip: Late cancel and No-show, both late;
//  - the wiring: the page, the push titles, the template list, the migration.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { sessionCancel, CANCEL_CLOSED } from "../lib/creator.mjs";
import { statusLine, STATUS_LABEL, STATUS_TONE, STATUSES } from "../lib/creator-status.mjs";
import { upsellLine } from "../lib/creator-shell.mjs";
import { PUSH_TEMPLATES, pushContent } from "../lib/push.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const BY = "2026-12-07T21:00:00.000Z";

test("before the cut-off: Cancel by and the button", () => {
  assert.deepEqual(sessionCancel({ status: "booked", cancel_by: BY }, "2026-12-07T20:59:59.000Z"),
    { canCancel: true, closed: false, cancelBy: BY });
  assert.deepEqual(sessionCancel({ status: "booked", cancel_by: BY }, BY),
    { canCancel: true, closed: false, cancelBy: BY }, "the cut-off itself is still in time, as cancel_booking");
  assert.deepEqual(sessionCancel({ status: "pending_payment", cancel_by: BY }, "2026-12-07T10:00:00.000Z"),
    { canCancel: true, closed: false, cancelBy: BY });
});

test("after the cut-off: the closed sentence and no button", () => {
  assert.deepEqual(sessionCancel({ status: "booked", cancel_by: BY }, "2026-12-07T21:00:01.000Z"),
    { canCancel: false, closed: true, cancelBy: null });
  assert.equal(CANCEL_CLOSED, "Cancellation closed. If you cannot come, your free class is used.");
});

test("a waitlist is always free to leave; a finished booking has no cancel state", () => {
  assert.deepEqual(sessionCancel({ status: "waitlisted", cancel_by: BY }, "2026-12-08T00:00:00.000Z"),
    { canCancel: true, closed: false, cancelBy: null });
  for (const st of ["late_cancelled", "no_show", "attended", "cancelled"]) {
    assert.equal(sessionCancel({ status: st, cancel_by: BY }, "2026-12-07T10:00:00.000Z"), null, st);
  }
  assert.equal(sessionCancel(null, "2026-12-07T10:00:00.000Z"), null);
});

test("the status line: Free class used for both", () => {
  assert.equal(statusLine({ status: "late_cancelled" }), "Free class used");
  assert.equal(statusLine({ status: "no_show" }), "Free class used");
});

test("the staff chip: Late cancel and No-show, both late, late cancel listed first", () => {
  assert.equal(STATUS_LABEL.late_cancelled, "Late cancel");
  assert.equal(STATUS_LABEL.no_show, "No-show");
  assert.equal(STATUS_TONE.late_cancelled, "late");
  assert.equal(STATUS_TONE.no_show, "late");
  assert.equal(STATUSES.indexOf("late_cancelled") + 1, STATUSES.indexOf("no_show"));
});

test("the Intro Offer card: no Loved your class? for a creator who never came", () => {
  const u = { plan_id: "p", name: "Intro Offer", credits: 3, validity_days: 14 };
  assert.equal(upsellLine(u), "Loved your class? Our Intro Offer gives you 3 classes in 14 days");
  assert.equal(upsellLine({ ...u, missed: false }), "Loved your class? Our Intro Offer gives you 3 classes in 14 days");
  assert.equal(upsellLine({ ...u, missed: true }), "Our Intro Offer gives you 3 classes in 14 days");
});

test("the pushes open the creator page with their own sentence", () => {
  for (const t of ["creator_session_reminder", "creator_session_confirmed"]) {
    assert.ok(PUSH_TEMPLATES.includes(t), t);
    const c = pushContent({ template: t, subject: "x", links: { push_body: "Your creator session is tomorrow at 9:00 AM." } }, "https://reformcollective.studiior.app");
    assert.equal(c.url, "https://reformcollective.studiior.app/creator");
    assert.equal(c.body, "Your creator session is tomorrow at 9:00 AM.");
  }
});

test("the wiring", () => {
  const view = read("app/member/creator/creator-view.tsx");
  assert.ok(view.includes("const cancel = sessionCancel(c.booking, nowIso);"));
  assert.ok(view.includes("{live && cancel?.canCancel && <CancelSession bookingId={c.booking.id} />}"), "no button after the cut-off");
  assert.ok(view.includes('data-testid="creator-cancel-by">Cancel by {when(cancel.cancelBy)}'));
  assert.ok(view.includes('data-testid="creator-cancel-closed">{CANCEL_CLOSED}'));
  assert.ok(view.includes("{missed && missedAbove && home.upsell && <UpsellCard line={upsell!} planId={home.upsell.plan_id} inset />}"), "the card in What's next");
  assert.equal(view.split("<UpsellCard ").length - 1, 2, "one card when missed, one otherwise, never both");
  const tpl = read("lib/templates.mjs");
  assert.ok(tpl.includes('key: "creator_session_reminder"') && tpl.includes('key: "creator_session_confirmed"'));
  const mig = read("supabase/migrations/20260834090000_decision134j_creator_reminders.sql");
  const SENT = "on your creator page if you cannot make it. After that, or if you do not come, ";
  assert.ok(mig.includes(SENT) && mig.includes("your free creator class is used and cannot be rebooked."));
  assert.ok(mig.includes("'creator_session_reminder', 'creator_session_confirmed']"), "push_templates()");
  assert.ok(mig.includes("v_remind := o.starts_at - interval '24 hours';"), "24 hours before");
  assert.ok(mig.includes("'class_reminder:' || b.id, v_remind)"), "the class reminder's slot, so never both");
  assert.ok(mig.includes("when coalesce(v_noshow, false) then 'no_show'\n      when coalesce(v_miss, false) then 'late_cancelled'"));
});
test("the step line agrees", async () => {
  const { creatorSteps } = await import("../lib/creator.mjs");
  const steps = creatorSteps({ booking: { status: "late_cancelled", starts_at: "2026-12-08T02:00:00Z" }, posting_days: 7, insights_days: 7, selection_day: 5, progress: null }, "Asia/Manila");
  assert.equal(steps[0].when, "Free class used");
});

test("134 (j) note: after a missed session What's next is the one step", async () => {
  const { creatorSteps } = await import("../lib/creator.mjs");
  const base = { posting_days: 7, insights_days: 7, selection_day: 5, progress: null };
  for (const status of ["late_cancelled", "no_show"]) {
    const steps = creatorSteps({ ...base, booking: { status, starts_at: "2026-12-08T02:00:00Z" } }, "Asia/Manila");
    assert.deepEqual(steps.map((s) => s.key), ["book"], status);
    assert.equal(steps[0].when, "Free class used");
  }
  for (const status of ["booked", "attended", "waitlisted"]) {
    const steps = creatorSteps({ ...base, booking: { status, starts_at: "2026-12-08T02:00:00Z" } }, "Asia/Manila");
    assert.deepEqual(steps.map((s) => s.key), ["book", "attend", "post", "insights", "winners"], status);
  }
  assert.equal(creatorSteps({ ...base, booking: null }, "Asia/Manila").length, 5, "no booking yet keeps every step");
});

test("128 (c): one trigger, every path, and the rebook reminder", () => {
  const mig = read("supabase/migrations/20260834100000_decision128c_push_skip_rebook.sql");
  assert.ok(mig.includes("after update of status, occurrence_id on public.bookings"), "fires on a rebook too");
  assert.ok(mig.includes("set status = 'skipped', skip_reason = 'booking_cancelled', done_at = now()"));
  assert.ok(mig.includes("split_part(dedupe_key, ':', 2) = new.id::text"), "every push keyed to the booking");
  assert.ok(mig.includes("template_key not in ('class_cancelled', 'flex_booking_not_confirmed',"), "the class-is-off notices still go");
  assert.ok(mig.includes("n := n + queue_booking_reminder_run(b.id);"), "a new booking's reminder is the same helper");
  assert.ok(mig.includes("perform queue_booking_reminder_run(new.id);"), "a rebook queues the new reminder");
  assert.ok(!mig.includes("'booking cancelled'"), "one reason, booking_cancelled");
});
