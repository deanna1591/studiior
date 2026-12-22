import { cache } from "react";
import { createClient } from "@/lib/supabase/server";

/**
 * Decision 126 (c) part 3: the studio_settings columns a staff screen reads,
 * fetched ONCE per render. The staff shell asked for this row twice (the
 * Challenges and Pay rail items) and the Schedule page a third time; React's
 * cache() shares one request between them for the life of the render and no
 * longer. Same table, same caller, same row-level rule as before.
 */
export const staffSettings = cache(async (studioId: string) => {
  const supabase = createClient();
  const { data } = await supabase.from("studio_settings")
    .select("challenges_enabled, guarantees_enabled, core_unmet_pay_cents, flex_enabled, unstaffed_deadline_hours, week_starts_on, assignment_confirmations, free_first_class_enabled, open_time, close_time, bestie_enabled")
    .eq("studio_id", studioId).maybeSingle();
  return data;
});
