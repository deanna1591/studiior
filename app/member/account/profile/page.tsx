import Link from "next/link";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import ProfileForm from "./form";
import PushSwitch from "@/components/member/push-switch";
import PaymentMethod from "@/components/member/payment-method";
import { refreshMethodDisplay } from "@/lib/xendit-checkout";
import type { MyAutoRenew } from "@/lib/auto-renew";

export const dynamic = "force-dynamic";

/**
 * The member's own details.
 *
 * Everything on this screen is inside the set migration 035's trigger lets a
 * member change. The things that are NOT — their status, their waiver, their
 * visit count, their health band — are absent rather than shown disabled,
 * because a disabled field is a promise that it might one day be editable here,
 * and none of these should be.
 */
export default async function Profile({ searchParams }: { searchParams?: { saved?: string } }) {
  const { ctx, supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } =
    await memberScreen();

  const [{ data: me }, { data: arRaw }] = await Promise.all([
    supabase
      .from("members")
      .select("first_name, preferred_name, phone, emergency_contact, marketing_opt_in")
      .eq("id", ctx.memberId)
      .maybeSingle(),
    // Decision 131: the saved method (brand and last four) and the switch.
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

  const ec = (me?.emergency_contact ?? {}) as { name?: string; phone?: string };

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl}
                 studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      <Link href="/account" className="m-sub mb-3 inline-flex items-center gap-1 text-ink-2">
        <Icon name="chevron-left" size={16} /> Account
      </Link>
      <h1 className="m-title mb-5 text-ink">Your details</h1>

      <ProfileForm
        name={me?.first_name ?? ""}
        avatarUrl={avatarUrl}
        preferredName={me?.preferred_name ?? ""}
        phone={me?.phone ?? ""}
        emergencyName={ec.name ?? ""}
        emergencyPhone={ec.phone ?? ""}
        marketingOptIn={me?.marketing_opt_in ?? false}
      />

      {/* Decision 131: the saved card or Maya account, when the studio renews automatically. */}
      {ar?.enabled && <PaymentMethod method={ar.method} relink={ar.relink} savedPurchaseId={saved} />}

      {/* Decision 128: this phone's push switch, inside the native app only. */}
      <PushSwitch />

      {/* Decision 69: self-service account deletion, muted, at the very bottom. */}
      <div className="mt-8 border-t border-line pt-4">
        <Link href="/account/delete" className="m-sub m-press text-ink-3 underline underline-offset-4">
          Delete my account
        </Link>
      </div>
    </MemberShell>
  );
}
