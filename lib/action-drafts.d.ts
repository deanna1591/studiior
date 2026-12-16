// Types for lib/action-drafts.mjs (Decision 149).
import type { DraftFacts } from "./draft-style";
export type DraftKind = "email" | "push" | "post" | "whatsapp";
export type DraftStudio = { name: string; slug: string; voice?: string | null; classes?: string[]; facts?: DraftFacts | null };
export type DraftAction = { title: string; do_it?: { kind?: string; audience?: string; page?: string } };
export type EmailDraft = { subject: string; body: string };
export type PushDraft = { title: string; body: string; link: string };
export type PostDraft = { caption: string };
export type WhatsappDraft = { text: string };
export type CodeDraft = { code: string; name: string; pct: number; max_uses: number; starts_on: string; ends_on: string; plan_ids: string[] };
export type DraftFor<K extends DraftKind> = K extends "email" ? EmailDraft : K extends "push" ? PushDraft : K extends "whatsapp" ? WhatsappDraft : PostDraft;
export type DraftOffer = {
  id: string; kind: "code" | "promotion"; code: string | null; pct: number; ends_on: string; image_url: string | null; year?: number;
  plans: { name: string; type: string; covered: boolean }[];
};
export type Fallback = "ai_cap" | "ai_off" | "ai_rule";
export const FALLBACK_NOTE: Record<Fallback, string>;
export function dayInWords(d: string, year?: number): string;
export function dayShort(d: string, year?: number): string;
export function plansInWords(plans: DraftOffer["plans"]): string;
export function offerFacts(o: DraftOffer): Record<string, string>;
export const EMOJIS: string[];
export const PUSH_TITLE_MAX: number;
export const PUSH_BODY_MAX: number;
export function signOff(studio: DraftStudio): string[];
export function audienceFilter(a: string | undefined): { situation?: string; plan_state?: string };
export function draftRequest(kind: DraftKind, action: DraftAction, studio: DraftStudio, offer?: DraftOffer | null): { system: string; messages: object[]; output_config: object };
export function tidy(t: string, max?: number): string;
export function typed(t: string, offer?: DraftOffer | null): boolean;
export function readDraft<K extends DraftKind>(kind: K, text: string, studio: DraftStudio, offer?: DraftOffer | null, audience?: string | null): DraftFor<K> | null;
export function writtenDraft<K extends DraftKind>(kind: K, action: DraftAction, studio: DraftStudio, offer?: DraftOffer | null): DraftFor<K>;
export function codeDraft(today: string, plans: { id: string; type: string; visibility: string; private_pack?: boolean | null }[]): CodeDraft;
export const PAGES: Record<string, [string, string]>;
export function pageFor(p: string | undefined): [string, string];
export const BUTTON: Record<string, string>;
export type DoTarget = { does: "draft"; label: string } | { does: "open"; href: string; label: string } | { does: "steps" };
export function doTarget(a: { do_it?: { kind?: string; page?: string } | null; effort?: string }): DoTarget;
export const EFFORT: Record<string, string>;
export const KIND: Record<string, string>;
type Money = (cents: number) => string;
export type OwnerAction = {
  id: string; kind: string; title: string; why: string; steps: { page: string; text: string }[]; effort: string;
  do_it: { kind?: string; audience?: string; page?: string }; words: "ai" | "written"; low_cents: number | null; high_cents: number | null;
  confidence: "low" | "medium" | "high" | null; basis: string | null; needs_choice: boolean; due_on: string; late: boolean; carried: boolean; drafted: boolean; campaign_id: string | null;
};
export type Projection = { base_cents: number; low_cents: number; high_cents: number; months: string[] };
export type DoneAction = {
  id: string; title: string; closed_on: string; how: "staff" | "auto"; low_cents: number | null; high_cents: number | null; check_on: string | null;
  result: { before_cents: number; after_cents: number; change_cents: number; from: string; to: string; n: number; enough: boolean } | null;
};
export type ActionListData = {
  currency: string; today: string; can_refresh: boolean; actions: OwnerAction[]; projection: Projection | null; done: DoneAction[]; never: { id: string; title: string }[];
  review: { status: "pending" | "ready" | "written"; at: string; week: string; summary: string | null; why_written: string | null } | null;
};
export function gainText(low: number | null, high: number | null, money: Money): string | null;
export function breakEven(p: Projection | null, money: Money): string | null;
export function resultLine(d: DoneAction, money: Money, day: (d: string) => string): string;
