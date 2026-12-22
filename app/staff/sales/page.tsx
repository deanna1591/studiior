import { pctOffLabel } from "@/lib/promo";
import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { studioToday } from "@/lib/dashboard";
import { dayMonthParts } from "@/lib/time";
import { formatMoney } from "@/lib/plans";
import { bestieCardRows, bestieTopSchools, type BestieSalesStats } from "@/lib/bestie";
import { AppShell, Denied, Empty } from "@/components/ui";
import { StateChip } from "@/components/state-chip";
import MembershipActions from "../members/[id]/membership-actions-panel";
import { fullName } from "@/lib/full-name";

export const dynamic = "force-dynamic";

/**
 * Decision 49 — every plan purchase, newest first.
 *
 * Manager-up: the member overview (desk-up) carries plan state with no money;
 * this is the money, so it is held to the same bar as Revenue. Every figure is
 * the database's — sales_history for the rows, sales_totals for the line, both
 * reusing the revenue definition so Sales and the dashboard cannot disagree.
 */

const STATUSES: [string, string][] = [
  ["active", "Active"],
  ["expiring", "Expiring"],
  ["expired", "Expired"],
  ["refunded", "Refunded"],
  ["unpaid", "Unpaid"],
  ["frozen", "Paused"],
];

type Sale = {
  membership_id: string; member_id: string; member_name: string;
  plan_id: string; plan_name: string; plan_type: string; is_renewal: boolean;
  amount_cents: number; currency: string; payment_source: string;
  bought_on: string; starts_on: string | null; expires_on: string | null;
  sale_status: string;
  // Decision 117: the discount on a sale bought under a promotion.
  discount_cents?: number | null; discount_pct?: number | null;
};

type Totals = {
  count: number; gross_cents: number; refunded_cents: number;
  net_cents: number; studio_total_cents: number; currency: string;
  reservation_fees?: { count: number; total_cents: number };
  refunds?: { count: number; total_cents: number };
  gift_sold?: { count: number; total_cents: number };
  gift_redeemed?: { count: number; total_cents: number };
  discounts?: { count: number; total_cents: number };
  codes?: { count: number; total_cents: number };
  credit_used?: { count: number; total_cents: number };
  private?: { count: number; total_cents: number; after_vat_cents: number; vat_cents: number;
              coach_pay_cents: number; studio_keeps_cents: number };
};
type Refund = {
  refund_id: string; settled_at: string | null; member_name: string;
  amount_cents: number; currency: string; method: string; reference: string | null;
  reason: string | null; item: string; status: string;
};

export default async function Sales({
  searchParams,
}: {
  searchParams: { plan?: string; status?: string; month?: string };
}) {
  const screen = await staffScreen("/sales");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Sales"><Denied what="sales" role={ctx.role} /></AppShell>;
  }

  const todayStr = studioToday(ctx.timeZone);
  const currentMonth = todayStr.slice(0, 7);
  // ?month=this (or anything not YYYY-MM) means the current studio-local month.
  const ym = /^\d{4}-\d{2}$/.test(searchParams.month ?? "") ? searchParams.month! : currentMonth;
  const [yy, mm] = ym.split("-").map(Number);
  const lastDay = new Date(Date.UTC(yy, mm, 0)).getUTCDate();
  const from = `${ym}-01`;
  const to = `${ym}-${String(lastDay).padStart(2, "0")}`;

  // Decision 63: a "Merchandise" filter. sales_history returns merch rows when
  // no plan is filtered (merch has no plan), so Merchandise = fetch all + keep
  // only the merch rows, with totals recomputed from them.
  const merchOnly = searchParams.plan === "merch";
  const planId = merchOnly ? null : (searchParams.plan || null);
  const status = searchParams.status || null;

  const [{ data: plans }, salesRes, totalsRes, groupsRes, refundsRes, { data: fcoRaw }, { data: bestieRaw }, { data: schoolsRaw }] = await Promise.all([
    supabase.from("membership_plans").select("id, name").order("name"),
    supabase.rpc("sales_history", {
      p_studio_id: ctx.studioId, p_from: from, p_to: to,
      p_plan_id: planId ?? undefined, p_status: status ?? undefined,
    }),
    supabase.rpc("sales_totals", {
      p_studio_id: ctx.studioId, p_from: from, p_to: to,
      p_plan_id: planId ?? undefined, p_status: status ?? undefined,
    }),
    // Decision 76: group (Barkada) purchases bought this month — status and, when
    // booked, the class. Read straight from group_purchases (desk-up RLS), not
    // sales_history (a group payment is tagged group_purchase_id, membership_id
    // null, so it is not a membership sale row).
    supabase.from("group_purchases")
      .select("id, status, group_size, created_at, membership_plans(name), members(first_name, last_name), class_occurrences(name, starts_at)")
      .eq("studio_id", ctx.studioId)
      .gte("created_at", from).lte("created_at", to + "T23:59:59.999Z")
      .order("created_at", { ascending: false }),
    // Decision 111: the refunds settled this period, their own list.
    supabase.rpc("sales_refunds", { p_studio_id: ctx.studioId, p_from: from, p_to: to }),
    // Decision 142: the first class offer this period (managers; desk sees no card).
    supabase.rpc("first_class_offer_stats", { p_studio_id: ctx.studioId, p_from: from, p_to: to }),
    // Decision 151, build 4: Bestie Pass this period (managers; shown once the
    // studio has turned it on at least once).
    supabase.rpc("bestie_sales_stats", { p_studio_id: ctx.studioId, p_from: from, p_to: to }),
    // Build 5 (8 (f)): the top schools this period, by students seated.
    supabase.rpc("bestie_top_schools", { p_studio_id: ctx.studioId, p_from: from, p_to: to }),
  ]);
  const topSchools = bestieTopSchools(schoolsRaw);
  const bestie = (bestieRaw ?? null) as unknown as BestieSalesStats | null;
  const bestieRows = bestieCardRows(bestie, (c) => formatMoney(c, bestie?.currency ?? ""));
  const fco = (fcoRaw ?? null) as unknown as { sent: number; used: number; revenue_cents: number; discount_cents: number; currency: string } | null;
  const refunds = (refundsRes.data ?? []) as Refund[];
  const groups = (groupsRes.data ?? []) as unknown as {
    id: string; status: string; group_size: number; created_at: string;
    membership_plans: { name: string } | null;
    members: { first_name: string | null; last_name: string | null } | null;
    class_occurrences: { name: string | null; starts_at: string } | null;
  }[];
  const GROUP_STATE: Record<string, string> = {
    unbooked: "Unbooked", booked: "Booked", expired: "Expired", cancelled: "Cancelled",
  };

  let sales = (salesRes.data ?? []) as Sale[];
  let totals = (totalsRes.data ?? null) as Totals | null;
  if (merchOnly) {
    sales = sales.filter((s) => s.plan_type === "merch");
    const gross = sales.reduce((a, s) => a + s.amount_cents, 0);
    totals = totals ? { ...totals, count: sales.length, gross_cents: gross, refunded_cents: 0, net_cents: gross } : null;
  }
  const error = salesRes.error?.message ?? totalsRes.error?.message ?? null;

  const exportQuery = new URLSearchParams();
  exportQuery.set("month", ym);
  if (planId) exportQuery.set("plan", planId);
  if (status) exportQuery.set("status", status);

  const d = (iso: string | null) => {
    if (!iso) return <span className="text-ink-3">—</span>;
    const { day, month } = dayMonthParts(iso, ctx.timeZone);
    return <><span className="num">{day}</span> {month}</>;
  };

  return (
    <AppShell
      {...shell}
      title="Sales"
      actions={
        <>
          <Link href={`/sales/export?${exportQuery.toString()}`}
                className="text-[13px] leading-[18px] text-lime-text underline underline-offset-4 hover:text-lime-text2">
            Export CSV
          </Link>
          <Link href="/dashboard/revenue"
                className="text-[13px] text-ink-3 underline underline-offset-4 hover:text-ink">
            Revenue
          </Link>
          <Link href="/sales/unclaimed"
                className="text-[13px] text-ink-3 underline underline-offset-4 hover:text-ink">
            Bought, not yet claimed
          </Link>
        </>
      }
      filters={
        <form action="/sales" className="flex flex-wrap items-end gap-3">
          <label className="block">
            <span className="mb-1 block text-[12px] leading-4 text-ink-2">Month</span>
            <input type="month" name="month" defaultValue={ym}
                   className="rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink" />
          </label>
          <label className="block">
            <span className="mb-1 block text-[12px] leading-4 text-ink-2">Plan</span>
            <select name="plan" defaultValue={planId ?? ""}
                    className="rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink">
              <option value="">All plans</option>
              <option value="merch">Merchandise</option>
              {(plans ?? []).map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
            </select>
          </label>
          <label className="block">
            <span className="mb-1 block text-[12px] leading-4 text-ink-2">Status</span>
            <select name="status" defaultValue={status ?? ""}
                    className="rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink">
              <option value="">Any status</option>
              {STATUSES.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
            </select>
          </label>
          <button className="rounded bg-ink px-3 py-2 text-[13px] font-medium leading-[18px] text-paper hover:bg-ink-2">
            Show
          </button>
        </form>
      }
    >
      {totals && (
        <p className="mb-4 text-[13px] leading-[19px] text-ink-2">
          <span className="num text-ink">{totals.count}</span> purchase{totals.count === 1 ? "" : "s"}
          {" · "}<span className="num text-ink">{formatMoney(totals.gross_cents, totals.currency)}</span> gross
          {totals.refunded_cents > 0 && (
            <> · <span className="num">{formatMoney(totals.refunded_cents, totals.currency)}</span> refunded</>
          )}
          {" · "}<span className="num text-ink">{formatMoney(totals.net_cents, totals.currency)}</span> net
          {totals.reservation_fees && totals.reservation_fees.count > 0 && (
            <> · <span className="num text-ink">{formatMoney(totals.reservation_fees.total_cents, totals.currency)}</span>
              {" "}reservation fees ({totals.reservation_fees.count})</>
          )}
          {totals.refunds && totals.refunds.count > 0 && (
            <> · <span className="num text-ink">{formatMoney(totals.refunds.total_cents, totals.currency)}</span>
              {" "}refunds ({totals.refunds.count})</>
          )}
          {/* Decision 110: gift cards sold (cash, counted here) and gift credit
              redeemed (not new cash — shown so the two reconcile). */}
          {totals.gift_sold && totals.gift_sold.count > 0 && (
            <> · <span className="num text-ink">{formatMoney(totals.gift_sold.total_cents, totals.currency)}</span>
              {" "}gift cards sold ({totals.gift_sold.count})</>
          )}
          {totals.discounts && totals.discounts.count > 0 && (
            <> · <span className="num text-ink">{formatMoney(totals.discounts.total_cents, totals.currency)}</span>
              {" "}discounts given ({totals.discounts.count})</>
          )}
          {totals.codes && totals.codes.count > 0 && (
            <> · <span className="num text-ink">{formatMoney(totals.codes.total_cents, totals.currency)}</span>
              {" "}Discount codes ({totals.codes.count})</>
          )}
          {totals.credit_used && totals.credit_used.count > 0 && (
            <> · Credit used: -<span className="num text-ink">{formatMoney(totals.credit_used.total_cents, totals.currency)}</span>
              {" "}({totals.credit_used.count})</>
          )}
          {totals.gift_redeemed && totals.gift_redeemed.count > 0 && (
            <> · <span className="num text-ink">{formatMoney(totals.gift_redeemed.total_cents, totals.currency)}</span>
              {" "}gift credit redeemed ({totals.gift_redeemed.count})</>
          )}
        </p>
      )}

      {/* Decision 116: the Private sessions line — price, after VAT (12 percent
          inclusive), coach pay from each session's pay record, and what the studio keeps. */}
      {totals?.private && totals.private.count > 0 && (
        <div className="mb-4 max-w-2xl rounded border border-line bg-surface px-3.5 py-3">
          <p className="text-[13px] font-medium text-ink">
            Private sessions <span className="font-normal text-ink-2">({totals.private.count})</span>
          </p>
          <dl className="mt-2 grid grid-cols-2 gap-x-6 gap-y-1 text-[13px] sm:grid-cols-4">
            <div><dt className="text-ink-3">Price</dt><dd className="num text-ink">{formatMoney(totals.private.total_cents, totals.currency)}</dd></div>
            <div><dt className="text-ink-3">After VAT</dt><dd className="num text-ink">{formatMoney(totals.private.after_vat_cents, totals.currency)}</dd></div>
            <div><dt className="text-ink-3">Coach pay</dt><dd className="num text-ink">{formatMoney(totals.private.coach_pay_cents, totals.currency)}</dd></div>
            <div><dt className="text-ink-3">Studio keeps</dt><dd className="num text-ink">{formatMoney(totals.private.studio_keeps_cents, totals.currency)}</dd></div>
          </dl>
        </div>
      )}

      {/* Decision 142: the first class offer, by the month it was sent. */}
      {fco && fco.sent > 0 && (
        <div className="mb-4 max-w-2xl rounded border border-line bg-surface px-3.5 py-3" data-testid="first-class-offer-sales">
          <p className="text-[13px] font-medium text-ink">First class offer</p>
          <dl className="mt-2 grid grid-cols-2 gap-x-6 gap-y-1 text-[13px] sm:grid-cols-4">
            <div><dt className="text-ink-3">Sent</dt><dd className="num text-ink">{fco.sent}</dd></div>
            <div><dt className="text-ink-3">Used</dt><dd className="num text-ink">{fco.used}</dd></div>
            <div><dt className="text-ink-3">Revenue</dt><dd className="num text-ink">{formatMoney(fco.revenue_cents, fco.currency)}</dd></div>
            <div><dt className="text-ink-3">Discount given</dt><dd className="num text-ink">{formatMoney(fco.discount_cents, fco.currency)}</dd></div>
          </dl>
        </div>
      )}

      {/* Decision 151, build 4: Bestie Pass, by the day each group was paid. */}
      {bestieRows.length > 0 && (
        <div className="mb-4 max-w-2xl rounded border border-line bg-surface px-3.5 py-3" data-testid="bestie-sales">
          <p className="text-[13px] font-medium text-ink">Bestie Pass</p>
          <dl className="mt-2 grid grid-cols-2 gap-x-6 gap-y-1 text-[13px] sm:grid-cols-3">
            {bestieRows.map((r) => (
              <div key={r.label}><dt className="text-ink-3">{r.label}</dt><dd className="num text-ink">{r.value}</dd></div>
            ))}
          </dl>
          {/* Build 5 (8 (f)): up to 5 schools, by students seated. */}
          <div className="mt-3 border-t border-line pt-2 text-[13px]" data-testid="bestie-top-schools">
            <p className="text-ink-3">Top schools</p>
            {topSchools.length === 0 ? (
              <p className="mt-1 text-ink-2">No schools yet for this period.</p>
            ) : (
              <ol className="mt-1 space-y-0.5">
                {topSchools.map((t) => (
                  <li key={t.school} className="flex justify-between gap-4 text-ink">
                    <span>{t.school}</span>
                    <span className="num shrink-0 text-ink-2">{t.students} {t.students === 1 ? "student" : "students"}</span>
                  </li>
                ))}
              </ol>
            )}
          </div>
        </div>
      )}

      {error ? (
        <div className="rounded-lg border-l-[3px] border-coral bg-coral-tint px-3 py-2.5">
          <p className="text-[13px] leading-[19px] text-ink">
            This is not empty — the sales could not be read. Nothing is wrong with your data.
          </p>
          <p className="num mt-1.5 break-words text-[11px] leading-4 text-ink-2">{error}</p>
        </div>
      ) : sales.length === 0 ? (
        <Empty>
          No purchases in {ym}
          {(planId || status) ? " for that filter" : ""}. Pick another month, or
          clear the filters.
        </Empty>
      ) : (
        <div className="overflow-x-auto border-y border-line bg-surface">
          <table className="w-full min-w-[840px] border-collapse">
            <thead>
              <tr className="border-b border-line text-left text-[10px] uppercase leading-4 tracking-[0.06em] text-ink-3">
                <th className="px-3 py-2 font-medium">Member</th>
                <th className="px-3 py-2 font-medium">Plan</th>
                <th className="px-3 py-2 font-medium">Paid by</th>
                <th className="px-3 py-2 text-right font-medium">Amount</th>
                <th className="px-3 py-2 font-medium">Bought</th>
                <th className="px-3 py-2 font-medium">Starts</th>
                <th className="px-3 py-2 font-medium">Expires</th>
                <th className="px-3 py-2 font-medium">Status</th>
                <th className="px-3 py-2 font-medium"></th>
              </tr>
            </thead>
            <tbody className="divide-y divide-line">
              {sales.map((s, i) => (
                <tr key={s.membership_id ?? `merch-${i}`} className="align-top text-[13px] leading-5 text-ink">
                  <td className="px-3 py-2.5">
                    {s.member_id ? (
                      <Link href={`/members/${s.member_id}`}
                            className="text-ink underline underline-offset-4 decoration-line-2 hover:decoration-ink">
                        {s.member_name}
                      </Link>
                    ) : <span className="text-ink-2">{s.member_name}</span>}
                  </td>
                  <td className="px-3 py-2.5">
                    <span className="block">{s.plan_name}</span>
                    <span className="block text-[11px] leading-4 text-ink-3">
                      {s.plan_type.replace("_", " ")}{s.is_renewal && " · renewal"}
                    </span>
                  </td>
                  <td className="px-3 py-2.5 text-ink-2">{s.payment_source}</td>
                  <td className="num px-3 py-2.5 text-right">
                    {formatMoney(s.amount_cents, s.currency)}
                    {pctOffLabel(s.discount_pct) && (
                      <span className="block text-[11px] leading-4 text-ink-3">{pctOffLabel(s.discount_pct)}</span>
                    )}
                  </td>
                  <td className="px-3 py-2.5 text-ink-2">{d(s.bought_on)}</td>
                  <td className="px-3 py-2.5 text-ink-2">{d(s.starts_on)}</td>
                  <td className="px-3 py-2.5 text-ink-2">{d(s.expires_on)}</td>
                  <td className="px-3 py-2.5"><StateChip state={s.sale_status} /></td>
                  <td className="px-3 py-2.5">
                    {s.plan_type !== "merch" && s.membership_id && (
                      <MembershipActions
                        compact
                        membershipId={s.membership_id}
                        frozen={s.sale_status === "frozen"}
                        priceCents={s.amount_cents}
                        currency={s.currency}
                        expiresOn={s.expires_on}
                        today={todayStr}
                      />
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {/* Decision 76: group (Barkada) purchases this month — the package, who
          bought it, its status, and the class it was booked into. */}
      {groups.length > 0 && (
        <section className="mt-8">
          <h2 className="mb-2 text-[13px] font-medium leading-5 text-ink">Group packages</h2>
          <div className="overflow-x-auto rounded border border-line">
            <table className="w-full min-w-[640px] border-collapse">
              <thead>
                <tr className="border-b border-line text-left text-[12px] leading-4 text-ink-3">
                  <th className="px-3 py-2 font-medium">Bought</th>
                  <th className="px-3 py-2 font-medium">Package</th>
                  <th className="px-3 py-2 font-medium">Buyer</th>
                  <th className="px-3 py-2 font-medium">Status</th>
                  <th className="px-3 py-2 font-medium">Class</th>
                </tr>
              </thead>
              <tbody>
                {groups.map((g) => (
                  <tr key={g.id} className="border-b border-line text-[13px] text-ink last:border-0">
                    <td className="px-3 py-2">{d(g.created_at)}</td>
                    <td className="px-3 py-2">
                      {g.membership_plans?.name ?? "Group"} · <span className="num">{g.group_size}</span> people
                    </td>
                    <td className="px-3 py-2">
                      {fullName(g.members?.first_name, g.members?.last_name) || "—"}
                    </td>
                    <td className="px-3 py-2"><StateChip state={GROUP_STATE[g.status] ?? g.status} /></td>
                    <td className="px-3 py-2 text-ink-2">
                      {g.class_occurrences
                        ? <>{g.class_occurrences.name ?? "a class"} · {d(g.class_occurrences.starts_at)}</>
                        : <span className="text-ink-3">—</span>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      {refunds.length > 0 && (
        <section className="mt-8">
          <h2 className="mb-2 text-[13px] font-medium leading-5 text-ink">Refunds</h2>
          <div className="overflow-x-auto border-y border-line bg-surface">
            <table className="w-full min-w-[720px] border-collapse">
              <thead>
                <tr className="border-b border-line text-left text-[10px] uppercase leading-4 tracking-[0.06em] text-ink-3">
                  <th className="px-3 py-2 font-medium">Member</th>
                  <th className="px-3 py-2 font-medium">For</th>
                  <th className="px-3 py-2 font-medium">Method</th>
                  <th className="px-3 py-2 text-right font-medium">Amount</th>
                  <th className="px-3 py-2 font-medium">Settled</th>
                  <th className="px-3 py-2 font-medium">Status</th>
                </tr>
              </thead>
              <tbody>
                {refunds.map((r) => (
                  <tr key={r.refund_id} className="border-b border-line text-[13px] leading-[18px] text-ink">
                    <td className="px-3 py-2">{r.member_name}</td>
                    <td className="px-3 py-2 text-ink-2">{r.item}</td>
                    <td className="px-3 py-2 text-ink-2">
                      {r.method.replace("_", " ")}
                      {r.reference ? <span className="text-ink-3"> · ref {r.reference}</span> : null}
                    </td>
                    <td className="num px-3 py-2 text-right">{formatMoney(r.amount_cents, r.currency)}</td>
                    <td className="px-3 py-2 text-ink-2">{d(r.settled_at)}</td>
                    <td className="px-3 py-2">
                      <StateChip state={r.status === "succeeded" ? "refunded" : r.status} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </AppShell>
  );
}
