export const MAX_SKEW_SECONDS: number;
export const PUSH_TEMPLATES: string[];

export type PushItem = {
  id: string;
  platform: "ios" | "android" | string;
  token: string;
  template: string;
  subject: string | null;
  links: Record<string, string | undefined>;
  collapse: string;
};
export type PushResult = { id: string; ok: boolean; reason?: string; dead?: boolean };
export type PushTransport = {
  apns(token: string, headers: Record<string, string>, body: string): Promise<{ status: number; reason?: string }>;
  oauth(assertion: string): Promise<string>;
  fcm(url: string, headers: Record<string, string>, body: string): Promise<{ status: number; body: any }>;
};
export type PushEnv = {
  APNS_KEY_P8?: string; APNS_KEY_ID?: string; APNS_TEAM_ID?: string; FCM_SERVICE_ACCOUNT_JSON?: string;
};

export function deriveDispatchKey(masterB64: string, studioId: string): string;
export function signDispatch(keyHex: string, ts: number | string, raw: string): string;
export function verifyDispatch(input: {
  headers: { get(name: string): string | null }; raw: string; now: number; masterB64: string;
}): { ok: true; studioId: string; body: { studio_id: string; origin: string; bundle_id: string | null; items: PushItem[] } }
 | { ok: false; reason: string };
export function pushBody(subject: string | null | undefined): string;
export function pushContent(item: Pick<PushItem, "template" | "subject" | "links">, origin: string):
  { title: string; body: string; url: string };
export function apnsJwt(input: { keyP8: string; keyId: string; teamId: string; now: number }): string;
export function apnsDead(status: number, reason?: string): boolean;
export function fcmAssertion(input: { sa: any; now: number }): string;
export function fcmDead(status: number, body: any): boolean;
export function sendItems(input: {
  items: PushItem[]; bundleId: string | null; origin: string; env: PushEnv; transport: PushTransport; now: number;
}): Promise<PushResult[]>;
