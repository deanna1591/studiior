// Decision 134 (b): a creator's status, derived and never stored. This mirrors
// creator_progress_run in SQL exactly (same precedence, same studio-day
// arithmetic); test/creator-status.test.mjs runs both against the same
// fixtures. Also: the creator page's status line, the staff labels, the
// Instagram link rule and the CSV export.

/** The statuses, in the order the staff filter lists them (Decision 134 (c) adds the five winner ones). */
export const STATUSES = [
  "imported", "invited", "signed_in", "booked", "attended", "late_cancelled", "no_show",
  "post_due", "posted", "insights_due", "insights_in",
  "overdue_post", "overdue_insights",
  "winner", "winner_reel_due", "winner_reel_in", "winner_overdue", "prize_ended",
  "not_selected", "withdrawn",
];

export const STATUS_LABEL = {
  imported: "Imported",
  invited: "Invited",
  signed_in: "Signed in",
  booked: "Booked",
  attended: "Attended",
  late_cancelled: "Late cancel",
  no_show: "No-show",
  post_due: "Post due",
  posted: "Posted",
  insights_due: "Insights due",
  insights_in: "Insights in",
  overdue_post: "Post overdue",
  overdue_insights: "Insights overdue",
  winner: "Winner",
  winner_reel_due: "Winner, Reel due",
  winner_reel_in: "Winner, Reels in",
  winner_overdue: "Winner, Reel overdue",
  prize_ended: "Prize ended",
  not_selected: "Not selected",
  withdrawn: "Withdrawn",
};

/** Chip tone per status for the staff table: "late" reads coral, "done" the accent. */
export const STATUS_TONE = {
  overdue_post: "late", overdue_insights: "late", late_cancelled: "late", no_show: "late", winner_overdue: "late",
  insights_in: "done", posted: "done", winner: "done", winner_reel_in: "done",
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

/** "2026-12-19" -> "2026-12-01". */
export function monthOf(ymd) {
  return `${String(ymd).slice(0, 7)}-01`;
}
/** The first of the month n months on. */
export function addMonths(month, n) {
  const [y, m] = String(month).split("-").map(Number);
  return new Date(Date.UTC(y, m - 1 + n, 1)).toISOString().slice(0, 10);
}

/**
 * Decision 134 (c): the round a creator is in, as creator_round_of_run. A
 * winner's round; else the carried-over round; else the month of the attended
 * session. An undecided creator rolls past closed rounds to the next open one.
 */
export function roundOf(a, closedRounds = []) {
  if (a.decision === "winner") return a.decision_round ?? null;
  let r = a.round_override ?? (a.session_day ? monthOf(a.session_day) : null);
  if (!r) return null;
  if (a.decision == null) {
    const closed = new Set(closedRounds);
    for (let i = 0; i < 120 && closed.has(r); i++) r = addMonths(r, 1);
  }
  return r;
}

/**
 * Decision 134 (c): a winner's status, as creator_prize_run. prize: { used_up,
 * withdrawn } or null; visits: [{ due_on, reel_in }]. Used up with every Reel
 * in or past its due day (or withdrawn) is prize_ended.
 */
export function prizeStatus(prize, visits, today) {
  const open = visits.filter((v) => !v.reel_in && today <= v.due_on).length;
  const over = visits.filter((v) => !v.reel_in && today > v.due_on).length;
  if (prize?.withdrawn) return "prize_ended";
  if (prize?.used_up && open === 0) return "prize_ended";
  if (over > 0) return "winner_overdue";
  if (open > 0) return "winner_reel_due";
  if (visits.length > 0) return "winner_reel_in";
  return "winner";
}

/**
 * The derived progress, the same shape creator_progress_run returns.
 * Input: { decision, attended_at (the latest attended creator session's start),
 *          post_submitted_at, insights_submitted_at, live (a booked, pending or
 *          waitlisted creator booking), missed (no_show or late_cancelled),
 *          no_show (a no_show creator booking; Decision 134 (j) reads it apart),
 *          signed_in, invited, posting_days, insights_days, selection_day },
 *        now (an instant), timeZone.
 */
export function creatorProgress(a, now, timeZone) {
  const today = studioDay(now, timeZone);
  let session = null, post_due = null, post_day = null, insights_due = null, selection = null, round = null;
  if (a.attended_at) {
    session = studioDay(a.attended_at, timeZone);
    // Decision 134 (c): the round follows a carry-over (and a winner's round).
    round = roundOf({ ...a, session_day: session }, a.closed_rounds ?? []) ?? monthOf(session);
    selection = selectionDate(round, a.selection_day ?? 5);
    post_due = addDays(session, Number(a.posting_days ?? 7));
    if (a.post_submitted_at) {
      post_day = studioDay(a.post_submitted_at, timeZone);
      insights_due = addDays(post_day, Number(a.insights_days ?? 7));
    }
  }
  let status;
  if (a.decision === "withdrawn") status = "withdrawn";
  else if (a.decision === "not_selected") status = "not_selected";
  else if (a.decision === "winner") status = prizeStatus(a.prize ?? null, a.visits ?? [], today);
  else if (session) {
    if (a.insights_submitted_at) status = "insights_in";
    else if (a.post_submitted_at) {
      status = today > insights_due ? "overdue_insights" : today === post_day ? "posted" : "insights_due";
    } else if (today > post_due) status = "overdue_post";
    else if (today > session) status = "post_due";
    else status = "attended";
  } else if (a.live) status = "booked";
  // Decision 134 (j): a no-show and a late cancel read apart; no-show wins.
  else if (a.no_show) status = "no_show";
  else if (a.missed) status = "late_cancelled";
  else if (a.signed_in) status = "signed_in";
  else if (a.invited) status = "invited";
  else status = "imported";
  return {
    status, today, session_day: session, post_due, post_day, insights_due,
    selection_date: selection, locked: !!selection && today >= selection, round,
    carried_from: a.decision == null && a.round_override && a.round_override === round ? a.round_override_from ?? null : null,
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

/** The next Reel due among a winner's visits, YYYY-MM-DD, or null. */
export function nextReelDue(visits, today) {
  const due = (visits ?? []).filter((v) => !v.reel_url && today <= v.due_on).map((v) => v.due_on).sort();
  return due[0] ?? null;
}

/** Decision 134 (c): "You're in the running for January. Winners are chosen on 5 February." */
export function runningLine(p) {
  if (!p?.carried_from || !p.round || !p.selection_date) return null;
  return `You're in the running for ${longMonth(p.round)}. Winners are chosen on ${dayLongMonth(p.selection_date)}.`;
}

/** The creator page's one line at the top, from the progress. */
export function statusLine(p) {
  switch (p?.status) {
    case "winner": return p.round ? `You're one of our ${longMonth(p.round)} creators!` : "You're one of our creators!";
    case "winner_reel_due": {
      const d = nextReelDue(p.visits, p.today);
      return d ? `Reel due ${shortDay(d)}` : "A Reel is due";
    }
    case "winner_overdue": return "A Reel is overdue";
    case "winner_reel_in": return "Your Reels are in. Thank you!";
    case "prize_ended": return "Your prize has ended. Thank you for being one of our creators!";
  }
  const running = runningLine(p);
  if (running) return running;
  switch (p?.status) {
    case "booked": return "Your session is booked";
    // Decision 134 (j): both use the free class.
    case "late_cancelled":
    case "no_show": return "Free class used";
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
  if (String(p.status ?? "").startsWith("winner") || p.status === "prize_ended") return null;
  return `Submissions for ${longMonth(p.round ?? p.session_day)} closed on ${dayLongMonth(p.selection_date)}.`;
}

/**
 * Decision 134 (b): an instagram.com reel (/reel/, /reels/) or post (/p/)
 * link, with or without www or https. Decision 134 (i): or a tiktok.com video
 * link (tiktok.com/@user/video/{id}, with or without www or m) or a share link
 * (vt.tiktok.com/{code}, tiktok.com/t/{code}). The same rule as
 * creator_link_ok, built from the same four parts in the same order.
 */
export const CREATOR_LINK_PARTS = [
  "(www\\.)?instagram\\.com/(reels?|p)/[A-Za-z0-9_-]+",
  "((www|m)\\.)?tiktok\\.com/@[A-Za-z0-9_.]+/video/[0-9]+",
  "vt\\.tiktok\\.com/[A-Za-z0-9]+",
  "((www|m)\\.)?tiktok\\.com/t/[A-Za-z0-9]+",
];
export const CREATOR_LINK = new RegExp(`^(https?://)?(${CREATOR_LINK_PARTS.join("|")})/?([?#].*)?$`, "i");
export function creatorLinkOk(url) {
  return CREATOR_LINK.test(String(url ?? "").trim());
}
export const BAD_LINK = "That doesn't look like an Instagram or TikTok link.";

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

/**
 * Decision 134 (c): the leaderboard order, as creator_leaderboard. Lists in
 * order winner, eligible, not_eligible, moved_on; within a list not scored
 * yet first, then score, reach, views (highest first), then the earliest post.
 */
const LIST_ORDER = { winner: 0, eligible: 1, not_eligible: 2, moved_on: 3 };
export function compareLeaderboard(a, b) {
  const desc = (x, y) => (x == null && y == null ? 0 : x == null ? 1 : y == null ? -1 : y - x);
  return (LIST_ORDER[a.list] ?? 9) - (LIST_ORDER[b.list] ?? 9)
    || (a.score == null ? 0 : 1) - (b.score == null ? 0 : 1)
    || desc(a.score, b.score) || desc(a.reach, b.reach) || desc(a.views, b.views)
    || (a.first_submitted_at == null ? 1 : 0) - (b.first_submitted_at == null ? 1 : 0)
    || String(a.first_submitted_at ?? "").localeCompare(String(b.first_submitted_at ?? ""))
    || String(a.name ?? "").toLowerCase().localeCompare(String(b.name ?? "").toLowerCase());
}
export function sortLeaderboard(rows) {
  return [...rows].sort(compareLeaderboard);
}

export const LIST_LABEL = { winner: "Winner", eligible: "Eligible", not_eligible: "Not eligible yet", moved_on: "Moved on" };
export const LEADERBOARD_HEADERS = [
  "List", "Name", "Instagram", "Status", "Score", "Note", "Reach", "Views", "Likes", "Saves", "Shares",
  "Reel link", "Feed post link", "First submitted",
];
/** The round's leaderboard as CSV, in leaderboard order. Dates studio-local. */
export function leaderboardCsv(rows, timeZone) {
  const day = (iso) => (iso ? studioDay(iso, timeZone) : "");
  const lines = [LEADERBOARD_HEADERS.map(csvCell).join(",")];
  for (const r of sortLeaderboard(rows)) {
    lines.push([
      LIST_LABEL[r.list] ?? r.list, r.name, r.instagram_handle, STATUS_LABEL[r.status] ?? r.status,
      r.score, r.note, r.reach, r.views, r.likes, r.saves, r.shares, r.reel_url, r.post_url, day(r.first_submitted_at),
    ].map(csvCell).join(","));
  }
  return lines.join("\r\n") + "\r\n";
}
