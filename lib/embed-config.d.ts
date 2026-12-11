export function hostedProjectUrl(ref: string): string;
export function embedUrlRefusal(url: string): string | null;
export function embedConfigRefusal(
  given: { url: string; key: string },
  hosted: { url: string; key: string } | null,
): string | null;
