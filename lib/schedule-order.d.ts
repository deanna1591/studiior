export type OrderKeys<T> = {
  start?: (row: T) => string | Date | null | undefined;
  id?: (row: T) => string | null | undefined;
};
export function sortByStart<T>(rows: readonly T[] | null | undefined, get?: OrderKeys<T>): T[];
export function nextClass<T>(
  rows: readonly T[] | null | undefined, now?: Date | string,
  get?: OrderKeys<T> & { end?: (row: T) => string | Date | null | undefined },
): T | null;
export function studioDayKey(at: string | Date | null | undefined, timeZone: string): string | null;
export function studioDayLabel(key: string, todayKey: string | null): string;
export function groupByStudioDay<T>(
  rows: readonly T[] | null | undefined,
  opts: OrderKeys<T> & { timeZone: string; now?: Date | string; day?: (row: T) => string },
): { key: string; label: string; items: T[] }[];
