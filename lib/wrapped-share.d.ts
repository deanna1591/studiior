import type { WrappedCopy } from "./wrapped-copy";
import type { WrappedSlide } from "./wrapped-slides";

export const SHARE_AS_SUMMARY: string[];
export function shareSlideFor(
  slide: WrappedSlide | null | undefined,
  summary: WrappedSlide | null | undefined,
  pick?: { goal?: number; target?: number },
): WrappedSlide | null;
export function coachShareFooter(input: { handle: string | null | undefined; copy: WrappedCopy; coach: string | null | undefined }):
  { handle: string | null; bookLine: string | null };
export function cleanHandle(raw: string | null | undefined): string | null;
export function linkWords(url: string | null | undefined): string;
export function shareFooter(input: { handle: string | null | undefined; copy: WrappedCopy }):
  { handle: string | null; bookLine: string | null };
export function shareFileName(brand: string, season: string, kind: string): string;
export function pickWrappedShareMode(input: {
  // Only what is asked of it: whether it can share, and whether it can share this file.
  nav: { canShare?: (data: { files?: File[] }) => boolean; share?: unknown } | null | undefined;
  file: File | null | undefined;
  native?: boolean;
}): "share" | "download" | "show";
export function shareTexts(slide: unknown): string[];
export function shadowAsFilter(boxShadow: string | null | undefined): string;
