// Decisions 103 (k), (l) and (q): how a free first class's reservation fee is
// settled on the staff "Book a class" sheet. Pure, so it is node-tested
// (test/free-fee.test.mjs); staff_book_member applies the same rule.

/**
 * terms is reservation_fee_terms for this member and class. creditCovers: their
 * credit pays, nothing to ask. feeChoice: show Due online, Pays at the studio
 * and Waive, and send the one picked.
 */
export function freeFeeState(kind, terms) {
  const owes = (kind === "free_first" || kind === "free_first_override") && !!terms?.required;
  const creditCovers = owes && !!terms?.credit_covers;
  return { creditCovers, feeChoice: owes && !creditCovers };
}

/** "Their ₱500 credit covers the reservation." */
export function creditLine(feeText) {
  return `Their ${feeText} credit covers the reservation.`;
}

/** What the sheet adds to the booking: the choice and its note, or nothing. */
export function feeFields({ feeChoice, isInstructor, feeMode, feeNote }) {
  if (!feeChoice) return {};
  const mode = isInstructor ? "due" : feeMode;
  const note = (feeNote ?? "").trim();
  return { fee_choice: mode, ...(mode !== "due" && note ? { fee_note: note } : {}) };
}
