// Decision 128: push notifications. Pure ESM (node:crypto only) so the route,
// the server action and node tests share one implementation. Server-only.
//
//   deriveDispatchKey(masterB64, studioId)   the per-studio key (hex)
//   verifyDispatch({headers, raw, now, masterB64})
//   pushContent(item, origin)                 { title, body, url } per template
//   sendItems({items, bundleId, env, transport, now})  one result per device
//
// Providers are reached only through `transport` (apns(token, headers, body)
// and fcm(url, headers, body), plus an oauth(fetch) for the FCM access token),
// so tests mock them completely.

import crypto from "node:crypto";
import { withTap } from "./push-broadcast.mjs";

export const MAX_SKEW_SECONDS = 120;

// ---------------------------------------------------------------- the key

export function deriveDispatchKey(masterB64, studioId) {
  const master = Buffer.from(String(masterB64 ?? "").trim(), "base64");
  if (master.length !== 32) throw new Error("INTEGRATIONS_ENCRYPTION_KEY must be 32 bytes, base64-encoded.");
  if (!/^[0-9a-f-]{36}$/i.test(String(studioId))) throw new Error("not a studio id");
  const out = crypto.hkdfSync("sha256", master, Buffer.from("studiior-push-dispatch"),
                              Buffer.from(String(studioId).toLowerCase()), 32);
  return Buffer.from(out).toString("hex");
}

export function signDispatch(keyHex, ts, raw) {
  return crypto.createHmac("sha256", Buffer.from(keyHex, "hex"))
    .update(Buffer.concat([Buffer.from(String(ts) + "."), Buffer.from(raw, "utf8")]))
    .digest("hex");
}

// The route's gate. `raw` is the request body exactly as received.
export function verifyDispatch({ headers, raw, now, masterB64 }) {
  const studioId = headers.get("x-studiior-studio") || "";
  const ts = headers.get("x-studiior-timestamp") || "";
  const sig = headers.get("x-studiior-signature") || "";
  if (!studioId || !/^\d{9,12}$/.test(ts) || !/^[0-9a-f]{64}$/.test(sig)) {
    return { ok: false, reason: "missing or malformed signature" };
  }
  if (Math.abs(Math.floor(now / 1000) - Number(ts)) > MAX_SKEW_SECONDS) {
    return { ok: false, reason: "stale timestamp" };
  }
  let keyHex;
  try {
    keyHex = deriveDispatchKey(masterB64, studioId);
  } catch {
    return { ok: false, reason: "no key" };
  }
  const want = Buffer.from(signDispatch(keyHex, ts, raw), "hex");
  const got = Buffer.from(sig, "hex");
  if (want.length !== got.length || !crypto.timingSafeEqual(want, got)) {
    return { ok: false, reason: "bad signature" };
  }
  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    return { ok: false, reason: "bad body" };
  }
  if (!body || body.studio_id !== studioId || !Array.isArray(body.items)) {
    return { ok: false, reason: "body does not match the signed studio" };
  }
  return { ok: true, studioId, body };
}

// ------------------------------------------------------ title, body, link

const TITLES = {
  booking_confirmed: "You're booked",
  flex_booking_pending: "You're booked",
  flex_booking_confirmed: "Class confirmed",
  free_booking_confirmed: "Class confirmed",
  class_cancelled: "Class cancelled",
  flex_booking_not_confirmed: "Class cancelled",
  waitlist_offer: "A place has opened",
  class_reminder: "Class reminder",
  credit_expiry: "Your plan ends soon",
  membership_expiring: "Your plan ends soon",
  plan_purchased: "Payment received",
  product_order_paid: "Payment received",
  message_to_studio: "New message",
  website_message_to_studio: "New website message",
  // Decision 129: the coach's notices at a held-open class's final cut-off.
  instructor_late_flex_on: "Your class is on",
  instructor_late_flex_off: "Your class did not fill",
  instructor_late_flex_back_on: "Your class is back on",
  // Decision 133: a coach's join seat released when the last paying member left.
  join_released: "Your spot was released",
  // Decision 131: automatic renewal.
  auto_renew_reminder: "Your plan renews soon",
  auto_renew_failed: "We couldn't renew your plan",
  auto_renew_ended: "Your plan has ended",
  auto_renew_invite: "Switch on auto-renew",
  // Decision 134 (a): a creator session under its minimum, and one that did not run.
  creator_session_pending: "You're booked",
  creator_session_not_running: "Session not running",
  // Decision 134 (b): deliverables, reminders and receipts.
  creator_post_reminder: "Your post is due",
  creator_insights_reminder: "Your insights are due",
  creator_post_received: "Post received",
  creator_insights_received: "Insights received",
  // Decision 134 (p): a post in a links-only round.
  creator_post_in: "Post received",
  // Decision 134 (o): staff added the post for them.
  creator_deliverable_added: "We added your post",
  creator_fix_requested: "A small fix",
  creator_message: "Creator Collab",
  // Decision 134 (c): winners, staying in the running, a withdrawn prize.
  creator_winner: "You're a winner!",
  creator_not_selected: "Still in the running",
  creator_prize_withdrawn: "About your prize",
  // Decision 134 (j): the creator reminder and the creator confirmation.
  creator_session_reminder: "Session reminder",
  creator_session_confirmed: "Session confirmed",
  // Decision 42 (c): the class type of one booked class changed.
  class_type_changed: "Class updated",
  // Decision 140: the reminder to send next month's availability.
  availability_due: "Your availability",
  // Decision 142: the come back offer after a first class, and its one reminder.
  first_class_offer: "A thank you from us",
  first_class_offer_reminder: "Your offer ends soon",
  push_test: "Test push",
};
export const PUSH_TEMPLATES = Object.keys(TITLES).filter((k) => k !== "push_test");

const CLASS_KINDS = new Set(["booking_confirmed", "flex_booking_pending", "flex_booking_confirmed",
  "free_booking_confirmed", "waitlist_offer", "class_reminder", "class_type_changed"]);
const CANCEL_KINDS = new Set(["class_cancelled", "flex_booking_not_confirmed", "join_released"]);
const ACCOUNT_KINDS = new Set(["credit_expiry", "membership_expiring", "plan_purchased", "product_order_paid"]);
// Decision 131: the renewal notices open My plan; a failed charge and the invite
// open the Payment method section of Profile.
const PLAN_KINDS = new Set(["auto_renew_reminder", "auto_renew_ended", "first_class_offer", "first_class_offer_reminder"]);
const METHOD_KINDS = new Set(["auto_renew_failed", "auto_renew_invite"]);
const STAFF_KINDS = new Set(["message_to_studio", "website_message_to_studio"]);
const COACH_KINDS = new Set(["instructor_late_flex_on", "instructor_late_flex_off", "instructor_late_flex_back_on"]);
// Decision 134 (a) and (b): every creator notice opens the creator page.
const CREATOR_KINDS = new Set(["creator_session_pending", "creator_session_not_running",
  "creator_post_reminder", "creator_insights_reminder", "creator_post_received",
  "creator_insights_received", "creator_fix_requested", "creator_deliverable_added", "creator_post_in",
  "creator_winner", "creator_not_selected", "creator_prize_withdrawn",
  "creator_session_reminder", "creator_session_confirmed",
  // Decision 134 (m) part 17: the optional push of a staff-written creator email.
  "creator_message"]);

function onOrigin(url, origin) {
  try {
    const u = new URL(url);
    const o = new URL(origin);
    return u.protocol === "https:" && u.host === o.host ? u.toString() : null;
  } catch {
    return null;
  }
}

// A spaced em dash in an email subject becomes a colon on the phone.
export function pushBody(subject) {
  return String(subject ?? "").replace(/\s+—\s+/g, ": ").replace(/—/g, ", ").trim();
}

export function pushContent(item, origin) {
  const t = item.template;
  const links = item.links || {};
  const base = String(origin || "").replace(/\/+$/, "");
  let url = base + "/";
  if (CLASS_KINDS.has(t)) {
    url = onOrigin(links.manage_link, base)
      || (/^[0-9a-f-]{36}$/i.test(links.occurrence_id || "") ? `${base}/class/${links.occurrence_id}` : null)
      || `${base}/book`;
  } else if (CANCEL_KINDS.has(t)) {
    url = `${base}/book`;
  } else if (ACCOUNT_KINDS.has(t)) {
    url = `${base}/account`;
  } else if (PLAN_KINDS.has(t)) {
    url = `${base}/account/plan`;
  } else if (METHOD_KINDS.has(t)) {
    url = `${base}/account/pay#payment-method`;
  } else if (CREATOR_KINDS.has(t)) {
    // Decision 134 (l) part 6: a reminder opens the creator page at its form.
    url = onOrigin(links.url, base) || `${base}/creator`;
  } else if (COACH_KINDS.has(t)) {
    // The coach's own schedule, on the member host (the instructor portal).
    url = `${base}/instructor/schedule`;
  } else if (t === "availability_due") {
    // Decision 140 part 10: the coach's availability form, on the linked month.
    url = onOrigin(links.url, base) || `${base}/instructor/availability`;
  } else if (STAFF_KINDS.has(t)) {
    // The staff app, which opens in the browser (the native app is the member app).
    try {
      const u = new URL(links.reply_url);
      url = u.protocol === "https:" ? u.toString() : `${base}/`;
    } catch {
      url = `${base}/`;
    }
  }
  // Decision 135: a broadcast carries its own title, message and link; the
  // link must be on the member host, and carries the broadcast id for the tap.
  if (t === "broadcast") {
    const bt = typeof links.title === "string" ? links.title.trim() : "";
    const bb = typeof links.body === "string" ? links.body.trim() : "";
    const target = onOrigin(links.url, base) || `${base}/`;
    return { title: bt || "News", body: bb || bt || "News", url: withTap(target, links.broadcast_id) };
  }
  const title = TITLES[t] || "Update";
  // Decision 134 (a): a template may carry its own push sentence (push_body).
  const own = typeof links.push_body === "string" ? links.push_body.trim() : "";
  const body = own || pushBody(item.subject) || title;
  return { title, body, url };
}

// ------------------------------------------------------------------ APNs

function b64url(buf) {
  return Buffer.from(buf).toString("base64").replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
}

export function apnsJwt({ keyP8, keyId, teamId, now }) {
  const header = b64url(JSON.stringify({ alg: "ES256", kid: keyId }));
  const claims = b64url(JSON.stringify({ iss: teamId, iat: Math.floor(now / 1000) }));
  const input = `${header}.${claims}`;
  const pem = String(keyP8).includes("BEGIN PRIVATE KEY")
    ? String(keyP8).replace(/\\n/g, "\n")
    : `-----BEGIN PRIVATE KEY-----\n${String(keyP8).trim()}\n-----END PRIVATE KEY-----\n`;
  const sig = crypto.sign("sha256", Buffer.from(input), { key: pem, dsaEncoding: "ieee-p1363" });
  return `${input}.${b64url(sig)}`;
}

const APNS_DEAD = new Set(["BadDeviceToken", "DeviceTokenNotForTopic", "Unregistered"]);
export function apnsDead(status, reason) {
  return status === 410 || (status === 400 && APNS_DEAD.has(reason));
}

// --------------------------------------------------------------- FCM v1

export function fcmAssertion({ sa, now }) {
  const iat = Math.floor(now / 1000);
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = b64url(JSON.stringify({
    iss: sa.client_email, scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token", iat, exp: iat + 3600,
  }));
  const input = `${header}.${claims}`;
  const sig = crypto.sign("sha256", Buffer.from(input), sa.private_key);
  return `${input}.${b64url(sig)}`;
}

export function fcmDead(status, body) {
  const code = body?.error?.details?.find?.((d) => d?.errorCode)?.errorCode || body?.error?.status || "";
  return status === 404 || code === "UNREGISTERED" || code === "NOT_FOUND";
}

// ------------------------------------------------------------- sending

async function pool(list, n, fn) {
  const out = new Array(list.length);
  let i = 0;
  await Promise.all(Array.from({ length: Math.min(n, list.length) }, async () => {
    while (i < list.length) {
      const k = i++;
      out[k] = await fn(list[k]);
    }
  }));
  return out;
}

// env: { APNS_KEY_P8, APNS_KEY_ID, APNS_TEAM_ID, FCM_SERVICE_ACCOUNT_JSON }
// transport: { apns(token, headers, body) -> {status, reason},
//              oauth(assertion) -> access_token,
//              fcm(url, headers, body) -> {status, body} }
export async function sendItems({ items, bundleId, origin, env, transport, now }) {
  const apnsReady = !!(env.APNS_KEY_P8 && env.APNS_KEY_ID && env.APNS_TEAM_ID && bundleId);
  let sa = null;
  try { sa = env.FCM_SERVICE_ACCOUNT_JSON ? JSON.parse(env.FCM_SERVICE_ACCOUNT_JSON) : null; } catch { sa = null; }
  const fcmReady = !!(sa && sa.client_email && sa.private_key && sa.project_id);

  let apnsToken = null;
  let fcmAccess = null;
  let fcmAuthError = null;

  return pool(items, 10, async (item) => {
    const { title, body, url } = pushContent(item, origin);
    try {
      if (item.platform === "ios") {
        if (!apnsReady) return { id: item.id, ok: false, reason: "not configured" };
        apnsToken ??= apnsJwt({ keyP8: env.APNS_KEY_P8, keyId: env.APNS_KEY_ID, teamId: env.APNS_TEAM_ID, now });
        const r = await transport.apns(item.token, {
          authorization: `bearer ${apnsToken}`,
          "apns-topic": bundleId,
          "apns-push-type": "alert",
          "apns-priority": "10",
          "apns-collapse-id": String(item.collapse || "").slice(0, 64),
        }, JSON.stringify({ aps: { alert: { title, body }, sound: "default" }, url }));
        if (r.status === 200) return { id: item.id, ok: true };
        return { id: item.id, ok: false, reason: `APNs ${r.status} ${r.reason || ""}`.trim(), dead: apnsDead(r.status, r.reason) };
      }
      if (item.platform === "android") {
        if (!fcmReady) return { id: item.id, ok: false, reason: "not configured" };
        if (fcmAuthError) return { id: item.id, ok: false, reason: fcmAuthError };
        if (!fcmAccess) {
          try {
            fcmAccess = await transport.oauth(fcmAssertion({ sa, now }));
          } catch (e) {
            fcmAuthError = "FCM auth failed";
            return { id: item.id, ok: false, reason: fcmAuthError };
          }
        }
        const r = await transport.fcm(
          `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
          { authorization: `Bearer ${fcmAccess}`, "content-type": "application/json" },
          JSON.stringify({ message: {
            token: item.token,
            notification: { title, body },
            data: { url },
            android: { collapse_key: String(item.collapse || ""), priority: "HIGH",
                       notification: { sound: "default" } },
          } }));
        if (r.status === 200) return { id: item.id, ok: true };
        const code = r.body?.error?.details?.find?.((d) => d?.errorCode)?.errorCode || r.body?.error?.status || "";
        return { id: item.id, ok: false, reason: `FCM ${r.status} ${code}`.trim(), dead: fcmDead(r.status, r.body) };
      }
      return { id: item.id, ok: false, reason: "unknown platform" };
    } catch (e) {
      return { id: item.id, ok: false, reason: `send error ${e?.code || e?.name || "unknown"}` };
    }
  });
}
