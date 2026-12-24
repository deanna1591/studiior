"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { accentSolid } from "@/lib/accent-pair";
import { Icon } from "@/components/member/icons";
import { bannerDismissed, dismissBanner } from "@/lib/wrapped-banner";

/**
 * Decision 152, build 4 — the Wrapped line on Home, with an X.
 *
 * The same filled bar as a banner announcement (the accent's primary pair).
 * Tapping it opens the member's Wrapped; the X puts it away on this device for
 * this season (lib/wrapped-banner.mjs). The What's on card further down is not
 * touched by the X. It draws nothing until it has looked at the device's
 * storage, so a banner that was put away never flashes back.
 */
export default function WrappedBanner({
  seasonId, title, openLabel, href = "/wrapped", testId = "home-wrapped-banner",
}: {
  seasonId: string; title: string; openLabel: string;
  /** Build 6: the coach app's home uses the same bar for the coach version. */
  href?: string; testId?: string;
}) {
  const [show, setShow] = useState<boolean | null>(null);
  useEffect(() => {
    setShow(!bannerDismissed(typeof window === "undefined" ? null : window.localStorage, seasonId));
  }, [seasonId]);
  if (!show) return null;
  return (
    <div className="mb-4" data-testid={testId}>
      <div className="flex items-center gap-2 rounded-2xl px-3.5 py-2.5" style={accentSolid()}>
        <Link href={href} className="m-press flex min-w-0 flex-1 items-center gap-1.5 text-left"
              aria-label={`${title}: ${openLabel}`}>
          {/* Build 6c: a long sentence wraps onto a second line; it is never cut off. */}
          <span className="min-w-0 text-[14px] font-semibold leading-5" style={{ overflowWrap: "anywhere" }}>{title}</span>
          <Icon name="arrow-out" size={15} className="shrink-0 opacity-90" />
        </Link>
        <button type="button" aria-label="Dismiss" data-testid={`${testId}-dismiss`}
                className="m-press shrink-0 rounded-full p-1 opacity-90"
                onClick={() => { dismissBanner(window.localStorage, seasonId); setShow(false); }}>
          <Icon name="x" size={16} />
        </button>
      </div>
    </div>
  );
}
