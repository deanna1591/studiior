// Decision 75 (n): a pay card read in the term sheet's words.
//
// classPayFor mirrors compute_class_pay_run's group branch for a class that
// RAN: base up to the per-head count, each head above it at the per-head rate,
// and at the class's capacity the full-house TOTAL (or, on an old card with no
// total, the bonus on top). The worked line is that price at every head count
// from 1 to the studio's largest room.

/**
 * @param {{ base_rate_cents: number, per_head_rate_cents: number, per_head_threshold: number,
 *           full_house_total_cents?: number | null, full_house_bonus_cents?: number | null }} card
 * @param {number} heads
 * @param {number} capacity
 */
export function classPayFor(card, heads, capacity) {
  const full = capacity > 0 && heads >= capacity;
  if (full && card.full_house_total_cents != null) return card.full_house_total_cents;
  return card.base_rate_cents
    + Math.max(0, heads - card.per_head_threshold) * card.per_head_rate_cents
    + (full ? (card.full_house_bonus_cents ?? 0) : 0);
}

/**
 * "1 to 2 pax ₱900 · 3 ₱975 · 4 ₱1,050 · 5 ₱1,125 · 6 ₱1,400"
 * @param {Parameters<typeof classPayFor>[0]} card
 * @param {number} capacity  the studio's largest active room
 * @param {(cents: number) => string} money
 */
export function workedLine(card, capacity, money) {
  const cap = Math.max(1, Math.floor(capacity || 0));
  const parts = [];
  const flat = Math.min(Math.max(card.per_head_threshold, 1), cap - 1);
  let from = 1;
  if (flat >= 1 && cap > 1) {
    parts.push(`${flat === 1 ? "1" : `1 to ${flat}`} pax ${money(classPayFor(card, flat, cap))}`);
    from = flat + 1;
  }
  for (let h = from; h <= cap; h++) {
    parts.push(`${h}${h === 1 && from === 1 ? " pax" : ""} ${money(classPayFor(card, h, cap))}`);
  }
  return parts.join(" · ");
}
