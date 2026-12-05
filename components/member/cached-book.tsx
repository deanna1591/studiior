"use client";

import { useSyncExternalStore } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import MemberHeader from "./header";
import TabBar from "./tab-bar";
import { tabsFor } from "@/lib/creator-shell";
import AnnounceStrip, { type StripItem } from "./announce-strip";
import BookWeek, { type DayBundle } from "./book-week";
import BookHorizon, { type HorizonText } from "./book-horizon";
import type { StripDay } from "./date-strip";
import type { MonthDay } from "./week-strip";
import { themeVars, neutralAccent } from "@/lib/theme";
import { snapshot } from "@/lib/book-store";
import type { BookPhotos } from "@/lib/book-cache";

/**
 * Decision 126 (b): what a tap on Book paints while the fresh list is on its
 * way. The last list this phone showed (lib/book-cache, localStorage), inside
 * the same member frame (its header data from memory, lib/book-store). It is a
 * picture: nothing in the list responds until the fresh list replaces it, so a
 * stale count can never start a booking. With nothing saved, today's skeleton.
 */
const subscribe = () => () => {};
const inert = async () => ({}) as never;

type View = {
  bundle: DayBundle; initialOffset: number; stripDays: StripDay[]; monthDays: MonthDay[];
  monthView: boolean; monthLabel: string; showAll: boolean;
  types: { id: string; label: string }[]; instructors: { id: string; label: string }[];
  freeFirstEligible: boolean; freeEligibleIds: string[]; currency: string;
  opensBeforeMin: number; closesAfterMin: number; photos: BookPhotos;
  horizonText: HorizonText; banners: StripItem[]; privateSessions: boolean; backToFreeHref: string | null;
};

function Skeleton() {
  return (
    <div aria-live="polite" aria-busy="true" className="space-y-3" data-testid="book-skeleton">
      <span className="sr-only">Loading classes</span>
      {[0, 1, 2, 3].map((i) => (
        <div key={i} className="m-card flex items-stretch gap-3 py-4 pl-4 pr-4">
          <div className="h-12 w-14 shrink-0 animate-pulse rounded-lg bg-line" />
          <div className="min-w-0 flex-1 space-y-2 py-1">
            <div className="h-4 w-1/2 animate-pulse rounded bg-line" />
            <div className="h-3 w-3/4 animate-pulse rounded bg-line" />
          </div>
          <div className="h-9 w-16 shrink-0 animate-pulse rounded-full bg-line" />
        </div>
      ))}
    </div>
  );
}

export default function CachedBook() {
  const snap = useSyncExternalStore(subscribe, snapshot, () => null);
  const path = usePathname();
  const shell = snap?.shell ?? null;
  const view = path === "/book" ? (snap?.entry?.view as unknown as View | undefined) ?? null : null;

  const body = view ? (
    <div style={{ pointerEvents: "none" }} aria-busy="true" data-testid="book-cached">
      <AnnounceStrip items={view.banners ?? []} />
      {view.privateSessions && (
        <span className="m-card mb-4 flex items-center justify-between px-4 py-3">
          <span>
            <span className="m-body block font-semibold text-ink">Private sessions</span>
            <span className="m-sub text-ink-2">1:1, Duo or Trio</span>
          </span>
          <span className="m-sub font-semibold text-ink" aria-hidden>›</span>
        </span>
      )}
      {view.backToFreeHref && (
        <Link href={view.backToFreeHref} className="mb-3 inline-block text-[13px] text-lime-text underline underline-offset-4">
          ← Back to your free class
        </Link>
      )}
      <BookWeek
        bundles={[view.bundle]}
        initialOffset={view.bundle.offset}
        stripDays={view.stripDays}
        monthDays={view.monthDays}
        monthView={view.monthView}
        monthLabel={view.monthLabel}
        showAll={view.showAll}
        horizon={<BookHorizon text={view.horizonText} />}
        types={view.types}
        instructors={view.instructors}
        initialType=""
        initialInstructor=""
        bookClass={inert}
        bookFirstFree={inert}
        freeFirstEligible={view.freeFirstEligible}
        freeEligibleIds={view.freeEligibleIds}
        selfCheckIn={inert}
        startCheckout={inert}
        payAtDesk={inert}
        cancelBooking={inert}
        currency={view.currency}
        opensBeforeMin={view.opensBeforeMin}
        closesAfterMin={view.closesAfterMin}
        photos={view.photos}
      />
    </div>
  ) : <Skeleton />;

  if (!shell) {
    return <div className="m-page"><main className="m-scroll mx-auto max-w-lg px-4 pb-24 pt-4">{body}</main></div>;
  }
  const vars = themeVars(shell.preset, shell.accent ?? neutralAccent(shell.preset)) as React.CSSProperties;
  return (
    <div className="m-page" style={vars}>
      <MemberHeader studioName={shell.studioName} logoUrl={shell.logoUrl} memberName={shell.memberName}
        avatarUrl={shell.avatarUrl} messagesEnabled={shell.messagesEnabled} hasUnreadMessage={shell.hasUnreadMessage} />
      <main className="m-scroll mx-auto max-w-lg px-4 pb-24 pt-1">{body}</main>
      <TabBar badges={{ "/": shell.openOffers }} tabs={tabsFor(shell.creatorShell) ?? undefined} />
    </div>
  );
}
