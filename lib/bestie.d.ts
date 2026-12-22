export type BestieOffer = {
  price_pair_cents?: number | null;
  price_group_cents?: number | null;
  regular_cents?: number | null;
};
export const BESTIE_MIN: number;
export const BESTIE_MAX: number;
export function bestiePriceEach(size: number, offer: BestieOffer | null | undefined): number | null;
export function bestieTotal(size: number, offer: BestieOffer | null | undefined): number | null;
export function bestieSizes(free: number): number[];
export function bestieSaving(size: number, offer: BestieOffer | null | undefined): number | null;
export function bestieJoinPath(token: string): string;
export function bestieClaimMessage(reason: string | null | undefined): string;
export function bestieFreeFirstNote(count: number, feeText?: string | null): string;
