"use client";

import Link from "next/link";
import { useState, useTransition } from "react";
import { INVITE_LINE } from "@/lib/auto-renew";
import { closeAutoRenewInvite } from "@/app/member/account/profile/method-actions";

/** Decision 131 part 10: the Home card for members already on a recurring plan.
 *  Goes to Profile; shows until a method is saved or the member closes it. */
export default function AutoRenewInvite() {
  const [gone, setGone] = useState(false);
  const [, start] = useTransition();
  if (gone) return null;
  return (
    <div className="m-card mb-4 flex items-center gap-2 px-4 py-3" data-testid="auto-renew-invite">
      <Link href="/account/profile#payment-method" className="m-press flex min-w-0 flex-1 items-center justify-between gap-3">
        <span className="m-body text-ink">{INVITE_LINE}</span>
        <span className="m-sub shrink-0 font-semibold text-ink">Set up ›</span>
      </Link>
      <button type="button" aria-label="Close" className="m-tap m-press shrink-0 px-1 text-ink-3"
              onClick={() => { setGone(true); start(() => closeAutoRenewInvite()); }}>×</button>
    </div>
  );
}
