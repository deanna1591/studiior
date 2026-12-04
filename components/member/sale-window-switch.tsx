"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { msToNextFlip, windowState, type WindowState } from "@/lib/plan-ics";

// setTimeout holds at most 2^31 - 1 ms (about 24.8 days); a longer wait is
// taken in steps and re-checked.
const MAX_WAIT = 2_147_000_000;

/**
 * Decision 132 (a): shows `before` until the sale start, `on` inside the
 * window and nothing after the end, flipping at the exact minute on an open
 * page with no reload. The server renders the same state first, so there is
 * no flash. With `refreshAtFlip` (the /buy/{plan} page) a flip asks the server
 * for the page again instead, because the buy form is rendered there.
 */
export default function SaleWindowSwitch({ startsAt, endsAt, initial, before, on, refreshAtFlip = false }: {
  startsAt: string | null | undefined; endsAt: string | null | undefined;
  initial: WindowState; before: ReactNode; on: ReactNode; refreshAtFlip?: boolean;
}) {
  const router = useRouter();
  const [state, setState] = useState<WindowState>(initial);
  const shown = useRef<WindowState>(initial);

  useEffect(() => {
    const plan = { sale_starts_at: startsAt, sale_ends_at: endsAt };
    let timer: ReturnType<typeof setTimeout> | undefined;
    const tick = () => {
      const next = windowState(plan);
      if (next !== shown.current) {
        shown.current = next;
        setState(next);
        if (refreshAtFlip) router.refresh();
      }
      const wait = msToNextFlip(plan);
      if (timer) clearTimeout(timer);
      if (wait != null) timer = setTimeout(tick, Math.min(wait + 250, MAX_WAIT));
    };
    tick();
    // A phone that slept past the start catches up when it wakes.
    const wake = () => { if (document.visibilityState === "visible") tick(); };
    document.addEventListener("visibilitychange", wake);
    return () => { if (timer) clearTimeout(timer); document.removeEventListener("visibilitychange", wake); };
  }, [startsAt, endsAt, refreshAtFlip, router]);

  if (state === "before") return <>{before}</>;
  if (state === "on") return <>{on}</>;
  return null;
}
