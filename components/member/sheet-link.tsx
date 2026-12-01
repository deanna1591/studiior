"use client";

import Link from "next/link";
import { openSheet } from "@/lib/sheet-store";
import type { SheetSeed } from "@/lib/sheet-seed";

/** Decision 126: the card's link. The tap opens the sheet from the card's own
 *  data in the same frame, then the router moves the URL to /class/{id}. */
export default function SheetLink({ href, seed, label, children }: {
  href: string; seed?: SheetSeed | null; label: string; children?: React.ReactNode;
}) {
  return (
    <Link href={href} className="absolute inset-0" aria-label={label}
          onClick={(e) => {
            if (e.metaKey || e.ctrlKey || e.shiftKey || e.button !== 0) return;
            const id = href.split("?")[0].split("/").pop();
            if (id) openSheet(id, seed ?? null);
          }}>
      {children}
    </Link>
  );
}
