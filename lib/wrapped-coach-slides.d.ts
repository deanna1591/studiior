import type { WrappedCopy } from "./wrapped-copy";
import type { WrappedCard, WrappedSlide } from "./wrapped-slides";

export type CoachGoalKind = "full_houses" | "first_timers" | "classes";

/** my_coach_wrapped_extras / wrapped_coach_preview_extras (build 6). */
export type CoachWrappedExtras = {
  coach?: {
    id?: string; name?: string | null; first_name?: string | null;
    photo?: string | null; poster?: string | null; silver?: boolean;
  } | null;
  studio_name?: string | null;
  thanks_from?: string | null;
  font?: { regular?: string | null; italic?: string | null } | null;
  goal?: { kind: CoachGoalKind; target: number } | null;
  next_capacity?: number | null;
};

export const COACH_GOALS: { kind: CoachGoalKind; start: number }[];
export const COACH_GOAL_MIN: number;
export const COACH_GOAL_MAX: number;
export const COACH_GOAL_STEP: Record<CoachGoalKind, number>;
export function stepCoachGoal(kind: CoachGoalKind | string, target: number, dir: number): number;

export function buildCoachWrappedSlides(input: {
  card: WrappedCard | null | undefined;
  studioName?: string;
  types?: { name: string; burn_rate: number | null }[];
  extras?: CoachWrappedExtras | null;
  copy?: WrappedCopy;
}): {
  version: "coach"; brand: string; season: string; coach: string; slides: WrappedSlide[];
  shareSummary: Extract<WrappedSlide, { kind: "coachSummary" }>;
} | null;

export function coachWrappedHomeWords(
  home: { kind?: string; title?: string | null; season?: { id?: string; name?: string; ends_on?: string } | null } | null | undefined,
  copy?: WrappedCopy, studioName?: string,
): { banner: string; bannerOpen: string } | null;
