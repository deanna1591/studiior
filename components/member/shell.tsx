import TabBar from "./tab-bar";
import MemberHeader from "./header";
import PullToRefresh from "./pull-to-refresh";
import UpdatePrompt from "./update-prompt";
import RememberShell from "./remember-shell";
import WaiverStrip from "./waiver-strip";
import { getMemberContext } from "@/lib/auth";
import { themeVars, neutralAccent, type PresetKey } from "@/lib/theme";
import { tabsFor } from "@/lib/creator-shell";
import { currentSide } from "@/lib/app-area-server";
import { showWaiverBanner } from "@/lib/waiver-banner";

/**
 * The member frame. Branded as the studio: its name and, when it has one, its
 * logo. The word "Studiior" does not appear anywhere a member can see it —
 * this is Reform Collective's app, not a tenant of ours wearing our name.
 *
 * brand_color is deliberately not used. It is an arbitrary hex with unverified
 * contrast, and letting it drive text or fills would silently break every
 * ratio this palette was measured for. Identity is carried by the logo and the
 * name.
 */
export default async function MemberShell({
  studioName, logoUrl, title, children, bare = false,
  preset = "warm", accent, openOffers = 0,
  memberName = "", avatarUrl = null, onWaiverPage = false,
}: {
  studioName: string;
  logoUrl: string | null;
  memberName?: string;
  avatarUrl?: string | null;
  title?: string;
  children: React.ReactNode;
  bare?: boolean;
  preset?: PresetKey;
  accent?: string | null;
  /** Live waitlist offers awaiting an answer — the Home tab's badge. */
  openOffers?: number;
  /** The waiver page itself: no banner pointing at the page they are on. */
  onWaiverPage?: boolean;
}) {
  // Scoped to this subtree, not :root — the staff app shares the same stylesheet
  // and must keep Studiior's lime. A studio brands what its members see.
  const vars = themeVars(preset, accent ?? neutralAccent(preset)) as React.CSSProperties;
  // Decision 89 (a): the header's message icon. Read from the cached bootstrap
  // the page already fetched (getMemberContext is React-cache()'d), so this adds
  // no wave. Skipped entirely for a bare frame (signed-out /buy, /checkin).
  const mctx = bare ? null : await getMemberContext();
  // Decision 134 (g): the creator side draws the creator tabs; a shared page
  // (Check in, Account, ...) draws the side this device is on.
  const side = mctx ? currentSide(mctx.bootstrap?.has_creator ?? false) : "member";
  // Decision 144: until they sign, on every screen this frame draws.
  const waiverNeeded = mctx?.bootstrap?.waiver_needed ?? false;
  return (
    <div className="m-page" style={vars}>
      {!bare && (
        <MemberHeader
          studioName={studioName}
          logoUrl={logoUrl}
          memberName={memberName}
          avatarUrl={avatarUrl}
          messagesEnabled={mctx?.bootstrap?.messages_enabled ?? false}
          hasUnreadMessage={mctx?.bootstrap?.has_unread_studio_message ?? false}
        />
      )}
      {!bare && <UpdatePrompt />}
      {showWaiverBanner({ waiverNeeded, bare, onWaiverPage }) && <WaiverStrip />}
      <main className={`m-scroll mx-auto max-w-lg px-4 pb-24 ${bare ? "pt-4" : "pt-1"}`}>
        {title && <h1 className="m-head text-[24px] leading-8 mb-5 text-ink">{title}</h1>}
        {bare ? children : <PullToRefresh>{children}</PullToRefresh>}
      </main>
      <TabBar badges={{ "/": openOffers }} tabs={tabsFor(side) ?? undefined} />
      {/* Decision 126 (b): the cached Book paint draws this same frame (memory only). */}
      {mctx && (
        <RememberShell studioId={mctx.studioId} memberId={mctx.memberId}
          studioName={studioName} logoUrl={logoUrl} memberName={memberName} avatarUrl={avatarUrl}
          messagesEnabled={mctx.bootstrap?.messages_enabled ?? false}
          hasUnreadMessage={mctx.bootstrap?.has_unread_studio_message ?? false}
          openOffers={openOffers} preset={preset} accent={accent ?? null} creatorShell="member" waiverNeeded={waiverNeeded} />
      )}
    </div>
  );
}
