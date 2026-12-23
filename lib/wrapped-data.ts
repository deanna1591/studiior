import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import { buildWrappedSlides, type WrappedCard, type WrappedSelling } from "@/lib/wrapped-slides";

/**
 * Decision 152, build 2 — one member's Wrapped, ready to draw.
 *
 * The figures are the card's and only the card's (my_wrapped for the member,
 * wrapped_preview for an owner or manager). Two small reads sit beside it,
 * both of the studio's own public-to-members data: the class types' burn
 * rates (the flames beside "class of the season" and the per-class line) and
 * the top coaches' photos. A coach's poster is the settings build's upload;
 * until then every coach shows a large face card.
 *
 * Build 3: `selling` (my_wrapped_selling for the member, wrapped_preview_selling
 * for the staff preview) carries the goal mapping, the offer and whether the
 * plan includes bringing a friend; the usual-spot coach's photo is one more
 * small read.
 */
export async function wrappedView(
  supabase: SupabaseClient<Database>, studioId: string, studioName: string, card: WrappedCard | null,
  selling: WrappedSelling | null = null,
) {
  if (!card || card.kind !== "member" || !card.figures) return null;
  const f = card.figures as Record<string, unknown>;
  const ids = [f.coach_1_id, f.coach_2_id, f.coach_3_id].filter((x): x is string => typeof x === "string");
  // Build 3: the usual-spot class's coach, for the face on the spot slide.
  const spotId = typeof f.spot_occurrence_id === "string" ? f.spot_occurrence_id : null;
  const [{ data: types }, { data: coachRows }, { data: spotOcc }] = await Promise.all([
    supabase.from("class_types").select("name, burn_rate").eq("studio_id", studioId).order("name").order("id"),
    ids.length
      ? supabase.from("instructors").select("id, avatar_url").eq("studio_id", studioId).in("id", ids)
      : Promise.resolve({ data: [] as { id: string; avatar_url: string | null }[] }),
    spotId
      ? supabase.from("class_occurrences").select("instructor_id").eq("studio_id", studioId).eq("id", spotId).maybeSingle()
      : Promise.resolve({ data: null as { instructor_id: string | null } | null }),
  ]);
  let spotFace: string | null = null;
  if (spotOcc?.instructor_id) {
    const { data: sc } = await supabase.from("instructors").select("avatar_url")
      .eq("studio_id", studioId).eq("id", spotOcc.instructor_id).maybeSingle();
    spotFace = sc?.avatar_url ?? null;
  }
  const coaches: Record<string, { face: string | null; poster: string | null; silver: boolean }> = {};
  for (const c of coachRows ?? []) coaches[c.id] = { face: c.avatar_url ?? null, poster: null, silver: false };
  return buildWrappedSlides({ card, studioName, types: types ?? [], coaches, selling, spotFace });
}
