// Decision 122 — a member's classes across every live plan.
//
// The ORDER is decided in SQL by member_live_plans (it mirrors book_class's own
// priority, soonest expiry first, no expiry last, then oldest), which hands each
// row its `position` and marks the one the next booking uses as `used_first`.
// This helper does not reorder by any rule of its own: it sorts by that position
// and works out the words and the total, so the Home tile, its sheet, My plan,
// Account and the staff profile all say the same thing.
//
// A plain .mjs so `node --test` (test/plan-breakdown.test.mjs) reaches it.

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/**
 * "4 Dec", or "28 Jan 2027" when the year is not this year. A DATE has no
 * timezone, so it is read as written, never through a zone (CLAUDE.md: a date
 * parsed in a zone west of Greenwich renders the day before).
 */
export function shortDate(iso, todayIso) {
  if (!iso) return "";
  const [y, m, d] = String(iso).slice(0, 10).split("-").map(Number);
  const thisYear = todayIso ? Number(String(todayIso).slice(0, 4)) : y;
  return `${d} ${MONTHS[m - 1]}${y !== thisYear ? ` ${y}` : ""}`;
}

/** The second line of a row: when it ends, renews, or that it is paused. */
export function planDateLabel(row, todayIso) {
  if (row.frozen) {
    // Decision 124: "until" names the day they are back, the day after the last
    // frozen day (freeze_end is inclusive, as membership_frozen_now reads it).
    if (!row.freeze_end) return "Frozen";
    const [y, m, d] = String(row.freeze_end).slice(0, 10).split("-").map(Number);
    const back = new Date(Date.UTC(y, m - 1, d + 1)).toISOString().slice(0, 10);
    return `Frozen until ${shortDate(back, todayIso)}`;
  }
  if (row.plan_type === "recurring") {
    if (row.renews_on) return `Renews ${shortDate(row.renews_on, todayIso)}`;
    if (row.expires_on) return `Use by ${shortDate(row.expires_on, todayIso)}`;
    return "No expiry";
  }
  if (row.expires_on) return `Use by ${shortDate(row.expires_on, todayIso)}`;
  return "No expiry";
}

/** "Unlimited", "1 class", "10 classes". */
export function planClassesLabel(row) {
  if (row.unlimited) return "Unlimited";
  const n = Math.max(0, Number(row.credits_remaining ?? 0));
  return `${n} ${n === 1 ? "class" : "classes"}`;
}

/**
 * Rows in member_live_plans order, with their labels, and the total across the
 * live plans that count: a frozen plan is listed but not totalled; any counted
 * unlimited plan makes the whole total "Unlimited".
 */
/**
 * Audit wording fixes, 7 Dec (5): the breakdown with some plans left out (a
 * creator campaign's tryout and prize on Home's Classes left), totals redone.
 */
export function withoutPlans(breakdown, planIds, todayIso) {
  const drop = new Set(planIds ?? []);
  if (drop.size === 0) return breakdown;
  return planBreakdown(breakdown.rows.filter((r) => !drop.has(r.plan_id)), todayIso);
}

export function planBreakdown(rows, todayIso) {
  const sorted = [...(rows ?? [])].sort((a, b) => (a.position ?? 0) - (b.position ?? 0));
  let total = 0;
  let unlimited = false;
  const out = sorted.map((r) => {
    if (!r.frozen) {
      if (r.unlimited) unlimited = true;
      else total += Math.max(0, Number(r.credits_remaining ?? 0));
    }
    return {
      ...r,
      classesLabel: planClassesLabel(r),
      dateLabel: planDateLabel(r, todayIso),
      usedFirst: !!r.used_first,
    };
  });
  return {
    rows: out,
    total,
    unlimited,
    totalLabel: unlimited ? "Unlimited" : String(total),
    hasPlans: out.length > 0,
  };
}
