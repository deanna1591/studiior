"use client";

import { useEffect, useState } from "react";
import { buttonQuietClass } from "@/components/ui";

/**
 * Decision 148 (13): on a phone the overview closes to its cards, because the
 * members to reach are further down. The choice is remembered on this device.
 * On a wider screen the charts are always open.
 */
const KEY = "studiior.overview.charts";
export default function ShowCharts({ children }: { children: React.ReactNode }) {
  const [open, setOpen] = useState(false);
  useEffect(() => { try { setOpen(localStorage.getItem(KEY) === "open"); } catch { /* storage is off */ } }, []);
  const flip = () => {
    const next = !open;
    setOpen(next);
    try { localStorage.setItem(KEY, next ? "open" : "closed"); } catch { /* storage is off */ }
  };
  return (
    <>
      <button type="button" onClick={flip} aria-expanded={open} aria-controls="overview-charts" className={`mt-3 w-full text-center md:hidden ${buttonQuietClass}`}>
        {open ? "Hide charts" : "Show charts"}
      </button>
      <div id="overview-charts" className={`mt-3 md:block ${open ? "block" : "hidden"}`}>{children}</div>
    </>
  );
}
