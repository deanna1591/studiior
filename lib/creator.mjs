// Decision 134 (Creator Collab, Build A): the pure parts, node-tested.
//   - the CSV import: parse, map columns, normalise the Instagram handle,
//     validate the email, keep the newest of duplicates, flag rows for review;
//   - the creator page's lines: the round state ("{Month} is full. {Next month}
//     opens {date}.") and the steps with their dates in the studio's time zone.
// Run: node --test test/creator.test.mjs

/** RFC 4180-ish CSV: quoted fields, doubled quotes, CRLF or LF, a BOM. */
export function parseCsvText(text) {
  const rows = [];
  let row = [];
  let field = "";
  let quoted = false;
  const src = String(text ?? "").replace(/^﻿/, "");
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (quoted) {
      if (c === '"') {
        if (src[i + 1] === '"') { field += '"'; i++; } else { quoted = false; }
      } else field += c;
      continue;
    }
    if (c === '"') { quoted = true; continue; }
    if (c === ",") { row.push(field); field = ""; continue; }
    if (c === "\r") continue;
    if (c === "\n") { row.push(field); rows.push(row); row = []; field = ""; continue; }
    field += c;
  }
  if (field !== "" || row.length > 0) { row.push(field); rows.push(row); }
  return rows.filter((r) => r.some((c) => c.trim() !== ""));
}

/** The fields an applicant row can take, with the header names that map to them. */
export const IMPORT_FIELDS = [
  { key: "applied_at", label: "Applied date", headers: ["date", "applied", "applied date", "submitted", "submitted at"] },
  { key: "name", label: "Name", headers: ["name", "full name"] },
  { key: "email", label: "Email", headers: ["email", "email address", "e-mail"] },
  { key: "instagram", label: "Instagram", headers: ["instagram", "instagram handle", "ig", "handle"] },
  { key: "follower_count", label: "Followers", headers: ["followers", "follower count"] },
  { key: "sample_link", label: "Sample link", headers: ["link", "sample", "sample link", "portfolio"] },
  { key: "collab_style", label: "Collab style", headers: ["type of collab", "collab style", "collab type"] },
  { key: "notes", label: "Pitch (notes)", headers: ["pitch", "notes", "message"] },
];

/** Columns we never import, said on the mapping screen. */
export const IGNORED_HEADERS = ["ip address", "ip"];

/** Header row to a mapping { field key: column index }, by name, case and spacing ignored. */
export function autoMap(headers) {
  const norm = (h) => String(h ?? "").trim().toLowerCase().replace(/\s+/g, " ");
  const hs = (headers ?? []).map(norm);
  const map = {};
  for (const f of IMPORT_FIELDS) {
    const i = hs.findIndex((h) => f.headers.includes(h));
    if (i >= 0) map[f.key] = i;
  }
  return map;
}

const HANDLE = /^[a-z0-9._]{1,30}$/;
// Instagram paths that are not a profile: a reel, post, story, IGTV, explore.
const NOT_PROFILE = new Set(["p", "reel", "reels", "stories", "tv", "explore", "s", "highlights", "direct"]);

/**
 * The Instagram column to "@handle". Accepts a profile URL (any host form,
 * query string and trailing slash dropped), "@name" or a bare name; lowercase.
 * A reel, post or story URL, any other site, or something that is not a
 * handle is flagged with a reason and not mapped.
 */
export function normaliseHandle(raw) {
  const v = String(raw ?? "").trim();
  if (!v) return { handle: null, flag: null };
  if (/^(https?:\/\/|www\.|instagram\.com|instagr\.am)/i.test(v) || v.includes("/")) {
    let url;
    try { url = new URL(/^https?:\/\//i.test(v) ? v : `https://${v}`); } catch { return { handle: null, flag: "Not an Instagram profile link" }; }
    const host = url.hostname.toLowerCase().replace(/^www\.|^m\./, "");
    if (host !== "instagram.com" && host !== "instagr.am") return { handle: null, flag: "Not an Instagram profile link" };
    const parts = url.pathname.split("/").filter(Boolean);
    if (parts.length === 0) return { handle: null, flag: "Not an Instagram profile link" };
    if (NOT_PROFILE.has(parts[0].toLowerCase())) return { handle: null, flag: "A reel or post link, not a profile" };
    const name = parts[0].toLowerCase();
    if (!HANDLE.test(name)) return { handle: null, flag: "Not an Instagram profile link" };
    return { handle: `@${name}`, flag: null };
  }
  const name = v.replace(/^@+/, "").toLowerCase();
  if (!HANDLE.test(name)) return { handle: null, flag: "Not an Instagram handle" };
  return { handle: `@${name}`, flag: null };
}

/**
 * Decision 134 (i): the chip the applicant row shows beside the Instagram cell
 * as given, in place of the red review note. "TikTok" when the cell is a link
 * whose host is tiktok.com or a subdomain of it; "Link" for any other link that
 * is not a clean instagram.com profile (a reel or post, a bio-link page, an
 * instagram.com address the handle check could not read); null for a clean
 * handle or profile link, an empty cell, or a plain handle that is not a link.
 */
export function linkChip(raw) {
  const v = String(raw ?? "").trim();
  if (!v) return null;
  if (!/^(https?:\/\/|www\.|instagram\.com|instagr\.am)/i.test(v) && !v.includes("/")) return null;
  let host = "";
  try { host = new URL(/^https?:\/\//i.test(v) ? v : `https://${v}`).hostname.toLowerCase(); } catch { return "Link"; }
  if (host === "tiktok.com" || host.endsWith(".tiktok.com")) return "TikTok";
  return normaliseHandle(v).flag ? "Link" : null;
}

export function isValidEmail(e) {
  return /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(String(e ?? "").trim());
}

function parseDate(v) {
  const s = String(v ?? "").trim();
  if (!s) return null;
  const t = Date.parse(s);
  return Number.isNaN(t) ? null : new Date(t).toISOString();
}

function parseFollowers(v) {
  const s = String(v ?? "").trim().toLowerCase().replace(/,/g, "");
  if (!s) return null;
  const m = s.match(/^(\d+(?:\.\d+)?)\s*([km])?$/);
  if (!m) return null;
  const n = Number(m[1]) * (m[2] === "k" ? 1000 : m[2] === "m" ? 1_000_000 : 1);
  return Math.round(n);
}

/**
 * Parsed CSV (header row first) and a mapping to the rows creator_import takes,
 * plus the report: duplicates (newest kept, by applied date then file order),
 * the rows that need review and why. No row is dropped silently: a duplicate
 * is listed, a bad row is imported flagged.
 */
export function buildImport(table, mapping) {
  const [, ...body] = table ?? [];
  const cell = (r, k) => (mapping[k] == null ? "" : String(r[mapping[k]] ?? "").trim());
  const rows = body.map((r, i) => {
    const ig = normaliseHandle(cell(r, "instagram"));
    const emailRaw = cell(r, "email");
    const email = emailRaw.toLowerCase();
    let reason = null;
    if (!isValidEmail(email)) reason = emailRaw ? "Invalid email" : "Missing email";
    else if (ig.flag) reason = ig.flag;
    else if (!ig.handle) reason = "Missing Instagram handle";
    return {
      line: i + 2,
      name: cell(r, "name"),
      email: emailRaw ? email : null,
      instagram_handle: ig.handle,
      instagram_raw: cell(r, "instagram") || null,
      follower_count: parseFollowers(cell(r, "follower_count")),
      sample_link: cell(r, "sample_link") || null,
      collab_style: cell(r, "collab_style") || null,
      notes: cell(r, "notes") || null,
      applied_at: parseDate(cell(r, "applied_at")),
      needs_review: reason != null,
      review_reason: reason,
    };
  });

  // Newest first, so the first seen of a key is the one kept.
  const order = rows.map((r, i) => ({ r, i })).sort((a, b) => {
    const ta = a.r.applied_at ? Date.parse(a.r.applied_at) : -Infinity;
    const tb = b.r.applied_at ? Date.parse(b.r.applied_at) : -Infinity;
    return tb - ta || b.i - a.i;
  });
  const byEmail = new Map();
  const byHandle = new Map();
  const kept = [];
  const duplicates = [];
  for (const { r } of order) {
    const ek = r.email && isValidEmail(r.email) ? r.email : null;
    const hk = r.instagram_handle;
    const hit = (ek && byEmail.get(ek)) || (hk && byHandle.get(hk));
    if (hit) {
      duplicates.push({ line: r.line, name: r.name, kept_line: hit.line, by: ek && byEmail.get(ek) ? "email" : "handle" });
      continue;
    }
    if (ek) byEmail.set(ek, r);
    if (hk) byHandle.set(hk, r);
    kept.push(r);
  }
  kept.sort((a, b) => a.line - b.line);
  duplicates.sort((a, b) => a.line - b.line);
  return {
    rows: kept,
    duplicates,
    review: kept.filter((r) => r.needs_review).map((r) => ({ line: r.line, name: r.name, reason: r.review_reason })),
    total: rows.length,
  };
}

// --- The creator page ---------------------------------------------------------

/** "December" for a YYYY-MM-01 date. */
export function monthName(ymd) {
  const [y, m] = String(ymd).split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, 1)).toLocaleString("en-US", { month: "long", timeZone: "UTC" });
}

/** "1 December" for a YYYY-MM-DD date. */
export function dayMonth(ymd) {
  const [y, m, d] = String(ymd).split("-").map(Number);
  return `${d} ${new Date(Date.UTC(y, m - 1, d)).toLocaleString("en-US", { month: "long", timeZone: "UTC" })}`;
}

/** YYYY-MM-DD plus n days, as YYYY-MM-DD. */
export function addDays(ymd, n) {
  const [y, m, d] = String(ymd).split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
}

/** The studio-local date of an instant, YYYY-MM-DD. */
export function localDate(iso, timeZone) {
  return new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date(iso));
}

/**
 * Which months to offer, from creator_home's rounds (this month, next, the one
 * after; each with cap, taken and opens_on) and today. A full month gives the
 * line "{Month} is full. {Next month} opens {date}." where {date} is the 1st of
 * the month before it; when that date has come, the next month is open now.
 */
export function roundView(rounds, today) {
  const [thisR, nextR, afterR] = rounds ?? [];
  const full = (r) => r && Number(r.taken) >= Number(r.cap);
  const open = (r) => r && String(r.opens_on) <= String(today);
  const lines = [];
  const months = [];
  if (thisR && !full(thisR)) months.push(thisR.month);
  if (thisR && full(thisR)) {
    lines.push(open(nextR)
      ? `${monthName(thisR.month)} is full. ${monthName(nextR.month)} is open now.`
      : `${monthName(thisR.month)} is full. ${monthName(nextR.month)} opens ${dayMonth(nextR.opens_on)}.`);
  }
  if (nextR && open(nextR) && !full(nextR)) months.push(nextR.month);
  if (nextR && full(nextR) && afterR) {
    lines.push(`${monthName(nextR.month)} is full. ${monthName(afterR.month)} opens ${dayMonth(afterR.opens_on)}.`);
  }
  return { months, lines };
}

/**
 * What is done and what is next, by when, in the studio's time zone. Build A:
 * book, attend, post (from Build B the submit step), insights, winners.
 */
export function creatorSteps(c, timeZone) {
  const b = c.booking;
  const live = b && ["booked", "pending_payment", "waitlisted"].includes(b.status);
  const attended = b && b.status === "attended";
  // Decision 134 (j): a late cancel or a no-show reads "Free class used".
  const missed = b && (b.status === "no_show" || b.status === "late_cancelled");
  const day = b ? localDate(b.starts_at, timeZone) : null;
  const postBy = attended ? addDays(day, Number(c.posting_days ?? 7)) : null;
  // Decision 134 (c) note: the round and its selection date come from the
  // progress creator_home returns (it follows a carry-over), and only without
  // it from the session's month.
  const p = c.progress ?? null;
  const round = p?.round ?? (b ? `${day.slice(0, 7)}-01` : null);
  const selection = p?.selection_date
    ?? (round ? addDays(addDays(round, 32).slice(0, 8) + "01", Number(c.selection_day ?? 5) - 1) : null);
  const steps = [];
  steps.push({ key: "book", label: "Book your creator session", done: !!(live || attended),
               when: b && (live || attended) ? `Booked for ${dayMonth(day)}` : missed ? "Free class used" : null });
  // Decision 134 (j) note: after a missed session the one step is all there is.
  if (missed) return steps;
  steps.push({ key: "attend", label: "Come to class", done: !!attended,
               when: live ? `On ${dayMonth(day)}` : attended ? `Came ${dayMonth(day)}` : null });
  // Decision 134 (b): with the progress from creator_home, the post and the
  // insights tick off when they are in, and the insights get their own date.
  const postIn = !!p?.post?.first_submitted_at;
  const insIn = !!p?.insights?.first_submitted_at;
  // Decision 134 (p): from the first links-only round, links only: no story
  // needed and no insights step.
  const linksOnly = c.links_only_from && round ? round >= c.links_only_from : p?.insights_step === false;
  const asked = linksOnly ? (c.deliverables?.length ? c.deliverables : ["reel", "feed_post"]).filter((d) => d !== "story") : c.deliverables;
  // Audit wording fixes, 7 Dec (4): the label names the campaign's own deliverables.
  steps.push({ key: "post", label: `Post your ${deliverablesNames(asked)}`, done: postIn,
               when: postIn && p.post_day ? `Sent ${dayMonth(p.post_day)}`
                 : postBy ? `By ${dayMonth(postBy)}` : `Within ${Number(c.posting_days ?? 7)} days of your class` });
  if (!linksOnly) steps.push({ key: "insights", label: "Send your insights", done: insIn,
               when: insIn ? "Sent" : p?.insights_due ? `By ${dayMonth(p.insights_due)}`
                 : `Within ${Number(c.insights_days ?? 7)} days of posting` });
  steps.push({ key: "winners", label: "Winners are picked", done: false,
               when: selection ? `On ${dayMonth(selection)}` : `On the ${ordinal(Number(c.selection_day ?? 5))} of the following month` });
  return steps;
}

/**
 * Audit wording fixes, 7 Dec (4): the campaign's deliverables in words, in its
 * own order. Names: "Reel, feed post and story". Words: "a Reel, a feed post
 * and a story" (the invitation's sentence, as creator_deliverables_words reads).
 */
const DELIVERABLE_NAME = { reel: "Reel", feed_post: "feed post", story: "story" };
function joinAnd(parts) {
  return parts.length <= 1 ? (parts[0] ?? "") : `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`;
}
function deliverableList(list) {
  return Array.isArray(list) && list.length > 0 ? list : ["reel", "feed_post"];
}
export function deliverablesNames(list) {
  return joinAnd(deliverableList(list).map((d) => DELIVERABLE_NAME[d] ?? d));
}
export function deliverablesWords(list) {
  return joinAnd(deliverableList(list).map((d) => `a ${DELIVERABLE_NAME[d] ?? d}`));
}
/** "1 winner", "3 winners". */
export function winnersWords(n) {
  const k = Number(n ?? 3);
  return `${k} ${k === 1 ? "winner" : "winners"}`;
}
/** The link field placeholder: a creator posts on Instagram or TikTok. */
export const LINK_PLACEHOLDER = "An Instagram or TikTok link";

/** Audit wording fixes, 7 Dec (6): an instant as "6 Dec" in the studio's time zone. */
export function studioDayMonth(iso, timeZone) {
  return new Intl.DateTimeFormat("en-GB", { timeZone, day: "numeric", month: "short" }).format(new Date(iso));
}

/**
 * Audit wording fixes, 7 Dec (6): rounds before the campaign started are not
 * shown. A round is its month's first day; the start is the campaign's
 * created_at, as a month in the studio's time zone.
 */
export function roundsSinceStart(rounds, createdAt, timeZone) {
  if (!createdAt) return rounds ?? [];
  const start = `${localDate(createdAt, timeZone).slice(0, 7)}-01`;
  return (rounds ?? []).filter((r) => String(r.month).slice(0, 10) >= start);
}

export function ordinal(n) {
  const s = ["th", "st", "nd", "rd"];
  const v = n % 100;
  return `${n}${s[(v - 20) % 10] || s[v] || s[0]}`;
}

/** Plain-language labels for the applicant table: Decision 134 (b)'s fourteen statuses. */
export { STATUS_LABEL } from "./creator-status.mjs";

/** Sentences for book_class's creator refusals. */
export const CREATOR_REASONS = {
  creator_only: "This is a creator session. It books with a Creator Collab invite, and your free class is already used.",
  creator_round_full: "That month is full. Pick a session next month.",
  creator_month_not_open: "That month is not open yet. Next month's sessions open on the 1st of this month.",
  creator_campaign_closed: "Creator Collab is not taking bookings right now.",
};

/**
 * Decision 134 (a): the creator's own booking on a creator session, which runs
 * like flex. Confirmed reads "✓ Session confirmed"; a booking still under the
 * minimum reads "Waiting for {n} more" ({n} = the minimum less the paid seats,
 * the member chip's count); anything else (a held-open session, no count) is
 * null, so nothing extra shows.
 */
/**
 * Decision 134 (j): the session card's cancel state. A booked (or pending) seat
 * can be cancelled until cancel_by (the studio cut-off, or a later
 * free_cancel_until), with the free class back; after it the card says so and
 * has no button. Leaving a waitlist is always free. Anything else: null.
 * Returns { canCancel, closed, cancelBy }.
 */
export const CANCEL_CLOSED = "Cancellation closed. If you cannot come, your free class is used.";
export function sessionCancel(booking, nowIso) {
  if (!booking) return null;
  if (booking.status === "waitlisted") return { canCancel: true, closed: false, cancelBy: null };
  if (booking.status !== "booked" && booking.status !== "pending_payment") return null;
  const by = booking.cancel_by ?? null;
  const open = !by || Date.parse(nowIso) <= Date.parse(by);
  return { canCancel: open, closed: !open, cancelBy: open ? by : null };
}

export function creatorSessionState({ confirmed, waitingFor }) {
  if (confirmed) return "✓ Session confirmed";
  const n = Number(waitingFor);
  if (Number.isInteger(n) && n > 0) return `Waiting for ${n} more`;
  return null;
}

/**
 * Decision 134 (e): the Add a creator sheet's fields, checked with the same
 * normaliseHandle and isValidEmail the importer uses. Returns the values to
 * send (handle as @name, email lower case) and one sentence per bad field;
 * creator_applicant_add applies the same rules again and refuses duplicates.
 */
export const ADD_CREATOR_SENTENCES = {
  name: "Add the creator's name.",
  handle: "Enter an Instagram handle like @name.",
  email: "Enter a valid email.",
  followers: "Followers must be a whole number.",
};

export function validateAddCreator(f) {
  const s = (k) => String(f?.[k] ?? "").trim();
  const errors = {};
  const name = s("name").slice(0, 120);
  if (!name) errors.name = ADD_CREATOR_SENTENCES.name;
  const { handle } = normaliseHandle(s("instagram_handle"));
  if (!handle) errors.instagram_handle = ADD_CREATOR_SENTENCES.handle;
  const email = s("email").toLowerCase();
  if (!isValidEmail(email)) errors.email = ADD_CREATOR_SENTENCES.email;
  const fc = s("follower_count").replace(/,/g, "");
  if (fc && !/^[0-9]{1,9}$/.test(fc)) errors.follower_count = ADD_CREATOR_SENTENCES.followers;
  const values = {
    name, instagram_handle: handle, email,
    sample_link: s("sample_link") || null, collab_style: s("collab_style") || null,
    notes: s("notes") || null, follower_count: fc && !errors.follower_count ? fc : null,
  };
  return { ok: Object.keys(errors).length === 0, values, errors };
}
