// Decision 88 (f) — where Book goes on the Book list (day rows and week view).
// Plain ESM so `node --test` (test/book-row-route.test.mjs) reaches it.
//
// "free"     -> Book free (Decision 30), unchanged.
// "book"     -> one-tap book through book_class, as today.
// "checkout" -> a link to /checkout/{occurrence}, the class page's route, for a
//               member who is not covered AND cannot pay at the desk.

/**
 * @param {{ freeRow?: boolean, covered?: boolean, deskPayAvailable?: boolean,
 *           atUnpaidCap?: boolean }} input
 * @returns {"free" | "book" | "checkout"}
 */
export function listBookRoute({ freeRow = false, covered = true,
  deskPayAvailable = true, atUnpaidCap = false } = {}) {
  if (freeRow) return "free";
  if (covered) return "book";
  if (!deskPayAvailable || atUnpaidCap) return "checkout";
  return "book";
}

/** The book_class refusals that mean "pay online": the row offers the checkout. */
export const PAY_ONLINE_REASONS = ["pay_online", "desk_pay_blocked", "pay_first"];

export function needsPayOnline(reason) {
  return !!reason && PAY_ONLINE_REASONS.includes(reason);
}

/** The link label beside the refusal sentence. */
export const PAY_ONLINE_LABEL = "Pay online";
