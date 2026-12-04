export type IcsPlan = {
  id: string; name: string; badge?: string | null; description?: string | null;
  sale_starts_at?: string | null; sale_ends_at?: string | null;
};
export type IcsStudio = {
  name: string; app_banner_name?: string | null; timezone: string; time_format?: string | null;
};
export type PlanEvent = { title: string; details: string; url: string; start: number; end: number; hasEnd: boolean };
export type WindowState = "before" | "on" | "after";

export const ADD_TO_CALENDAR: string;
export const ADD_TO_GOOGLE: string;
export function windowState(plan: Pick<IcsPlan, "sale_starts_at" | "sale_ends_at"> | null | undefined, now?: number | string | Date): WindowState;
export function msToNextFlip(plan: Pick<IcsPlan, "sale_starts_at" | "sale_ends_at"> | null | undefined, now?: number | string | Date): number | null;
export function startsLine(iso: string, timeZone: string, timeFormat?: string): string;
export function planEvent(plan: IcsPlan, studio: IcsStudio, origin: string): PlanEvent;
export function icsStamp(t: number): string;
export function icsText(s: string | null | undefined): string;
export function foldLine(line: string): string;
export function buildIcs(plan: IcsPlan, studio: IcsStudio, opts: { origin: string; host: string; now?: number }): string;
export function googleCalendarUrl(plan: IcsPlan, studio: IcsStudio, origin: string): string;
export function icsFileName(plan: IcsPlan, studio: IcsStudio): string;
export function reminderPath(planId: string): string;
