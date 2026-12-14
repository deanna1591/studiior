"use client";

import { useEffect } from "react";

const TEST_ID: Record<string, string> = {
  post: "creator-post", insights: "creator-insights", sessions: "creator-sessions",
};

/**
 * Decision 134 (l) part 6: /creator?open=... scrolls to that form or list once
 * the page is drawn. When the block is not on the page (nothing to book, the
 * post not open yet) the page simply stays at the top.
 */
export default function OpenAt({ block }: { block: string | null }) {
  useEffect(() => {
    const id = block ? TEST_ID[block] : null;
    if (!id) return;
    const el = document.querySelector(`[data-testid="${id}"]`);
    if (el) el.scrollIntoView({ block: "start", behavior: "auto" });
  }, [block]);
  return null;
}
