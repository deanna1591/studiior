import { PriceAmount, PromoTagChip } from "@/components/price-tag";
import type { PlanPrice } from "@/lib/promo";
import { accentSolid } from "@/lib/accent-pair";
import { ADD_TO_CALENDAR, ADD_TO_GOOGLE, googleCalendarUrl, reminderPath, startsLine } from "@/lib/plan-ics";

export type ComingSoonPlan = {
  id: string; name: string; badge: string | null; description: string | null;
  featured?: boolean; sale_starts_at?: string | null; sale_ends_at?: string | null;
  price: PlanPrice; start_price?: PlanPrice | null;
};

/**
 * Decision 132 (a): a plan whose sale starts later, shown where it will sit
 * when live. Name, badge, the price it will have at the start, the
 * description and "Starts {weekday} {date}, {time}", with "Add to my calendar"
 * (the server-built .ics) and "Add to Google Calendar" in place of Buy.
 */
export default function ComingSoonCard({ plan, studio, origin }: {
  plan: ComingSoonPlan;
  studio: { name: string; app_banner_name: string | null; timezone: string; time_format: string };
  origin: string;
}) {
  const price = plan.start_price ?? plan.price;
  const starts = plan.sale_starts_at ? startsLine(plan.sale_starts_at, studio.timezone, studio.time_format) : "";
  const google = googleCalendarUrl(
    { id: plan.id, name: plan.name, badge: plan.badge, description: plan.description,
      sale_starts_at: plan.sale_starts_at, sale_ends_at: plan.sale_ends_at },
    studio, origin);
  return (
    <section className="m-card p-5" data-testid="coming-soon"
             style={plan.featured ? { boxShadow: "inset 0 0 0 2px var(--accent-solid)" } : undefined}>
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="m-head text-[18px] leading-6 text-ink">{plan.name}</p>
          {plan.badge && (
            <span className="m-micro mt-1 inline-block rounded-full px-2 py-0.5"
                  style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>{plan.badge}</span>
          )}
        </div>
        <div className="shrink-0 text-right">
          <PriceAmount priceCents={price.price_cents} listCents={price.list_cents}
                       currency={price.currency} promo={price} />
        </div>
      </div>
      <PromoTagChip promo={price} className="mt-2" />
      {plan.description && <p className="m-body mt-3 whitespace-pre-line text-ink-2">{plan.description}</p>}
      <p className="m-body mt-3 font-semibold text-ink" data-testid="starts-line">{starts}</p>
      <div className="mt-4 flex flex-col items-stretch gap-2">
        <a href={reminderPath(plan.id)} download
           className="m-tap m-press inline-flex items-center justify-center rounded-full px-4 text-[15px] font-bold"
           style={accentSolid()}>
          {ADD_TO_CALENDAR}
        </a>
        <a href={google} target="_blank" rel="noopener noreferrer"
           className="m-sub m-press text-center text-ink-2 underline underline-offset-4">
          {ADD_TO_GOOGLE}
        </a>
      </div>
    </section>
  );
}
