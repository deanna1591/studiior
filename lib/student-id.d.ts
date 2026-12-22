export const STUDENT_ID_SERVER_LIMIT_BYTES: number;
export const STUDENT_ID_MAX_PX: number;
export const STUDENT_ID_MAX_BYTES: number;
export const STUDENT_ID_ACCEPT_BYTES: number;
export type StudentAnswer = { result: "pass" | "unsure" | "fail"; school: string | null; expires: string | null };
export function studentIdRequest(a: { name: string; school: string; today: string; base64: string; mediaType?: string }):
  { system: string; messages: object[]; output_config: object };
export function readStudentAnswer(message: unknown): StudentAnswer;
export function studentResultBody(id: string, result: string | null, school: string | null, expires: string | null): string;
export function signStudentResult(keyHex: string, now: number, id: string, result: string | null, school: string | null, expires: string | null): { ts: number; sig: string };
export function studentPhotoProblem(file: { size: number; type: string } | null | undefined): string | null;
