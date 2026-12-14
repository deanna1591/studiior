// Decision 134 (Creator Collab, Build A): the CSV import on a Reform-shaped
// Webflow export, the handle rules, and the creator page's lines.
// Run: node --test test/creator.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  parseCsvText, autoMap, normaliseHandle, buildImport, roundView, creatorSteps, isValidEmail,
  CREATOR_REASONS, IGNORED_HEADERS,
} from "../lib/creator.mjs";

const read = (f) => readFileSync(new URL(`../${f}`, import.meta.url), "utf8");

// Shaped like Reform's Webflow form export: Date, IP Address, Name, Instagram,
// Email, Link, type of collab, Pitch. Made-up people.
const CSV = [
  "Date,IP Address,Name,Instagram,Email,Link,type of collab,Pitch",
  '2026-11-01T02:10:00.000Z,203.0.113.1,Ana Reyes,https://www.instagram.com/ana.moves/?igsh=MTc4,ana@example.com,https://www.tiktok.com/@ana,Reel,"I film, edit and post the same day"',
  "2026-11-02T03:00:00.000Z,203.0.113.2,Bel Cruz,@Bel_Cruz,bel@example.com,,Feed post,Hi!",
  "2026-11-03T04:00:00.000Z,203.0.113.3,Cy Lim,cy.lim,cy@example.com,,Reel,",
  "2026-11-04T05:00:00.000Z,203.0.113.4,Dee Tan,https://www.instagram.com/reel/C9xYz12/?igsh=abc,dee@example.com,,Reel,Here is my best reel",
  "2026-11-05T06:00:00.000Z,203.0.113.5,Eli Go,@eli,not-an-email,,Reel,",
  "2026-11-06T07:00:00.000Z,203.0.113.6,Fay Uy,,fay@example.com,,Story,",
  // Ana again, newer, by email: this one is kept.
  "2026-11-07T08:00:00.000Z,203.0.113.7,Ana Reyes,ana.moves,ANA@example.com,https://ana.example,Reel,Second try",
  // Bel again by handle with a different email, older: dropped.
  "2026-10-30T08:00:00.000Z,203.0.113.8,Bel C,https://instagram.com/bel_cruz,bel.other@example.com,,Reel,",
  "2026-11-08T09:00:00.000Z,203.0.113.9,Gus Ong,https://www.tiktok.com/@gus,gus@example.com,,Reel,",
].join("\r\n") + "\r\n";

const table = parseCsvText(CSV);
const map = autoMap(table[0]);
const out = buildImport(table, map);
const byName = (n) => out.rows.find((r) => r.name === n);

test("Reform's columns map by themselves; IP Address is not imported", () => {
  assert.deepEqual(map, { applied_at: 0, name: 2, instagram: 3, email: 4, sample_link: 5, collab_style: 6, notes: 7 });
  assert.ok(IGNORED_HEADERS.includes("ip address"));
  assert.ok(!Object.values(map).includes(1));
});

test("quoted commas survive and the fields land where they should", () => {
  assert.equal(table.length, 10);
  const ana = byName("Ana Reyes");
  assert.equal(ana.notes, "Second try");
  assert.equal(ana.sample_link, "https://ana.example");
  assert.equal(ana.collab_style, "Reel");
  assert.equal(ana.applied_at, "2026-11-07T08:00:00.000Z");
  assert.equal(ana.email, "ana@example.com");
});

test("Instagram becomes @handle: profile URL, @Name or bare name, lowercased, query dropped", () => {
  assert.deepEqual(normaliseHandle("https://www.instagram.com/ana.moves/?igsh=MTc4"), { handle: "@ana.moves", flag: null });
  assert.deepEqual(normaliseHandle("@Bel_Cruz"), { handle: "@bel_cruz", flag: null });
  assert.deepEqual(normaliseHandle("cy.lim"), { handle: "@cy.lim", flag: null });
  assert.deepEqual(normaliseHandle("instagram.com/cy.lim/"), { handle: "@cy.lim", flag: null });
  assert.deepEqual(normaliseHandle("m.instagram.com/cy.lim"), { handle: "@cy.lim", flag: null });
  assert.equal(normaliseHandle("").handle, null);
});

test("a reel, post or story link, or another site, is flagged, not mapped", () => {
  assert.deepEqual(normaliseHandle("https://www.instagram.com/reel/C9xYz12/?igsh=abc"), { handle: null, flag: "A reel or post link, not a profile" });
  assert.equal(normaliseHandle("https://instagram.com/p/Cabc/").flag, "A reel or post link, not a profile");
  assert.equal(normaliseHandle("https://www.instagram.com/stories/ana/123").flag, "A reel or post link, not a profile");
  assert.equal(normaliseHandle("https://www.tiktok.com/@gus").flag, "Not an Instagram profile link");
  assert.equal(normaliseHandle("ana moves!").flag, "Not an Instagram handle");
});

test("duplicates by email or handle keep the newest row and are reported", () => {
  assert.deepEqual(out.duplicates, [
    { line: 2, name: "Ana Reyes", kept_line: 8, by: "email" },
    { line: 9, name: "Bel C", kept_line: 3, by: "handle" },
  ]);
  assert.equal(out.total, 9);
  assert.equal(out.rows.length, 7);
});

test("bad rows are imported flagged, with a reason, never dropped", () => {
  assert.deepEqual(out.review, [
    { line: 5, name: "Dee Tan", reason: "A reel or post link, not a profile" },
    { line: 6, name: "Eli Go", reason: "Invalid email" },
    { line: 7, name: "Fay Uy", reason: "Missing Instagram handle" },
    { line: 10, name: "Gus Ong", reason: "Not an Instagram profile link" },
  ]);
  const dee = byName("Dee Tan");
  assert.equal(dee.instagram_handle, null);
  assert.equal(dee.instagram_raw, "https://www.instagram.com/reel/C9xYz12/?igsh=abc");
  assert.ok(!isValidEmail("not-an-email") && isValidEmail("a@b.co"));
});

test("re-parsing the same export gives the same rows (the database skips them)", () => {
  const again = buildImport(parseCsvText(CSV), map);
  assert.deepEqual(again.rows.map((r) => r.email), out.rows.map((r) => r.email));
});

test("follower counts accept 12,400 and 12.4k", () => {
  const t = parseCsvText("Name,Email,Instagram,Followers\nA,a@x.co,@a,\"12,400\"\nB,b@x.co,@b,12.4k\nC,c@x.co,@c,lots\n");
  const r = buildImport(t, autoMap(t[0])).rows;
  assert.deepEqual(r.map((x) => x.follower_count), [12400, 12400, null]);
});

const ROUNDS = (takenThis, capThis, takenNext = 0) => [
  { month: "2026-12-01", cap: capThis, taken: takenThis, opens_on: "2026-11-01" },
  { month: "2027-01-01", cap: 24, taken: takenNext, opens_on: "2026-12-01" },
  { month: "2027-02-01", cap: 24, taken: 0, opens_on: "2027-01-01" },
];

test("a month with seats offers this month and next", () => {
  assert.deepEqual(roundView(ROUNDS(3, 24), "2026-12-04"), { months: ["2026-12-01", "2027-01-01"], lines: [] });
});

test("a full month says so and offers next month, already open from the 1st", () => {
  assert.deepEqual(roundView(ROUNDS(24, 24), "2026-12-04"),
    { months: ["2027-01-01"], lines: ["December is full. January is open now."] });
});

test("when next month is full too, it names when the one after opens", () => {
  assert.deepEqual(roundView(ROUNDS(24, 24, 24), "2026-12-04"),
    { months: [], lines: ["December is full. January is open now.", "January is full. February opens 1 January."] });
});

test("the steps: booked, then attended with the posting date and the selection day", () => {
  const tz = "Asia/Manila";
  const booked = creatorSteps({ booking: { status: "booked", starts_at: "2026-12-12T01:00:00Z" }, posting_days: 7, selection_day: 5 }, tz);
  assert.deepEqual(booked.map((s) => [s.key, s.done, s.when]), [
    ["book", true, "Booked for 12 December"],
    ["attend", false, "On 12 December"],
    ["post", false, "Within 7 days of your class"],
    ["insights", false, "Within 7 days of posting"],
    ["winners", false, "On 5 January"],
  ]);
  const came = creatorSteps({ booking: { status: "attended", starts_at: "2026-12-30T17:00:00Z" }, posting_days: 7, selection_day: 5 }, tz);
  // 1:00 AM 31 Dec in Manila: posting by 7 January, winners 5 January.
  assert.equal(came[2].when, "By 7 January");
  assert.equal(came[4].when, "On 5 January");
  const none = creatorSteps({ booking: null, selection_day: 5 }, tz);
  assert.equal(none[0].done, false);
  assert.equal(none[4].when, "On the 5th of the following month");
});

test("the member app knows the creator refusals", () => {
  for (const k of ["creator_only", "creator_round_full", "creator_month_not_open", "creator_campaign_closed"]) {
    assert.ok(CREATOR_REASONS[k]);
  }
  const reasons = read("lib/booking-reasons.ts");
  assert.match(reasons, /CREATOR_REASONS/);
});

test("the invite page asks Supabase for the sign-in link, with no service role", () => {
  const page = read("app/member/creator/[token]/actions.ts");
  assert.match(page, /signInWithOtp/);
  // Decision 134 (m) part 12: the link back keeps the place to open.
  assert.match(page, /buildAuthCallback\(origin, creatorTokenPath\(token, fd\.get\("open"\)\)\)/);
  for (const f of ["app/member/creator/[token]/actions.ts", "app/member/creator/[token]/page.tsx", "app/member/creator/page.tsx", "app/member/creator/creator-view.tsx",
                   "app/staff/creators/actions.ts"]) {
    assert.ok(!/service_role|SERVICE_ROLE/.test(read(f)), f);
  }
});

test("the Magic Link template returns through the studio's callback, as the other auth emails do", () => {
  const t = read("supabase/templates/magic_link.html");
  assert.match(t, /\{\{ \.RedirectTo \}\}&amp;token_hash=\{\{ \.TokenHash \}\}&amp;type=magiclink/);
  assert.match(read("supabase/config.toml"), /\[auth\.email\.template\.magic_link\]/);
});

// ---------------------------------------------------------------- Decision 134 (a)
test("134 (a): the creator page reads Waiting for {n} more, then Session confirmed", async () => {
  const { creatorSessionState } = await import("../lib/creator.mjs");
  assert.equal(creatorSessionState({ confirmed: false, waitingFor: 1 }), "Waiting for 1 more");
  assert.equal(creatorSessionState({ confirmed: false, waitingFor: 3 }), "Waiting for 3 more");
  assert.equal(creatorSessionState({ confirmed: true, waitingFor: null }), "✓ Session confirmed");
  assert.equal(creatorSessionState({ confirmed: false, waitingFor: 0 }), null);
  assert.equal(creatorSessionState({ confirmed: false, waitingFor: null }), null);
  const page = read("app/member/creator/creator-view.tsx");
  assert.match(page, /<SessionState confirmed=\{!!c\.booking\.confirmed\} waitingFor=\{c\.booking\.waiting_for \?\? null\} \/>/);
});

test("134 (a): the popup line names the campaign and its minimum, and tier cards hide", () => {
  const card = read("components/schedule/creator-session.tsx");
  assert.match(card, /as a flex class: it runs when \$\{n\} \$\{n === 1 \? "creator books" : "creators book"\} by the flex cut-off\. Hidden from members, the public timetable and the embed\. Coach pay as for any flex class\./);
  assert.match(card, /Creator sessions run as flex classes\. Turn on Flex classes in Settings first\./);
  const panel = read("components/schedule/block-panel.tsx");
  assert.match(panel, /facts\.showTier && !isCreator\n\s+&& \(facts\.tier === "flex"/);   // always runs
  assert.match(panel, /facts\.showTier && !isCreator\n\s+&& !\(facts\.committed/);          // day tier
  assert.match(panel, /!facts\.isPrivate && !isCreator && \(\n\s+<VisibilityCard/);
  const form = read("app/staff/creators/[id]/settings-form.tsx");
  assert.match(form, /"creator_min_bookings", "Creator session minimum", "A creator session runs when this many creators have booked by the flex cut-off\."/);
});

// Decision 134 (i): a review note never blocks an invite; the row shows a chip.
test("134i: the link chip beside the Instagram cell as given", async () => {
  const { linkChip } = await import("../lib/creator.mjs");
  assert.equal(linkChip("https://www.tiktok.com/@kaixchan"), "TikTok");
  assert.equal(linkChip("vt.tiktok.com/ZSp78UXcC/"), "TikTok");
  assert.equal(linkChip("https://m.tiktok.com/@a"), "TikTok");
  assert.equal(linkChip("https://www.instagram.com/reel/DdsSgqeyHcT/?evlk=x"), "Link", "a reel link");
  assert.equal(linkChip("https://www.instagram.com/@itsmeecayieee"), "Link", "an instagram.com address the handle check cannot read");
  assert.equal(linkChip("https://linktr.ee/kai"), "Link", "a bio-link page");
  assert.equal(linkChip("https://tiktok.com.evil.com/x"), "Link", "not tiktok.com");
  for (const none of ["@good_handle", "good_handle", "https://instagram.com/good_handle", "https://www.instagram.com/bea.moves/?igsh=x", "", null, "bad handle!"]) {
    assert.equal(linkChip(none), null, String(none));
  }
});

test("134i: the wiring", () => {
  const rd = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
  const mig = rd("supabase/migrations/20260834080000_decision134i_review_tiktok.sql");
  const inv = mig.slice(mig.indexOf("FUNCTION public.creator_invite"), mig.indexOf("FUNCTION public.creator_link_ok"));
  assert.ok(!inv.includes("'needs review'"), "the review note no longer refuses");
  for (const kept of ["'another studio'", "'campaign not open'", "'no valid email'", "'Coaches cannot join the creator programme on their coach account.'",
                      "'not eligible'", "'not invited yet'", "'already invited'"]) assert.ok(inv.includes(kept), kept);
  const table = rd("app/staff/creators/[id]/applicant-table.tsx");
  assert.ok(table.includes("<InstagramCell handle={r.instagram_handle} raw={r.instagram_raw} />"), "the chip cell");
  assert.ok(table.includes('data-testid="link-chip"') && table.includes("const chip = linkChip(raw);"));
  assert.ok(!table.includes('text-coral">{r.review_reason'), "the note is no longer red");
  assert.ok(table.includes('data-testid="review-note">{r.needs_review ? (r.review_reason ?? "Review") : ""}'), "the note stays, plain");
  // The importer and Add a creator keep their checks.
  const lib = rd("lib/creator.mjs");
  assert.ok(lib.includes('return { handle: null, flag: "Not an Instagram profile link" }') && lib.includes("errors.instagram_handle = ADD_CREATOR_SENTENCES.handle"));
});
