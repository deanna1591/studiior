import Link from "next/link";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { CalendarFeedControl } from "@/components/member/calendar-feed";
import { mintFeed, revokeFeed } from "@/lib/feed-actions";
import PreferencesForm from "./form";
import MarketingSwitch from "@/components/member/marketing-switch";
import { WebOnlyHint } from "@/components/member/install-hint";
import { YourAppLinks } from "@/components/member/app-banner";

export const dynamic = "force-dynamic";

/**
 * Where the unsubscribe link in every email lands.
 *
 * Transactional mail is exempt from unsubscribe rules and three of our templates
 * cannot be switched off at all — but a member who cannot find a way to turn
 * anything off marks the message as spam instead, and those complaints land
 * against a sending domain shared by every studio. One member's annoyance
 * degrades delivery for all of them.
 */
export default async function Settings() {
  const { ctx, supabase, studioName, logoUrl, preset, accent , openOffers, memberName, avatarUrl} = await memberScreen();

  // Two independent reads, in one wave (1 Nov speed pass) — they shared no
  // dependency and were awaited on consecutive lines.
  const [{ data: prefs }, { data: feed }, { data: me }, { data: storeRow }, { data: reminderHours }] = await Promise.all([
    supabase
      .from("notification_preferences")
      .select("booking_email, reminder_email, waitlist_email, credit_expiry_email, milestone_email")
      .eq("member_id", ctx.memberId)
      .maybeSingle(),
    supabase.rpc("calendar_feed_state", { p_studio_id: ctx.studioId, p_kind: "member" }),
    supabase.from("members").select("marketing_opt_in, marketing_unsubscribed_at").eq("id", ctx.memberId).maybeSingle(),
    // Decision 130: the store links, store first when set.
    supabase.from("studios").select("app_store_url, google_play_url, app_banner_name").eq("id", ctx.studioId).maybeSingle(),
    // Audit wording fixes, 7 Dec (10): when class reminders come, from the studio.
    supabase.rpc("studio_reminder_hours", { p_studio_id: ctx.studioId }),
  ]);
  // Decision 114: opted in = opt_in true AND never (or no longer) unsubscribed.
  const marketingOn = !!me?.marketing_opt_in && !me?.marketing_unsubscribed_at;

  // No row means defaults, and every default is on — the same reading
  // notification_wanted() takes in SQL. The screen must not show a member as
  // opted out of something they were never asked about.
  const on = (v: boolean | null | undefined) => v ?? true;
  const feedState = (feed ?? {}) as { active?: boolean; last_used_at?: string | null };

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl} studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}
                 title="Email settings">
      <p className="m-sub mb-5 text-ink-2">
        Choose what {studioName} emails you about. You can change this whenever
        you like.
      </p>

      <PreferencesForm
        reminderHours={reminderHours}
        initial={{
          booking_email: on(prefs?.booking_email),
          reminder_email: on(prefs?.reminder_email),
          waitlist_email: on(prefs?.waitlist_email),
          credit_expiry_email: on(prefs?.credit_expiry_email),
          milestone_email: on(prefs?.milestone_email),
        }}
      />

      <section className="mt-8 border-t border-line pt-5">
        <h2 className="section-label mb-1 text-ink-2">News and offers</h2>
        <MarketingSwitch initial={marketingOn} />
      </section>

      <section className="mt-8 border-t border-line pt-5">
        <h2 className="section-label mb-3 text-ink-2">Your calendar</h2>
        <CalendarFeedControl
          active={feedState.active ?? false}
          lastUsed={feedState.last_used_at ?? null}
          what="your bookings"
          actions={{
            mint:   async () => { "use server"; return mintFeed(ctx.studioId, "member"); },
            revoke: async () => { "use server"; return revokeFeed(ctx.studioId, "member"); },
          }}
        />
      </section>

      <section className="mt-8 border-t border-line pt-5">
        <h2 className="section-label text-ink-2">Always sent</h2>
        <p className="m-sub mt-2 text-ink-2">
          Some emails go out whatever you choose here, because you would be left
          standing outside a locked door without them:
        </p>
        <ul className="m-sub mt-2 space-y-1 text-ink-2">
          <li>· A class you are booked into is cancelled</li>
          <li>· Someone else is teaching a class you are booked into</li>
          <li>· A payment did not go through</li>
          <li>· A message written to you by someone at the studio</li>
        </ul>
      </section>

      {/* Decision 127 (a): not inside the native app. */}
      <WebOnlyHint>
        <section className="mt-8 border-t border-line pt-5">
          <h2 className="section-label mb-2 text-ink-2">Your app</h2>
          <YourAppLinks studioName={studioName} bannerName={storeRow?.app_banner_name ?? null}
                        appStoreUrl={storeRow?.app_store_url ?? null} googlePlayUrl={storeRow?.google_play_url ?? null} />
        </section>
      </WebOnlyHint>

      <Link href="/account" className="m-sub mt-8 block text-ink-2 underline">
        Back to your account
      </Link>
    </MemberShell>
  );
}
