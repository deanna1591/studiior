export declare const QR_OPTIONS: Record<string, unknown>;
export function qrSvg(text: string): Promise<string>;
export function storeQrs(stores: { store: "app_store" | "google_play"; url: string }[]): Promise<{ store: "app_store" | "google_play"; url: string; svg: string }[]>;
