// Decisions 134 (l) and 134 (m): where a creator link opens, the login return,
// and the wording and token rules of "Remind" and "Email creators". Pure, so
// node tests run it (test/creator-open.test.mjs); the pages and actions call it.

/** The four places the creator page can open at. */
export const OPEN_VALUES = ["post", "insights", "fix", "sessions"];

/** A valid ?open value, or null. Anything else is ignored. */
export function openValue(v) {
  const s = Array.isArray(v) ? v[0] : v;
  return typeof s === "string" && OPEN_VALUES.includes(s) ? s : null;
}

/** The creator page, at a form or list when one is asked for. */
export function creatorPath(open) {
  const o = openValue(open);
  return o ? `/creator?open=${o}` : "/creator";
}

/** Where a signed-out visitor goes: the login, with the full return address. */
export function creatorLoginPath(open) {
  return `/login?next=${encodeURIComponent(creatorPath(open))}`;
}

/** The personal invite link's own path, keeping the place to open. */
export function creatorTokenPath(token, open) {
  const t = String(token ?? "").replace(/[^0-9a-f]/g, "").slice(0, 64);
  const o = openValue(open);
  return o ? `/creator/${t}?open=${o}` : `/creator/${t}`;
}

/** The block on the page an open value points at ("fix" is the post or the insights). */
export function openBlock(open, { postFix = false, insightsFix = false } = {}) {
  const o = openValue(open);
  if (o === "fix") return insightsFix && !postFix ? "insights" : "post";
  return o;
}

// ------------------------------------------------------------- reminders

export const REMIND_LABEL = "Remind";
export const REMIND_ALL_LABEL = "Remind all";
export const OWES_LABEL = { post: "Owes the post", insights: "Owes insights", fix: "Owes a fix" };

const creators = (n) => `${n} ${n === 1 ? "creator" : "creators"}`;

/** "Remind all" confirm line: who gets one, and who already had one today. */
export function remindAllConfirm(owing, alreadyToday) {
  const go = Math.max(0, (owing ?? 0) - (alreadyToday ?? 0));
  if ((owing ?? 0) === 0) return "Nobody owes anything right now.";
  const tail = alreadyToday > 0 ? ` ${alreadyToday} already reminded today.` : "";
  return go === 0 ? `Everyone who owes something was already reminded today.`
    : `Send a reminder to ${creators(go)}?${tail}`;
}

/** The toast after a reminder goes. */
export function remindToast(r) {
  const sent = r?.sent ?? 0;
  const already = r?.already_today ?? 0;
  const tail = already > 0 ? ` ${already} already reminded today.` : "";
  if (sent === 0) {
    if (already > 0) return `${already} already reminded today.`;
    if ((r?.switched_off ?? 0) > 0) return "That reminder email is switched off on the Templates page.";
    return "Nothing to remind: nothing is owed.";
  }
  return `Reminder sent to ${creators(sent)}.${tail}`;
}

/** "Last reminded 14 Dec", in the studio's time zone, or null. */
export function lastRemindedLine(iso, timeZone) {
  if (!iso) return null;
  const d = new Intl.DateTimeFormat("en-GB", { timeZone, day: "numeric", month: "short" }).format(new Date(iso));
  return `Last reminded ${d}`;
}

// ---------------------------------------------------------------- emails

export const AUDIENCES = [
  { key: "not_booked", label: "Haven't booked yet", hint: "Free class unused, no session coming up" },
  { key: "booked", label: "Booked, not yet attended", hint: "Has a creator session coming up" },
  { key: "owing", label: "Attended, owing a post or insights", hint: "Including a fix asked for" },
  { key: "everyone", label: "Everyone in the campaign", hint: "Not withdrawn or not selected" },
  { key: "ticked", label: "The creators ticked in the list", hint: "Exactly the ones you ticked" },
];
export const audienceLabel = (key) => AUDIENCES.find((a) => a.key === key)?.label ?? key;

export const MESSAGE_TOKENS = ["{first_name}", "{campaign_name}", "{month}", "{open_sessions}", "{seats_left}",
  "{creator_link}", "{post_link}", "{insights_link}", "{fix_link}", "{studio_name}"];

/** Tokens that need a month open for booking. */
export function needsOpenMonth(subject, body) {
  return /\{(month|open_sessions|seats_left)\}/.test(`${subject ?? ""} ${body ?? ""}`);
}

/**
 * {open_sessions} is one line per session. With none, the token goes and takes
 * its line with it: a paragraph that held only the token disappears, and a line
 * that held it inside a longer paragraph is removed.
 */
export function fillOpenSessions(body, sessions) {
  const src = String(body ?? "").replace(/\r\n/g, "\n");
  const list = (sessions ?? []).filter((s) => typeof s === "string" && s.trim());
  if (list.length) return src.split("{open_sessions}").join(list.join("\n"));
  const blocks = src.split(/\n{2,}/).map((b) =>
    b.split("\n").filter((l) => !l.includes("{open_sessions}")).join("\n"));
  return blocks.filter((b) => b.trim() !== "").join("\n\n");
}

/** Every token filled, for the preview only (the send fills per creator in the database). */
export function previewFill(text, vals) {
  let out = String(text ?? "");
  for (const [k, v] of Object.entries(vals ?? {})) out = out.split(`{${k}}`).join(String(v ?? ""));
  return out;
}

/** The confirm sheet's lines. */
export function confirmLines(a, { audience, push, month } = {}) {
  const n = a?.count ?? 0;
  // Step 69a: the sheet names the chosen month.
  const lines = [month ? `This will go to ${creators(n)} for ${month} sessions.` : `This will go to ${creators(n)}.`];
  if ((a?.unsubscribed ?? 0) > 0) lines.push(`${a.unsubscribed} unsubscribed and will be skipped.`);
  if ((a?.emailed_today ?? 0) > 0) lines.push(`${a.emailed_today} already had an email from you today and will be skipped.`);
  if (audience === "everyone" && (a?.free_used ?? 0) > 0) {
    lines.push(`${a.free_used} have already used their free class.`);
  }
  if (push) lines.push(`${a?.have_app ?? 0} have the app.`);
  return lines;
}

/** The toast after a send. */
export function sentToast(r) {
  const skipped = r?.skipped ?? 0;
  return `Sent to ${creators(r?.sent ?? 0)}.${skipped > 0 ? ` ${skipped} skipped.` : ""}`;
}

/**
 * Step 69a: the month a draft opens on. A saved month that is still offered
 * wins; otherwise the default (next month when open with seats, else this
 * month), which is the first choice the database offers after it.
 */
export function pickMonth(saved, months, fallback) {
  const list = (months ?? []).map((m) => m.month_start);
  if (saved && list.includes(saved)) return saved;
  if (fallback && list.includes(fallback)) return fallback;
  return list.length ? list[list.length - 1] : null;
}
