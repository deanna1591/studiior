// Decision 135: studio push broadcasts. Pure ESM, shared by the staff
// composer, the server action, the push route and node tests.
//
//   countChars(s)                     characters as the member sees them
//   validateBroadcast(input, origin)  { ok, errors, warnings, values }
//   broadcastLink(kind, value, origin, planIds)  the url a tap opens, or null
//   withTap(url, id) / splitTap(url)  the broadcast id carried on the link

export const TITLE_MAX = 50;
export const BODY_MAX = 150;
export const LINK_SENTENCE = "Links must open a page of your member app.";
export const EM_DASH_WARNING = "Members' screens read better without an em dash";
export const QUIET_LINE = "It is quiet hours, so this will go at 8:00.";
export const DAY_FULL_SENTENCE = "You can send 3 pushes a day. Pick another day.";
export const INSTRUCTORS_HINT = "Only coaches who are also members with push on and marketing consent.";
export const TAP_PARAM = "pb";

export const AUDIENCES = [
  { kind: "everyone", label: "Everyone with push on" },
  { kind: "active", label: "Active members", hint: "Members with a current plan." },
  { kind: "no_plan", label: "Members with no plan" },
  { kind: "free_no_plan", label: "Free class done, no plan" },
  { kind: "campaign", label: "A weekly-campaign audience" },
  { kind: "plan", label: "Holders of a plan" },
  { kind: "instructors", label: "Instructors", hint: INSTRUCTORS_HINT },
];

export const LINKS = [
  { kind: "home", label: "Home (no link)" },
  { kind: "book", label: "Book" },
  { kind: "plan", label: "My plan" },
  { kind: "buy", label: "A plan's buy page" },
  { kind: "shop", label: "Shop" },
  { kind: "messages", label: "Messages" },
  { kind: "custom", label: "Custom link" },
];

const PATHS = { home: "/", book: "/book", plan: "/account/plan", shop: "/shop", messages: "/messages" };

// One emoji with a skin tone or a family is one character on the phone.
export function countChars(s) {
  const str = String(s ?? "");
  if (typeof Intl !== "undefined" && typeof Intl.Segmenter === "function") {
    let n = 0;
    for (const _ of new Intl.Segmenter(undefined, { granularity: "grapheme" }).segment(str)) n++;
    return n;
  }
  return Array.from(str).length;
}

function trimOrigin(origin) {
  return String(origin || "").replace(/\/+$/, "");
}

export function broadcastLink(kind, value, origin, planIds = null) {
  const base = trimOrigin(origin);
  const k = kind || "home";
  if (PATHS[k]) return base + PATHS[k];
  if (k === "buy") {
    const id = String(value || "").trim();
    if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
    if (planIds && !planIds.includes(id)) return null;
    return `${base}/buy/${id}`;
  }
  if (k === "custom") {
    const raw = String(value || "").trim();
    if (!raw || /\s/.test(raw)) return null;
    let u;
    let o;
    try { u = new URL(raw); o = new URL(base); } catch { return null; }
    if (u.protocol !== "https:" || u.host !== o.host || u.username || u.password) return null;
    // The database compares the text; keep what was typed when it starts with the origin.
    return raw === base || raw.startsWith(base + "/") || raw.startsWith(base + "?") || raw.startsWith(base + "#")
      ? raw : null;
  }
  return null;
}

export function validateBroadcast(input, origin, planIds = null) {
  const title = String(input?.title ?? "").trim();
  const body = String(input?.body ?? "").trim();
  const errors = {};
  const warnings = [];
  if (!title) errors.title = "Add a title.";
  else if (countChars(title) > TITLE_MAX) errors.title = `Keep the title to ${TITLE_MAX} characters.`;
  if (!body) errors.body = "Add a message.";
  else if (countChars(body) > BODY_MAX) errors.body = `Keep the message to ${BODY_MAX} characters.`;
  const linkKind = input?.linkKind || "home";
  const url = broadcastLink(linkKind, input?.linkValue, origin, planIds);
  if (!url) errors.link = linkKind === "buy" ? "Pick a plan that is on sale." : LINK_SENTENCE;
  if (/—/.test(title) || /—/.test(body)) warnings.push(EM_DASH_WARNING);
  return {
    ok: Object.keys(errors).length === 0,
    errors,
    warnings,
    values: { title, body, linkKind, linkValue: input?.linkValue ?? null, url },
  };
}

export function withTap(url, id) {
  if (!/^[0-9a-f-]{36}$/i.test(String(id || ""))) return url;
  try {
    const u = new URL(url);
    u.searchParams.set(TAP_PARAM, String(id));
    return u.toString();
  } catch {
    return url;
  }
}

export function splitTap(raw) {
  try {
    const u = new URL(String(raw));
    const id = u.searchParams.get(TAP_PARAM);
    if (!id || !/^[0-9a-f-]{36}$/i.test(id)) return { url: String(raw), id: null };
    u.searchParams.delete(TAP_PARAM);
    return { url: u.toString(), id };
  } catch {
    return { url: typeof raw === "string" ? raw : "", id: null };
  }
}

// The history line under each broadcast.
export function statusLabel(s) {
  return { scheduled: "Scheduled", sending: "Sending", sent: "Sent", cancelled: "Cancelled" }[s] || s;
}
