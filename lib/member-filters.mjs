// Decision 105 (a): the filters a dashboard or banner link can pass to
// /members, their labels, and the chip the Members page shows while one is on.
// members_list (SQL) owns the rule for each; this file only names them.

/** Every link filter and its chip label. band:{band} comes from /members?band=. */
export const LINK_FILTER_LABEL = {
  can_book: "Can book now",
  attended_30d: "Came in the last 30 days",
  joined_month: "Joined this month",
  payment_failed: "Failed payment",
  payment: "Failed payment",
  past_due: "Past due",
  never_invited: "Never invited",
  "band:healthy": "Healthy",
  "band:new": "New",
  "band:drifting": "Drifting",
  "band:at_risk": "At risk",
  "band:insufficient_history": "Not enough history",
};

export const UNKNOWN_FILTER = "Unknown filter";

/**
 * Filters the page applies itself over members_list's All rows (no SQL arm).
 * plan:{plan} comes from /members?plan=. Decision 105 (a) note: fee waived.
 */
export const APP_FILTER_LABEL = {
  "plan:fee_waived": "Fee waived",
};

/** The fee-waived rule over All rows: waived, not a test account. */
export function feeWaivedRows(rows, testIds) {
  const tests = new Set(testIds ?? []);
  return (rows ?? []).filter((r) => r.reservation_fee_waived === true && !tests.has(r.id));
}

/** The filter the page asks for: ?band=x reads as band:x and ?plan=x as plan:x when no filter is given. */
export function filterFromParams(params) {
  const f = params?.filter == null ? "" : String(params.filter).trim();
  if (f) return f;
  const b = params?.band == null ? "" : String(params.band).trim();
  if (b) return `band:${b}`;
  const p = params?.plan == null ? "" : String(params.plan).trim();
  return p ? `plan:${p}` : "all";
}

/**
 * The chip above the list, or null when no link filter is on.
 * Input: the filter asked for, whether members_list knew it, and its total.
 * A link filter shows its label and the row count; an unknown value shows
 * "Unknown filter" with no count (the list is everyone).
 */
export function filterChip(filter, filterKnown, total) {
  if (filterKnown === false) return { label: UNKNOWN_FILTER, count: null, unknown: true };
  const label = LINK_FILTER_LABEL[filter] ?? APP_FILTER_LABEL[filter];
  if (!label) return null;
  return { label, count: Number(total ?? 0), unknown: false };
}
