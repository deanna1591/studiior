import type { PushTransport } from "@/lib/push";
export function dispatchResponse(
  req: Request,
  opts: {
    env: { INTEGRATIONS_ENCRYPTION_KEY?: string; APNS_KEY_P8?: string; APNS_KEY_ID?: string;
           APNS_TEAM_ID?: string; FCM_SERVICE_ACCOUNT_JSON?: string };
    transport: PushTransport;
    now: number;
    log: (line: string) => void;
  },
): Promise<Response>;
