import Link from "next/link";
import { isSoldOut, soldLine, SOLD_OUT_CHIP } from "@/lib/plan-sold";
import { saleChip } from "@/lib/plan-sale";
import { reminderPath, windowState } from "@/lib/plan-ics";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, Empty, Rows, SectionLabel } from "@/components/ui";
import { PLAN_TYPE_LABEL, formatMoney, type PlanType } from "@/lib/plans";
import PlansReorder, { type ReorderPlan } from "@/components/staff/plans-reorder";
import WebsiteLink from "./[id]/website-link";
import { staffMemberOrigin } from "@/lib/member-urls-server";

export const dynamic = "force-dynamic";

export default async function PlansList() {
  const screen = await staffScreen("/plans");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  // Permissions §9: creating and editing plans is Owner and Manager. Front
  // desk sells them, which is a different right, and this is the screen where
  // they are changed. The refusal that counts is plans_manager_write — every
  // write below is refused by the policy whatever this page chooses to show.
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Plans"><Denied what="Managing plans" role={ctx.role} /></AppShell>;
  }

  const [{ data: plans }, { data: memberships }, { data: seats }, { data: studioRow }] = await Promise.all([
    supabase
      .from("membership_plans")
      .select("id, name, type, price_cents, currency, status, visibility, credits, credits_per_period, validity_days, billing_interval, group_size, sort_order, featured, badge, sale_starts_at, sale_ends_at")
      .order("status").order("sort_order").order("name"),
    supabase.from("memberships").select("plan_id, status"),
    // Decision 24. Empty for a studio with the switch off, which is what makes
    // the feature leave no trace on this screen rather than drawing a column of
    // dashes.
    supabase.rpc("plan_seats", { p_studio_id: ctx.studioId }),
    supabase.from("studios").select("slug").eq("id", ctx.studioId).maybeSingle(),
  ]);
  // Decision 24 (a): plans capped by the number ever sold.
  const { data: soldStates } = await supabase.rpc("plan_sold_states", { p_studio_id: ctx.studioId });
  const soldOf = new Map((soldStates ?? []).map((r) => [r.plan_id, r]));
  // Decision 118: the public page listing every plan, for the website.
  const buyAllUrl = studioRow?.slug ? `${await staffMemberOrigin(supabase, studioRow.slug)}/buy` : null;

  const seatOf = new Map((seats ?? []).map((r) => [r.plan_id, r]));

  // "Not cancelled and not expired" is the same four statuses plan_seats_taken()
  // counts, so this line and a capped plan's seat count agree. Where a plan HAS
  // a cap the number below comes from plan_seats() instead, so the screen is
  // never quoting two implementations of one fact.
  const live = new Map<string, number>();
  for (const m of memberships ?? []) {
    if (m.status === "cancelled" || m.status === "expired") continue;
    live.set(m.plan_id, (live.get(m.plan_id) ?? 0) + 1);
  }

  const active = (plans ?? []).filter((p) => p.status === "active");
  const archived = (plans ?? []).filter((p) => p.status !== "active");

  const buysOf = (p: NonNullable<typeof plans>[number]) =>
    p.type === "group"
      ? `${p.group_size ?? "—"} people`
      : p.type === "recurring"
      ? p.credits_per_period === null
        ? "Unlimited classes"
        : `${p.credits_per_period} classes per ${p.billing_interval ?? "period"}`
      : `${p.credits ?? "—"} class${p.credits === 1 ? "" : "es"}${p.validity_days ? `, valid ${p.validity_days} days` : ""}`;

  // Decision 74: the staff list is reorderable. Active plans are handed to the
  // client reorder component (drag + Up/Down + Featured + badge); archived plans
  // stay below as plain rows and are not reorderable.
  const reorderActive: ReorderPlan[] = active.map((p) => {
    const n = live.get(p.id) ?? 0;
    const seat = seatOf.get(p.id);
    const sold = soldOf.get(p.id);
    const base = seat
      ? `${seat.taken} of ${seat.cap} places${seat.is_over ? " · over" : seat.is_full ? " · full" : ""}`
      : n === 0 ? "Nobody on it" : `${n} member${n === 1 ? "" : "s"}`;
    const right = sold
      ? `${base} · ${isSoldOut(sold) ? SOLD_OUT_CHIP : soldLine(sold)}`
      : base;
    return {
      id: p.id,
      name: p.name,
      meta: `${PLAN_TYPE_LABEL[p.type as PlanType]} · ${buysOf(p)}${p.visibility !== "public" ? ` · ${p.visibility.replace("_", " ")}` : ""}`,
      price: formatMoney(p.price_cents, p.currency),
      right,
      featured: !!p.featured,
      badge: p.badge ?? null,
      saleChip: saleChip(p, ctx.timeZone),
      // Decision 132 (a): the member host's .ics, for a public plan still to start.
      icsUrl: buyAllUrl && p.visibility === "public" && windowState(p) === "before"
        ? `${buyAllUrl.replace(/\/buy$/, "")}${reminderPath(p.id)}` : null,
    };
  });

  const row = (p: NonNullable<typeof plans>[number]) => {
    const n = live.get(p.id) ?? 0;
    const seat = seatOf.get(p.id);
    const buys = buysOf(p);
    return (
      <Link
        key={p.id}
        href={`/plans/${p.id}`}
        className={`flex items-center justify-between gap-4 px-3 py-2.5 hover:bg-paper ${
          p.status !== "active" ? "text-ink-3" : ""
        }`}
      >
        <div className="min-w-0">
          <div className={`truncate text-[14px] leading-5 ${p.status === "active" ? "text-ink" : "text-ink-3"}`}>
            {p.name}
          </div>
          <div className="text-[12px] leading-4 text-ink-3">
            {PLAN_TYPE_LABEL[p.type as PlanType]} · {buys}
            {p.visibility !== "public" && ` · ${p.visibility.replace("_", " ")}`}
          </div>
        </div>
        <div className="shrink-0 text-right">
          <div className="num text-[13px] text-ink">{formatMoney(p.price_cents, p.currency)}</div>
          <div className="text-[12px] leading-4 text-ink-3">
            {seat ? (
              // Coral sets the tint and the rule, never the sentence: #D9401A
              // is 4.47 on white and the floor is 4.5. Measured in the DOM at
              // 4.47 before this was changed, which is how it was caught.
              <span className="inline-flex items-center gap-1.5">
                <span className="num">{seat.taken}</span> of{" "}
                <span className="num">{seat.cap}</span> places
                {(seat.is_over || seat.is_full) && (
                  <span className={`rounded-sm px-1 py-px text-[11px] leading-4 text-ink ${
                    seat.is_over ? "border border-coral bg-coral-tint" : "bg-paper"}`}>
                    {seat.is_over ? "over" : "full"}
                  </span>
                )}
              </span>
            ) : n === 0 ? (
              "Nobody on it"
            ) : (
              <><span className="num">{n}</span> member{n === 1 ? "" : "s"}</>
            )}
          </div>
        </div>
      </Link>
    );
  };

  return (
    <AppShell
      {...shell}
      title="Plans"
      actions={
        <Link
          href="/plans/new"
          className="inline-flex items-center rounded bg-ink px-3.5 py-2 text-[13px] font-medium leading-[18px] text-paper hover:bg-ink-2"
        >
          Add a plan
        </Link>
      }
    >
      <p className="mb-5 max-w-[54ch] text-[13px] leading-[20px] text-ink-2">
        What the studio sells. Changing a plan&rsquo;s price never reprices
        anyone already on it — they keep what they paid at the time — so a
        price rise applies to the next person who buys, not to the people who
        already did.
      </p>

      {buyAllUrl && (
        <WebsiteLink url={buyAllUrl} title="Website link for all plans"
          hint="Every plan on sale, buyable without an account. Each plan's own link is on its page." />
      )}

      {active.length === 0 ? (
        <Empty>
          Nothing to sell yet.{" "}
          <Link href="/plans/new" className="text-lime-text underline underline-offset-4">
            Add a plan
          </Link>{" "}
          and members can buy it.
        </Empty>
      ) : (
        <PlansReorder plans={reorderActive} />
      )}

      {archived.length > 0 && (
        <div className="mt-8">
          <SectionLabel>Archived</SectionLabel>
          <p className="mb-2 text-[12px] leading-4 text-ink-3">
            Not sellable any more. Anyone who bought one keeps it, at the price they bought at.
          </p>
          <Rows>{archived.map(row)}</Rows>
        </div>
      )}
    </AppShell>
  );
}
