// Types for lib/draft-style.mjs (Decision 149 (b)).
import type { DraftOffer } from "./action-drafts";
export type DraftFacts = { places?: string | null; month?: string | null };
export const STYLE: string;
export function soft(t: string): boolean;
export function untrue(t: string, offer?: DraftOffer | null, facts?: DraftFacts | null): boolean;
export function signOffs(t: string, lines: string[]): number;
export function cleanVoice(v: string | null | undefined): string;
export function factLines(facts: DraftFacts | null | undefined, mark?: boolean): string[];
export function hurry(facts: DraftFacts | null | undefined): string | null;
