// Decision 90 (d): the staff member page's "Friend invite" panel. Pure, so a
// node test can prove the wording and when the button shows. The database
// decides the facts (the seat, the fee state); this only words them.

const DUE = new Set(["due", "not_asked"]);

/** Is the fee still due, by the reservation state the database gave? */
export function friendFeeDue(state) {
  return DUE.has(state ?? "");
}

/** A friend seat is live while it is held or booked and the class has not started. */
export function friendSeatLive({ status, classStatus, startsAt, now = Date.now() }) {
  if (status !== "booked" && status !== "pending_payment") return false;
  if (classStatus !== "scheduled") return false;
  const t = startsAt ? new Date(startsAt).getTime() : NaN;
  return Number.isFinite(t) && t > now;
}

/**
 * (9): the panel sits in App account for a friend. Once the account is set up
 * and nothing is due on a live seat, App account shows nothing extra.
 */
export function friendPanelShown({ hasFriendSeat, hasAccount, seatLive, feeDue }) {
  if (!hasFriendSeat) return false;
  return !hasAccount || (!!seatLive && !!feeDue);
}

/**
 * @param {{first?: string|null, host?: string|null, className?: string|null, dateLabel?: string|null,
 *          hasAccount: boolean, accountDateLabel?: string|null, feeText?: string|null,
 *          seatLive: boolean, feeDue: boolean}} p
 */
export function friendInvitePanel(p) {
  const first = (p.first ?? "").trim() || "This person";
  const host = (p.host ?? "").trim() || "a member";
  const cls = (p.className ?? "").trim() || "a class";
  return {
    title: "Friend invite",
    story: `${first} was brought by ${host} to ${cls}${p.dateLabel ? ` on ${p.dateLabel}` : ""}.`,
    account: p.hasAccount
      ? (p.accountDateLabel ? `Account set up on ${p.accountDateLabel}` : "Account set up")
      : "Has not set up an account yet",
    fee: p.feeText ?? null,
    // (2): only while the seat is live and the account is not set up or the fee is due.
    showResend: !!p.seatLive && (!p.hasAccount || !!p.feeDue),
    resendLabel: "Resend invite",
  };
}

/** What the screen says after a press: the toast, or the refusal sentence. */
export function friendResendMessage(r) {
  if (r && r.ok) return { ok: true, message: `Invite sent to ${r.email}.` };
  return { ok: false, message: (r && r.message) || "The invite could not be sent." };
}
