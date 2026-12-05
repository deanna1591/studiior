export const BOOK_CACHE_PREFIX: string;
export const BOOK_CACHE_WHO: string;
export type BookPhotos = { coaches?: Record<string, string>; class_types?: Record<string, string> };
export type BookCacheStorage = Pick<Storage, "getItem" | "setItem" | "removeItem" | "key" | "length">;
export type BookCacheView = {
  bundle: unknown;
  [k: string]: unknown;
};
export type BookCacheEntry = {
  v: 1;
  studioId: string;
  memberId: string;
  version: string;
  timeZone: string;
  dayKey: string;
  view: BookCacheView;
};
export function bookCacheKey(studioId: string, memberId: string): string;
export function slimRow<T extends Record<string, unknown>>(row: T): Partial<T>;
export function slimBundle<T>(bundle: T | null | undefined): T | null;
export function zonedDayKey(ms: number, timeZone: string): string;
export function saveBookCache(storage: BookCacheStorage | null, entry: {
  studioId: string; memberId: string; version: string | null; timeZone: string; savedAt: number; view: BookCacheView;
}): boolean;
export function readBookCache(storage: BookCacheStorage | null, nowMs: number): BookCacheEntry | null;
export function clearBookCache(storage: BookCacheStorage | null): void;
export function guardMember(storage: BookCacheStorage | null, studioId: string, memberId: string): boolean;
export function dropIfVersionMoved(storage: BookCacheStorage | null, studioId: string, memberId: string, version: string | null): boolean;
export function applyPhotos<R extends { instructorId?: string | null; classTypeId?: string | null; coachAvatar?: string | null; imageUrl?: string | null }>(
  rows: R[], photos: BookPhotos | null | undefined): R[];
