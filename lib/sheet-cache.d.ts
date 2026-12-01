export type SheetCache<T> = {
  readonly version: string;
  peek(id: string): T | undefined;
  load(id: string): Promise<T>;
  setVersion(v: string | null | undefined): boolean;
  invalidate(): void;
  size(): number;
};
export function createSheetCache<T>(fetcher: (id: string) => Promise<T>): SheetCache<T>;
