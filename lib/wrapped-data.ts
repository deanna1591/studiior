import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import { buildWrappedSlides, type WrappedCard, type WrappedExtras, type WrappedSelling } from "@/lib/wrapped-slides";
import { buildCoachWrappedSlides, type CoachWrappedExtras } from "@/lib/wrapped-coach-slides";

const FONT_BUCKET = "studio-fonts";

/**
 * Decision 152 (11), build 4 — short-lived links to the studio's own heading
 * font, regular and italic. The files sit in a private bucket; the storage
 * policy lets only that studio's signed-in members and its owners and
 * managers read them, and the link made here lasts an hour. With no font
 * uploaded both are null and the page keeps Instrument Serif.
 */
export async function wrappedFontUrls(
  supabase: SupabaseClient<Database>, extras: Pick<WrappedExtras, "font"> | null,
): Promise<{ regular: string | null; italic: string | null }> {
  const sign = async (path: string | null | undefined) => {
    if (!path) return null;
    const { data } = await supabase.storage.from(FONT_BUCKET).createSignedUrl(path, 3600);
    return data?.signedUrl ?? null;
  };
  const [regular, italic] = await Promise.all([sign(extras?.font?.regular), sign(extras?.font?.italic)]);
  return { regular, italic };
}

/**
 * Decision 152, build 2 — one member's Wrapped, ready to draw.
 *
 * The figures are the card's and only the card's (my_wrapped for the member,
 * wrapped_preview for an owner or manager). Two small reads sit beside it,
 * both of the studio's own public-to-members data: the class types' burn
 * rates (the flames beside "class of the season" and the per-class line) and
 * the top coaches' photos. A coach's poster and Pink or Silver style come with
 * `extras` (build 4); a coach with no poster shows a large face card.
 *
 * Build 3: `selling` (my_wrapped_selling for the member, wrapped_preview_selling
 * for the staff preview) carries the goal mapping, the offer and whether the
 * plan includes bringing a friend; the usual-spot coach's photo is one more
 * small read.
 */
export async function wrappedView(
  supabase: SupabaseClient<Database>, studioId: string, studioName: string, card: WrappedCard | null,
  selling: WrappedSelling | null = null,
  extras: WrappedExtras | null = null,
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
  return buildWrappedSlides({ card, studioName, types: types ?? [], coaches, selling, spotFace, extras });
}

/**
 * Decision 152, build 6 — one coach's Wrapped, ready to draw.
 *
 * The figures are the card's and only the card's (my_coach_wrapped for the
 * coach, wrapped_preview for an owner or manager). One small read sits beside
 * it: the class types' burn rates, for the flames beside the signature class
 * and the per-person line. The coach's own name, photo, poster, Pink or Silver
 * choice, saved goal and the next class's reformers come with `extras`.
 * No pay figure is read here or anywhere on the way.
 */
export async function coachWrappedView(
  supabase: SupabaseClient<Database>, studioId: string, studioName: string, card: WrappedCard | null,
  extras: CoachWrappedExtras | null = null,
) {
  if (!card || card.kind !== "coach" || !card.figures) return null;
  const { data: types } = await supabase.from("class_types").select("name, burn_rate")
    .eq("studio_id", studioId).order("name").order("id");
  return buildCoachWrappedSlides({ card, studioName, types: types ?? [], extras });
}
