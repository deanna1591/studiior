import { redirect } from "next/navigation";
import { instructorScreen } from "@/lib/instructor";
import { coachWrappedView, wrappedFontUrls } from "@/lib/wrapped-data";
import { wrappedFontClass } from "@/lib/wrapped-fonts";
import { WRAPPED_COPY } from "@/lib/wrapped-copy";
import type { WrappedCard } from "@/lib/wrapped-slides";
import type { CoachWrappedExtras } from "@/lib/wrapped-coach-slides";
import { coachShareFooter } from "@/lib/wrapped-share";
import { saveCoachGoal } from "./actions";
import WrappedPlayer from "@/components/wrapped/wrapped-player";

export const dynamic = "force-dynamic";

/**
 * Decision 152, build 6 — the coach's own Wrapped, full screen.
 *
 * my_coach_wrapped decides who sees it: it returns a card only while the
 * season is published to coaches, not paused and still shown, and only for a
 * coach with classes in it, and only ever that coach's own figures. Everybody
 * else is sent to the coach app's home, so the address shows nothing to
 * someone who should not have one. Publishing to members does not open this
 * page, and publishing to coaches does not open the member one.
 */
export default async function CoachWrappedPage() {
  const { ctx, supabase } = await instructorScreen("/instructor/wrapped");
  const { data } = await supabase.rpc("my_coach_wrapped", { p_studio_id: ctx.studio_id });
  const card = (data ?? null) as WrappedCard | null;
  if (!card || card.kind !== "coach" || !card.figures) redirect("/instructor");

  const nextId = (card.figures as Record<string, unknown>).next_occurrence_id;
  const [{ data: extraData }, { data: studio }] = await Promise.all([
    supabase.rpc("my_coach_wrapped_extras", {
      p_studio_id: ctx.studio_id, p_next_occurrence_id: typeof nextId === "string" ? nextId : undefined,
    }),
    // The studio's Instagram handle, for the foot of a shared image.
    supabase.from("studios").select("instagram_handle").eq("id", ctx.studio_id).maybeSingle(),
  ]);
  const extras = (extraData ?? null) as CoachWrappedExtras | null;
  const view = await coachWrappedView(supabase, ctx.studio_id, ctx.studio_name, card, extras);
  if (!view) redirect("/instructor");
  const font = await wrappedFontUrls(supabase, extras);
  const studioId = ctx.studio_id;

  return (
    <div className={wrappedFontClass}>
      <WrappedPlayer slides={view.slides} brand={view.brand} logoUrl={ctx.logo_url}
                     exitHref="/instructor" bookHref={WRAPPED_COPY.share.link} labels={WRAPPED_COPY.chrome}
                     serifUrl={font.regular} serifItalicUrl={font.italic}
                     onSaveGoal={async (kind: string, target: number) => { "use server"; return saveCoachGoal(studioId, kind, target); }}
                     share={{ summary: view.shareSummary, season: view.season, labels: WRAPPED_COPY.share,
                              ...coachShareFooter({ handle: studio?.instagram_handle, copy: WRAPPED_COPY, coach: view.coach }) }} />
    </div>
  );
}
