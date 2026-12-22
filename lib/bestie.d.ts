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
export type BestieMoney = {
  id: string; cutoff_at: string | null; cutoff_when: string | null; settled: boolean;
  settled_cents: number | null; paid_cents: number; owed_cents: number; credited_cents: number;
  released_seats: number; can_pay: boolean; can_cancel: boolean; currency: string;
};
export function bestieMoneyLines(money: BestieMoney | null | undefined, fmt: (cents: number) => string): string[];
export function bestieOwesLabel(owedCents: number | null | undefined, fmt: (cents: number) => string): string;
export const BESTIE_COLLECT_METHODS: { value: string; label: string }[];
export const BESTIE_FLYER_TAG: "flyer";
export const BESTIE_TAG_COOKIE: string;
export const BESTIE_TAG_COOKIE_DAYS: number;
export function bestieTag(value: unknown): "flyer" | null;
export function bestiePath(tag: unknown): string;
export function bestieFlyerLink(origin: string | null | undefined): string;
export function bestieAuthLinks(tag: unknown): { signup: string; login: string };
export const BESTIE_SIGNED_OUT: { title: string; lead: string; points: string[]; signup: string; login: string };
export const BESTIE_NOT_ON: { title: string; body: string; button: string; href: string };
export type BestieSalesStats = {
  shown: boolean; currency?: string; groups?: number; cancelled?: number; students?: number;
  income_cents?: number; credit_cents?: number; owed_cents?: number; people?: number; returned?: number;
  flyer_groups?: number; flyer_signups?: number;
};
export type BestieTopSchool = { school: string; students: number };
export function bestieTopSchools(list: unknown): BestieTopSchool[];
export function bestieCardRows(stats: BestieSalesStats | null | undefined, fmt: (cents: number) => string): { label: string; value: string }[];
