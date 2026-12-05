// Decision 127 (b): inside the native shell, a cold start opens where the
// account belongs. Pure, so the rule is unit-tested; middleware.ts, lib/member.ts
// and the /signup page call it. Outside the shell nothing here changes anything.

/** The cookie the device keeps: "coach" or "member", this device only. */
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

/** "coach", "member", or null when the page belongs to neither side. */
export function areaForPath(path) {
  const p = String(path || "/");
  if (NEUTRAL.some((n) => under(p, n))) return null;
  if (under(p, "/instructor")) return "coach";
  return "member";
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

/** A switch link sets the area explicitly (?area=coach|member), then lands clean. */
export function areaFromQuery(value) {
  return value === "coach" || value === "member" ? value : null;
}
