"use client";

import { useEffect, useState, useSyncExternalStore } from "react";
import { usePathname, useRouter } from "next/navigation";
import Sheet from "@/components/member/sheet";
import ClassDetailBody from "@/components/member/class-detail-body";
import { sheetStore, closeSheet } from "@/lib/sheet-store";
import { seedProps, CHECKING_LINE } from "@/lib/sheet-seed";
import { classSheetProps, type ClassSheetPayload } from "@/lib/class-sheet-data";
import type { PresetKey } from "@/lib/theme";

/**
 * Decision 126: the class sheet, drawn by the member layout.
 *
 * It opens the moment a class card is tapped (sheet-store's openSheet runs in
 * the tap, before the router moves) and paints from the card's own data, with
 * the action card reading "Checking your booking…". The member's own state
 * arrives in one call and replaces it in place. The URL still changes to
 * /class/{id}, so back closes the sheet and a refresh opens the full page.
 */
export default function ClassSheetHost({ preset, accent }: { preset: PresetKey; accent: string | null }) {
  const s = useSyncExternalStore(sheetStore.subscribe, sheetStore.snapshot, sheetStore.snapshot);
  const pathname = usePathname();
  const router = useRouter();
  const id = s.openId;
  const onPath = !!id && pathname === `/class/${id}`;

  // The member stepped back out: the URL no longer names this class.
  useEffect(() => {
    if (id && !onPath && !s.navigating) closeSheet();
  }, [id, onPath, s.navigating]);

  // The member's own state for this class: cached for the session, keyed by
  // their last action; the last answer stays on screen while a refetch runs.
  const cached = id ? sheetStore.peek(id) : undefined;
  const [shown, setShown] = useState<{ id: string; data: ClassSheetPayload | null } | null>(null);
  useEffect(() => {
    if (!id) { setShown(null); return; }
    if (cached !== undefined) { setShown({ id, data: cached }); return; }
    let live = true;
    sheetStore.load(id).then((data) => { if (live) setShown({ id, data }); }, () => {});
    return () => { live = false; };
  }, [id, cached, s.tick]);

  const payload = shown && shown.id === id ? shown.data : undefined;
  const ready = payload !== undefined ? classSheetProps(payload) : undefined;

  useEffect(() => {
    if (!id || ready === undefined) return;
    if (ready === null) { if (onPath) router.back(); else closeSheet(); }
    else if ("privateId" in ready) router.replace(`/private/${ready.privateId}`);
  }, [id, ready, onPath, router]);

  if (!id) return null;
  const close = () => { if (onPath) router.back(); else closeSheet(); };
  const first = seedProps(s.seed, sheetStore.clock());

  return (
    <Sheet key={id} preset={preset} accent={accent} onClose={close}>
      {ready && !("privateId" in ready) ? (
        <ClassDetailBody {...ready} />
      ) : first ? (
        <ClassDetailBody {...first} />
      ) : (
        <div className="m-card mt-2 p-4" data-testid="sheet-checking">
          <p className="m-sub text-ink-2">{CHECKING_LINE}</p>
        </div>
      )}
    </Sheet>
  );
}
