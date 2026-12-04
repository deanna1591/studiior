/**
 * Xendit Payment Sessions client (Decision 40, Part A).
 *
 * Verified against docs.xendit.co and a live test-mode call:
 *  - POST /sessions        create a PAY session (mode PAYMENT_LINK)
 *  - GET  /sessions/{id}    read a session's status (reconciliation)
 *  - GET  /balance          harmless key check ("Test connection")
 * Auth is HTTP Basic with the tenant's secret key as the USERNAME (empty password).
 *
 * AMOUNT IS IN MAJOR UNITS (whole pesos), NOT centavos — proven live: amount 1500
 * renders as ₱1,500 on the hosted checkout. Our DB stores cents, so the single
 * unit assumption lives in the two helpers below and nowhere else.
 *
 * Server-only. The secret key is passed in decrypted by the caller; this module
 * never reads it from env and never logs it.
 */

const BASE = "https://api.xendit.co";

export function pesosFromCents(cents: number): number {
  return Math.round(cents) / 100;
}
export function centsFromXenditAmount(amount: number): number {
  return Math.round(amount * 100);
}

function authHeader(secretKey: string): string {
  return "Basic " + Buffer.from(`${secretKey}:`).toString("base64");
}

export type CreateSessionInput = {
  referenceId: string; // OUR purchase id
  amountCents: number;
  currency: string; // e.g. "PHP"
  country?: string; // e.g. "PH" — required by Xendit
  description?: string;
  // Either send an existing Xendit customer_id (returned by a prior session), OR
  // the customer object below. A reference_id can be used to CREATE a customer
  // only once, so a member's second checkout must send customer_id instead.
  customerId?: string; // Xendit "cust-…" — takes precedence over the object
  // Xendit requires the customer object to carry type + reference_id +
  // individual_detail (with given_names) when a customer is sent. reference_id
  // must be alphanumeric with NO special characters, so a member UUID has its
  // hyphens stripped in buildSessionBody.
  customerReferenceId?: string; // the member id (hyphens stripped)
  customerGivenNames?: string;
  customerSurname?: string;
  // Decision 103(e): ISO instant the session expires (reservation holds, 30 min).
  expiresAt?: string;
  customerEmail?: string;
  metadata?: Record<string, string>;
  // Decision 110(a): an explicit channel list. A gift session passes this when
  // the studio has not switched "Apple Pay verified" on, so Xendit never offers
  // an unverified Apple Pay (cards and e-wallets only).
  allowedChannels?: string[];
  // Decision 131: "Save this method and renew automatically" was ticked. The
  // session forces a save, so only methods that can be saved (cards, Maya) are
  // offered, and a card is saved for merchant-initiated recurring charges.
  saveMethod?: boolean;
  // Decision 131: a SAVE session charges nothing; it only saves a card or Maya.
  sessionType?: "PAY" | "SAVE";
  successUrl: string;
  cancelUrl: string;
};

/**
 * Build the POST /sessions request body. Pure (no network), so it is unit-
 * testable. A customer object is included only when we have both the
 * reference_id and given_names Xendit requires; reference_id is stripped to
 * alphanumeric (a member UUID's hyphens are "special characters" Xendit rejects).
 */
/** Decision 110(a): cards and e-wallets, never Apple Pay — used for a gift session
 *  until the studio has Apple Pay enabled and verified for its host. */
export const CHANNELS_WITHOUT_APPLE_PAY = ["CARDS", "GCASH", "PAYMAYA", "GRABPAY", "SHOPEEPAY"];

/** Decision 131: the methods that can be saved and charged later. */
export const SAVEABLE_CHANNELS = ["CARDS", "PAYMAYA"];

/** Decision 131: a card is saved for merchant-initiated recurring charges.
 *  Xendit requires recurring_configuration with RECURRING (proven in test mode,
 *  4 Dec 2026: without it the session is a 400). */
export const CARD_RECURRING = {
  cards: {
    card_on_file_type: "RECURRING",
    recurring_configuration: { recurring_expiry: "2036-12-31", recurring_frequency: 30 },
  },
};

export function buildSessionBody(input: CreateSessionInput): Record<string, unknown> {
  const save = input.sessionType === "SAVE";
  const body: Record<string, unknown> = {
    reference_id: input.referenceId,
    session_type: save ? "SAVE" : "PAY",
    mode: "PAYMENT_LINK",
    amount: save ? 0 : pesosFromCents(input.amountCents),
    currency: input.currency,
    country: input.country ?? "PH",
    success_return_url: input.successUrl,
    cancel_return_url: input.cancelUrl,
  };
  if (input.description) body.description = input.description;
  if (input.metadata) body.metadata = input.metadata;
  if (input.expiresAt) body.expires_at = input.expiresAt;
  if (input.allowedChannels && input.allowedChannels.length > 0) {
    body.allowed_payment_channels = input.allowedChannels;
  }
  if (save) {
    body.allowed_payment_channels = SAVEABLE_CHANNELS;
    body.channel_properties = CARD_RECURRING;
  } else if (input.saveMethod) {
    body.allow_save_payment_method = "FORCED";
    body.channel_properties = CARD_RECURRING;
  }

  // An existing customer_id wins — a reference_id may create a customer only
  // once, so a returning member sends customer_id, not the customer object.
  if (input.customerId) {
    body.customer_id = input.customerId;
    return body;
  }
  const ref = (input.customerReferenceId ?? "").replace(/[^a-zA-Z0-9]/g, "");
  if (ref && input.customerGivenNames) {
    body.customer = {
      reference_id: ref,
      type: "INDIVIDUAL",
      ...(input.customerEmail ? { email: input.customerEmail } : {}),
      individual_detail: {
        given_names: input.customerGivenNames,
        ...(input.customerSurname ? { surname: input.customerSurname } : {}),
      },
    };
  }
  return body;
}

export type CreateSessionResult = {
  payment_session_id: string;
  payment_link_url: string;
  status: string;
  customer_id?: string | null; // present when a customer object created one
};

export type XenditError = { status: number; code?: string; message: string };

async function call<T>(
  secretKey: string,
  path: string,
  init: RequestInit,
): Promise<{ ok: true; data: T } | { ok: false; error: XenditError }> {
  let res: Response;
  try {
    res = await fetch(`${BASE}${path}`, {
      ...init,
      headers: {
        Authorization: authHeader(secretKey),
        "Content-Type": "application/json",
        ...(init.headers ?? {}),
      },
      cache: "no-store",
    });
  } catch (e) {
    return { ok: false, error: { status: 0, message: e instanceof Error ? e.message : "network error" } };
  }
  const text = await res.text();
  let body: unknown = null;
  try { body = text ? JSON.parse(text) : null; } catch { /* non-JSON */ }
  if (!res.ok) {
    const b = body as { error_code?: string; message?: string } | null;
    return { ok: false, error: { status: res.status, code: b?.error_code, message: b?.message ?? text.slice(0, 300) } };
  }
  return { ok: true, data: body as T };
}

export function createSession(secretKey: string, input: CreateSessionInput) {
  return call<CreateSessionResult>(secretKey, "/sessions", {
    method: "POST",
    body: JSON.stringify(buildSessionBody(input)),
  });
}

export type SessionStatus = {
  payment_session_id: string;
  status: string; // ACTIVE | COMPLETED | EXPIRED | CANCELED
  payment_id?: string | null;
  reference_id?: string;
  amount?: number;
  currency?: string;
  // Decision 131: present when the session saved a method.
  payment_token_id?: string | null;
  latest_payment_token_id?: string | null;
};

export function getSession(secretKey: string, sessionId: string) {
  return call<SessionStatus>(secretKey, `/sessions/${encodeURIComponent(sessionId)}`, { method: "GET" });
}

export function getBalance(secretKey: string) {
  return call<{ balance: number }>(secretKey, "/balance", { method: "GET" });
}

/**
 * Find an existing Xendit customer id by our reference_id — used to recover when
 * a customer was created on a prior checkout but we did not store its id (so a
 * fresh customer-object send would 409 "reference_id used before"). Returns the
 * id or null.
 */
export async function getCustomerByReferenceId(secretKey: string, referenceId: string): Promise<string | null> {
  const res = await call<{ data?: { id?: string }[] }>(
    secretKey,
    `/customers?reference_id=${encodeURIComponent(referenceId)}`,
    { method: "GET" },
  );
  if (!res.ok) return null;
  return res.data?.data?.[0]?.id ?? null;
}

// Decision 111: create a refund. POST /v3/refunds with the api-version header.
// amountCents omitted = full refund (whole-peso amount sent, like the session).
export type CreateRefundInput = {
  referenceId: string; // OUR refund reference
  paymentId: string; // the Xendit py- id (payments.reference)
  amountCents?: number; // omit for a full refund
  reason?: string; // REQUESTED_BY_CUSTOMER by default
};
export type RefundResult = {
  refund_id: string;
  status: string; // PENDING | SUCCEEDED | FAILED
  failure_code?: string | null;
};
export function createRefund(secretKey: string, input: CreateRefundInput) {
  const body: Record<string, unknown> = {
    reference_id: input.referenceId,
    payment_id: input.paymentId,
    reason: input.reason ?? "REQUESTED_BY_CUSTOMER",
  };
  if (input.amountCents != null) body.amount = pesosFromCents(input.amountCents);
  return call<RefundResult>(secretKey, "/v3/refunds", {
    method: "POST",
    headers: { "api-version": "2024-11-11" },
    body: JSON.stringify(body),
  });
}

// ---------------------------------------------------------------------------
// Decision 131: saved methods and automatic renewal charges (api 2024-11-11).
// ---------------------------------------------------------------------------
const V3 = { "api-version": "2024-11-11" };

export type PaymentToken = {
  payment_token_id: string;
  channel_code?: string;
  status?: string;
  channel_properties?: { card_details?: { network?: string; masked_card_number?: string } };
  [k: string]: unknown;
};

export function getPaymentToken(secretKey: string, tokenId: string) {
  return call<PaymentToken>(secretKey, `/v3/payment_tokens/${encodeURIComponent(tokenId)}`, {
    method: "GET", headers: V3,
  });
}

export function cancelPaymentToken(secretKey: string, tokenId: string) {
  return call<PaymentToken>(secretKey, `/v3/payment_tokens/${encodeURIComponent(tokenId)}/cancel`, {
    method: "POST", headers: V3,
  });
}

/** Brand and last four from a token, never more ("Visa", "4242"; "Maya"). */
export function tokenDisplay(tok: PaymentToken | null | undefined): { channel: string; brand: string; last4: string } {
  const channel = String(tok?.channel_code ?? "");
  const card = tok?.channel_properties?.card_details;
  const digits = String(card?.masked_card_number ?? "").replace(/\D/g, "");
  const net = String(card?.network ?? "");
  const brand = channel === "PAYMAYA" ? "Maya"
    : net ? net.charAt(0).toUpperCase() + net.slice(1).toLowerCase() : channel === "CARDS" ? "Card" : channel;
  return { channel, brand, last4: digits.slice(-4) };
}

export type ChargeInput = {
  referenceId: string; // OUR purchase id (also the idempotency key)
  tokenId: string;
  channel?: string | null;
  amountCents: number;
  currency: string;
  description?: string;
};

export function buildChargeBody(input: ChargeInput): Record<string, unknown> {
  const body: Record<string, unknown> = {
    reference_id: input.referenceId,
    type: "PAY",
    payment_token_id: input.tokenId,
    country: "PH",
    currency: input.currency,
    request_amount: pesosFromCents(input.amountCents),
    capture_method: "AUTOMATIC",
    metadata: { purchase_id: input.referenceId, kind: "renewal" },
  };
  if (input.description) body.description = input.description;
  if (input.channel !== "PAYMAYA") body.channel_properties = { card_on_file_type: "RECURRING" };
  return body;
}

export type ChargeResult = {
  payment_request_id: string;
  status: string; // SUCCEEDED | FAILED | REQUIRES_ACTION | ACCEPTING_PAYMENTS | AUTHORIZED | CANCELED
  payment_id?: string | null;
  failure_code?: string | null;
  latest_payment_id?: string | null;
};

export function createPaymentRequest(secretKey: string, input: ChargeInput) {
  return call<ChargeResult>(secretKey, "/v3/payment_requests", {
    method: "POST",
    headers: { ...V3, "idempotency-key": input.referenceId },
    body: JSON.stringify(buildChargeBody(input)),
  });
}
