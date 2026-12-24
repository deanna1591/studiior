import type { WrappedCopy } from "./wrapped-copy";

export type WrappedBg = "hot" | "bub" | "plum" | "sil" | "white";
export type WrappedCoach = {
  id: string | null; name: string; classes: number;
  face: string | null; poster: string | null; silver: boolean;
};
type Base = { bg: WrappedBg; dark?: boolean; confetti?: boolean; hold?: boolean };

export type WrappedSlide =
  | (Base & { kind: "intro"; eyebrow: string; ribbonTop: string; ribbonBottom: string; hey: string; name: string; line: string })
  | (Base & { kind: "classes"; eyebrow: string; count: number; tag: string; topPercent: number | null; topLead: string; topTail: string; noTop: string })
  | (Base & { kind: "minutes"; lead: string; minutes: number; label: string[]; line: string })
  | (Base & { kind: "first"; eyebrow: string; date: string; line: string; dayOneLabel: string; dayOne: number | null; dayOneLine: string; founding: string | null })
  | (Base & { kind: "favourite"; eyebrow: string; label: string; name: string; burn: number; count: number; line: string; typeLine: string | null })
  | (Base & { kind: "burn"; eyebrow: string; flames: number; tag: string; legend: string | null })
  | (Base & { kind: "coaches"; lead: string; coaches: (WrappedCoach & { rank: number; label: string })[] })
  | (Base & { kind: "topCoach"; eyebrow: string; coach: WrappedCoach; coachLabel: string; together: string })
  | (Base & { kind: "persona"; eyebrow: string; persona: string; emoji: string; line: string; regular: string; dayLabel: string; day: string; timeLabel: string; time: string })
  | (Base & { kind: "streak"; watermark: string; weeks: number; tag: string; line: string })
  | (Base & { kind: "thanks"; lead: string; body: string; signoff: string; from: string })
  | (Base & { kind: "outro"; lead: string; name: string; line: string; last: string })
  | (Base & { kind: "summary"; eyebrow: string; name: string; cells: { value: string; label: string }[]; coach: WrappedCoach | null; coachLabel: string; foot: string; book: string; replay: string })
  | (Base & { kind: "firstCoach"; eyebrow: string | null; coach: WrappedCoach | null; coachLabel: string | null; minutes: string; flames: string | null; flameCount: number; line: string })
  | (Base & { kind: "shortClose"; lead: string[]; book: string; replay: string; spot: WrappedSpot | null; ticket: WrappedTicket | null; href: string })
  | (Base & { kind: "spot"; eyebrow: string; lead: string; spot: WrappedSpot; line: string; book: string; href: string })
  | (Base & { kind: "goal"; eyebrow: string; lead: string; options: WrappedGoalOption[]; selected: number; totalLabel: string; fitLabel: string; button: string })
  | (Base & { kind: "offerEnd"; mode: "start" | "renew"; lead: string; line: string; ticket: WrappedTicket | null; button: string; href: string })
  | (Base & { kind: "bookEnd"; eyebrow: string; lead: string[]; line: string; book: string; href: string })
  // Build 6: the coach version's own slides (lib/wrapped-coach-slides.mjs).
  | (Base & { kind: "coachNumber"; eyebrow: string; count: number; size: number; tag: string | null; lines: string[]; stickers: { value: number; label: string }[] })
  | (Base & { kind: "coachDate"; eyebrow: string; date: string; line: string; sub: string | null; dots: { filled: number; total: number } | null; sticker: { value: number; label: string } | null })
  | (Base & { kind: "regulars"; lead: string; rows: { name: string; label: string }[]; note: string })
  | (Base & { kind: "coachNext"; eyebrow: string; lead: string; when: string; classLine: string; coach: { name: string; face: string | null }; tag: string | null; line: string; button: string })
  | (Base & { kind: "coachGoal"; eyebrow: string; lead: string; options: WrappedCoachGoalOption[]; selected: number; savedKind: string | null; note: string; button: string; saving: string; saved: string; failed: string; less: string; more: string })
  | (Base & { kind: "coachOutro"; lead: string; coach: WrappedCoach; coachLabel: string; line: string })
  | (Base & { kind: "coachSummary"; eyebrow: string; coach: { name: string; face: string | null }; cells: { value: string; label: string }[]; foot: string; book: string; bookHref: string; replay: string });

/** One of the three goals a coach can pick, with its target. */
export type WrappedCoachGoalOption = { kind: "full_houses" | "first_timers" | "classes"; label: string; line: string; target: number };

/** The usual-spot class, worded. */
export type WrappedSpot = {
  when: string; classLine: string; coach: { name: string; face: string | null }; spaces: string | null; href: string;
};
/** The offer ticket. expiresAt is the stored end; sampleSeconds is the staff preview's sample. */
export type WrappedTicket = {
  label: string; off: string; plans: string; endsIn: string; ended: string;
  expiresAt: string | null; serverNow: string | null; sampleSeconds: number | null;
};
export type WrappedGoalOption = { perWeek: number; label: string; total: number; planName: string | null; href: string | null; button?: string };
/** my_wrapped_selling / my_wrapped_open / wrapped_preview_selling. */
export type WrappedSelling = {
  goal?: { per_week: number; total: number; plan_id: string | null; plan_name: string | null }[] | null;
  offer?: {
    pct: number; plans: string[]; plan_ids: string[]; hours?: number; sample?: boolean;
    started: boolean; live: boolean; used?: boolean; expires_at?: string;
  } | null;
  friend?: boolean;
  now?: string;
};

/** my_wrapped_extras / wrapped_preview_extras (build 4). */
export type WrappedExtras = {
  thanks_body?: string | null;
  thanks_from?: string | null;
  font?: { regular?: string | null; italic?: string | null } | null;
  coaches?: Record<string, { poster?: string | null; silver?: boolean }> | null;
  plan_renews?: boolean;
};

export type WrappedCard = {
  kind: string;
  /** Build 6c: the one Wrapped sentence, written by the database. */
  title?: string | null;
  season?: { id?: string; name?: string; starts_on?: string; ends_on?: string; status?: string } | null;
  version?: string;
  figures?: Record<string, unknown> | null;
  totals?: { eligible_members?: number } | null;
};

export function shortDate(iso: string | null | undefined): string;
export function hour12(t: string | number | null | undefined): string;
export function ordinal(n: number | string): string;
export function typeParts(typeName: string | null | undefined): { label: string; name: string; full: string; key: string };
export function seasonWords(seasonName: string | null | undefined, studioName?: string | null): { brand: string; season: string };
export function dayDate(iso: string | null | undefined): string;
export function monthAfter(iso: string | null | undefined): string;
export function wrappedEnding(card: WrappedCard | null | undefined, extras?: WrappedExtras | null): "comeback" | "start" | "renew" | "book";
export function buildWrappedSlides(input: {
  card: WrappedCard | null | undefined;
  studioName?: string;
  types?: { name: string; burn_rate: number | null }[];
  coaches?: Record<string, { face?: string | null; poster?: string | null; silver?: boolean }>;
  copy?: WrappedCopy;
  selling?: WrappedSelling | null;
  spotFace?: string | null;
  links?: { plans: string; book: string; classPage: (id: string) => string };
  extras?: WrappedExtras | null;
}): {
  version: "full" | "short"; brand: string; season: string; slides: WrappedSlide[];
  /** Build 5: the summary card a shared image falls back to. */
  shareSummary: Extract<WrappedSlide, { kind: "summary" }>;
} | null;
export function shortPlanName(name: string | null | undefined): string | null;
export function wrappedTitle(
  home: { title?: string | null; season?: { name?: string | null; ends_on?: string | null } | null } | null | undefined,
  studioName?: string, copy?: WrappedCopy,
): string | null;
export function wrappedHomeWords(card: WrappedCard | null | undefined, copy?: WrappedCopy, studioName?: string):
  { banner: string; bannerOpen: string; cardTitle: string; cardBody: string; cardButton: string } | null;
