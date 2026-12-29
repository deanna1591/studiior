// Types for lib/challenge-reward.mjs (Decision 153).
export type ChallengeReward = {
  kind: string; classes: number; first_day: string | null; last_day: string | null;
  state?: string | null;
} | null | undefined;
export function rewardWords(classes: number | null | undefined): string;
export function rewardDay(iso: string | null | undefined): string;
export function staffRewardStatus(state: string | null | undefined): string | null;
export function memberRewardLine(reward: ChallengeReward, running: boolean): string | null;
export function rewardSummary(reward: ChallengeReward): string | null;
