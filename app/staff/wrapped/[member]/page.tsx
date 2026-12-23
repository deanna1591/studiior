import { notFound } from "next/navigation";
import { staffScreen } from "@/lib/screen";
import { isManagerUp } from "@/lib/auth";
import { AppShell, Denied } from "@/components/ui";
import { wrappedView } from "@/lib/wrapped-data";
import { wrappedFontClass } from "@/lib/wrapped-fonts";
import { WRAPPED_COPY } from "@/lib/wrapped-copy";
import type { WrappedCard, WrappedSelling } from "@/lib/wrapped-slides";
import WrappedPlayer from "@/components/wrapped/wrapped-player";

export const dynamic = "force-dynamic";

/**
 * Decision 152, build 2 — one member's Wrapped, as that member would see it,
 * for an owner or manager. The same player and the same slide builder as the
 * member's own page; only the reader differs (wrapped_preview, which refuses
 * anyone who is not an owner or manager of the season's studio) and the
 * booking button, which only explains itself here.
 */
export default async function WrappedMemberPreview({
  params, searchParams,
}: { params: { member: string }; searchParams: { season?: string } }) {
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
  if (!uuid.test(params.member) || !uuid.test(searchParams.season ?? "")) notFound();

  // Build 3: the selling slides show the season's settings with a sample
  // countdown. wrapped_preview_selling writes nothing: no offer, no code.
  const [{ data }, { data: selling }, { data: studio }] = await Promise.all([
    supabase.rpc("wrapped_preview", { p_season_id: searchParams.season!, p_kind: "member", p_subject_id: params.member }),
    supabase.rpc("wrapped_preview_selling", { p_season_id: searchParams.season!, p_member_id: params.member }),
    supabase.from("studios").select("logo_url").eq("id", ctx.studioId).maybeSingle(),
  ]);
  const view = await wrappedView(supabase, ctx.studioId, ctx.studioName, (data ?? null) as WrappedCard | null,
                                 (selling ?? null) as WrappedSelling | null);
  if (!view) notFound();

  return (
    <div className={wrappedFontClass}>
      <WrappedPlayer slides={view.slides} brand={view.brand} logoUrl={studio?.logo_url ?? null}
                     exitHref={`/wrapped?season=${searchParams.season}`} bookHref={null}
                     previewNote={WRAPPED_COPY.chrome.previewNote} labels={WRAPPED_COPY.chrome} />
    </div>
  );
}
