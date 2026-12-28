import Link from "next/link";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import { formatMoney } from "@/lib/format-money";
import BestiePoll from "./poll";

export const dynamic = "force-dynamic";

/**
 * Decision 151, build 1 — the host returns here from the Xendit checkout. The
 * callback books the host and makes the share link; this screen waits for the
 * purchase to flip, then points at the Bestie Pass page where the link lives.
 * RLS shows a purchase only to the member who made it.
 */
export default async function BestiePaid({ params }: { params: { id: string } }) {
  const { supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } =
    await memberScreen();

  const { data: purchase } = await supabase
    .from("xendit_purchases").select("status, amount_cents, currency, bestie_group_id")
    .eq("id", params.id).maybeSingle();

  // The group table is staff-only; the host reads their own through the function.
  let credited = false;
  // Build 6: the value that came back, which is the whole group price even when
  // part of it was paid with studio credit.
  let creditedCents: number | null = null;
  if (purchase?.status === "succeeded" && purchase.bestie_group_id) {
    const { data: ctxRow } = await supabase.from("xendit_purchases").select("studio_id").eq("id", params.id).maybeSingle();
    if (ctxRow?.studio_id) {
      const { data: mine } = await supabase.rpc("bestie_my_groups", { p_studio_id: ctxRow.studio_id });
      const g = ((mine ?? []) as unknown as { id: string; status: string; amount_cents?: number }[]).find((x) => x.id === purchase.bestie_group_id);
      credited = g?.status === "credited";
      creditedCents = g?.amount_cents ?? null;
    }
  }

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl}
                 studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      <Link href="/bestie" className="m-sub m-press mb-3 inline-flex items-center gap-1 text-ink-2">
        <Icon name="chevron-left" size={16} /> Bestie Pass
      </Link>
      <h1 className="m-title mb-4 text-ink">Your payment</h1>
      {!purchase || !purchase.bestie_group_id ? (
        <div className="m-card p-5 text-center">
          <p className="text-[16px] font-semibold text-ink">We couldn&rsquo;t find that payment</p>
          <p className="m-sub mt-1 text-ink-2">It may belong to a different account.</p>
          <Link href="/bestie" className="m-press mt-3 inline-block text-lime-text underline underline-offset-4">
            Back to Bestie Pass
          </Link>
        </div>
      ) : purchase.status === "succeeded" ? (
        <div className="m-card p-5 text-center" data-testid="bestie-paid">
          <div className="mx-auto mb-2 flex h-11 w-11 items-center justify-center rounded-full"
               style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>
            <Icon name="tick" size={22} />
          </div>
          {credited ? (
            <>
              <p className="text-[16px] font-semibold text-ink">Your payment went through, but the class filled first</p>
              <p className="m-sub mt-1 text-ink-2">
                We could not hold your group&rsquo;s seats. Nothing is lost: your{" "}
                <span className="num">{formatMoney(creditedCents ?? purchase.amount_cents, purchase.currency)}</span> is on your
                account as studio credit.
              </p>
            </>
          ) : (
            <>
              <p className="text-[16px] font-semibold text-ink">You&rsquo;re all set</p>
              <p className="m-sub mt-1 text-ink-2">
                Your seat is booked and the rest are held for your besties. Share your link next.
              </p>
            </>
          )}
          <Link href="/bestie" className="m-press mt-3 inline-block text-lime-text underline underline-offset-4">
            {credited ? "Back to Bestie Pass" : "Get your share link"}
          </Link>
        </div>
      ) : (
        <BestiePoll id={params.id} initialStatus={purchase.status} />
      )}
    </MemberShell>
  );
}
