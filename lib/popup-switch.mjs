// Decision 126 (c): a switch in the staff class popup ticks at once, and rolls
// back if the server refuses. This is the whole rule, kept pure so it can be
// tested without a browser. A switch has:
//   shown    what the control shows now (the optimistic value while in flight)
//   saved    the last value the server confirmed
//   pending  a change is in flight (the control takes no second change)
//   message  the sentence under the control; error says whether it is a refusal
//   confirm  a warning the server sent back INSTEAD of changing anything; the
//            control is back on its saved value while the warning shows

export function switchInit(value) {
  return { shown: value, saved: value, pending: false, message: null, error: false, confirm: null };
}

/** The tick: shown at once. A second change while one is in flight is ignored. */
export function switchBegin(s, next) {
  if (s.pending) return s;
  return { ...s, shown: next, pending: true, message: null, error: false, confirm: null };
}

/** The server's answer: keep the tick, roll it back with the refusal, or roll it back and ask. */
export function switchSettle(s, outcome) {
  if (!s.pending) return s;
  const o = outcome ?? { kind: "refused" };
  if (o.kind === "ok") {
    const v = o.value === undefined ? s.shown : o.value;
    return { shown: v, saved: v, pending: false, message: o.message ?? null, error: false, confirm: null };
  }
  if (o.kind === "confirm") {
    return { ...s, shown: s.saved, pending: false, message: null, error: false, confirm: o.message };
  }
  return { ...s, shown: s.saved, pending: false, message: o.message ?? REFUSED, error: true, confirm: null };
}

/** "Keep it": the warning goes, nothing was changed. */
export function switchDismiss(s) {
  return { ...s, confirm: null };
}

export const REFUSED = "That could not be done.";

// --- each switch's server answer, as an outcome ------------------------------------

/** Visible to members (setVisibility). The switch's value is "visible". */
export function visibilityOutcome(res) {
  if (res && res.ok) return { kind: "ok", value: !res.hidden };
  return { kind: "refused", message: res?.message ?? REFUSED };
}

/** Runs regardless of bookings (setAlwaysRuns). */
export function alwaysRunsOutcome(res) {
  if (res && res.ok) return { kind: "ok", message: res.message };
  return { kind: "refused", message: res?.message ?? REFUSED };
}

/** Core today / Flex today (setDayTier). Decision 21 (h): the database may ask first. */
export function dayTierOutcome(res) {
  if (res && res.confirm) return { kind: "confirm", message: res.message };
  if (res && res.ok) return { kind: "ok", message: res.message };
  return { kind: "refused", message: res?.message ?? REFUSED };
}

/** Creator session (setCreatorSession). Decision 134 (k): the database may ask first. */
export function creatorOutcome(res) {
  if (res && res.confirm) return { kind: "confirm", message: res.message };
  if (res && res.ok) return { kind: "ok", message: res.message };
  return { kind: "refused", message: res?.message ?? REFUSED };
}

/** Open to first-timers (setFreeFirstOverride). The value is the card's whole state. */
export function freeFirstOutcome(res, before) {
  if (res && res.ok) {
    return { kind: "ok", value: {
      override: res.override, effectiveOpen: res.effectiveOpen,
      rulesOpen: res.why === "rules" ? res.effectiveOpen : before.rulesOpen, reason: before.reason } };
  }
  return { kind: "refused", message: res?.message ?? REFUSED };
}

/** What the first-timers card shows the moment it is ticked, unticked or cleared. */
export function freeFirstOptimistic(before, value) {
  if (value === null) return { ...before, override: null, effectiveOpen: before.rulesOpen };
  return { ...before, override: value, effectiveOpen: value === "open" };
}
