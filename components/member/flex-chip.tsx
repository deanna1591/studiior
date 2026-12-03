import { memberClassChip, type MemberChip } from "@/lib/flex-state";

/**
 * Decision 22 (h): the one chip for a class on member screens. The words come
 * from lib/flex-state.mjs (memberClassChip), which public_schedule's chip
 * mirrors, so the member app and the Webflow embed always say the same thing.
 * The colours and animations are the .m-chip rules in app/globals.css.
 *
 *   Always runs (core) · Spots open · {n} more to go · ✓ Class confirmed ·
 *   {n} left / Last spot (replaces the tier chip when 1 or 2 places are left)
 */
export type FlexChipInput = {
  tier: string | null | undefined; paid?: number | null; min?: number | null;
  reached?: boolean | null; committed?: boolean | null; isPrivate?: boolean; hidden?: boolean;
  /** Decision 129: a held-open class's final cut-off, formatted ("10:00 AM"). */
  bookBy?: string | null;
};

export function ChipView({ chip, className = "" }: { chip: MemberChip | null; className?: string }) {
  if (!chip) return null;
  const dot = chip.anim === "live-orange" || chip.anim === "live-accent";
  return (
    <span className={`m-chip m-chip-${chip.tone} ${className}`}>
      {dot && <span className="m-chip-dot" aria-hidden />}
      {chip.label}
    </span>
  );
}

/** The chip for a class: core when `alwaysRuns`, else the flex state, with the
 *  spots-left rule applied when `spots` is given. */
export function classChipFor({ alwaysRuns = false, flexState = null, spots = null, short = false }: {
  alwaysRuns?: boolean; flexState?: FlexChipInput | null; spots?: number | null; short?: boolean;
}): MemberChip | null {
  const tier = alwaysRuns ? "core" : flexState ? (flexState.tier ?? "flex") : null;
  return memberClassChip({
    tier, paid: flexState?.paid ?? 0, min: flexState?.min ?? 0,
    reached: flexState?.reached, committed: flexState?.committed, bookBy: flexState?.bookBy ?? null,
    isPrivate: flexState?.isPrivate, hidden: flexState?.hidden, spots, short,
  });
}

/** The flex-only chip (Home's next-class card): no spots rule. */
export function FlexChip({ state, className = "" }: { state: FlexChipInput; className?: string }) {
  return <ChipView chip={classChipFor({ flexState: state })} className={className} />;
}
