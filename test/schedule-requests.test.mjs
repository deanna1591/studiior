// Decision 126 (c): the staff Schedule makes fewer round trips. This is the
// budget, counted from the source so a new read cannot slip in unnoticed.
//
//                        before (12 Dec 2026)      after (Step 64)
//   one Schedule render  18 database requests      14
//   opening the Schedule 55 (itself + 2 prefetches) 14 (nothing prefetched on render)
//   opening a class      41 (33 the coach list)     1
//   flipping a switch    37 (action + 2 renders)    the action's own calls + 1 render
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const calls = (s) => (s.match(/\.(?:rpc|from)\(\s*"/g) ?? []).length;
/** The text of one exported function, from its `export` to the next top-level one. */
const fn = (s, name) => {
  const at = s.indexOf(`export async function ${name}(`);
  assert.ok(at >= 0, `${name} is exported`);
  const end = s.indexOf("\nexport ", at + 10);
  return s.slice(at, end < 0 ? undefined : end);
};

export const BUDGET = { render: 14, popup: 1 };

test("the staff shell reads 6 things: bootstrap, setup, two banner counts, settings once, challenges", () => {
  const screen = src("lib/screen.tsx");
  assert.doesNotMatch(screen, /from\("studio_settings"\)/, "the shell no longer reads the settings row itself");
  // Decision 151, 5 (d): the Student IDs rail item is the third to ask the same shared reader.
  assert.equal((screen.match(/staffSettings\(ctx\.studioId\)/g) ?? []).length, 3, "all three rail items ask the shared reader");
  assert.equal(calls(screen), 1, "challenges is the shell's only direct read");
  assert.equal(calls(src("lib/setup.ts")), 1);
  assert.equal(calls(src("lib/banner.ts")), 2);
  assert.equal(calls(fn(src("lib/auth.ts"), "getStaffContext")), 1);
});

test("studio_settings is read once per render: one reader, shared by React's cache", () => {
  const s = src("lib/studio-settings.ts");
  assert.match(s, /export const staffSettings = cache\(async \(studioId: string\) =>/);
  assert.equal(calls(s), 1);
  assert.match(s, /from\("studio_settings"\)/);
  const page = src("app/staff/schedule/page.tsx");
  assert.doesNotMatch(page, /from\("studio_settings"\)/, "the Schedule page does not read the row a second time");
  assert.equal((page.match(/staffSettings\(ctx\.studioId\)/g) ?? []).length, 1);
});

test("the insight thresholds are read once per render: one call for all three", () => {
  const page = src("app/staff/schedule/page.tsx");
  assert.doesNotMatch(page, /rpc\("insight_threshold"/, "no per-key calls are left");
  assert.equal((page.match(/rpc\("insight_thresholds"/g) ?? []).length, 1);
  assert.match(page, /p_keys: \["underfilled_pct", "underfilled_window_days", "overfilled_pct"\]/);
});

test("one Schedule render is 14 database requests (it was 18)", () => {
  const page = src("app/staff/schedule/page.tsx");
  // class_types, rooms, instructors, schedule_range, shift_applications,
  // insight_thresholds, next_class_day, and the publish preview.
  assert.equal(calls(page), 8, "the page's own reads");
  const shell = 6, pageReads = calls(page);
  assert.equal(shell + pageReads, BUDGET.render);
  assert.ok(BUDGET.render < 18);
});

test("opening a class is 1 database request (it was 41)", () => {
  const actions = src("app/staff/schedule/actions.ts");
  const body = fn(actions, "classPopup");
  assert.equal(calls(body), BUDGET.popup);
  assert.match(body, /rpc\("schedule_class_popup"/);
  assert.doesNotMatch(body, /getStaffContext\(|computeAssignCandidates\(/, "no bootstrap and no per-coach loop");
  const panel = src("components/schedule/block-panel.tsx");
  assert.equal((panel.match(/classPopup\(facts\.id\)/g) ?? []).length, 1, "the panel loads once");
  for (const f of ["components/schedule/block-panel.tsx", "components/schedule/creator-session.tsx",
                   "components/schedule/class-type.tsx"]) {
    assert.doesNotMatch(src(f), /assignCandidates\(|creatorSessionInfo\(|classTypeOptions\(/, f);
  }
});

test("the three old reads stay for the roster page", () => {
  assert.match(src("app/staff/schedule/actions.ts"), /export async function assignCandidates\(/);
  assert.match(src("app/staff/creators/actions.ts"), /export async function creatorSessionInfo\(/);
  assert.match(src("app/staff/schedule/type-actions.ts"), /export async function classTypeOptions\(/);
  assert.match(src("lib/assign.ts"), /export async function computeAssignCandidates\(/);
});

test("the popup's coach list keeps the roster's order: one comparator for both", () => {
  const assign = src("lib/assign.ts");
  assert.match(assign, /export function orderCandidates\(/);
  assert.match(assign, /return orderCandidates\(rows/);
  assert.match(fn(src("app/staff/schedule/actions.ts"), "classPopup"), /candidates: orderCandidates\(/);
});

test("flipping a switch is the action plus ONE render: the action's calls are counted here", () => {
  const roster = src("app/staff/roster/actions.ts");
  assert.equal(calls(fn(roster, "setVisibility")), 1);
  assert.equal(calls(fn(roster, "setAlwaysRuns")), 1);
  assert.equal(calls(fn(roster, "setFreeFirstOverride")), 1);
  assert.equal(calls(fn(roster, "setDayTier")), 2, "the second only on the 21 (h) warning");
  assert.equal(calls(fn(src("app/staff/creators/actions.ts"), "setCreatorSession")), 1);
});
