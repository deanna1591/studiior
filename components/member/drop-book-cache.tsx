"use client";

import { useEffect } from "react";
import { clearBookCache } from "@/lib/book-cache";
import { localStore } from "@/lib/book-store";

/** Decision 126 (b): Book is not showing the timetable (the free-class picker,
 *  or the phone-number sheet), so no timetable is kept to paint next time. */
export default function DropBookCache() {
  useEffect(() => { clearBookCache(localStore()); }, []);
  return null;
}
