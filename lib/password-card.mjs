// Decision 134 (h): a creator can always sign in. Pure, so the rules are
// unit-tested (test/signin-link.test.mjs); the creator page, the card and the
// login pages import them.
//
// "Has a password" cannot be read from Supabase: it gives every account made by
// link a random password. So the app keeps its own mark, password_set in the
// login's user metadata, written on sign-up, a finished reset, every password
// sign-in and saving the card. The card shows only in a session opened by link
// (the session's sign-in methods, the JWT amr claim) without that mark, and not
// after "Later" in this visit.

// Sign-in methods that mean "opened by a link in an email": a magic link, and
// the confirm-signup link a brand-new creator gets instead.
export const LINK_METHODS = ["otp", "magiclink", "email/signup"];

export const LATER_KEY = "studiior.pw.later";
export const PASSWORD_MIN = 8;
export const REAUTH_LINE = "Open your sign-in link again to set a password.";
export const SHORT_LINE = "Pick a password of at least 8 characters.";
export const LINK_SENT = "If that email has an account, the link is on its way";
export const LINK_EMAIL = "Enter your email first.";

// amr: [{ method, timestamp }] from the session's JWT, or anything else.
export function openedByLink(amr) {
  if (!Array.isArray(amr)) return false;
  return amr.some((a) => a && LINK_METHODS.includes(String(a.method)));
}

export function hasPasswordMark(meta) {
  return meta != null && typeof meta === "object" && meta.password_set === true;
}

// The card rule. later: "Later" was tapped during this visit.
export function showPasswordCard({ amr, meta, later }) {
  return openedByLink(amr) && !hasPasswordMark(meta) && !later;
}

// Before saving: null when the password may be sent.
export function passwordProblem(pw) {
  return typeof pw === "string" && pw.length >= PASSWORD_MIN ? null : SHORT_LINE;
}

// After saving: what the card does with Supabase's answer.
//   { done: true }            the password is set (or already was this one)
//   { done: false, line }      show this line instead of an error
export function saveOutcome(error) {
  if (!error) return { done: true };
  const code = String(error.code ?? "");
  const msg = String(error.message ?? "");
  // The person typed the password they already have: it is set.
  if (code === "same_password" || /different from the old password/i.test(msg)) return { done: true };
  // Supabase "Secure password change": the session is not recent enough.
  if (code === "reauthentication_needed" || code === "reauthentication_not_valid"
      || /reauthenticat|recent(ly)? (sign|log)/i.test(msg)) {
    return { done: false, line: REAUTH_LINE };
  }
  if (code === "weak_password" || /at least|too short|weak/i.test(msg)) return { done: false, line: SHORT_LINE };
  return { done: false, line: REAUTH_LINE };
}

// The login pages' "Email me a sign-in link": the answer never says whether
// the address has an account.
export function linkRequest(email) {
  const e = String(email ?? "").trim().toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e)) return { error: LINK_EMAIL };
  return { email: e };
}
