import Link from "next/link";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import { howYouPayCopy } from "@/lib/pay-copy";
import PaymentMethod from "@/components/member/payment-method";
import { refreshMethodDisplay } from "@/lib/xendit-checkout";
import type { MyAutoRenew } from "@/lib/auto-renew";

export const dynamic = "force-dynamic";

/**
 * How you pay — the copy follows whether the studio has a LIVE online provider,
 * detected from the SAME flag the Buy pages use (settings.xenditEnabled), never
 * toggled here. With one, you can pay in the app (GCash/Maya/card) and still at
 * the desk; without one, the studio takes payment at the desk. Decision 16: the
 * provider is an adapter over the manual foundation.
 */
export default async function HowYouPay({ searchParams }: { searchParams?: { saved?: string } }) {
  const { ctx, supabase, studioName, logoUrl, preset, accent, settings, openOffers, memberName, avatarUrl } =
    await memberScreen();

  const providerConnected = settings.xenditEnabled;
  const copy = howYouPayCopy({ providerConnected, studioName,
                              deskPayAvailable: ctx.bootstrap?.desk_pay_available ?? true });

  // Contact details for the "Questions about a payment?" card (unchanged).
  // Decision 131 (note, Step 26): the saved method (brand and last four) lives here.
  const [{ data: studio }, { data: arRaw }] = await Promise.all([
    supabase.from("studios").select("contact_email, contact_phone").eq("id", ctx.studioId).maybeSingle(),
    supabase.rpc("my_auto_renew", { p_studio_id: ctx.studioId }),
  ]);
  let ar = (arRaw ?? null) as unknown as MyAutoRenew | null;
  // A method the webhook saved first has no last four yet: read it once.
  if (ar?.method && !ar.method.last4 && !searchParams?.saved) {
    if (await refreshMethodDisplay(supabase, ctx.studioId, ctx.memberId)) {
      const { data: again } = await supabase.rpc("my_auto_renew", { p_studio_id: ctx.studioId });
      ar = (again ?? ar) as unknown as MyAutoRenew;
    }
  }
  const saved = searchParams?.saved && /^[0-9a-f-]{36}$/i.test(searchParams.saved) ? searchParams.saved : null;

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl}
                 studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      <Link href="/account" className="m-sub m-press mb-3 inline-flex items-center gap-1 text-ink-2">
        <Icon name="chevron-left" size={16} /> Account
      </Link>
      <h1 className="m-title mb-4 text-ink">How you pay</h1>

      <section className="m-card p-4">
        <p className="m-eyebrow mb-1 font-semibold text-ink">{copy.title}</p>
        <p className="m-sub text-ink-2">{copy.body}</p>
      </section>

      {/* Decision 131: the saved card or Maya account, when the studio renews automatically. */}
      {ar?.enabled && <PaymentMethod method={ar.method} relink={ar.relink} savedPurchaseId={saved} />}

      {/* A connected card wallet (Stripe adapter) stays available where it
          exists and the app-checkout copy above is not already shown. */}
      {settings.hasPaymentProvider && !providerConnected && (
        <section className="m-card mt-4 p-4">
          <p className="m-eyebrow mb-1 font-semibold text-ink">Your cards</p>
          <p className="m-sub text-ink-2">
            Add a card when you book a class or buy a plan. It is saved for next
            time, and you can remove it from the checkout screen.
          </p>
        </section>
      )}

      {(studio?.contact_email || studio?.contact_phone) && (
        <section className="m-card mt-4 p-4">
          <p className="m-eyebrow mb-1 font-semibold text-ink">Questions about a payment?</p>
          {studio?.contact_email && <p className="m-sub text-ink-2">{studio.contact_email}</p>}
          {studio?.contact_phone && <p className="m-sub text-ink-2">{studio.contact_phone}</p>}
        </section>
      )}

      <Link href="/account/plan"
            className="m-press mt-4 inline-flex items-center gap-1 text-[13px] leading-[18px] text-ink-2 underline underline-offset-4">
        See plans <Icon name="chevron-right" size={14} />
      </Link>
    </MemberShell>
  );
}
