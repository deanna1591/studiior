"use client";

import { useEffect, useRef } from "react";
import { useRouter } from "next/navigation";
import { registerSheetData, setSheetVersion } from "@/lib/sheet-store";
import { resumeShouldRefresh } from "@/lib/resume";

/**
 * Decision 126, on the Book list:
 *  - the studio clock the class sheet paints its first frame in;
 *  - the member's last action (member_book_list.last_action), so a booking,
 *    cancel, hold or purchase drops every cached sheet;
 *  - resume: coming back after a minute or more in the background refreshes
 *    the list's data in place (router.refresh, never a reload of the route).
 */
export default function SheetData({ timeZone, timeFormat, waitlistEnabled, version }: {
  timeZone: string; timeFormat: "24h" | "12h"; waitlistEnabled: boolean; version: string | null;
}) {
  const router = useRouter();
  registerSheetData({ timeZone, timeFormat, waitlistEnabled }, []);
  useEffect(() => { setSheetVersion(version); }, [version]);
  const hiddenAt = useRef<number | null>(null);
  useEffect(() => {
    const onVis = () => {
      if (document.visibilityState === "hidden") { hiddenAt.current = Date.now(); return; }
      if (resumeShouldRefresh(hiddenAt.current, Date.now())) router.refresh();
      hiddenAt.current = null;
    };
    document.addEventListener("visibilitychange", onVis);
    return () => document.removeEventListener("visibilitychange", onVis);
  }, [router]);
  return null;
}
