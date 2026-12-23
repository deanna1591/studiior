import { notFound } from "next/navigation";
import { staffScreen } from "@/lib/screen";
import { isManagerUp } from "@/lib/auth";
import { AppShell, Denied } from "@/components/ui";
import { coachWrappedView, wrappedFontUrls } from "@/lib/wrapped-data";
import { wrappedFontClass } from "@/lib/wrapped-fonts";
import { WRAPPED_COPY } from "@/lib/wrapped-copy";
import type { WrappedCard } from "@/lib/wrapped-slides";
import type { CoachWrappedExtras } from "@/lib/wrapped-coach-slides";
import { coachShareFooter } from "@/lib/wrapped-share";
import WrappedPlayer from "@/components/wrapped/wrapped-player";

export const dynamic = "force-dynamic";

/**
 * Decision 152, build 6 — one coach's Wrapped, as that coach would see it, for
 * an owner or manager, whatever the coach state. The same player and the same
 * slide builder as the coach's own page; only the readers differ
 * (wrapped_preview and wrapped_coach_preview_extras, which refuse anyone who
 * is not an owner or manager of the season's studio). The regulars are shown
 * here for the owner's review. Nothing is saved from a preview: "Set my goal"
 * and "Book with Coach" only explain themselves.
 */
export default async function WrappedCoachPreview({
  params, searchParams,
}: { params: { instructor: string }; searchParams: { season?: string } }) {
  const screen = await staffScreen("/wrapped");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Wrapped preview">
        <Denied what="The Wrapped preview" role={ctx.role} />
      </AppShell>
    );
  }

  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if (!uuid.test(params.instructor) || !uuid.test(searchParams.season ?? "")) notFound();

  const [{ data }, { data: studio }] = await Promise.all([
    supabase.rpc("wrapped_preview", { p_season_id: searchParams.season!, p_kind: "coach", p_subject_id: params.instructor }),
    supabase.from("studios").select("logo_url, instagram_handle").eq("id", ctx.studioId).maybeSingle(),
  ]);
  const card = (data ?? null) as WrappedCard | null;
  if (!card || card.kind !== "coach" || !card.figures) notFound();
  const nextId = (card.figures as Record<string, unknown>).next_occurrence_id;
  const { data: extraData } = await supabase.rpc("wrapped_coach_preview_extras", {
    p_season_id: searchParams.season!, p_instructor_id: params.instructor,
    p_next_occurrence_id: typeof nextId === "string" ? nextId : undefined,
  });
  const extras = (extraData ?? null) as CoachWrappedExtras | null;
  const view = await coachWrappedView(supabase, ctx.studioId, ctx.studioName, card, extras);
  if (!view) notFound();
  const font = await wrappedFontUrls(supabase, extras);

  return (
    <div className={wrappedFontClass}>
      <WrappedPlayer slides={view.slides} brand={view.brand} logoUrl={studio?.logo_url ?? null}
                     exitHref={`/wrapped?season=${searchParams.season}`} bookHref={null}
                     previewNote={WRAPPED_COPY.coach.goal.preview} labels={WRAPPED_COPY.chrome}
                     serifUrl={font.regular} serifItalicUrl={font.italic}
                     share={{ summary: view.shareSummary, season: view.season, labels: WRAPPED_COPY.share,
                              ...coachShareFooter({ handle: studio?.instagram_handle, copy: WRAPPED_COPY, coach: view.coach }) }} />
    </div>
  );
}
