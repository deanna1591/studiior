// Decision 134 (b): a creator's status, derived and never stored. This mirrors
// creator_progress_run in SQL exactly (same precedence, same studio-day
// arithmetic); test/creator-status.test.mjs runs both against the same
// fixtures. Also: the creator page's status line, the staff labels, the
// Instagram link rule and the CSV export.

/** The fourteen statuses, in the order the staff filter lists them. */
export const STATUSES = [
  "imported", "invited", "signed_in", "booked", "attended", "no_show",
  "post_due", "posted", "insights_due", "insights_in",
  "overdue_post", "overdue_insights", "not_selected", "withdrawn",
];

export const STATUS_LABEL = {
  imported: "Imported",
  invited: "Invited",
  signed_in: "Signed in",
  booked: "Booked",
  attended: "Attended",
  no_show: "No-show",
  post_due: "Post due",
  posted: "Posted",
  insights_due: "Insights due",
  insights_in: "Insights in",
  overdue_post: "Post overdue",
  overdue_insights: "Insights overdue",
  not_selected: "Not selected",
  withdrawn: "Withdrawn",
};

/** Chip tone per status for the staff table: "late" reads coral, "done" the accent. */
export const STATUS_TONE = {
  overdue_post: "late", overdue_insights: "late", no_show: "late",
  insights_in: "done", posted: "done",
};

/** YYYY-MM-DD plus n days. */
export function addDays(ymd, n) {
  const [y, m, d] = String(ymd).split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
}

/** The studio-local date of an instant, YYYY-MM-DD. */
export function studioDay(iso, timeZone) {
  return new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" })
    .format(new Date(iso));
}

/** The selection day of the round a session day belongs to: selection_day of the next month. */
export function selectionDate(sessionDay, selectionDayOfMonth = 5) {
  const [y, m] = String(sessionDay).split("-").map(Number);
  return new Date(Date.UTC(y, m, Number(selectionDayOfMonth ?? 5))).toISOString().slice(0, 10);
}

/**
 * The derived progress, the same shape creator_progress_run returns.
 * Input: { decision, attended_at (the latest attended creator session's start),
 *          post_submitted_at, insights_submitted_at, live (a booked, pending or
 *          waitlisted creator booking), missed (no_show or late_cancelled),
 *          signed_in, invited, posting_days, insights_days, selection_day },
 *        now (an instant), timeZone.
 */
export function creatorProgress(a, now, timeZone) {
  const today = studioDay(now, timeZone);
  let session = null, post_due = null, post_day = null, insights_due = null, selection = null;
  if (a.attended_at) {
    session = studioDay(a.attended_at, timeZone);
    selection = selectionDate(session, a.selection_day ?? 5);
    post_due = addDays(session, Number(a.posting_days ?? 7));
    if (a.post_submitted_at) {
      post_day = studioDay(a.post_submitted_at, timeZone);
      insights_due = addDays(post_day, Number(a.insights_days ?? 7));
    }
  }
  let status;
  if (a.decision === "withdrawn") status = "withdrawn";
  else if (a.decision === "not_selected") status = "not_selected";
  else if (session) {
    if (a.insights_submitted_at) status = "insights_in";
    else if (a.post_submitted_at) {
      status = today > insights_due ? "overdue_insights" : today === post_day ? "posted" : "insights_due";
    } else if (today > post_due) status = "overdue_post";
    else if (today > session) status = "post_due";
    else status = "attended";
  } else if (a.live) status = "booked";
  else if (a.missed) status = "no_show";
  else if (a.signed_in) status = "signed_in";
  else if (a.invited) status = "invited";
  else status = "imported";
  return {
    status, today, session_day: session, post_due, post_day, insights_due,
    selection_date: selection, locked: !!selection && today >= selection,
  };
}

const DAY_FMT = (ymd, opts) => {
  const [y, m, d] = String(ymd).split("-").map(Number);
  return new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", ...opts }).format(new Date(Date.UTC(y, m - 1, d)));
};
/** "Sat 19 Dec". */
export function shortDay(ymd) {
  return DAY_FMT(ymd, { weekday: "short", day: "numeric", month: "short" }).replace(",", "");
}
/** "5 Jan". */
export function dayShortMonth(ymd) {
  return DAY_FMT(ymd, { day: "numeric", month: "short" });
}
/** "December". */
export function longMonth(ymd) {
  return DAY_FMT(ymd, { month: "long" });
}
/** "5 January". */
export function dayLongMonth(ymd) {
  return DAY_FMT(ymd, { day: "numeric", month: "long" });
}

/** The creator page's one line at the top, from the progress. */
export function statusLine(p) {
  switch (p?.status) {
    case "booked": return "Your session is booked";
    case "no_show": return "Your session was missed";
    case "attended":
    case "post_due": return `Post due ${shortDay(p.post_due)}`;
    case "overdue_post": return `Post overdue since ${shortDay(p.post_due)}`;
    case "posted":
    case "insights_due": return `Insights due ${shortDay(p.insights_due)}`;
    case "overdue_insights": return `Insights overdue since ${shortDay(p.insights_due)}`;
    case "insights_in": return `Insights in. Winners are chosen on ${dayShortMonth(p.selection_date)}.`;
    case "not_selected": return "Thank you for taking part.";
    case "withdrawn": return "You have withdrawn from Creator Collab.";
    default: return "Book your session";
  }
}

/** "Submissions for December closed on 5 January." once the round is locked. */
export function closedLine(p) {
  if (!p?.locked || !p.session_day) return null;
  return `Submissions for ${longMonth(p.session_day)} closed on ${dayLongMonth(p.selection_date)}.`;
}

/**
 * Decision 134 (b): an instagram.com reel (/reel/, /reels/) or post (/p/)
 * link, with or without www or https. The same rule as creator_link_ok.
 */
export const INSTAGRAM_LINK = /^(https?:\/\/)?(www\.)?instagram\.com\/(reels?|p)\/[A-Za-z0-9_-]+\/?([?#].*)?$/i;
export function instagramLinkOk(url) {
  return INSTAGRAM_LINK.test(String(url ?? "").trim());
}
export const BAD_LINK = "That doesn't look like an Instagram link.";

/** The deliverables on a campaign's list, as the creator page labels them. */
export const DELIVERABLE_LABEL = { reel: "Reel link", feed_post: "Feed post link", story: "Story screenshot" };

const csvCell = (v) => {
  const s = v == null ? "" : String(v);
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};
export const CSV_HEADERS = [
  "Name", "Email", "Instagram", "Followers", "Status", "Session date",
  "Reel link", "Feed post link", "Story", "Insights screenshots",
  "Views", "Reach", "Likes", "Saves", "Shares", "Post submitted", "Insights submitted",
];
/** The applicant table as filtered, one row per applicant. Times as studio-local dates. */
export function creatorCsv(rows, timeZone) {
  const day = (iso) => (iso ? studioDay(iso, timeZone) : "");
  const lines = [CSV_HEADERS.map(csvCell).join(",")];
  for (const r of rows) {
    const post = r.deliverables?.post ?? null;
    const ins = r.deliverables?.insights ?? null;
    const story = (post?.uploads ?? []).some((u) => u.kind === "story");
    const shots = (ins?.uploads ?? []).length;
    lines.push([
      r.name, r.email, r.instagram_handle, r.follower_count, STATUS_LABEL[r.status] ?? r.status,
      day(r.session_starts_at), post?.reel_url, post?.post_url, story ? "yes" : "no", shots,
      ins?.views, ins?.reach, ins?.likes, ins?.saves, ins?.shares,
      day(post?.first_submitted_at), day(ins?.first_submitted_at),
    ].map(csvCell).join(","));
  }
  return lines.join("\r\n") + "\r\n";
}
