export function creditToUse(balanceCents: number, priceCents: number, requestedCents?: number | null): number;
export function amountToCollect(priceCents: number, creditCents: number): number;
export function paidLine(x: {
  amountCents: number; currency: string; method?: string | null; provider?: string | null;
  source?: string | null; creditCents?: number | null; discountCents?: number | null;
  listCents?: number | null; code?: string | null;
}): string;
export function receiptAmounts(x: {
  amountCents: number; creditCents?: number | null; discountCents?: number | null; source?: string | null;
}): { gross: number; credit: number; paid: number };
