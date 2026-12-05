import Link from "next/link";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import ProfileForm from "./form";
import PushSwitch from "@/components/member/push-switch";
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
export default async function Profile() {
  const { ctx, supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } =
    await memberScreen();

  const [{ data: me }, { data: arRaw }] = await Promise.all([
    supabase
      .from("members")
      .select("first_name, preferred_name, phone, emergency_contact, marketing_opt_in, push_marketing_opt_out")
      .eq("id", ctx.memberId)
      .maybeSingle(),
    // Decision 131: whether the studio renews automatically (the pointer below).
    supabase.rpc("my_auto_renew", { p_studio_id: ctx.studioId }),
  ]);
  const ar = (arRaw ?? null) as unknown as MyAutoRenew | null;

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

      {/* Decision 131 note (Step 26): Payment method lives on How you pay. */}
      {ar?.enabled && (
        <p className="m-sub mt-6 text-ink-2" data-testid="payment-method-pointer">
          Payment method: see{" "}
          <Link href="/account/pay#payment-method" className="text-ink underline underline-offset-4">How you pay</Link>
        </p>
      )}

      {/* Decision 128: this phone's push switch, inside the native app only. */}
      <PushSwitch offersOn={!(me?.push_marketing_opt_out ?? false)} appName={studioName} />

      {/* Decision 69: self-service account deletion, muted, at the very bottom. */}
      <div className="mt-8 border-t border-line pt-4">
        <Link href="/account/delete" className="m-sub m-press text-ink-3 underline underline-offset-4">
          Delete my account
        </Link>
      </div>
    </MemberShell>
  );
}
