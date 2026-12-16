import AiUsageLine from "@/components/dashboard/ai-usage-line";
import { Suspense } from "react";
import { isManagerUp } from "@/lib/auth";
import type { createClient } from "@/lib/supabase/server";
import { staffScreen } from "@/lib/screen";
import { dayMonthParts } from "@/lib/time";
import { AppShell, Denied } from "@/components/ui";
import { growthProposals, growthMonday } from "@/lib/dashboard";
import RetentionBoard, { type RetentionRow } from "./board";
import WantedSection from "./wanted";
import LandOnHash from "@/components/staff/land-on-hash";
import type { ExtraClass } from "@/lib/retention-groups";
import { staffSettings } from "@/lib/studio-settings";
import DemandActionsList from "./demand-list";
import { promoteOnly, type DemandLayer } from "@/lib/demand";
import ClassPlanSection from "./class-plan";
import OwnerOverviewSection, { OverviewWait } from "./owner-overview";
import ActionListSection, { ActionListWait } from "@/components/dashboard/action-list-section";
import type { ClassPlan } from "@/lib/class-plan";
import Link from "next/link";
import { shortDate } from "@/lib/auto-renew";

export const dynamic = "force-dynamic";

/** What the Schedule's Add class sheet needs, read only when a row can open it. */
async function addClassSheet(supabase: ReturnType<typeof createClient>, studioId: string, timeZone: string) {
  const [{ data: types }, { data: rooms }, { data: coaches }, settings] = await Promise.all([
    supabase.from("class_types").select("id, name, duration_minutes, default_capacity").eq("studio_id", studioId).eq("status", "active").order("name"),
    supabase.from("rooms").select("id, name, capacity").eq("studio_id", studioId).eq("status", "active").order("name"),
    supabase.from("instructors").select("id, display_name").eq("studio_id", studioId).eq("status", "active").order("display_name"),
    staffSettings(studioId),
  ]);
  return {
    classTypes: types ?? [], rooms: rooms ?? [], instructors: (coaches ?? []).map((c) => ({ id: c.id, name: c.display_name })),
    coreEnabled: settings?.guarantees_enabled ?? false, flexEnabled: settings?.flex_enabled ?? false,
    assignmentConfirmations: settings?.assignment_confirmations ?? false, timeZone,
  };
}

/**
 * Decision 78a — "Free class, not yet converted". A member who took their free
 * class and has not bought: their class date, days since, instructor, intro
 * window end, and any open retention task with a copyable Viber message.
 * Manager-up, or a front desk the studio routes tasks to. The RPC enforces the
 * same gate, so a stale page cannot act around it.
 */
export default async function RetentionScreen({ searchParams }: { searchParams: { history?: string } }) {
  const screen = await staffScreen("/retention");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  const manager = isManagerUp(ctx.role);
  const { data: setting } = await supabase.from("studio_settings")
    .select("retention_tasks_to").eq("studio_id", ctx.studioId).maybeSingle();
  const routedToDesk = setting?.retention_tasks_to === "front_desk";
  if (!manager && !(ctx.role === "front_desk" && routedToDesk)) {
    return <AppShell {...shell} title="Retention"><Denied what="retention" role={ctx.role} /></AppShell>;
  }

  const [{ data }, { data: outcomesData }, { data: studio }, { data: aiSetting },
         { data: bounced }, { data: failures }, growth, { data: payFailedRaw }, demand, planRes, extrasRes] = await Promise.all([
    supabase.rpc("retention_board", { p_studio_id: ctx.studioId }),
    supabase.rpc("retention_outcomes", { p_studio_id: ctx.studioId }),
    supabase.from("studios").select("name").eq("id", ctx.studioId).maybeSingle(),
    supabase.from("studio_settings").select("ai_drafts_enabled").eq("studio_id", ctx.studioId).maybeSingle(),
    // Decision 113: the Email bounced chip, and the daily delivery check.
    supabase.from("members").select("id").eq("studio_id", ctx.studioId).neq("email_status", "valid"),
    supabase.rpc("email_delivery_failures", { p_studio_id: ctx.studioId }),
    // Decision 106: the week's growth row, for the members booked often but not lately.
    manager ? growthProposals(supabase, ctx.studioId, growthMonday(ctx.timeZone)) : Promise.resolve(null),
    // Decision 131: automatic renewals whose charge failed.
    supabase.rpc("retention_payment_failed", { p_studio_id: ctx.studioId }),
    // Decision 137: the timetable actions, the list view of the Demand layer.
    manager ? supabase.rpc("demand_layer", { p_studio_id: ctx.studioId }) : Promise.resolve(null),
    // Decision 147: what each slot earns and the moves. Decision 149: the week in
    // words is the review's, at the top, so there is one text and not two.
    manager ? supabase.rpc("class_plan", { p_studio_id: ctx.studioId }) : Promise.resolve(null),
    // Decision 106 (b): the slots that keep running full, and a class for each.
    manager ? supabase.rpc("class_extras", { p_studio_id: ctx.studioId }) : Promise.resolve(null),
  ]);
  const extras = (extrasRes?.data ?? []) as unknown as ExtraClass[];
  const sheet = extras.some((e) => e.suggestion) ? await addClassSheet(supabase, ctx.studioId, ctx.timeZone) : null;
  const payFailed = (payFailedRaw ?? []) as { member_id: string; member_name: string | null; plan_name: string;
    attempts: number; blocked: boolean; reason: string | null; next_try: string | null; failed_at: string | null }[];
  const bouncedSet = new Set(((bounced ?? []) as { id: string }[]).map((b) => b.id));
  const failTotal = ((failures ?? []) as { n: number }[]).reduce((s, f) => s + (f.n ?? 0), 0);
  const failParts = ((failures ?? []) as { reason: string; n: number }[])
    .map((f) => `${f.n} ${f.reason}`);
  const aiDrafts = aiSetting?.ai_drafts_enabled ?? false;
  const outcomes = (outcomesData as { contacted: number; came_back: number } | null)
    ?? { contacted: 0, came_back: 0 };
  const fmt = (iso: string | null) => {
    if (!iso) return null;
    const { day, month } = dayMonthParts(iso, ctx.timeZone);
    return `${day} ${month}`;
  };
  // expires_on is a plain date (no tz); format in UTC so it reads as the day it is.
  const fmtDate = (d: string | null) =>
    d ? new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: "UTC" })
          .format(new Date(`${d}T00:00:00Z`)) : null;
  const rows: RetentionRow[] = (data ?? []).map((r: any) => ({
    section: r.section,
    member_id: r.member_id,
    member_name: r.member_name,
    phone: r.phone,
    class_label: fmt(r.class_at) ?? "—",
    days_since: r.days_since,
    instructor_name: r.instructor_name || null,
    offer_label: fmt(r.offer_ends),
    plan_name: r.plan_name ?? null,
    date_label: fmtDate(r.expires_on),
    reason: r.reason ?? null,
    task_id: r.task_id,
    task_status: r.task_status,
    suggested_message: r.suggested_message,
    last_contact_at: r.last_contact_at ?? null,
    last_contact_method: r.last_contact_method ?? null,
    outcome: r.outcome ?? null,
    outcome_days: r.outcome_days ?? null,
    email_bounced: bouncedSet.has(r.member_id),
  }));

  return (
    <AppShell {...shell} title="Retention">
      <LandOnHash />
      {/* Decision 149: what is worth doing this week, with the projection and the results. */}
      {manager && <Suspense fallback={<ActionListWait />}><ActionListSection supabase={supabase} studioId={ctx.studioId} full /></Suspense>}
      {/* Decision 148: the studio at a glance. Owners and managers, and after the page itself. */}
      {manager && (
        <Suspense fallback={<OverviewWait title="Studio overview" />}>
          <OwnerOverviewSection supabase={supabase} studioId={ctx.studioId} all={searchParams.history === "all"} />
        </Suspense>
      )}
      {/* Decision 150: only when the cap is reached. */}
      {manager && <Suspense fallback={null}><AiUsageLine supabase={supabase} studioId={ctx.studioId} pausedOnly /></Suspense>}
      <p className="mb-4 max-w-2xl text-[13px] leading-[20px] text-ink-2">
        Who needs a nudge. Click a member to see them and reach out — email, Viber, a call —
        then watch whether they come back.
      </p>
      {failTotal > 0 && (
        <p className="mb-4 rounded-lg px-3 py-2 text-[13px] font-medium"
           style={{ background: "var(--amber-tint)", color: "var(--ink)" }}>
          In the last day, {failTotal} {failTotal === 1 ? "email" : "emails"} failed to send
          {failParts.length > 0 ? ` (${failParts.join(", ")})` : ""}.
        </p>
      )}
      {manager && planRes?.data && (
        <ClassPlanSection plan={planRes.data as unknown as ClassPlan} timeFormat={ctx.timeFormat === "12h" ? "12h" : "24h"} />
      )}
      {manager && planRes?.error && (
        <p className="mb-6 rounded-lg px-3 py-2 text-[13px]" style={{ background: "var(--amber-tint)", color: "var(--ink)" }}>The class plan did not load. Refresh to try again.</p>
      )}
      {manager && demand?.data && (
        <DemandActionsList layer={promoteOnly(demand.data as unknown as DemandLayer)}
                           timeFormat={ctx.timeFormat === "12h" ? "12h" : "24h"} currency={ctx.currency} />
      )}
      {manager && !extrasRes?.error && <WantedSection rows={extras} sheet={sheet} timeFormat={ctx.timeFormat === "12h" ? "12h" : "24h"} />}
      {/* Decision 131: a failed automatic renewal, with the reason and the next try. */}
      {payFailed.length > 0 && (
        <section className="s-card mb-6 p-5" data-testid="payment-failed">
          <h2 className="s-head mb-1">Payment failed</h2>
          <p className="mb-3 text-[12px] leading-4 text-ink-3">Automatic renewals that could not charge the saved method. Nothing is cancelled; the member can pay now or update their method.</p>
          <ul className="divide-y divide-line">
            {payFailed.map((r) => (
              <li key={r.member_id + r.plan_name} className="flex items-start justify-between gap-3 py-2.5">
                <span className="min-w-0">
                  <Link href={`/members/${r.member_id}#membership`} className="block text-[14px] font-medium leading-5 text-ink underline-offset-4 hover:underline">
                    {r.member_name ?? "Member"}
                  </Link>
                  <span className="block text-[12px] leading-4 text-ink-2">
                    {r.plan_name} · {(r.reason ?? "declined").replace(/_/g, " ").toLowerCase()} · {r.attempts} of 3 tries
                  </span>
                </span>
                <span className="shrink-0 text-right text-[12px] leading-4 text-ink-2">
                  {r.blocked ? "Booking paused" : r.next_try ? <>Next try <span className="num text-ink">{shortDate(r.next_try)}</span></> : null}
                </span>
              </li>
            ))}
          </ul>
        </section>
      )}
      <RetentionBoard rows={rows} nudge={growth?.payload?.nudge ?? []} manager={manager} studioId={ctx.studioId}
        studioName={studio?.name ?? "your studio"} aiDrafts={aiDrafts} outcomes={outcomes} />
    </AppShell>
  );
}
