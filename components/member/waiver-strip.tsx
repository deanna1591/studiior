"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import { WAIVER_BANNER_BUTTON, WAIVER_BANNER_TEXT, waiverHref } from "@/lib/waiver-banner";

/**
 * Decision 144: shown on every member screen until the studio waiver is signed.
 * No close button, on purpose. "Sign now" carries the screen the member is on,
 * read at the tap (Book changes its address without a page load), so signing
 * brings them back to it.
 */
export default function WaiverStrip() {
  const router = useRouter();
  return (
    <div className="mx-auto max-w-lg px-4 pb-2 pt-1">
      <div className="m-card flex items-center justify-between gap-3 px-4 py-3" role="status" data-testid="waiver-strip">
        <p className="m-sub text-ink">{WAIVER_BANNER_TEXT}</p>
        <Link
          href="/waiver"
          onClick={(e) => {
            if (e.metaKey || e.ctrlKey || e.shiftKey) return;
            e.preventDefault();
            router.push(waiverHref(window.location.pathname, window.location.search));
          }}
          className="m-tap m-press inline-flex shrink-0 items-center rounded-full px-4 text-[13px] font-bold"
          style={accentSolid()}
        >
          {WAIVER_BANNER_BUTTON}
        </Link>
      </div>
    </div>
  );
}
