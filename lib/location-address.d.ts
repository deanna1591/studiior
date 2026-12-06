// Types for lib/location-address.mjs (Decision 136).
export declare const ADDRESS_KEYS: readonly string[];
export declare function addressLine(addr: Record<string, unknown> | null | undefined): string;
export declare function mergeAddress(
  old: Record<string, unknown> | null | undefined,
  fields: { line1?: string; landmark?: string; city?: string },
): Record<string, unknown> | null;
export declare function encodeComponent(s: string): string;
export declare function directionsUrl(loc: {
  latitude?: number | null; longitude?: number | null; address?: unknown;
} | null | undefined): string | null;
