// Decision 127 (b): inside the native shell, a cold start opens where the
// account belongs. Pure, so the rule is unit-tested; middleware.ts, lib/member.ts
// and the /signup page call it. Outside the shell nothing here changes anything.

/**
 * The cookie the device keeps: "coach", "member" or "creator", this device only.
 * Decision 134 (g): member and creator are kept on the web, the home-screen app
 * and the native app alike; coach is still written and read only in the shell.
 */
export const AREA_COOKIE = "studiior_area";
export const AREA_MAX_AGE = 400 * 24 * 60 * 60; // the browser maximum, in seconds

/** The native shell appends "StudiiorApp/1 ({slug})" to its user agent (Decision 127). */
export function isShellUserAgent(ua) {
  return /\bStudiiorApp\/\d+\b/.test(String(ua ?? ""));
}

// Pages that belong to neither side: signing in, signing up, installing, and
// the public routes. Visiting one never changes the remembered area.
const NEUTRAL = [
  "/login", "/signup", "/forgot", "/reset", "/install", "/auth", "/offline",
  "/icon", "/manifest", "/feed", "/gift", "/giftcard", "/buy", "/unsubscribe", "/unavailable",
  "/claim", "/invite", "/get", "/instructor/login", "/instructor/claim", "/instructor/install",
  "/instructor/ics", "/instructor/manifest",
];
const under = (path, p) => path === p || path.startsWith(p + "/") || path.startsWith(p + ".");

// Decision 134 (g): pages both the member and the creator side use. Visiting one
// keeps the current side, and the page draws that side's tab bar.
const SHARED = [
  "/check-in", "/checkin", "/account/profile", "/account/delete", "/account/deleted",
  "/messages", "/settings", "/waiver",
];

/**
 * Decision 134 (g): a page that belongs to no side (signing in, installing, the
 * public routes). It never counts as the first page of a session, so the first
 * page after signing in is still a cold start.
 */
export function isNeutralPath(path) {
  return NEUTRAL.some((n) => under(String(path || "/"), n));
}

/** "coach", "creator", "member", or null when the page keeps the current side. */
export function areaForPath(path) {
  const p = String(path || "/");
  if (NEUTRAL.some((n) => under(p, n))) return null;
  if (under(p, "/instructor")) return "coach";
  if (under(p, "/creator")) return "creator";
  if (p === "/account" || SHARED.some((n) => under(p, n))) return null;
  return "member";
}

/** Decision 134 (g): the session-only cookie that marks a cold start. */
export const SESSION_COOKIE = "studiior_session";
/** Decision 134 (g): request header telling a page this request is a cold start. */
export const COLD_HEADER = "x-studiior-cold";
/** Decision 134 (g): request header carrying the side after this request. */
export const SIDE_HEADER = "x-studiior-side";

/**
 * Decision 134 (g): the area cookie to write for this page, or null to leave it.
 * Member and creator on every surface; coach only in the shell (127 (b)).
 */
export function areaToWrite({ path, shell, remembered }) {
  const here = areaForPath(path);
  if (!here || here === remembered) return null;
  if (here === "coach" && !shell) return null;
  return here;
}

/**
 * Decision 134 (g): which side this request draws. A page that sets a side
 * draws it; a shared page draws the remembered side. "creator" only for an
 * account that has a creator side; everything else is the member side.
 */
export function sideFor({ path, remembered, hasCreator }) {
  if (!hasCreator) return "member";
  const here = areaForPath(path);
  const side = here === "creator" || here === "member" ? here : remembered;
  return side === "creator" ? "creator" : "member";
}

/**
 * Decision 134 (g): where Home ("/") goes on a cold start, or null to stay.
 * An open creator item wins; otherwise the remembered side. Never on an
 * ordinary visit to Home, so a switch holds until the next cold start.
 */
export function homeColdStart({ cold, remembered, hasCreator, creatorOpen }) {
  if (!cold || !hasCreator) return null;
  if (creatorOpen || remembered === "creator") return "/creator";
  return null;
}

/**
 * Where a request for "/" should go instead, or null to stay. Only in the
 * shell, only "/", only when the device remembers "coach".
 */
export function coldStartTarget({ path, shell, area, signedIn }) {
  if (!shell || path !== "/" || area !== "coach") return null;
  return signedIn ? "/instructor" : "/instructor/login";
}

/**
 * A signed-in account with no member row at this studio. On the web (and for a
 * non-coach) that is the unattached self-signup: /signup. In the shell a coach
 * of this studio goes to the coach side instead and never sees "Almost there".
 */
export function noMemberTarget({ shell, coach }) {
  return shell && coach ? "/instructor" : "/signup";
}

/** The Member / Coach switch: only in the shell, only for an account that is both. */
export function showAreaSwitch({ shell, member, coach }) {
  return !!(shell && member && coach);
}

/** A switch link sets the area explicitly (?area=coach|member|creator), then lands clean. */
export function areaFromQuery(value) {
  return value === "coach" || value === "member" || value === "creator" ? value : null;
}
