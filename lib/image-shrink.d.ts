export function squareCrop(
  w: number,
  h: number,
  max: number,
): { sx: number; sy: number; side: number; target: number };

export function shrinkToSquare(file: File, max?: number): Promise<File>;

export function fitBox(w: number, h: number, max: number): { tw: number; th: number };

export function shrinkToFit(file: File, max?: number, quality?: number | null): Promise<File>;

export function hasAlpha(file: File): Promise<boolean>;

export function shrinkImage(
  file: File,
  opts?: { maxPx?: number; mode?: "fit" | "square"; keepAlpha?: boolean },
): Promise<File>;

export const UPLOAD_MAX_BYTES: number;
export const QUALITY_STEPS: number[];
export function stepDownToBytes<B extends { size: number }>(
  encode: (quality: number, scale: number) => Promise<B> | B,
  opts?: { maxBytes?: number; qualities?: number[]; minScale?: number },
): Promise<{ blob: B; quality: number; scale: number; tried: { quality: number; scale: number; size: number }[] }>;
export function shrinkUnderBytes(file: File, opts?: { maxPx?: number; maxBytes?: number }): Promise<File>;
export type DecodedPicture = { source?: CanvasImageSource; width: number; height: number; close?: () => void };
export function decodePicture(
  file: File,
  opts?: { bitmap?: (f: File) => Promise<DecodedPicture>; image?: (f: File) => Promise<DecodedPicture> },
): Promise<DecodedPicture>;
