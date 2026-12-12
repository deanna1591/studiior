export function navDirection(label: string | null | undefined): -1 | 0 | 1;
export function prefetchOnIntent(a: {
  kind: "pointer" | "focus"; pointerType: string; hoverCapable: boolean;
  view: "day" | "week" | "month"; target: string | null; instructorParam?: string | null;
}): string | null;
