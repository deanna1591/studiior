// Types for the pure intro-offer helpers in lib/intro-offer.mjs (Decision 88 (g)).

export function hideUsedIntro<T extends { type: string }>(
  plans: T[] | null | undefined,
  trialUsed: boolean | null | undefined,
): T[];

export function usedIntroRedirect(
  plan: { type: string } | null | undefined,
  trialUsed: boolean | null | undefined,
): "/buy" | null;
