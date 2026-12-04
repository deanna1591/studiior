// Decision 131: the member- and staff-facing wording for automatic renewal, in
// one pure module so the screens and the node test (test/auto-renew.test.mjs)
// read the same sentences.

export const SAVE_BOX_LABEL = "Save this method and renew automatically";
export const REMOVE_CONFIRM = "Auto-renew will turn off. You'll renew by hand.";
export const INVITE_LINE = "Switch on auto-renew so you never miss a class";
export const NO_METHOD_LINE = "Add a payment method to renew automatically";

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** "25 Dec" from an ISO date (yyyy-mm-dd); the date is already a studio day. */
export function shortDate(iso) {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(iso ?? ""));
  return m ? `${Number(m[3])} ${MONTHS[Number(m[2]) - 1]}` : "";
}

/** "Visa ending 4242", "Maya ending 1234", or just the brand. Never more. */
export function methodLabel(m) {
  if (!m) return "";
  const brand = m.channel === "PAYMAYA" ? "Maya" : (m.brand || "Card");
  const last4 = String(m.last4 ?? "").replace(/\D/g, "").slice(-4);
  return last4 ? `${brand} ending ${last4}` : brand;
}

/** The word a failure email and screen use for the method: card or Maya account. */
export function methodWord(m) {
  return m?.channel === "PAYMAYA" ? "Maya account" : "card";
}

/** "Renews 25 Dec for ₱4,500". */
export function renewsLine(dateIso, amount) {
  const d = shortDate(dateIso);
  return d && amount ? `Renews ${d} for ${amount}` : d ? `Renews ${d}` : "";
}

/** The member's line while charges are failing or the plan is blocked. */
export function failingLine(ms, method) {
  if (!ms) return "";
  if (ms.blocked) {
    return "We couldn't renew your plan, so booking is paused. Pay now or update your payment method and your classes carry on.";
  }
  if (ms.failing) {
    const next = ms.next_try ? ` We'll try again ${shortDate(ms.next_try)}.` : "";
    return `We could not charge your ${methodWord(method)}.${next} Update your payment method or pay now and your classes carry on.`;
  }
  return "";
}

/** Staff: the last charge result, "Charged ₱4,500 on 25 Dec" or
 *  "Failed 27 Dec: card declined, next try 30 Dec". `fmt` formats cents. */
export function lastChargeLine(ms, tzDate, fmt) {
  if (!ms?.last_charge_at) return "No automatic charge yet";
  const on = tzDate(ms.last_charge_at);
  if (ms.last_charge_ok) {
    return `Charged ${fmt(ms.last_amount_cents ?? ms.amount_cents, ms.currency)} on ${on}`;
  }
  const why = String(ms.last_charge_note ?? "declined").replace(/_/g, " ").toLowerCase();
  const next = ms.blocked ? ", booking paused" : ms.next_charge_on ? `, next try ${shortDate(ms.next_charge_on)}` : "";
  return `Failed ${on}: ${why}${next}`;
}
