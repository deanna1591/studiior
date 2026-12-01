export const CHAT_MAX: number;
export type ChatFields = { firstName?: string; email?: string; phone?: string; message?: string };
export function chatValidate(f: ChatFields): {
  ok: boolean;
  errors: Partial<Record<"firstName" | "email" | "phone" | "message", string>>;
  value: Required<ChatFields>;
};
export function chatSuccessLines(firstName: string, appLogin: boolean): string[];
export function chatFailureLine(contactEmail: string): string;
export function chatButtonColors(accent: string | null | undefined): { fill: string; ink: string };
export function chatRatio(a: number[], b: number[]): number;
export function chatRgb(hex: string): number[] | null;
export function configureChat(html: string, o: { url: string; key: string; slug: string; contact?: string; position?: string }): string;
