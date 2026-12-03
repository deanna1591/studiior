export type StoreRow = {
  android_package: string | null;
  android_sha256_fingerprints: string | null;
  ios_team_id: string | null;
  ios_bundle_id: string | null;
};
export function storeFileResponse(
  kind: "aasa" | "assetlinks",
  req: Request,
  lookup: (slug: string) => Promise<{ row: StoreRow | null; error?: { code?: string } | null }>,
  log: (line: string) => void,
): Promise<Response>;
