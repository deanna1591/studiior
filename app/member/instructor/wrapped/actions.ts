"use server";

import { createClient } from "@/lib/supabase/server";
import { COACH_GOALS, COACH_GOAL_MAX, COACH_GOAL_MIN } from "@/lib/wrapped-coach-slides";

/**
 * Decision 152, build 6 — the coach saves their goal.
 *
 * wrapped_coach_set_goal decides everything: only a coach with a Wrapped in a
 * season that is published to coaches and not paused, and only their own row.
 * One goal per coach and season; saving again changes it.
 */
export async function saveCoachGoal(studioId: string, kind: string, target: number): Promise<boolean> {
  if (!COACH_GOALS.some((g) => g.kind === kind)) return false;
  if (!Number.isInteger(target) || target < COACH_GOAL_MIN || target > COACH_GOAL_MAX) return false;
  const { data, error } = await createClient().rpc("wrapped_coach_set_goal", {
    p_studio_id: studioId, p_kind: kind, p_target: target,
  });
  return !error && !!data;
}
