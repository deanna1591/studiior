export type FlexOption = {
  occurrence_id: string; name: string; starts_at: string; day_label?: string; time_label?: string;
  coach_first?: string; spots_left?: number; kind?: string; label?: string;
};
export type FlexOffer = {
  show: boolean; cancelled?: boolean; booking_id?: string; occurrence_id?: string; class_name?: string;
  day?: string; time?: string; n_more?: number; minimum?: number; decision_at?: string; decision_time?: string;
  seat_words?: string; options?: FlexOption[]; friend_available?: boolean; friend_url?: string; share_url?: string;
};
export function offerHeadline(o?: Partial<FlexOffer>): string;
export function optionsIntro(o?: { count?: number; seat_words?: string }): string;
export function noOptionLine(o?: Partial<FlexOffer>): string;
export function helpAction(o?: Partial<FlexOffer>): { kind: "friend" | "share"; label: string; url: string };
export function cancelledHeadline(o?: Partial<FlexOffer>): string;
export function cancelledIntro(count?: number): string;
export function flexMoveRefusal(reason: string | null | undefined): string;
export function optionDetail(o?: Partial<FlexOption>): string;
export function funnelLine(o?: { sent?: number; opened?: number; moved?: number }): string;
export function savedLine(n?: number): string;
export function rosterMarks(o?: { nudged?: boolean | null; moved_from?: string | null }): string[];
