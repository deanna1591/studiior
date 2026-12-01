"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { routeShowsSheet } from "@/lib/sheet-store";

/** Decision 126: the intercepting route's only job. The sheet is drawn by the
 *  member layout's ClassSheetHost; this marks it open for a class reached
 *  without a tap on a card (Home, history, a back-forward step). */
export default function OpenClassSheet({ id }: { id: string }) {
  const router = useRouter();
  useEffect(() => { if (!routeShowsSheet(id)) router.back(); }, [id, router]);
  return null;
}
