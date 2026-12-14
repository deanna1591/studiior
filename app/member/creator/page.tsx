import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import CreatorView, { type Home } from "./creator-view";
import PushDeniedCard from "@/components/member/push-denied";
import SetPasswordCard from "@/components/member/set-password-card";
import { showPasswordCard } from "@/lib/password-card";
import { redirect } from "next/navigation";
import { currentUserId } from "@/lib/auth";
import { creatorLoginPath, openValue } from "@/lib/creator-open";

export const dynamic = "force-dynamic";

/**
 * Decision 134: the creator's page. This month's creator sessions with seats
 * left (or the "full" line and next month), the booked session, what is done
 * and next and by when in the studio's time zone, the follower count, and the
 * rights paragraph. Everything comes from creator_home (authenticated, own).
 * Decision 134 (f): the body is CreatorView, shared with the staff preview.
 */
export default async function CreatorPage({ searchParams }: { searchParams?: { open?: string | string[] } }) {
  // Decision 134 (l) parts 6 and 7: /creator?open=post, insights, fix or sessions
  // opens at that form or list; a signed-out visitor goes to the login with the
  // full return address and lands back on the same form.
  const open = openValue(searchParams?.open);
  if (!(await currentUserId())) redirect(creatorLoginPath(open));
  const { ctx, supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } = await memberScreen();
  const { data } = await supabase.rpc("creator_home", { p_studio_id: ctx.studioId });
  const home = (data ?? { campaigns: [] }) as unknown as Home;
  // Decision 134 (h): the session's sign-in methods (amr) and the login's
  // password_set mark, from the verified JWT. "Later" is checked in the card.
  // The token's copy of the mark can be older than the login (a card saved in
  // this session), so when the token says "show", the login itself decides:
  // one getUser call, only for a link session without the mark.
  const { data: auth } = await supabase.auth.getClaims();
  let askPassword = showPasswordCard({
    amr: auth?.claims?.amr, meta: auth?.claims?.user_metadata, later: false,
  });
  if (askPassword) {
    const { data: fresh } = await supabase.auth.getUser();
    askPassword = showPasswordCard({ amr: auth?.claims?.amr, meta: fresh.user?.user_metadata, later: false });
  }
  // Decision 134 (b): signed links for the creator's own screenshots (storage
  // RLS lets a creator read only their own folder).
  const paths = home.campaigns.flatMap((c) => [
    ...(c.progress?.post?.uploads ?? []), ...(c.progress?.insights?.uploads ?? [])].map((u) => u.path));
  const thumbs: Record<string, string> = {};
  if (paths.length) {
    const { data: signed } = await supabase.storage.from("creator-uploads").createSignedUrls(paths, 3600);
    for (const s of signed ?? []) if (s.path && s.signedUrl) thumbs[s.path] = s.signedUrl;
  }
  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl}
                 studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}
                 title="Creator Collab">
      {/* Decision 134 (h): signed in by link, no password yet. */}
      {askPassword && <SetPasswordCard />}
      {/* Decision 128 (b): the phone refused notifications (store app only). */}
      <PushDeniedCard appName={studioName} />
      <CreatorView home={home} thumbs={thumbs} studioId={ctx.studioId} fallbackTz={ctx.timeZone} fallbackFormat={ctx.timeFormat} open={open} />
    </MemberShell>
  );
}
