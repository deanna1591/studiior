"use client";

import { SAVE_BOX_LABEL } from "@/lib/auto-renew";

/** Decision 131: the checkout box for a recurring plan, ticked by default. The
 *  form posts save=1 while ticked; unticked, the plan is bought for one period. */
export default function SaveMethodBox() {
  return (
    <label className="m-sub flex cursor-pointer items-start gap-2 text-left text-ink-2">
      <input type="checkbox" name="save" value="1" defaultChecked
             className="mt-0.5 h-4 w-4 shrink-0 accent-[var(--accent-solid)]" />
      <span>{SAVE_BOX_LABEL}</span>
    </label>
  );
}
