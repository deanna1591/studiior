// Decision 126 (c) part 1: a switch in the staff class popup ticks at once,
// rolls back on a refusal with the refusal sentence, never submits twice, keeps
// every warning and confirm step, and refreshes the page once.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  REFUSED, switchInit, switchBegin, switchSettle, switchDismiss,
  visibilityOutcome, alwaysRunsOutcome, dayTierOutcome, creatorOutcome,
  freeFirstOutcome, freeFirstOptimistic,
} from "../lib/popup-switch.mjs";
import { creatorSwitchOutcome, SWITCH_OFF_WARNING } from "../lib/creator-switch-off.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
/** Runs one change through the rule: the state while in flight, and after the answer. */
const flip = (from, next, outcome) => {
  const flying = switchBegin(switchInit(from), next);
  return { flying, done: switchSettle(flying, outcome) };
};

// --- the tick, the rollback, and the refusal sentence, switch by switch ----------

test("Visible to members: unticks at once, stays unticked when the server agrees", () => {
  const { flying, done } = flip(true, false, visibilityOutcome({ ok: true, hidden: true }));
  assert.equal(flying.shown, false, "shown at once, before the answer");
  assert.equal(flying.pending, true);
  assert.deepEqual(done, { shown: false, saved: false, pending: false, message: null, error: false, confirm: null });
});

test("Visible to members: a refusal ticks it back and shows the refusal sentence", () => {
  const { flying, done } = flip(true, false,
    visibilityOutcome({ ok: false, message: "Only owners and managers hide a class from members." }));
  assert.equal(flying.shown, false);
  assert.equal(done.shown, true, "rolled back");
  assert.equal(done.saved, true);
  assert.equal(done.error, true);
  assert.equal(done.message, "Only owners and managers hide a class from members.");
});

test("Runs regardless: ticks at once; kept with the server's line, or rolled back with its refusal", () => {
  const ok = flip(false, true, alwaysRunsOutcome({ ok: true, message: "This class runs regardless of bookings now." }));
  assert.equal(ok.flying.shown, true);
  assert.equal(ok.done.shown, true);
  assert.equal(ok.done.error, false);
  assert.equal(ok.done.message, "This class runs regardless of bookings now.");
  const no = flip(false, true,
    alwaysRunsOutcome({ ok: false, message: "Decided at the cut-off — this class can no longer be changed." }));
  assert.equal(no.flying.shown, true);
  assert.equal(no.done.shown, false, "rolled back");
  assert.equal(no.done.error, true);
  assert.match(no.done.message, /^Decided at the cut-off/);
});

test("Day tier: Core today ticks at once; a refusal puts Flex today back", () => {
  const ok = flip(false, true, dayTierOutcome({ ok: true, message: "Core for this class." }));
  assert.equal(ok.flying.shown, true);
  assert.equal(ok.done.saved, true);
  const no = flip(false, true, dayTierOutcome({ ok: false, message: "Only owners and managers change the timetable." }));
  assert.equal(no.done.shown, false);
  assert.equal(no.done.message, "Only owners and managers change the timetable.");
  assert.equal(no.done.error, true);
});

test("Day tier, Decision 21 (h): the database asking first rolls the tick back and shows the warning, not a refusal", () => {
  const line = "This class has 1 booking and is past its flex cut-off. Switching it to flex cancels it now.";
  const { flying, done } = flip(true, false, dayTierOutcome({ ok: false, confirm: true, message: line }));
  assert.equal(flying.shown, false);
  assert.equal(done.shown, true, "nothing has changed: still core");
  assert.equal(done.confirm, line, "the warning is up");
  assert.equal(done.error, false);
  assert.equal(done.message, null);
  // "Keep as core" closes the warning and changes nothing.
  assert.deepEqual(switchDismiss(done), { ...done, confirm: null });
  // "Switch and cancel" is a second, confirmed change.
  const again = switchSettle(switchBegin(done, false),
    dayTierOutcome({ ok: true, message: "Switched to flex and cancelled. The coach is paid nothing for it." }));
  assert.equal(again.shown, false);
  assert.equal(again.confirm, null);
  assert.match(again.message, /^Switched to flex and cancelled/);
});

test("Creator session: ticks at once with the campaign; a refusal unticks it and says why", () => {
  const ok = flip(null, "camp-1", creatorOutcome(creatorSwitchOutcome({ ok: true, creator_campaign_id: "camp-1" }, true)));
  assert.equal(ok.flying.shown, "camp-1");
  assert.equal(ok.done.saved, "camp-1");
  assert.equal(ok.done.message, "This class is now a creator session.");
  const no = flip(null, "camp-1", creatorOutcome({ ok: false, message: "This class has bookings. A creator session must start empty." }));
  assert.equal(no.done.shown, null, "rolled back");
  assert.equal(no.done.error, true);
  assert.equal(no.done.message, "This class has bookings. A creator session must start empty.");
});

test("Creator session, Decision 134 (k): the switch-off warning still comes first", () => {
  const asked = creatorSwitchOutcome({ ok: false, reason: "confirm_cancel" }, false);
  const { flying, done } = flip("camp-1", null, creatorOutcome(asked));
  assert.equal(flying.shown, null);
  assert.equal(done.shown, "camp-1", "still a creator session: nothing changed");
  assert.equal(done.confirm, SWITCH_OFF_WARNING);
  assert.equal(done.error, false);
  const confirmed = switchSettle(switchBegin(done, null),
    creatorOutcome(creatorSwitchOutcome({ ok: true, decided: "cancelled" }, false)));
  assert.equal(confirmed.shown, null);
  assert.match(confirmed.message, /so it is cancelled\.$/);
});

test("Open to first-timers: the tick, the untick and Follow studio rules show at once", () => {
  const closed = { override: null, effectiveOpen: false, rulesOpen: false, reason: "core_only" };
  assert.deepEqual(freeFirstOptimistic(closed, "open"),
    { override: "open", effectiveOpen: true, rulesOpen: false, reason: "core_only" });
  const open = { override: null, effectiveOpen: true, rulesOpen: true, reason: null };
  assert.deepEqual(freeFirstOptimistic(open, "closed"),
    { override: "closed", effectiveOpen: false, rulesOpen: true, reason: null });
  const overridden = { override: "open", effectiveOpen: true, rulesOpen: false, reason: "series" };
  assert.deepEqual(freeFirstOptimistic(overridden, null),
    { override: null, effectiveOpen: false, rulesOpen: false, reason: "series" });
});

test("Open to first-timers: kept as the server says, or rolled back with the refusal", () => {
  const before = { override: null, effectiveOpen: false, rulesOpen: false, reason: "core_only" };
  const next = freeFirstOptimistic(before, "open");
  const ok = flip(before, next,
    freeFirstOutcome({ ok: true, effectiveOpen: true, override: "open", why: "override", reason: null }, before));
  assert.deepEqual(ok.flying.shown, next);
  assert.deepEqual(ok.done.saved, { override: "open", effectiveOpen: true, rulesOpen: false, reason: "core_only" });
  const no = flip(before, next, freeFirstOutcome({ ok: false, message: "This class has already started." }, before));
  assert.deepEqual(no.done.shown, before, "rolled back");
  assert.equal(no.done.message, "This class has already started.");
  assert.equal(no.done.error, true);
  // The same result the card used to compute from the server's answer.
  const cleared = freeFirstOutcome({ ok: true, effectiveOpen: true, override: null, why: "rules", reason: null },
    { override: "closed", effectiveOpen: false, rulesOpen: false, reason: null });
  assert.deepEqual(cleared.value, { override: null, effectiveOpen: true, rulesOpen: true, reason: null });
});

// --- no double submit, and the edges ---------------------------------------------

test("a second change while one is in flight is ignored", () => {
  const flying = switchBegin(switchInit(false), true);
  assert.equal(switchBegin(flying, false), flying, "the same state back: nothing was started");
  assert.equal(flying.shown, true);
});

test("an answer with nothing in flight changes nothing", () => {
  const s = switchInit(true);
  assert.equal(switchSettle(s, { kind: "refused", message: "x" }), s);
});

test("a lost answer (the call threw, or came back empty) rolls back with a plain sentence", () => {
  const { done } = flip(true, false, undefined);
  assert.equal(done.shown, true);
  assert.equal(done.message, REFUSED);
  assert.equal(REFUSED, "That could not be done.");
  assert.equal(visibilityOutcome(null).message, REFUSED);
  assert.equal(alwaysRunsOutcome(null).kind, "refused");
  assert.equal(dayTierOutcome(null).kind, "refused");
  assert.equal(creatorOutcome(null).kind, "refused");
});

test("a new tick clears the last message and warning", () => {
  const refused = flip(true, false, { kind: "refused", message: "No." }).done;
  const again = switchBegin(refused, false);
  assert.equal(again.message, null);
  assert.equal(again.error, false);
});

// --- the cards use the rule, keep their confirm steps, and refresh once ----------

test("every popup switch goes through the one hook", () => {
  for (const f of ["components/schedule/visibility.tsx", "components/schedule/free-first.tsx",
                   "components/schedule/creator-session.tsx"]) {
    assert.match(src(f), /usePopupSwitch</, f);
  }
  const panel = src("components/schedule/block-panel.tsx");
  assert.equal((panel.match(/usePopupSwitch</g) ?? []).length, 2, "Runs regardless and the day tier");
  const hook = src("components/schedule/use-popup-switch.ts");
  assert.match(hook, /if \(ref\.current\.pending\) return;/, "the hook refuses a second change in flight");
  assert.match(hook, /switchBegin\(/);
  assert.match(hook, /switchSettle\(/);
});

test("the core warning on Visible to members still comes before anything is sent", () => {
  const s = src("components/schedule/visibility.tsx");
  const warn = s.indexOf('window.confirm("This class is core. It will still run and pay the instructor even if nobody books.")');
  const send = s.indexOf("sw.run(");
  assert.ok(warn > 0, "the warning is there, word for word");
  assert.ok(send > warn, "and it is asked before the change is sent");
  assert.match(s, /if \(!next && isCore &&/);
});

test("the 134 (k) and 21 (h) warnings keep both of their buttons", () => {
  const c = src("components/schedule/creator-session.tsx");
  assert.match(c, /\{warn && \(/);
  assert.match(c, /onClick=\{\(\) => flip\(false, true\)\}/, "Cancel the class confirms");
  assert.match(c, /SWITCH_OFF_CONFIRM_LABEL/);
  assert.match(c, /SWITCH_OFF_KEEP_LABEL/);
  const p = src("components/schedule/block-panel.tsx");
  assert.match(p, /\{confirm && \(/);
  assert.match(p, /Keep as core/);
  assert.match(p, /onClick=\{\(\) => set\("flex", true\)\}/, "Switch and cancel confirms");
  assert.match(p, /if \(confirmCancel\) fd\.set\("confirm_cancel", "1"\);/);
});

test("the 42 (c) type change still asks before changing a class with bookings", () => {
  const s = src("components/schedule/class-type.tsx");
  assert.match(s, /else if \(r\.needsConfirm\) \{\s*setAsk\(/);
  assert.match(s, /data-testid="class-type-confirm"/);
  assert.match(s, /onClick=\{\(\) => go\(true\)\}/);
  assert.match(s, /typeConfirmLine\(ask\.booked, ask\.className\)/);
});

test("one refresh, not two: no popup switch asks the router for a second render", () => {
  for (const f of ["components/schedule/visibility.tsx", "components/schedule/free-first.tsx",
                   "components/schedule/creator-session.tsx", "components/schedule/class-type.tsx",
                   "components/schedule/use-popup-switch.ts"]) {
    assert.doesNotMatch(src(f), /router\.refresh\(|useRouter/, f);
  }
  assert.doesNotMatch(src("components/schedule/block-panel.tsx"), /router\.refresh\(|useRouter/);
  const cal = src("app/staff/schedule/calendar.tsx");
  const from = cal.indexOf("onFreeFirstChange={(s) => {");
  const to = cal.indexOf("{notice && (", from);
  assert.ok(from > 0 && to > from);
  const handlers = cal.slice(from, to);
  assert.match(handlers, /onVisibilityChange=\{/);
  assert.match(handlers, /onTierChange=\{/);
  assert.doesNotMatch(handlers, /router\.refresh\(/, "the switch handlers only patch the one class");
});

test("and the one refresh is still there: each switch's action revalidates the Schedule", () => {
  const roster = src("app/staff/roster/actions.ts");
  for (const fn of ["setFreeFirstOverride", "setVisibility", "setAlwaysRuns", "setDayTier"]) {
    const at = roster.indexOf(`export async function ${fn}(`);
    assert.ok(at > 0, fn);
    const body = roster.slice(at, roster.indexOf("\nexport ", at + 10));
    assert.match(body, /revalidatePath\("\/schedule"\)/, fn);
  }
  const creators = src("app/staff/creators/actions.ts");
  const at = creators.indexOf("export async function setCreatorSession(");
  assert.match(creators.slice(at, creators.indexOf("\n}\n", at)), /revalidatePath\("\/schedule"\)/);
  assert.match(src("app/staff/schedule/type-actions.ts"), /revalidatePath\("\/schedule"\)/);
});

test("a switch changes only that class in the page's data", () => {
  const cal = src("app/staff/schedule/calendar.tsx");
  const from = cal.indexOf("onFreeFirstChange={(s) => {");
  const handlers = cal.slice(from, cal.indexOf("{notice && (", from));
  const patches = handlers.match(/setEvents\(\(prev\) => prev\.map\(\(e\) =>?[^;]*?e\.id [!=]== selected\.id/gs) ?? [];
  assert.equal(patches.length, 3, "first-timers, visibility and tier each patch by id");
});
