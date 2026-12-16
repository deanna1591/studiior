export type Pt = [number, number];
export function ticks(max: number, want?: number): number[];
export function colX(i: number, n: number): number;
export function valY(v: number, top: number): number;
export function linePieces(values: (number | null)[], top: number, from?: number, to?: number): Pt[][];
export function gapShapes(a: number[], b: number[], top: number): { up: boolean; at: number; points: Pt[] }[];
export function shownLabels(n: number, fit?: number): boolean[];
export function trend(values: (number | null | undefined)[]): Pt[] | null;
export function ticksBetween(min: number, max: number): number[];
