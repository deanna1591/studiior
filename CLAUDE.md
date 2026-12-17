Read with: `docs/STUDIIOR_V1_DECISIONS.md` (settled decisions, canonical), `docs/BUILD_LOG.md` (every build note and history, newest first), `docs/REFERENCE.md` (the suite table, test commands, engineering notes, known issues) and the session handoff. Repo: `~/Code/studiior-dev`.

## Standing rules from Deanna

- Secrets never in chat, prompts or commits. Never ask Deanna for the service-role key, any password, the Resend or Xendit secrets, or the Anthropic key, and never print them. Environment variables are set by Deanna in Vercel or Supabase, not pasted here.
- Hosted is read-only. Any write to production data happens only inside a prompt that begins "Authorised by Deanna, <date> — one-off hosted write", does exactly what that prompt says, and writes an audit row. DDL reaches hosted only through supabase db push at the gate.
- Decisions before code. Every behaviour change is recorded in docs/STUDIIOR_V1_DECISIONS.md first (house style: dash headings, no em dashes in bodies), the git diff of that file is shown, and the build waits for Deanna's Go. Decision 18 never changes.
- One build at a time. Never start a build while run-suites is running. Read-only checks and authorised one-off hosted writes are fine during a run.
- Every flag or setting read is wrapped in coalesce so a null never changes behaviour. Functions are re-issued byte-faithfully from the newest definition; _run twins are kept.
- The member app and the Webflow schedule embed always match. Any member-facing class change ships to both in the same build, and the report says whether the embed must be re-pasted, with the full code if so.
- Every build ends with scripts/live-check.sh reformcollective: cache cleared by slug, HTTP 200 twice, server cold build under 1.0 s, wall under 2.5 s.
- Member email voice: warm, no em dashes, a blank line between paragraphs and between the two sign-off lines ("See you at the reformer!🎀" then "RPC Studio"; coaches get "Thank you!" then "RPC Studio"). Prices come from tokens, never typed.
- The instructor term sheet (claude/RPC_INSTRUCTOR_TERM_SHEET_2026.md in the project; the pay ladder is 1 to 2 pax ₱900, 3 ₱975, 4 ₱1,050, 5 ₱1,125, 6 ₱1,400 total, holding fee ₱400, privates ₱1,000 / ₱1,400 / ₱1,600) is the truth for instructor pay. Check every pay change against it.
- Every list of dated items is ordered in SQL by its start time then id, and on the client only through lib/schedule-order.mjs. Never sort or group by a formatted string or by UTC dates. An order fix changes order only.
- "Pays at the studio" is staff only (owner, manager, front desk), never members or guests. Any reservation fee paid online or at the studio returns as credit on attendance. A no-show always consumes the credit and keeps the reservation fee. A valid plan books any open class up to its start.
- The repo lives at ~/Code/studiior-dev. The session handoff lives in the Cowork project as claude/HANDOFF_2026-10-28.md, not on disk.

# Studiior

Multi-tenant SaaS for boutique fitness studios (Pilates, yoga, barre). Supabase + Next.js. Six-month V1, public launch 2 March 2027, ten design partners first.

Tenant one is Reform Collective, the founder's own studio. **Its data is production data.** Treat member PII accordingly from day one.

---

## Read before writing code

| File | What it governs |
|---|---|
| `docs/STUDIIOR_PRODUCT_BIBLE.md` | The source of truth. Vision, UX and per-chapter MVP scope. Above everything below. |
| `docs/STUDIIOR_V1_DECISIONS.md` | Settled decisions. Canonical. Code that contradicts it is wrong. |
| `docs/STUDIIOR_V1_DATA_MODEL.md` | Every table, column, index, RLS approach, concurrency rules |
| `docs/STUDIIOR_V1_BUSINESS_RULES.md` | Booking, cancellation, waitlist, credits, memberships, challenges, AI |
| `docs/STUDIIOR_V1_PERMISSIONS.md` | Five roles against every action. Becomes RLS policies directly. |
| `docs/SETTINGS_WITHOUT_UI.md` | Which settings columns a studio cannot reach. Re-run `scripts/audit-settings-ui.py` after any migration that adds one. |

`docs/STUDIIOR_PRODUCT_BIBLE.md` governs scope above all of these. Read it before arguing about what is in V1.

**Its chapter numbers are not what this file used to claim.** There is no "Chapter 8's seven modules" and no "Chapter 7 exclusion list": Ch. 7 is the Booking Engine, Ch. 8 is Memberships & Billing, and Ch. 9 and Ch. 20 do not exist at all. Scope lives in a per-chapter **MVP Scope** section — Ch. 4 (dashboard), Ch. 5 (calendar), 6.23 (CRM), Ch. 7 (booking), 8.18 (billing), Ch. 10 (community), Ch. 12 (analytics) — each splitting Phase 1 / Phase 2 / Phase 3. Volumes 1–13 at the top are an outline of what the Bible will contain, not content; only chapters 1, 4, 5, 6, 7, 8, 10, 12, 16 and 19 are written.

The seven modules — Scheduling & Booking · Member CRM · Memberships & Payments · Your Member App · AI Morning Brief · Challenges · Reports — are **this project's narrowing** of the Bible, not a quotation from it. They are a defensible six-month cut. Where they and the Bible disagree, say so out loud rather than picking silently. **Known disagreement:** Ch. 10 puts a community feed, reactions, announcements and friend connections in launch scope; this project excludes them (`docs/STUDIIOR_V1_DECISIONS.md`, "Excluded from V1"). Unresolved.

---

## Rules that are not negotiable

**RLS decides which rows, never which columns.** `members_self_update` is `using (user_id = auth.uid())` and `authenticated` holds UPDATE on all 28 columns of `members`, so "a member may edit their own row" meant a member could set `status`, `waiver_signed_at`, `health_band`, `lifetime_visits` and `studio_id`. Proved: the seeded member with no waiver signed her own and booked the class the gate had just refused.

Column grants cannot fix it — front desk, managers and members are all `authenticated`, so narrowing the grant takes the same columns from the staff who are meant to edit them. The rule lives in a trigger (migration 035) that compares `to_jsonb(new) - owned` against `to_jsonb(old) - owned`, so **a column added later is protected the day it is created** rather than the day somebody remembers it. Any table with a self-service write path needs the same shape.

**RLS is the security boundary.** A permission that exists only in React is not a permission. Every rule in the permissions doc is a policy. Instructor access to revenue is denied at the policy level, not by hiding menu items.

**Every table gets RLS and a grant.** RLS decides which rows; grants decide whether the role may touch the table at all. Both, or the table is either closed to everyone or open to everyone. See migration 001 §16 — but read migration 005 with it: §16 claims there is no pre-login surface, and since migration 004 there is exactly one, `studio_by_slug()`.

**Functions are closed by default, because PostgreSQL's default is the opposite.** A new function is executable the moment it is created. Withholding a grant does nothing; you have to revoke. Say who may execute, every time.

**Revoking from `PUBLIC` is not the same as revoking from `anon`, and only hosted can tell you.** The hosted platform ships default privileges naming `anon` explicitly, so every function created by `postgres` in `public` is born with an `anon=X` grant. The local stack does not do this. Migration 006 revoked from `PUBLIC`, passed every local check, and left eight functions anon-callable in production for five migrations; 011 revoked from `anon` and flipped the hosted default so the next one is not born open.

The lesson is not about one grant. **`supabase db reset` cannot verify grants** — local and hosted have different default ACLs, so the tests agree with the wrong answer. After any migration that creates a function or touches privileges, run the advisor query against the hosted project, not just locally:

```bash
supabase db query --linked "select p.proname, has_function_privilege('anon',p.oid,'execute') as anon, has_function_privilege('authenticated',p.oid,'execute') as authed from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (has_function_privilege('anon',p.oid,'execute') or has_function_privilege('authenticated',p.oid,'execute')) order by 1;"
```

**Ask about `authenticated` too, not only `anon`.** Migration 033 exists because this query used to ask about `anon` alone: `anon` is the role we remember to fear, and `authenticated` is every member of every studio, including a walk-in who signed up thirty seconds ago. A function with no guard inside it is as exposed to one as to the other.

The only names of ours that belong in that output are the **sixteen** pre-login surfaces, and these are the exact signatures hosted returns: `studio_by_slug(text, boolean)`, `studio_invite_preview(text)`, `accept_studio_invite(text,text,text)`, `member_invite_preview(text)`, `claim_member_account(text,text,text)`, `instructor_invite_preview(text)`, `claim_instructor_account(text,text,text)`, `stripe_webhook(text,text)`, `stripe_platform_webhook(text,text)`, `public_schedule(text,int)`, `calendar_feed(text)`, `xendit_webhook(jsonb,text)`, `unsubscribe_marketing(uuid)`, `gift_card_begin(...)`, `plan_buy_begin(uuid,uuid,text,text,text)` and `website_message_begin(text,text,text,text,text,text,text)`. (`resend_webhook_inbox` is a TABLE anon may only insert into, the email webhook inbox, not a function.) **The tenth is `public_schedule` (migration 147, the public timetable embed): anon AND authenticated, a READ, read-through cached.** **The eleventh is `calendar_feed` (migration 162, Decision 33 Part B, the subscribable calendar feed): anon AND authenticated, a READ, read-through cached, resolving a HASHED token to a person's own future classes — an unknown or revoked token returns null and writes nothing.** **The twelfth is `xendit_webhook` (migration 176, Decision 40 Part A, the Xendit payment callback): anon, a WRITE, the stripe_webhook shape — the tenant is resolved from OUR `reference_id`, and the `x-callback-token` is verified IN SQL against that studio's stored `callback_token_sha256` before any event is stored or any purchase activated (a mismatch is PT401 and stores nothing), so the anon RPC is not an independently-exploitable "activate" surface even though the Next route also passes the token through.** The two stripe webhooks WRITE tenant data with no session (the signature is the credential); `public_schedule` and `calendar_feed` write only their OWN cache row, `public_schedule` after resolving a real active studio by slug (an unknown slug returns `{found:false}`) and `calendar_feed` after resolving a live token (the token is the credential); `xendit_webhook` writes only after resolving OUR pending purchase and verifying that studio's token hash — see the rule below. **The thirteenth is `unsubscribe_marketing` (migration 212, Decision 50, the one-tap campaign opt-out): anon, a WRITE, resolving a hashed-in-the-URL `marketing_token` to the member, turning marketing consent off (`marketing_opt_in=false`, `marketing_unsubscribed_at` stamped) and returning the STUDIO name only — never the member's name or email, because it is anon and the token in the URL is the whole credential; an unknown token raises PT404 and writes nothing.** **The fourteenth is `gift_card_begin` (Decision 110, the public gift-card purchase): anon, the `xendit_webhook`/`xendit_checkout_context` discipline — a logged-out visitor on `{member host}/gift` begins a gift purchase through a server action that calls it; it validates the amount against the studio presets and the ₱500 minimum, is rate-limited (10 begins/min/studio, 3/min/email), writes only the pending `gift_cards` + `xendit_purchases` rows, and returns ONLY the secret ciphertext (decrypted in the server runtime under the env-only `INTEGRATIONS_ENCRYPTION_KEY`, never in the browser) so the server action can create the Xendit session; it echoes no stored data. The ISSUE is the existing anon `xendit_webhook` (its success branch gains a gift arm); the presets read reuses the anon `studio_by_slug` (extended with the presets + `gift_enabled`), so only the begin is new.** **The fifteenth is `plan_buy_begin` (Decision 118, buy a plan without an account): the `gift_card_begin` shape exactly. It validates the plan (active, public, buyable, not full), fixes the price from `plan_price_now_run`, rate-limits (10 begins/min/studio, 3/min/email), writes ONLY the pending `xendit_purchases` row with the buyer's name, email and normalised phone, and returns the secret ciphertext to the server action (decrypted there, never in the browser); the browser receives only the checkout link. `studio_by_slug` gains `p_with_plans` (drop + recreate, anon kept) so `/buy` reads the plans without a second new function.** **The count has been exactly ten since 147, exactly eleven since 162, exactly TWELVE since 176 (Decision 40, `xendit_webhook`), exactly THIRTEEN since 212 (Decision 50, `unsubscribe_marketing`), exactly FOURTEEN since the gift-cards migration (Decision 110, `gift_card_begin`), exactly FIFTEEN since 371 (Decision 118, `plan_buy_begin`), and exactly SIXTEEN since 374 (Decision 125, `website_message_begin`: the website chat widget, the plan_buy_begin shape, rate-limited per IP hash and per email, returning only ok or a refusal sentence). Migration 374 asserts sixteen at apply, every suite that counts asserts sixteen, and it is verified on hosted after push. There is no standalone anon-surface script; the count lives in the migration DO block and the suites.** **Nine, not seven: migration 097's instructor pair are pre-login by nature, and this paragraph said seven for as long as that was untrue while the paragraph forty lines above said nine.** A file that disagrees with itself about a security surface is worse than one that says nothing, and the count has now been wrong in this file three times — "three" when it was three and four more were added, "seven" when 097 made it nine, and `claim_member_account` carried a two-argument signature here that has never existed. **Verified against hosted after migration 102: exactly these nine, no extras, none absent.** The earlier scare is still worth keeping — the query returned **two wrong extras** at migration 085, `set_series_flex` and `set_occurrence_guaranteed` from 075, both anon-callable on hosted and closed by 086. Neither was reachable through, since `is_manager_up()` is false for a caller with no session, but an anon caller could still tell an id that exists (PT403) from one that does not (PT404). Only hosted could say so.

**Booking runs in one transaction with a row lock.** `select ... from class_occurrences where id = $1 for update` before reading `booked_count`. Application-level check-then-insert will overbook under load and is not acceptable.

**Money is integer cents plus an ISO currency code.** Never floats.

**A price is snapshotted, never referenced.** `memberships.price_cents` is copied from the plan at purchase (§7.1). Editing a plan must never reprice anyone already on it, and any screen that edits a plan has to say so, because "changed the price" reads like "changed what everyone pays" unless you tell people otherwise.

**A guard comparing a nullable column to `auth.uid()` uses `exists()` or `coalesce()`, NEVER a bare equality inside `if not (...)`.** This is the same NULL-deny gap as the helper rule above, one level out: `if not (m.user_id = auth.uid() or is_desk_up(...)) then raise` does NOT fire when `m.user_id` is NULL — every unclaimed guest, lead and import — because `null = auth.uid()` is NULL, `NULL or false` is NULL (the helpers return false, never null), and `if NULL then raise` is skipped, so any signed-in user can act on that member's row at any studio. Write it `coalesce(m.user_id = auth.uid(), false)` or `exists (select 1 from members m where m.id = ... and m.user_id = auth.uid())` — a WHERE-clause NULL just excludes the row, so `exists()` is null-safe and so is any comparison in a query. This is the SAME bug FOUR times: migration 020 (the helpers), 035 (`members_self_update`), 129 (`sign_waiver`), 130 (`cancel_booking`, `respond_to_offer`, `choose_pay_at_desk`). **`scripts/check-null-guards.py` sweeps for it** — every `if`-guard that compares to `auth.uid()` without `coalesce`/`exists` — and is the repeatable guard against the fifth; run it after any migration that adds or re-issues a SECURITY DEFINER function, the way `check-hosted-drift.sh` guards against edited-in-place migrations. It catches the `auth.uid()` ownership idiom specifically (a pure text check, no parsing); it does NOT catch an arbitrary nullable column compared to a non-`auth.uid()` value, which would need real parsing.

**An INTERNAL function must call the `_run` twin, never the guarded wrapper — and `scripts/check-guarded-callers.sh` is the repeatable guard.** Amendment 9's PT403 was `award_conversion_bonus_run` calling the guarded `member_first_class` (renamed to `member_first_class_run` by 086, the call site never updated), which raised for every non-service, non-desk caller — the anon webhook and the member belt — and no suite caught it, because they run as a superuser where the guard passes. The script reads the newest definitions from the live DB and reports every SECURITY DEFINER function whose body calls a **subject-identity-guarded** function — one whose PT403/PT401 guard names `auth_instructor_id` (widened in migration 189 to catch a guard with NO `_run` twin, which is how Decision 45's `instructor_available_at` slipped through) — OR a function that has an `X_run` twin (the member-ownership class). It does NOT flag a plain role guard (`is_manager_up`) or service guard (`is_service_context`): those test the caller's own stable role and do not misfire when a definer runs on behalf of somebody else; member-ownership null-guards are covered by `check-null-guards.py`. A hit not in `scripts/guarded-callers-allow.txt` (one `caller -> guarded  # reason` per line — the benign definer→subject-guarded calls, each triaged as manager/service/own-subject) exits 1. **Run it in the verification loop after `check-null-guards.py`.** Its first run (migration 187) found six internal/definer functions calling the guarded `occurrence_guarantee` / `occurrence_is_adjacent` / `compute_class_pay` — all passing today (every caller reaches them as staff or service) but the same fragility; re-issued to call the `_run` twins (identical data, no redundant guard).

**A new migration declares the functions it touches in a header, and `scripts/check-migration-manifest.sh` enforces it — the guard against a slice that overruns into a function it did not mean to touch.** Migration 190 re-issued `move_occurrence` by copying a line range that overran into `commitment_pending` and silently reverted migration 187's `_run` fix (caught only by `check-guarded-callers.sh`, one migration later). The manifest guard catches that class at authoring time: every new migration begins with `-- creates: fn(sig), …` and/or `-- re-issues: fn(sig), …` naming exactly the functions it defines, and the script compares that header against the actual `create [or replace] function` statements (comments stripped) — a function defined-but-not-listed (the overrun), listed-but-not-defined (a typo or a dropped edit), or any function with no header at all exits 1. **Run it right after writing a migration, before `db reset`** — the first step of the loop, ahead of `run-suites.sh`. It is per-migration (you pass the file), not a history sweep, so it does not flag the headerless migrations that predate it; those stay immutable. Confirmed it WOULD have flagged 190 (that file defines `commitment_pending` among four functions and either has no header → flagged, or, with a header listing only the opening-hours functions, `commitment_pending` surfaces as defined-but-not-listed). **A subtle trap it also removes:** a `run-suites.sh` false positive where a suite's PASS labels contain the word "fail"/"FAIL " (its failure detector is `grep -qiE "ERROR:|FAIL "`) — keep "fail" out of PASS notice text and out of fixture names that reach `(got …)` output, or the gate reports a green suite as failed.

**The fourth process slip, recorded honestly: `be961d1` (19 Nov 2026, the "Replaces an empty class" label fix) was committed and pushed after `next build` passed but WITHOUT run-suites.** It was app-only with no SQL, which is exactly the excuse the rule already refuses. It caused no failure, but that is luck, not the gate. The earlier three were commits `9be8570`, `166a80c` and `b5e7af6`, each pushed before run-suites finished; `be961d1` is the fourth. **Every commit runs the full gate before it is pushed, including a one-line app fix: run-suites complete, then `next build`, then push.**

**Docs-only commits are not an exception: a commit that changes only `docs/`, `CLAUDE.md` or any other Markdown runs the same full gate (run-suites complete, then `next build`, then push) before it is pushed.** There is no "docs-only, no gate needed" reading of the rule above. The fifth slip, recorded honestly: `807df32` (6 Dec 2026, the Decision 128 (c) hosted clean-up note) was pushed with no gate on that reading, and the report even claimed the earlier docs commits had done the same, which was false; they ran the gate. The commit that added this paragraph ran the full gate over the tree that includes `807df32`.

**App edits made after run-suites has finished go into a SECOND gated commit, never into the one the run covered.** In `5f7d449` (Step 10, 21 Nov 2026) app files were edited after the run-suites pass had completed and were folded into the same commit, so that commit carried code no gate had seen. Once run-suites finishes, the commit is the tree it ran against: any later edit, however small, is committed separately and goes through the full gate again (run-suites complete, then `next build`) before it is pushed.

**Launch run-suites with the background tool alone — never add a trailing `&` inside the command.** Double-backgrounding detaches the run, the harness sees exit 0 immediately, and the real run has to be killed and restarted. (It has happened three times this weekend.)

**A boolean authorisation helper must never return null.** `auth_role_in()` returns null for a caller who is staff of no studio, so `role in ('owner','manager')` is null, not false. RLS treats that as deny and is safe. plpgsql does not: `if not is_manager_up(x) then raise ... end if` skips its own raise, and the function carries on — and these functions are `SECURITY DEFINER`, so nothing is standing behind the guard. Every such guard in the codebase reads that way, and every one of them was open to any signed-in user who knew an id. Migration 020 fixes it in the helpers rather than at the call sites, because the call sites are the natural way to write it and the next one will be written the same way. When adding a helper, `coalesce(..., false)`.

**A guard that never fires looks exactly like a guard that passes.** The §5 tests for the importer used a front desk *of the same studio* — a real role, so the guard worked and the assertions passed. The caller who got through was the one with no staff row in that studio at all, which nothing exercised. When testing a permission, include a caller the check has never seen, not only a caller with the wrong role.

**A refused write does not raise — it changes nothing.** RLS blocks an INSERT with a WITH CHECK violation, which errors, but it blocks an UPDATE or DELETE by making the row invisible: PostgREST returns 200 and an empty array. Code that only checks `error` will report success having saved nothing. Check rows affected on every update and delete.

**A studio's timezone is validated in the database, not the form.** It governs every day boundary and every materialised occurrence, and a typo does not fail — `Europe/Pragu` is simply not a zone, and the studio's classes are quietly wrong from then on. `validate_iana_timezone()` (migration 015) checks against `pg_timezone_names` on insert and update, so the wizard, `provision_studio()` and any future import all meet the same rule. The UI offers `Intl.supportedValuesOf('timeZone')` with live UTC offsets so the value can only come from a list; that is convenience, not the guarantee.

**Time is `timestamptz` stored UTC.** Studio timezone governs display and all day boundaries. A 7am class stays 7am across DST — occurrences materialise by converting local time to UTC at generation, not by adding fixed intervals.

**Demo data is flagged, never inferred.** `generate_demo_data()` sets `is_demo` on every row it writes and `purge_demo_data()` clears the lot in one call. Fake members will sit in the same table as real ones; working out later which was which from names and email domains is not a plan.

**Revoking from `PUBLIC` does not revoke from `authenticated` either.** This is the `anon` lesson from migrations 006 and 011, and it was repeated in full by migration 030: it ends with `revoke execute on function send_via_resend(...) from public`, which reads like closing the door and is not. Hosted default privileges name `authenticated` explicitly, so every function `postgres` creates in `public` is born with an `authenticated=X` grant. Five functions with no guard in them — including one returning the Resend API key in cleartext — were callable by any signed-in user for two migrations. **Name the roles: `from public, anon, authenticated`.**

**A drop-and-recreate re-opens what a revoke closed.** `create or replace` keeps a function's ACL; `drop` then `create` does not, and the new function is born with the hosted default grant again. Migration 034 has to change two signatures, so it re-applies 033's revokes at the bottom and then asserts, in the migration itself, that nothing it recreated is reachable by a client role. Any migration that drops a function owes the same.

**Revoke by OID, not by a hand-typed signature.** `revoke execute on function queue_notification(uuid,uuid,text,jsonb,text,timestamptz)` with one parameter wrong is not an error — it matches nothing and reports success. Migration 033 loops over `pg_proc` and revokes `p.oid::regprocedure`, and raises if it matched zero.

**Nothing AI-generated sends itself.** The model drafts, the owner approves. Hard architectural rule.

**Deletes are soft** via `status` / `archived_at`. Hard delete only for GDPR erasure.

**Credits derive from `credit_ledger`.** Never edited in place. `memberships.credits_remaining` is a cache written in the same transaction as the ledger row.

**An applied migration is immutable.** Once a migration has run against a hosted Supabase project, it is history: fix forward with a new migration, never edit the file in place. **This has now been broken three times — 062, 070 and 075 — and the first two times the symptom appeared weeks later as a screen that rendered nothing.** The third was caught by the tool the first two paid for, one day later rather than one month. **075 was not edited by hand; it was built up with `cat >>` across several steps while it was applied in between**, which is editing an applied migration however it is spelled — hosted recorded `20260830850000` after the first append and never looked at the file again, so the pending list, the report, the sweep and the rebuilds of `generate_occurrences` and `schedule_range` never reached it. A long migration gets written in a scratch file and moved into `supabase/migrations/` **once**. A local `db reset` replays the corrected file and passes; hosted keeps the draft forever. After any migration work, run `scripts/check-hosted-drift.sh` — the migration list will agree with itself while the definitions differ. A hosted database records which migrations it has applied and will not replay an edited one, so the file and the live schema silently diverge — and every environment that already ran the old version keeps it.

---

## Stack

Supabase (Postgres, RLS per tenant) · Next.js (staff app + member PWA) · Stripe Connect Standard, studio's own account — money never touches the platform · Vercel, auto-deploy on push.

**Hosted compute is Small (2 GB) since 14 Dec 2026, previously Nano (0.5 GB).** The 14 Dec outage (database stalls on 10, 12 and 14 Dec, cron runs failing with "job startup timeout") was the database out of memory on Nano: memory commitment severe, swap above RAM. It was not a code change. `cron.job_run_details` keeps seven days (Decision 123 (e), job `studiior-prune-cron-history`); the daily money check reports a slow database. Details in `docs/REFERENCE.md`, Known issues.

Staff app at `app.studiior.com`. Member PWA at `{studio}.studiior.app`, per-studio branding, no app store. Notifications are email plus web push only; iOS push works post-install only.

---

## Workflow

```bash
supabase start                 # local stack
supabase db reset              # drop, replay all migrations, run supabase/seed.sql
```

Run every suite the honest way — each on its own clean database (exits non-zero
if any suite fails). Since Step 19, one `db reset` (waited on for schema
readiness) builds a template database, each suite runs on its own
`CREATE DATABASE ... TEMPLATE` copy, 4 in parallel, and the copy is dropped.
`booking_concurrency_test.sql` runs serially after them on a full reset (its
workers hardcode `/postgres`). A copy that fails to create is retried once. If
the template build fails it falls back to a full reset per suite; `--full-reset`
forces that old path. The gate takes about 3 minutes. This is the gate before
every push:

```bash
./scripts/run-suites.sh                          # all suites, template copies, 4 at once
./scripts/run-suites.sh test/free_first_test.sql # or just the named ones
./scripts/run-suites.sh --full-reset             # the old path: own db reset each
```


Migrations need timestamp filenames (`YYYYMMDDHHMMSS_name.sql`) or the CLI skips them silently, which looks exactly like a push that worked.

**No DELETE or UPDATE without a WHERE, anywhere, and the check is part of every gate (Decision 135 (a)).** The app's connection loads `safeupdate`, which refuses one even inside a `SECURITY DEFINER` function and even on a temp table. pg_cron and `psql` as `postgres` do not load it, so such a line passes a plain local test and works on a schedule, then fails the first time a signed-in person reaches it: "Send now" on the Push page was broken from Step 37 to Step 87. Name the exact rows (the studio, the broadcast), never `where true` outside a test. Run it with the other static gates, after `supabase db reset`:

```bash
./scripts/check-safe-writes.sh         # add --list to see every named exception
```

Exceptions live in `scripts/safe-writes-allow.txt`, one per line with a reason, only for migrations already applied. `run-suites.sh` loads the same protection on every suite's database and fails a suite that cannot get it.

**The list-order check is part of every gate (Decision 143).** Run it with the other static gates, after `supabase db reset` (it reads the local database's definitions):

```bash
./scripts/check-list-order.sh          # add --list to see every named exception
```

It fails on a function returning dated rows whose ORDER BY does not end in a unique key, on a screen sorting by a formatted time, and on a screen taking a UTC day from a start time. Exceptions live in `scripts/list-order-allow.txt`, one per line with a reason, each pinned to its exact ORDER BY.

**The live check is part of every gate (Decision 123).** After `supabase db push` and the app push, run it; it clears the public_schedule cache for the studio BY SLUG and calls the embed endpoint cold as anon, twice, and fails unless both are HTTP 200 in under 1.5 s:

```bash
./scripts/live-check.sh reformcollective
```

**The website embed's fetch block is generated.** Edit `lib/schedule-fetch.mjs`, then run `node scripts/build-embed.mjs` (add `--out ~/Desktop/studiior-embed-reformcollective.html --slug reformcollective` for the paste-ready copy); `test/schedule-fetch.test.mjs` fails if the two differ. The paste-ready copy takes its URL and key from the hosted project (the linked project ref and its publishable key, the only key the builder reads), never from `.env.local`, which points at the local stack; a localhost, private or non-hosted URL, or any other key, is refused with exit 1 and nothing is written (`lib/embed-config.mjs`, `test/embed-config.test.mjs`).

**An embed file handed to Deanna is verified first: its URL is the hosted project, its key is the live publishable key, and a headless browser load from a real http origin renders class rows from hosted. The report shows those three checks.**

**The sixth slip, recorded honestly: on 11 Dec 2026 (Step 62) the paste-ready embed was generated with the URL and key from `.env.local`, which are the local stack's (`127.0.0.1:54321`).** The file was handed over after only a character count, Deanna pasted it into Webflow, and the live website showed "Could not load the schedule. Please try again later." until she restored the Webflow backup. Nothing on hosted was wrong. Step 62b made the builder refuse such a file and added the rule above. While finding the publishable key, a command also printed the first 14 characters of every project key into tool output, which included 4 characters of the secret key after its prefix: a key lookup reads the publishable key only and prints none of it.

Never run any of the seven suites against production. They create roles, insert fixtures, and the concurrency suite opens 50 connections.
