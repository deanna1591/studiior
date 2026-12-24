export type LiveOffer = {
  code: string; plan_ids: string[]; offer_line?: string; ends_label?: string; expires_at?: string;
  pct?: number | null; source?: string;
  plan_codes?: Record<string, string>;
  more?: LiveOffer[];
};
export function offerCodeFor(offer: LiveOffer | null | undefined, planId: string | null | undefined): string | null;
export function offersIn(offer: LiveOffer | null | undefined): LiveOffer[];
export function isWrappedCode(offer: LiveOffer | null | undefined, code: string | null | undefined): boolean;
export function wrappedOfferNote(
  offer: LiveOffer | null | undefined, code: string | null | undefined,
  plan: { name?: string | null; type?: string | null; billing_interval?: string | null; billing_interval_count?: number | null } | null | undefined,
): string | null;
export function isOfferCode(offer: LiveOffer | null | undefined, code: string | null | undefined): boolean;
export function betterOfTwo(
  offerPreview: { ok?: boolean; applied?: boolean; priceCents?: number | null } | null | undefined,
  typedPreview: { ok?: boolean; applied?: boolean; priceCents?: number | null } | null | undefined,
): "offer" | "typed" | "none";
