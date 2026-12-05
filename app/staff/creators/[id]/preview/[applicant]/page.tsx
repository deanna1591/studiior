import Link from "next/link";
import { notFound } from "next/navigation";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied } from "@/components/ui";
import { themeVars, neutralAccent, type PresetKey } from "@/lib/theme";
import CreatorView, { type Home } from "@/app/member/creator/creator-view";

export const dynamic = "force-dynamic";

type Preview = Home & { applicant_name?: string; no_account?: boolean; shell?: string };

/**
 * Decision 134 (f): "Preview as creator". The owner or a manager sees exactly
 * the page the creator sees (creator_home_preview returns creator_home's
 * shape for that applicant), drawn in the studio's member theme, with every
 * button, form and link inert. For support; it changes nothing.
 */
export default async function PreviewAsCreator({ params }: { params: { id: string; applicant: string } }) {
  const screen = await staffScreen("/creators");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Creators"><Denied what="Creator Collab" role={ctx.role} /></AppShell>;
  }
  const [{ data, error }, { data: studio }] = await Promise.all([
    supabase.rpc("creator_home_preview", { p_applicant_id: params.applicant }),
    supabase.from("studios").select("theme_preset, accent_color, timezone").eq("id", ctx.studioId).maybeSingle(),
  ]);
  if (error || !data) notFound();
  const home = data as unknown as Preview;
  const paths = home.campaigns.flatMap((c) => [
    ...(c.progress?.post?.uploads ?? []), ...(c.progress?.insights?.uploads ?? [])].map((u) => u.path));
  const thumbs: Record<string, string> = {};
  if (paths.length) {
    const { data: signed } = await supabase.storage.from("creator-uploads").createSignedUrls(paths, 3600);
    for (const s of signed ?? []) if (s.path && s.signedUrl) thumbs[s.path] = s.signedUrl;
  }
  const preset = (studio?.theme_preset ?? "warm") as PresetKey;
  const vars = themeVars(preset, studio?.accent_color ?? neutralAccent(preset)) as React.CSSProperties;
  const shellWord = home.shell === "prize" ? "prize shell: Creator, Book, Check in, Account"
    : home.shell === "creator" ? "creator shell: Creator, Check in, Account"
    : "member app, with this page under Account and on Home";

  return (
    <AppShell {...shell} title={`Preview as creator: ${home.applicant_name ?? ""}`}>
      <p className="mb-3 text-[13px] text-ink-2">
        <Link href={`/creators/${params.id}#applicants`} className="underline underline-offset-4">Back to the campaign</Link>
      </p>
      <div className="mb-4 max-w-lg rounded border border-line bg-surface px-3.5 py-2.5 text-[13px] text-ink" role="note"
           data-testid="preview-banner">
        Preview, nothing here can be changed.
        {home.shell && <span className="block text-[12px] text-ink-3">They see the {shellWord}.</span>}
      </div>
      {home.no_account ? (
        <p className="text-[13px] text-ink-2">{home.applicant_name ?? "This creator"} has not signed in yet, so there is no creator page to show.</p>
      ) : (
        <div className="m-page max-w-lg rounded-[24px] px-4 py-5" style={vars} data-testid="creator-preview">
          {/* Inert: a disabled fieldset turns off every control; links take no pointer. */}
          <fieldset disabled className="min-w-0 [&_a]:pointer-events-none" aria-disabled="true">
            <h1 className="m-head mb-5 text-[24px] leading-8 text-ink">Creator Collab</h1>
            <CreatorView home={home} thumbs={thumbs} studioId={ctx.studioId}
                         fallbackTz={studio?.timezone ?? "UTC"} fallbackFormat="24h" />
          </fieldset>
        </div>
      )}
    </AppShell>
  );
}
