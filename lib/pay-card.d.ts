export type PayCard = {
  base_rate_cents: number;
  per_head_rate_cents: number;
  per_head_threshold: number;
  full_house_total_cents?: number | null;
  full_house_bonus_cents?: number | null;
};
export function classPayFor(card: PayCard, heads: number, capacity: number): number;
export function workedLine(card: PayCard, capacity: number, money: (cents: number) => string): string;
