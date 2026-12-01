"use client";

import dynamic from "next/dynamic";
import { useEffect } from "react";
import type { PresetKey } from "@/lib/theme";

/**
 * Decision 126 item 6 (bundle): the class sheet's code is not part of any
 * page's first load. It is fetched while the browser is idle after the page is
 * up, so it is in hand before the first tap; the store records a tap even if
 * it lands first, and the sheet draws the moment the code arrives.
 */
const load = () => import("@/components/member/class-sheet-host");
const Host = dynamic(load, { ssr: false });

export default function ClassSheetHostLazy(props: { preset: PresetKey; accent: string | null }) {
  useEffect(() => {
    const w = window as unknown as { requestIdleCallback?: (cb: () => void) => number };
    const warm = () => { void load(); void import("@/lib/supabase/client"); };
    if (w.requestIdleCallback) w.requestIdleCallback(warm);
    else setTimeout(warm, 200);
  }, []);
  return <Host {...props} />;
}
