// Decision 134 (p): reading a post's public numbers through Apify, as one pure
// handler so a node test can drive it with a real Request and a mocked Apify.
// No Next imports.
//
// The database (sweep_creator_reads) posts a request signed with the studio's
// Decision 128 dispatch key and marked purpose "creator_read". Two steps, so no
// request waits for Apify: "start" begins one outside run and answers its id;
// "collect" answers "running", or the numbers once it has finished. It writes
// nothing to the database and sends nothing to anybody. The Apify token comes
// from the server's environment, goes in a header (never an address), and is
// never logged or answered.

import { verifyDispatch } from "./push.mjs";

/** The readers, and the most one outside run may spend. Together, one read stays at or under 0.50 USD. */
export const READERS = {
  instagram: { actor: "data-slayer~instagram-post-details", capUsd: 0.25 },
  instagram_backup: { actor: "apify~instagram-scraper", capUsd: 0.15 },
  tiktok: { actor: "clockworks~tiktok-video-scraper", capUsd: 0.1 },
};
const API = "https://api.apify.com/v2";
const MAX_ITEMS = 100;

const json = (status, obj) =>
  new Response(JSON.stringify(obj), {
    status, headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

/** A whole number 0 or more, else null. Instagram's -1 ("hidden") is not available, never 0. */
export function count(v) {
  if (v === null || v === undefined || v === "" || typeof v === "boolean") return null;
  const n = Number(v);
  return Number.isSafeInteger(n) && n >= 0 ? n : null;
}

/** The address sent to the reader: rebuilt from the post's code, so nothing else a creator pasted is. */
export function readableUrl(id, url) {
  const [kind, code] = [String(id).split(":")[0], String(id).slice(String(id).indexOf(":") + 1)];
  if (kind === "ig" && /^[A-Za-z0-9_-]+$/.test(code)) return `https://www.instagram.com/p/${code}/`;
  if (kind === "igshare" && /^([a-z]+\/)?[A-Za-z0-9_-]+$/i.test(code)) return `https://www.instagram.com/share/${code}`;
  const tt = String(url ?? "").match(/^(?:https?:\/\/)?(?:(?:www|m)\.)?(tiktok\.com\/@[^/?#\s]+\/(?:video|photo)\/[0-9]+)/i);
  if (kind === "tt" && tt) return `https://www.${tt[1]}`;
  const short = String(url ?? "").match(/^(?:https?:\/\/)?((?:(?:vt|vm)\.tiktok\.com|(?:www\.)?tiktok\.com\/t)\/[A-Za-z0-9]+)/i);
  if (kind === "ttshort" && short) return `https://${short[1]}`;
  return null;
}

/** The input each actor takes. */
export function readerInput(reader, urls) {
  if (reader === "instagram") return { postUrls: urls };
  if (reader === "instagram_backup") return { directUrls: urls, resultsType: "posts", resultsLimit: 1 };
  return {
    postURLs: urls, scrapeRelatedVideos: false, shouldDownloadVideos: false,
    shouldDownloadCovers: false, shouldDownloadSlideshowImages: false,
  };
}

const isoOrNull = (v) => {
  if (v === null || v === undefined || v === "") return null;
  const d = typeof v === "number" ? new Date(v * 1000) : new Date(v);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
};

/** One row from an actor: { code, asked, ok, reason, posted_at, numbers, parts }. */
export function readRow(reader, r) {
  const bad = (code, asked, reason) => ({ code: code ?? null, asked: asked ?? null, ok: false, reason });
  if (!r || typeof r !== "object") return bad(null, null, "no answer for this post");
  if (reader === "tiktok") {
    const asked = r.submittedVideoUrl ?? r.input ?? null;
    const code = r.id ? String(r.id) : String(r.webVideoUrl ?? r.url ?? asked ?? "").match(/\/(?:video|photo)\/([0-9]+)/)?.[1] ?? null;
    if (r.error || r.errorCode) return bad(code, asked, "deleted, private or not found");
    const numbers = { views: count(r.playCount), likes: count(r.diggCount), comments: count(r.commentCount), shares: count(r.shareCount), reposts: null };
    return { code, asked, ...whole(numbers), posted_at: isoOrNull(r.createTimeISO ?? r.createTime), parts: {} };
  }
  if (reader === "instagram_backup") {
    const code = r.shortCode ?? null;
    if (r.error) return bad(code ?? instaCode(r.inputUrl ?? r.url), r.inputUrl ?? r.url, "deleted, private or not found");
    const numbers = { views: count(r.videoPlayCount ?? r.videoViewCount), likes: count(r.likesCount), comments: count(r.commentsCount), shares: null, reposts: null };
    const ig = { views: numbers.views, likes: numbers.likes, comments: numbers.comments };
    return { code, asked: r.inputUrl ?? null, ...whole(numbers), posted_at: isoOrNull(r.timestamp), parts: { instagram: ig } };
  }
  const asked = r.postCode ?? r.inputUrl ?? null;
  if (r.error || r.success === false) return bad(instaCode(asked), asked, "could not be read");
  const m = r.metrics && typeof r.metrics === "object" ? r.metrics : {};
  const hidden = r.like_and_view_counts_disabled === true;
  const pick = (k) => count(r[k] ?? m[k]);
  const numbers = {
    views: pick("play_count") ?? count(r.view_count ?? m.view_count), likes: hidden ? null : pick("like_count"),
    comments: pick("comment_count"), shares: r.share_count_disabled === true ? null : pick("share_count"), reposts: pick("repost_count"),
  };
  // Numbers Instagram does not give come back as null or with a note saying so.
  for (const [k, f] of [["shares", "share_count"], ["reposts", "repost_count"], ["likes", "like_count"]]) {
    const a = r.metrics_availability?.[f];
    if (typeof a === "string" && a !== "available") numbers[k] = null;
  }
  const part = (p) => {
    const o = { views: count(m[`${p}_play_count`]), likes: hidden ? null : count(m[`${p}_like_count`]), comments: count(m[`${p}_comment_count`]) };
    return Object.values(o).some((v) => v !== null) ? o : null;
  };
  const parts = {};
  if (part("ig")) parts.instagram = part("ig");
  if (part("fb")) parts.facebook = part("fb");
  return { code: r.code ?? instaCode(asked), asked, ...whole(numbers), posted_at: isoOrNull(r.taken_at_date ?? r.taken_at), parts };
}
const whole = (numbers) => Object.values(numbers).some((v) => v !== null)
  ? { ok: true, numbers } : { ok: false, reason: "no numbers came back", numbers };
const instaCode = (u) => String(u ?? "").match(/instagram\.com\/(?:[A-Za-z0-9_.]+\/)?(?:reels|reel|p|tv)\/([A-Za-z0-9_-]+)/i)?.[1] ?? null;
const bare = (u) => String(u ?? "").replace(/^https?:\/\/(www\.)?/i, "").replace(/[/?#]+$/, "");

/** The rows matched to the posts asked for: by code, then by the address asked, then the one left over. */
export function matchRows(reader, items, rows) {
  const read = (Array.isArray(rows) ? rows : []).map((r) => readRow(reader, r));
  const used = new Set();
  const take = (f) => {
    const i = read.findIndex((r, n) => !used.has(n) && f(r));
    if (i < 0) return null;
    used.add(i);
    return read[i];
  };
  const out = items.map((it) => {
    const code = /^(ig|tt):/.test(it.id) ? it.id.slice(3) : null;
    const asked = bare(readableUrl(it.id, it.url));
    return { it, row: (code ? take((r) => r.code === code) : null) ?? take((r) => r.asked && bare(r.asked) === asked) };
  });
  // A share link answers under the post's own code. With one of each left, they belong together.
  const open = out.filter((o) => !o.row);
  if (open.length === 1 && read.length - used.size === 1) open[0].row = take(() => true);
  return out.map(({ it, row }) => !row ? { id: it.id, ok: false, reason: "no answer for this post" }
    : row.ok ? { id: it.id, ok: true, numbers: row.numbers, parts: row.parts, posted_at: row.posted_at }
      : { id: it.id, ok: false, reason: row.reason });
}

/**
 * opts: { env: { INTEGRATIONS_ENCRYPTION_KEY, APIFY_TOKEN }, now, fetch, log }.
 * Answers { state: "running", outside_run_id }, { state: "done", results } or
 * { state: "failed", error }, always 200 once the caller is known.
 */
export async function creatorReadResponse(req, { env, now, fetch: call, log }) {
  const raw = await req.text();
  const v = verifyDispatch({ headers: req.headers, raw, now, masterB64: env.INTEGRATIONS_ENCRYPTION_KEY });
  if (!v.ok || v.body.purpose !== "creator_read") {
    log(`creator read 401: ${v.ok ? "not a read" : v.reason}`);
    return json(401, { error: "unauthorised" });
  }
  const b = v.body;
  const failed = (error) => { log(`creator read: ${error} (${b.reader}, studio ${v.studioId})`); return json(200, { state: "failed", error }); };
  const reader = Object.hasOwn(READERS, b.reader) ? READERS[b.reader] : null;
  if (!reader) return failed("unknown reader");
  if (!env.APIFY_TOKEN) return failed("Apify is not connected");
  const items = b.items.filter((i) => i && readableUrl(i.id, i.url)).slice(0, MAX_ITEMS);
  const apify = async (path, body) => {
    let res;
    try {
      res = await call(`${API}${path}`, {
        method: body ? "POST" : "GET", cache: "no-store", signal: AbortSignal.timeout(20000),
        headers: { authorization: `Bearer ${env.APIFY_TOKEN}`, ...(body ? { "content-type": "application/json" } : {}) },
        ...(body ? { body: JSON.stringify(body) } : {}),
      });
    } catch {
      return { error: "Apify did not answer" };
    }
    const data = await res.json().catch(() => null);
    if (!res.ok) {
      return { error: res.status === 402 || /usage|limit|credit/i.test(data?.error?.type ?? "") ? "the Apify credit is used up"
        : res.status === 401 || res.status === 403 ? "Apify refused the token" : res.status === 429 ? "Apify is busy" : `Apify answered ${res.status}` };
    }
    return { data };
  };

  if (b.step === "start") {
    if (items.length === 0) return json(200, { state: "done", results: b.items.map((i) => ({ id: i?.id ?? null, ok: false, reason: "not a post" })) });
    const r = await apify(`/acts/${reader.actor}/runs?maxTotalChargeUsd=${reader.capUsd}&timeout=600`,
      readerInput(b.reader, items.map((i) => readableUrl(i.id, i.url))));
    if (r.error) return failed(r.error);
    const id = r.data?.data?.id;
    return id ? json(200, { state: "running", outside_run_id: id }) : failed("Apify did not start the read");
  }
  if (b.step === "collect") {
    if (!/^[A-Za-z0-9]{6,40}$/.test(String(b.outside_run_id ?? ""))) return failed("no read to collect");
    const r = await apify(`/actor-runs/${b.outside_run_id}`);
    // A moment's trouble asking is not a failed read: ask again in 2 minutes.
    if (r.error) return json(200, { state: "running", outside_run_id: b.outside_run_id });
    const run = r.data?.data ?? {};
    if (["READY", "RUNNING", "TIMING-OUT", "ABORTING"].includes(run.status)) return json(200, { state: "running", outside_run_id: b.outside_run_id });
    if (run.status !== "SUCCEEDED" || !/^[A-Za-z0-9]{6,40}$/.test(String(run.defaultDatasetId ?? ""))) return failed("the Apify read stopped before it finished");
    const d = await apify(`/datasets/${run.defaultDatasetId}/items?clean=1&limit=${MAX_ITEMS * 2}`);
    if (d.error) return json(200, { state: "running", outside_run_id: b.outside_run_id });
    return json(200, { state: "done", results: matchRows(b.reader, b.items.filter(Boolean), d.data) });
  }
  return failed("unknown step");
}
