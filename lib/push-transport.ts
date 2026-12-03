import http2 from "node:http2";
import type { PushTransport } from "@/lib/push";

/**
 * Decision 128: the real provider calls behind lib/push.mjs. APNs is HTTP/2
 * only, so it uses one node:http2 session per request batch; FCM and Google
 * OAuth are plain HTTPS fetches. Server-only. Tests never load this file; they
 * pass their own transport to sendItems.
 */
export function liveTransport(): PushTransport & { close(): void } {
  let session: http2.ClientHttp2Session | null = null;
  const apnsSession = () => {
    if (!session || session.closed || session.destroyed) {
      session = http2.connect("https://api.push.apple.com");
      session.on("error", () => { session = null; });
    }
    return session;
  };

  return {
    apns(token, headers, body) {
      return new Promise((resolve) => {
        let req: http2.ClientHttp2Stream;
        try {
          req = apnsSession().request({
            ":method": "POST",
            ":path": `/3/device/${encodeURIComponent(token)}`,
            "content-type": "application/json",
            ...headers,
          });
        } catch {
          resolve({ status: 0, reason: "connect failed" });
          return;
        }
        let status = 0;
        let data = "";
        req.setTimeout(10000, () => { req.close(); resolve({ status: 0, reason: "timeout" }); });
        req.on("response", (h) => { status = Number(h[":status"]) || 0; });
        req.on("data", (c) => { data += c; });
        req.on("end", () => {
          let reason: string | undefined;
          try { reason = data ? JSON.parse(data).reason : undefined; } catch { reason = undefined; }
          resolve({ status, reason });
        });
        req.on("error", () => resolve({ status: 0, reason: "stream error" }));
        req.end(body);
      });
    },
    async oauth(assertion) {
      const r = await fetch("https://oauth2.googleapis.com/token", {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }),
        cache: "no-store",
      });
      if (!r.ok) throw new Error(`oauth ${r.status}`);
      const j = await r.json();
      return String(j.access_token);
    },
    async fcm(url, headers, body) {
      const r = await fetch(url, { method: "POST", headers, body, cache: "no-store" });
      let j: any = null;
      try { j = await r.json(); } catch { j = null; }
      return { status: r.status, body: j };
    },
    close() {
      try { session?.close(); } catch { /* already closed */ }
    },
  };
}
