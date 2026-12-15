// Types for lib/creator-reader.mjs (Decision 134 (p)).
export const READERS: Record<"instagram" | "instagram_backup" | "tiktok", { actor: string; capUsd: number }>;
export function count(v: unknown): number | null;
export function readableUrl(id: string, url: string): string | null;
export function readerInput(reader: string, urls: string[]): Record<string, unknown>;
export function readRow(reader: string, row: unknown): Record<string, unknown>;
export function matchRows(reader: string, items: { id: string; url: string }[], rows: unknown): Record<string, unknown>[];
export function creatorReadResponse(req: Request, opts: {
  env: { INTEGRATIONS_ENCRYPTION_KEY?: string; APIFY_TOKEN?: string };
  now: number;
  fetch: typeof fetch;
  log: (line: string) => void;
}): Promise<Response>;
