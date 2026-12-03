// Decision 22(e): a flex class's state at a glance, on the staff Schedule and the
// Flex pending list. The count is the one the running latch uses (paid seats; an
// unpaid drop-in does not count, Decision 81b). The block colour stays staffing.

/**
 * @returns {{kind:"count"|"running"|"not_running"|"none", text:string}}
 */
export function flexStateChip({ flex, status, cancellationCause, committed, reachedMinimum,
                                paid, unpaid, minimum }) {
  if (status === "cancelled") {
    return cancellationCause === "unmet_minimum"
      ? { kind: "not_running", text: "not running" }
      : { kind: "none", text: "" };
  }
  if (!flex) return { kind: "none", text: "" };
  if (committed || reachedMinimum) return { kind: "running", text: "Confirmed" };
  const base = `${paid ?? 0} of ${minimum ?? 0}`;
  return { kind: "count", text: unpaid > 0 ? `${base}, ${unpaid} unpaid` : base };
}

/** The staff label for a cancellation cause that has one. */
export function cancellationCauseLabel(cause) {
  return cause === "replaced_by_private" ? "Replaced by a private session" : null;
}

// Decision 22 (h), 28 Nov 2026: the member-facing chip on a class row, the
// class page header, the free picker, Home and the Webflow embed. One source of
// the words: public_schedule's chip (SQL member_chip) mirrors memberClassChip
// exactly, and test/chip-states.json is the table both are tested against.
//
// tier is the EFFECTIVE tier: "core" or "always" (only when the studio runs
// guarantees; the caller decides) reads "Always runs"; "flex" reads its state,
// from the same count the latch uses (paid seats), so the chip never says more
// than the truth. A booked count of 0 is never shown.
//   tone:  "core"      Always runs (accent border, deep accent text)
//          "confirmed" ✓ Class confirmed (green)
//          "togo"      {n} more to go (warm orange)
//          "open"      Spots open (quiet grey)
//          "scarce"    {n} left / Last spot (black fill, white text)
//   anim:  "glow" | "live-orange" | "live-accent" | "pop" | null
//
// Decision 129: bookBy is a held-open class's final cut-off, already in the
// studio's clock format ("10:00 AM"). With nobody booked it reads
// "Spots open · book by 10:00 AM"; SQL member_chip's p_book_by mirrors it.
/**
 * @returns {{label:string, tone:"core"|"confirmed"|"togo"|"open", anim:string|null} | null}
 */
export function memberFlexChip({ tier, paid, min, reached, committed, bookBy = null, isPrivate = false, hidden = false, short = false }) {
  if (isPrivate || hidden) return null;
  if (tier === "core" || tier === "always") return { label: "Always runs", tone: "core", anim: "glow" };
  if (tier !== "flex") return null;
  const p = Math.max(0, Number(paid) || 0);
  const m = Math.max(0, Number(min) || 0);
  if (committed || reached || p >= m) return { label: short ? "✓ Confirmed" : "✓ Class confirmed", tone: "confirmed", anim: "pop" };
  if (p === 0) return { label: bookBy ? `Spots open · book by ${bookBy}` : "Spots open", tone: "open", anim: null };
  return { label: `${m - p} more to go`, tone: "togo", anim: "live-orange" };
}

/**
 * The whole chip, with the spots-left rule: a running class (any class except a
 * flex class still short of its minimum) with 1 or 2 places left reads "{n} left"
 * or "Last spot" INSTEAD of its tier chip. Full (0 left) keeps the tier chip.
 * spots null means unknown, so the rule does not apply.
 * @returns {{label:string, tone:"core"|"confirmed"|"togo"|"open"|"scarce", anim:string|null} | null}
 */
export function memberClassChip({ tier, paid, min, reached, committed, bookBy = null, spots = null, isPrivate = false, hidden = false, short = false }) {
  if (isPrivate || hidden) return null;
  const base = memberFlexChip({ tier, paid, min, reached, committed, bookBy, short });
  const shortOfMinimum = base && base.tone !== "core" && base.tone !== "confirmed";
  const s = spots == null ? null : Math.floor(Number(spots));
  if (!shortOfMinimum && s != null && Number.isFinite(s) && s >= 1 && s <= 2) {
    return { label: s === 1 ? "Last spot" : `${s} left`, tone: "scarce", anim: "live-accent" };
  }
  return base;
}
