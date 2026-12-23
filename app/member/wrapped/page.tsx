import { redirect } from "next/navigation";
import { memberScreen } from "@/lib/member";
import { wrappedView, wrappedFontUrls } from "@/lib/wrapped-data";
import { wrappedFontClass } from "@/lib/wrapped-fonts";
import { WRAPPED_COPY } from "@/lib/wrapped-copy";
import type { WrappedCard, WrappedExtras, WrappedSelling } from "@/lib/wrapped-slides";
import { shareFooter } from "@/lib/wrapped-share";
import { openWrapped } from "./actions";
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
  // Build 3: the selling data is a read. The offer itself starts only when the
  // page is really on the member's screen (the player calls openWrapped).
  // Build 4: the extras are the season's own thank-you words, each coach's
  // poster and style, the studio's heading font and whether the plan renews
  // by itself. Nothing for anyone my_wrapped has nothing for.
  // Build 5: the studio's Instagram handle, for the foot of a shared image. A
  // member already reads their own studio's row; with no handle the line is left out.
  const [{ data }, { data: selling }, { data: extraData }, { data: studio }] = await Promise.all([
    supabase.rpc("my_wrapped", { p_studio_id: ctx.studioId }),
    supabase.rpc("my_wrapped_selling", { p_studio_id: ctx.studioId }),
    supabase.rpc("my_wrapped_extras", { p_studio_id: ctx.studioId }),
    supabase.from("studios").select("instagram_handle").eq("id", ctx.studioId).maybeSingle(),
  ]);
  const extras = (extraData ?? null) as WrappedExtras | null;
  const view = await wrappedView(supabase, ctx.studioId, studioName, (data ?? null) as WrappedCard | null,
                                 (selling ?? null) as WrappedSelling | null, extras);
  if (!view) redirect("/");
  const font = await wrappedFontUrls(supabase, extras);

  return (
    <div className={wrappedFontClass}>
      <WrappedPlayer slides={view.slides} brand={view.brand} logoUrl={logoUrl}
                     exitHref="/" bookHref="/book" labels={WRAPPED_COPY.chrome} onOpen={openWrapped}
                     serifUrl={font.regular} serifItalicUrl={font.italic}
                     share={{ summary: view.shareSummary, season: view.season, labels: WRAPPED_COPY.share,
                              ...shareFooter({ handle: studio?.instagram_handle, copy: WRAPPED_COPY }) }} />
    </div>
  );
}
