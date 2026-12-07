import Link from "next/link";
import type { Metadata } from "next";
import { buyStudio, planIncludes } from "@/lib/buy-plans";
import { offlineBuyLine, SOLD_OUT_CHIP } from "@/lib/plan-sold";
import { PriceAmount, PromoTagChip } from "@/components/price-tag";
import BuyFrame from "./frame";
import ComingSoonCard from "@/components/member/coming-soon-card";
import SaleWindowSwitch from "@/components/member/sale-window-switch";
import { windowState } from "@/lib/plan-ics";
import { currentMemberOrigin } from "@/lib/tenant";
import type { BuyablePlan } from "@/lib/buy-plans";
import { getMemberContext } from "@/lib/auth";
import { hideUsedIntro } from "@/lib/intro-offer";

export const dynamic = "force-dynamic";

export async function generateMetadata(): Promise<Metadata> {
  const studio = await buyStudio();
  return { title: studio ? `Plans · ${studio.name}` : "Plans" };
}

/**
 * Decision 118: every plan the studio sells, buyable without an account.
 * Featured plans first (Decision 74), each with today's price (Decision 117).
 * Decision 132 (a): a plan whose sale starts later sits in its place as a
 * Coming soon card, and turns into the normal card at the start minute.
 */
export default async function BuyAll() {
  const studio = await buyStudio();
  if (!studio) {
    return (
      <BuyFrame studio={null} title="Plans">
        <p className="m-body text-ink-2">This page isn&rsquo;t available.</p>
      </BuyFrame>
    );
  }
  const origin = currentMemberOrigin() ?? "";
  // Decision 88 (g): the session is read only to filter. A signed-in member of
  // this studio who has had the intro offer does not see the trial plans;
  // signed out (ctx null) the list is exactly as before.
  const ctx = await getMemberContext();
  const listed = hideUsedIntro(studio.listed, ctx?.bootstrap?.trial_used ?? false);
  // A coming-soon plan flips to this card at its start, so it shows the price
  // it has from then (start_price is only set while the start is ahead).
  const planCard = (plan: BuyablePlan, p = { ...plan, price: plan.start_price ?? plan.price }) => (
    <Link href={`/buy/${p.id}`}
          className="m-card m-press block p-5"
          style={p.featured ? { boxShadow: "inset 0 0 0 2px var(--accent-solid)" } : undefined}>
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="m-head text-[18px] leading-6 text-ink">{p.name}</p>
          {p.sold_out && (
            <span className="m-micro mt-1 mr-1 inline-block rounded-full border border-line px-2 py-0.5 text-ink-2">{SOLD_OUT_CHIP}</span>
          )}
          {p.badge && (
            <span className="m-micro mt-1 inline-block rounded-full px-2 py-0.5"
                  style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>{p.badge}</span>
          )}
          <p className="m-sub mt-1 text-ink-2">{planIncludes(p).join(" · ")}</p>
        </div>
        <div className="shrink-0 text-right">
          <PriceAmount priceCents={p.price.price_cents} listCents={p.price.list_cents}
                       currency={p.price.currency} promo={p.price} />
        </div>
      </div>
      <PromoTagChip promo={p.price} className="mt-2" />
      {p.sold_out
        ? <p className="m-sub mt-2 text-ink-2">This plan is sold out.</p>
        : p.full && <p className="m-sub mt-2 text-ink-2">This plan is full. Ask the studio.</p>}
    </Link>
  );
  return (
    <BuyFrame studio={studio} title="Plans">
      {!studio.online ? (
        <section className="m-card p-5">
          <p className="m-body text-ink">{offlineBuyLine(studio.staff_only)}</p>
        </section>
      ) : listed.length === 0 ? (
        <section className="m-card p-5">
          <p className="m-body text-ink">There are no plans on sale online right now. Ask the studio.</p>
        </section>
      ) : (
        <>
          <p className="m-body mb-4 text-ink-2">
            Buy now, no account needed. Your plan starts on the day you set up your account, so you lose no days.
          </p>
          <ul className="space-y-3">
            {listed.map((p) => {
              const live = planCard(p);
              // A plan with no window is rendered exactly as before.
              if (!p.sale_starts_at && !p.sale_ends_at) return <li key={p.id}>{live}</li>;
              return (
                <li key={p.id}>
                  <SaleWindowSwitch startsAt={p.sale_starts_at} endsAt={p.sale_ends_at} initial={windowState(p)}
                    before={<ComingSoonCard plan={p} studio={studio} origin={origin} />}
                    on={live} />
                </li>
              );
            })}
          </ul>
          {studio.contact_email && (
            <section id="contact" className="m-card mt-6 scroll-mt-6 p-5">
              <p className="m-head text-[16px] leading-6 text-ink">Questions?</p>
              <p className="m-body mt-1 text-ink-2">
                Email us at{" "}
                <a href={`mailto:${studio.contact_email}`} className="text-ink underline underline-offset-4">
                  {studio.contact_email}
                </a>{" "}
                and we&rsquo;ll help.
              </p>
            </section>
          )}
          <p className="m-sub mt-6 text-center text-ink-2">
            Already have an account? <Link href="/login?next=%2Faccount%2Fplan" className="text-ink underline underline-offset-4">Sign in</Link>
          </p>
        </>
      )}
    </BuyFrame>
  );
}
