// Decision 134 (p): the route that reads public numbers through Apify (mocked:
// no test ever calls Apify), and the words and the sum behind the ranking.
// Run: node --test test/creator-reader.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { READERS, count, creatorReadResponse, matchRows, readableUrl } from "../lib/creator-reader.mjs";
import { deriveDispatchKey, signDispatch } from "../lib/push.mjs";
import { FORMULA_LINE, NUMBERS_LINE, RULE_LINES, basisLine, creatorPoints, gapLine, numberText, pointsText, readsLine, reasonNeeded, typedNumbers } from "../lib/creator-points.mjs";
import { creatorSteps } from "../lib/creator.mjs";
import { creatorProgress, statusLine } from "../lib/creator-status.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const MIG = src("supabase/migrations/20260834430000_decision134p_numbers_ranking.sql");
const MASTER = Buffer.alloc(32, 7).toString("base64");
const TOKEN = "test-token-not-real";
const STUDIO = "c134a000-0000-0000-0000-000000000001";
const NOW = Date.parse("2026-12-16T21:01:00Z");
const TZ = "Asia/Manila";
const IG = [{ id: "ig:AAA111", url: "https://www.instagram.com/jus/reel/AAA111/?igsh=x" }, { id: "ig:BBB222", url: "instagram.com/p/BBB222" }];

function signed(body, { ts = Math.floor(NOW / 1000), key } = {}) {
  const raw = JSON.stringify({ studio_id: STUDIO, purpose: "creator_read", ...body });
  return new Request("https://app.studiior.com/api/creators/read", {
    method: "POST", body: raw,
    headers: { "x-studiior-studio": STUDIO, "x-studiior-timestamp": String(ts),
      "x-studiior-signature": signDispatch(key ?? deriveDispatchKey(MASTER, STUDIO), String(ts), raw) },
  });
}
/** A mocked Apify: answers by the first part of the address it knows. */
function apify(routes) {
  const calls = [], logs = [];
  const fetch = async (url, init) => {
    calls.push({ url: String(url), init });
    for (const [part, answer] of routes) if (String(url).includes(part)) {
      if (answer instanceof Error) throw answer;
      return new Response(JSON.stringify(answer.body ?? answer), { status: answer.status ?? 200 });
    }
    throw new Error(`no mock for ${url}`);
  };
  return { calls, logs, opts: { env: { INTEGRATIONS_ENCRYPTION_KEY: MASTER, APIFY_TOKEN: TOKEN }, now: NOW, fetch, log: (l) => logs.push(l) } };
}

test("an unsigned, stale, wrongly signed or other call is refused and Apify is never asked", async () => {
  const a = apify([]);
  const reqs = [
    new Request("https://x/api", { method: "POST", body: JSON.stringify({ studio_id: STUDIO, purpose: "creator_read", items: IG }) }),
    signed({ step: "start", reader: "instagram", items: IG }, { ts: Math.floor(NOW / 1000) - 600 }),
    signed({ step: "start", reader: "instagram", items: IG }, { key: "ab".repeat(32) }),
    signed({ step: "start", reader: "instagram", items: IG, purpose: "charge" }),
  ];
  for (const r of reqs) assert.equal((await creatorReadResponse(r, a.opts)).status, 401);
  assert.equal(a.calls.length, 0);
});

test("start: one run, with the spending cap, the rebuilt links, and the token only in the header", async () => {
  const a = apify([["/acts/", { status: 201, body: { data: { id: "RUN1abcd" } } }]]);
  const res = await creatorReadResponse(signed({ step: "start", reader: "instagram", items: IG }), a.opts);
  const text = await res.text();
  assert.deepEqual(JSON.parse(text), { state: "running", outside_run_id: "RUN1abcd" });
  assert.equal(a.calls.length, 1);
  const { url, init } = a.calls[0];
  assert.ok(url.startsWith("https://api.apify.com/v2/acts/data-slayer~instagram-post-details/runs?"));
  assert.match(url, /maxTotalChargeUsd=0\.25/);
  assert.deepEqual(JSON.parse(init.body), { postUrls: ["https://www.instagram.com/p/AAA111/", "https://www.instagram.com/p/BBB222/"] });
  assert.equal(init.headers.authorization, `Bearer ${TOKEN}`);
  assert.ok(!url.includes(TOKEN) && !text.includes(TOKEN) && !a.logs.join().includes(TOKEN));
});

test("one read spends at most 0.50 USD, whatever goes to the backup", () => {
  assert.ok(Object.values(READERS).reduce((s, r) => s + r.capUsd, 0) <= 0.5 + 1e-9);
  assert.equal(READERS.instagram_backup.actor, "apify~instagram-scraper");
  assert.equal(READERS.tiktok.actor, "clockworks~tiktok-video-scraper");
});

test("no token, a refusal or the credit used up: said in words, always without the token", async () => {
  const none = apify([]);
  none.opts.env = { INTEGRATIONS_ENCRYPTION_KEY: MASTER };
  assert.deepEqual(await (await creatorReadResponse(signed({ step: "start", reader: "instagram", items: IG }), none.opts)).json(), { state: "failed", error: "Apify is not connected" });
  for (const [answer, error] of [
    [{ status: 401, body: { error: { type: "user-or-token-not-found" } } }, "Apify refused the token"],
    [{ status: 402, body: {} }, "the Apify credit is used up"], [{ status: 429, body: {} }, "Apify is busy"],
    [new Error("network"), "Apify did not answer"],
  ]) {
    const a = apify([["/acts/", answer]]);
    assert.deepEqual(await (await creatorReadResponse(signed({ step: "start", reader: "instagram", items: IG }), a.opts)).json(), { state: "failed", error });
    assert.ok(!a.logs.join().includes(TOKEN));
  }
});

const collect = (reader, items, rows, status = "SUCCEEDED") => {
  const a = apify([["/actor-runs/", { data: { status, defaultDatasetId: "DATA1abc" } }], ["/datasets/", { body: rows }]]);
  return creatorReadResponse(signed({ step: "collect", reader, outside_run_id: "RUN1abcd", items }), a.opts).then((r) => r.json());
};
const JUS = {
  code: "AAA111", taken_at_date: "2026-12-15T08:20:05.000Z", like_count: 51, comment_count: 5, play_count: 3169, share_count: 4, repost_count: 3,
  metrics: { like_count: 51, ig_like_count: 42, fb_like_count: 9, comment_count: 5, ig_comment_count: 4, fb_comment_count: 1,
    play_count: 3169, ig_play_count: 2794, fb_play_count: 375, share_count: 4, repost_count: 3 },
  metrics_availability: { share_count: "available" },
};

test("collect: still running is asked again; finished gives the numbers matched to each post, in any order", async () => {
  assert.deepEqual(await collect("instagram", IG, [], "RUNNING"), { state: "running", outside_run_id: "RUN1abcd" });
  assert.deepEqual(await collect("instagram", IG, [], "FAILED"), { state: "failed", error: "the Apify read stopped before it finished" });
  const out = await collect("instagram", IG, [
    { postCode: "https://www.instagram.com/p/BBB222/", error: "failed_to_fetch_post_details", success: false }, JUS]);
  assert.equal(out.state, "done");
  assert.deepEqual(out.results[0], { id: "ig:AAA111", ok: true, posted_at: "2026-12-15T08:20:05.000Z",
    numbers: { views: 3169, likes: 51, comments: 5, shares: 4, reposts: 3 },
    parts: { instagram: { views: 2794, likes: 42, comments: 4 }, facebook: { views: 375, likes: 9, comments: 1 } } });
  assert.deepEqual(out.results[1], { id: "ig:BBB222", ok: false, reason: "could not be read" });
});

test("a number that is not given is null, never 0; a real 0 stays 0", async () => {
  assert.deepEqual([count(0), count("12"), count(-1), count(null), count(""), count(undefined), count("x"), count(1.5)], [0, 12, null, null, null, null, null, null]);
  const [r] = (await collect("instagram", [IG[0]], [{ ...JUS, share_count: 0, repost_count: 0, metrics_availability: { share_count: "currently_unavailable" } }])).results;
  assert.equal(r.numbers.shares, null);
  assert.equal(r.numbers.reposts, 0);
  const [h] = (await collect("instagram", [IG[0]], [{ ...JUS, like_and_view_counts_disabled: true }])).results;
  assert.equal(h.numbers.likes, null);
  // The official reader: likes, comments and plays only; -1 likes is "hidden".
  const [b] = (await collect("instagram_backup", [IG[1]], [{ inputUrl: "https://www.instagram.com/p/BBB222/", shortCode: "BBB222", likesCount: -1, commentsCount: 2, videoPlayCount: 90, timestamp: "2026-12-15T09:00:00.000Z" }])).results;
  assert.deepEqual(b.numbers, { views: 90, likes: null, comments: 2, shares: null, reposts: null });
});

test("TikTok: plays, likes, comments and shares; reposts are not available", async () => {
  const items = [{ id: "tt:7412345678901234567", url: "https://www.tiktok.com/@tik/video/7412345678901234567?x=1" }, { id: "ttshort:ZSabc12", url: "https://vt.tiktok.com/ZSabc12/" }];
  const out = await collect("tiktok", items, [
    { id: "7499999999999999999", webVideoUrl: "https://www.tiktok.com/@x/video/7499999999999999999", playCount: 5, diggCount: 1, commentCount: 0, shareCount: 0, createTimeISO: "2026-12-15T10:00:00.000Z" },
    { id: "7412345678901234567", webVideoUrl: "https://www.tiktok.com/@tik/video/7412345678901234567", playCount: 500, diggCount: 10, commentCount: 2, shareCount: 1, repostCount: 0, createTimeISO: "2026-12-15T10:00:00.000Z" }]);
  assert.deepEqual(out.results[0].numbers, { views: 500, likes: 10, comments: 2, shares: 1, reposts: null });
  assert.equal(out.results[1].numbers.views, 5, "a short link belongs to the one row left over");
  const gone = await collect("tiktok", [items[0]], [{ url: items[0].url, error: "Post not found or private", errorCode: "POST_NOT_FOUND_OR_PRIVATE" }]);
  assert.deepEqual(gone.results, [{ id: "tt:7412345678901234567", ok: false, reason: "deleted, private or not found" }]);
});

test("only a post's own address is ever sent, never what was pasted around it", () => {
  assert.equal(readableUrl("ig:AAA111", "anything"), "https://www.instagram.com/p/AAA111/");
  assert.equal(readableUrl("other:example.com", "https://example.com"), null);
  assert.equal(readableUrl("ig:../../x", ""), null);
  assert.deepEqual(matchRows("instagram", IG, null).map((r) => r.ok), [false, false]);
});

test("the points: the same sum, sentence and rounding as the database", () => {
  assert.equal(creatorPoints({ views: 3169, likes: 51, comments: 5, shares: 4, reposts: 3 }), 120.7);
  assert.equal(creatorPoints({ views: 5, likes: 0, comments: 0, shares: 0, reposts: 0 }), 0.1);
  assert.equal(creatorPoints({ views: null, likes: 10, comments: 1, shares: null, reposts: null }), 12);
  assert.equal(creatorPoints({ views: null, likes: null, comments: null, shares: null, reposts: null }), null);
  assert.ok(MIG.includes("coalesce(p_likes, 0) + 2 * coalesce(p_comments, 0) + 4 * coalesce(p_shares, 0)"));
  assert.ok(MIG.includes(NUMBERS_LINE.replace("'", "''")), "the terms carry the same sentence");
  assert.equal(FORMULA_LINE, "Points = likes + 2 x comments + 4 x shares + 4 x reposts + views / 100.");
  for (const p of ["app/member/creator/creator-view.tsx", "app/staff/creators/[id]/round/[month]/round-board.tsx"]) {
    assert.ok(/FORMULA_LINE|RULE_LINES/.test(src(p)) && src(p).includes("NUMBERS_LINE"), p);
  }
  assert.ok(![...RULE_LINES, NUMBERS_LINE].join().includes("—"));
});

test("the round page's words", () => {
  const used = { views: 3169, likes: 51, comments: 5, shares: null, reposts: 3, read_at: "2026-12-23T21:05:00Z", source: "reader", parts: {} };
  assert.equal(numberText(null), "Not available");
  assert.equal(numberText(0), "0");
  assert.equal(pointsText(null), "Not read yet");
  assert.equal(pointsText(1120.7), "1,120.7");
  assert.equal(basisLine({ basis: "day7", used }, TZ), "Day 7 reading, 24 Dec, 5:05 AM");
  assert.equal(basisLine({ basis: "final", used: { ...used, source: "studio" } }, TZ), "Final read, 24 Dec, 5:05 AM, entered by the studio");
  assert.equal(gapLine({ missing: ["shares"], filled: [] }), "Not available: shares. The points leave it out.");
  assert.equal(gapLine({ missing: [], filled: [] }), null);
  const day = (d) => d;
  assert.equal(readsLine({ reading_now: false, last_read: null, next_read_on: "2026-12-16", final_read_on: "2027-01-04" }, TZ, day),
    "Not read yet. Next read 2026-12-16, early morning. Final read 2027-01-04.");
  const rows = [{ id: "a", list: "eligible", place: 1 }, { id: "b", list: "eligible", place: 2 }];
  assert.equal(reasonNeeded(rows, new Set(["a"]), 1), false);
  assert.equal(reasonNeeded(rows, new Set(["b"]), 1), true);
  assert.equal(reasonNeeded(rows, new Set(), 1), true);
  assert.deepEqual(typedNumbers({ likes: "1,200", views: "" }), { ok: true, numbers: { views: null, likes: 1200, comments: null, shares: null, reposts: null } });
  assert.equal(typedNumbers({}).ok, false);
  assert.equal(typedNumbers({ likes: "-1" }).ok, false);
});

test("no round has an insights step, December included", () => {
  const base = { attended_at: "2026-12-12T02:00:00Z", post_submitted_at: "2026-12-15T09:00:00Z" };
  const dec = creatorProgress(base, "2026-12-16T01:00:00Z", TZ);
  assert.equal(dec.insights_step, false);
  assert.equal(dec.status, "posted");
  assert.equal(dec.insights_due, null);
  assert.equal(statusLine(dec), "Post in. Winners are chosen on 5 Jan.");
  const jan = creatorProgress({ attended_at: "2027-01-09T02:00:00Z", post_submitted_at: "2027-01-12T09:00:00Z" }, "2027-01-13T01:00:00Z", TZ);
  assert.equal(jan.insights_step, false);
  assert.equal(jan.status, "posted");
  assert.equal(jan.insights_due, null);
  assert.equal(statusLine(jan), "Post in. Winners are chosen on 5 Feb.");
  const c = { deliverables: ["reel", "feed_post", "story"], posting_days: 7, insights_days: 7, selection_day: 5, links_only_from: "2020-01-01" };
  const labels = (starts_at, progress) => creatorSteps({ ...c, booking: { status: "booked", starts_at }, progress }, TZ).map((s) => s.label);
  assert.deepEqual(labels("2026-12-19T02:00:00Z").slice(2, 4), ["Post your Reel and feed post", "Winners are picked"]);
  const links = labels("2027-01-09T02:00:00Z", { insights_step: false });
  assert.equal(links[2], "Post your Reel and feed post", "and in January");
  assert.ok(!links.includes("Send your insights"));
});

test("the route reads its secrets from the environment only", () => {
  const route = src("app/api/creators/read/route.ts");
  assert.match(route, /process\.env\.APIFY_TOKEN/);
  assert.ok(!/apify_api_/.test(route + MIG + src("lib/creator-reader.mjs")));
  assert.ok(!MIG.includes("APIFY_TOKEN"), "the database never holds it");
});
