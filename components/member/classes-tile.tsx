"use client";

// Decision 122: the Home "Classes left" tile is the TOTAL across every live
// plan, and tapping it opens the breakdown. Same size and look as its two
// neighbours; only it is a button.

import Link from "next/link";
import { useEffect, useState } from "react";
import { Icon } from "@/components/member/icons";
import type { BreakdownRow } from "@/lib/plan-breakdown";

export type TileBreakdown = {
  rows: BreakdownRow[];
  totalLabel: string;
  unlimited: boolean;
  hasPlans: boolean;
};

export default function ClassesTile({ breakdown }: { breakdown: TileBreakdown }) {
  const [open, setOpen] = useState(false);
  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => { if (e.key === "Escape") setOpen(false); };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open]);

  const value = breakdown.unlimited ? "∞" : breakdown.totalLabel;
  const label = breakdown.unlimited ? "Unlimited" : "Classes left";

  return (
    <>
      <button type="button" onClick={() => setOpen(true)} data-testid="classes-tile"
              aria-haspopup="dialog" className="m-card m-press p-3 text-left">
        <span className="m-icon-sq" aria-hidden><Icon name="ticket" size={14} /></span>
        <p className="num mt-2 text-[21px] font-bold leading-6 text-ink">{value}</p>
        {/* Inside a white card, so --ink-3 is 4.59 on --surface. */}
        <p className="m-subtle text-ink-3">{label}</p>
      </button>
      {open && <ClassesSheet breakdown={breakdown} onClose={() => setOpen(false)} />}
    </>
  );
}

function ClassesSheet({ breakdown, onClose }: { breakdown: TileBreakdown; onClose: () => void }) {
  const title = `Your classes: ${breakdown.totalLabel}`;
  return (
    <>
      <div className="m-sheet-scrim" onClick={onClose} aria-hidden />
      <div role="dialog" aria-modal="true" aria-label={title} className="m-sheet" data-testid="classes-sheet">
        <div className="m-sheet-grab" aria-hidden />
        <div className="m-sheet-body px-5 pb-8 pt-2">
          <p className="m-title text-ink">{title}</p>
          {breakdown.hasPlans ? (
            <PlanRows rows={breakdown.rows} />
          ) : (
            <p className="m-sub mt-3 text-ink-2">You have no plan yet.</p>
          )}
          <Link href="/account/plan" className="m-sub m-press mt-5 inline-flex items-center gap-1 font-semibold text-lime-text">
            View my plan <Icon name="chevron-right" size={16} />
          </Link>
        </div>
      </div>
    </>
  );
}

/** One row per live plan. Shared by the sheet, My plan and Account. */
export function PlanRows({ rows }: { rows: BreakdownRow[] }) {
  return (
    <ul className="mt-3 divide-y divide-line" data-testid="plan-rows">
      {rows.map((r) => (
        <li key={r.membership_id} className="flex items-start justify-between gap-3 py-3">
          <span className="min-w-0">
            <span className="m-body block font-semibold text-ink">{r.plan_name}</span>
            <span className="m-sub block text-ink-2">{r.dateLabel}</span>
          </span>
          <span className="shrink-0 text-right">
            <span className="num m-body block font-semibold text-ink">{r.classesLabel}</span>
            {r.usedFirst && (
              <span className="m-micro mt-1 inline-block rounded-full px-2 py-0.5 text-ink"
                    style={{ background: "var(--accent-chip)" }}>
                Used first
              </span>
            )}
          </span>
        </li>
      ))}
    </ul>
  );
}
