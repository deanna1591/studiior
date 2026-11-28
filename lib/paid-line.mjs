// Decision 121: credit on a desk sale, and the paid line in plan_purchased.
// The SQL twin of paidLine is plan_paid_line (migration 20260833800000); the
// two say the same sentence and the node test holds them to it.
import { formatMoney } from "./format-money.mjs";

/** The credit a desk sale may use: never below 0, never above the balance or the price. */
export function creditToUse(balanceCents, priceCents, requestedCents) {
  const cap = Math.max(0, Math.min(balanceCents || 0, priceCents || 0));
  const want = requestedCents == null ? cap : Math.round(requestedCents);
  return Math.max(0, Math.min(want, cap));
}

/** "Amount to collect": the price less the credit used, never negative. */
export function amountToCollect(priceCents, creditCents) {
  return Math.max(0, (priceCents || 0) - (creditCents || 0));
}

const HOW = { gcash: "by GCash", cash: "in cash", card_terminal: "by card", bank_transfer: "by bank transfer" };

/** "Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)". */
export function paidLine({ amountCents, currency, method, provider, source, creditCents, discountCents, listCents, code }) {
  const money = source === "credit" ? 0 : amountCents || 0;
  const parts = [];
  if ((creditCents || 0) > 0) parts.push(`${formatMoney(creditCents, currency)} credit`);
  if ((discountCents || 0) > 0) {
    if (code && String(code).trim()) parts.push(`code ${code} (${formatMoney(discountCents, currency)} off)`);
    else if ((listCents || 0) > 0) parts.push(`${Math.round((discountCents * 100) / listCents)}% off (${formatMoney(discountCents, currency)})`);
    else parts.push(`${formatMoney(discountCents, currency)} off`);
  }
  const how = provider === "xendit" ? "online" : HOW[method] ?? null;
  if (money > 0) {
    return `Paid ${formatMoney(money, currency)}${how ? ` ${how}` : ""}${parts.length ? `, with ${parts.join(" and ")}` : ""}`;
  }
  if ((creditCents || 0) > 0) return `Paid with ${parts.join(" and ")}`;
  if (parts.length) return `Free with ${parts.join(" and ")}`;
  return "No charge";
}

/**
 * A receipt's lines: the gross price, the credit used and what was paid in money.
 * A credit-sourced payment (103 (f), 121) carries the whole price as its amount.
 */
export function receiptAmounts({ amountCents, creditCents, discountCents, source }) {
  const credit = creditCents || 0;
  const paid = source === "credit" ? 0 : amountCents || 0;
  const net = source === "credit" ? amountCents || 0 : paid + credit;
  return { gross: net + (discountCents || 0), credit, paid };
}
