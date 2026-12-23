import { redirect } from "next/navigation";
import { memberScreen } from "@/lib/member";
import { wrappedView } from "@/lib/wrapped-data";
import { wrappedFontClass } from "@/lib/wrapped-fonts";
import { WRAPPED_COPY } from "@/lib/wrapped-copy";
import type { WrappedCard } from "@/lib/wrapped-slides";
import WrappedPlayer from "@/components/wrapped/wrapped-player";

export const dynamic = "force-dynamic";

/**
 * Decision 152, build 2 — the member's own Wrapped, full screen.
 *
 * my_wrapped decides who sees it: it returns a card only while a season is
 * published and still shown, and only for an eligible member (1 or more
 * checked-in classes, not a staff login, not a test account). Everybody else,
 * and everybody while the season is a draft or paused, is sent Home, so the
 * address shows nothing to someone who should not have one.
 */
export default async function MemberWrappedPage() {
  const { ctx, supabase, studioName, logoUrl } = await memberScreen({ deferAvatar: true });
  const { data } = await supabase.rpc("my_wrapped", { p_studio_id: ctx.studioId });
  const view = await wrappedView(supabase, ctx.studioId, studioName, (data ?? null) as WrappedCard | null);
  if (!view) redirect("/");

  return (
    <div className={wrappedFontClass}>
      <WrappedPlayer slides={view.slides} brand={view.brand} logoUrl={logoUrl}
                     exitHref="/" bookHref="/book" labels={WRAPPED_COPY.chrome} />
    </div>
  );
}
