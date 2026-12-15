// Types for lib/email-body.mjs (Decision 77 + 80a). See the .mjs for the grammar.
export interface RenderBodyOptions {
  /** Button/card-button background. A real "#rrggbb" is paired with a readable
   *  text colour; the literal token "{accent}" emits "{accent}"/"{accent_on}"
   *  for render_notification to fill per-studio. Default neutral grey. */
  accent?: string;
  /** Resolve the ::: plan / ::: class shorthands to card fields. */
  resolve?: (kind: string, id: string) => {
    name?: string; detail?: string; price?: string;
    button?: { label: string; url: string };
  } | null;
}
export function renderBody(input: string, opts?: RenderBodyOptions): { html: string; text: string };
/** Decision 112 (b): an image or link URL made email safe, or null when unusable. */
export function cleanEmailUrl(url: string): string | null;
/** Decision 112 (b): sentences for image lines that will not render as images. */
export function imageLineProblems(input: string): string[];
/** Decision 112 (b) note: fill {book_url}/{plans_url} with https member app links. */
export function fillLinkTokens(input: string, links: Record<string, string>): string;
export const IMAGE_LINK_TO: { none: null; book: string; plans: string };
export function imageLine(url: string, alt: string, linkTo?: "none" | "book" | "plans"): { line?: string; error?: string };
