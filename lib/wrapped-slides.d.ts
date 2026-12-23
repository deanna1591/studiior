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
  | (Base & { kind: "shortClose"; lead: string[]; book: string; replay: string });

export type WrappedCard = {
  kind: string;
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
export function buildWrappedSlides(input: {
  card: WrappedCard | null | undefined;
  studioName?: string;
  types?: { name: string; burn_rate: number | null }[];
  coaches?: Record<string, { face?: string | null; poster?: string | null; silver?: boolean }>;
  copy?: WrappedCopy;
}): { version: "full" | "short"; brand: string; season: string; slides: WrappedSlide[] } | null;
export function wrappedHomeWords(card: WrappedCard | null | undefined, copy?: WrappedCopy):
  { banner: string; bannerOpen: string; cardTitle: string; cardBody: string; cardButton: string } | null;
