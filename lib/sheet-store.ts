"use client";

import { createSheetCache } from "@/lib/sheet-cache";
import type { SheetSeed, SheetClock } from "@/lib/sheet-seed";
import type { ClassSheetPayload } from "@/lib/class-sheet-data";

/**
 * Decision 126: the one client store behind the class sheet.
 *
 * A tap on a class card calls openSheet() synchronously, BEFORE the router
 * navigates, so the sheet paints in the next frame from the card's own data.
 * The member's own state comes from member_class_sheet, fetched straight from
 * the browser (one request, no Next server hop) through a session cache keyed
 * by the member's last action. The intercepting route itself does no work: it
 * only marks the sheet open when a class was reached some other way.
 */
type State = { openId: string | null; seed: SheetSeed | null; navigating: boolean; tick: number };

let state: State = { openId: null, seed: null, navigating: false, tick: 0 };
let clock: SheetClock | null = null;
const seeds = new Map<string, SheetSeed>();
const listeners = new Set<() => void>();
const emit = () => { state = { ...state, tick: state.tick + 1 }; listeners.forEach((l) => l()); };

type Browser = ReturnType<typeof import("@/lib/supabase/client").createClient>;
let supa: Browser | null = null;
const cache = createSheetCache<ClassSheetPayload | null>(async (id) => {
  if (!supa) { const { createClient } = await import("@/lib/supabase/client"); supa = createClient(); }
  const { data, error } = await supa.rpc("member_class_sheet", { p_occurrence_id: id });
  if (error) throw error;
  return (data ?? null) as unknown as ClassSheetPayload | null;
});

export const sheetStore = {
  subscribe(l: () => void) { listeners.add(l); return () => { listeners.delete(l); }; },
  snapshot: () => state,
  clock: () => clock,
  peek: (id: string) => cache.peek(id),
  load: (id: string) => cache.load(id),
};

/** The list registers what it knows: the studio clock and each row's seed. */
export function registerSheetData(c: SheetClock, rows: SheetSeed[]) {
  clock = c;
  for (const r of rows) seeds.set(r.id, r);
}

/** The member's last action (member_book_list.last_action): a change drops
 *  every cached sheet, and an open one refetches. */
export function setSheetVersion(v: string | null) {
  if (cache.setVersion(v)) emit();
}

/** Called on the tap, before navigation: paint now, fetch now. */
export function openSheet(id: string, seed?: SheetSeed | null) {
  if (state.openId === id) return;  // a second tap never duplicates work
  state = { ...state, openId: id, seed: seed ?? seeds.get(id) ?? null, navigating: true };
  void cache.load(id).catch(() => {});
  emit();
}

/** Closed with Done before the URL had moved: when the route lands, it steps
 *  straight back out rather than opening the sheet again. */
let closedBeforeRoute: string | null = null;

/** The intercepting route mounted: the URL now names this class. Returns
 *  false when the member already closed this sheet, so the route steps back. */
export function routeShowsSheet(id: string): boolean {
  if (closedBeforeRoute === id) { closedBeforeRoute = null; return false; }
  if (state.openId !== id) {
    state = { ...state, openId: id, seed: seeds.get(id) ?? null };
    void cache.load(id).catch(() => {});
  }
  state = { ...state, navigating: false };
  emit();
  return true;
}

export function closeSheet() {
  if (!state.openId) return;
  if (state.navigating) closedBeforeRoute = state.openId;
  state = { ...state, openId: null, seed: null, navigating: false };
  emit();
}

/** After a booking, cancel, hold or purchase made from the sheet itself. */
export function memberChanged() {
  cache.invalidate();
  emit();
}

if (typeof window !== "undefined") {
  window.addEventListener("studiior:member-changed", memberChanged);
}
