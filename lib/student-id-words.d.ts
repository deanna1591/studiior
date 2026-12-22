export type StudentStatus = {
  on: boolean; verified: boolean; verified_until: string | null; school: string | null;
  waiting: boolean; tries_left: number; rejected_today: boolean; last: string | null;
  can_upload: boolean; uploaded: boolean;
};
export const STUDENT_ID_NOTICE: string;
export function studentResultMessage(result: string | null | undefined, o?: { until?: string | null; triesLeft?: number }): string;
export function studentStatusLine(status: StudentStatus | null | undefined): string;
export function studentStepDone(status: StudentStatus | null | undefined): boolean;
export const SCHOOL_OTHER: string;
export function parseSchoolList(text: unknown): string[];
export function schoolChoices(list: unknown): string[] | null;
export function schoolToSend(choice: string | null | undefined, typed: string | null | undefined): string;
export function studentLongDate(iso: string | null | undefined): string;
