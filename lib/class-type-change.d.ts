// Types for lib/class-type-change.mjs (Decision 42 (c)).
export function typeConfirmLine(booked: number, className: string): string;
export function uncoveredLine(names: string[] | null | undefined, className: string): string | null;
export function typeChangedLine(className: string, notified: number): string;
export function canChangeType(
  c: { cancelled?: boolean; isPrivate?: boolean; startsAtMs?: number },
  nowMs?: number,
): boolean;
