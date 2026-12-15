// Decision 144: the studio waiver banner, on every member screen until signed.
// The rule itself is the database's (member_bootstrap.waiver_needed, which asks
// member_waiver_current, the check-in door's own rule). This is where "Sign now"
// goes and how it comes back.

export const WAIVER_BANNER_TEXT = "Please sign our studio waiver before your first class.";
export const WAIVER_BANNER_BUTTON = "Sign now";

/** Show it: the member still has to sign, inside the member frame, not on the waiver page. */
export function showWaiverBanner({ waiverNeeded = false, bare = false, onWaiverPage = false } = {}) {
  return waiverNeeded === true && !bare && !onWaiverPage;
}

/** /waiver, carrying the screen to come back to (path and search). */
export function waiverHref(pathname, search = "") {
  const path = typeof pathname === "string" ? pathname : "";
  if (!path.startsWith("/") || path.startsWith("//") || path === "/waiver" || path.startsWith("/waiver/")) return "/waiver";
  return `/waiver?next=${encodeURIComponent(path + (search || ""))}`;
}

/** The words for going back: a check-in or class page keeps its own (Decision 35). */
export function waiverReturnWords(next) {
  const checkin = typeof next === "string" && /^\/(checkin|check-in|class)(\/|\?|$)/.test(next);
  return checkin
    ? { link: "Back to check in", going: "Taking you back to check in…" }
    : { link: "Back to where you were", going: "Taking you back…" };
}
