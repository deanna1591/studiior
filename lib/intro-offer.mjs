// Decision 88 (g): the intro offer disappears once used. The pure pieces, in a
// .mjs so `node --test` (test/intro-offer.test.mjs) reaches them with no bundler.
//
// The rule is Decision 62's, read from member_bootstrap.trial_used: the member
// has ever held a membership on any trial plan of this studio. The database
// still refuses a second trial (activate_purchase, xendit_begin_purchase); this
// only decides what a signed-in member is shown.

/**
 * The plans a member is offered, with every trial plan left out once they have
 * had the intro offer. A first-timer (trialUsed false, or not known because the
 * visitor is signed out) gets the list exactly as given, same order.
 */
export function hideUsedIntro(plans, trialUsed) {
  const list = plans ?? [];
  if (!(trialUsed ?? false)) return list;
  return list.filter((p) => p?.type !== "trial");
}

/**
 * Where a signed-in member who opens a plan page directly is sent instead: "/buy"
 * for a trial plan once they have had the intro offer, otherwise null (show the
 * page as today).
 */
export function usedIntroRedirect(plan, trialUsed) {
  return plan?.type === "trial" && (trialUsed ?? false) ? "/buy" : null;
}
