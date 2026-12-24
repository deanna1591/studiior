// Decision 41. Pure helpers for the per-studio auth callback redirect.
//
// No Next imports on purpose: this runs under `node --test`
// (test/auth_redirect.test.mjs) as well as inside the signUp server action and
// the /auth/callback route — ONE implementation, testable without a bundler.
// (Node 20 here cannot import a .ts, so the shared source is ESM JS with a
// sibling .d.ts for the TypeScript side; moduleResolution "bundler" resolves
// the .mjs at build.)

import { isNeutralPath } from "./app-area.mjs";

// A safe post-confirmation destination: a RELATIVE path only. Anything else —
// an absolute URL, a protocol-relative "//host", a "/\" backslash trick, a
// control character, or a non-string — collapses to "/". This is the
// open-redirect guard, used BOTH when building the confirmation link and when
// the callback follows the ?next it was handed (which a member could edit).
export function safeNext(next) {
  if (typeof next !== "string" || next.length === 0) return "/";
  if (next[0] !== "/") return "/";
  if (next.startsWith("//") || next.startsWith("/\\")) return "/";
  if (/[\u0000-\u001f]/.test(next)) return "/";
  return next;
}

// The confirmation / password-reset link Supabase should send the member back
// to: the callback on THIS studio's own member origin, carrying a safe next.
// memberOrigin is the current member host (e.g. https://reform.studiior.app),
// chosen per request — never the project-wide Site URL.
export function buildAuthCallback(memberOrigin, next) {
  return memberOrigin + "/auth/callback?next=" + encodeURIComponent(safeNext(next));
}

// Decision 41 amendment — where the confirmation callback sends the member,
// AFTER it has tried to attach them (claim_member_by_email). A fresh self-signup
// has no member row until claimed, so sending a confirmed-but-unattached member
// to Home would loop Home -> /login -> Home. The rules:
//   * session not established        -> /login?error=confirm
//   * attached (claimReason null) OR
//     already_claimed                -> the safe `next` (they can proceed)
//   * any other reason (email_not_verified, no_such_studio, …) -> /signup,
//     which still shows the finish button and the reason.
// A confirmed-but-unattached member is NEVER sent to "/".
export function confirmDestination(sessionOk, claimReason, next) {
  if (!sessionOk) return "/login?error=confirm";
  if (claimReason == null || claimReason === "already_claimed") return safeNext(next);
  return "/signup";
}

// Decision 152, build 6d: the return page the member gate hands to the login.
// It is built from the address of the request being served (the path and query
// the middleware passes on), so it can only name a page of this site. Only a
// member page is kept: Home, a sign-in, sign-up or public page (isNeutralPath),
// a coach page, and anything safeNext refuses all give "/", which the gate
// turns into the plain login and so into Home, as before this build.
export function memberReturn(path, search) {
  const p = safeNext(path);
  if (p === "/" || p.includes("?") || p.includes("#")) return "/";
  if (isNeutralPath(p) || isCoachNext(p)) return "/";
  const q = typeof search === "string" && search.length > 1 && search[0] === "?" ? search : "";
  return safeNext(p + q);
}

// Where the member gate sends a signed-out visitor: the login, carrying the
// page they asked for when it is a member page.
export function memberLoginTarget(path, search) {
  const n = memberReturn(path, search);
  return n === "/" ? "/login" : "/login?next=" + encodeURIComponent(n);
}

// Decision 152, build 6d: is this return page the member's Wrapped? The login
// shows one line for it.
export function isWrappedNext(next) {
  const n = safeNext(next);
  return n === "/wrapped" || n.startsWith("/wrapped?");
}

// Decision 134 (h): a sign-in link whose next is a coach page. The callback
// skips the member claim for it (a coach may have no member row), as it does
// for /reset, and a failed link returns to the coach login.
// Decision 140 part 10: where a coach lands after signing in. A coach page that
// was asked for (the availability form with its month, say) is honoured; the
// login itself, or anything that is not a coach page, falls back to the coach
// home. safeNext has already refused every absolute or off-site value.
export function coachReturn(next) {
  const n = safeNext(next);
  if (!isCoachNext(n)) return "/instructor";
  if (n === "/instructor/login" || n.startsWith("/instructor/login?") || n.startsWith("/instructor/login/")) {
    return "/instructor";
  }
  return n;
}

export function isCoachNext(next) {
  const n = safeNext(next);
  return n === "/instructor" || n.startsWith("/instructor/") || n.startsWith("/instructor?");
}
