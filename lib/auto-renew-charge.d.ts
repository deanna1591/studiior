// Types for lib/auto-renew-charge.mjs (Decision 131).
type ChargeOut =
  | { ok: true; data: { payment_request_id: string; status: string; payment_id?: string | null; latest_payment_id?: string | null; failure_code?: string | null } }
  | { ok: false; error: { status: number; code?: string; message: string } };

export function chargeResponse(
  req: Request,
  opts: {
    env: { INTEGRATIONS_ENCRYPTION_KEY?: string };
    now: number;
    decrypt: (ciphertext: string) => string;
    charge: (secret: string, input: {
      referenceId: string; tokenId: string; channel?: string | null;
      amountCents: number; currency: string; description?: string;
    }) => Promise<ChargeOut>;
    log: (line: string) => void;
  },
): Promise<Response>;
