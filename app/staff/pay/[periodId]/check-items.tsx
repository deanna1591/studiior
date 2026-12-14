"use client";

import { useRouter } from "next/navigation";
import { HeldRow } from "./close";
import type { HeldClass } from "../actions";
import { CHECK_HEADING } from "@/lib/pay-state";

/**
 * Decision 141 (3): classes decided to run where nobody was checked in. The
 * manager settles each: it ran (the coach is paid the amount on the line) or
 * it did not run. Only these block the period from closing.
 */
export default function CheckItems({ items, periodId }: { items: HeldClass[]; periodId: string }) {
  const router = useRouter();
  return (
    <div className="mb-4 max-w-2xl rounded border-l-[3px] bg-surface px-3 py-2.5" style={{ borderLeftColor: "var(--coral)" }} data-testid="check-this-class">
      <p className="text-[13px] font-semibold text-ink">{CHECK_HEADING}</p>
      <p className="text-[12px] text-ink-2">Nobody was checked in for {items.length === 1 ? "this class" : "these classes"}. Say whether {items.length === 1 ? "it" : "each"} ran.</p>
      <ul className="mt-1.5">
        {items.map((h) => <HeldRow key={h.occurrence_id} h={h} periodId={periodId} onDone={() => router.refresh()} />)}
      </ul>
    </div>
  );
}
