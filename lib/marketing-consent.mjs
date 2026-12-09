// Decision 114 (a): the news and offers question, in plain functions so the
// form value, the sign-up metadata and the sheet order can be tested.

/** A ticked checkbox posts "on"; an unticked one posts nothing. */
export function boxTicked(fd) {
  return String(fd.get("marketing_opt_in") ?? "") === "on";
}

/**
 * What the first sign-up screen carries in the login's metadata. The studio goes
 * with the answer: a login is one per person across studios, and a yes given at
 * one studio is never a yes at another (marketing_apply_signup_run checks it).
 */
export function marketingMetadata(fd, slug) {
  return slug ? { marketing_opt_in: boxTicked(fd), marketing_studio: slug } : {};
}

/** The finish screen's box: ticked, unless it was unticked on the first screen here. */
export function finishBoxDefault(meta, slug) {
  return !(meta && slug && meta.marketing_studio === slug && meta.marketing_opt_in === false);
}

/** One sheet at a time on Home: the phone sheet, then the waiver card, then this. */
export function showMarketingSheet({ ask, hasPhone, needsWaiver }) {
  return ask === true && hasPhone === true && !needsWaiver;
}
