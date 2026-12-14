// Decision 134 (l) part 13 (Step 69b): Remind opens a preview first.
// Pure helpers shared by the round page, the Creators page and the preview.

export const TEMPLATE_LABEL = {
  creator_post_reminder: "Post reminder",
  creator_insights_reminder: "Insights reminder",
  creator_fix_requested: "Fix request",
};

export const SKIP_LABEL = {
  already_today: "Already reminded today",
  nothing_owed: "Owes nothing",
  switched_off: "Has this email switched off",
};

/** The creators in a round who owe something, in the round's order. */
export function owingInRound(roundRows, state) {
  const by = new Map((state?.rows ?? []).map((x) => [x.id, x]));
  return (roundRows ?? [])
    .filter((r) => by.get(r.id)?.owes)
    .map((r) => ({ ...by.get(r.id), id: r.id, name: r.name }));
}

/** Tick all who owe: every owing row, nobody else. */
export function tickAllWhoOwe(rows) {
  return new Set((rows ?? []).filter((r) => r.owes).map((r) => r.id));
}

export const remindSelectedLabel = (n) => `Remind selected (${n})`;
export const sendLabel = (n) => `Send ${n} ${n === 1 ? "reminder" : "reminders"}`;

/** "Due Sun 13 Dec" (or "Was due" once passed), in the studio's day. */
export function dueLine(row, timeZone) {
  if (!row?.due_date) return null;
  const d = new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", weekday: "short", day: "numeric", month: "short" })
    .format(new Date(`${String(row.due_date).slice(0, 10)}T00:00:00Z`));
  return `${/overdue/.test(row.label ?? "") ? "Was due" : "Due"} ${d}`;
}

/** Who gets which reminder, and who is skipped and why. */
export function previewSummary(preview) {
  const rows = preview?.rows ?? [];
  const send = rows.filter((r) => !r.skip);
  return {
    send,
    sendIds: send.map((r) => r.id),
    skipped: rows.filter((r) => r.skip).map((r) => ({ ...r, why: SKIP_LABEL[r.skip] ?? r.skip })),
    byTemplate: Object.entries(send.reduce((m, r) => ({ ...m, [r.template_key]: [...(m[r.template_key] ?? []), r.first_name] }), {}))
      .map(([key, names]) => ({ key, label: TEMPLATE_LABEL[key] ?? key, names })),
  };
}

/** Previous and next, kept inside the list. */
export const step = (i, d, n) => (n <= 0 ? 0 : Math.min(n - 1, Math.max(0, i + d)));

export const templateHref = (key) => `/settings/templates/${key}`;
