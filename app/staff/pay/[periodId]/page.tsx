import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied } from "@/components/ui";
import { money } from "@/lib/dashboard";
import PayStatementView, { type Statement } from "@/components/pay/statement";
import MarkPaid from "./mark-paid";
import ClosePeriod from "./close";
import CheckItems from "./check-items";
import PayExceptions from "./exceptions";
import type { HeldClass } from "../actions";
import { coachCounts, type PeriodTotals } from "@/lib/pay-overview";

export const dynamic = "force-dynamic";

type Sum = { instructor_id: string; instructor_name: string; total_cents: number; held_cents: number };
type Export = { starts_on: string; ends_on: string; status: string; currency: string; settle_on?: string | null; summary: Sum[] };

export default async function PayPeriod({ params }: { params: { periodId: string } }) {
  const screen = await staffScreen("/pay");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) return <AppShell {...shell} title="Pay"><Denied what="Payroll" role={ctx.role} /></AppShell>;

  const [{ data }, { data: settlements }, { data: studio }, { data: checkRows }, { data: coachRows }, { data: totalsData }] = await Promise.all([
    supabase.rpc("pay_period_export", { p_period_id: params.periodId }),
    supabase.from("instructor_pay_settlements").select("instructor_id, paid_on, method").eq("period_id", params.periodId),
    supabase.from("studios").select("contact_email").eq("id", ctx.studioId).maybeSingle(),
    // Decision 141: the "Check this class" items, and the coaches for "Taught by".
    supabase.rpc("pay_check_items", { p_period_id: params.periodId }),
    supabase.from("instructors").select("id, display_name").eq("studio_id", ctx.studioId).eq("status", "active").order("display_name"),
    // Decision 146: the totals at the top and on each coach's row.
    supabase.rpc("pay_period_totals", { p_period_id: params.periodId }),
  ]);
  const totals = totalsData as unknown as PeriodTotals | null;
  const totalsBy = new Map((totals?.coaches ?? []).map((c) => [c.instructor_id, c]));
  const checkItems = (checkRows as unknown as HeldClass[] | null) ?? [];
  const coaches = (coachRows ?? []).map((c) => ({ id: c.id, name: c.display_name ?? "Coach" }));
  const e = data as unknown as Export | null;
  if (!e) return <AppShell {...shell} title="Pay"><p className="text-[13px] text-ink-2">Period not found.</p></AppShell>;
  const paidBy = new Map((settlements ?? []).map((s) => [s.instructor_id, s]));
  const contactEmail = studio?.contact_email ?? null;
  const closed = e.status === "closed";
  const d = (iso: string) => new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", year: "numeric", timeZone: "UTC" }).format(new Date(`${iso}T00:00:00Z`));

  // Decision 75b-2 (i): each instructor expands to the identical statement
  // (same component, same RPC). Fetch one pay_statement per instructor.
  const statements = new Map<string, Statement>();
  await Promise.all((e.summary ?? []).map(async (s) => {
    const { data: st } = await supabase.rpc("pay_statement", { p_instructor_id: s.instructor_id, p_period_id: params.periodId });
    if (st) statements.set(s.instructor_id, st as Statement);
  }));
  // Decision 35 (c): attendance corrected after the period closed (it never reopens).
  const { data: history } = closed
    ? await supabase.rpc("pay_period_history", { p_period_id: params.periodId })
    : { data: [] as { at: string; line: string }[] };

  return (
    <AppShell {...shell} title="Pay period"
      actions={closed ? <a href={`/pay/${params.periodId}/export`} className="rounded-full border border-line-2 bg-surface px-4 py-2 text-[13px] font-semibold text-ink">Export CSV</a> : undefined}>
      <Link href="/pay" className="mb-3 inline-block text-[13px] text-ink-2 underline underline-offset-4">← All periods</Link>
      <p className="mb-4 text-[13px] text-ink-2">{d(e.starts_on)} – {d(e.ends_on)} · <span className="s-tag">{e.status}</span>
        {e.settle_on && <> · pays <span className="font-medium text-ink">{d(e.settle_on)}</span></>}</p>

      {totals && (
        <dl className="s-card mb-4 grid max-w-2xl grid-cols-3 divide-x divide-line" data-testid="period-totals">
          {([["Period total", money(totals.total_cents, totals.currency)],
             ["Paid classes", String(totals.paid_classes)],
             ["Average per class", totals.average_cents == null ? "None yet" : money(totals.average_cents, totals.currency)]] as const).map(([label, value]) => (
            <div key={label} className="px-4 py-3">
              <dt className="text-[12px] leading-4 text-ink-2">{label}</dt>
              <dd className="num mt-1 text-[18px] font-semibold leading-6 text-ink">{value}</dd>
            </div>
          ))}
        </dl>
      )}

      {/* Decision 75b-2 (h): the Close button, manager-up. Held records show as a reason. */}
      {!closed && checkItems.length > 0 && <CheckItems items={checkItems} periodId={params.periodId} />}
      {!closed && <div className="mb-4"><ClosePeriod periodId={params.periodId} /></div>}
      {closed && (history ?? []).length > 0 && (
        <div className="s-card mb-4 max-w-2xl px-4 py-3" data-testid="period-history">
          <p className="mb-1 text-[12px] font-semibold text-ink">History</p>
          <ul className="space-y-1">
            {(history ?? []).map((h, i) => (
              <li key={i} className="text-[12px] leading-[18px] text-ink-2">{h.line}</li>
            ))}
          </ul>
        </div>
      )}

      {(e.summary ?? []).length === 0 ? (
        <p className="text-[13px] text-ink-2">No pay recorded in this period yet.</p>
      ) : (
        <ul className="s-card max-w-2xl divide-y divide-line overflow-hidden">
          {(e.summary ?? []).map((s) => {
            const paid = paidBy.get(s.instructor_id);
            const st = statements.get(s.instructor_id);
            const t = totalsBy.get(s.instructor_id);
            return (
              <li key={s.instructor_id} className="px-4 py-3">
                <details>
                  <summary className="flex cursor-pointer list-none items-center justify-between gap-3">
                    <span className="min-w-0">
                      <span className="block text-[14px] text-ink">{s.instructor_name}</span>
                      {t && <span className="block text-[12px] leading-4 text-ink-2">{coachCounts(t)}
                        {t.average_cents != null && <> · {money(t.average_cents, e.currency)} average per class</>}</span>}
                    </span>
                    <span className="num text-[14px] font-semibold text-ink">{money(s.total_cents, e.currency)}</span>
                  </summary>
                  {st && <div className="mt-3 border-t border-line pt-3"><PayStatementView s={st} contactEmail={contactEmail} rosterBase="/roster" audience="staff" />
                    {!closed && (
                      <PayExceptions periodId={params.periodId} instructorId={s.instructor_id} coaches={coaches}
                        classes={st.lines.filter((l) => l.type === "class" && l.occurrence_id)
                          .map((l) => ({ id: l.occurrence_id as string, label: `${l.name} · ${l.date}${l.time ? ` ${l.time}` : ""}` }))} />
                    )}
                  </div>}
                </details>
                {s.held_cents > 0 && <p className="mt-0.5 text-[12px] text-ink-2">{money(s.held_cents, e.currency)} not confirmed yet.</p>}
                {paid
                  ? <p className="mt-1 text-[12px]" style={{ color: "var(--lime-text)" }}>Paid {d(paid.paid_on)} · {paid.method.replace("_", " ")}</p>
                  : closed
                  ? <MarkPaid periodId={params.periodId} instructorId={s.instructor_id} paid={null} />
                  : null}
              </li>
            );
          })}
        </ul>
      )}
    </AppShell>
  );
}
