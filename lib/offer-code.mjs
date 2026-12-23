/**
 * Decisions 142 and 152 (8) — which personal offer code goes on a plan.
 *
 * The checkout reader (my_first_class_offer / member_first_class_offer) returns
 * one live offer: a first class offer, a Wrapped offer (source "wrapped"), or,
 * when a member holds both, the first class offer with `plan_codes` naming the
 * code that gives the lower price for each plan and the other offer in `more`.
 * The database decides which code is better; this only reads its answer, so
 * every screen that pre-fills a code picks the same one.
 */

/** The code to pre-fill for a plan, or null when no live offer covers it. */
export function offerCodeFor(offer, planId) {
  if (!offer || !planId) return null;
  const byPlan = offer.plan_codes && offer.plan_codes[planId];
  if (byPlan) return byPlan;
  return Array.isArray(offer.plan_ids) && offer.plan_ids.includes(planId) ? offer.code ?? null : null;
}

/** Every live offer in the answer, the headline first. */
export function offersIn(offer) {
  if (!offer) return [];
  const { more, ...head } = offer;
  return [head, ...(Array.isArray(more) ? more : [])];
}

/** True when this code is the member's Wrapped offer (not their first class offer). */
export function isWrappedCode(offer, code) {
  if (!code) return false;
  return offersIn(offer).some((o) => o.source === "wrapped" && o.code === code);
}

/** True when this code is any of the member's own live offers. */
export function isOfferCode(offer, code) {
  if (!code) return false;
  return offersIn(offer).some((o) => o.code === code);
}

/**
 * A typed code against the offer already applied: the lower price stays.
 * Both are previews from the database ({ ok, applied, priceCents }); a tie
 * keeps the offer, so a member never pays more for typing a code.
 */
export function betterOfTwo(offerPreview, typedPreview) {
  const live = (p) => !!p && p.ok === true && p.applied === true && Number.isFinite(Number(p.priceCents));
  if (!live(typedPreview)) return live(offerPreview) ? "offer" : "none";
  if (!live(offerPreview)) return "typed";
  return Number(typedPreview.priceCents) < Number(offerPreview.priceCents) ? "typed" : "offer";
}
