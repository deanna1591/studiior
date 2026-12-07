# STUDIIOR V1 — DECISION LOG

**Canonical.** Every entry here is settled. If code contradicts this file, the code is wrong. If you think an entry is wrong, change it here first with a reason, then change the code.

**Source of truth above this file:** `docs/STUDIIOR_PRODUCT_BIBLE.md`. Note its per-chapter **MVP Scope** sections — Ch. 4, Ch. 5, 6.23, Ch. 7, 8.18, Ch. 10, Ch. 12 — which is where scope actually lives. The earlier citation here ("Ch. 8 seven modules, Ch. 7 exclusions, Ch. 9 roles, Ch. 20 scope test") pointed at chapters that either say something else or do not exist; roles are in `STUDIIOR_V1_PERMISSIONS.md`.

**On the numbering:** the entries are not contiguous. **13** is real — the community-feed exclusion — but it lives in *Excluded from V1* below rather than as its own `## 13`. **19** and **20** were never assigned; checked against git history (`git log -S "Decision 19" --all` and 20 return nothing, no doc references), they were skipped numbers, not lost entries. On 21 Nov 2026 the unused **19** took the filler rule; **20** is still unassigned. Recent decisions (25–30) sit just below Decision 18, newest first.

---

## Hosted data notes

*Not decisions — one-off production data operations, recorded for the record.*

**18 Nov 2026 — gift card REFO-NMMG-WCCA face corrected ₱504 to ₱500 (owner-authorised, one-off hosted write).** "Authorised by Deanna, 18 Nov 2026 — one-off hosted write." The card had been bought at a fee-inclusive ₱504 (the amount chosen at purchase; no code path adds a fee, and the webhook read `data.amount`=504 which matched the purchase), so the card, its purchase and its redeemed gift credit were all ₱504. Under the new rule (Decision 110 amendment (a): a gift card's value is the face amount the buyer chose, the processor fee stays on the sale) the card `5c3845aa` and its redeemed `member_credits` row `9693455c` (reason gift_credit, used_cents 0, so no negative balance) were set from 50400 to 50000 in ONE atomic statement with two `audit_logs` rows (`gift_card.face_corrected`, `member_credit.face_corrected`, each carrying before/after and the authorisation). The sale payment `27c33dc0` stays at ₱504 (the real charge; the ₱4 is the fee on the sale). Before: card 50400, credit 50400, balance 50400. After: card 50000, credit 50000, balance 50000, payment 50400. No other row touched. No migration.

**6 Oct 2026 — owner's TEST availability submission removed (owner-authorised, one-off hosted write).** "Authorised by Deanna, 6 Oct 2026 — one-off hosted write: delete the owner's TEST availability submission for November 2026 (Reform Collective only)." Deleted exactly one row: `availability_submissions` id `382a2510-2f58-4242-aa89-6563a65930a4` (submitter = the owner's own test instructor "Deanna" / `drewdeanna15@gmail.com`, instructor `2202d1d7`, `period_start = 2026-11-01`, status submitted), via a single atomic statement with the WHERE on that primary key only. Child slot rows (`instructor_availability.submission_id`, ON DELETE CASCADE): 0. It was the only November 2026 submission for Reform, so no other instructor's submission existed or was touched. After: Reform's Nov 2026 submission count 1 → 0, the id absent, 0 orphan child rows. No migration.

**5 Oct 2026 — campaign sending domain set to `mail.studiior.app` (owner-authorised, one-off hosted write).** Resend verified `mail.studiior.app` (DKIM + SPF) at 18:48. Exactly one row changed: `notification_config` key `marketing_from_domain` `studiior.app` → `mail.studiior.app` (dry-run with rollback first, affected count = 1, then committed). `from_domain` stays `studiior.app`, so all booking/reminder/account mail is untouched — only `template_key = 'campaign'` reads `marketing_from_domain` (Decision 50's `notification_envelope_domain`, confirmed in code). After: a campaign's From is `Reform Collective <notifications@mail.studiior.app>` and a booking's is still `Reform Collective <notifications@studiior.app>`, both rendered via the same function the sender uses. No migration.

**4 Oct 2026 — Reform Collective's TEST purchases removed (owner-authorised, one-off hosted write).** Reform's Xendit was connected in **test mode**, so every Xendit payment to date was a test-mode transaction; the manual "Unlimited Monthly" payment and Karla's ₱100 "Test Payment" were founder test entries. Under Deanna's explicit authorisation these were deleted in ONE transaction (dry-run with rollback first — all per-statement counts matched the read-only inventory, then committed). Rows removed, by statement: **peak_allowance_ledger 2, timeline_events (the one test booking) 1, bookings 1** (Deanna's test-membership booking `da034a0b`; her other booking kept), **credit_ledger 5, membership_events 7, memberships 7** (`cb8861c5, 2d374a4e, becbe126, 9119a44f, c7ece7c8, c3f24aac, 34241bff`), **payments 7** (`ea48bc32, 3cb7e300, c15a7928, caaee7a7, 050e7d52, c3d56a5a, c84f9bb6`), **xendit_events 17** (all Reform, by `studio_id` — the 12 purchase-linked plus 5 orphan test-mode callbacks), **xendit_purchases 11**, the **"test test" (info@remotegenies.com) member + its deps** (member_payment_customers 1, timeline_events 11, notifications 5) + its **profile and auth user** (`31405d5d…`, used nowhere else; SET-NULLed 2 `audit_logs` actor pointers), and the archived **"Test Payment" plan** (`d2f393be`). **Controls:** Reform bookings 27→26, members 19→18; instructors (11), class occurrences (430), series, settings and Karla's/Deanna's member rows **untouched**. **After:** every targeted row 0, `dashboard_revenue` 90d = **₱0**, `sales_totals` 90d = **0 purchases**. Every DELETE was scoped `studio_id = reform` (or joined) with the explicit id list — no bare provider/date predicate. No migration.

---

## 1 — Payment source resolution: soonest expiry first

Booking resolves what pays for it in this order: unlimited membership covering the class type, then limited membership with remaining period allowance, then class pack credits soonest-expiry-first, then prompt for drop-in.

Deliberately favours the member — their paid-for pack credits are preserved while a membership can cover the class. Some studios expect the reverse so packs get used before they expire. The resolved source is shown on the confirmation screen so it is never a surprise.

Credits are consumed at booking time, not at attendance.

**Where:** Business Rules §2.2. **Status:** settled.

---

## 2 — Instructor substitution inside the cancellation window

Permitted, with friction: warns, requires a reason, writes to the audit log, notifies booked members immediately. Refusing outright just forces a cancelled class, which is worse for everyone.

Members get a penalty-free cancellation **only** when the substitution is announced after the cancellation cutoff has already passed. Studio setting `sub_late_free_cancel`, default on. Three days' notice means normal policy. Ninety minutes' notice means the member isn't charged for a class they can no longer decide about.

**Where:** Business Rules §3.3. **Status:** settled.

---

## 3 — No credit rollover between periods

Recurring plan allowances reset at each billing period boundary. Unused allowance is lost.

**Where:** Business Rules §6. **Status:** settled.

---

## 4 — Failed payment grace period

Studio setting `payment_grace_days`, default 7, range 0–30. Zero means blocked immediately. Seven covers Stripe's retry cycle, so most cards recover before anyone notices.

**Blocked means no new bookings. Existing bookings stand.** Cancelling classes someone already booked because their bank flagged a transaction is how you lose a member who did nothing wrong.

Member emailed day 0, 3 and 6 with a Stripe update link. Owner sees it in the Morning Brief on day one.

**Where:** Business Rules §7.3. **Status:** settled.

---

## 5 — Streaks are weekly, not daily

A streak is consecutive weeks with at least one attended class, using the studio's week start.

Daily streaks punish rest days, which is the opposite of the habit a Pilates or yoga studio wants to build, and they break constantly, which makes the number meaningless.

**Where:** Business Rules §8. **Status:** settled.

---

## 6 — Challenge join deadlines are mandatory

`join_deadline` is `not null` and must fall between `starts_on` and `ends_on`.

Progress counts qualifying attendance from the challenge start date regardless of when the member joined. Someone who joins on day 10 having attended four classes starts at four.

**Where:** Business Rules §9.2. **Status:** settled.

---

## 7 — Late cancellation releases the seat

A late cancel is penalised per studio policy but still frees the spot and still triggers waitlist promotion. Penalising the member and holding the spot empty helps nobody.

**Where:** Business Rules §3.1. **Status:** settled.

---

## 8 — Owner count, and the dormant locations table

Minimum one Owner per studio, no maximum. The last active Owner cannot be removed or demoted. Enforced by trigger `guard_last_owner`, not application code.

One location per studio in V1. `locations` ships in migration 001 with exactly one row per studio, no UI and no multi-location logic, with `rooms`, `class_series` and `class_occurrences` parented to `location_id` rather than `studio_id` directly. A foreign key, not a feature. Retrofitting it later means rewriting every scheduling query and every RLS policy against live studio data.

Recruit single-location design partners deliberately — a two-location owner will spend the pilot asking for combined reporting and you'll learn nothing about whether the core product works.

**Where:** Data Model §3, migration 001. **Status:** settled.

---

## 9 — Instructors submit availability; they do not schedule

Instructors can submit and edit their own teaching availability. They cannot create, edit, move or delete classes. The timetable stays with Owner and Manager.

**Availability does not retroactively invalidate assignments.** Once an instructor is assigned to an occurrence, later edits to their availability do not unassign them, do not flag the occurrence, and do not notify anyone. Availability is an input to future assignment only. Without this, an instructor can quietly edit themselves out of a class they already agreed to teach and the studio finds out at 6am.

Assigning an instructor outside their stated availability is **permitted with a warning, never blocked**. Studios override availability constantly, and a hard block gets worked around by not using the feature.

New instructor screen: My Availability. New admin panel inside the scheduling flow.

**Where:** Data Model §5, Permissions §4 and §6. **Status:** settled.

---

## 10 — Instructor recognition is in V1; compensation is not

In: classes taught, weekly teaching streaks, personal targets, badges, instructor challenges. Reuses the Module 6 engine with a different participant type.

Out: anything that resolves to money owed — per-class rates, bonus thresholds, accrual, payout, payroll export. Remains Wave 3.

> **AMENDED BY DECISION 22.** The paragraph above is no longer true, and it is left standing rather than rewritten so the change is visible. Per-class rates, bonus thresholds and a period statement are now IN V1. Decision 22 explains why: guarantee tiers create an obligation the studio owes whether or not the class runs, and an obligation nobody computes is one that gets settled from memory. **Everything else in Decision 10 stands unchanged** — recognition is still not compensation, My Stats is still descriptive, and a public staff leaderboard is still a studio setting, default off. Payout is still out: Studiior computes what is owed and never moves the money.

**Boundary test.** If a feature's output is a number an instructor could reasonably expect to be paid, it's compensation and out of scope. Classes taught this month is recognition. Classes taught multiplied by anything is compensation.

**Leaderboard caution.** Ranking instructors publicly by classes taught rewards whoever has the most open calendar, which in a small studio correlates with having the fewest other commitments rather than teaching quality. Ship personal metrics first; treat a public staff leaderboard as a studio setting, default off.

New instructor screen: My Stats. Instructor rewards are descriptive text, fulfilled manually.

**Where:** Business Rules §9.6 and §10, Permissions §11 and §13. **Status:** settled.

---

## 11 — Challenges are audience-typed at the schema level

`challenge_audience` enum (`member`, `instructor`) on challenges, templates and achievement definitions. `challenge_participants` and `challenge_progress_events` carry both `member_id` and `instructor_id`, nullable, with a check constraint that exactly one is set, plus partial unique indexes on each.

Same reasoning as the dormant `locations` table: one enum column and one indirection now, versus a data migration across participation, progress and reward tables while the feature is live.

Member and instructor leaderboards never merge. Ordering runs per audience.

Rewards must be audience-aware — an instructor cannot redeem a free class credit against a plan they do not hold.

**Considered and rejected:** a polymorphic `participant_id` with no foreign key. Simpler to write, gives up referential integrity.

**Where:** Data Model §8, migration 001. **Status:** settled. Blocked migration 001.

---

## 12 — `credits` is pack-only, `credits_per_period` is recurring-only

`membership_plans.credits` is the size of a bundle bought once: a ten-class pack has `credits = 10`. It is null on every other plan type.

`membership_plans.credits_per_period` is an allowance that resets at each billing boundary. It is null on every non-recurring type, and **null on a recurring plan means unlimited**. That is where the unlimited semantics live; they were previously annotated on `credits`, which implied a recurring plan could carry a bundle size.

There is no lifetime-cap concept in V1. A recurring plan is either unlimited or capped per period. "Unlimited but only 200 classes ever" is not a thing a studio sells, and inventing a column for it costs a data migration to remove later.

This is what `book_class()` has always done. Its §2.2 resolution reads `credits_per_period` and `memberships.credits_remaining`, and never reads `membership_plans.credits` at all — the pack grant reaches a booking through `credits_remaining`, not through the plan.

The ambiguity mattered because two columns describing one concept is exactly how a plan ends up disagreeing with what the booking function reads. A recurring plan with `credits = 8` and `credits_per_period = null` looks capped in the admin screens and resolves as **unlimited** at booking time, and nobody finds out until a member takes their ninth class of the month for free. The schema now refuses to store that row.

**Considered and rejected:** collapsing the two into one `credits` column with the meaning switched by `type`. Fewer columns, but every read site would have to know the type to know what the number means, and the null-means-unlimited case gets more confusing rather than less.

**Where:** Data Model §7, Business Rules §2.2, migration 010. **Status:** settled.

### Amendment — drop_in and trial activate as packs, never unlimited (Deanna, 2 Oct 2026)

A drop_in plan activates as a pack of exactly ONE credit; a trial plan activates as a pack of `plan.credits` (default 1) — both through the `credit_ledger` like a class pack, with `validity_days` (default 30 when null) setting `expires_on`. Neither is ever unlimited. The member app shows "1 class · use by {date}", never "Unlimited classes", for these types. `max_bookings_per_day` on any plan is enforced by `book_class` as today.

**Why.** `activate_purchase` set `credits_remaining = (case type when 'class_pack' then plan.credits else plan.credits_per_period end)`. For a drop_in or trial, `credits_per_period` is NULL (the `plan_credits_per_period_recurring_only` CHECK forces it), and Decision 12 above makes a NULL `credits_per_period` mean **unlimited** — so a ₱100 one-class drop-in activated as unlimited, with no ledger rows and no expiry. Reproduced on hosted (Reform): a member on a `Test Payment` drop_in showed `credits_remaining = NULL`. The unlimited semantics belong only to a **recurring** plan with a null allowance; a pack-shaped plan (class_pack, drop_in, trial) is always a finite bundle reaching booking through `credits_remaining` and the ledger.

**Where:** migration 201+ (re-issue `activate_purchase`), the member-app plan/Home cards and `member_bootstrap` (an "unlimited" reading must be recurring-only), the plan form (drop_in locks credits to 1, trial defaults credits to 1). **Status:** settled. **Amends:** this Decision (12). **Reuses:** the class-pack `credit_ledger` path, `book_class`'s existing `credits_remaining` consumption and `max_bookings_per_day`.

---

## 14 — Member Health Score is a band with a reason, not a number

## Why a band and not a number

A score of 68 invites the owner to argue with the number, and gives them nothing to do. "Was coming twice a week, hasn't been in 16 days" is a fact they can act on before lunch. The owner already knows their members better than any model will; the product's job is to surface the fact they missed, not to rank people.

A number also implies a precision the data cannot support. Thirty members and eighteen months of attendance is not enough to calibrate a hundred-point scale, and a false 68 is worse than an honest band.

---

## The five signals

### 1. Rhythm deviation — primary

Current visit frequency measured against **that member's own established baseline**, never against a studio average.

- Baseline: median gap between visits over the member's history, minimum 6 visits to establish.
- Fires when the current gap exceeds 2× baseline, floor of 10 days.
- Reason names both halves: the old rhythm and the current gap.

**This is the signal no competitor surfaces.** Every platform reports days-since-last-visit, which is a lagging indicator: by the time it is high, the member has already left mentally. Rhythm deviation catches someone who is *still attending* but has halved their frequency. They remain "active" in every other system in the market. This requires attendance history and the credit ledger in one place, which is what the schema gives.

### 2. Booking-to-attendance drift

A member who keeps booking but has started late-cancelling or no-showing is signalling before they stop booking. Intent persists; follow-through is going.

- Fires when late cancels + no-shows reach 40% of bookings over the last 6 weeks, minimum 4 bookings.
- Earlier than absence, and specific enough to act on.

### 3. First thirty days

A member's first month predicts lifetime value better than any later window, and it is the most rescuable period.

- Fires when a member has been joined 14–35 days and has fewer than 3 attended visits.
- Distinct from `new_member_stalled` in Business Rules §11, which is an insight; this is the band behind it.

### 4. Payment state

- Membership `past_due`, or a class pack expired within 30 days with no replacement purchased.
- Factual rather than predictive, but it is a live reason a member cannot book.

### 5. Membership expiry with declining usage

The renewal decision is made before the renewal date.

- Fires when a membership renews within 21 days **and** usage in the current period is below 60% of the member's own prior-period usage.
- Either condition alone is not a signal. Together they are the moment someone decides not to renew.

---

## Deliberately excluded

**Challenge and streak participation.** It correlates with engagement but is noisy: many loyal members ignore gamification entirely. Scoring them down for it produces false alarms in exactly the population the owner least wants to be nudged about. Revisit only if the data shows non-participants actually churn more.

**Studio-average comparison anywhere.** A twice-weekly member and a fortnightly member are both healthy. Comparing either to a studio mean manufactures problems that do not exist.

**Demographics, tenure alone, spend.** A member who has been there three years and comes weekly is healthy. A high spender who stopped coming is at risk. Neither fact adds anything the behavioural signals do not already carry.

---

## Band assignment

| Band | Condition |
|---|---|
| `at_risk` | Signal 1 at ≥3× baseline, or signal 4, or two or more signals firing |
| `drifting` | Any single signal firing |
| `healthy` | No signal firing |
| `new` | Joined under 14 days — the signals do not apply yet (amendment below) |

A member with fewer than 6 visits and joined more than 35 days ago has **no band**, not a healthy one. Absence of evidence is not evidence of health, and a falsely reassuring band is worse than none. Show `insufficient_history`.

### Amendment — the `new` band

A member joined fewer than 14 days ago is `new`, whatever their visit count. The reason states where they are: "Joined 5 days ago, no visits yet" or "Joined 5 days ago, 2 visits".

This closes a hole in the bands above. Signal 3 starts at day 14 and `insufficient_history` needs more than 35 days, so days 0–13 fell through to `healthy` — and "healthy, no visits" is the most rescuable member a studio has, described as though nothing is wrong. The first fortnight is not a period where the signals return a clean result; it is a period where they do not apply, and the band should say so rather than defaulting to reassurance.

`new` is **not a warning**. It is a distinct state meaning the signals have not had enough time to mean anything. An owner scanning the list should read it as "too early to tell, here is where they are", and the reason gives them the one fact worth acting on — whether the member has actually been in yet.

At day 14, signal 3 takes over exactly as specified: joined 14–35 days with fewer than 3 attended visits fires `first_month_stalled`.

Because `new` means the signals do not apply, it is decided **before** them, and a member in their first fortnight is `new` even if another signal would otherwise fire.

### Amendment (c) — the clock starts when the studio does (Deanna, 26 Oct 2026)

A studio that has not opened yet still accrues days-since-joined, so a pre-opening lead read `first_month_stalled` → `drifting` and the retention sweep emailed them "we miss you" before a single class had run (Reform: 66 members drifting, 67 open `drifting_fyi` tasks, opening mid-November).

(c) A studio opens on the date of its first occurrence with an attended or checked-in record (`studio_opened_on`). A member's health window starts at `greatest(joined_on, studio_opened_on)`. Before the studio opens every member is `insufficient_history`; after it, the existing `new` / `first_month_stalled` / low-engagement thresholds run from the window start. `convert_keep_sweep` skips any studio whose `studio_opened_on` is NULL or in the future (no keep emails, no `drifting_fyi` / `at_risk` tasks). Recorded 2026-10-26.

`studio_opened_on` is deliberately an *attended-or-checked-in* occurrence, not "attendance finalised" (a studio that never runs finalisation would never open) and not "first past non-cancelled occurrence" (an unattended occurrence should not count as opening). An **imported** check-in (`check_ins.import_id` set, no occurrence) also opens the studio — a studio that onboarded by importing its history has run, in its prior system — so an import-only studio reads `healthy` for an engaged imported member rather than `insufficient_history`.

**On deploy (26 Oct 2026), the STEP-0 premise about Reform was found wrong on live data, and STEP 3 was held.** `studio_opened_on(Reform) = 2026-10-06` — Reform has 2 attended bookings + 3 check-ins (earliest on 6 Oct), so under the shipped definition Reform IS open (20 days before 26 Oct), NOT "opening mid-November / unopened" as STEP 0 recorded. The fix therefore leaves Reform `drifting 67 / new 57 / healthy 1` (the 67 drifting are genuine — members with <3 visits inside a 20-day window — not a pre-opening artifact), and the authorised one-off write (close the `drifting_fyi` tasks as "studio not yet open") was NOT made: its premise is false, and the note would be a false record. Whether 6 Oct's 2 attended + 3 check-ins are a real opening or founder test data is a Reform data decision left for the owner.

### Amendment (d) — the owner can state the opening date (Deanna, 26 Oct 2026)

Reading (c)'s live data settled the open question: Reform's 6 Oct attendance is all one account — the founder's own test account ("Test Test"), one comp booking, one drop-in and self/instructor check-ins on REFORMER BURN — testing the check-in and pay flows before launch. No real member attended. So the inference in (c) opened the studio on test data, and the owner needs a way to say when the studio actually opens.

(d) `studio_settings.opened_on` (date, nullable, default NULL) — when set, it is the studio's opening date and overrides the inference in (c). When NULL, (c)'s inference applies. Shown in Settings → Studio as 'Opening date' with helper text 'Leave blank if you have already opened. Until this date no convert, keep or retention emails or tasks are sent and member health reads insufficient history.' Rationale: owners test their own check-in and pay flows before launch; test attendance must not open the studio. Recorded 2026-10-26.

---

## Reasons are member-level, never categorical

The reason string must name the member's actual behaviour.

- Wrong: "Retention risk — low engagement."
- Right: "Was coming twice a week through July, last visit 16 days ago."
- Wrong: "Booking behaviour concern."
- Right: "Booked 6 classes in the last month, attended 2."

The owner knows their members. Give them the fact they missed, not a label they have to decode.

---

## Computation and storage

Computed nightly per studio, and on check-in for the member checking in, so a returning member's band updates before they leave the building.

Stored on `members` as a cache (band, reason, computed_at, signals fired). Derived from `check_ins`, `bookings`, `memberships` and `credit_ledger` — never edited in place, always recomputable. If cache and source disagree, source wins, per the derived-values table in the data model.

The score feeds `ai_insights.type = 'retention_risk'` and the Morning Brief. Business Rules §11's insight threshold and this band are the same underlying calculation; §11 governs when an insight is *raised*, this decision governs what the band *is*.

---

## Status

Settled. Blocks the Health Score implementation and the Morning Brief.

**Where:** Data Model §5 (members cache), Business Rules §11, migration 018. **Status:** settled.

---

## Screen inventory

| Surface | Count |
|---|---|
| Staff app | 49 |
| Member PWA | 22 |
| Account / onboarding | 9 |
| **Total** | **80** |

Instructor surface is five screens: My Schedule, Class Roster, Member Quick View, My Availability, My Stats. Was three before Decisions 9 and 10.

---

## Open — not decided

1. **Instructor-initiated cancellation and substitution requests.** Currently Owner/Manager-initiated only. Adding this means a sixth instructor screen, a request state machine, and an approval queue on the admin side. Decision 2 governs what members are owed when a substitution lands late; this is about who initiates.
2. **Reschedule inside the cancellation window.** Reschedule is cancel plus rebook and inherits the window. Open question is whether a same-week move to another occurrence is treated more leniently than a plain cancel. Affects credit consumption and seat release.
3. **POS.** Verify against Chapter 8 whether in-person retail is actually in V1. Module 3 covers plans, packs, credits, promo codes and gift cards. Physical retail adds inventory, which is a different system.
4. **Single tier vs plan gating.** Recommendation on record: V1 ships as one product at one price. Ten design partners with unannounced pricing don't need plan-gating logic, and building it now means guessing which features studios refuse to live without before any studio has used the product.
5. **Stripe onboarding time-to-complete.** Connect Standard OAuth requires the studio to have or create a Stripe account during setup. Time it with a design partner against the one-hour target.
6. **Member identity across studios.** Same email can be a member of two studios; separate accounts per subdomain, no policy joins them. Confirm this is acceptable.
7. **Archived-member retention.** How long before GDPR hard delete, and who can trigger it.
8. **Front-desk refunds.** Currently denied. Revisit if design partners find it too restrictive.
9. **Instructor challenge credit on substitution.** Currently credits whoever actually taught the class, not the originally scheduled instructor. Fair reading, but it means an instructor who picks up subs climbs faster than one teaching a steady timetable.
10. **A creator session switched off comes back shown, not as it was** (noted 7 Dec 2026, a later item, not Step 50). set_creator_session sets hidden_from_members to false (true only for a private) when the session is switched off, so a class staff had hidden, then made a creator session, then switched back would come back visible. No Reform class is in that state today (Step 50 STEP 0). The fix would save the visibility with the tier in creator_tier_saved and restore it on switch-off.

---

## Excluded from V1 — Chapter 7

Raised in brainstorming, confirmed out:

| Item | Reason |
|---|---|
| Automate membership continuity promotions | Marketing Automation |
| Share milestones to social | Community-adjacent |
| Refer friends | Referral engine, not in the seven modules |
| Instructor incentive/payroll tracking | **In V1 as of Decision 22.** Per-class rates, guarantee tiers, a conversion bonus and a period statement. Payout itself stays out — Studiior computes what is owed and never moves the money. |
| Multi-location | Ch. 7, though schema is ready (Decision 8) |
| API access | Ch. 7 |
| Community feed | **Conflicts with the Bible.** Ch. 10 puts a feed, reactions, announcements and friend connections in launch scope. Excluded here to fit six months. Needs an explicit call. |


---

## 15 — A `lead` may book, but only as a drop-in

Business Rules §2.1 rule 5 is "member status is `active`". A `lead` — someone who has signed up on the studio's subdomain and has never bought anything — fails it and cannot book at all.

That is the wrong answer for the best new member a studio gets: a walk-in who finds the studio on their phone on Tuesday evening and wants tomorrow's 7am. Making them wait for a staff member to flip a flag loses the booking, and it loses it at the exact moment their intent is highest.

**Rule 5 now passes for `status in ('active', 'lead')`.** `inactive` and `archived` continue to fail, unchanged.

Because rule 5 is evaluated *before* §2.2 resolves who pays, a second guard runs after resolution: **if the member is a `lead` and the resolved payment source is anything other than `drop_in`, the booking is refused** with `member_not_active`. A lead has by definition bought nothing, so in practice they always resolve to drop-in; the guard exists for the case where staff attach a membership to somebody without activating them, and it means "lead" can never quietly become a way to consume credits that were never sold.

Attending as a drop-in does not itself promote a lead to `active`. Status is a thing staff set when they sell something, and a booking that is never paid for at the desk should not leave a `lead` looking like a member.

**Amendment (13 Nov 2026), a purchase activates the member.** When a membership, pack, intro offer or trial is created for a member whose status is lead, the member becomes active in the same transaction, whether the plan was bought online, sold at the desk, granted by staff or imported. The flip is recorded as a `membership_events` row and an audit row. Existing leads holding an active or trialing membership are activated once by the migration with the same audit.

**Where:** Business Rules §2.1 rule 5, §2.2; migration 027. **Status:** settled.

---

## 16 — Studiior is a booking platform, not a payment processor

Payments were built Stripe-first: migration 038 made Connect the way a membership gets sold, and a studio without a connected account could not take money through the product at all.

That is the wrong foundation. **A studio records payments however it already takes money** — cash, bank transfer, GCash, a card terminal on the counter, anything. Online card payment through a connected provider is an **optional adapter on top of that**, not the thing everything else is built on.

**Why.** The design partners span countries where provider coverage varies, and Stripe does not support the Philippines at all. Requiring a provider would exclude studios whose only problem is booking — which is the problem we actually solve. It is also precisely the rigidity we position against: Mindbody makes you do it their way, and a studio that already has a working way of taking money should not have to change banks to get a schedule.

**What this means concretely.** `payments` carries a `provider` — `manual` or `stripe` — so revenue reporting can tell them apart and a studio can reconcile. A manual payment activates a membership, grants a pack and confirms a drop-in through *the same functions* a Stripe payment does; there is one path, not two that drift. Refunds and adjustments work the same way for both. The Stripe work stays exactly as built, as the first adapter.

**The tradeoff, recorded rather than hidden.** A manual payment is the studio's own bookkeeping: they reconcile it themselves, and a membership can be marked paid when no money actually moved. Nothing in the product prevents that and nothing should try to. It is the studio's business, and a booking platform that polices its customers' cash handling has misunderstood what it is for. What we owe them is that the record says who recorded it, when, by what method and against what reference — enough to reconcile, not enough to police.

**Where:** Business Rules §7.1; data model §7; migrations 040 and 041. **Status:** settled.

---

## 17 — Instructors can apply for open shifts, superseding part of Decision 9

Decision 9 said instructors submit availability and never touch the timetable. That was right about **assignment** and wrong about **asking**.

**What Decision 9 keeps, unchanged.** An instructor never assigns themselves. They cannot create, move, cancel or reschedule a class. Approval is always staff — owner or manager. Assigning outside stated availability remains permitted with a warning, never blocked.

**What is new.** A class can be published **unassigned**, as an open shift. Instructors see the open shifts and apply for them; staff approve or decline. This is what studios running on freelance instructors actually need, and without it every shift has to be filled by a manager chasing people individually.

`class_occurrences` carries a staffing state — `assigned`, `open`, `pending_approval` — which is explicit rather than inferred from a null `instructor_id`, because "nobody is teaching this" and "we have not got round to it" are different problems and were previously the same value.

**The edges.**

- **Several people apply for one shift.** Every application stands until staff approve one. Approving auto-declines the rest *in the same transaction*, so there is no window in which two instructors both believe they have it, and each of the declined is told.
- **An approved instructor withdraws.** The class returns to `open`, staff are notified, and it is loud — the notification carries how many members are booked, because "nobody is teaching this" and "nobody is teaching this and eleven people are coming" are different emergencies. This is the worst state the system can be in and the product should behave like it. **Superseded by Decision 18:** withdrawing now raises a cover request and the instructor stays on the class until staff answer. The loudness and the booked count survive; the automatic release does not.
- **Applying outside stated availability.** Permitted, and the warning travels with the application so the person deciding sees it at the moment they decide. Same reasoning as Decision 9's assignment rule.
- **An open shift with members booked and no instructor.** Raised in the Morning Brief as `unstaffed_class`, ranked above every other insight including a failed payment: a declined card can be sorted out on Thursday, and a 7am class tomorrow cannot. §11 had no type for this.
- **An open shift still holds its room and its slot.** It has a time, a capacity and possibly members booked; only the person is missing. The room exclusion constraint applies regardless of staffing.

**Also settled here, because the calendar forced it:** room and instructor double-booking are now database exclusion constraints rather than nothing at all. `createClass` had never checked either. Moving a class with members booked emails them (`class_moved`, not opt-outable) — cancelling and rebooking would have been the alternative and is wrong in the data.

**Where:** Business Rules §5; Data Model §5; Permissions §4 and §6; migrations 047, 048 and 049. **Status:** settled. **Supersedes:** Decision 9's implication that instructors have no route to the timetable at all.

**Amendments to 17, settled during the build.**

- **Substitution needs no carve-out.** `substitute_for` records history; `instructor_id` is the effective teaching instructor, so a class being subbed already stops counting against the original. What was actually blocked was a *swap* of two instructors between two simultaneous classes — a valid end state refused on the way there. The instructor constraint is now `DEFERRABLE INITIALLY IMMEDIATE`, which tolerates the intermediate state and still refuses to commit a double-booking. Rooms remain immediate and have the same swap friction.
- **A significant move owes a free cancellation** — further than `studio_settings.significant_move_hours` (default 2) or onto a different day in studio time. Same reasoning as Decision 2: the member agreed to a time and the studio changed it.
- **An unstaffed class has a deadline**, `studio_settings.unstaffed_deadline_hours` (default 48). Past it with nobody assigned, the Morning Brief raises it, and the calendar shows it hatched in coral rather than merely a different colour.
- **Members are not told a class is unstaffed.** They see a normal class and the instructor's name once there is one. Advertising the uncertainty invites them not to book, and the class is what they came for.

---

## 18 — Availability is a standing pattern, and cover is always granted by staff

Extends Decisions 9 and 17. Neither is overturned.

**Context, which is what makes this different from Decision 9's version of availability.** The studio's instructors are on a fixed recurring weekly schedule with a minimum three-month commitment: 9–12 classes a week, consecutive 50-minute slots, planned absences given in advance, and a willingness to cover for each other. Availability under that model is not a thing an instructor re-enters every Sunday. It is a **standing pattern with a start and an end date**, entered once by the studio when the commitment begins, and amended by exception.

`instructor_availability` has carried `day_of_week`, `starts_at_time`, `ends_at_time`, `effective_from`, `effective_to` and `exception_date` since migration 001, and `instructor_available_at()` has read all of them since 047. **The schema was never the gap — the editor was.** No screen in the product could write a single row of it, which is why every warning that function produces has been computed against an empty table.

### The editor is per instructor and entered in one go

A row per weekday, Sunday to Saturday; several time ranges per day; a day with no ranges reads "Unavailable". **Copy-a-day-to-other-days is the control that makes the feature usable** — 9–12 consecutive classes a week means most days are the same two ranges, and entering them seven times by hand is how a studio decides not to bother.

**The whole week is written as one replacement, not row by row.** `set_instructor_availability()` takes the entire pattern and swaps it inside one transaction. Editing a weekly pattern by INSERT and DELETE per range means a half-applied week is reachable — and a half-applied week silently changes who `instructor_available_at()` says can teach. Copy-to-days is therefore a client-side operation on the form, and what reaches the database is always a complete week.

Dated exceptions are a separate list and a separate call, because they are a different act: the pattern is the commitment, an exception is a Tuesday in September.

**Manager-up writes it, the instructor writes their own, and both write the same rows** — `availability_manager_all` and `availability_self` already say so. Decision 9's rule that assignment outside stated availability is permitted with a warning is untouched.

### The instructor submits the month; the studio approves it

**Extended in migrations 066 and 067.** Decision 18 built the editor and gave it to the studio. The instructor now gets the same editor for the month ahead, behind an approval step, because a pattern that decides who the engine will schedule must not change because somebody typed it about themselves.

**Draft, submitted, approved, changes requested.** Approval is manager-up. A review that sends a pattern back must carry a reason — "changes requested" with no note is a refusal wearing a softer word. Staff can still enter a pattern directly, exactly as before: an instructor who sends their hours by message must not be blocked by a workflow.

**Everything that existed on the day this shipped was already approved.** Every `instructor_availability` row was entered by staff, and **staff entry IS the approval**. `approval_status` therefore defaults to `'approved'`, so the migration invalidated nothing, and a manager submitting on somebody's behalf lands approved for the same reason.

**A submitted month wins for its own days.** It does not replace the standing pattern and does not merge with it — either would silently rewrite what a studio entered. `instructor_available_at()` resolves: dated exception, then approved submission covering that day, then the standing weekly pattern, then "nothing stated at all, which means available". **A pattern awaiting approval counts as nothing**, including for the "has this person stated anything" test.

**The monthly cycle is a per-studio setting.** Patterns for month M are due on `studio_settings.availability_due_day` of the month before, default the 20th. The reminder, the due date and the "who hasn't submitted" list all read that one column. Instructors with no login cannot be reminded and are listed for the studio to chase by hand.

**Commitments gate none of it.** An instructor who offers fewer hours than they agreed to is still approved if staff approve it. The shortfall is a conversation, and `commitment_report()` is where it is had.

### The week is confirmed in one action

**Migration 067.** "Confirm all 11 classes", with the list visible above it, and per-class "ask for cover" beside each — which raises the cover flow above rather than inventing a second one. A class somebody has asked cover for is **answered, not unconfirmed**: chasing them about a class they have already said they cannot teach is the opposite of the point.

**The timing is the feature, and every part of it is a per-studio column.** Ask on Thursday for the week ahead (`week_confirm_ask_dow`). Remind once on Saturday, only if something is unanswered (`week_confirm_remind_dow`). Escalate on Sunday (`week_confirm_escalate_dow`) and **only for classes inside the next three days** (`week_confirm_escalate_days`) — a Friday class unconfirmed on Sunday is not yet a problem, and reporting it as one is how a studio learns to ignore the alarm. Confirming after the reminder clears everything silently; there is no "you were late" state.

**Staff get one line, not eleven alarms.** "3 instructors haven't confirmed this week", with who and which classes, composed once in `unconfirmed_summary()` so the email and the screen cannot phrase it differently. The escalation is one email per studio per day.

**An unconfirmed class is NOT automatically an open shift.** Nothing here touches `staffing` or `instructor_id`. It is flagged for staff, who decide. Auto-opening a class because somebody was on holiday and missed a button would be a worse failure than the one it solves.

### The commitment MEASURES instructors; it does not schedule them

New table `instructor_commitments`: instructor, start and end date, minimum and target classes per week, shift preference, status.

**This is the distinction, and it is absolute.** The commitment is a **hiring expectation** — what was agreed when somebody was taken on — and a **performance measure**: what they actually taught, against that agreement, over its term. It is **never a scheduling input.** It must not affect booking, assignment eligibility, the availability validity window, or anything a member sees.

**Amended, because the first implementation got this wrong in two places.** Migration 061 ranked assignment candidates by deficit against `target_per_week`, and 061 also defaulted a blank `effective_from` / `effective_to` from the live commitment "so the pattern and the agreement cannot drift apart". Both are removed in migration 065.

The ranking was wrong because *"furthest below their target" is a true number with a false meaning.* A studio running 35 classes a week across six instructors cannot give anybody twelve, so that phrase would have appeared on every line of every run summary, describing a gap the studio has no way to close and the engine no business trying to. Distribution is by **fewest classes assigned that week, full stop** — which is what the no-commitment fallback already did, so the fix deleted a branch rather than adding one. `commitment_fallback` and `no_commitment_for` go with it: with no other behaviour to fall back *from*, there is nothing to report.

The defaulting was wrong because the validity window is a **hard gate** — the engine, the cover board's candidate list and `move_occurrence()` all refuse outside it. Filling it from the agreement meant a commitment reaching its end date silently made somebody unschedulable: the agreement deciding the roster by a back door. A blank window is now open-ended.

**What the commitment IS for is reporting.** `commitment_report()` (migration 065) gives, per instructor over the commitment's own period: actual classes per week against the agreed minimum, weeks under and weeks at or over, the average, the trend of the recent weeks against the earlier ones, and a standing. It counts through `instructor_weekly_load()`, the same function the brief insight uses, so the two cannot disagree about what a week contained. Complete weeks only — the current week is a number still going up, and putting it in a performance measure makes everybody look short every Monday. This feeds the scorecard and any bonus conversation.

**Standing is measured against the MINIMUM, not the target.** The target is recorded and reported and is deliberately not a pass mark, for the same reason it is not a ranking input: a studio with fewer classes than its roster needs cannot hand anybody their target, and should not be told its whole roster is failing.

**An instructor persistently under their weekly minimum reaches the Morning Brief.** `commitment_shortfall` stays exactly as it is — a three-month commitment that quietly ran at six classes a week instead of nine is a conversation that has to happen in week three, not in month three when it is a grievance. "Persistently" is a studio threshold, not a single bad week — one week under is a holiday and everybody knows it. It is a **management signal, never a scheduling input**, and that sentence is the whole of this section restated.

This is a performance record, not a compensation one. Decision 10 keeps anything that resolves to money owed out of V1, and counting classes against a commitment does not cross that line: nothing here computes a rate or a total.

### Cover is requested, never taken

An instructor who cannot teach a class requests cover. **Staff always approve. There is no self-release at any notice, however urgent** — that is Decision 9's rule about the timetable, and urgency is exactly when it matters most.

**Requesting cover does not change who is teaching.** Until staff act, the original instructor is still assigned and the class is still staffed. A cover request is a row in its own table and touches `class_occurrences` not at all.

The database backs this up, though **not in the way it first appears**. `occ_staffing_matches_instructor` from migration 047 forbids the pair, but the constraint never fires: `tg_derive_staffing()` from the same migration runs first and *silently rewrites* `staffing` to agree with `instructor_id`. So `update class_occurrences set staffing = 'open'` on an assigned class does not error — it succeeds, and leaves the row `assigned`. The state Decision 18 depends on is genuinely unreachable, but the mechanism is coercion rather than refusal, and the difference matters to anyone reading the constraint and concluding a stray write would be caught. It would not be caught. It would be corrected, quietly, and the only way to release a class is to clear the instructor deliberately.

**This overturns one edge of Decision 17 rather than extending it, and the two cannot both stand.** Decision 17 said an approved instructor who withdraws returns the class to `open`, loudly — and `withdraw_from_shift()` implemented exactly that: unconditional self-release, clearing `instructor_id` with nobody's approval. A rule saying "no self-release, however urgent" with a button next to it that releases the class is decorative. Withdrawing from an assigned class therefore now **raises a cover request**: the studio still hears immediately and still gets the booked count, and a person decides. `scheduling_test.sql` asserted the old behaviour and now asserts its inverse, because what it used to prove is precisely what must no longer happen.

Withdrawing a **pending application** is untouched. Nobody is counting on you before you have been approved, and taking your name off a list you put it on is not releasing a class.

On approval staff choose one of two things, and both are Decision 17's machinery rather than a new system:

- **Assign someone directly** — `move_occurrence()` with a new instructor, which is already the only thing that moves a class and already carries the exclusion constraints and the availability warning.
- **Publish it as an open shift** — clear the instructor, `staffing = 'open'`, and it appears in the shifts list for instructors to apply for. From there it is `apply_for_shift` and `approve_shift_application`, unchanged.

**Approval is the risk, because approval is required.** A request nobody sees is a class nobody teaches. So: every owner and manager is notified the moment it arrives; it sits at the top of the staff app until it is answered; and **if the class starts within `cover_escalation_hours` and the request is still unanswered, it escalates** — the notification repeats, the banner changes its language, and it becomes the loudest item in the Morning Brief, ranked above the unstaffed class that Decision 17 put above a failed card. An unanswered cover request four hours out is the same emergency as an unstaffed class, arriving earlier and still fixable.

**What members are told is Decision 2, unchanged.** A substitution announced after the cancellation cutoff has passed grants a penalty-free cancellation under `sub_late_free_cancel`. Decision 18 does not restate that rule; it finally *calls* it — `queue_substitution()` has existed since migration 030 with no caller, so changing a class's instructor has until now told the booked members nothing at all.

### Being given a class is itself news

**An instructor assigned to a class is told.** Nothing in the product did this: `move_occurrence()` wrote an audit log and sent no one anything, and an instructor found out by looking. Assignment, cover requested, cover approved, cover declined, and cover picked up by somebody else all queue through the existing `queue_` functions.

**Push is not built and this decision does not pretend otherwise.** `push_subscriptions` has existed since migration 001 with nothing writing it, there is no service worker subscription, no VAPID keys and no transport — and `send_due_notifications()` claims every scheduled row regardless of channel, so a queued push row would be posted to Resend and delivered as an email. The worker is now scoped to `channel = 'email'` so that cannot happen. Escalation is therefore email plus two in-app surfaces that a working studio cannot miss. **Gap, stated rather than implied:** same-day cover on a phone that is not open wants push, and push needs a subscription table write path, a service worker and a second `send_via_*`.

**Reading someone's availability is a permission, not a convenience.** The three functions that read it are `SECURITY DEFINER`, so the grant to `authenticated` is the whole of their access control unless they check for themselves — and they did not. An ordinary member of an unrelated studio could read any instructor's full weekly pattern by id while the table's own policy correctly returned nothing. Migration 056 applies the write path's rule to the reads: manager-up of that instructor's studio, or the instructor themselves. An id that does not exist is refused identically, so the error cannot be used to enumerate instructors.

**Where:** Business Rules §3.3 and §5; Data Model §5; Permissions §4 and §6; migrations 053, 054, 055 and 056. **Status:** settled. **Extends:** Decisions 9 and 17. **Reuses:** Decision 2 for members, Decision 17 for open shifts.


---

## 75 (l) — Instructor pay follows the term sheet (amendment, recorded 25 Nov 2026)

Pay basis: heads = the greater of (booked at the cut-off) and (seats used: checked in, no-show, late cancel inside the cut-off, and anyone added after the cut-off who takes the class, including walk-ins). Not heads: on-time cancels, moved bookings, unpaid holds or provisional free seats released by the system. Rates (Reform's rate card): 1 or 2 heads ₱900, 3 ₱975, 4 ₱1,050, 5 ₱1,125, full house (heads reach capacity) ₱1,400 TOTAL (a fixed total, not a bonus on top). Did not run: core class with nobody booked at the cut-off ₱400 holding fee; flex class under its minimum at the flex cut-off ₱0; flex class that confirmed and then lost every booking and did not run ₱0. A core class that confirmed keeps its pay at the cut-off count even if everyone cancels late. Studio cancellation (brownout, broken machine, studio booking error): core ₱900 base, flex ₱0. Typhoon or government suspension (force majeure, closure) ₱0. Instructor no-show: held and never released, ₱0. Privates ₱1,000 / ₱1,400 / ₱1,600. Conversion bonus ₱500 (first-ever class taught by the coach, pack or membership within 30 days). Supersedes 75(j) where they differ. Pay lines from 9 to 15 Nov are not recalculated.

**Source:** docs/RPC_INSTRUCTOR_TERM_SHEET_2026.md (the pay sections of the RPC Studio Instructor Term Sheet 2026) plus Deanna's decisions of 24 Nov. **Where the term sheet reads differently:** it pays "your full base rate" when the studio cancels, without splitting core from flex; this amendment pays flex ₱0. **Status:** settled, to build in Step 13a. **Amends:** Decision 75 (j), Decision 22. Deanna, 24 Nov 2026.

Differs from the term sheet by Deanna's decision of 24 Nov; the term sheet is to be updated.

---

## 31 (a) — Conversion bonus paid at month-end only (amendment, recorded 25 Nov 2026)

Class pay settles on the 15th and the last day of the month as now. A conversion bonus line is always placed in the period that ends on the last day of the month in which it is earned (a bonus earned 1 to 15 goes to that month's 16-to-month-end period).

**Where the term sheet reads differently:** it says pay is made "every two weeks, on the Friday after the period closes"; the studio's settle dates (the 15th and the last day of the month, Decision 31) stand. **Status:** settled, to build in Step 13a. **Amends:** Decision 31, Decision 22 (conversion bonus). Deanna, 24 Nov 2026.

Differs from the term sheet by Deanna's decision of 24 Nov; the term sheet is to be updated.

---

## 21 (f) — A flex class's state follows its live bookings (amendment, recorded 25 Nov 2026)

(1) Before the flex cut-off, the reached-minimum latch clears the moment paid seats drop below the minimum; the chip returns to "Needs n more to run". (2) At the flex cut-off the decision uses the live paid count, never a stale latch. (3) After the cut-off, a confirmed flex class whose live bookings all drop to zero is cancelled at once with cause unmet minimum (no bookings left): chip gone on member, staff, instructor and public surfaces, coach told through the day's digest or one notice, pay ₱0 under 75(l); late cancellers keep their late-cancel consequence. A flex class with at least one live booking still runs. (4) An always-runs class is committed at its start: the pending-decision selector includes always-runs classes whose decision time is their start, so its pay line is written.

**Context.** On 24 Nov a flex class at Reform read "Confirmed" with nobody booked after both members cancelled after the cut-off, and every always-runs class since opening had no pay line because the selector only looked at classes that had not started. Both were fixed by authorised one-off writes. **Status:** settled, to build in Step 13a. **Amends:** Decision 21, Decision 21 (e), Decision 22. Deanna, 24 Nov 2026.

---

## 35 (b) — Mark no-show from the roster (amendment, recorded 25 Nov 2026)

Each roster row that is booked and not checked in shows "Mark no-show" once the class has started. The class's coach and desk-up staff may use it until attendance is finalised; after finalisation, manager-up with a reason. It does exactly what the finalisation sweep does for that booking: status no_show, class or credit used, free first class used, reservation fee kept, desk-pay strike under 73(c) where it applies; the seat stays a head under 75(l). Mark attended reverses a mistaken no-show. Audit booking.marked_no_show, Journey row "Marked no-show by {first name}". No email to the member.

**Status:** settled, to build in Step 13a. **Amends:** Decision 35, Decision 35 (a). **Reuses:** Decision 73 (c), Decision 103, Decision 75 (l). Deanna, 24 Nov 2026.

---

## 116 (d) — Private sessions sold under My plan, per session type (amendment, recorded 26 Nov 2026)

A private pack is tied to one session type: membership_plans.private_session_type_id, required when private_pack is true. A pack of 1 is how a single Solo, Duo or Trio is sold in advance. Account → Plans gains a "Private sessions" section grouped by type, each plan showing credits, validity and price from the plan row, bought through the existing checkout or without an account (Decision 118); promotions (Decision 117) and discount codes (Decision 120) apply. Credits are per type: a Duo credit books a Duo, never a Solo. The private pay step reads "Use 1 of your {n} {type} sessions" when the member holds a credit of that type. Refunds, moves and studio cancellations return the credit to the same pack. Reform's existing 5 and 10 session packs are set to Solo. The studio creates single-session plans itself (Reform: Solo, Duo, Trio, 30 days validity, its own prices). Copy under the section: "Book your session from the Book tab after buying." Groups and labels use the studio's session type names (Reform: Private 1:1, Duo, Trio).

**Status:** settled, to build in Step 13. **Amends:** Decision 116. Deanna, 26 Nov 2026.

---

## 80 (f) — Every email on the Templates page, clean plain text, paired tokens (amendment, recorded 26 Nov 2026)

(1) Every notification template is listed on the Templates page with a plain title, audience and when it is sent, grouped as today; no template is reachable only by a one-off. (2) The editor saves the composer's plain-text rendering (renderBody().text) alongside body_html, and render_email uses it for the text part, so cards read as prose and buttons as "Label: link" lines; existing overrides are re-rendered once to fill the text column. (3) Paired tokens: when a payload carries both {x_line} and {x_html}, the HTML part uses x_html and the text part uses x_line whichever one the template names, so a button can never drop out of one part.

**Status:** settled, to build in Step 13. **Amends:** Decision 80. Deanna, 26 Nov 2026.

---

## 103 (l) — Staff bookings use the member's reservation credit (amendment, recorded 26 Nov 2026)

When staff book a free first class for a member whose unused reservation credit covers the fee and who is not fee-waived, the booking takes the credit-covered path automatically: confirmed seat, no due row, no nudge or last call, chip "Credit covers". The staff sheet says "Their {fee} credit covers the reservation" in place of the Due or Waive choice. Found 23 Nov: four 11:00 classes were created and cancelled overnight because each staff rebooking made a new fee-due seat that the cut-off released.

**Status:** settled, to build in Step 13. **Amends:** Decision 103. Deanna, 26 Nov 2026.

---

## 97 (b) — Test accounts (amendment, recorded 26 Nov 2026)

members.is_test_account (manager-up switch on the member profile, "Test account", audited). A test account is excluded from campaigns, the convert, keep and retention sequences, rescue emails (Decision 119) and any catch-up send or backfill, from audience counts, members export, growth and dashboard member counts, and from the daily check's member items. Transactional emails for its own bookings and purchases still send so the owner can test flows. Reform: Deanna's accounts drewdeanna15@gmail.com, deannasallao15@gmail.com, deanna@dsvdigital.com and any @example.com member are marked by the migration.

**Status:** settled, to build in Step 13. **Amends:** Decision 97. Deanna, 26 Nov 2026.

---

## 119 (a) — Private sessions get a rescue email; full class subject (amendment, recorded 26 Nov 2026)

A private session checkout that expires, is abandoned or fails gets the plan-style rescue with "Finish my booking" to the private booking page for that session type (same skip rules). The reservation rescue's full-or-past version uses the subject "Your free class is still waiting, {first_name}".

**Status:** settled, to build in Step 13. **Amends:** Decision 119. Deanna, 26 Nov 2026.

---

## 95 (c) — Rescue labels match the chips (amendment, recorded 26 Nov 2026)

The rescue list labels read "Needs 1 more to run" and "Needs 2 more to run", matching 22(f).

**Status:** settled, to build in Step 13. **Amends:** Decision 95. Deanna, 26 Nov 2026.

---

## 93 (d) — Five more schedule post styles (amendment, recorded 27 Nov 2026)

Five styles join Guest Check, The Times, Invitation and Lock screen on Marketing → Schedule posts and on the instructor Posts page, each in Square (1080x1080) and Story (1080x1920), drawn to the approved designs in docs/post-design/v5:

1. **Notes:** a phone-notes card on soft blobs, a checkmark per class. Week and Day.
2. **Receipt:** a printer receipt coming out of a slot on a pink field with bow and sparkle doodles; day in accent, class and coach, time on the right; item count and barcode; "SEE YOU AT THE REFORMER". Week and Day.
3. **Day planner:** a week strip with the day circled, then a timeline of that day's classes with a round icon per format, time and coach, and the tier chip (Always runs / Needs {n} to run / Needs {n} more to run); in Story a closing row "book by {flex_cutoff} the night before". Day only.
4. **Y2K desktop:** retro windows (THIS_WEEK.EXE list, today's date, reminders "always runs / needs {flex_min} by {flex_cutoff} / grip socks on / book on the app", note 2 self). Week and Day.
5. **Coach diary:** only when a coach is chosen. The coach's photo (avatar_url) runs down the left in Square and across the top half in Story, always anchored to the top so the face is never cut, cover-fit. A diary page with "teaching this week", "Coach {First}'s week" (accent italic name), one section per day with a handwritten "dear diary" line and the classes. Week and Day. With no photo it falls back to the pink panel.

Every style:

- The studio's Brand kit logo on every post and every part (Notes top left of the card, Receipt top of the paper, Day planner top right, Y2K inside the date window, Coach diary bottom right of the page). When no logo is uploaded, the studio name in the display serif.
- Show spots left adds a pill at the right of each class row ("{n} spots left", "1 spot left", solid "Full"), and nothing when unticked (no empty gap).
- Core classes only, the coach picker, Download, Copy caption and Share work as for the existing styles. Long weeks split into parts with "Part {n} of {parts}" by the existing fit-then-split.
- Colours come from the Brand kit (field, paper, ink, accent, muted). Fonts are the kit display serif and body plus the vendored Space Mono, Nothing You Could Do and VT323 (Y2K only).
- Month mode is not offered for these five (the Month grid stays on the existing styles).
- No emoji glyphs in the drawn posts except where the design uses them as decoration, rendered as inline SVG so they draw the same on every phone.

**Status:** settled, to build. **Amends:** Decision 93. Deanna, 27 Nov 2026.

---

## 103 (m) — A settled free first class counts and is never released (amendment, recorded 28 Nov 2026)

A free first class whose reservation fee is settled (paid, covered by reservation credit, waived for the member or the booking, or marked pays at the studio, 103 (n)) is confirmed on booking and is never released by the free_first_confirm_at rule. It counts toward a flex class's minimum, the member and staff chips (22 (e), 22 (f)), the flex latch, 21 (f) and the cut-off decision exactly like a paid class seat, and the coach is paid for it as a head under 75 (l). A free first seat whose fee is still unpaid at its deadline is released as today and does not count.

Found 27 Nov: Kai's Sat 28 Nov 07:00 and 08:00 had two first-timers each with ₱500 paid; the confirm-at-3 rule released all four at the Fri 20:00 cut-off and both classes were cancelled.

**Status:** settled, to build in Step 14. **Amends:** Decisions 103, 30, 21, 22 and 75. Deanna, 28 Nov 2026.

---

## 103 (n) — Pays at the studio (amendment, recorded 28 Nov 2026)

Staff only (owner, manager, front desk; members never see it). When a free first class has the reservation fee due, staff may choose "Pays at the studio" beside Due online and Waive, on the staff booking sheet and on the roster row. The seat is confirmed and settled for 103 (m) at once; no due, nudge, last call or release; the roster chip reads "Pay {fee} at studio".

The coach or desk taps "Paid at studio" to record the fee as a payment (method and optional reference, Record a payment rules), after which it behaves as a paid fee: credited back as studio credit on check-in, kept on a no-show or late cancel. If the member attends or no-shows without the fee recorded, the daily check lists "Reservation fee to collect at the studio: {member}, {class}". Audit reservation.pay_at_studio and reservation.paid_at_studio.

**Status:** settled, to build in Step 14. **Amends:** Decision 103 (k). Deanna, 28 Nov 2026.

---

## 103 (o) — Check-in returns credit for a credit-covered seat (amendment, recorded 28 Nov 2026)

When a free first class held by reservation credit (reservation_credit_covered) is checked in or marked attended, the reservation credit comes back to the member as studio credit exactly as a paid fee does, with free_reservation_credited; on a no-show or late cancel it is kept.

Found 28 Nov: Juliana Rebong, Paula Francisco and Trissa attended covered seats and lost ₱500 (returned by hand 28 Nov).

**Status:** settled, to build in Step 14. **Amends:** Decision 103 (g). Deanna, 28 Nov 2026.

---

## 21 (g) — Run a cancelled class anyway (amendment, recorded 28 Nov 2026)

A manager may bring back a class cancelled at its cut-off (unmet minimum) until it starts: "Run it anyway" on the class sheet and Flex pending. It:

- restores the class (scheduled, visible);
- restores every booking that cancellation released or cancelled with its free first class, fee payment, credit cover or waiver exactly as before, reversing any credit, free-class or fee return the cancellation wrote (no double credit, no new charge);
- pins the class to run for that date only, keeps the coach, and pays under 75 (l);
- queues one email to each restored member (subject "You're still on for {class_name}, {first_name}", body "Hi {first_name},\n\nSorry for the mix-up. Your {class_name} on {when} with Coach {instructor_first_name} is on, and your spot is confirmed.\n\nSee you at the reformer!🎀\n\nRPC Studio") and one notice to the coach, and refreshes the coach's digest.

Not offered for classes cancelled by the studio, a closure or force majeure. Audit occurrence.restored.

**Status:** settled, to build in Step 14. **Amends:** Decision 21. Deanna, 28 Nov 2026.

---

## 108 (d) — Daily check watchdog for first-timers (amendment, recorded 28 Nov 2026)

New daily check items: "Flex class cancelled at the cut-off with first-timers whose fee was settled: {class}" and "Reservation fee to collect at the studio: {member}, {class}" (103 (n)).

**Status:** settled, to build in Step 14. **Amends:** Decision 108. Deanna, 28 Nov 2026.

---

## 103 (p) — Members never choose to pay at the studio (amendment, recorded 28 Nov 2026)

`studio_settings.desk_pay_mode` gains a third value, staff_only: "Staff only. Members pay online. Front desk and up can still mark a booking to pay at the studio." Under staff_only:

- members see no "Pay at the desk" at checkout and no "Pay at the studio" on a held seat;
- member_bootstrap returns desk_pay_available false;
- the database refuses every member path that leaves a seat confirmed and unpaid (choose_pay_at_desk called by the member themselves, the member book_class unpaid drop-in) with "Pay online to book this class.";
- the online checkout hold is unchanged;
- the staff paths are unchanged: staff_book_member, the roster, choose_pay_at_desk by front desk and up, and 103 (n) Pays at the studio;
- the /buy fallback "Online payment isn't set up yet. Pay at the studio." reads "Online payment isn't set up yet. Message the studio to buy."

Existing unpaid member desk bookings are left as they are. The default for new studios stays earned. Deanna sets Reform to Staff only in Settings → Booking after the deploy.

**Status:** settled, to build in Step 14b. **Amends:** Decisions 73 (c) and 103 (n). Deanna, 28 Nov 2026.

---

## 21 (h) — Switching a class to Flex after its flex cut-off (amendment, recorded 28 Nov 2026)

If the class is under the flex minimum, the switch first shows "This class has {n} booked and its cut-off has passed. Switching to Flex cancels it now and pays the coach ₱0." with the buttons "Keep as core" (the default) and "Switch and cancel". At or above the minimum, it switches with no warning. The database refuses a silent switch: setting the day tier to flex after the cut-off and under the minimum requires p_confirm_cancel true.

Found 28 Nov: Reform's Sat 28 Nov 17:00 and 20:00 were switched to Flex at 02:43, after the Fri 20:00 cut-off, and the 02:45 sweep cancelled both (restored by hand as core).

**Status:** settled, to build in Step 14b. **Amends:** Decisions 21 (e) and 22. Deanna, 28 Nov 2026.

---

## 22 (g) — The public schedule updates at once (amendment, recorded 28 Nov 2026)

public_schedule_cache is cleared for the studio on any tier change, cancellation, Run it anyway, move, coach change, visibility change, capacity change or new occurrence, so the Webflow embed and the website never show a stale chip.

Found 28 Nov: the embed showed "Always runs" on two classes switched to Flex 25 seconds after its cache was built.

**Status:** settled, to build in Step 14b. **Amends:** Decision 22 (c) and the public_schedule cache (migration 147). Deanna, 28 Nov 2026.

---

## 22 (h) — Class chips that make booking feel worth it (amendment, recorded 28 Nov 2026)

Member-facing class chips are short, lightly animated, and make booking feel worth it. They keep today's size, shape and position; only the words, the colours and a small animation on the chip itself change. This replaces the 22 Nov 2026 wording under 22 (f).

**Standing rule.** The member app and the Webflow embed always match. Any change to what members see on a class (chip words, colours, animation, tier, spots) ships to both in the same build.

**Words and colours.**
- Core class (guarantees on): "Always runs", hot pink. A 1.5px border in the studio accent (Reform #F0127A), with text in a deeper shade that passes contrast on the soft accent fill (about #C80F66 on #FDE9F1), so it never looks greyed out.
- Flex, nobody booked yet: "Spots open", grey, as the current neutral chip. A booked count of 0 is never shown.
- Flex, booked but under the minimum: "{n} more to go", warm orange fill with dark orange text, where n is the minimum minus booked.
- Flex, minimum reached or committed: "✓ Class confirmed", green, shortening to "✓ Confirmed" only where the full text cannot fit.
- Any running class with 2 or fewer reformers left: "{n} left", or "Last spot" when 1, black fill with white text. This replaces the tier chip when it applies. Full stays as today.

**Animations.** CSS only, using transform, opacity and box-shadow only, with no layout shift and no JavaScript timers.
- Always runs: a soft accent glow that breathes (box-shadow from 0 to 4px at about 18% accent, 2.6s ease-in-out, infinite), plus a light white shimmer sweeping across the chip about every 3.2s.
- {n} more to go: a small orange live dot (6px, #EA580C) before the text, with a ping ring (scale 1 to 2.6, fading out, 1.6s, infinite).
- {n} left and Last spot: the same live dot in the accent pink.
- Class confirmed: a one-time pop-in (scale 0.6 to 1 with a slight overshoot, 0.5s) when the row first renders. No loop.
- Spots open: no animation.
- One animation per row. When "{n} left" applies, it replaces the tier chip and its animation.
- prefers-reduced-motion: reduce turns every chip animation off.

**Where.** The member app (Book list, week view, class page header, free class picker) and the Webflow embed (public_schedule chip text and spots, and the embed's own CSS with the same colours and animations) get identical words, colours and animations. The post templates use the same words without animation. Staff screens are unchanged. lib/flex-state.mjs is the one source for the labels and is used by both the app and public_schedule; lib/flex-rescue.mjs matches the new "{n} more to go" text.

**Status:** settled, to build in Step 14e. **Amends:** Decisions 22 (f), 22 (d), 30 (f) and 95 (b). Deanna, 28 Nov 2026.

---

## 111 (b) — A ₱0 refund is a cancellation, not a refund (amendment, recorded 28 Nov 2026)

When the studio cancels a class and the member gets no money back (a credit, class or free class returned), they get the class-cancelled email stating what came back, never payment_refunded with ₱0. The payment_refunded email fires only when money moves.

**Status:** settled, to build in Step 14b. **Amends:** Decision 111. Deanna, 28 Nov 2026.

---

## 97 (c) — Member health excludes test accounts (amendment, recorded 28 Nov 2026)

The 97 (b) test accounts are left out of the member health counts, the at-risk lists, the growth figures and the dashboard, the same as Sales.

**Status:** settled, to build in Step 14b. **Amends:** Decisions 97 (b) and 14. Deanna, 28 Nov 2026.

---

## 24 (a) — A plan can be capped by the number ever sold (amendment, recorded 28 Nov 2026)

A plan can have a "Maximum sold" number; blank means no cap. The count is every sale of the plan ever (active, trialing, paused and ended), with refunded sales excluded. It is separate from 24's seat cap, which counts live holders only.

- At the cap, the plan shows "Sold out" on Plans, /buy, /buy/{plan} and the staff sell sheet.
- Every purchase path refuses it with "This plan is sold out." (xendit_begin_purchase, plan_buy_begin, sell_plan_at_desk and a code checkout).
- A pending checkout holds a place for its life.
- Staff can raise the cap.

Founding Unlimited's cap is 20 (1 sold to date, 28 Nov).

**Status:** settled, to build in Step 14b. **Amends:** Decision 24. Deanna, 28 Nov 2026.

---

## 88 (d) — Checkout offers every option that books this class (amendment, recorded 28 Nov 2026)

A member with no plan, pack or credit for a class taps Book and lands on checkout. Checkout offers everything they can buy that books this class, in this order:

- the drop-in (single class) first, and preselected;
- then the intro offer when the member is eligible;
- then class packs;
- then memberships.

Sale prices and codes work as today. Drop-ins stay on sale online (Deanna confirmed, 28 Nov).

Private packs (116 (d): 1:1, Duo, Trio) never show at a group-class checkout, because they only book private sessions. Barkada (group) plans stay off checkout too. Below the list, a link "See all plans" opens My plan, where Barkada and private packs are sold.

The database refuses a private pack as payment for a group class at checkout ("That pack is for private sessions. Choose another option."), and a private pack bought anywhere never settles a held group-class seat.

Today (STEP 0, 28 Nov): Reform's group-class checkout lists Single Drop-in, Intro Offer, 10-Class Pack, 5-Class Pack, then all five private packs, then Founding Unlimited and 8 Classes Monthly. Nobody has bought a private pack anywhere at Reform.

**Status:** settled, to build in Step 14c. **Amends:** Decision 88 slice A, 116 (d). Deanna, 28 Nov 2026.

## 88 (e) — No seat without payment (amendment, recorded 28 Nov 2026)

A seat taken through the online checkout is held only while that checkout is open.

- **The hold.** The seat is held as a payment hold that lasts 30 minutes. The Xendit session is set to expire at the same instant (the 103 (e) rule).
- **While held:**
  - the member sees "Holding your spot" with Pay now, which goes back to the checkout, and beside it the time the hold ends, "Held until {time}", in studio time and the studio's clock format;
  - the hold takes a place for capacity;
  - it does not count toward the flex minimum, the flex chips or coach pay heads.
- **When the payment succeeds,** the seat is confirmed. The plan bought settles it, as today.
- **When the checkout expires, fails or is abandoned,** the seat is released automatically:
  - nothing is owed;
  - no late cancel, no infraction and no desk-pay strike is recorded;
  - the waitlist is offered the seat;
  - the 119 checkout rescue email still applies.
- **One hold at a time.** A member cannot hold more than one unpaid online seat at a time. A second checkout while one is open reads "Finish paying for your held class first, or cancel the hold."
- **Unchanged:** staff bookings (staff_book_member, the roster, 103 (n) Pays at the studio) and the free first class reservation hold (103 (e)).

Today (STEP 0, 28 Nov):

- At a studio without Stripe (Reform), the checkout seat is a confirmed, unpaid drop-in. It already takes no part in the flex minimum, the chips or the pay heads.
- It lasts until the class. When the Xendit checkout expires or fails, only the purchase fails: the seat stays, and a no-show on it is a desk-pay strike.
- No Reform member booking since 9 Nov is still booked with no payment and no live checkout. The 13 drop-ins since then are 12 cancelled and Mikey's no-show. Existing unpaid member bookings are left as they are.

**Status:** settled, to build in Step 14c. **Amends:** Decision 88 slice A, 103 (p). Deanna, 28 Nov 2026.

---

## 88 (f) — Book from the class list goes to checkout (amendment, recorded 28 Nov 2026)

On the Book list (the day rows and the week view), a class a member is not covered for, and cannot pay for at the desk, opens the checkout from Book, exactly as the class page does.

- **Not covered** means no plan, pack or credit that books this class. It is checked with the same member_covers_occurrence the class page uses, in one batched read for the visible rows, never one call per row.
- **Cannot pay at the desk** means any of:
  - the studio's desk_pay_mode is staff_only;
  - the member is desk-pay blocked;
  - the member already holds their max_unpaid_bookings.
- **Then** Book is a link to /checkout/{occurrence}, the same route as the class page's bookRoute.
- **If book_class still refuses** with pay_online, desk_pay_blocked or pay_first, the row shows that sentence with a "Pay online" link to the same checkout. Never a dead end.
- **Unchanged:**
  - a covered member books in one tap, as today;
  - the free first class "Book free" path;
  - under earned with desk pay available, the list behaves as today.

**Status:** settled, to build in Step 14c2. **Amends:** Decision 88 (d), 88 (e), 103 (p). Deanna, 28 Nov 2026.

---

## 123 — The public schedule never fails for a visitor (recorded 30 Nov 2026)

A visitor on the studio's website always gets a timetable. A cold build never happens on a visitor's request, a failed fetch shows the last good copy, and the gate and an alarm catch a slow schedule before members do.

- **1. Warm cache.**
  - A scheduled job rebuilds public_schedule_cache for every active studio every 4 minutes, before the 5-minute expiry. It runs as the owner (pg_cron, no anon time limit), so a visitor is served a ready copy and never triggers a cold build.
  - The cache is keyed on (slug, days). The job rebuilds the entry the embed reads, which is days left at its default. Any other days value a caller asks for is built on demand, as today.
  - A change that clears the cache under 22 (g) no longer leaves it empty for the next visitor. The 22 (g) triggers keep clearing the studio's rows and also mark the studio for a rebuild. A second job rebuilds every marked studio every 10 seconds (pg_cron 1.6 takes a seconds schedule). Rebuilding inside the trigger itself is ruled out: a cold build is about 0.3 s, and the nightly generator and bulk edits fire those triggers hundreds of times.
  - The 22 (g) rule is unchanged: a visitor never sees a stale chip. At worst, in the 10 seconds after a change, a visitor's request builds the copy itself.
- **2. Embed fallback.**
  - If the fetch fails or times out (3 s), the embed retries once after about 1.5 s.
  - If that fails too, it shows the last schedule it loaded successfully on that device: localStorage, keyed by studio slug, stored with the date it was loaded, with try/catch around every read and write. It shows a small line, "Showing the latest schedule. Refreshing…", and keeps retrying quietly every 30 seconds. When a retry succeeds, the line goes and the fresh schedule replaces the saved one.
  - "Could not load the schedule" shows only when there is no saved copy at all.
  - The retry and fallback logic is one small pure module, node-tested, used by the embed. The member app does not read public_schedule (its timetable reads class_occurrences under RLS), so nothing changes there.
- **3. Performance suite in run-suites.**
  - A suite seeds a realistic studio: about 60 days, 10 to 16 classes a day, bookings, a mix of flex and core, and private and hidden classes. It sets role anon and statement_timeout 3 s, exactly as hosted (anon 3 s, authenticated 8 s, read 30 Nov), and calls public_schedule cold. It must take under 1.0 s.
  - It counts calls to the per-class helpers (occurrence_flex_state_run and the like) and requires at most one call per class.
  - As authenticated, under hosted's authenticated timeout, it times member_bootstrap, schedule_range for a week, the member Book list reads and member_live_plans (Decision 122). Each must take under 1.5 s.
  - Any regression fails the gate.
- **4. Live check in every gate.**
  - After db push and the app push, the gate clears the public_schedule cache for reformcollective (by slug; the cache has no studio_id) and calls the endpoint cold as anon with the publishable key. It needs HTTP 200 in under 1.5 s, twice. If either fails, STOP and report.
  - It is one script, scripts/live-check.sh, named in the standard gate.
- **5. Alarm.**
  - Every 15 minutes a job calls public_schedule for every active studio the way a visitor does: over HTTP, with the publishable key only, through pg_net, then reads the responses on its next pass.
  - On an error, or over 2 s, the studio's earliest active owner gets one email (template public_schedule_alert). It sends at most once an hour while the schedule keeps failing.
  - When it recovers, the owner gets one "back to normal" email (template public_schedule_recovered).
  - The publishable key sits in notification_config. It is public by design and is not a secret.

Today (STEP 0, 30 Nov):

- Hosted timeouts: anon 3 s, authenticated 8 s, authenticator 8 s. pg_cron 1.6.4 and pg_net 0.20.4 are installed, with 39 jobs and none touching public_schedule.
- The cache is (slug, days, payload, computed_at). public_schedule serves a copy younger than 5 minutes, otherwise builds and upserts. Only a visitor's request ever builds it. 22 (g) triggers on class_occurrences, class_series and studio_settings delete the studio's rows.
- reformcollective, anon over HTTP: cold 1.63 s, 0.98 s and 0.78 s; warm 0.88 s, 0.49 s and 0.60 s. Server side as anon: cold 314 to 341 ms, warm 1 ms. The rest is network and PostgREST. 419 scheduled classes in the next 30 days.
- The other anon functions were called cold, over HTTP, with refusing or read-only inputs: 0.23 to 0.42 s each. gift_card_begin, plan_buy_begin and the two Stripe webhooks were not called, because a refusal can still write a rate-limit row.
- Correction to Step 14g: its live check cleared the cache with `where studio_id = …`, which errors (the column does not exist) and was silenced, so those two calls were not certainly cold. The cold figures above replace them.

**Status:** settled, to build in Step 15. **Amends:** Decision 22 (g), the public_schedule cache (migration 147), the standard gate. **Reuses:** hotfix 20260833820000. Deanna, 30 Nov 2026.

---

## 124 — Members change, cancel or freeze a recurring membership themselves (recorded 30 Nov 2026)

A member on a recurring plan can switch to another plan, stop at the end of the period, or freeze, from My plan, without asking the studio. Renewals stay by hand (Decision 66). Nothing here charges automatically.

- **Scope.**
  - This applies only to a recurring plan paid each period. At Reform: Founding Unlimited, 8 Classes Monthly, Unlimited Monthly and any other recurring plan.
  - It never applies to drop-ins, class packs, intro offers or trials, private packs, Barkada (group) plans, or a complimentary membership (Decision 61). Those never show the button or the freeze.
- **Two flags, not auto_renew.**
  - auto_renew is false on every membership bought online (Decision 66), so it cannot mean "the member asked to stop". Today My plan reads it that way: Maxine, who asked for nothing, sees "Renews 25 Dec, and then stops, as you asked".
  - A cancel is its own column, memberships.cancel_at_period_end, with cancel_reason and cancel_requested_at. A switch is memberships.switch_to_plan_id.
  - My plan's "and then stops, as you asked" now keys on cancel_at_period_end, so the wrong line goes away for Maxine.
- **1. My plan.** The recurring plan's card in the Decision 122 breakdown ends with a "Change or cancel plan" button and the line "Switch to another plan, or stop at the end of this {period}."
- **2. What would you like to do?**
  - A sheet with two choices:
    - "Switch to another plan": starts when this period ends, no double charge.
    - "Cancel my plan": keep booking until {renews_on}, then it stops.
  - Optional reason chips: Too pricey, Not coming enough, Schedule doesn't fit, Moving or travelling, Injury or rest, Other.
  - "Never mind, keep my plan".
- **3. Rescue offer.** It is shown once per membership (the mockup's "once per member" note is superseded by this line), before a cancel goes through. Which offer a plan makes is a plan setting, membership_plans.rescue_offer, either freeze or free_class:
  - freeze ("offer freeze instead"):
    - "Need a break? Freeze instead". It keeps the founding place and price.
    - When the plan has a 24 (a) sold cap, it adds: "Founding places don't come back. Only {cap} will ever be sold. If you cancel, you can't rejoin at the founding price."
    - Buttons: Freeze my membership, Show me other plans, No thanks, cancel anyway. No free class.
    - The migration sets Founding Unlimited to freeze.
  - free_class (the default):
    - "Stay and get a free class on us". It adds +1 class to the next period, given when they renew (Decision 3 resets credits, so the +1 lands after the reset).
    - Buttons: Keep my plan + free class, Show me other plans, No thanks, cancel anyway.
    - An unlimited plan has nothing to add a class to, so on an unlimited plan free_class is not offered and the freeze offer shows instead.
  - A plan that does not allow freezing (freeze_allowed false) and is unlimited shows no rescue, only the cancel.
- **4. Member freeze (recurring only).**
  - It starts tomorrow, or on a start date within the next 14 days, with a return date picked on a calendar.
  - Limits:
    - At most the plan's max_freeze_days per freeze (Founding Unlimited 60; blank means 60).
    - Once every 6 months per membership, counted from the last freeze start.
    - The plan must allow freezing.
  - A "How you'll be charged" box shows: "Nothing is charged while you're frozen. You have {n} paid days left. They pause on {start} and pick up again on {return}. Your renewal moves from {old} to {new}. You'll renew at {price} then." {n} is the days from the start to renews_on, and {new} is renews_on plus the freeze length. The text is built in one node-tested pure helper.
  - The freeze moves current_period_end and renews_on together. The staff unfreeze moves renews_on and expires_on but not current_period_end, which is what the sweep and the renewal read. The member path keeps the two in step.
  - At the start, classes booked inside the freeze are cancelled on time with the credit back, through cancel_booking with free_cancel_until set, never as a late cancel.
  - A frozen membership keeps its 24 seat and its price (the seat count already includes frozen holders). It never counts again toward a 24 (a) sold cap. In the Decision 122 breakdown it reads "Frozen until {return}".
  - My plan while frozen shows:
    - "Frozen until {return}. You can book classes from {return}."
    - The next renewal and its price.
    - "Change my return date", within the same limits.
    - "Come back early, unfreeze now". The renewal moves back by the days not used, so it lands where the days actually frozen put it.
  - A freeze that is scheduled to start, but has not started, can be called off from My plan.
  - The return date ends the freeze by itself. A daily sweep unfreezes any member freeze whose return date has come. Today a staff freeze stays frozen forever after its end date: the past-due sweep only reads active memberships.
  - An email, freeze_ending_soon, goes 3 days before the return date.
  - While frozen, the renew prompt is hidden. A renewal paid on a frozen membership would make a second membership, because the webhook only extends one that is active or past due.
- **5. Switch plan.**
  - The plan list is the 88 (d) checkout list of recurring plans and packs, with sale prices and codes. It reads "Your new plan starts {renews_on}, when {plan} ends. You pay for it then."
  - A pending switch makes the renew prompt and renewal checkout offer the new plan, and the old plan does not renew.
  - Paying for the new plan starts it on the old plan's end date, and the old plan ends then. It is never charged twice and never overlaps.
  - The switch can be undone before that date.
- **6. Cancel.**
  - "Your plan stops on {renews_on}. Keep booking until then. You won't be asked to renew, and nothing else is charged." Undo is offered before that date.
  - My plan shows "Ends {date}, as you asked." with "Keep my plan".
  - After a cancel there is no membership_expiring reminder and no renew prompt.
  - On {renews_on} the sweep ends it (status cancelled, a membership_events row, the reason kept). Classes booked after that date are cancelled on time with the credit back.
- **7. Studio side.**
  - Each cancel, switch, freeze, unfreeze, undo and accepted rescue shows on the member's Journey and writes an audit row.
  - A Members filter, "Cancelling and frozen", lists them with the reason and the date. Staff (manager-up) can undo a cancel, switch or freeze for the member from the profile.
  - Emails go out in RPC voice: plan_cancel_confirmed, plan_switch_confirmed, membership_frozen (re-used), freeze_ending_soon and rescue_accepted. Each signs off "See you at the reformer!🎀", then a blank line, then "RPC Studio". They use tokens, never typed prices, and no em dashes. The Reform overrides are installed by the same mechanism the templates install.
  - The staff freeze, unfreeze and end paths are unchanged, apart from the end-date fix above: a freeze ends on its return date, for staff freezes too.

Today (STEP 0, 30 Nov):

- Reform's recurring plans (all monthly, all freeze_allowed):

  | Plan | Price | Holders | Caps | Max freeze | Visibility |
  |---|---|---|---|---|---|
  | Founding Unlimited | ₱8,900 | 1 (Maxine, renews 25 Dec, auto_renew false) | seat cap 20, sold cap 20 | 60 days | public |
  | 8 Classes Monthly | ₱6,000 | 0 | none | 60 days | public |
  | Unlimited Monthly | ₱10,500 | 1, complimentary | none | 60 days | hidden |
  | Complimentary, Team | ₱0 | 3, all complimentary | none | none | staff only |

- Staff paths today:
  - end_membership cancels at once. It forfeits credits unless kept, leaves future bookings booked, writes a membership_events row and sends membership_ended. The seat cap frees the place; the sold cap still counts the sale.
  - freeze_membership sets frozen from today to a date and checks freeze_allowed and the cumulative max_freeze_days (freeze_days_used). It does not move renews_on or current_period_end, does not touch bookings or credits, and sends membership_frozen.
  - unfreeze_membership moves renews_on and expires_on by the days actually paused and adds them to freeze_days_used. It does not move current_period_end, and it sends no email.
  - Nothing unfreezes a membership on its end date. A recurring membership left frozen past its end is never marked past due.
  - A frozen holder keeps their seat (plan_seats_taken counts frozen). The sold cap counts every non-refunded sale.
  - A renewal paid on a frozen membership falls back to a fresh activate_purchase, which creates a second membership.
- My plan for a recurring membership today shows:
  - The status line: "Renews {date}", with ", and then stops, as you asked" when auto_renew is false (wrong for every online purchase).
  - The past-due line.
  - From 7 days before the end, or while past due, a Renew line with its price and a Buy button.
  - The plan catalogue with Buy buttons.
  - The gift card link.
  - There is no cancel, switch or freeze control.

**Status:** settled, to build in Step 15. **Amends:** Decision 3 (the +1 class after reset), Decision 4, Decision 61 (complimentary excluded), Decision 66, Decision 117, Decision 119, Decision 121, Decision 122, Decision 24 and 24 (a) (seat kept, sold cap unchanged). **Reuses:** the 88 (d) plan list, cancel_booking, the templates install. Deanna, 30 Nov 2026.

---

## 90 (a) — A brought friend pays the first-timer reservation fee and gets it back on attendance (amendment, recorded 30 Nov 2026)

1. A friend brought by a member (Decision 90's "Add a guest" and "Bring a friend", and any guest who is new to the studio under Decision 26) is a first-timer. Their seat is their free first class, with the studio's free first class reservation fee (Reform ₱500) exactly as Decision 103: due online, paid by the friend through their invite link with the same checkout and reminders a first-timer gets, returned as studio credit on the friend's own account when they attend (check-in or Mark attended), and kept on a no-show or a late cancel. Deanna's rule: any reservation fee, paid online or at the studio, returns as credit on attendance.
2. "Pays at the studio" is staff only (103 (n)). On the roster and the staff booking sheet, front desk and up can mark the friend's seat "Pays at the studio" when told the friend will pay there. Members and guests never see that option, and the database refuses it from them. The seat is then confirmed at once, counts toward the flex minimum and the chips (103 (m)), is never released or cancelled for the unpaid fee, and the roster chip reads "Pay {fee} at studio". Staff tap "Paid at studio" (cash or GCash, reference) and the credit returns on attendance in either order, paid then checked in or checked in then paid, as 103 (n) and 103 (o).
3. A friend seat whose fee is settled (paid online or marked "Pays at the studio") counts toward the flex minimum and is never released. This amends Decision 90's "friend seats never count toward a flex class's minimum" and its release at the cut-off, for settled seats. An unsettled friend seat follows 103 (e): held, nudged, released at the reservation cut-off with the host told, never a strike.
4. Before the friend is booked, these checks run in the database as well as on the screen, each refused with a plain sentence to the host:
   - the friend already holds a booking (any status that holds a seat) in a class that overlaps this class's time at this studio: "{first_name} is already booked at that time.";
   - the friend is already in this class: "{first_name} is already in this class.";
   - the friend is an existing member who is not a lead, or has already used or holds a free first class (Decision 90 identity check with normalised email and mobile): "{first_name} has already had their free class at {studio_name}. They can book from their own account.";
   - the host is not booked into the class and cannot be (the friend books the host's class, as Decision 90);
   - the class has fewer than two seats left, is past the booking cut-off, or is over the free seats cap (Decision 90 conditions).
5. One brought friend per host for life at the studio, as Decision 90. A friend seat released unclaimed or cancelled by the host does not use it up.
6. Staff: the roster shows the friend with the free first chip, "Brought by {host first name}" and the fee chip. The member page shows "Referred by {host}", and on the host "Brought a friend: {friend first name}". Journey rows for the invite, fee paid, pays at studio, paid at studio and credit returned.
7. Emails in RPC voice for the friend's invite and fee due, reusing the free first invite and reservation templates, with the host's first name where the template allows. Sign-off "See you at the reformer!🎀", a blank line, "RPC Studio". Tokens, not typed prices. No em dashes.

Today (STEP 0, 30 Nov): Decision 90 is not built. There is no friend function, no friend_of_member source, no referred_by column, no one-friend rule and no friend release. Members bring guests only through Decision 26's book_guest, which books a comp seat that is not provisional, carries no reservation fee, and is not a free first seat for Decision 103 (no host-null guest pass). Reform has guest passes on, members-only invites on, free first class on, fee ₱500 from 16 Nov, 6 free seats a class. 23 guest seats were held on classes from 9 Nov: 7 attended, 13 no-show, 3 cancelled. Only Coy and Charles Garcia (Reformer Flow, 28 Nov 14:00) paid: ₱500 each by GCash recorded as paid at studio on 28 Nov by one-off, both attended, and each now holds an unused ₱500 reservation credit.

**Status:** settled, to build in Step 16. **Amends:** Decisions 90, 26, 103 (e), 103 (m) and 103 (n). **Reuses:** Decisions 30, 98, 103 (o). Deanna, 30 Nov 2026.

---

## 118 (b) — A /buy purchase attaches at once when it safely can (amendment, recorded 30 Nov 2026)

1. At payment success, if the buyer's normalised email (lower-case; Gmail dots and plus-tags removed) matches exactly one existing member at the studio whose login email is verified, the purchase attaches to that member at once. For an intro offer, only after the Decision 62 and 78 eligibility check passes at that moment (never held or used one, inside the window, exclusivity respected). The plan starts per its normal rule, the member gets plan_in_account once, and Sales shows it under the member at once. If the intro check fails, the existing 118 refund path runs. If the email matches no verified member, or more than one, today's "Waiting for account" claim flow is unchanged.
2. On /buy and /buy/{plan}, when the typed email matches an existing member (checked as they type, through the existing rate-limited path, no new anon function), a line shows that never blocks: "You already have an account with {studio_name}. Log in to use any credit on your account." with a Log in link that returns them to the same plan. They can still continue as a guest.
3. Staff: a "Waiting for account" Sales row gets a manager-up action "Attach to member" (search by name, email or phone). It attaches through the same claim function, with an audit row, for a buyer who used a different email.

Today (STEP 0, 30 Nov): 5 /buy purchases since 25 Nov, all on 30 Nov. Three Intro Offers by buyers with verified accounts were claimed after 0.0, 0.9 and 2.4 hours, because an intro offer always waits for the claim; May Anne Manalo's was attached by hand. Two Founding Unlimited checkouts by one buyer (the second with a mistyped address) are still pending at Xendit. None is waiting for an account right now.

**Status:** settled, to build in Step 16. **Amends:** Decision 118. **Reuses:** Decisions 62 and 78. Deanna, 30 Nov 2026.

---

## 123 (a) — Background jobs never make the schedule slow (amendment, recorded 30 Nov 2026)

1. Keep the old copy until the rebuild. A change to a class, series or studio settings no longer deletes the studio's public_schedule_cache rows. It only marks the studio for the 10-second rebuild, which swaps the new copy in one step. Visitors are always served a ready copy, at most about 10 seconds behind a change, and a change never makes a visitor trigger a cold build. This amends 22 (g)'s "the cache is cleared on any change" to "marked and rebuilt within about 10 seconds". A missing copy (the first ever, or a new days value) is still built on demand as today.
2. Spread the cron jobs. No more than 3 jobs start in the same minute. The jobs are re-scheduled across the minutes of each quarter hour (for example 15-minute jobs at :01, :02, :03 and on, instead of all at :00, :15, :30 and :45), keeping each job's frequency. The warm job (every 4 minutes) and the 10-second rebuild keep their schedules. Orderings kept: the nightly generator runs before the booked-count reconcile; the membership-periods sweep (which runs the plan-change sweep first, inside the same job) runs before the membership-expiring sweep; the morning brief runs before the dashboard narratives in the same quarter hour; the Xendit reconcile and platform billing keep their nightly slots.
3. The alarm moves to :07, :22, :37 and :52, away from any job start, and keeps its 2-second threshold.
4. The live check and the performance suite stay as they are. A test that a change no longer leaves the cache empty (it stays readable until the rebuild swaps it) replaces the old "deleted on change" assertion in test/schedule_never_fails_test.sql.

Found 30 Nov: three alerts and recoveries for Reform (08:00, 09:15 and 13:30 UTC). At each, about 20 jobs started in the same few seconds and ran ten times slower than usual; a sweep in that burst changed a class, which cleared the cache; the alarm, in the same burst, rebuilt it under load in 2.1, 3.1 and 2.5 seconds. Hosted averages 25 job starts in minute :00, 18 at :15, 21 at :30 and 17 at :45 of every hour, and 4 to 8 in any other minute. No job writes class_series or studio_settings; the class_occurrences writers include the commitments, waitlist, open-shifts and attendance sweeps and every sweep that cancels a booking.

**Status:** settled, to build in Step 16. **Amends:** Decisions 22 (g) and 123. Deanna, 30 Nov 2026.

---

## 35 (d) — A late attendance refreshes the line, and a refused check-in leaves a trace (amendment, recorded 6 Dec 2026)

When a member is marked attended after the day is finalised, the coach's pay line shows the new checked-in count without changing what the coach is paid. Every refused check-in, at the door, by the coach or at the desk, leaves one audit row, and the desk now shows why a check-in was refused.

- **0. Today (read-only, hosted, 6 Dec 2026).**
  - Mari Vargas, REFORMER POWER, Sat 5 Dec 4:00 PM Manila: booked on 4 Dec from her class pack. The class committed at 4:04 PM with 1 booked at the cut-off and its pay line was written then. The sweep marked her no-show and finalised the day at 12:22 AM on 6 Dec. The owner marked her attended at 8:09 AM ("5 mins late"), which wrote a staff check-in dated 4:00 PM.
  - Between 3:30 and 4:30 PM there is no check_ins row, no audit row and no timeline entry for her. Her waiver was signed on 24 Nov and the window (15 minutes either side) ran 3:45 to 5:05 PM, so neither trigger would have refused her. A refused attempt stores nothing today, so the data cannot say whether a 4:05 PM attempt reached the database.
  - The line's words come from the pay record's stored basis (lib/pay-statement.mjs classLineText). finalise_pay_true_up wrote checked_in 0 at finalisation. staff_mark_attended calls it, but it returns at once for a finalised line, so the count stays 0.
  - The amount is ₱900: heads paid 1 (the cut-off count, one seat used), 1 to 2 people ₱900 on the term sheet. Marking a no-show attended does not change the seats used. It is held because the coach did not confirm the class.
  - The desk check-in (app/staff/actions.ts) ignores record_check_in's answer, so "not booked" or "not found" looks like success. The coach button and the member's own check-in show the refusal.
- **1. The line refreshes.**
  - finalise_pay_true_up is re-issued byte-faithfully with one change in the already-finalised branch: when the line's pay period is still open, it rewrites only the stored checked_in on that line from check_ins (distinct members), as the in-place path counts it.
  - Amount, heads paid, seats used and every other basis key are untouched. A line in a closed period, and an adjustment written for a closed period, are never touched.
  - Mark attended and Mark no-show at reconciliation both reach it through staff_mark_attended and staff_mark_no_show as today, so the count follows either correction.
- **2. The desk shows the refusal.** The desk check-in button reads record_check_in's answer and shows the same sentences the coach button shows: "They aren't booked into this class." for not booked and "That could not be recorded." otherwise; the window and waiver sentences are unchanged. App only.
- **3. A refused check-in leaves a trace.**
  - Every refused check-in writes one audit row, action checkin.refused, entity the booking, with the reason, the path (self, instructor, desk or qr) and who tried (the actor). Refusals never change the booking or write a check_in.
  - Reasons: not_found, not_booked, class_not_scheduled, month_not_published, window_closed, no_location, too_far, low_accuracy, studio_has_no_location, waiver (no signed waiver) and window (the window trigger).
  - A raised error rolls back everything in its transaction, an audit row included. So record_check_in and self_check_in catch the window and waiver refusals themselves, write the row, and return the refusal as a reason instead of raising. The app maps those reasons to today's sentences, so members, coaches and the desk read the same words as now.
  - A caller who is not staff at that studio, or not the booking's member, still gets PT403 and writes no row: that is an outsider, not a refused check-in, and logging it would let anyone write audit rows into any studio.
  - The coach's QR scan and the desk's code check-in reach record_check_in, so they are covered there.
- **4. Mari's line.** After deploy, one authorised hosted write refreshes Mari Vargas's 5 Dec 4:00 PM line to 1 checked in. ₱900 and every other field are unchanged, and it writes an audit row.
- **5. Security.** No new anon surface; anon stays exactly sixteen. The re-issued functions keep their grants.
- **Said out loud.**
  - Returning the window and waiver refusals as reasons, instead of raising, changes the functions' contract. Every caller in the app is updated in the same build. A caller that only checks for an error would read a refusal as success, which is the desk bug in item 2; the tests cover each caller.
  - The refreshed count can be higher than the heads paid. "1 booked, 1 checked in, paid on 1" is true; pay follows the seat (Decision 75 (j)), not the body.
  - The member app and the Webflow embed: nothing here touches public_schedule or the embed, so no re-paste. No store build.

**Status:** built in Step 40, 6 Dec 2026 (migration 395, commit 329b011). Build notes: Mark no-show did not refresh the count before and now does on a finalised day; a refusal with no booking writes no row; the coach window refusal shows the window sentence; the coach scan now reads the answer. Mari's line refreshed by the authorised one-off of 6 Dec 2026 (0 to 1 checked in, ₱900 unchanged). **Amends:** Decisions 35 (check-in), 35 (c) (attendance corrections) and 75 (j) (the line's words only, not the pay). Deanna, 6 Dec 2026.

---

## 35 (c) — Attendance can be corrected for reconciliation (amendment, recorded 30 Nov 2026)

On any past class's roster, a manager or owner can Mark no-show on a booking that is attended or booked, and Mark attended on a no-show, at any time after the class, including after attendance finalisation and while the class's pay period is open, with a required reason. If the class's pay period is closed, the correction is still allowed with a reason and is recorded on the closed period's history ("Attendance corrected after close: {member}, {class}, {from} to {to}, {reason}, {who}"); it never reopens the period. Desk staff and coaches keep today's 35 (a) and 35 (b) rules.

Effects, all through the existing 35 (a) and 35 (b) paths: a no-show keeps the reservation fee; if a reservation credit was already returned for that class it is voided only if unused, otherwise the roster says "Credit already used" and nothing is clawed back; the normal strike is added; the seat stays a head under 75 (l). Mark attended returns the credit as today and voids the strike. Coach pay never changes from an attendance correction, because attended and no-show are both heads under 75 (l) and the instructor term sheet; a test proves the pay line is identical before and after. Journey and audit rows carry the reason.

1. A no-show costs the same whenever it is marked. Marking a no-show, on the day or at reconciliation, goes through the existing 35 (b) path and has exactly the effect the finalisation sweep has for a no-show, by payment source:
   - free first class with a reservation fee: the fee is kept, never credited back; if a reservation credit was already returned for that class (because the seat was finalised as attended), that credit is voided only if unused; if it was already spent, nothing is clawed back and the roster says "Credit already used";
   - class pack, intro offer or limited recurring membership: the class credit consumed at booking stays consumed and is never returned (Decision 3);
   - unlimited membership: nothing to consume;
   - paid drop-in: the payment is kept;
   - comp or guest seat: the free class or guest pass counts as used;
   - in every case the normal no-show strike (30 (d)) is added, and the seat stays a head under 75 (l), so coach pay never changes from an attendance correction; a test proves the pay line is identical before and after.

   Mark attended on a no-show reverses it: the reservation credit is returned as today, the strike is voided, and a consumed class credit stays consumed because the member attended.

   Tests: for each payment source (free first with fee paid, pack, intro, limited recurring, unlimited, drop-in, comp) a reconciliation no-show leaves the same ledger, credit, fee and strike state as a sweep no-show; a returned credit is voided only if unused, and "Credit already used" shows when it was spent.

Today (STEP 0, 30 Nov): Mark no-show shows only on a booked, not checked-in row after the start (desk-up before finalisation, manager-up with a reason after). Mark attended on a no-show shows for a manager after finalisation. Nothing turns an attended booking into a no-show, nothing voids a returned credit, and nothing blocks or records a change in a closed period. Laleane Palomar (Reformer Sculpt, Fri 20 Nov 15:00) is a guest-pass seat already set to no-show by the finalisation sweep at 16:15 UTC (no_show_by empty), which is why no Mark no-show shows for her; a manager sees Mark attended with a reason. Her waiver is unsigned and her pass still reads invited. Hubert's pay line for that class is ₱900, written by hand on 24 Nov, in the open period 16 to 30 Nov.

**Status:** settled, to build in Step 16. **Amends:** Decisions 35 (a) and 35 (b). **Reuses:** Decisions 73 (c), 75 (l), 103, 103 (o). Deanna, 30 Nov 2026.

---

## 75 (m) — Every pay line opens its roster (amendment, recorded 30 Nov 2026)

On a coach's pay page (the staff side, and the coach's own My pay where it lists classes), every class line is a link to that class's roster: the staff statement opens /roster/{occurrence_id} on the staff app, and the coach's own view opens their instructor roster for that class. Bonus and adjustment lines are not links. The "Something looks wrong?" link stays.

Today (STEP 0, 30 Nov): both pages render lines through components/pay/statement.tsx, and the only link on a line is the "Something looks wrong?" mail link.

**Status:** settled, to build in Step 16. **Amends:** Decision 75. Deanna, 30 Nov 2026.

---

## 122 (a) — "Renews" shows once on My plan (amendment, recorded 30 Nov 2026)

On My plan for a recurring membership, "Renews {date}" shows once, on the plan's row in the Decision 122 breakdown. The second copy, the status line under the plan, is removed; its freeze and extra-class sentences stay.

Today (STEP 0, 30 Nov): the breakdown row prints it from lib/plan-breakdown.mjs (planDateLabel), and app/member/account/plan/page.tsx prints "Renews {date}." again below it.

**Status:** settled, to build in Step 16. **Amends:** Decision 122. Deanna, 30 Nov 2026.

---

## 49 (a) — "Expiring" means the last 3 days (amendment, recorded 30 Nov 2026)

Sales, and anywhere the same badge shows (the Members list plan state), marks a membership "Expiring" only in its last 3 days: for a pack, intro offer or drop-in, the last 3 days before expires_on; for a recurring plan, the last 3 days before renews_on. A plan that has just started is never "Expiring".

Today (STEP 0, 30 Nov): sales_history and member_plan_overview mark any plan with an expires_on within 14 days, so a new 14-day intro offer reads "Expiring" from its first day, and a recurring plan with no expires_on never does.

**Status:** settled, to build in Step 16. **Amends:** Decision 49. Deanna, 30 Nov 2026.

---

## 125 — Website chat widget that lands in Messages (recorded 1 Dec 2026)

A visitor on the studio's own website can send the studio a message from a chat button on every page. The message lands in the studio's Decision 89 Messages, staff reply exactly as today, and the person gets the reply by email.

- **1. The widget.**
  - It is one copy-paste embed block for Webflow, built by scripts/build-embed.mjs beside the schedule embed. It follows the schedule embed's rules: every rule is scoped under the mount id, every descendant is reset, the studio's accent and logo are read live, there is no Studiior branding and no third-party script.
  - A round chat button sits fixed at the bottom right of every page. A config flag puts it at the bottom left; the default is right.
  - Tapping it opens a small panel titled "Message {studio_name}" with these fields:
    - First name, required.
    - Email, required and validated.
    - Phone, optional.
    - Message, required, 1 to 2000 characters.
    - A hidden honeypot field.
    - A "Send" button.
  - On success the panel reads "Thanks, {first_name}! We've got your message and will reply by email." When the email matched a member, it adds "You can also see our reply in the app."
  - On failure it reads "That didn't send. Please try again or email {contact_email}."
  - Reduced motion is respected and the panel works at 360 px.
  - The button colour is the measured accent pair (solid and on-solid), so its icon clears 3:1 on any accent.
- **2. website_message_begin, the one new anon function.**
  - Inputs: studio slug, first name, email, phone, message, page URL, honeypot.
  - It refuses with a plain sentence when:
    - messages are off for the studio, or the widget is off;
    - the honeypot is filled;
    - the rate limit is exceeded;
    - the input is bad.
  - The rate limit is per IP hash and per email, the plan_buy_begin pattern. plan_buy_begin limits per studio and per email; the IP hash is new. It is a sha256 of the first x-forwarded-for address, which PostgREST passes in request.headers. Only the hash is stored, never the address.
  - The email is normalised as Decision 118 (normalize_email_key: lower case, Gmail dots and plus tags).
  - If it matches exactly one live member of the studio, the message goes into that member's thread.
  - Otherwise it creates a member as a lead (source website_chat, with the name, email and phone given) and a thread for them.
  - The message is stored with sender_kind member, source website, the page URL, and the email and phone as given.
  - It never returns member data. It returns ok, plus whether the email matched a member with an app login (needed for the second success line), or a refusal sentence.
- **3. Staff side.**
  - The Messages list shows a "From website" chip on a thread whose latest member message came from the site, and gains a "Website" filter.
  - The thread shows the name, email, phone and page above the first website message.
  - Staff reply exactly as today, and the unread pill counts website messages.
  - The staff alert is email. STEP 0 found there is no web push anywhere in the product: push_subscriptions has no writer, and there are no VAPID keys and no push sender. The existing message_to_studio email to the owner login carries "New website message from {first_name}" as its subject for a website message. Push to desk-up staff waits for a push decision.
- **4. Replies by email.**
  - A staff reply is also emailed in full, as template website_message_reply, when either holds:
    - the thread's member has no app login;
    - the thread's latest member message came from the website or by email.
  - The email: subject "Re: your message to {studio_name}", a one-line intro, the reply, and a sign-off in RPC voice for Reform.
  - In that case it is sent instead of message_to_member, whose "Open message" button is useless to somebody without a login.
  - Reply-To carries two addresses:
    - the studio's contact_email (Decision 65), so the studio's own inbox always gets the answer;
    - a per-thread reply address, reply+{thread_token}@{inbound domain}.
  - An email reply from the person comes into the thread through the existing Resend webhook route: a new email.received event type, Svix-verified, inserted into resend_webhook_inbox, then applied by a service sweep. The sweep matches the token in the To address, falling back to the In-Reply-To message id, and stores the reply as a member message with source email. Quoted history below the reply is cut.
  - STEP 0 found that resend_webhook_inbox today receives only delivery events (delivered, bounced, complained). Inbound mail needs, outside this build:
    - an inbound subdomain with MX records pointed at Resend;
    - receiving turned on in Resend;
    - the email.received event added to the existing webhook.
  - Until that is set up, the reply address is not added and replies reach the studio's inbox only. The code is built and tested to work the day it is turned on (notification_config inbound_reply_domain, null = off).
- **5. Settings.**
  - Under "Members can message the studio" in Settings → Studio, a second switch, "Website chat widget" (studio_settings.website_chat_enabled, default off, registered). Reform turns it on.
  - A "Copy embed code" button shows the block with the studio's slug and the publishable key filled in.
  - The widget refuses when either switch is off.
- **6. Anon surface: exactly sixteen functions plus resend_webhook_inbox.**
  - The sixteenth is website_message_begin.
  - Every script and suite that asserts fifteen asserts sixteen in the same build, naming it.
  - Recorded in the style of 113 (a): the inbox table stays the one public table surface beside the sixteen functions.

Today (STEP 0, 1 Dec):

- **Messages.**
  - message_threads is keyed unique (studio_id, member_id). thread_messages holds sender_kind, body and the attachment columns.
  - The RPCs are member_messages and member_send_message (member), staff_message_threads, staff_message_thread, staff_send_message and staff_mark_thread_read (staff). All are authenticated and studio-scoped.
  - Every staff reply queues message_to_member (subject "New message from {studio_name}", an "Open message" button to the app), on the per-email switch. Every member message queues message_to_studio to the owner login.
  - The unread pill is staff_bootstrap's unread_messages.
  - At Reform messages_enabled is true, with 24 threads and 52 messages.
- **Rate limits and refusals.**
  - plan_buy_begin limits per studio and per email in 1 minute, raises PT429 "too many right now, try again in a minute", and checks the email shape in SQL.
  - Nothing in the product hashes an IP today.
- **Mail.**
  - Reform's contact_email is rpcstudiomanila@gmail.com.
  - Studio mail sends from notifications@studiior.app. Campaigns send from mail.studiior.app.

Build note (Step 17): the website alert to the owner is its own template key, website_message_to_studio, beside message_to_studio, so its subject can name the visitor without changing the member template's subject. An email reply's alert to the owner reuses message_to_studio.

**Status:** settled, to build in Step 17. **Amends:** Decision 89 (a website source, a reply email for people with no app login), Decision 113 (a) (sixteen). **Reuses:** Decision 65 (contact_email), Decision 118 (normalize_email_key, the plan_buy_begin begin pattern), Decision 123 (the embed build). Deanna, 1 Dec 2026.

---

## 126 — The member app opens a class instantly (recorded 1 Dec 2026)

Tapping a class in the member app opens its sheet at once, on the first tap, from anywhere on the card. The detail that needs the server fills in behind it, in one call. The Book list, Home and My plan each load in at most two requests. Nothing a member sees changes except the speed.

- **0. The whole card opens the class.**
  - Today only the card's outer margin (about 31% of it) opens the class. The block holding the time, name, coach and photo sits on top of the link and swallows the tap, so a member tapping the class name gets nothing and taps again.
  - The text block no longer takes taps. The whole card opens the class, and the Book, Reserved and Check in buttons on the card keep working as buttons.
  - A node test proves the link covers the card everywhere except the action button.
- **1. Optimistic sheet.**
  - Tapping a class opens the sheet at once from data the list already has: name, time, coach, chip, places left, class photo, and the "Book this class" area as a placeholder. There is no server round trip before first paint.
  - The detail that needs the server (the member's booking state, free class, guest, holds, dues, waiver, coverage) fills in when it arrives.
  - Until then the primary button is disabled with a quiet "Checking your booking…" line. There is never a spinner over the whole sheet.
  - A second tap while loading never duplicates work.
  - A deep link or refresh of /class/{id} renders the full page from the server, as today.
- **2. One call for the sheet.**
  - loadClassDetail's 15 reads, current_waiver and the bootstrap fields the sheet uses become one RPC, member_class_sheet(p_occurrence_id).
  - It is SECURITY DEFINER for the signed-in member only, never anon. It answers only for the caller's own member row in the occurrence's studio and returns nothing for a class the member cannot see (the same answer for "not found" and "not visible", as today).
  - It returns one JSON with everything the sheet needs.
  - It skips branches that cannot apply:
    - no free first class eligibility for a member with a live plan;
    - no group lookup unless the member holds a group plan;
    - no guest lookup when guests are off.
  - Its answers come from the same functions the 15 reads use (member_covers_occurrence, flex_deadline_for, free_first_eligibility, member_pending_bookings, member_reservation_dues, member_flex_states, current_waiver), called inside, so the sheet and book_class cannot disagree.
  - Target: under 150 ms server time on hosted for a Reform member.
- **3. Cache.**
  - The sheet payload for a class is kept on the client for the session, keyed by occurrence id and the member's last action.
  - It is dropped on any booking, cancel, hold or purchase.
  - The sheet's optimistic first paint reuses the Book list's own data, so going back and tapping another class is instant.
- **4. The Book list and week view in two requests.**
  - member_bootstrap and one list read, member_book_list(p_from, p_to), are the only server calls per render. member_book_list returns the classes, the member's bookings, check-ins, holds, flex states, peak slots, coverage (88 (f)'s batched read), the free class list, closures, the horizon and banners, in one JSON.
  - The list sends only what a row draws. The studio's location and coordinates are sent once, not once per class.
  - The coach photo signing joins the same wave rather than running before it.
- **5. Row security costs one lookup, not one per row.**
  - Today a member's read of their own rows costs about 40 to 50 ms each on hosted. Each staff write rule written as a FOR ALL policy (members_desk_write, bookings_desk_write, occ_manager_write and the like) is also a read rule, so is_desk_up or is_manager_up runs once for every row of the table. Each member-self rule then looks the member up through members' own rules, which scans every member.
  - Every such rule is rewritten in the auth_staff_studios() shape so it is worked out once per query, not per row:
    - is_manager_up(studio_id) becomes studio_id in (select auth_manager_studios());
    - is_desk_up(studio_id) becomes studio_id in (select auth_desk_studios());
    - member_id in (select id from members where user_id = auth.uid()) becomes member_id in (select auth_member_ids()).
  - Each rule lets through exactly the same rows as today. A parity test compares the rows a member, an instructor, front desk, a manager and a stranger can read, table by table, before and after.
  - The new helpers are SECURITY DEFINER, closed to anon, and null-safe (an empty set, never null).
- **6. Home and My plan.**
  - Home's "next classes" read (about 340 ms on hosted today, almost all row security) and My plan's catalogue read get the 5 fix and nothing else.
  - Home and My plan keep their screens and their single wave of reads. No new RPC for either in this step.
- **7. Resume.**
  - In standalone mode, coming back from the background never reloads the route. The last Book list stays on screen and only the list data refreshes in place.
  - Today nothing in the app reloads on resume (STEP 0): the page stays, and the only request is the version check. A full reload on resume happens only when the phone itself has dropped the page from memory, and then the whole route is fetched and rendered on the server.
  - So the fix for that case is 4 and 5: the cold Book list is two requests with row security worked out once. The service worker keeps Decision 82's rule that no navigation or personal data is ever cached.
  - On resume the Book list refreshes its data in place (the list read only, never the route) when it has been in the background for more than 60 seconds.
- **8. Bundle.**
  - The class sheet route loads no module it does not use.
  - The class photo is served sized for the sheet.
  - Nothing above 200 KB gzipped loads on the Book route. Today it is 111 KB.
- **9. Performance guard.**
  - The Decision 123 performance suite gains three checks as authenticated on the realistic studio:
    - member_class_sheet under 150 ms;
    - member_book_list under 300 ms;
    - a member's read of their own bookings under 20 ms (the 5 fix).
  - A node test on the sheet component proves first paint needs no fetched data.
  - A node test proves the class card's link covers the card.
  - scripts/live-check.sh also times member_class_sheet on hosted for one Reform class: as a Reform member inside a rolled-back transaction (no member password is used), under 400 ms wall from the Mac.
- **10. Targets, measured the same way as STEP 0.**
  - Tap to first paint under 100 ms on Fast 4G and Slow 4G.
  - Book button enabled under 1.0 s on Fast 4G and under 2.0 s on Slow 4G.
  - Resume to interactive under 1.0 s.
  - Before and after are reported side by side. A target that is missed is reported with the reason, never lowered.
- **11. Nothing else changes.**
  - Same sheet, same words, same chips, same buttons.
  - No new anon function: the anon surface stays sixteen.

Today (STEP 0, 1 Dec):

- **The card.** On every class card the text block sits above the link that opens the class. Sampling each card on a 4 px grid, 31 to 32% of the card opens the class; the time, name, coach and photo open nothing. That is the "several taps". It has been so since the card was last reshaped (Step 6, gift cards).
- **One tap today, as a Reform member on hosted (rolled back):**
  - Three serial waves before the sheet can render: member_bootstrap (plus the photo signing), then 15 reads in parallel, then current_waiver.
  - Warm server time for each read: bootstrap 3 to 5 ms; occurrence 3 to 5; booking 40 to 44; payments-paid 83 to 88; free first eligibility 31 to 33; holds 2 to 5; every other read under 2 ms. The parallel wave is as slow as its slowest read, about 85 ms. Cold, the first pass sums to 538 ms (bootstrap 127, free first eligibility 179).
  - The booking and payment reads are slow because of row security, not data: a member's lookup of their own member row costs about 50 ms under row security against 0.05 ms without it (is_desk_up runs for every one of Reform's 291 members). 31 member-self rules on 29 tables pay it, and each FOR ALL staff rule adds is_desk_up or is_manager_up per row.
- **The Book list today:** member_bootstrap, the photo signing, then 17 reads in one parallel wave. Warm, the slowest are the class read (414 to 424 ms for 326 classes over 120 days, 292 KB of JSON) and the flex states (288 to 295 ms), then the week dots (176 ms) and coverage (61 ms). Nearly all of the class read is row security: occ_member_own_read joins members once per class.
- **Home today:** bootstrap, then 16 reads, then reservation dues. The "next classes" read takes 338 to 345 ms for 3 rows (row security over 960 rows); the rest are under 95 ms. **My plan today:** bootstrap, then 12 reads, then plan_sold_states. Slowest: the catalogue (80 ms), memberships (40 ms), free first eligibility (31 ms).
- **Tap to sheet, headless Chrome at 390 px, 4x CPU slowdown, standalone display mode, local production build against the local seed** (tapping the part of the card that works). Fast 4G: first paint cold min 233, median 238, max 260 ms; warm 227, 233, 281 ms. Slow 4G: cold 638, 642, 649 ms; warm 635, 642, 668 ms. The Book button appears in the same frame as the sheet, because the sheet waits for the server. These numbers leave out hosted's server time (the waves above, plus the Vercel to Ohio hops), which a member on the real app also waits for.
- **Book list interactive (cold load):** Fast 4G 795 ms, Slow 4G 3,031 ms.
- **Resume:** frozen for 2 minutes and resumed, the page did not navigate. The only requests were the version check (540 bytes) and a card was tappable in 13 to 14 ms. A full reload, which is what the phone does if it has dropped the page, became interactive in 328 ms (Fast 4G) and 721 ms (Slow 4G) locally, plus hosted's server time.
- **Bundles (gzipped):** Book route 111 KB, class sheet 102 KB, Home 103 KB, My plan 102 KB. 84 KB of each is the shared React and Next framework. The largest page chunk is Book's own at 11 KB. Nothing near 200 KB; the class sheet loads nothing it does not use beyond the shared member chunks.

Build notes (Step 18, 1 Dec 2026):

- **2, free first class eligibility.** The skip runs only when the answer is certain: the studio has the free first class on and the member holds no booking or attendance there. A member with a live plan but no booking is still eligible under free_first_eligibility_run today, so skipping on "has a live plan" alone would have changed what that member sees, against item 11. Every plan holder who has booked anything is skipped.
- **4, member_book_list(studio, member, from, to, week from, week to, week start, week end)** is SECURITY INVOKER. Every read inside it runs under the member's own row security, exactly as the seventeen separate reads did, and each function it calls keeps its own guard.
- **4b, the flex states in one query.** member_flex_states called occurrence_guarantee_run, occurrence_paid_count_run and occurrence_member_visible_run once per class: about 290 ms on hosted for the Book list's 326 classes, and 66 of member_book_list's 170 ms locally. It is now one set-based query: same signature, guard, filters and output, with the studio settings read once. test/schedule_perf_test.sql asserts the batched states equal occurrence_flex_state_run for every class in a 120-day range, with plan seats, paid and unpaid drop-ins, a flex series, core and flex overrides, the latch and commit stamps, and hidden unstaffed classes. Dropping the unpaid drop-in rule makes that check fail. On the 300-member test studio the flex read fell from 66 to about 17 ms, and member_book_list for 120 days runs at 108 to 118 ms, under its 300 ms bar.
- **The reservation fee fixture.** test/reservation_fee_test.sql put five classes on a literal date, 5 December 2026, in the rooms its "now + 3 days" classes use. On 1 December the two met. They are anchored to the studio's own day + 10 now (test only).
- **5.** 146 rules on 97 tables were rewritten, generated from pg_policies (local and hosted carried the identical 222 rules). test/rls_parity_test.sql reads all 97 tables as eight people (a member, a second member, a member of another studio, an instructor, front desk, a manager, an owner and a stranger) and runs 18 writes as each, under the new rules and then the old ones put back. All 776 reads and 144 writes match. Widening one helper by one role makes it fail with 22 differences.
- **8.** Class photos are already shrunk to at most 800 px when uploaded (the 27 Oct egress fix), so the sheet's photo is already sized for it. The sheet's code loads while the browser is idle after the page is up, not with the page.
- **9, live check.** The class sheet is timed as server time, as a Reform member inside a rolled-back transaction, under 400 ms. A wall time from the Mac needs a member's own token over HTTP, which the check does not hold, so it is not measured.

**Status:** built in Step 18. **Amends:** Decision 22 (h) (the class card), 88 (f) (coverage comes with the list), 82 (the service worker), 123 (the performance suite and the live check). Deanna, 1 Dec 2026.

---

## 126 (a) — No stale GET routes (amendment, recorded 3 Dec 2026)

Every GET route handler that reads Supabase answers from the database on every request, never from Next's Data Cache. The trap that kept the apple-app-site-association on an old row (Decision 127, note of 3 Dec 2026) cannot recur on any of them, and a new route is caught by a test when it is written.

- **0. The rule, read from Next 14.2.15's own code.**
  - A fetch with no cache option of its own is stored in the Data Cache for as long as the request's revalidate allows, which is forever unless something set it (patch-fetch.js, the "auto cache" branch).
  - export const dynamic = "force-dynamic" does not set it. It only sets forceDynamic, which that branch does not read. That is why the AASA route was cached although it declared force-dynamic.
  - Calling cookies() or headers() does set it: both set the request's revalidate to 0 (dynamic-rendering.js, trackDynamicDataAccessed), and every later fetch inherits 0 and is never stored. A route that also exports POST gets revalidate 0 the same way.
  - createClient() in lib/supabase/server.ts reads cookies() before it builds the client, so every route that reads through it is uncached. The AASA lookup used a cookie-less client and read nothing from the request, so its studio_by_slug POST was stored for a year.
- **1. The audit.** Every route handler under app/, with its verdict.

| Route | Reads Supabase through | Verdict |
|---|---|---|
| /class/[id]/ics (a member's class .ics) | createClient (cookies) | Uncached. No response cache header today; gains private, no-store. |
| /instructor/ics/class/[id] | createClient (cookies) | Uncached. Gains private, no-store. |
| /instructor/ics/month/[month] | createClient (cookies) | Uncached. Gains private, no-store. |
| /feed/[token] (the subscribable calendar) | createClient (cookies) | Uncached. Keeps its deliberate public, max-age=300: the calendar app polls it, the SQL side caches 5 minutes too, and the token in the URL is the whole credential, so only its holder asks for it. |
| /receipts/[id] | createClient (cookies) | Uncached, already private, no-store. |
| /icon/[size] | anonStudio (cookie-less) | Uncached today only because currentSlug() reads headers() before the call. Fixed (part 2). Keeps its one-year immutable header: the URL carries ?v= from the logo, so a new logo is a new URL. |
| /giftcard/[id]/[code]/[amount] | anonStudio (cookie-less) | Same as the icon. Fixed. Keeps its one-year immutable header: the image is fixed by its URL. |
| /manifest.webmanifest, /instructor/manifest.webmanifest | anonStudio, through buildManifest | Same as the icon. Fixed. Keeps public, max-age=300. |
| /.well-known/apple-app-site-association, /.well-known/assetlinks.json | lookupStore (cookie-less, no-store) | Fixed on 3 Dec 2026. No change. |
| /auth/callback (member and staff) | own client reading cookies() | Uncached; answers a redirect. |
| /staff/settings/stripe/callback | createClient (cookies) | Uncached; answers a redirect. |
| /staff/pay/[periodId]/export, /staff/sales/export, /staff/settings/promotions/codes/[id]/export | createClient (cookies) | Uncached. They carry pay, revenue and codes with no response cache header today; each gains private, no-store. |
| /api/version, /api/warm, /sw.js | no Supabase | Not affected. |
| POST only: the Stripe, Xendit and Resend webhooks, /api/push/dispatch, the brand kit and schedule post routes | not a GET | Not GET. A POST route has revalidate 0 by Next's own rule. |

- **2. The fix.**
  - anonStudio (lib/anon-studio.ts) fetches with cache: "no-store", the way the store lookup does, so the icon, gift card and both manifests no longer depend on reading headers first.
  - Every GET route handler that reads Supabase also declares fetchCache = "force-no-store", revalidate = 0 and dynamic = "force-dynamic", the store routes' shape. For the routes already uncached this changes nothing today; it keeps them uncached if a later edit stops reading cookies first.
  - The response cache headers change only where the table says so.
- **3. Tests.**
  - A node test walks every route handler under app/. Any GET handler that reads Supabase (createClient, anonStudio, buildManifest or lookupStore) must declare fetchCache = "force-no-store" and revalidate = 0, so the next route is caught when it is written. It also pins each route's Cache-Control to its verdict in the table.
  - A node test proves anonStudio's client passes cache: "no-store" on every fetch.
  - A one-off local proof, the same one as for the AASA fix: next build and next start, call every GET route above, and confirm .next/cache/fetch-cache gains no entry.

**Status:** built in Step 20c, 3 Dec 2026. App only, no migration, no new anon surface (sixteen plus resend_webhook_inbox). Local proof: every GET route above called twice on a production build, no fetch-cache entry from any of them (the one entry seen was the deliberate force-cache JWKS check in lib/auth.ts, assertAsymmetricSigning, which only decides whether to log a warning). **Amends:** Decision 126, the Decision 127 note of 3 Dec 2026. Deanna, 3 Dec 2026.

---

## 126 (b) — Book opens from the phone, the server catches up (amendment, recorded 5 Dec 2026)

Tapping Book paints the rows the member last saw at once, and the fresh list replaces them when it arrives. The fresh list itself gets cheaper: one read of the classes, flex in one pass, and a slimmer row.

**Why (the Step 33 measurement, 5 Dec 2026, read-only).**
- On hosted, as a Reform member inside a rolled-back transaction, member_book_list takes 583 to 696 ms, warm or cold, for 366 classes over a 120-day window, and returns 488 KB of JSON. member_flex_states alone takes 98 to 141 ms. Step 18 measured member_book_list only locally (108 to 118 ms); the hosted database is the small tier and runs the same work about 5x slower than the Mac.
- Where the time goes on hosted:
  - The 17 reads run one after another inside the one function, so they add up. Before Step 18 they ran in parallel and the page waited only for the slowest.
  - class_occurrences is read three times under row security: the list (90 ms), the locations lookup (about 85 ms) and the week dots (84 ms). Each read calls month_published() once for every one of the 1,436 classes in the window, including 528 in unpublished months and about 500 cancelled.
  - Flex 98 to 141 ms (late_flex_book_by_run once per class, Decision 129, about 20 ms of it), coverage 68, the free class list 46, free class eligibility 41, holds 20.
- Each class row is about 1 KB, of which about 360 bytes are the coach and class photo URLs, repeated on every row.
- Locally, on a production build with a seed shaped like hosted (headless Chrome, 390 px, 4x CPU), a tap on Book paints the first row in about 370 ms on Fast 4G and 790 ms on Slow 4G. The rows wait for every one of the 17 reads, flex included, because the page has no loading view of its own.
- A member in Manila also pays the round trip to Vercel in Virginia, about 230 ms (estimated, not measured end to end). No version that waits for the server can paint in under 300 ms on Fast 4G; only rows already on the phone can.

- **1. Cached rows.**
  - The Book page keeps the last list it showed in the phone's storage (localStorage, the same storage as the offline timetable from Decision 127 part 5), keyed by studio, member and last_action (the class sheet cache key, Decision 126 item 3). It survives a relaunch.
  - It is cleared on sign-out, on an account switch and when the member changes.
  - Sensitive fields are not cached. A cached row carries the class, its time, the coach, the chip state and the member's own booking state only: no payment and no personal data.
  - On a tap, app/member/book/loading.tsx paints those rows at once. The selected day comes from the cached list itself. The fresh list replaces them when it arrives.
  - A booking made in the app drops the cached list at once; a change made elsewhere (staff, another device) shows when the fresh list arrives, under a second. Seat counts and chips may be stale for under a second. Booking always goes through book_class, so a stale count can never book a full class.
  - Only the first tap ever, or the first after sign-out or a cleared phone, waits for the server and shows today's skeleton.
  - Nothing is cached for staff or instructors.
- **2. One read of the classes.**
  - member_book_list reads class_occurrences once for the window.
  - It filters to published months and live classes before any per-row check.
  - The locations lookup and the week dots are derived from that one read.
  - month_published() is evaluated once per studio and month that has a class in the window, not once per row. The months come from the classes, not the window's dates, so an open-ended window (the class sheet asks for one class from -infinity to infinity) stays one month.
- **3. Flex in one pass.**
  - member_flex_states becomes set-based: the paid counts are one grouped read, and the book-by time is computed for all held-open classes in the same statement, never once per class.
  - Correction at build (5 Dec 2026): late_flex_book_by_run itself is not changed. It stays the one-class form for its one-class callers (occurrence_flex_state_run); member_flex_states carries the identical expression inline. The record said both became set-based; only member_flex_states did.
  - Decision 129 behaviour is byte-identical; test/late_flex_test.sql proves it unchanged.
- **4. Slimmer rows.**
  - Coach and class photo URLs are sent once in a lookup keyed by coach and class type, not on every row. The row shape is otherwise unchanged and the client applies the lookup, so nothing on screen changes.
  - Target: the payload under 200 KB for Reform's window.
- **5. Bars.**
  - test/schedule_perf_test.sql gains a hosted-shaped fixture: about 1,400 classes in the window, including 500 in unpublished months and 500 cancelled, 290 flex rows and 300 members.
  - On it, locally, member_book_list runs under 200 ms and member_flex_states under 50 ms.
  - The existing 300 ms bar on the small fixture stays.
  - The build report shows the hosted before and after of the same calls, read-only inside a rolled-back transaction.
- **6. Unchanged.**
  - Decision 55 (b): the whole range is loaded once and every day in it opens instantly.
  - Flex as a second request and splitting the range are not done.
  - The member app and the Webflow embed still match: the embed reads public_schedule, which this does not touch.
  - Manila to Virginia remains. Only a region move removes it.

**Proof required at build.** The migration re-issues member_book_list, member_flex_states and late_flex_book_by_run (and any _run twins) byte-faithfully from their newest definitions with only these changes. For the same member and window, the JSON before and after is identical once the photo lookup is folded back into the rows (an md5 on the local hosted-shaped seed). Grants are unchanged and the anon surface stays exactly sixteen plus resend_webhook_inbox.

**Status:** recorded 5 Dec 2026, Go given 5 Dec 2026 with two adjustments (the list kept in the phone's storage, and the booking wording), built in Step 33. **Amends:** Decision 126 (items 3, 4 and 9), Decision 129 (how late_flex_book_by_run is computed, not what it returns). Deanna, 5 Dec 2026.

---

## 125 (a) — An email reply keeps only what the person wrote (amendment, recorded 2 Dec 2026)

When a person replies by email, the thread stores only the lines they typed. The mail client's attribution and everything after it are cut.

- **What is cut.**
  - Gmail's "On {date} {name} <{address}> wrote:", including when it is wrapped across two or three lines. Gmail often breaks the line inside the angle brackets, as in "RPC Pilates Studio <" then "notifications@studiior.app> wrote:" on the next line.
  - Apple Mail's "On {date}, at {time}, {name} <{address}> wrote:", wrapped or not.
  - Outlook's header block: a line of underscores or "-----Original Message-----", then "From:", "Sent:", "To:" and "Subject:" lines.
  - Any line starting with ">", as today.
- **How.**
  - Wrapped lines are joined before matching: a line that ends inside an open angle bracket, or an "On" line with no "wrote:" yet, is read together with the next one or two lines.
  - The cut starts at the attribution, or at the first quoted or header line, whichever comes first.
  - Everything above it is kept as typed, and trailing blank lines are trimmed.
- **Tests.** The cut is tested with:
  - the exact text Gmail sent on 2 Dec;
  - one Apple Mail sample;
  - one Outlook sample.

Today (STEP 0, 2 Dec):

- **inbound_reply_body.** It stops at a line that by itself matches "On … wrote:", a ">" line, an "Original Message" line, or a "From:" line. Gmail's wrapped attribution matches none of these, so the first live reply was stored as "test mailbox" followed by "On Tue, Dec 1, 2026 at 5:56 PM RPC Pilates Studio <" and "notifications@studiior.app> wrote:".
- **No backfill.** That reply's thread (913c8231) was deleted by the owner with "Delete conversation" at 02:44 UTC on 2 Dec. Hosted holds no message with source email, so there is nothing to re-cut.

**Status:** built in Step 17b (migration 20260833880000). **Amends:** Decision 125 (the quoted history cut). Deanna, 2 Dec 2026.

---

## 75 (n) — The pay card speaks in the term sheet's words (amendment, recorded 2 Dec 2026)

The full-house figure the app shows and takes is the full-house TOTAL, what a full class pays. It is never the old bonus on top.

- **Every screen that shows or sets a rate.**
  - **The instructor's pay card** on the staff instructor page reads "Full house ₱1,400".
  - **The rate history lines** read "full house ₱1,400 total". An old card that has no total reads "full house: ₱1,400 on top (old card)".
  - **"Set a new rate."**
    - The box is "Full house ({currency})", helper text "What a 6-bed class pays in total", and it writes the total.
    - The "6" is the studio's largest active room capacity.
  - **"Copy this rate to all"** copies the total.
  - **The instructor list** shows no rate today, so nothing changes there.
- **The old bonus field.**
  - It is no longer shown or settable from the app, and new cards always store bonus 0.
  - set_instructor_rate takes the total and refuses one that is missing.
  - A database rule refuses any new card, from any path, whose total is empty after the existing carry-forward from the instructor's previous card.
  - Cards already on file are untouched, and their classes keep the pay they were priced at.
- **The standard card.**
  - The form opens pre-filled with the studio's standard card: the numbers most active instructors' current cards carry, ties going to the newest.
  - For Reform that is ₱900, ₱75 above 2, ₱1,400, ₱1,000, ₱1,400 and ₱1,600, so a new instructor is one click.
  - An instructor who already has a card sees their own card's numbers instead.
- **The worked line.**
  - The pay card carries "1 to 2 pax ₱900 · 3 ₱975 · 4 ₱1,050 · 5 ₱1,125 · 6 ₱1,400".
  - It is computed from the card the same way pay is: base up to the per-head count, then each extra head, and at the largest room's capacity the full-house total.
  - It is one pure function, node-tested against the term sheet.
- **Tests.**
  - A card made through the form prices 6 heads at ₱1,400.
  - A card with no total is refused.
  - Copy to all copies the total.
  - The worked line for the standard card matches the term sheet.
  - Suites that build a bonus-on-top card give it a total. The old-card pricing path keeps one test, on a card written before the rule as a fixture.

Today (STEP 0, 2 Dec):

- **The form and Copy to all.**
  - The "Full house (PHP)" box on "Set a new rate" (app/staff/instructors/[id]/rate-panel.tsx) posts full_house_bonus.
  - set_instructor_rate (migration 20260830920000) has no total parameter.
  - Copy to all (rate-actions.ts) copies full_house_bonus_cents only.
  - The pay card and history lines print full_house_bonus_cents. On every current card that is ₱0, so the card reads "Full house ₱0".
  - The carry-forward trigger (75 (l)) fills a missing total only from the instructor's earlier card. A first card has none.
- **Elaine and Szelca.** They were added through the form on 2 Dec with a ₱1,400 bonus and no total, so a full house would have paid ₱2,600. Both cards were corrected by the authorised one-off write that day, and all eleven active instructors now price 6, 4 and 1 heads at ₱1,400, ₱1,050 and ₱900. No backfill.
- **Elsewhere.** The instructor list and the coach's own My pay show no rate card. The pay statement reads only the full-house flag from each line, which is unchanged.

**Status:** built in Step 17b (migration 20260833880000). **Amends:** Decision 75 (l), Decision 22 (the rate card). Deanna, 2 Dec 2026.

---

## 36 (b) — A class reminder says "today" or "tomorrow" correctly (amendment, recorded 7 Dec 2026)

Reform reminds 12 hours before a class (reminder_hours_before is 12), but every class reminder says "tomorrow". A class at 12:00 PM or later is reminded on the same day, so the member reads "See you tomorrow at 12:00 PM" on the morning of the class. Six such emails went out from 2 to 5 Dec, and three more are queued (Tue 8 Dec 00:00 for the 12:00 class, Fri 11 Dec 06:00 for the 18:00 class, Tue 15 Dec 07:00 for the 19:00 class). The bug is older than this week.

- **1. The word.** queue_booking_reminder_run writes "today" when the class falls on the same studio-local date as the reminder's send time, and "tomorrow" otherwise. The send time is the one it already computes (the class start less the studio's reminder hours). The subject, the text, the HTML and the push all follow, because the push renders its subject from the email at send time.
- **2. The Templates page.** The class reminder is described as "Before a booked class", with the studio's own reminder hours shown (for Reform, "12 hours before").
- **3. Reform's text part.** Reform's class_reminder override gains {manage_link} after "Manage my booking" in the plain-text part, as the HTML already links it.
- **4. Queued reminders.** A reminder already queued keeps its stored wording. The three wrong ones on hosted are corrected by the authorised one-off write of 7 Dec 2026, after this is live.
- **5. Tests.** A class just after the studio's midnight and one just before it, either side of the send time, in a studio timezone that is not UTC: the same date says "today", the next date says "tomorrow"; a creator session reminder (24 hours) is unchanged; the override's text part carries the manage link.

**Status:** recorded 7 Dec 2026; Go given 7 Dec 2026; built in Step 52, migration 404 (`20260834160000`), commit `fd27f47`. The three queued reminders were corrected by the authorised one-off write of 7 Dec 2026 at 12:49 Manila (audit `7763bfad`); the six other queued reminders were already right and are untouched. **Amends:** the class reminder (Decision 36 family, reminder timing). **Found by:** the Step 51 audit.

---

## 118 (c) — A purchase with no member never breaks the sweep (amendment, recorded 7 Dec 2026)

Two Founding Unlimited checkouts begun without an account on 30 Nov (20:35 and 20:48 Manila, ₱6,675 each, the second with a mistyped address) expired at Xendit unpaid. Both expiry webhooks failed, because xendit_fail_purchase_internal queues the purchase-failed email with no member and no address, and queue_notification raises. The daily reconcile sweep meets the same two rows and fails the same way every day (seen 6 and 7 Dec), so it rolls back and expires nothing. The same buyer paid for Founding Unlimited, signed in, at 20:53, 18 minutes after the first try. No money was taken wrongly.

- **1. The recipient.** When a failed or expired purchase has no member, the purchase-failed email goes to the buyer's email as entered. When there is neither a member nor an address, nothing is queued. queue_notification is never reached without a recipient.
- **2. Superseded attempts.** The purchase-failed email is not sent when the same buyer has a successful purchase of any plan at the studio within 24 hours after the failed attempt, or any later successful purchase of the same plan. The same buyer means the same member, or the same email: compared lower-case with Gmail dots and plus-tags removed (as 118 (b)), and treating as the same an obvious typo in the domain (one letter added, missing or changed, such as gmail.con for gmail.com) when the part before the @ is identical. The buyer's email is compared with the other purchase's buyer email and with its member's email. Such an attempt is expired silently, and its audit row says "superseded by a later purchase".
- **3. Not yet known.** A later success may not exist yet when an attempt fails (Xendit expires a session after about 30 minutes). So the purchase-failed email is held rather than sent at once: it is queued to send when the hold ends, and a successful purchase by the same buyer cancels any held purchase-failed email for that buyer, with the same audit note. The hold is 2 hours (Deanna, 7 Dec 2026). Attempts the sweep finds later, such as the two from 30 Nov, are judged on everything known by then.
- **4. The sweep.** The reconcile sweep handles each row on its own: a row that still cannot be handled is logged with its reason and skipped, and the sweep carries on and finishes. One bad row never rolls back the others.
- **5. The webhook.** The Xendit expiry and failure events follow 1 to 3, so they no longer fail for a purchase with no member.
- **6. Tests.** A no-member purchase expiring without error (by the sweep and by the webhook); one with no address queuing nothing; Armie's case (two expired tries with no member, one with a mistyped domain, and a success by the same buyer signed in 18 minutes later) sends nothing and both audit rows say "superseded by a later purchase"; a success the next day of another plan supersedes, one after 24 hours of another plan does not, one any time later of the same plan does; a held email cancelled by a later success; the sweep finishing with one bad row; anon exactly sixteen.

Then, before any hosted write: the reconcile is run once as a dry run on hosted (what it would expire, and whether any email would go out), and the build stops for Deanna's authorisation.

**Build notes (Step 52).**
- **Product orders.** The recipient rule and the 2-hour hold apply to a failed product order too; the superseded rule applies to plan purchases only, as recorded.
- **A guest's greeting.** A buyer with no member is greeted "Hi there," (the renderer's fallback); the buyer's typed name is not used.
- **The dry run.** xendit_reconcile_preview (new, service role only, read-only) says what the sweep would do now, row by row.

**Status:** recorded 7 Dec 2026; Go given 7 Dec 2026 with a 2-hour hold; built in Step 52, migration 404 (`20260834160000`), commit `fd27f47`. Hosted dry run on 7 Dec: only the two 30 Nov attempts are due, and both would expire silently, superseded by purchase `68ae5780` (20:53), with no email. The daily sweep at 11:58 Manila does it. **Amends:** Decision 118 and 118 (b), the Xendit adapter (Decision 40). **Found by:** the Step 51 audit.

---

## 123 (c) — The live check warms up before it times (amendment, recorded 7 Dec 2026)

The first round of the live check always pays for a cold connection, so it reads slower than the second (on 7 Dec: server build 803 ms then 371 ms, call 1.61 s then 1.12 s, class sheet 185 ms then 54 ms). That is the Mac's connection warming up, not the schedule.

- **1. The warm-up.** Before the timed rounds, scripts/live-check.sh makes one untimed call to each host it times: one `supabase db query --linked` (`select 1`) for the server timings and the class sheet, and one curl to the REST endpoint for public_schedule. Their output is thrown away and they never fail the check.
- **2. Unchanged.** The two server timings, the two HTTP calls and the two class sheet timings, every bar (server under 1.0 s, wall under 2.5 s, class sheet under 400 ms), and the cache clear before each timed round, so the warm-up can never leave the cache warm for a timed call.

**Status:** recorded 7 Dec 2026; built in Step 50, commit `3da8c5a`. Script only, no migration. First run with the warm-up, 7 Dec at 11:51 Manila: server 434 ms and 377 ms, calls 1.09 s and 0.88 s (TLS done at 0.06 s on the first timed call), class sheet 154 ms and 51 ms, OK. **Amends:** Decision 123 (part 4).

---

## Test note — two suites pinned to the studio's week (recorded 7 Dec 2026)

Test only, no behaviour change. cover_and_commitment_test and instructor_self_service_test build "this week" from the UTC date, while the functions they test use the studio's own date. Both test studios are Europe/Prague, so the two disagree only on Sunday from 23:00 to 24:00 UTC (22:00 to 24:00 in summer), and both suites fail in that hour.

- **cover_and_commitment_test** (section 6, the brief): the past classes are placed with `date_trunc('week', now())`, the UTC week. They are placed instead from `studio_week_start(studio, studio_today(studio))`, converted to timestamps at time zone 'Europe/Prague'.
- **instructor_self_service_test** (section 1, next week's six classes): `studio_week_start(studio, current_date)` takes `studio_today(studio)` in place of `current_date`.
- The assertions are unchanged.

**Status:** recorded 7 Dec 2026; built in Step 50, commit `3da8c5a`. Both suites pass. **Corrects:** the Step 48 build log, which put the window at 16:00 to 24:00 UTC on the Manila week; the test studios are Europe/Prague.

---

## 42 (c) — Change class type for this class only (amendment, recorded 7 Dec 2026)

A manager can change one class's type from the class popup on the Schedule, without touching its series. Until now only a series edit could change a type, so Tue 8 Dec 8:00 AM (REFORMER FLOW to REFORMER BURN) was done by an authorised one-off on 6 Dec.

- **1. Who and when.** Owners and managers, from the staff class popup, "Change class type for this class only". Front desk and instructors do not see it, and the database refuses them. Only a scheduled class that has not started; a cancelled, completed or started class is refused.
- **2. The choice.** The studio's active class types, the current one marked. Choosing the current type does nothing.
- **3. Bookings.** A class with bookings asks to confirm first: "{n} booked. They will get a short note that the class is now {name}." A committed class (its cut-off has passed) with bookings is refused unless confirmed. A class with no bookings changes at once. If any booked member's plan would not cover the new class type, the confirmation lists their names before the manager confirms; their bookings are kept either way.
- **4. What changes.** The class's class_type_id and its own name (the new type's name). The class is marked is_exception, so a later series edit leaves it alone, as the Tue 8 Dec one-off did. The series, the coach, the time, the room, the capacity, the tier, the minimum and the bookings are untouched. The public timetable, the embed and the member app follow through the existing public_schedule refresh (the dirty mark already fires on a change of class_type_id or name, Decision 123 (a)); there is no manual cache clear.
- **5. Booked members.** Each member with a live booking gets one short email and one push, "Your {time} class on {date} is now {name}.", in the member email voice and from a template, once per member per change.
- **6. Audit.** One row, occurrence.type_changed, with the class type and name before and after, the bookings count, and who.
- **7. Tests.** SQL: a manager changes the type and name and the class is marked is_exception; a later series edit leaves it alone; front desk, an instructor and a stranger are refused; a started, cancelled or completed class is refused; a committed class with bookings is refused without the confirmation and changes with it; each booked member gets one notice, and nobody else; the names of booked members whose plan would not cover the new type; the audit row; the public_schedule dirty mark; anon sixteen. A screenshot of the popup with the control.

**Build notes (Step 50).**
- **The same session kind.** The choice lists only the studio's active class types of the class's own session kind, and the database refuses another kind (PT409, "Choose a class type of the same kind (a group class stays a group class)."), because coach pay follows the session kind. A private session is not offered the card at all.
- **A plan that would not cover the type.** A booked member is named when the plan their booking used restricts class types and the new type is not in its list. A plan with no type restriction covers every type.
- **No other re-issue.** notification_wanted already treats an unknown key as wanted, so only push_templates() was re-issued (with class_type_changed added). The notice opens the class in the member app.

**Status:** recorded 7 Dec 2026; Go given 7 Dec 2026 with one line added to part 3 (members whose plan would not cover the new type are named in the confirmation); built in Step 50, migration 403 (`20260834150000`), commit `3da8c5a`. The embed follows the change through public_schedule; the embed code itself needs no re-paste. No store build. **Amends:** Decision 42a (per-class changes from the Schedule), Decision 37 (series editing: an is_exception class is left alone).

---

## 88 (g) — The intro offer disappears once used (amendment, recorded 7 Dec 2026)

A member who has had the intro offer can never buy it again (Decision 62), yet three member screens still show it to them with a refusal sentence where Buy would be. From now on, a member who has had theirs simply does not see it.

- **1. The rule and the flag.** The rule is Decision 62's, unchanged: the member has ever held a membership on any trial plan of the studio, in any status. It is the same test xendit_begin_purchase and plan_guest_intro_ok use. The screens read the existing member_bootstrap.trial_used. There is no new flag and no migration.
- **2. My plan.** When trial_used is true, every trial plan is left out of the plan list. The Decision 62 sentence in place of Buy is no longer shown there.
- **3. The /buy list, signed in.** The page reads the session only to filter. For a signed-in member of the studio with trial_used true, the trial plans are left out of the list. Everything else on the page is unchanged.
- **4. /buy/{plan}, signed in.** A signed-in member with trial_used true who opens a trial plan's page directly (an old link, a bookmark) is sent to /buy. The Decision 62 sentence is no longer shown there.
- **5. No explanatory line.** The member sees the other plans only, with nothing saying the intro offer was hidden.
- **6. Unchanged.**
  - A first-timer (trial_used false) sees the intro offer everywhere, as today.
  - A creator-only member still sees it (134 (b)): their tryout is a class pack, not a trial plan, so trial_used is false for them.
  - Class checkout and the creator Intro Offer card (Home and the creator page) already hide it and are not touched.
  - The exclusive intro window rule (Decision 78) is unchanged.
  - Signed out, /buy and /buy/{plan} are unchanged: eligibility is decided when the purchase is claimed (Decision 118, plan_guest_intro_ok).
  - Staff screens, Record a payment and its sentence, and the database refusals are unchanged.
  - The convert emails already go only to members with no membership at all, so they need no change.
- **7. Tests.** Node tests for the three screens (a member with trial_used true does not get the trial plan on My plan or the signed-in /buy list, and is sent to /buy from /buy/{trial plan}), and that a first-timer and a creator-only member are unchanged. Screenshots of My plan and the /buy list for a member who has had the intro, on the local production build.

**Status:** recorded 7 Dec 2026; Go given 7 Dec 2026; built in Step 49, app only, commit `b326ee9`. No migration; the anon count stays sixteen. The embed needs no re-paste. No store build. Hosted on 7 Dec: 12 Reform members have held the Intro Offer and will stop seeing it. **Amends:** Decision 62 (the sentence on My plan and /buy/{plan} gives way to hiding the plan), Decision 118 (the signed-in /buy list). **Reuses:** member_bootstrap.trial_used (Decision 62).

---

## 137 (b) — An action shows the classes it will change (amendment, recorded 7 Dec 2026)

A Demand action today changes a set of classes the owner never sees: every class at the slot's weekday and hour from a date, and on a one-weekday series the series row as well. On 7 Dec a Make core on Sat 2 PM reached the Friday classes of the same series. 30 of Reform's 74 active series run on two or more weekdays. The sheet now lists the classes first, and the owner ticks what changes.

- **1. The list.** Every Demand action sheet (Make core, Switch to flex, Hide) lists, above the button, the classes it will change: date, time, coach, bookings and current tier (for Hide, whether it is visible). The slot's own weekday-and-hour classes from the action's start date are pre-ticked. The main list shows at most the next 8 weeks, with "Show more" for the rest.
- **2. Also in this series.** If the slot's series also runs on other weekdays, those classes sit under "Also in this series", collapsed by default with a count ("12 more classes on Fri"), opening on tap, every one unticked, so the owner includes them only on purpose.
- **3. Bookings and the 21 (h) line.** A class with bookings shows the count. On Switch to flex, a class past its cut-off and under the flex minimum shows the 21 (h) line ("This class has {n} booked and its cut-off has passed. Switching to Flex cancels it now and pays the coach ₱0.") and the press asks the 21 (h) confirmation for it; before the cut-off there is no warning, the count only.
- **4. Already there.** A class already at the target (already core, already flex, already hidden) is listed greyed and unticked and cannot be ticked.
- **5. The button.** It reads "Make core for {n} classes", "Switch {n} to flex" or "Hide {n} classes" (one class: "Make core for 1 class", "Switch 1 to flex", "Hide 1 class") and applies only to the ticked classes, one by one. With nothing ticked the button is disabled.
- **6. The series row.** The per-class apply never touches the series row.
  - Multi-weekday series: a note under the list reads "New classes in this series keep the series' current setting. Change it in Series if you want every future class to follow."
  - One-weekday series: instead of the note, a tick "Also set the series from {date} so future classes follow", ticked by default. Ticked, demand_act calls set_series_guarantee from that date after the per-class apply; unticked, per-class only. Not shown for Hide (visibility has no series setting).
- **7. Booked members on Switch to flex.** Each ticked class with bookings sends its booked members the existing notice that the class now needs its minimum to run (the day_tier_flex notice, as a single-class switch does today), once per member per class.
- **8. The coach budget.** Make core checks the budget for the week of each ticked class. If any week goes over, the whole press is refused and nothing changes, with the coach and the week named: "{coach} would hold {n} core classes in the week of {date}, budget {budget}. Raise the budget on their profile first."
- **9. Outcomes and done this week.** The audit row records the classes applied (ids and dates) and the count; the done line and Outcomes read "Made core for 4 classes (12 Dec to 2 Jan)". A repeat press follows 137 (a) and is refused with "Already done." unless the ticked set includes at least one class this action has not yet been applied to this week; then only those classes change.
- **10. Growth.** The Growth list stays a list; each row opens the Demand layer with that slot's sheet open. No tick boxes there.
- **11. Tests.** SQL: the pre-tick rule, the other-weekday list, a mixed tick set applied per class, the series row untouched (and set when the one-weekday tick is on), greyed classes refused, the repeat rule, the per-week budget refusal, the notice per booked member, the 21 (h) confirmation past the cut-off. Node: the button label, the tick helpers, the collapsed count. A screenshot of the sheet on a two-weekday series with one class already at the target and one with bookings.

**Status:** recorded 7 Dec 2026; Go given 7 Dec 2026; built in Step 48, migration 402 (`20260834140000`), commit `c9039d4`. **Amends:** Decision 137 and 137 (a) (part 5: a one-weekday series no longer changes its series row unless the tick is on).

**Build notes (Step 48).**
- The one-weekday tick calls set_series_guarantee from the day after the series' last class on the timetable, not from the first ticked class. Every class already on the timetable keeps exactly what the ticks gave it (an unticked class keeps its tier), and only classes the generator adds later follow the series. The tick's label shows that date.
- The class list is the slot's series (or the one-off itself): future, scheduled, not yet committed, not a creator session. The main list is the slot's own weekday and hour for the next 8 weeks; later ones sit behind "Show more" and stay pre-ticked.
- A class this action already changed this week is greyed with "Done this week", the same as a class already at the target; the button turns into "Done {date}" once none of the slot's own classes is left to change and nothing is ticked.
- Switch to flex on a class with bookings sends the day_tier_flex notice through a new internal function, demand_flex_class_run (closed to every client role), which sets the class to flex with the studio's flex minimum and queues the notice once per booked member. A class past its cut-off and under the minimum goes through set_occurrence_day_tier with the confirmation, as 21 (h) does today.
- The old five-argument demand_act is dropped; the 137 (a) whole-slot path stays inside the new signature for calls with no class list (Send a push uses it).

---

## 137 (a) — A demand action is done once a week (amendment, recorded 7 Dec 2026)

On 7 Dec at 05:55 Manila the owner pressed each of Reform's three actions twice, 22 to 44 seconds apart: six separate demand_act calls, six audit rows. Each second call ran set_series_guarantee again with the same tier and date and got the same answer; the tiers did not change a second time, but every class in the series was rewritten and its updated_at moved again. No email or push was queued. The sheet gave no sign the first press had worked, so the second press is the expected behaviour, and the fix is in the product.

- **1. This week's actions.** A slot with an action already done this week (its local week, the same weekday, hour and class type) leaves the list. The list ends with one line, "{n} done this week", which expands to the done actions (slot, action, date, who). With none done, no line.
- **2. One press per slot, action and week.** demand_act refuses a repeat of the same action on the same slot in the same week with "Already done." (PT409) and writes nothing: no timetable change and no audit row. A different action on the same slot is not a repeat. Send a push counts as done when pressed, since that press is what is logged.
- **3. Outcomes.** One entry per week, slot and action, the latest. The duplicate rows already on hosted are hidden by this rule; no audit row is deleted or changed.
- **4. The sheet.** After a successful press the button turns at once into "Done {date}" (the studio's date format) and cannot be pressed again; reopening the sheet that week shows the same.
- **Tests.** SQL: a repeat refused with the sentence and no second audit row, the series untouched by the repeat (updated_at unchanged), a different action allowed, last week's action not a repeat; the list's done count; outcomes deduplicated over a fixture with two identical rows. Node: the done line and its expansion, the Done button.

**Found, not part of this brief (needs its own decision).** Make core on Sat 2 PM Reformer Flow ran at series scope, and that series also holds the Friday 2 PM Reformer Flow classes. The Fridays from 18 Dec became core too (18 Dec with Kai, then 8, 15, 22 and 29 Jan with no coach yet), and Fri 2 PM has had nobody booked in any of its five weeks, which is the opposite of the evidence. Fri 11 Dec stays flex (before the 12 Dec start). Proposed as 137 (a) part 5, only with Deanna's Go: a series-scope action changes only the classes at the slot's own weekday and hour, as Hide already does, and the sheet says so. **Included at Go (7 Dec 2026).** Undoing the Fridays on hosted is separate: either Deanna switches each of the five back to flex from the class itself (none has a booking, so no cancel confirmation), or an authorised one-off hosted write.

**Status:** recorded 7 Dec 2026; Go given 7 Dec 2026 with part 5 included; built in Step 47, migration 401 (`20260834130000`), commit `4483650`. **Amends:** Decision 137.

**Build notes (Step 47).**
- The repeat check sits behind an advisory lock on studio, slot, action and week, so two presses at the same moment queue and the second is refused.
- Part 5: a series counts as running on more than one weekday when its rrule names two days or any of its future classes sits at another weekday or hour. Such a series gets the per-class part of set_series_guarantee, narrowed to the slot's weekday and hour, through a new internal function, demand_weekday_tier_run; the series row is left alone. A one-weekday series goes through set_series_guarantee exactly as before. Classes added to the timetable later take the series' own tier, and the sheet says so.
- There is no studio date-format setting, so "Done {date}" uses the Demand layer's own short date ("7 Dec") in the studio's timezone.
- The sheet now reads its slot from the latest layer (it used to keep the copy it opened with, so a refresh never reached it, which is why the first press looked like nothing had happened).
- The Fridays: the authorised one-off write on 7 Dec put the five Fri 2 PM Reformer Flow classes back to flex. The series row was still core from 12 Dec (the Saturday action set it), so a later Friday would have been made core; a second authorised one-off write the same day split the series, the Fridays into a new flex series of their own and the Saturdays kept on the original, core.

---

## 137 — Timetable demand insights (recorded 6 Dec 2026)

The owner sees, on the Schedule itself, which slots fill, which sit empty, which cost a holding fee for nobody and which members wanted but could not book, with a short list of suggested changes. Every suggestion is one tap to act on and nothing changes on its own. Phase A (Step 45) measured Reform read-only; Phase B (Step 46) builds what is below; Phase C comes later.

- **0. Today (Step 45, read-only).**
  - Real data starts the week of 9 Nov: four full weeks (9, 16, 23 and 30 Nov), and the current week is 7 Dec.
  - About 115 slots a week, of which 11 to 25 ran. 368 of 457 slot-weeks had zero bookings.
  - The waitlist is unused (3 joins, 0 offers). 30 abandoned class checkouts came from 24 members.
  - Holding fees: every core class that did not run paid the ₱400 holding fee with 0 heads, ₱14,400 over the four weeks.
  - 30 of 119 slots switched tier within the four weeks, and 77 of 115 time slots changed coach, so a slot cannot be keyed on its coach or its tier.
  - Nothing records a member opening a class page without booking, or a Book tap the server refused.
  - The staff Schedule has no view toggle beside its Day, Week and Month buttons today (only Show all on Day), so "beside Classes and Pay" in the brief means a new two-way toggle, Classes and Demand; Pay stays its own page (app/staff/pay). Growth today is the Growth section on the Retention page plus the per-class Growth chip on the Schedule (growth_insights, Decision 106).
  - A weekly roll-up of the ledger below over all of Reform's history ran in 109 ms on hosted.
- **1. The ledger.**
  - A slot is weekday × local start hour × class type, in the studio's timezone. The coach is evidence on the sheet, never part of the key.
  - One record per slot-week: the classes of one slot in one week collapse into one row.
  - Booked means any member hold (booked, attended, no-show, reserved, checkout hold) that the member did not cancel themselves. A cancel by staff or by the class not running still counts as demand.
  - The tier (core or flex) is read per week, from that week's occurrence, so a slot that switched tier is judged on each week as it was.
  - A week in which the slot had no class at all (hidden, closed, not scheduled) is left out, not counted as zero.
  - Launch week (the week of 9 Nov for Reform; in general the studio's first week with a member booking) is left out of every rule count and shown separately on the sheet as "Launch week".
  - "The last 4 weeks with data" means the four most recent complete weeks in which the slot had a class, launch week excluded.
- **2. The rules (Phase B: four live, two deferred).**
  - **Flex it.** A slot that was core, and paid the holding fee with 0 heads, in 2 of the last 4 weeks with data. Suggests switching it to flex.
  - **Make core.** A flex slot that reached 3 or more booked in 3 of the last 4 weeks with data. Suggests making it core from the next week that is not yet published or has no bookings.
  - **Promote.** 3 or more distinct members who wanted the slot and did not get it (joined the waitlist, abandoned a checkout, opened the class page without booking, or had a Book tap refused) and the class has 2 or more free seats. Booking the same hour on another day is not counted as wanting the slot. Suggests a push to members.
  - **Consolidate.** A slot with 0 booked in every one of the last 4 weeks with data and no waitlist. Suggests hiding it or merging it into the adjacent hour that does fill, and names the holding fee saved when it is core.
  - **Add a class** and **Move it** are recorded but not built until the two new signals have 4 weeks of data. Intended evidence: Add a class, a slot whose class is full or near full and whose wanted-but-could-not-book count stays at 3 or more for 3 of 4 weeks with no free seat nearby; Move it, a slot whose refused taps and page opens cluster at the adjacent hour while its own bookings stay under 3.
  - A slot shows at most one rule, in this order: Make core, Promote, Flex it, Consolidate.
- **3. The two new signals.**
  - Class-page opens without a booking, and Book taps the server refused (full, outside the booking window, no valid plan and the like, with the refusal code).
  - Written by a fire-and-forget beacon from the member app: the open after the class sheet has rendered, the refusal after book_class has already answered. A slow or failed beacon never delays or changes either.
  - Into an add-only table holding plain ids (studio, member, occurrence), the kind, the refusal code and the time. No foreign key to class_occurrences: a foreign key would take a key-share lock on the class row, which conflicts with book_class's row lock.
  - The writer is service-only, called from a server route that resolves the signed-in member. A signed-out visitor is dropped, not stored. Member app only; the Webflow embed sends nothing.
  - Rows older than 90 days are purged by the existing housekeeping.
  - No change to book_class, member_class_sheet, member_book_list, member_bootstrap, public_schedule, instructor_week or any coach function.
  - Until 4 weeks of signals exist, the strip says "not yet recorded" for them, and Promote runs on waitlist and abandoned checkouts alone.
- **4. The Demand layer on the staff Schedule (owners and managers only).**
  - A two-way toggle, Classes and Demand, beside the Day, Week and Month buttons. Front desk and coaches do not see it, and the data behind it is refused to them at the function, not hidden in the menu.
  - In Demand, each slot is tinted by its average booked over the last 4 weeks with data, and carries a badge for the rule it meets.
  - A bite-size strip above the calendar: bookings this week and the change from last week; wanted but could not book (with "not yet recorded" until the signals exist); flex classes lost with 1 booked; holding fees paid on empty cores; classes that ran out of those scheduled; the busiest window.
  - A "This week's actions" list beside the strip, one line per badge.
  - Tapping a slot opens a sheet: the recommendation in plain words; the evidence lines (each week's booked, tier and coach, launch week shown apart); the coach's core budget used and left this week; the holding-fee line.
  - One-tap actions, each calling an existing function: Make core from {date} (set_series_guarantee with p_applies_from, or set_occurrence_day_tier for one class); Switch to flex (set_series_guarantee with tier flex, or set_occurrence_day_tier); Hide this slot (set_occurrence_visibility); Send a push (opens the push broadcast composer prefilled; push_broadcast_send sends only when the owner presses Send).
  - Nothing applies on its own. Every action writes its evidence (the rule, the weeks, the numbers) to an audit row, and four weeks later the sheet and the actions list show an outcome line: bookings in the four weeks before against the four weeks after.
  - Coach core budgets stay hard limits: Make core is refused by the existing function when the coach is over budget, and the sheet shows the budget before the tap.
- **5. The roll-up.**
  - A weekly service-only job writes the ledger and the rule results into a staff-only summary table, read by the Demand layer and the Growth section. The Schedule reads the table, never the raw bookings.
  - growth_insights (Decision 106) keeps running unchanged. The Growth section on the Retention page becomes the list view of the same actions.
- **6. Phase C (later, not built in Step 46).** A weekly owner email with the top three actions and last week's outcomes; outcome scoring to tune the thresholds.
- **7. Security.** No new anon surface: exactly sixteen functions plus resend_webhook_inbox. The signal writer and the roll-up are service-only; the read functions check is_manager_up with coalesce. The new tables have RLS and grants (the signal table has no client grant at all). Every flag and setting read is wrapped in coalesce. Revokes by OID from public, anon and authenticated.
- **8. Tests.**
  - SQL, on a fixture shaped like Reform (core and flex slots, a slot that switches tier within the four weeks, a coach change inside a slot, a week with no class, a launch week with bookings): each live rule fires when it should and not one week short; launch week is excluded from every count; a no-class week is excluded; a member's own cancel does not count as booked and a staff cancel does; the one-tap actions write their evidence and refuse a coach over budget; the signal writer refuses a client role and drops a signed-out caller; the purge; front desk and a caller with no staff row get nothing; anon sixteen.
  - Node: the beacon fires after render and after the book_class answer and never awaits.
  - Screenshots: the Demand layer, the strip and the slot sheet.
- **9. After deploy.** Embed re-paste: no (the embed sends no signal and shows nothing new). No store build.

**Said out loud.**
- There is no Pay toggle on the Schedule to sit beside. The toggle is Classes and Demand; Pay stays where it is.
- set_occurrence_day_tier takes p_confirm_cancel. Switching a single class to flex that already has bookings goes through that confirmation as today, not around it.
- "Make core from {date}" uses set_series_guarantee's p_applies_from, so earlier weeks are not re-tiered and no one already booked is repriced.
- The brief did not give the intended evidence for Add a class and Move it, nor an order when a slot meets two rules; the wording in part 2 is mine and is the thing to correct before Go if it is wrong.
- Promote rests on waitlist joins and abandoned checkouts until the signals have four weeks of data, and the waitlist is barely used at Reform today, so expect few Promote badges at first.

**Status:** recorded 6 Dec 2026; Go given 6 Dec 2026; built in Step 46, migration 400 (`20260834120000`), commit `2fa16ad`. Phase C not built.

**Build notes and corrections (Step 46).**
- The coach budget is a hard limit only in demand_act. Decision 106(a) says the budget informs and does not block, and set_series_guarantee and growth_apply still do not enforce it; Make core from the Demand sheet refuses over budget with "Raise the budget on their profile first." (PT409).
- The signal writer runs as the signed-in member, not a service role: there is no service-role client in the app. demand_signal_record is granted to authenticated and writes only the caller's own member row at the class's studio; a caller with no member row there writes nothing; anon has no grant. The anon surface stays sixteen.
- There is no housekeeping job, so the 90-day signal purge rides the demand sweep.
- Launch week is the week of studio_opened_on (Reform: 9 Nov 2026).
- The cron runs daily at 16:42 UTC (00:42 Manila), not weekly at one minute past the hour, because step16_test allows at most three job starts in any minute; the sweep still rolls up once per studio per local week.
- Hide hides the class, or for the series every future scheduled class at that weekday and hour.
- Growth gains "Timetable actions this week" above the 106 cards.
- The first hosted roll-up for Reform took 364 ms: 529 slot-weeks, three recommendations (Switch to flex: Mon 6 PM Reformer Power and Thu 7 PM Reformer Burn; Make core: Sat 2 PM Reformer Flow).

---

## 136 — A location has an address (recorded 6 Dec 2026)

A studio enters its street, an optional landmark and its city once, in Settings. The address reaches the email footer, the creator reminder and calendar invites, and the booking confirmation and reminders gain a "Get directions" link to Google Maps.

- **0. Today (STEP 0, read-only).**
  - locations.address (jsonb), latitude, longitude, self_checkin_radius_m, self_checkin_accuracy_cap_m and self_checkin_requires_location already exist. No column is missing.
  - Nothing writes the address. Settings, Studio, "Location & self check-in" (location-panel.tsx) edits only the coordinates, the radius, the accuracy cap and the location switch; the setup wizard and provisioning do not set it.
  - The readers join line1, line2, city, postal_code and country: the email footer (render_email), the creator reminder's {address_line} (creator_reminder_payload_run, " The studio is at …."), the calendar invite location (ics_studio_location, used by the member and instructor events) and the composer preview (email-image-actions.ts). The location panel reads postcode instead of postal_code. Each shows nothing when the address is empty.
  - {where_line} is the room (", in Studio A") in every function that sets it: booking confirmed, class reminder, class moved, shift approved, instructor assigned. Reform's booking_confirmed override does not use it.
  - Neither closure notice has an address. No member screen shows an address; the member app reads latitude and longitude only for self check-in.
  - None of the six templates below uses the {button} marker today.
  - Hosted: Reform's one location has no address and has coordinates (14.4405, 120.9998). It is the only active location on hosted. Reform has its own overrides of booking_confirmed, class_reminder and creator_session_reminder.
- **1. {where_line} stays the room line, unchanged.**
- **2. The address line.**
  - The address is street, landmark if any, then city, joined with ", ", from the locations.address keys line1, landmark and city. One SQL helper builds it, and every reader below uses that helper.
  - It feeds the email footer, the creator reminder's address line and the calendar invite location. The creator reminder keeps its sentence: {address_line} there reads " The studio is at " plus the address plus ".", as today.
  - The keys line2, postal_code and country are no longer printed. The panel writes line1, landmark and city, and reads postal_code (fixing the postcode mismatch), leaving any other key in the jsonb as it is.
  - An empty address keeps today's behaviour: no footer line, no creator sentence, no invite location.
- **3. The directions link, {directions_link}.**
  - A Google Maps search link: from latitude and longitude when both are set, otherwise from the address line. Empty when neither exists, and then nothing prints, not even the label.
  - Rendered as "Get directions": as a button (the [label](url){button} marker) in a template that already uses buttons, and as a plain link line otherwise.
  - Added to the base booking_confirmed, class_reminder and creator_session_reminder, and to Reform's three overrides, by anchored exact replace inside the migration. The migration raises if an anchor is missing, the way the Step 14e build (Decision 121 (a)) and 134 (g) edited overrides. No separate one-off hosted write.
  - The token is added to render_email's known-optional list and to template_sample_context, so a preview shows it and a studio without it loses nothing.
- **4. Settings.**
  - Settings, Studio, "Location & self check-in" gains an Address block above the map fields: Street, Landmark (optional, for example "2nd floor, beside the pharmacy") and City.
  - Saved with the usual Saved notice, by owners and managers only, with the rows-affected check. The panel's existing Google Maps help link uses the same address.
- **5. Security.** No new anon surface: exactly sixteen functions plus resend_webhook_inbox. Any new helper is closed to client roles unless a guarded caller needs it. Every flag and setting read is wrapped in coalesce.
- **6. Tests.**
  - SQL: the address line with all three parts, without a landmark, and empty; the footer, the creator sentence and the invite location from it; the directions link from latitude and longitude, from the address alone, and empty with neither; each of the three base templates and Reform's three overrides prints "Get directions" with a link and prints nothing when the link is empty; the migration's anchors present; anon sixteen.
  - Node: the panel's save keeps the three keys and reads postal_code.
- **7. After deploy.** Once Deanna fills Reform's address, the creator reminder is rendered from hosted, read-only, for the report. Embed re-paste: no (the embed shows no address). No store build.

**Said out loud.**
- The brief named {where_line} as an address reader. It is the room line, so it is left alone and the address travels in its own tokens.
- {address_line} already exists in the creator reminder as a full sentence. It keeps that sentence form there rather than becoming the bare address, so Reform's override text does not change around it.
- The footer printed line2, postal_code and country when set. No hosted location has an address, so dropping them changes nothing anyone has seen.

**Status:** recorded 6 Dec 2026 as Step 44, Go given 6 Dec 2026, built in Step 44, migration 399 (`20260834110000`), commit df195fc. Build notes: no column was added; three internal helpers (location_address_line, location_directions_url, url_component_encode); render_email fills the two tokens from the class's own location, else the primary one. Correction to part 0: Reform's creator_session_reminder override already used the {button} marker, so it gets the button form, as does booking_confirmed (base and Reform), which has a Manage button; class_reminder (base and Reform) and the base creator reminder get the plain link line. The creator reminder shown after Deanna fills the address waits for her to fill it. Deanna, 6 Dec 2026.

---

## 135 — Studio push broadcasts (recorded 5 Dec 2026)

An owner or manager can send a short push to a chosen group of members who have push on and have agreed to marketing, now or at a set time. It is push only: no email goes with it. Members can turn these off without turning off their booking pushes.

- **0. Today (STEP 0, read-only).**
  - Push (Decision 128) is written only beside an email. queue_notification and queue_shift_notice call push_enqueue_run, which writes a push_outbox row for a template on the push_templates list, only when the email row was written, only when the person has a live device token in the studio, with the email's dedupe key plus ":push".
  - The one-minute notifications job runs dispatch_push: it claims due outbox rows, writes one push_deliveries row per live device (unique per outbox row and device), coalesces the same collapse key on the same device within 60 seconds, and posts at most 100 items per request to /api/push/dispatch, signed with the studio's dispatch key from Vault. reconcile_push_sends reads each answer, marks rows sent or failed and revokes dead tokens.
  - The route takes the title from a fixed list per template, and the body from the email's rendered subject or the template's own push sentence. It has no way today to carry a title and message that are not tied to an email template.
  - A tapped push opens its link through the push bridge (components/member/push-bridge.tsx), which the native app loads from the web: a link on the member host opens in the app, anything else in the browser.
  - Weekly-campaign audiences (Decision 112) are saved conditions in campaign_audiences, tested one member at a time by campaign_member_matches. Before the weekly email, campaign_audience_for also excludes no consent, do-not-chase, a bounced address, any studio email in the last 3 days and creator-only members (134 (b)), and gives each member the first audience by priority.
  - Marketing consent (Decision 114) is marketing_opt_in true and marketing_unsubscribed_at empty. A test account (is_test_account, Decision 97 (b)) gets no campaign, sequence or rescue email.
  - Announcements (announcement_posted) email every non-archived, non-demo member when published with notify, skip creator-only members, and do not push (the template is not on the push list).
  - Hosted, Reform: 10 live device tokens on 10 logins; 8 of them members, 2 coaches. 5 members have a token, marketing consent, are not a test account and are not creator-only. 7 pushes sent so far, 7 delivery rows, all sent.
  - There is no Marketing section in the staff app. Campaigns (Decision 50) sits under Selling, and weekly campaigns under Retention.
- **1. Writing a broadcast.**
  - Owner or manager only. The page is "Push" under Selling, next to Campaigns, at /campaigns/push.
  - Title: up to 50 characters. Message: up to 150 characters. Emoji are allowed. Both are counted as the member sees them, and the counter shows what is left.
  - An em dash in the title or message shows a warning ("Members' screens read better without an em dash") and does not stop the send.
  - Optional link, one of: Book, My plan, a plan's buy page (a plan on sale, picked from a list), the shop, Messages, or a custom link, which must be https on this studio's member host. Anything else is refused with "Links must open a page of your member app." With no link, a tap opens Home.
- **2. Who receives it.**
  - One audience per broadcast: Everyone with push on, Active members, Members with no plan, Free class done no plan, a weekly-campaign audience, holders of a chosen plan, or Instructors.
  - Every audience is then limited to members who have push on (a live device token in this studio), have marketing consent (Decision 114, which also covers anyone who unsubscribed), have not turned off "Offers and news" (part 5), are not marked do-not-chase, are not a test account, are not creator-only (134 (b)), and are not deleted or demo rows. A bounced email address does not matter to push.
  - A weekly-campaign audience matches on its saved conditions alone, plus a bounced address excluded as answered. The weekly picker's priority order and its 3-day pause do not apply.
  - Instructors: a coach is included only when they also hold a member row at this studio that passes every rule above. The picker says so under the choice: "Only coaches who are also members with push on and marketing consent."
  - The live count is shown before sending and again on the confirmation sheet.
- **3. When it goes, and the limits.**
  - Send now, or schedule for a date and time in the studio's time zone.
  - Quiet hours are 21:00 to 08:00 studio time, for scheduled and Send now alike. A time inside them moves to 08:00. Send now inside quiet hours is queued for 08:00, and the confirmation sheet says "It is quiet hours, so this will go at 8:00."
  - One confirmation sheet before anything is queued: the title, the message, the audience, the count and the time.
  - At most one broadcast per member in any 24 hours, measured at the moment each broadcast goes out. A member who would break it is skipped for that broadcast and counted as skipped. Only broadcasts count toward the limit; booking and other pushes never do and are never held back by it.
  - At most 3 broadcasts per studio per studio day, counting those sent and those scheduled for that day, not cancelled ones. A fourth is refused with "You can send 3 pushes a day. Pick another day."
  - The preview shows the push on a phone lock-screen frame with the studio's app name, the title and the message.
- **4. Delivery and the broadcast page.**
  - When a broadcast goes out, one push_outbox row is written per member, carrying the broadcast id, and the Decision 128 dispatch and reconcile send it, with coalescing and dead-token handling as today. The broadcast's own title and message travel in the signed push request, a server-only change to the route.
  - The history lists every broadcast, newest first, with its status (scheduled, sending, sent, cancelled) and its numbers:
    - Sent: members the push went out to.
    - Delivered: devices Apple or Google accepted it for.
    - Failed: devices refused, or no answer.
    - Tapped: members who tapped it, recorded once per member when the tap opens the link in the app.
    - Skipped: members passed over by the 24-hour limit, or who no longer qualified when it went.
  - Actions: Duplicate (opens the composer filled in) and, before it goes, Cancel for a scheduled broadcast.
  - Audit rows for sent, scheduled and cancelled, with the title, audience, count and time.
- **5. The member's side.**
  - No email is sent for a broadcast. A member with push off is simply not counted.
  - Profile, under the existing "Push notifications" switch, gains "Offers and news" (on by default while push is on, inside the app only). Turning it off stops broadcasts for that account on every device and leaves booking pushes alone. It is stored on the member row and written through an own-member function with an audit row, as the email marketing switch is.
- **6. Nothing public.** No anon surface changes: exactly sixteen functions plus resend_webhook_inbox. Every flag and setting read is wrapped in coalesce.
- **7. Tests.**
  - SQL: each audience; consent, push on, Offers and news off, do-not-chase, test accounts, creator-only members and unsubscribed members excluded; a coach counted only with a consenting member row; a weekly-campaign audience on its conditions with bounced excluded; the 24-hour limit (a second broadcast skips the member and counts them); the fourth broadcast of the day refused; a time in quiet hours moved to 08:00, Send now included; Cancel; outbox and delivery rows by broadcast; a tap recorded once; front desk, coaches and outsiders refused; anon sixteen.
  - Node: the 50 and 150 character limits counted as the member sees them, the link allow-list, the em dash warning.
  - Screenshots: the composer, the phone preview and the history with numbers.
- **Said out loud.**
  - "Delivered" means Apple or Google accepted the push for the device. Neither tells us it was shown on screen.
  - Do-not-chase excludes a member from every broadcast audience (Deanna, 5 Dec 2026). A bounced address is excluded only for a weekly-campaign audience, as answered; for every other audience a bounced email does not stop a push.
  - Quiet hours are new. Nothing else in the app has them, and booking pushes are not affected.
  - Announcements stay email only and unchanged.
  - Tap recording is web code that the app already loads, so no native rebuild and no store build.
  - The member app and the Webflow embed: nothing here touches public_schedule or the embed, so no re-paste.

**Status:** recorded 5 Dec 2026; Go given 5 Dec 2026 with one amendment (do-not-chase excludes a member from every audience). Built in Step 37 (migration 393, commit `9ae4108`), 5 Dec 2026. "Active members" is built as members with a current plan (active, trialing or past due), the weekly-campaign has_plan rule. **Reuses:** Decisions 128 (the outbox, dispatch and reconcile), 112 (audiences), 114 (consent), 97 (b) (test accounts), 134 (b) (creators are not members). Deanna, 5 Dec 2026.

---

## 134 — Creator Collab: a year-round programme for content creators, in monthly rounds (recorded 4 Dec 2026)

A studio can run a creator programme: it invites applicants to one free class, they post about it, and each month the studio picks winners. It is a tenant-level feature any studio can run; Reform is the first. Three builds, listed here so the shape is settled once. **Build A is Step 27.** B and C are recorded, not built.

- **0. Today.**
  - Reform collects creator applications on a Webflow form and keeps them in a spreadsheet. Nothing in Studiior knows a creator.
  - The pieces this reuses already exist: hidden classes (hidden_from_members, Decision 116), plan restrictions by class type, staff-only plans, the complimentary grant (121), the lead row (125), the token link (90 (a), 118), the roster check-in and the booking confirmation and class reminder emails.
- **1. Campaigns.**
  - A campaign has a name and a status: open, paused or closed. Paused stops new invites and new bookings; closed also ends every invite link.
  - Settings, each with its default: free classes per creator 1 (once for the whole programme, not per round); monthly seat cap 24; selection day 5; posting deadline 7 days after attending; insights deadline 7 days after posting; winners per round 3; prize pack 10 classes valid 30 days; required deliverables reel and feed post; judges (staff user ids, Reform: the owner only); the rubric Content quality 30, Shows the studio 25, Fit and voice 20, Engagement rate 15, Reliability 10; an optional not-selected promo code.
  - A rights and disclosure paragraph, shown on the invite and on the submit page. Default: "Your posts carry Instagram's paid partnership or collab label. {studio} may reshare them with credit to you. Your insights are used only to score your entry and are never published."
  - Validation in the database: cap, free classes, winners and prize count are whole numbers of at least 1; selection day 1 to 28; deadlines 1 to 60 days; rubric weights are whole numbers adding to 100; every judge is staff of the studio; the promo code, when set, exists at the studio. Every read is wrapped in coalesce to the default.
- **2. Rounds.**
  - A round is a calendar month in the studio's time zone. A creator session belongs to the round of the month it starts in.
  - Each round has a seat cap on creator-session bookings: the campaign's monthly cap, editable per round (this month and next month from the campaign page).
  - Creators book first come first served until the cap. A full round shows "{Month} is full. {Next month} opens {date}." on the creator page, where {date} is the 1st of the month before {Next month}. Because next month always opens on the 1st of this one, a full current month reads "{Month} is full. {Next month} is open now."; the "opens {date}" form shows when next month is full too and the month after is not open yet.
  - Next month's sessions are bookable from the 1st of the current month, so a December creator books January from 1 December. The cap counts per month, so January's 24 is separate from December's.
  - Selection is on the selection day of the following month (Reform: 5 January 2027 for December). Selecting closes the round. Build A stores the round and shows its selection date; the selecting itself is Build C.
- **3. Applicants.**
  - Stored: name, email, Instagram handle, follower count, sample link, collab style, pitch (notes), applied date, and a needs-review flag with its reason.
  - Follower count is optional at import. The creator enters or confirms it on their page; staff can edit it.
  - Each applicant links to a member row by email (normalize_email_key), or to a new lead row with source creator_collab when there is none (the Decision 125 pattern). One applicant per campaign per member. A new lead becomes an active member the moment the tryout is granted, by the existing rule that any membership activates a lead (Decision 15); this is kept, not special-cased.
  - Human decisions are stored, each with who and when: invited, winner (with its round), not_selected, withdrawn, and an eligibility override (on or off, with a reason).
  - Everything else is derived, never stored: booked, attended, no_show, submitted, scored, all read from bookings and (Builds B and C) deliverables and scores.
  - Eligible means: not withdrawn, not not_selected, not a winner of any round, unless the override says otherwise. An applicant who did not get a seat or was not picked in a round stays eligible.
- **4. CSV import.**
  - Staff upload a CSV and map columns. Reform's Webflow export (Date, IP Address, Name, Instagram, Email, Link, type of collab, Pitch) maps by itself: Date to applied date, Name, Instagram to handle, Email, Link to sample link, type of collab to collab style, Pitch to notes. IP Address is not imported.
  - Instagram becomes @handle: a profile URL, an @ or a bare name, with the query string and trailing slash removed, lowercased. A reel, post, story or other non-profile URL in that column is flagged, not mapped.
  - Duplicates by email or by handle within the file keep the newest row by Date and are listed in the report.
  - Rows with an invalid email, a missing handle or a flagged Instagram field are imported with needs review and its reason, and listed. No row is dropped silently.
  - Re-importing the same or a longer export adds only new rows (matched by email or handle to an applicant already in the campaign) and reports how many it skipped. It never overwrites a staff edit.
- **5. Creator sessions.**
  - A staff "Creator session" switch on any class occurrence with no bookings (manager-up, audited). On: the class is hidden from the public schedule and the embed, closed to members and guests, and tagged to the campaign (class_occurrences.creator_campaign_id, with hidden_from_members set).
  - Tier, capacity, roster, reminders, finalisation and coach pay stay exactly as for any class: the normal ladder from the instructor term sheet, priced on heads like any class.
  - Switching back is allowed while the class has no creator bookings that are not cancelled. Switching on is refused on a class with any booking that is not cancelled.
- **6. The tryout credit.**
  - Each campaign gets one hidden ₱0 plan, "{campaign} tryout", staff only, with the free-class count as its credits, created with the campaign.
  - It has no expiry while the campaign is open, and it ends when the campaign closes.
  - Its restriction is the campaign (restrictions.creator_campaign_id): it books only that campaign's creator sessions, and nothing else books them.
  - It is granted on invite through the complimentary path (grant_complimentary_membership, reason "Creator Collab invite"; it has no _run twin, and creator_invite is already manager-up, so its guard passes for the same caller), once per applicant. A re-sent invite never grants again.
  - Booking uses book_class and the credit as any plan does, plus the round's cap check under the class row lock. The credit is spent once: one creator booking per applicant for the programme while the free-class count is 1. A late cancel or no-show keeps the credit spent, as for any credit.
- **7. The invite link.**
  - A personal token link, {member host}/creator/{token}, stored hashed (the 90 (a) and 118 pattern). It stays valid while the campaign is open and can be re-sent. The raw token is never stored, so a re-send makes a fresh link; earlier links keep working until the campaign closes.
  - Opening it before sign-in shows the studio name, a short line about the invitation, an email field and one button, "Send my sign-in link". It cannot show the creator's first name: resolving the token before sign-in would need a new anon function. The reply is the same whether or not the email is invited, so the page tells nobody who applied. That emails a one-tap sign-in link to the applicant's own address (Supabase email sign-in, the auth callback the member app already has). Tapping it signs them in with no password, and an authenticated function (creator_claim) binds the token to that login, checking the email matches the applicant. It works again on any device.
  - Signed in through it, the creator sees a campaign-only view at /creator:
    - this month's creator sessions with seats left, or the "full" line and next month's sessions once they open;
    - their booked session, with cancel as for any booking;
    - what is done and what is next, and by when, in the studio's time zone ("Attend your session by…", then from Build B "Post your reel and feed post by…");
    - a follower count field;
    - the waiver, if not signed, because booking requires it (the existing waiver gate in book_class);
    - the rights and disclosure paragraph.
  - A creator who is already a member keeps their normal member app; /creator is one more page for them.
- **8. Staff: Creators.**
  - A new section under Staff, manager-up: the campaigns list, and New campaign with the settings in part 1.
  - The campaign page shows the current round (month, cap, seats taken, selection date), next month's cap, and the funnel: applied, invited, booked this round, attended, submitted, scored, winners this round.
  - The applicant table filters and sorts by any column: name, handle, followers, status, round, session, deadlines, deliverable links, average score, needs review. Before Builds B and C the deliverable and score columns read "None yet".
  - Bulk actions: invite, re-send invite, mark not selected, withdraw. Edit a row: follower count, the needs-review flag, the eligibility override.
  - Attendance comes from the existing roster check-in; nothing new is marked.
- **9. Emails, Build A.**
  - creator_invitation: the personal link, the rights paragraph and how the months work, in the member voice, signed "See you at the reformer!🎀" then "RPC Studio".
  - Creator bookings send the existing booking confirmation and class reminder templates, unchanged.
- **10. Build B, not built now.** Deliverables, reminders and insights: the creator submits reel and feed post links by the posting deadline, then insights (reach, plays, likes, comments, saves, shares) by the insights deadline; reminders before each deadline; staff see links and insights in the table.
- **11. Build C, not built now.** Scoring and winners: judges score against the rubric; a leaderboard per round; Select winners for a round (closes it, stores winner with round); the prize pack granted as a complimentary plan; the per-visit reel; winner and not-selected emails (the latter with the promo code when set).
- **12. Security.**
  - Every new table has RLS on and a grant: staff of the studio read and write through manager-up policies; a creator reads only their own applicant row through an authenticated function guarded by auth.uid() with coalesce.
  - No new anon function. The invite page renders from a server action that passes the token to an authenticated or token-scoped path only after sign-in; before sign-in it shows only static text and the send button, which calls Supabase's own email sign-in. The anon list stays exactly sixteen plus resend_webhook_inbox.
- **13. Tests.** Campaign settings validation; monthly rounds (cap per month, next month bookable from the 1st, the full state, a round's selection date, unselected carry over, a winner not eligible again); CSV import on a Reform-shaped fixture (mapping, handle normalisation, duplicates, needs-review rows, idempotent re-import); the invite grants the tryout plan with the right restriction, once; a creator books only their campaign's creator sessions, and only once; members and guests cannot see or book a creator session (app, public schedule and embed); the switch is refused on a class with bookings; derived statuses from booking states; roster attendance feeds the table; the eligibility override; anon count sixteen.
- **Said out loud.**
  - "Signs the creator in with no password." Studiior has no passwordless path today: every token link (90 (a), 118) ends in "Choose a password", and the app has no service-role client to mint a session. This records an emailed one-tap sign-in link, which adds one email tap but needs no new anon function and no service role. The alternative, Supabase anonymous sign-in, needs a hosted auth setting, widens authenticated to visitors with no account, and leaves the creator with nothing to sign back in with. Recommend the email link.
  - Creator sessions reuse hidden_from_members, so book_class's class_hidden refusal already closes them to members and guests. To let the tryout plan in, book_class is re-issued byte-faithfully with one branch: a creator session is bookable only with that campaign's tryout plan, and the round cap is checked there under the existing row lock. Plan restrictions gain a new key, creator_campaign_id, beside class_type_ids.
  - "Selecting closes the round" and the selection day are recorded now so Build A stores rounds correctly; the selecting is Build C.
  - The brief says paused or closed without saying what paused does. This records paused as no new invites and no new bookings, with existing bookings standing.
  - Paused, as built: invites and new creator bookings are refused, existing bookings stand, and the creator page says "Creator Collab is paused for now." Closed: invite links stop working, the tryout ends, and the campaign can no longer be chosen for a creator session.
  - In the Schedule class popup, the Visible to members card is not shown while a class is a creator session, because its visibility is fixed; switching the session off brings the card back.
  - A creator who opens the sign-in link for the first time gets Supabase's "Confirm signup" email rather than "Magic Link", because Supabase sends that one to an address with no login yet. It signs them in and lands on the same page.
  - The session handoff (claude/HANDOFF_2026-10-28.md) lives in the Cowork project, not on disk, so it was not read for this decision.

**Go, 4 Dec 2026: the sign-in path.** Deanna chose the path as recorded in part 7, with no service-role key. The creator_invitation button opens {member host}/creator/{token}, and "Send my sign-in link" sends Supabase's own sign-in email. A one-tap button inside the invitation itself was weighed and set aside: it needs the service-role key on the server to create the link, which the app does not hold. Deanna raises the hosted email-link expiry to 24 hours in the Supabase dashboard and pastes the Magic Link template (supabase/templates/magic_link.html, project-wide like the other auth templates, so it names no studio) into Supabase's Email Templates.

**Status:** Go 4 Dec 2026. Build A is Step 27; Builds B and C to follow. **Amends:** Decision 116 (a hidden class can now be a creator session), the plan restrictions (a new key). **Reuses:** Decision 90 (a), 118, 121, 125, 132 (staff-only plans), the roster check-in, booking_confirmed and class_reminder. Deanna, 4 Dec 2026.

---

## 134 (a) — Creator sessions run like flex (amendment, recorded 4 Dec 2026)

A creator session is always a flex class with its own minimum of creators, decided at the studio's flex cut-off like any flex class, with creator wording on the two flex emails.

- **0. Today.**
  - Switching a class to a creator session (134 part 5) leaves its tier and minimum as they were. The six creator sessions on hosted (one campaign, none booked) all happen to be flex with Reform's minimum of 2, so they are already decided at 8 PM the night before.
  - A tryout booking is a class_pack booking on a hidden ₱0 plan. It is not a Decision 133 join (that needs a staff_only plan), so it already counts in occurrence_paid_count_run, the cut-off count and the start headcount.
  - A creator booking on a flex class gets the member flex emails today: flex_booking_pending ("We'll email you by…") and flex_booking_not_confirmed ("Your credit is back…"), and the two rescue emails (flex_rescue_2days, flex_rescue_final), which point to the member Book list where creator sessions do not show.
  - A class cancelled for not filling cancels its bookings and returns the credit (cancel_occurrence). creator_round_taken_run counts only live bookings, so the seat in the month's cap comes back with it.
- **1. The minimum.**
  - A new campaign setting, "Creator session minimum": a whole number of at least 1, default 2, read in coalesce. Shown in the campaign Settings beside the monthly cap, with the helper "A creator session runs when this many creators have booked by the flex cut-off."
  - Changing it updates every creator session of that campaign that is scheduled, not yet decided and not yet started, with the 21 (e) re-latch (clear reached-minimum, latch again if the paid seats already meet the new minimum).
- **2. Switching on and back.**
  - Switching on saves the class's own flex, minimum_bookings and guarantee_tier once in a new column (class_occurrences.creator_tier_saved), then sets flex on, the minimum to the campaign's, and the tier to flex, whatever it was before, with the same 21 (e) re-latch.
  - Switching back restores exactly the saved three and clears the column. A day tier override saved before (day_tier_saved) is left as it was.
  - Switching on is refused, with a sentence, when the studio does not run flex classes ("Creator sessions run as flex classes. Turn on Flex classes in Settings first."), when the class is already decided at its cut-off, or when its flex cut-off has passed ("Too late for this one: its flex cut-off has passed."). The existing refusals stand (a booking, a private session).
  - While a class is a creator session, the day tier switch (21 (b)) refuses it ("A creator session is always flex. Switch off Creator session first.") and the popup does not show the Day tier card. Any timetable edit that rewrites the tier or minimum of future classes (the series flex edit, "Apply the minimum to future classes" 21 (c)) skips creator sessions.
  - The Creator session card's line becomes "For {campaign} creators only, as a flex class: it runs when {n} creators book by the flex cut-off. Hidden from members, the public timetable and the embed. Coach pay as for any flex class."
- **3. The normal flex rules, unchanged.**
  - Decided at the studio's flex cut-off (Reform: 8 PM the night before) by sweep_commitments. Decision 129 "Coach is in" applies as to any flex class: after a running class with the same coach it is held open (minimum 1 until its final cut-off), confirmed with one paid booking at the cut-off, and 129 (a) reopening applies.
  - A tryout booking is a paid seat for the minimum, the cut-off count (booked_at_cutoff) and the pay heads, as today. Pay follows the term sheet ladder for a flex class; a class that does not run pays ₱0 (flex_unmet_pay_cents).
  - A held-open creator session confirms on the first booking, so that creator gets the ordinary booking confirmation, never the waiting email (129 part 2).
- **4. Creator wording.**
  - Two new templates, chosen instead of the flex ones whenever the class is a creator session, with push twins (Decision 128). They sit with creator_invitation under Creator Collab in Settings, Communications, editable there like any template, with Reform's overrides signed "See you at the reformer!🎀" then "RPC Studio".
  - creator_session_pending, on booking under the minimum. Subject "You're booked for {time} on {date}". Body: "Hi {first_name}," then "You're booked for {time} on {date}. We're waiting for a few more creators to join and will confirm by {cutoff}." then "Your creator page: {creator_url}". Push: title "You're booked", body the sentence.
  - creator_session_not_running, when the minimum is not met at the cut-off. Subject "{time} on {date} isn't running". Body: "Hi {first_name}," then "Not enough creators joined {time} on {date}, so it will not run this time. Your free class is still yours, so pick another session." then "Pick another session: {creator_url}". Push: title "Session not running", body the sentence, opening /creator.
  - {time} and {date} in the studio's clock and time zone ("10:00 AM", "Sunday 6 December"); {cutoff} is "8:00 PM on Saturday 5 December"; {creator_url} is {member host}/creator.
  - The confirmation (flex_booking_confirmed, the "going ahead" email when the minimum is reached) and the class reminder stay as they are.
  - The two rescue emails are not sent for creator sessions: they ask the member to move to another class on the Book list, which a creator cannot use.
- **5. Cancelled.**
  - A creator session cancelled for any reason (minimum not met, or by staff) returns the creator's free class (the tryout credit) and their seat in the month's cap, through the existing cancellation. The creator can book another session at once, subject to the cap and the month rules.
- **6. The creator page.**
  - A pending booking shows "Waiting for {n} more" on the Your session card, where {n} is the minimum less the paid seats, from the same count the member chip uses. A confirmed booking shows "✓ Session confirmed". A held-open session with no other booking shows nothing extra, because it confirms on the first booking.
  - Each session in the "Pick your free session" list shows its seats left as today.
- **7. Hosted.**
  - The migration stamps creator_tier_saved on every existing creator session with its current values and sets the minimum to its campaign's (2). For Reform's six sessions nothing a creator or coach sees changes.
- **8. Tests.**
  - Switching on makes the class flex with the campaign minimum and saves the original; switching back restores tier and minimum exactly, for a core, an always-runs and a flex class.
  - The refusals: a studio without flex, a decided class, past the flex cut-off, the day tier switch on a creator session.
  - Changing the campaign minimum updates undecided future sessions only.
  - One creator booking is pending and queues creator_session_pending with its push; a second confirms it.
  - Not met at the cut-off: the class is cancelled as minimum not met, the tryout credit is back, the month's cap seat is free again, creator_session_not_running and its push are queued, and no flex_booking_not_confirmed or rescue email is.
  - A tryout booking counts in occurrence_paid_count_run, booked_at_cutoff and the pay heads (₱900 for 2 pax on the term sheet ladder).
  - Decision 129: a creator session straight after a running class with the same coach is held open at the cut-off and confirms on the first creator booking.
  - The creator page shows "Waiting for 1 more" on a pending booking.
- **Said out loud.**
  - The brief says "campaign-level overrides of the flex templates". This records them as two creator templates used for every creator session, editable in Communications, rather than text fields on each campaign. If a second campaign ever needs different words, campaign fields can be added then.
  - The member chip reads "{n} more to go"; the creator page uses the brief's "Waiting for {n} more".
  - Not sending the rescue emails to creators is not in the brief. It is recorded because they would send a creator to a Book list with no creator sessions on it.
  - The first hosted session (Sunday 6 December, 10:00 AM) is decided at 8 PM on Saturday 5 December. With fewer than 2 creator bookings by then it will not run. That is true today too; this decision only changes the wording the creators get.

**Amended by 134 (f):** creator sessions are never held open or confirmed under Decision 129; part 3 bullets 1 and 3 and the part 8 Decision 129 test are replaced.

**Status:** recorded 4 Dec 2026, Go given 4 Dec 2026, built in Step 28, migration 385 (`20260833970000`). One migration: a campaign column (creator_min_bookings), a class_occurrences column (creator_tier_saved), set_creator_session and creator_campaign_save extended, the two templates with Reform's overrides and push entries, and byte-faithful re-issues of the functions that pick the flex emails (queue_booking_notifications, queue_occurrence_cancelled, sweep_flex_rescue, push_templates) and the timetable edits that must skip creator sessions (set_occurrence_day_tier_run and the series and minimum edits), _run twins kept. No new anon surface (sixteen plus resend_webhook_inbox). The embed needs no re-paste. No store build. **Amends:** Decision 134 (part 5), 21 (b), 21 (c). **Reuses:** Decision 21, 21 (e), 22, 129, 129 (a), 128, 81b, 133.

---

## 134 (b) — Creator deliverables, reminders, insights, and creators are not members (amendment, recorded 5 Dec 2026)

After a creator's session, the creator submits what the campaign asks for and their insights from the creator page, staff see it all with a derived status, reminders go out on their own, and a creator is never counted or emailed as a studio member. Nothing here picks winners; that is Build C.

- **0. Today (STEP 0, read-only).**
  - Reform's campaign "Creator Collab 2026-2027": posting_days 7, insights_days 7, creator_min_bookings 2, monthly_cap 24 (no per-month rows in creator_rounds), selection_day 5, winners_per_round 3, prize 10 classes for 30 days, free_classes 1, deliverables reel, feed_post and story. 75 applicants, none invited, no tryouts, no creator bookings, 8 future sessions, all in December.
  - Applicants live in creator_applicants, invitations in creator_invite_tokens (sha256) and creator_applicants.invited_at, tryouts in creator_campaigns.tryout_plan_id (a hidden ₱0 class_pack plan with restrictions.creator_campaign_id) and creator_applicants.tryout_membership_id, creator bookings in bookings on class_occurrences with creator_campaign_id set. A session is attended when its booking is attended.
  - creator_applicant_rows derives a status today (applied, invited, booked, waitlisted, late_cancelled, attended, no_show, winner, not_selected, withdrawn); the funnel's submitted and scored are fixed at 0.
  - An invite makes a lead member (source creator_collab, no marketing consent); the tryout grant makes it active through the Decision 15 trigger membership_activates_lead, which only ever moves lead to active. The tryout is complimentary with no expiry, so after the class it stays an active membership with 0 credits. A creator therefore stays status active for good and lands in member counts, health, the drifting lists, convert_book_first, keep_drifting, the "new member stalled" and anniversary brief insights, challenge_opening and the members list. On hosted today there are 0 such members.
  - Browser uploads (migration 329, lib/browser-image.ts over lib/image-shrink.mjs) shrink by pixels only; nothing caps bytes. No member uploads from the browser today (message attachments go through a server action).
  - supabase/templates/recovery.html says "This link expires in 1 hour."; magic_link.html already says 24 hours; confirmation.html and email_change.html carry no expiry sentence. One dashboard setting covers all four; Deanna set it to 24 hours. supabase/config.toml has otp_expiry = 3600.
  - When next month's round is open and has no creator sessions yet, the creator page shows the month with "No creator sessions on the timetable yet."
- **1. Deliverables.**
  - After a creator attends a creator session, two steps fall due, in order: the post, then the insights.
  - The post is every item on the campaign's deliverables list (creator_campaigns.deliverables), not a fixed pair. reel and feed_post are each one Instagram link; story is one screenshot. Every item on the list is required before the post counts as submitted. Reform: a Reel link, a feed post link and a story screenshot.
  - The post is due posting_days (coalesce 7) after the attended session's date in studio time, by the end of that day.
  - Insights open once the post is submitted and are due insights_days (coalesce 7) after the day the post was first submitted, studio time, end of day. Insights are up to 4 screenshots, at least 1 to submit, plus optional whole numbers: views, reach, likes, saves, shares.
  - A link must be an instagram.com URL whose path is a reel (/reel/ or /reels/) or a post (/p/), with or without www; anything else is refused with "That doesn't look like an Instagram link."
  - Screenshots (story and insights) are jpeg, png or webp, shrunk in the browser to at most 1600 px and stepped down in quality until under 1 MB, and uploaded browser to bucket into a private bucket creator-uploads under {studio}/{campaign}/{applicant}/. The bucket refuses anything over 1 MB or of another type.
  - The creator can edit either step until the round's selection day: from the start of that day, studio time, both are locked ("Submissions for {Month} closed on {selection day}."). The round is the month of the attended session; its selection day is selection_day of the following month. Every save keeps the first submitted time.
  - Stored in creator_deliverables (one row per applicant and step: kind post or insights, reel_url, post_url, the five numbers, first_submitted_at, updated_at, fix_note, fix_requested_at, fix_requested_by) and creator_uploads (one row per screenshot: deliverable, kind story or insight, storage path, bytes, uploaded_at). RLS: a creator reads and writes only their own (through creator_applicants.member_id and members.user_id, null-safe exists()); staff of the studio read. Writes go through the functions below.
- **2. Statuses are derived, never stored.**
  - lib/creator-status.mjs and a matching SQL function creator_status_run(applicant_id) return exactly one of: imported, invited, signed_in, booked, attended, no_show, post_due, posted, insights_due, insights_in, overdue_post, overdue_insights, not_selected, withdrawn.
  - In order of precedence: withdrawn and not_selected (stored decisions); then, with an attended session, insights_in (insights submitted), overdue_insights (past the insights due day with none), insights_due (post in, insights not yet), posted (post submitted today), overdue_post (past the post due day without a complete post), post_due (from the day after the session), attended (the session day itself); then no_show (no_show or late_cancelled booking, nothing live); booked (a live booking: booked, pending_payment or waitlisted); signed_in (the applicant's member has a login); invited (invited_at set); imported.
  - A stored winner keeps showing its deliverable status until Build C adds the winner states.
  - Overdue means past the due day with nothing complete submitted. No automated penalty; Deanna judges.
  - The same function feeds the creator page, the staff table, the funnel and the reminder sweep. Node tests run lib/creator-status.mjs and the SQL against the same fixtures.
- **3. Reminders and receipts.**
  - Five templates through the existing queue, each with its per-email switch, default wording plus Reform's overrides in RPC voice (warm, no em dashes, "See you at the reformer!🎀" then "RPC Studio"), and a push twin opening /creator:
    - creator_post_reminder: two days before the post due day and again on the due day, only while the post is not complete.
    - creator_insights_reminder: the same for insights.
    - creator_post_received: on first submission of the post; a short thank-you, when insights are due, and the selection day.
    - creator_insights_received: on first submission of the insights; thank-you and the selection day.
    - creator_fix_requested: when staff ask for a fix (part 5), with the note.
  - Nothing is sent about a step once it is in. A received email is sent once (first submission), never on edits.
  - One sweep, sweep_creator_reminders(now), runs in the existing every-minute studiior-notifications group. For each studio it acts once per studio-local day at 10:00, shifted by quiet hours, and dedupes on queue keys (applicant, step, due day, which reminder), so each reminder goes at most once.
- **4. The creator page.**
  - A status line at the top: "Book your session", "Post due Sat 19 Dec", "Post overdue since Sat 19 Dec", "Insights due Sat 26 Dec", "Insights in. Winners are chosen on 5 Jan." and the like, from the derived status.
  - Under the session card, "Your post": the due line, one field per deliverable (Reel link, Feed post link, Story screenshot), Submit; once in, the links and the story thumbnail with "Edit".
  - "Your insights" opens only once the post is in: the due line, up to 4 screenshots with remove, the five number fields, Submit; once in, the thumbnails and numbers with "Edit".
  - After the selection day both show read-only with the closed line.
  - When next month's round is open and has no creator sessions yet, the booking section shows "{Month} sessions will be posted soon." instead of the empty month.
- **5. Staff, People, Creators.**
  - The applicant table gains a Status column from creator_status_run with chips, and a filter for each status. The funnel counts every status.
  - The applicant panel shows the post links (new tab), the story and insights screenshots as thumbnails (full size on tap, signed URLs), the numbers, the submitted and updated times, and any fix note with its time.
  - "Needs a fix" (desk-up, as asked) takes a note, stores it on the deliverable with the time and who asked, writes an audit row, and sends creator_fix_requested. The status is unchanged. The /creators screens stay manager-up (Decision 134), so in practice a manager or owner presses it; a desk-up check in the function means it can move to the desk later without a migration.
  - "Export CSV" of the table as filtered: name, email, handle, followers, status, session date, post links, story and insights present, the five numbers, submitted times.
- **6. Creators are not members.**
  - A creator-only member is a member whose only memberships, live or past, are campaign tryout plans (membership_plans.restrictions ->> 'creator_campaign_id' not null), with at least one. Drop-ins and guest passes do not change it; a membership on any other plan does, from that moment, and the member counts as new then (joined from that day for the readers below).
  - member_is_creator_only(member_id), SECURITY DEFINER, internal (not callable by clients), coalesced to false.
  - member_plan_overview gains a creator_only column. Every reader below leaves creator-only members out:
    - Counts and tiles: dashboard_kpis (active members, came in 30 days, joined this month, at risk), dashboard_health, dashboard_tasks (never invited to the app), dashboard_facts (the member spend rank).
    - Member health: refresh_studio_health skips them and member_health returns no band for them, so they are never new, drifting or at risk.
    - Retention: retention_board and everything reading it (retention_counts, retention_unconverted_count), retention_outcomes.
    - Weekly and one-off campaign audiences: campaign_audience, campaign_audience_for (and so sweep_weekly_campaigns).
    - Convert and keep: convert_keep_sweep (convert_book_first, the drifting tasks and keep_drifting).
    - Growth: growth_insights "members to nudge".
    - Daily money check: daily_money_check lines about members.
    - Morning Brief: generate_morning_brief (new member stalled, anniversary, retention risk, challenge opportunity).
    - challenge_opening: queue_challenge_opening.
    - members_list: left out of every chip and of the default list; a new chip "Creators" shows them, with its count.
  - The ₱0 tryout is never a conversion: dashboard_free_first_kpi, dashboard_free_first_members, dashboard_guest_kpi, guest_pass_report and free_first_report count "converted" only on a membership that is not a campaign tryout.
  - notification_wanted refuses, for a creator-only member: convert_*, keep_*, challenge_opening and announcement emails (on top of the campaign consent they already lack). creator_* emails and the booking and class emails about their own creator sessions still go.
  - The Decision 15 trigger is unchanged: a creator still needs status active to book.
  - Each function above is re-issued byte-faithfully from its newest definition with the exclusion added; _run twins kept.
- **7. Auth email wording.**
  - supabase/templates/recovery.html says "This link expires in 24 hours." to match the dashboard setting. supabase/config.toml otp_expiry = 86400 so local matches hosted. Deanna re-pastes recovery.html in the Supabase dashboard (Authentication, Email templates, Reset password); it is the one file.
- **8. Not in this build.**
  - Winners, scores and ending a round are Build C.
  - The dashboard links /members?filter=can_book, attended_30d, joined_month and payment_failed fall through to every member in members_list today. That is a separate follow-up, not this build.
- **9. Tests.**
  - test/creator_deliverables_test.sql: every status in order; due days in studio time across a month boundary; link validation; the post-first rule; every deliverable on the list required; the lock from the selection day; each reminder once per day per kind and never after submission; received sent once; Needs a fix (desk-up only, audited, status unchanged); a creator-only member left out of each reader in part 6, one assertion per reader, and back in once they buy a real plan; RLS: a creator cannot read another creator's deliverables or uploads, staff can.
  - Node: lib/creator-status.mjs against the same fixtures as the SQL; the link validator; the quality step-down landing a large image under 1 MB; the page and staff copy without em dashes.
- **Said out loud.**
  - The brief listed reel and feed post only; Deanna widened it to the campaign's list (5 Dec), so story is a screenshot and required at Reform.
  - "Editable until the selection day" is read as locked from the start of the selection day, studio time.
  - attended and posted each last one day (the session day, the post day) so the creator sees the step land; the day after, post_due and insights_due take over. late_cancelled shows as no_show and waitlisted as booked, so the list stays the fourteen asked for.
  - Needs a fix is desk-up in the function as asked, while the screen stays manager-up from Decision 134.
  - A member who was already a member and becomes a creator is not creator-only: they have their own memberships.
  - New anon surface: none. Every new function is authenticated (creator-own or staff, each guarding itself) or internal. The anon count stays sixteen plus resend_webhook_inbox.
  - No store build: the store apps load the hosted pages. The Webflow embed is not touched and needs no re-paste.

- **Built as (Step 30), noted where it differs from the record above.**
  - daily_money_check is not re-issued. Its lines about members are data integrity checks (an active plan still marked lead, a double booking, a booking in a cancelled class, attending without a waiver, a covered booking reported as owing), and each is as wrong for a creator as for anyone; leaving creators out could only hide a real problem.
  - Three refusal reasons beyond the four named: creator_incomplete (an item on the list missing), creator_bad_upload (a path outside the creator's own folder or not in the bucket) and creator_bad_number (a number that is not a whole number, 0 or more). Each comes back as one sentence on the page.
  - The storage policies need to know whether a path or a deliverable is the caller's own, and a creator cannot read creator_applicants under RLS. Three small SECURITY DEFINER helpers answer that (creator_applicant_is_mine, creator_deliverable_is_mine, creator_upload_path_is_mine), executable by authenticated, each answering only about the caller's own rows, null-safe.
  - "Counts as new from that moment": a trigger on memberships (memberships_creator_joins) sets members.joined_on to the studio's today when a creator-only member gets a membership on any other plan, with one audit row (member.creator_joined). guard_member_self_update is re-issued with one branch that lets that trigger write joined_on under its own transaction flag, so the member self-update rule is unchanged.
  - creator_applicant_rows, creator_campaign_overview and creator_home are re-issued to read the status and deliverables from creator_progress_run; the funnel adds Post in and Insights in, and counts every status.
  - The node step-down test models the JPEG encoder's size by quality and scale; the real canvas encoder was checked in the browser (a 48 MB noise PNG landed as a 707 KB JPEG).

**Status:** recorded 5 Dec 2026, Go given 5 Dec 2026, built in Step 30, migration 386 (`20260833980000`). One migration (the two tables, the bucket and its policies, creator_status_run, member_is_creator_only, creator_submit_post, creator_submit_insights, creator_request_fix, sweep_creator_reminders, the five templates with Reform's overrides, member_plan_overview with creator_only, and the readers in part 6 re-issued), the app pages, and recovery.html and config.toml. **Amends:** Decision 134 (parts on deliverables, statuses and the funnel), Decision 15 (readers, not the trigger), Decision 21, 22 and 97 (b) (the email gate). **Reuses:** migration 329 uploads, the notification queue and push twins, studio_today, quiet_hours_shift.

---

## 134 (c) — Scoring, winners, the prize, the per-visit Reel, and staying in the running (amendment, recorded 5 Dec 2026)

Each month the owner or a manager scores the round's creators, confirms the winners on or after the selection day, and the prize is granted in the same step. Everyone else in the round moves to the next round automatically. A winner books ordinary classes with the prize and posts one Reel per visit.

- **0. Today (STEP 0, read-only).**
  - The campaign holds winners_per_round (3), prize_classes (10), prize_validity_days (30), selection_day (5) and deliverables (reel, feed_post, story at Reform). It also holds judge_user_ids and a weighted rubric (Decision 134 part 1) and not_selected_promo_id, a link to a promo code.
  - creator_rounds is keyed on campaign and month with a cap only; a row exists only once a cap was edited (hosted: none). Nothing stores which round an applicant is in: 134 (b) reads it as the month of the attended creator session, and the selection-day lock follows from that.
  - creator_set_decision (manager-up, bulk) stores winner (with a round), not_selected or withdrawn; winner grants nothing. creator_eligible_run makes a stored decision, and any past winner by member or Instagram handle, ineligible.
  - The tryout is a hidden ₱0 plan made at campaign save and granted through grant_complimentary_membership, which gives the plan's credits and takes an end date. book_class skips any plan whose restrictions carry creator_campaign_id for every class but that campaign's creator sessions.
  - Hosted, Reform: one open campaign, no round rows (every month at the default cap of 24), 8 creator sessions in December with none booked, 75 applicants (71 imported, 4 signed in, none decided), no not-selected promo. The December round's selection day is 5 January 2027.
- **1. Scoring.**
  - The owner or a manager gives each creator in a round one score from 1 to 5 and an optional private note, from the applicant panel or the leaderboard. Saving again replaces the score and note and keeps who scored and when.
  - Scores are per round. A carried-over creator is scored again in the new round; the earlier round's score stays with that round.
  - The rubric's five headings are shown as plain text beside the score control as a reminder. The rubric weights are not read for scoring, and judge_user_ids is not used.
  - Scores and notes are never shown to creators.
- **2. Which round a creator is in.**
  - A creator is in the round of the month of their attended creator session, unless they carry a round override, which then names their round.
  - The override is stored on the applicant (the round month and the round it came from), never as decision not_selected, so creator_eligible_run still counts them as eligible.
  - The round's selection date and the selection-day lock (134 (b)) follow the creator's round, so a carried-over creator can edit their post and insights until the new round's selection day.
- **3. Leaderboard.**
  - Staff, People, Creators, the campaign, then "{Month} round" from the round card: its own page.
  - Eligible this round: in the round with insights in. Sorted with unscored creators first ("Not scored yet"), then by score, then reach, then views, then the earliest post.
  - Columns: name, status, score, reach, views, likes, saves, shares, post links, first submitted.
  - Below the line, "Not eligible yet": everyone else in the round, with their status.
  - Export CSV of both lists.
- **4. Confirming winners.**
  - From the start of the round's selection day, studio time, until the round is closed, the judge ticks up to winners_per_round eligible creators and presses "Confirm winners". A sheet lists the names and the prize ({prize_classes} classes, valid {prize_validity_days} days) before the final confirm.
  - Confirmation is one transaction. Winners get decision winner with the round, and the prize membership (part 5) from that day. Every other creator in the round, eligible or not yet eligible, moves to the next round as an override. The round row is created if missing and closed (creator_rounds.closed_at, closed_by). One audit row. The emails in part 8.
  - Refused: before the selection day; more than winners_per_round; a creator who is not eligible in this round; a past winner; a closed round.
  - A closed round cannot be reopened, and winners cannot be chosen again for it.
  - A past winner is never eligible again (creator_eligible_run, unchanged).
  - creator_set_decision refuses winner from now on; only Confirm winners sets it. not_selected and withdrawn are unchanged.
- **5. The prize.**
  - Each campaign has a hidden ₱0 prize plan, made at campaign save like the tryout: a class pack of prize_classes credits, restrictions creator_campaign_id plus prize true. A change to prize_classes applies to later grants only.
  - Granted through grant_complimentary_membership, ending prize_validity_days after the grant day.
  - book_class gains the prize branch, re-issued byte-faithfully: a prize plan books ordinary visible classes under the normal rules and never a creator session. The tryout rule is unchanged.
  - member_is_creator_only is unchanged, so a winner holding only the tryout and the prize plan stays out of member counts and member emails (134 (b)).
  - "Withdraw prize" (manager-up, a note required): ends the prize membership, writes an audit row and sends creator_prize_withdrawn. The decision stays winner, so the round cannot be chosen again.
- **6. The per-visit Reel.**
  - Each attended booking paid by the prize membership creates one Reel row, due posting_days after the class day, end of day, studio time. One per visit.
  - The creator page lists each visit with its date, the due date, a Reel link field (the 134 (b) Instagram rule) and its state. The staff panel lists the same visits and links.
  - Reminders reuse creator_post_reminder with a visit variant (the class and its date), two days before and on the due day, once per day each, never after the link is in.
  - No automated penalty; Deanna judges.
  - The prize is used up when its credits are 0 and no booked class is ahead, or when it expires. The last visit's Reel still falls due and its reminders still run. Once that Reel is in, or past its due day, the creator is prize_ended and leaves the programme: never carried over, never eligible again.
- **7. Statuses.** The vocabulary gains winner (the prize is live and nothing is due), winner_reel_due (a visit's Reel is due), winner_reel_in (every visit's Reel is in), winner_overdue (a visit's Reel is past its due day), and prize_ended. lib/creator-status.mjs mirrors them.
- **8. Emails.** Each with its per-email switch and Reform's overrides in RPC voice (warm, no em dashes, "See you at the reformer!🎀" then "RPC Studio"), and a push twin opening /creator. notification_wanted lets these through for creator-only members, as it does the other creator_* emails.
  - creator_winner, "You're one of {Month}'s RPC creators!": the prize ({prize_classes} classes, {prize_validity_days} days, valid until the end date), how to book, one Reel per visit within {posting_days} days, and a button to the booking page.
  - creator_not_selected, "Thank you for {Month}, you're still in the running": not picked this round, still in the pool for next month with nothing to re-apply, winners are chosen on the {selection_day} of each month, they may add a fresh Reel or post before then (a link to their creator page), and {not_selected_line}. That line comes from not_selected_promo_id (the code and what it gives) and is dropped when there is none. Sent only to creators who were eligible in the round (insights in) and were not picked. A creator who was not yet eligible carries over with no email; their creator page already shows "You're in the running for {Month}."
  - creator_prize_withdrawn: plain and kind, with the studio's note.
- **9. The creator page.**
  - A winner sees "Your prize" (classes left, valid until, a Book a class button) and "Your Reels" (one row per visit).
  - A carried-over creator sees "You're in the running for {Month}. Winners are chosen on {date}.", and the post and insights controls stay open until that date.
  - A creator carried over who later wins follows the winner path.
- **10. Nothing public.** The leaderboard, scores and notes are staff-only (manager-up). No anon surface change: sixteen plus resend_webhook_inbox.
- **11. Tests.** test/creator_winners_test.sql: scoring and re-scoring across rounds; the leaderboard order; each refusal (before the selection day, over the cap, a closed round, a past winner, not eligible); confirmation grants exactly prize_classes credits ending prize_validity_days after the grant day and closes the round; everyone else lands in the next round with the lock and selection date following it; winners left out of later rounds; Reel rows only for attended prize-plan bookings; reminders once per day and never after submission; prize_ended on exhaustion and on expiry, after the last Reel; a prize plan books an ordinary class and not a creator session; creator_set_decision refuses winner; RLS (a creator reads only their own rows); member counts still leave out prize-plan creators. Node tests for the statuses and the order.
- **Said out loud.**
  - Decision 134 had judges score against a weighted rubric. This replaces it with one score from the owner or a manager; the rubric headings stay as a reminder only.
  - Creators not yet eligible when winners are confirmed move on too, so nobody is left in a closed round.
  - A prize ends only after the last visit's Reel is in or overdue, so the closing visit still asks for its Reel.

**Status:** recorded 5 Dec 2026, Go given 5 Dec 2026 with one amendment (creator_not_selected goes only to eligible creators not picked). Step 32, one migration: the score table, the round override on the applicant, creator_rounds.closed_at and closed_by, the prize plan at campaign save, the visit Reel table and its trigger on attended prize-plan bookings, creator_score, creator_leaderboard, creator_confirm_winners, creator_withdraw_prize, creator_submit_visit_reel, and byte-faithful re-issues of book_class, creator_campaign_save, creator_set_decision, creator_progress_run, creator_submit_post, creator_submit_insights, the reminder sweep, push_templates and the creator readers (creator_applicant_rows, creator_campaign_overview); creator_status_run and notification_wanted needed no change (the winner statuses come from creator_progress_run, and notification_wanted already lets every creator_* email through), with the three templates and Reform's overrides. The app round page, score control, confirmation sheet, Withdraw prize, CSV and the creator page sections. No new anon surface. The embed needs no re-paste. No store build. **Amends:** Decision 134 (parts 1 and 11), 134 (a) (the decision step), 134 (b) (statuses and the lock), Decision 15 (book_class, the prize branch). **Reuses:** grant_complimentary_membership, the tryout plan pattern, the notification queue and push twins, 134 (b)'s link rule and reminder sweep.

---

## 105 (a) — Dashboard member links show the members they counted (amendment, recorded 5 Dec 2026)

Every link from the dashboard or the banner into the Members list opens exactly the members its number counted, and the Members page says which filter is on. This restores what Decision 86 built and the Decision 105 rewrite dropped.

- **0. Today (STEP 0, read-only).**
  - Decision 86 (migration 303) filtered can_book, attended_30d, joined_month, past_due and payment, no_app, the health bands and plan= inside the Members page. Decision 105 (migration 352) moved the page onto members_list and none of them came across. members_list (newest, migration 386) handles active, leads, unpaid, free_pending, attention, creators and deleted; any other value returns every member who is not creator-only. The page handles cancelling and auto_renew itself and never reads band= or plan=.
  - The links: the Active members card (dashboard_kpis) passes filter=can_book, attended_30d and joined_month; the failed payments task (dashboard_tasks) passes filter=payment_failed; the health widget (dashboard_health) passes band=healthy, new, drifting, at_risk and insufficient_history; the banner (lib/banner.ts) passes filter=payment and filter=past_due; the never-invited task links to plain /members. Retention has no filtered links into /members.
  - The tiles leave out test accounts and creator-only members; member_plan_overview and so members_list include test accounts (4 on hosted). The failed payments task and both banner lines count payments or memberships, not members. On hosted today all three are 0.
- **1. The filters.** members_list accepts each value below. Each uses the same rule as the count that links to it, through one shared helper the count and the list both read, so the list opens to exactly the members counted. Every one of these filters leaves out test accounts and creator-only members, the same as the tiles.
  - can_book, "Can book now": plan_state on_plan or expiring (member_plan_overview).
  - attended_30d, "Came in the last 30 days": last visit within the last 30 days.
  - joined_month, "Joined this month": joined on or after the first day of this month, studio time.
  - payment_failed, "Failed payment": a payment with status failed created in the last 30 days.
  - payment: the same filter as payment_failed, with the 30-day window.
  - past_due, "Past due": a membership with status past_due.
  - never_invited, "Never invited": status active, no login, an email on file, never sent an app invite.
  - band=healthy, new, drifting, at_risk, insufficient_history: health_band equal to that band, not archived. Labels as the health chips: "Healthy", "New", "Drifting", "At risk", "Not enough history".
  - Every flag or setting the helper reads is wrapped in coalesce.
- **2. The counts say members.**
  - The failed payments task, the banner's failed payment line and the banner's past due line count distinct members, and leave out test accounts and creator-only members, like the list.
  - Wording: the task reads "{n} member has a failed payment" or "{n} members have a failed payment". The banner reads "{n} member has a failed payment that has not been retried." or "{n} members have a failed payment that has not been retried.", and "{n} member is past due, so they cannot book." or "{n} members are past due, so they cannot book."
  - The banner's failed payment line takes the same 30-day window as the task.
  - The never-invited task links to /members?filter=never_invited.
  - The dashboard and Retention links are otherwise unchanged.
- **3. The Members page.**
  - When a filter from part 1 is on, a chip above the list shows its label and its count, with a clear button that returns to All. The chip count and the number of rows are the same.
  - An unknown filter value never falls through silently: the list shows All, with a chip "Unknown filter" that clears it on tap.
  - Creator-only members stay out of every filter but Creators, as in 134 (b).
- **4. Not in this build.** Settings' "Members with the fee waived" link (/members?plan=fee_waived) is a follow-up.
- **5. Tests.** test/members_list_filters_test.sql: for each filter, the list count equals the count that links to it on the same fixture, including a test account and a creator-only member left out of both; an unknown value returns the All set; members_list_test stays green. A node test for the chip (label, count, clear, unknown).
- **Said out loud.**
  - The failed payments task and the banner lines change from counting payments or memberships to counting members, so the numbers can go down where one member had two failed payments or two past due memberships.
  - payment and payment_failed become one filter; the banner line gains the 30-day window it never had.

- **Built as (Step 31), noted where it differs from the record above.**
  - The shared helper is member_link_flags_run(studio): one row per member the dashboard counts, built on member_plan_overview, so it also leaves out archived and deleted members. dashboard_health's total, banded and band counts read it too, so a deleted member who still had a band no longer counts in the health widget.
  - members_list takes the bands as filter values band:healthy, band:new, band:drifting, band:at_risk and band:insufficient_history; the page reads /members?band=x as band:x, so the health widget's links are unchanged. An unknown band is an unknown filter.
  - members_list returns filter and filter_known; the chip's count is the list's total, so the two cannot differ.
  - The banner reads its two counts from staff_banner_member_counts (desk-up). An instructor's banner never showed them (RLS hid the rows), and now does not ask.

**Status:** recorded 5 Dec 2026, Go given 5 Dec 2026, built in Step 31, migration 387 (`20260833990000`). One migration: members_list re-issued byte-faithfully from migration 386 with the new filter arms and its counts, the shared filter helper (internal), dashboard_kpis, dashboard_tasks and dashboard_health re-issued to read it, and a desk-up reader for the banner's two counts; the Members page chip and unknown handling, the banner wording. No new anon surface. The embed needs no re-paste. No store build. **Amends:** Decision 105, Decision 86. **Reuses:** member_plan_overview, Decision 14 (bands), Decision 97 (c) (test accounts), 134 (b) (creator-only).

**Note, 5 Dec 2026 (Settings' fee-waived link, Step 31a, app only):** Settings' "Members with the fee waived: {n}" opens /members?plan=fee_waived as a "Fee waived" chip with its count, and both read one rule (lib/fee-waived.ts: members_list's All rows with the fee waived, test accounts left out, so no creator-only, deleted or archived members either); Export CSV is hidden while it is on, since the export cannot apply a page filter.

---

## 80 (g) — Creator emails in the preview and in "Send me a test" (amendment, recorded 5 Dec 2026)

Every one of the eleven creator emails can be previewed and sent as a test with every token filled, the way the other templates are.

- **0. Today (STEP 0, read-only).** template_sample_context has no creator values, so a test send of any creator email is refused with its missing-token list. On local, against the default wording: creator_invitation lacks campaign_name, cap, invite_url, next_month, posting_days, prize_classes, rights, selection_date and winners; the other ten lack creator_url and their own tokens (date, cutoff, due_when, deliverables_line, insights_due, round_month, selection_date, step_name, fix_note_text, fix_note_html, next_month, next_selection, selection_day, not_selected_line, not_selected_html, valid_until, prize_validity_days, note_text). Reform's overrides (hosted, read-only) also use book_url in creator_winner and month in creator_invitation.
- **1. The sample values.**
  - template_sample_context gains a creator part that fills every token the eleven use, in the default wording and in the studio's overrides: creator_invitation, creator_session_pending, creator_session_not_running, creator_post_reminder, creator_post_received, creator_insights_reminder, creator_insights_received, creator_fix_requested, creator_winner, creator_not_selected and creator_prize_withdrawn.
  - When the studio has an open campaign, the values come from it: its name, cap, posting_days, winners_per_round, prize_classes, prize_validity_days, rights text, deliverables, and this month's round with its selection date and next month, worked out the way creator_invite does. With no open campaign, plain placeholders: "Creator Collab", 24, 7 days, 3 winners, 10 classes, 30 days, the default rights sentence.
  - invite_url, creator_url and book_url point at the studio's member host (/creator/sample, /creator and /book). Dates, times and the cut-off are sample times formatted in the studio's timezone and clock format.
  - The sample notes (the fix note, the withdrawal note) are plain sample sentences, with their paired _html parts.
- **2. Preview and test.** The Templates page preview and "Send me a test" work for all eleven with no missing-token list and no unfilled {token}. The test-send refusal is unchanged: any template still missing a token lists the missing tokens as today.
- **3. Nothing else.** No real creator, applicant or campaign row is read for anything but the sample values, and nothing is written. No anon change.

**Status:** recorded 5 Dec 2026; Go given 5 Dec 2026, built in Step 34, migration 390 (`20260834020000`). **Amends:** Decision 80. Deanna, 5 Dec 2026.

---

## 134 (d) — The campaign name is editable (amendment, recorded 5 Dec 2026)

The owner or a manager can rename a Creator Collab campaign from the Creators settings card, and the two hidden plans follow the name.

- **0. Today (STEP 0, read-only).** The settings card already has a Name field (80 characters), and creator_campaign_save already saves it (manager-up): the tryout plan is renamed "{name} tryout" in the same save and the prize plan "{name} prize" through creator_prize_plan_run, both cut at 120 characters. The audit row is creator.campaign_updated with the whole row after; nothing records the name change as such. The rename of 5 Dec 2026 on hosted ("Creator Collab 2026-2027" to "RPC Studio | Creator Collab") was an authorised one-off write.
- **1. The rule.**
  - The Name field stays on the settings card with the card's Save, owner or manager only (the save's existing guard). An empty name is refused: "Give the campaign a name."
  - When the saved name differs from the stored one, the save writes one more audit row, creator.campaign_renamed, with the old and new names and both plan names before and after, in the same transaction.
  - Plan names follow exactly as creator_campaign_save already derives them ("{name} tryout", "{name} prize", 120 characters).
  - Emails already queued keep the name they were queued with; everything read live (the campaign page, the creator page) shows the new name at once.
- **2. Said out loud.** This is mostly in place already; the new part is the creator.campaign_renamed audit row, built inside creator_campaign_save rather than as a separate rename function.

**Status:** recorded 5 Dec 2026; Go given 5 Dec 2026, built in Step 34, migration 390 (`20260834020000`). **Amends:** Decision 134. Deanna, 5 Dec 2026.

---

## 134 (e) — Add a creator by hand (amendment, recorded 5 Dec 2026)

The owner or a manager can add one creator to a campaign without a spreadsheet, and invite them straight away.

- **0. Today (STEP 0, read-only).** Applicants arrive only through the importer. In the app, lib/creator.mjs normalises the handle (normaliseHandle: a profile link, a bare name or an @name becomes @name, lower case) and checks the email (isValidEmail). In SQL, creator_import lowercases the email and handle, accepts a handle only if it matches @ followed by 1 to 30 letters, digits, dots or underscores, and skips a row whose email or handle is already in the campaign (unique indexes on both). Duplicates are counted as skipped, with no sentence. A row with a bad email or no handle lands with needs_review. creator_applicants has no source column.
- **1. The sheet.** "Add a creator" on the campaign's Creators page opens a sheet: name (required), Instagram handle (required), email (required), a sample link, collab type, pitch and follower count (optional). The handle and email go through the same normaliseHandle and isValidEmail the importer uses, and the sheet refuses inline before saving.
- **2. The server.** creator_applicant_add (owner or manager) shares the importer's rules through one creator_applicant_check_run: the same lowercasing, the same handle pattern, the same duplicate check by email and by handle within the campaign. The importer calls the same helper, so the two cannot drift; its counts and behaviour are unchanged.
- **3. Refusals.** The importer has no sentences for these (it skips), so the sheet and the function share new ones:
  - "Add the creator's name."
  - "Enter an Instagram handle like @name."
  - "Enter a valid email."
  - "{handle} is already in this campaign."
  - "{email} is already in this campaign."
  - The follower count must be a whole number 0 or more: "Followers must be a whole number."
- **4. The row.** It lands like an imported row that needs no review: not invited yet, needs_review false, applied_at now, with a new column source: 'import' for every existing and imported row, 'manual' for these. The member link is found by email as the importer does. One audit row, creator.applicant_added, with the row. The new row is highlighted in the list and can be invited at once through the existing Invite (creator_invite), under its usual rules.
- **5. Said out loud.** creator_applicants gains one column (source, not null, default 'import').

**Status:** recorded 5 Dec 2026; Go given 5 Dec 2026, built in Step 34, migration 390 (`20260834020000`). **Amends:** Decision 134. Deanna, 5 Dec 2026.

---

## 134 (c) — Note: a carried-over creator's dates (recorded 5 Dec 2026)

Every date on the creator page follows the creator's current round after a carry-over: the header, What's next, the due lines and the selection-day lock.

- **Found on 5 Dec 2026 (local screenshots).** A creator carried from November to December read "Winners are chosen on 1 January" in the header but "Winners are picked On 1 December" in What's next.
- **Why.** creator_home already returns the current round and its selection_date (creator_progress_run follows the carry-over), and the header and the lock read them. What's next (creatorSteps in lib/creator.mjs) works out its own round from the session's month instead.
- **The fix.** What's next reads the round and selection_date from the progress creator_home returns, falling back to the session's month only when there is no progress. App only; no SQL re-issue is needed for this part.
- **Emails, checked.** creator_post_received and creator_insights_received already name the current round (round, else the session's month) and its selection date, from the same progress. creator_fix_requested's selection_date comes from the same progress. The reminders name only due dates. Nothing to change.

**Status:** recorded 5 Dec 2026; Go given 5 Dec 2026, built in Step 34 (app only, lib/creator.mjs creatorSteps). **Amends:** Decision 134 (c). Deanna, 5 Dec 2026.

---

## 134 (f) — A creator-only account lives in a creator shell (amendment, recorded 5 Dec 2026)

A creator who has never bought anything opens an app that is about their collab: Creator, Check in and Account. A creator who holds a real plan keeps the full member app, with their creator page one tap away. Creator sessions always decide on the campaign minimum, never under Decision 129.

- **0. Today (STEP 0, read-only).**
  - The member tab bar (components/member/tab-bar.tsx) has one fixed set of five tabs, Book, Home, Check in, History and Account, and MemberShell always draws it. /creator renders inside that shell. No member route looks at creator-only and nothing redirects, so a creator-only account sees Home, Book and History like any member.
  - The 127 (b) cold start lives in lib/app-area.mjs (coldStartTarget, noMemberTarget), applied in middleware.ts (the studiior_area cookie, native shell user agent only) and lib/member.ts. It knows coach and member and redirects only "/". It is server-side web code: a change needs no native rebuild.
  - member_is_creator_only(member) (134 (b), internal, not callable by authenticated) is true when every membership the member has ever had is on a plan with creator_campaign_id, and there is at least one. Prize plans carry creator_campaign_id too (creator_prize_plan_run), so a prize plan already counts as a campaign plan. member_bootstrap does not expose it. Reform has 0 creator-only members on hosted today.
  - Intro Offer: a creator-only member can buy it in the app (xendit_begin_purchase) and through /buy (plan_buy_begin, then xendit_activate_success_internal and claim_guest_purchase_run with plan_guest_intro_ok). The trial-once rule refuses only an earlier membership on a trial plan; the tryout is a class_pack, and a creator session is paid with the tryout credit, not comp. Buying makes them a counted member: tg_creator_joins_as_member resets joined_on and writes member.creator_joined. If intro_offer_exclusive were ever turned on, intro_window would refuse every creator (it requires no membership at all); Reform has it off.
  - Decision 129 applies to creator sessions today, on purpose under 134 (a): evaluate_commitment (newest definition in migration `20260833930000`, lines 694 to 697) calls late_flex_hold_anchor_run and confirms on one paid booking, with no creator_campaign_id guard. test/creator_flex_test.sql section 6 asserts it.
  - Check-in: a creator checks in exactly like a member. The door page and the Home card both call self_check_in: own booking, booked or attended, class scheduled, month published (book_class already refuses an unpublished month to a creator), the check-in window, the waiver (PT422 and the "Sign the waiver" card) and the geofence. The door page can read the hidden creator session through occ_member_own_read. The staff-scanned QR (member_checkin_code) is the same.
- **1. Who gets which shell.**
  - Creator-only: every membership ever held is a campaign plan (tryout or prize), per member_is_creator_only. A real plan is any membership on a plan without creator_campaign_id: any purchase, or Complimentary Team. A prize plan is not a real plan.
  - Three cases, decided on the server from the bootstrap:
    - Creator shell (creator-only, no live prize plan): tabs Creator (/creator), Check in, Account.
    - Prize shell (creator-only, with a live prize plan): four tabs, Creator, Book, Check in, Account.
    - Member shell (any real plan, live or past): the five member tabs as today.
- **2. Routes.**
  - In the creator shell, Home, Book, History and every other member-only route redirect to /creator. What stays reachable: /creator, Check in and the door page (/checkin/{slug}), Account and the parts kept in part 4, the waiver, Message the studio, the plan buy page (/buy/{plan}) and sign-out.
  - In the prize shell, Book and what booking needs (the class sheet, cancelling, the booking's own pages) are reachable too. Home and History still redirect to /creator.
  - Cold start (127 (b)): inside the native shell a creator-only account opens on /creator instead of Home. A coach who is also a creator keeps the coach side when the device remembers it. On the web, "/" redirects to /creator the same way.
  - The push bridge and the 128 (a) push ask work in both creator shells as in the member shell.
- **3. The Creator tab.**
  - The page as built in 134 to 134 (e): the sessions by month, the booking with its state, the steps with their due dates, and Your prize and Your Reels for winners.
  - A quiet card at the end: "Loved your class? Our {plan} gives you {credits} classes in {days} days" with a Buy button to that plan's buy page (/buy/{plan}). For Reform it reads "Loved your class? Our Intro Offer gives you 3 classes in 14 days". The numbers come from the plan, never typed.
  - The plan is a new studio setting, creator_upsell_plan_id (a plan id, nullable), read as coalesce(creator_upsell_plan_id, intro_offer_plan_id). It is registered in the settings UI audit and set in Settings, on the Creators card, with a plan picker.
  - The card shows only to a creator-only account (creator or prize shell) that has attended its creator session. It is hidden when no plan is set, when the plan is not on sale (inactive, not public, outside its sale window, or full, the plan_sale_refusal_run rules), and when the creator would be refused it (a trial plan and they have had a trial).
- **4. Account in the creator and prize shells.**
  - Kept: Your details, Message the studio, Emails, Delete account and Sign out.
  - Hidden: How you pay and My purchases, until they hold a real plan.
- **5. A creator with a real plan.**
  - The full member shell. Home gains a Creator Collab card with the next session or the next due item (whichever is sooner) and "Open my creator page". Account gains a Creator Collab row to /creator. /creator stays reachable at any time.
  - A winner keeps the member shell while their prize is live only if they also hold a real plan. A prize-only winner gets the prize shell.
- **6. Decision 129 never applies to a creator session.**
  - Replaces 134 (a) part 3, first bullet (the sentence "Decision 129 ... applies as to any flex class: ...") and third bullet (a held-open creator session confirms on the first booking), and 134 (a) part 8's test "Decision 129: a creator session straight after a running class with the same coach is held open".
  - A creator session is never held open and never confirmed on one booking under Decision 129. At the studio's flex cut-off it runs when its paid seats reach the campaign minimum, and otherwise is cancelled as minimum not met, with creator_session_not_running, as 134 (a) part 5.
  - The one guard (the occurrence has no creator_campaign_id) goes in evaluate_commitment's 129 branch, re-issued byte-faithfully from the newest definition. A creator session already held open on hosted at the time of the push is decided at its next cut-off on the minimum.
  - Unchanged: a running creator session still counts as a running anchor for a members' flex class straight after it with the same coach (129 part 1). Only the creator session's own decision changes.
- **7. Staff "Preview as creator".**
  - On an applicant's panel, the owner or a manager can open a read-only rendering of that creator's page, for support: the same page the creator sees, with every button, form and link to an action shown but inert, under a "Preview, nothing here can be changed" banner.
  - A new reader (manager-up, own studio) returns what creator_home returns for that applicant's member. It writes nothing. The upsell card is shown as the creator would see it.
- **8. Tests.**
  - member_bootstrap carries creator_only and the shell case, for a creator-only member, a prize-only winner and a creator with a real plan (a purchase, and Complimentary Team); a prize plan alone keeps creator-only.
  - The 129 exclusion: a creator session straight after a running class with the same coach, minimum 2, with 0, then 1, then 2 paid bookings at the flex cut-off: cancelled, cancelled, runs. Never held open. A members' flex class after a running creator session is still held open.
  - The upsell card: shown after attendance; hidden with no plan, a plan not on sale, a creator who had a trial, and a creator with a real plan; the setting falls back to the Intro Offer.
  - Check-in for a creator session: self_check_in ok inside the window with the waiver signed; refused without the waiver and outside the window.
  - The preview reader: owner and manager read it; front desk, an instructor and an outsider are refused.
  - Node: the tab set per case and the route guard (which paths redirect in each shell, and the cold start).
  - Screenshots on the local prod build at 390 px: the creator shell (Creator, Check in, Account), the prize shell's Book tab, and a real-plan creator's Home.
- **Said out loud.**
  - This reverses 134 (a)'s Decision 129 rule, which Deanna had chosen to keep earlier on 5 Dec 2026 and replaced the same day.
  - Delete account stays in the creator shell's Account, beyond the four items in the brief, because the store app must offer account deletion inside the app.
  - The card shows only after the creator has attended ("Loved your class?" assumes they came). The brief does not say when it shows.
  - The prize shell's Book is the ordinary Book list. What the prize can book is already enforced by book_class (ordinary classes, never a creator session), so no second filter is added.
  - The cold start and the route guards are web pages and server redirects the store app loads: no native rebuild and no store build.
  - The member app and the Webflow embed: nothing here touches public_schedule or the embed, so no re-paste.

**Amended by 134 (g):** the prize shell is retired, the route guard and cold start are replaced by two sides with a switch, and the Intro Offer card shows on either side.

**Status:** Go given 5 Dec 2026, built in Step 35, migration 391 (`20260834030000`). **Amends:** Decisions 134, 134 (a) (parts 3 and 8, the Decision 129 lines, replaced) and 127 (b). Deanna, 5 Dec 2026.

---

## 134 (g) — Two sides, one account: Member and Creator (amendment, recorded 5 Dec 2026)

Every creator account has a creator side and a member side, and moves between them with one tap. The prize shell from 134 (f) is retired: a winner books on the member side. People who already have an account are invited into it instead of being sent a sign-in link, a creator session is the person's one free class, and coaches cannot be creators on their coach account.

- **0. Today (STEP 0, read-only).**
  - The 127 (b) side lives in the studiior_area cookie (lib/app-area.mjs, 400 days, values coach or member), per device. middleware.ts reads and writes it only for the native shell user agent: a browser or the home-screen app never sets it. The switch (components/member/area-switch.tsx) is a Member / Coach segment under Account and under Me, shown only in the shell to an account that is both. Each side's link carries ?area=, which middleware stores and then strips. On a cold start in the shell, "/" goes to /instructor when the cookie says coach.
  - 134 (f) as built in Step 35: member_bootstrap returns creator_shell (member, creator or prize) and has_creator; memberScreen redirects any route outside the shell to /creator; the Intro Offer card shows only outside the member shell.
  - creator_invite already attaches an existing member: it links the applicant to the studio's member with the same email (or creates a lead), grants the tryout at invite and writes one audit row per batch. Every invitee gets the same email, which says to tap "Send my sign-in link". /creator/{token} opened by a signed-in member whose email matches already attaches without the link step (creator_claim binds the login and redirects to /creator). Whether the applicant has signed in is derived from members.user_id; there is no column for it.
  - A creator session is booked on the tryout credit (payment_source class_pack), never comp, so member_has_had_free does not see it. free_first_eligibility_run refuses any member with a live or attended booking (not_first), so a booked creator session already blocks the free class and a cancelled one leaves it. In the guest-pass branch any membership counts as having had the free class, so the tryout grant alone blocks it there.
  - /login honours ?next (Decision 41, safeNext). A person already signed in who opens /login sees the sign-in form; the page does not skip ahead.
  - Hosted, Reform: 77 applicants, 2 invited. 6 applicant emails match a login, 5 of them a member who existed before the campaign (1 already invited), and 4 of those 5 have already had a free first class. 0 applicants are instructor logins and 0 match any staff email.
- **1. Two sides.**
  - Creator side: the 134 (f) creator shell, tabs Creator, Check in, Account. Winners see Your prize and Your Reels on the Creator page.
  - Member side: the ordinary member shell for that account's plans. With no plan, Book opens checkout with every buyable option, per Decision 88. A prize plan books ordinary classes as it does today.
  - The 134 (f) prize shell is retired. A prize winner books on the member side.
  - Who has a creator side: has_creator, as built in Step 35 (invited to an open or paused campaign, decision not withdrawn). Everyone else has only the member side.
- **2. The switch and the remembered side.**
  - On the creator side, Account has "Switch to member". On the member side, Account has "Switch to creator", alongside the Creator Collab card on Home and the Creator Collab row on Account from 134 (f).
  - The side is remembered per device in the studiior_area cookie, on the web, the home-screen app and the native app alike. Its values become member, coach or creator. The coach value is still written and read only in the native shell, as 127 (b), so a coach's web experience does not change.
  - The page sets the side: /creator sets creator, a member-only page (Home, Book, History, the class sheet) sets member, and the pages both sides share (Check in, Account and its parts, Message the studio, the waiver, /buy) keep the current side and draw that side's tab bar. A switch link carries ?area=member or ?area=creator, as the coach switch does.
  - The 134 (f) route guard is replaced by this: no page redirects a creator to /creator except a cold start below.
- **3. Cold start.**
  - A cold start is the first page of a new app or browser session, marked by a session-only cookie (no max-age) that middleware sets on the first request. Any later "/" is ordinary navigation.
  - On a cold start, "/" opens the creator side while the account has an open creator item, and otherwise the remembered side (member by default). An open creator item wins over the remembered side.
  - An open creator item: a session to book (invited, no live booking, a round open), a booking ahead, the post or the insights due, or a winner with a visit Reel due. It comes from the creator status (creator_progress_run), returned by member_bootstrap.
  - A switch tap holds for the rest of the session and is replaced only at the next cold start.
  - A coach cannot be a creator (part 6), so the coach cold start and the creator cold start never meet.
- **4. Existing accounts are invited into them.**
  - When an invite's email matches a member at the studio who has a login (members.user_id set), creator_invite attaches the campaign at invite as today (member linked, tryout granted) and writes creator.attached_existing_account for that applicant. "Signed in" stays derived from members.user_id; no new column.
  - The creator_invitation template gains {account_line} and its link follows the variant:
    - Existing account: "You already have an RPC account. Open the app and tap Creator Collab, or sign in on the web." The button goes to {member host}/login?next=/creator.
    - New person: the sign-in-link paragraph as today, and the button goes to /creator/{token}.
  - The platform default and Reform's override are both rewritten for the two variants, Reform's in RPC voice with its own sign-off.
  - /creator/{token} opened by a signed-in member whose email matches attaches without the link step, as it already does.
- **5. One free class per person.**
  - A creator session that is booked, attended or a no-show counts as the person's free first class. A cancelled session, including one the studio cancels or that does not run, leaves it unused.
  - It lives in member_has_had_free, so Decision 98's same-person check sees it too. free_first_eligibility_run is re-issued so the guest-pass branch no longer counts the tryout membership as "has a membership".
  - A member who has already had a free first class still gets the creator session: the tryout pays for it, as today.
  - This is the free-first consumption rule for creators. No trigger: the rule is read from the booking.
- **6. Coaches are never invited as creators.**
  - An applicant whose email matches an instructor at the studio (the staff row's email, or the email of its login) is refused with "Coaches cannot join the creator programme on their coach account."
  - creator_applicant_add raises it (PT409). creator_invite skips that applicant with the same sentence as the reason, as it skips others today.
- **7. The Intro Offer card.**
  - Shows to a creator with no real plan, after they have attended their creator session, on whichever side they are on (the Creator page on the creator side, Home on the member side). The other conditions in 134 (f) part 3 stay.
- **8. Data does not change with the side.**
  - Both sides read the same bookings, plans and history through the same readers; the switch writes only the cookie. The creator session shows on the Creator page and in the member side's History and upcoming classes.
  - Staff "Preview as creator" shows the creator side.
- **9. Members who are not creators.**
  - A member with no creator side never sees it: no switch, no Home card, no Account row. A cookie that says creator is ignored for them.
  - /creator for them reads "Not part of the creator programme" with a link back to Home.
- **10. Tests.**
  - Both invite variants: a new person (token link, sign-in paragraph) and an existing login (attached at invite, audit row, the existing-account line, the /login?next=/creator link). Attach at /creator/{token} for a signed-in matching member.
  - The cold start rule for each open item (session to book, booking ahead, post due, insights due, winner Reel due) and for none; a switch holds within a session and yields at the next cold start.
  - Free first: a booked, attended and no-show creator session each use it; a cancelled one and one the studio cancels do not; Decision 98's same-person twin sees it; the tryout no longer blocks the guest-pass branch; a member who had a free class still books the creator session.
  - The instructor refusal in creator_invite and creator_applicant_add.
  - The same booking appears on both sides.
  - Nothing creator-side for a member with a plan, a free-first member and a lead: no switch, no card, no row, and the /creator sentence.
  - Node: the side rule and the tab set per side.
  - Screenshots on the local prod build at 390 px: the creator side's Account with the switch, the member side's Account with the switch, the Home card, a cold start with a session due and with none, and a plain member's Account with no creator row.
- **Said out loud.**
  - The studiior_area cookie becomes a web cookie for member and creator. On the web it is per browser, so a creator on two phones or browsers can be on different sides; that is the per-device choice.
  - A session-only cookie is the only server-side way to tell a cold start from tapping Home. A browser that restores its session on restart counts as one session, so the next "/" after a restore is not a cold start.
  - The existing-account link goes to /login?next=/creator because /login honours next. Someone already signed in on that browser sees the sign-in form once; signing in takes them to /creator.
  - A late-cancelled creator session leaves the free class unused, unlike a comp free class under Decision 30 (d), because the brief names booked, attended and no-show only.
  - The coach refusal covers instructor rows only. An owner, manager or front desk email can still be invited.
  - The STEP 2 brief named a consumption trigger; part 5 replaces it with the rule in member_has_had_free, as answered.
  - The member app and the Webflow embed: nothing here touches public_schedule or the embed, so no re-paste. The side, the switch and the cold start are web pages and server redirects the store app loads: no native rebuild and no store build.

**Status:** Go given 5 Dec 2026, built in Step 36, migration 392 (`20260834040000`). Build notes: the existing-account line names the studio ("You already have an account with RPC Pilates Studio."), because one sentence serves every studio; signing in and the other neutral pages do not use up the cold start, so the first page after signing in still opens the creator side when an item is open; "Send me a test" fills {account_line} with the sign-in paragraph. **Amends:** Decisions 134 (f) (parts 1, 2, 3 and 5: the prize shell, the route guard, the cold start and the card's audience), 134 (invite email and claim) and 127 (b) (the studiior_area cookie). Deanna, 5 Dec 2026.

---

## 134 (h) — A creator can always sign in (amendment, recorded 5 Dec 2026)

A creator who signed in by link can set a password, and anyone signed out can ask for a sign-in link from the login page. Members, creators and coaches all get the link option.

- **0. Today (STEP 0, read-only).**
  - "Send my sign-in link" on /creator/{token} calls Supabase signInWithOtp (shouldCreateUser true). The link returns to the studio's own /auth/callback with next=/creator/{token}; the Magic Link template's button carries token_hash and type=magiclink, so the callback verifies it with verifyOtp and works on any device. The callback then runs claim_member_by_email and claimWaitingPlans and goes to next.
  - Session: the store app and the web keep the same session. The shell keeps the web view's cookies between launches; the Supabase cookie lasts 400 days and the access token refreshes hourly with refresh-token rotation. The hosted session limits are dashboard settings and were not read.
  - A signed-in person can set their own password with updateUser({ password }) on the public key; /reset (Decision 84) already does this. "Secure password change" on hosted is a dashboard setting and was not read; it is off locally.
  - /login has email and password (signInWithPassword), then Forgot (Decision 84, /forgot, the same answer whether or not the address has an account), Create an account (carrying next), Instructor login and Gift. next is cleaned by safeNext (Decision 41). The only signInWithOtp in the app is the creator page.
  - The Magic Link template ("Your sign-in link for your studio's booking app") carries no studio and no next of its own, so the same template serves a link asked for from /login. The hosted pasted copy was not read; the repo copy says "Tap the button to sign in to your studio's booking app. No password needed."
  - Supabase gives every account created by link a random password, so whether a person has chosen a password cannot be read from Supabase: on hosted all 329 logins show one, the 6 creators included. Of the 6 creators with a login, 5 have a password sign-in on record and none a link sign-in.
  - The invitation's sign-in paragraph is {account_line} (134 (g)), built inside creator_invite and template_sample_context; the platform default and Reform's override both print it.
- **1. Set a password.**
  - "Has a password" is the app's own password_set mark on the login (Supabase user metadata), written on sign-up, on a finished password reset, on every password sign-in and on saving the card.
  - The creator page shows a "Set a password" card at the top only in a session opened by link (the session's sign-in method) and only while the login has no password_set mark. One field with show and hide, 8 characters minimum, Save. Save sets the password on the signed-in session (client call, no server key) and writes the mark; the card is gone for good.
  - "Later" hides the card until the next visit.
  - If the save fails because the session is not recent enough (Supabase "Secure password change"), the card says "Open your sign-in link again to set a password." instead of an error.
  - A member who signs in with a password never sees it.
- **2. A sign-in link from the login page.**
  - /login and /instructor/login gain "Email me a sign-in link" under the password field: enter the email, one tap, and the Supabase magic link is sent for an existing login only (never creates one).
  - The answer is always "If that email has an account, the link is on its way", whether or not the address has an account, so nothing leaks. Supabase rate-limits the sends.
  - The link signs in and honours next (Decision 41). It works for members, creators and coaches.
  - The callback skips the member claim when next is a coach page (/instructor and below), as it already does for /reset, so a coach with no member row lands on the coach side instead of /signup.
- **3. The invitation.**
  - The new-person {account_line} gains one sentence at the end: "You can set a password afterwards so you never need the link again." The existing-account line is unchanged.
  - One migration re-issues creator_invite and template_sample_context byte-faithfully with only that sentence added, so the platform default and Reform's override both carry it with no template edit.
- **4. Sessions.** Both the store app and the web keep today's session; the link option is for anyone signed out.
- **5. Security.** No anon surface change: the link and the password are Supabase Auth calls, not database functions. anon stays exactly sixteen.
- **Said out loud.**
  - The password_set mark is in user metadata, which the signed-in person can write themselves. It only decides whether a card is shown, so writing it changes nothing else.
  - A member who has a password but signs in by link before signing in with that password again sees the card until they save it or next sign in with the password; saving sets the password they choose.
  - An unknown email on /login receives no email at all, and the screen says the same sentence.
  - The member app and the Webflow embed: nothing here touches public_schedule or the embed, so no re-paste. Web pages the store app already loads: no store build.

**Status:** recorded 5 Dec 2026, Go given 5 Dec 2026, built in Step 39, migration 394 (`20260834060000`), commit 917ca11. Build notes: the page reads the mark from the session token and, only when that says show, asks for the login itself, because the token keeps the old metadata until it is renewed (Save also renews it); typing the password the login already has is refused by Supabase for the whole update, so the mark is then written on its own; a coach link that fails returns to the coach login. **Amends:** Decisions 134 (invite email, the sign-in link), 134 (g) ({account_line}), 41 (the callback) and 84 (the login page). Deanna, 5 Dec 2026.

---

## 134 (j) — Creators are reminded, and a late cancel forfeits the free class (amendment, recorded 6 Dec 2026)

A creator is told, before the session and in every booking email, when they can still cancel and what a late cancel or a no-show costs. The rules themselves already hold; this records them and makes them visible.

- **0. Today (STEP 0, read-only).**
  - A creator booking gets the generic emails. On booking: creator_session_pending when the session is under its minimum (no cut-off sentence), or the generic booking_confirmed when it is already confirmed. When the session fills: the generic flex_booking_confirmed ("Your class is going ahead"). Reminder: the generic class_reminder (Reform's override "Tomorrow: {class_name}, {when_short} at {when_time}"), 12 hours before (Reform's reminder_hours_before), saying only "Manage my booking". No creator email names the cancellation cut-off or what a late cancel costs.
  - The reminder is not swept: queue_booking_notifications schedules it when the booking is made. On hosted, 11 generic class_reminder rows are scheduled for the 11 live creator bookings (8 to 27 Dec).
  - Reform: cancellation_cutoff_minutes 720 (12 hours), late_cancel_consumes_credit true, late cancel and no-show fees 0. The tryout plan holds 1 credit. Creator sessions are decided at the flex cut-off, 8 PM the night before (13 to 20 hours ahead), so always before the 12-hour cancellation cut-off.
  - On-time cancel: the credit returns (cancellation_refund), the seat and the round seat are freed, the creator may book again. Late cancel: the credit is used, the booking stays as late_cancelled, the round seat is freed, the coach keeps the head (class_seats_used_run counts late_cancelled). No-show: the credit is used, the booking stays as no_show, the round seat stays taken, the coach keeps the head. Either way book_class refuses another session (creator_only: no tryout credit left, never a drop-in), the creator was never attended so nothing carries over, and creator_progress_run reports both as no_show ("Your session was missed", staff chip "No-show").
  - The creator page shows "Cancel this session" whenever the booking is live, even past the cut-off, with "Cancel this session?" and no consequence. The Intro Offer card (creator_upsell_run) shows only after an attended creator session.
- **1. The creator reminder.**
  - New email and push creator_session_reminder, with its own per-email switch like every other email, and a Reform override in RPC voice.
  - Sent 24 hours before the session to each live creator-session booking, instead of the generic class_reminder (a creator booking gets one reminder, never both). A booking made less than 24 hours before gets none, as today.
  - Content: the date, the time, the coach, the studio address line (the location's address when one is stored, otherwise left out), and the cancel line: "Cancel by {cutoff} on your creator page if you cannot make it. After that, or if you do not come, your free creator class is used and cannot be rebooked." {cutoff} is the studio's cancellation cut-off for that session.
  - When the session is still undecided at the moment the reminder goes out, it adds "We'll confirm by {cutoff}." with the flex cut-off. A decided session gets no such line. A session that does not run has its reminder cancelled, as today.
  - The 11 generic reminders already scheduled on hosted for live creator bookings are repointed by the migration to creator_session_reminder at 24 hours before (any whose 24-hour mark has passed by deploy keep their current time, so none is lost).
  - Reform override, proposed wording. Subject: "{first_name}, your creator session is tomorrow at {time}". Body: "Hi {first_name}," / "Your creator session is tomorrow, {date} at {time}, with {coach}.{confirm_line}{address_line}" / "Bring water and your grip socks, and come 10 minutes early to settle in." / "{cancel_line}" / "Open my creator page: {creator_url}" / "See you at the reformer!🎀" / "RPC Studio", each a paragraph with a blank line between.
- **2. The booking emails carry the cancel line.**
  - New token {cancel_line}, the same sentence as in the reminder, with the cancellation cut-off for that session.
  - creator_session_pending gains {cancel_line} (default template and Reform's override).
  - New creator_session_confirmed (email and push, per-email switch, Reform override in RPC voice) with {cancel_line}. It replaces the generic flex_booking_confirmed for creator bookings when the session fills, and the generic booking_confirmed when a creator books a session that is already confirmed. Reform wording, proposed. Subject: "{first_name}, your creator session on {date} is confirmed". Body: "Hi {first_name}," / "Good news, your creator session at {time} on {date} with {coach} is going ahead." / "{cancel_line}" / "Open my creator page: {creator_url}" / "See you at the reformer!🎀" / "RPC Studio".
- **3. The rules, recorded as they stand.**
  - A creator may cancel from the creator page until the studio's cancellation cut-off (or a later free_cancel_until when the studio moved the session), and the tryout credit returns; they may book another session in any open month with seats.
  - A late cancel or a no-show uses the tryout credit. The booking stays on the roster as late_cancelled or no_show, the coach is paid the head, the creator cannot book another creator session on that credit, and they are not carried over.
  - No reservation fee, late cancel fee or no-show fee is ever charged to a creator.
- **4. The creator page.**
  - Before the cut-off the session card shows "Cancel by {cutoff}" and the Cancel button.
  - After the cut-off, while still booked, it shows "Cancellation closed. If you cannot come, your free class is used." and no Cancel button. Leaving a waitlist stays free at any time.
  - After a late cancel or a no-show the status line reads "Free class used", with the Intro Offer card beneath it: creator_upsell_run shows the card after a late cancel or a no-show on a creator session as well as after attending, under all its other conditions as today.
- **5. Separate statuses.**
  - creator_progress_run (and so creator_status_run) returns late_cancelled for a late cancel and no_show for a no-show, instead of no_show for both. When a creator has both, no_show wins.
  - The app's status list gains late_cancelled: staff chip "Late cancel" and "No-show", both in the late tone, both in the status filter and the CSV. Both count as "free class used", and both read "Free class used" on the creator page.
- **6. Security.** No new client-callable function. Re-issued functions keep their grants and are re-issued byte-faithfully from the newest definition with only these changes; every flag read is coalesced; anon stays exactly sixteen, plus the insert-only resend_webhook_inbox.
- **Said out loud.**
  - The reminder moves from 12 to 24 hours for creators only, so it arrives before the 12-hour cut-off and leaves time to cancel. Every other class keeps its reminder as today.
  - Reform's location has no address stored, so the address line is left out of Reform's creator emails until one is added in Settings.
  - A late cancel frees the round seat (Decision 7) while the coach keeps the head; a no-show keeps both.
  - The Intro Offer card opens with "Loved your class?" (134 (f)), which does not fit a creator who never came. After a late cancel or a no-show it drops that opening and reads "Our {plan} gives you {credits} classes in {days} days"; after attending it is unchanged. To confirm at Go.
  - A campaign that gives more than one free class: a late cancel or no-show uses one, and the creator may still book with what is left; the status line still reads "Free class used" until they book again.
  - The generic class_reminder says "tomorrow" in its wording, which is wrong whenever the class is later the same day (a 4 PM class reminded 12 hours before, at 4 AM). Not changed here.
  - The member app and the Webflow embed: nothing here touches public_schedule or the embed, so no re-paste. No store build.

**Status:** recorded 6 Dec 2026, Go given 6 Dec 2026, built in Step 42, migration 397 (`20260834090000`), commit 3de86bc. Build notes: "tomorrow" is {when_word} (today for a reminder kept at its time on the session day); the address line is the location address assembled by key; "We'll confirm by" also drops once the session reaches its minimum, as the page reads it confirmed; template_sample_context carries the new tokens. **Amends:** Decisions 134 (the creator booking), 134 (a) (the creator session emails), 134 (b) (the status line) and 134 (f) (the Intro Offer card). Deanna, 6 Dec 2026.

---

## 134 (j) — Note: What's next after a missed session (recorded 6 Dec 2026)

After a late cancel or a no-show, What's next on the creator page shows only the session step, reading "Free class used", and the Intro Offer card.

- **Today.** creatorSteps (lib/creator.mjs) still lists come to class, post, insights and winners after a missed session, with their "within 7 days" lines, so the page reads as if the creator still has work to do.
- **The change.** When the booking is late_cancelled or no_show, creatorSteps returns only the book step ("Free class used"). The attend, post, insights and winners steps are hidden. The Intro Offer card (134 (j) part 4) sits in What's next under that step, and not also under the status line, so it shows once. With no Intro Offer to show (creator_upsell_run returns nothing), What's next is the one step.
- **A campaign with more than one free class.** Once the creator books again the booking is live and every step returns as today.
- **Tests.** Node: creatorSteps for late_cancelled and no_show returns the one step; attended and live bookings keep every step. A screenshot of the missed state at 375 px.
- **Said out loud.** The brief named the post and insights steps; this also hides come to class and winners, since "only" leaves nothing else. App only, no SQL, no store build, no embed re-paste.

**Status:** recorded 6 Dec 2026, Go given 6 Dec 2026, built in Step 43 (commit 4fc8e6f, app only). **Amends:** Decision 134 (j) (part 4 and the 134 (b) What's next). Deanna, 6 Dec 2026.

---

## 134 (i) — A review note never blocks an invite, and TikTok counts (amendment, recorded 6 Dec 2026)

A creator whose application link is not a clean Instagram profile can still be invited, and a creator may post on Instagram or TikTok.

- **0. Today (STEP 0, read-only).**
  - Reform's campaign has three rows with a review note, all from the CSV import, none invited: Francesca Tanaka (Instagram cell a tiktok.com profile, no handle stored, "Not an Instagram profile link"), Erica Joy Lagason (instagram.com/@itsmeecayieee, handle stored later, "Not an Instagram profile link") and Christine Kyle Marcos (an instagram.com reel link, "A reel or post link, not a profile"). Each has a valid email, is not a coach and passes creator_eligible_run; the campaign is open.
  - The note comes from the importer's handle check (normaliseHandle in lib/creator.mjs). creator_invite (newest definition, migration 394) skips any row with needs_review set, reason "needs review", before it reads the email. The Invite button itself is never disabled; the row shows the note in red.
  - The post step's link check is creator_link_ok in the database (used by creator_submit_post and creator_submit_visit_reel) and instagramLinkOk in lib/creator-status.mjs (used by the post step and the prize reel). Both accept only an instagram.com /reel/, /reels/ or /p/ link, with or without www or https. The sentence is "That doesn't look like an Instagram link."
- **1. A review note is informational.**
  - creator_invite and the Invite button no longer refuse a row for its review note. Of creator_invite's refusals only "needs review" goes; the others stay exactly as today: another studio, campaign not open, no valid email (sentence as today), a coach's email, not eligible, already invited, and not invited yet on a re-send.
  - The applicant row shows the Instagram cell as given (instagram_raw) with a chip instead of the red note: "TikTok" when its host is tiktok.com or a subdomain of it, "Link" for any other link that is not a clean instagram.com profile (a reel or post link, a bio-link page, an instagram.com address the handle check could not read). A row with a clean handle shows no chip.
  - The review note text stays visible in the row, in ordinary text, until staff edit it. The needs_review flag and the Review filter are unchanged.
- **2. Instagram or TikTok on the post step and the prize reel.**
  - Each deliverable link on the post step and the prize-winner's reel accept the same links: an instagram.com reel or post link (/reel/, /reels/ or /p/, with or without www or https, as today) or a tiktok.com video link: tiktok.com/@user/video/{id} (with or without www or m), or a share link vt.tiktok.com/{code} or tiktok.com/t/{code}.
  - One rule in two places that match: creator_link_ok in the database and the app's validator in lib/creator-status.mjs.
  - Refusal sentence, everywhere the old one was used: "That doesn't look like an Instagram or TikTok link."
  - Story screenshots are unchanged.
- **3. Nothing else changes.** The CSV importer and Add a creator keep the same checks and still set the review note for a link that is not an Instagram profile. Deliverables, insights, scoring, winners and the prize are unchanged.
- **4. Security.** No new function is reachable by a client role. The re-issued functions keep their grants; anon stays exactly sixteen, plus the insert-only resend_webhook_inbox.
- **Said out loud.**
  - A creator with no Instagram handle (Francesca) is invited with her TikTok link shown as given; the invitation and the creator page do not need a handle.
  - Share links such as vt.tiktok.com are accepted by their shape alone; the studio sees the link as the creator gave it.
  - The member app and the Webflow embed: nothing here touches public_schedule or the embed, so no re-paste. Web pages the store app already loads: no store build.

**Status:** recorded 6 Dec 2026, Go given 6 Dec 2026, built in Step 41, migration 396 (`20260834080000`), commit cd7af31. Build notes: the row shows the handle under the link when one is stored; Reform's three flagged rows each pass every remaining invite check after deploy. **Amends:** Decisions 134 (the invite and the import's review note), 134 (b) (the post link) and 134 (c) (the prize reel link). Deanna, 6 Dec 2026.

---

## 131 — Recurring plans renew automatically from a saved card or Maya (recorded 4 Dec 2026)

A member on a recurring plan saves a card or a Maya account once, and the plan renews itself at the end of each period. Nobody has to remember to pay, and nothing is cancelled because a charge failed.

- **0. Today.**
  - Recurring plans renew by hand, one period at a time (Decision 66). Every online purchase sets auto_renew false, no method is saved, and Xendit is called with a one-off PAY session.
  - Decision 67 (a) deferred automatic renewal until the studio is on its own Xendit account. This decision builds it now, on the account in use, and says below what happens when the account moves.
- **1. Methods.**
  - Cards and Maya only. Both can be saved through a Xendit Payment Session and charged later with no member present (merchant initiated).
  - GCash is not offered: Xendit lists it for one-off payments only. It stays a pay-now method at checkout and for "Pay now".
  - Saving needs Cards and Maya activated for Tokenization/Recurring in the Xendit dashboard (Payment Channels, then Activate Payment Channels). Deanna checks this before the real test charge.
- **2. Studio switch.**
  - studio_settings.auto_renew_enabled, default off, registered, in Settings, Memberships as "Renew recurring plans automatically". The migration turns it on for Reform (by slug reformcollective), with one audit row.
  - Off means everything stays as Decision 66: no save box, no Payment method section, no card on Home, no charges.
  - The checkout box and the existing-member email and Home card wait until the studio has at least one saved method, which proves the Xendit account tokenises. At Reform, Deanna saves her own first. The Payment method section on Profile shows as soon as the switch is on.
- **3. Checkout.**
  - When a member buys or renews a recurring plan online, the checkout shows "Save this method and renew automatically", ticked. The member can untick it.
  - Ticked, the Xendit session asks to save the method (allow_save_payment_method forced for that session). On success the payment token is stored and that membership's auto_renew is set true.
  - If the member paid with GCash, nothing can be saved: the plan is bought for one period as today, and My plan shows "Add a payment method to renew automatically", which goes to Profile.
  - Packs, drop-ins, intro offers, private packs, group plans, gift cards and the shop never show the box.
  - A guest buying without an account (Decision 118) is not offered it. They can save a method from Profile once they set up their account.
- **4. Profile, Payment method.**
  - Shows the saved method as brand and last four ("Visa ending 4242", "Maya ending 1234"), never more.
  - "Add a payment method" (when none) and "Replace" open a Xendit SAVE session, which charges nothing. Replacing removes the old token on Xendit once the new one is saved.
  - "Remove" asks once ("Auto-renew will turn off. You'll renew by hand."), deletes the token on Xendit and turns auto-renew off on every membership.
  - One saved method per member per studio.
- **5. The Auto-renew switch.**
  - On My plan, each recurring membership has an "Auto-renew" switch with "Renews {date} for {amount}" under it. It can only be on when a method is saved; with none, it reads "Add a payment method to renew automatically" and goes to Profile.
  - Turning it off keeps the plan to the end of the period, then it renews by hand as in Decision 66.
- **6. Renewal.**
  - On the period end day, in studio time, the membership is charged from the saved method.
  - The amount is the plan's price that day through plan_price_now_run: the list price, or the sale price while a promotion on the plan is running (117 (a)). Promo codes are never applied at renewal. A pending switch (124) charges the new plan's price.
  - The charge is a Xendit payment request on the saved token, keyed by our purchase id so a repeat is never a second charge. Each attempt is one xendit_purchases row (kind renewal). On success, one payments row (source auto_renew, shown in Sales as "Auto-renew (Xendit)"), the period moves on through advance_membership_period_run exactly as a manual renewal (Decision 3 resets credits), and plan_purchased goes out exactly as a manual renewal sends it today (121), subject "Your {plan} is renewed".
  - A plan whose sale window has ended (132) still renews. A plan archived by the studio still renews the members already on it.
- **7. Reminder.**
  - Three days before each renewal: "Renews {date} for {amount}", once per period, email and push.
  - For an auto-renew membership this replaces the Decision 66 membership_expiring email (seven days, "Renew for another month"). A membership with auto-renew off keeps that email.
- **8. A charge that fails.**
  - Day 0 is the period end day. A failure on day 0 is retried on day 2 and day 5 (studio days). Each failure sends one warm email: "We could not charge your card for {plan}. Update your payment method or pay now and your classes carry on." with Update payment method and Pay now buttons.
  - From day 0 to the third failure the membership stays active and the member books as normal.
  - After the third failure the membership goes to past_due and booking is blocked until it is paid. Bookings already made stand (Decision 4). Nothing is cancelled: an auto-renew membership in past_due is not moved to expired by the Decision 4 grace.
  - If it stays unpaid for 30 days after the third failure, it ends (expired) and one email goes out: "Your {plan} has ended". No charge is made then, and nothing else is cancelled: bookings already made stand.
  - "Pay now" (the existing one-off checkout) or saving a new method and tapping "Retry" charges at once. Success clears past_due, starts the new period from the old end (never a gap, never a second membership) and stops the retries.
  - The sweep runs hourly at 46 minutes past and charges only from 9:00 studio time, at most once a studio day per membership. A charge Xendit has not answered after 24 hours counts as failed. Retry (member) and Retry now (staff) try at once. No attempt starts while another on the same membership is still pending.
- **9. Decision 124 stays.**
  - Cancel at period end: no renewal charge, the plan ends on the date as today, the reminder is not sent.
  - Switch: the next renewal charges and starts the new plan, then the old one ends, as 124 (5).
  - Freeze: a frozen membership is never charged. The freeze already moves renews_on, so the renewal happens on the moved date after unfreeze. A charge never runs on a day the membership is frozen.
- **10. Members already on a recurring plan.**
  - Nothing changes in their current period.
  - One email, "Switch on auto-renew so you never miss a class", with a link to Profile.
  - A Home card with the same line that goes to Profile. It shows until a method is saved or the member closes it, and never again after either.
  - Once a method is saved, auto-renew is on and starts at their next renewal.
- **11. Staff.**
  - Member page, Membership: the saved method (brand and last four only), auto-renew on or off, the next charge date and amount, and the last charge result ("Charged ₱4,500 on 25 Dec" or "Failed 27 Dec: card declined, next try 30 Dec"). Buttons "Retry now" (desk-up) and "Turn off auto-renew" (desk-up, audited). Staff never add or see a token.
  - Members list: an "Auto-renew" filter (on, off, failing).
  - A failed charge appears in the retention view (Decision 79) under a "Payment failed" section with the reason and the next try. It shows in the Morning Brief on day one, as Decision 4 says.
  - Sales shows each automatic renewal with the source "Auto-renew (Xendit)".
  - Settings, Memberships: the switch and a count of members with a saved method, on and failing (manager-up).
- **12. Security.**
  - Payment tokens and Xendit method ids live only on Xendit and in a server-only table, member_payment_methods. No client role can read it or write it, and RLS is on with no client policy.
  - A member reads only their own brand and last four through an authenticated function (my_auto_renew), guarded by auth.uid() with coalesce. Every write goes through definer functions or the service role.
  - No new anon surface: the anon list stays exactly sixteen plus resend_webhook_inbox. The save, charge, and token events arrive on the existing Xendit callback route and through xendit_webhook, verified the same way (the callback token hash checked in SQL before anything is stored), resolved from our own reference id, and idempotent on Xendit's event and payment ids so a replay changes nothing.
  - The secret key stays decrypted only in the server runtime, as today. The database starts each charge by posting a batch signed with the studio's dispatch key (the Decision 128 key, already in Vault for Reform) to a server route, which decrypts the key, asks Xendit to charge, and answers per charge. The route refuses anything unsigned, stale or not marked as a charge.
- **13. Moving to RPC's own Xendit account.**
  - It is a settings change: the new keys are connected in Settings, Payments.
  - Saved methods belong to the Xendit account that saved them and cannot be moved. When the keys change, every saved method for the studio is marked unusable, auto-renew turns off until a method is saved again (saving one turns it back on), and each affected member gets one email and the Home card asking them to add their method again. Until they do, their plan renews by hand.
- **14. Tests.** Xendit calls are mocked in the suites.
  - Checkout saves a method and sets auto-renew; unticked or GCash saves nothing.
  - A renewal on the period end creates the new period and one payments row.
  - Failure on day 0, 2 and 5, then past_due with booking blocked; existing bookings stand.
  - A manual payment clears past_due; Retry after a new method charges at once.
  - Cancel at period end prevents the charge; a frozen plan is skipped and renews after unfreeze; a switch applies at renewal.
  - A member cannot read another member's method; nobody reads a token.
  - A replayed webhook changes nothing.
  - The existing-member card shows once and goes after a method is saved.
  - One real end-to-end on hosted with Deanna's own card, charged once for a test renewal and refunded, under her written authorisation of 4 Dec 2026.
- **Said out loud.**
  - The brief listed GCash or Maya. Xendit's own documentation lists GCash for one-off payments only, so this records cards and Maya. Deanna confirmed (4 Dec 2026).
  - Decision 67 (a) said to wait for RPC's own Xendit account. The brief builds it now on the current account, accepting that members re-link when the account moves (part 13).
  - The brief did not name a studio switch. Decision 67 (a) called it a per-studio switch, so this records one, on for Reform, off for every other studio.
  - Decision 4 gives a 7-day grace and then expiry. For an auto-renew membership the retry days 0 to 5 are the grace, then past_due with booking blocked, and it ends after 30 unpaid days with one "Your {plan} has ended" email. Deanna set the 30 days at the Go (4 Dec 2026). A membership renewed by hand keeps Decision 4 as it is.
  - "A discount that was set to recur on the plan" is read as a promotion running on the plan on the renewal day (117 (a)), since that is the only discount a plan carries. Codes never apply at renewal.

**Status:** built in Step 24, migration 382 (`20260833940000`). One migration: member_payment_methods, auto_renew_invites, the attempts as xendit_purchases rows (kind save or renewal), the switch, the save and charge paths through xendit_webhook, the daily renewal, retry and 30-day end sweep, the reminder, the templates, and the re-issues needed, byte-faithfully with their _run twins kept. No new anon surface. No store build. Not built yet: the Morning Brief line for a failed charge (part 11). **Amends:** Decision 4, 66, 67 (a), 121. **Reuses:** Decision 3, 40, 79, 88 (e), 111 (refund), 117 (a), 124, 132. Deanna, 4 Dec 2026.

**Note, Step 26 (4 Dec 2026): where Payment method sits.** The Payment method section (add, replace, remove) moves from Account, Your details to Account, How you pay, with the same behaviour and the same rule for showing it (the studio switch). It sits right under the "How you pay" card and above "Questions about a payment?". Your details keeps one line in its place, "Payment method: see How you pay", linking there. Back from a Xendit save, the member returns to How you pay. Everything that pointed to the section now points to How you pay: the failed-charge and invite emails (their link tokens, so the same migration as 132 (a)), their pushes, the Home card and the My plan box. Tested: the section renders on How you pay and not on Your details. Said out loud: the brief says "above the payment history", but How you pay has none; payment history has been on My purchases since Decision 88 (c), so the section goes above the questions card. Deanna, 4 Dec 2026.

---

## 133 (a) — Members cannot write booking rows directly (amendment, recorded 4 Dec 2026)

Found while building Decision 133. A signed-in member can insert a booking row straight into any class and update any column of their own bookings, through two RLS policies (bookings_self_insert and bookings_self_update) that check only whose booking it is. This skips every rule in book_class: capacity, payment, the waiver, the booking window, and now the coach join rule.

- **0. Today.**
  - Proved locally and rolled back: as a seeded member, one update set a late-cancelled booking's payment source to comp and cleared its late flag (1 row), and one insert put a comp booking into a future class with no seat check (1 row).
  - Hosted has the same two policies. The app never writes bookings directly: every member write goes through SECURITY DEFINER functions (book_class, cancel_booking, move_booking, respond_to_offer, the checkout and free class paths), which do not need these policies.
  - This is the "RLS decides which rows, never which columns" rule from migration 035, on bookings.
- **1. The change.**
  - Drop bookings_self_insert and bookings_self_update. Members keep bookings_self_read. Staff keep bookings_desk_write.
  - Nothing a member sees changes.
- **2. Tests.**
  - A member's direct insert and direct update of a booking change nothing (an insert is refused; an update affects 0 rows).
  - Booking, cancelling, moving, waitlist offers and checkout still work for a member, which the existing suites already cover.
- **Said out loud.**
  - This is a security fix found during Step 25, not part of the brief. Deanna gave the Go to ship it in the same migration as Decisions 132 and 133 (4 Dec 2026).
  - After the build, a read-only audit of hosted bookings since 1 Nov looks for rows that look directly written: comp bookings with no function trail, and status changes with no audit or cancellation record. It reports the count and the members involved and changes nothing.

**Status:** built in Step 25 with Decisions 132 and 133, migration 381 (`20260833930000`). No new function, no new anon surface. **Amends:** migration 001 §16 (the bookings policies), Decision 133. Deanna, 4 Dec 2026.

---

## 133 — Coaches join a class, never lead it (recorded 4 Dec 2026)

A coach who books a class as a member is there to fill a mat next to paying members, not to make a class run. Their booking can join a class members have already booked; it never confirms a class, never makes it run and never adds to anyone's pay.

- **0. Today.**
  - Reform has 11 active coaches. 5 of their logins also have a member row (Deanna, Illiana, Joseph, Kai, Rhon), all leads with no plan ever. No active coach has ever booked a class as a member.
  - The Complimentary Team plan is recurring, free, staff only, with 3 live holders: Deanna's second login, Karla (manager) and Allyza. None of them is a coach. None of their 17 bookings is booked or attended today.
  - A coach booking as a member today counts like any member: toward the flex minimum, the confirm, the heads at the cut-off and pay heads.
- **1. What a join booking is.**
  - A booking the member makes themselves (Book, checkout, the waitlist, a move, and a free first class) is a join booking when, at the moment it is made, either the login is an active coach at this studio (an active studio_staff row with an active instructor), or the booking is paid with the Complimentary Team plan (a staff-only plan with price 0, matched by plan, not by name).
  - It is stamped on the booking when it is made (bookings.is_join) and never re-derived, so a coach who leaves later does not change old bookings.
  - Staff adding a coach to any class from the roster, the desk or a walk-in is not a join booking. That path is unchanged and counts as it does today.
  - A coach account booking a free first class follows the same rule: it needs one paid non-coach booking in the class and never counts (Deanna, 4 Dec 2026).
- **2. When a coach may join.**
  - Only when the class already has at least one paid booking by a member that is not itself a join booking. Paid means the same as for the flex minimum: booked or attended, not an unpaid drop-in (81 (b)) and not a checkout hold (88 (e)).
  - Refused otherwise with "Coaches can join a class once a member has booked it."
  - A coach cannot join a class they teach: "You're teaching this class."
  - It never takes the last seat while a paying member is on the waitlist: refused with "This class is full." A join booking on the waitlist is offered a seat only when no other kind of booking is waiting.
- **3. What it never counts toward.**
  - The flex minimum, the reached-minimum latch and its chips ("{n} more to go" counts paying members only), the held-open confirm (129), the heads at the cut-off and the heads at the start, seats used and pay heads (75 (l)), the core-class rescue and the flex rescue.
  - It still takes a seat: it counts toward capacity and "spots left" like any booking.
- **4. When the last paying member leaves.**
  - If, before the class starts, the class has join bookings and no paid non-join booking left (a cancel, a move, a checkout hold expiring, staff removing the member), every join booking on it is cancelled at once with no penalty: the credit or plan use is returned as for a studio cancellation, nothing is owed, no late cancel and no strike.
  - The person gets a short email, "The {time} class no longer has members booked, so your spot was released.", signed "Thank you!" then "RPC Studio", with its push twin.
  - The class itself follows its own rules from there (flex cut-off, held open, core).
- **5. Tests.**
  - Refused on an empty class and on a class with only an unpaid drop-in or a checkout hold; allowed with one paid member.
  - Not counted in the flex minimum, the chip, the held-open confirm, the heads at the cut-off, the start heads or pay.
  - Released, with no penalty and one email, when the last paying member cancels.
  - The waitlist wins the last seat. A coach's own class is refused. The Complimentary Team plan makes a join booking for a non-coach. A staff roster add of a coach counts as today.
- **Said out loud.**
  - The brief gave one refusal sentence. Its own class and the last seat needed their own words, so "You're teaching this class." and the existing "This class is full." are proposed.
  - "Paid booking" uses the flex minimum's rule, so an unpaid drop-in or a 30-minute checkout hold does not open a class to coaches.
  - The brief does not say what happens to a coach's paid drop-in when it is released. It is returned the way a studio cancellation returns it.
  - The release email goes to team members only, so it signs off "Thank you!" then "RPC Studio", as coach emails do.
  - Every place that counts paid seats for the minimum, the confirm, the cut-off or pay is re-issued byte-faithfully with the join bookings left out (about fifteen functions: evaluate_commitment, snapshot_start_headcount, occurrence_paid_count_run, member_flex_states, tg_flex_reached_minimum, flex_pending, class_seats_used_run, instructor_roster_pay, schedule_range, dashboard_today_classes and the rescue and late-flex readers). The website embed reads chips from the server, so it needs no re-paste.

**Status:** built in Step 25, migration 381 (`20260833930000`), with Decision 132: bookings.is_join, the join check in the member booking paths, the release on the last paid cancel, one email template with its push entry, and the counters re-issued byte-faithfully with their _run twins kept. No new anon surface. No store build. **Amends:** Decision 21 (f), 75 (l), 81 (b), 129. **Reuses:** Decision 88 (e), Decision 128. Deanna, 4 Dec 2026.

---

## 132 (a) — A plan before its sale window shows on /buy as Coming soon (amendment, recorded 4 Dec 2026)

A plan whose sale starts later is announced on /buy instead of hidden, so members can put the start in their calendar and come back for it.

- **0. Today.**
  - Decision 132 hides a plan from /buy until "On sale from" and after "On sale until". /buy/{plan} shows "This offer starts {date} at {time}." with no buy button.
  - studio_by_slug carries each public plan with its sale sentence (sale_line), but not the start and end times.
  - Reform has two plans with a window on hosted, "12 Classes for the Price of 10" and "6 Classes for the Price of 5", both badged "⚡ 12.12 Flash Deal", on sale 12 Dec 00:00 to 23:59 Manila time. There is no plan named "10 + 2 Class Pack"; this records the first one as the report's example.
- **1. The preview card.**
  - On /buy, for every viewer (guest or signed in), a public active plan whose sale starts in the future shows where it would sit when live (featured first, then sort order), as a preview card: name, badge, the price it will have at the start (plan_price_now_run at the sale start, so a promotion timed with the window shows), the description, and "Starts {weekday} {date}, {time}" in the studio's time zone and clock format (for example "Starts Saturday 12 Dec, 12:00 AM").
  - In place of Buy: a button "Add to my calendar" and a second link "Add to Google Calendar". The card is not a link to /buy/{plan}.
  - /buy/{plan} for a plan before its start (guest and member) shows the same preview card instead of the "This offer starts" sentence.
  - My plan and checkout are unchanged: a plan before its start stays hidden there, as Decision 132 says.
- **2. Add to my calendar.**
  - One route on the member host, /buy/{plan}/reminder.ics, built by the server from studio_by_slug's plan list. No new function and no new anon surface. It answers 404 for a plan that is not public, not active, has no start in the future, or belongs to another studio.
  - The file: METHOD:PUBLISH, one VEVENT, UID {plan id}@{member host}, DTSTAMP now, DTSTART the sale start and DTEND the sale end, both in UTC.
  - SUMMARY "{badge} {studio short name} {plan name}: {first line of the description}". The short name is the banner name from Decision 130 ("RPC"), else the studio name. With no badge the badge is left out; with no description the colon and line are left out.
  - DESCRIPTION: the plan's /buy link, then "Ends {time}" in the studio's clock format. URL: the plan's /buy page.
  - Three alarms (VALARM, DISPLAY): 15 minutes before the start, at the start, and 4 hours before the end.
  - Text is escaped and lines are folded at 75 octets as RFC 5545 says, never inside a multi-byte character, with CRLF line ends. Served as text/calendar with a filename, so iPhone opens the Calendar add sheet and Android and desktop open the default calendar.
  - A window with a start and no end: DTEND is one hour after the start, there is no 4-hour alarm and no "Ends" line.
- **3. Add to Google Calendar.**
  - A calendar.google.com template link built from the same data: the same title, the same UTC start and end, the same description, and the studio's time zone.
- **4. At the start and at the end.**
  - A timer on the open page turns the preview card into the normal plan card with its Buy link at the start minute, with no reload. The server already treats the plan as on sale from that minute (Decision 132), so the link works.
  - At the end the card goes, as Decision 132 says. An open page drops it at the end minute by the same timer.
  - Plans with no "On sale from" are unchanged.
- **5. Staff.**
  - Settings, Plans: a plan with a future start gets a "Preview .ics" link next to its "Starts {date}" chip, opening the member host's /buy/{plan}/reminder.ics, so the file can be tested before launch. A staff-only or archived plan has no file, so no link.
- **6. Tests.**
  - /buy shows a preview card for a future plan, a normal card with Buy for a live plan, and nothing after the end.
  - For a Manila window the .ics has DTSTART and DTEND in UTC, the three alarms, the folded description with the buy link, and METHOD:PUBLISH and the UID.
  - The Google link carries the same dates. The client flip happens at the start minute. A plan without a window is untouched.
- **Said out loud.**
  - The brief expected no migration. studio_by_slug carries only the sale sentence, not the times, and an anonymous reader cannot read membership_plans, so the .ics and the timer have nothing to read. This needs one migration: studio_by_slug re-issued byte-faithfully with sale_starts_at, sale_ends_at and the price at the start added to each plan. Same signature, create or replace, so its grants stay; no new function, and anon stays exactly sixteen plus resend_webhook_inbox.
  - The brief said /buy shows the card for guest and member. /buy is one page for both; this also puts the card on /buy/{plan}, which today shows only the sentence, so a shared plan link does not dead-end. My plan is left as Decision 132 has it.
  - The brief's example time is in the studio's clock format; Reform's is 12-hour, so the 12.12 plans read "12:00 AM".

**Status:** built in Step 26, migration 383 (`20260833950000`): studio_by_slug re-issued with the window and start_price, the .ics route, the card and its timer, the Google link and the staff link. The website embed is not touched. **Amends:** Decision 132. **Reuses:** Decision 118, 130. Deanna, 4 Dec 2026.

---

## 132 — A plan can have a sale window (recorded 4 Dec 2026)

A plan can be put on sale from a date and taken off sale at a date, without anyone remembering to change its Visibility at midnight.

- **0. Today.**
  - A plan is on sale online when it is active and its Visibility is public. Members read plans through RLS (public, or a plan they hold); xendit_begin_purchase, plan_buy_begin and sell_plan_at_desk each check active and public, and refuse with "that plan is not on sale".
  - The plan pages (/buy, /buy/{plan}, My plan, checkout) are rendered fresh on every request. No cache holds plan data: the public schedule cache and the calendar feed cache carry classes only.
- **1. The fields.**
  - Two optional columns on membership_plans: sale_starts_at and sale_ends_at (timestamptz, either or both blank; when both are set the end is after the start).
  - Settings, Plans, next to Visibility and Maximum sold: "On sale from" and "On sale until", date and time in the studio's time zone. Blank means no limit on that side.
- **2. Outside the window.**
  - The plan is treated as hidden everywhere a member or a guest can buy: My plan, /buy, /buy/{plan} (which reads "This offer has ended." or "This offer starts {date}." instead of a buy button), the checkout options (88 (d)) and a plan change offered to a member (124).
  - Every purchase path refuses a purchase that starts outside the window with "This offer has ended." or "This offer starts {date}.": xendit_begin_purchase, plan_buy_begin and a code checkout.
  - Inside the window the plan follows Visibility as today. A staff-only plan stays staff only.
  - Staff can still sell it. The staff "Record a payment" plan list and the desk sell sheet show it with a "Not on sale" tag.
- **3. What the window never touches.**
  - Memberships already bought stay valid and renew, freeze and pause as normal, whatever the window says.
  - A 30-minute checkout hold that began inside the window completes when it is paid, even if the window ends during the hold (88 (e)). The check is made when the purchase begins, never again at payment.
  - A plan change a member chose inside the window happens at their period end even if the window has closed by then.
  - Promo codes, sale prices and gift cards keep their own dates.
- **4. The plans list.**
  - One chip per plan in Settings, Plans: "Starts {date}" before the start, "Ends {date}" while on sale with an end date, "Ended" after the end. No chip when there is no window or only a start that has passed.
  - {date} is day and month ("15 Dec"), with the year when it is not this year. The refusal sentence adds the time in the studio's clock format ("This offer starts 15 Dec at 9:00 AM.").
- **5. Caches.**
  - Every plan read is live and compares with now(), so a plan appears and disappears at the exact minute with no job. Nothing is marked for rebuild because no cache holds plans, and no timed job is added to the minute sweep.
  - If a cache that holds plans is added later, it marks the studio through the existing public_schedule_dirty rebuild at each boundary.
- **6. Tests.**
  - Hidden before the start and after the end, visible inside, for a member and for an anonymous /buy reader.
  - Both refusal sentences from each purchase path. A hold begun inside the window still activates after the end.
  - An existing membership on an ended plan renews and freezes. The staff list shows "Not on sale". The three chips. A read one minute either side of each boundary flips with no job run.
- **Said out loud.**
  - The brief's chips were "Starts {date}", "Ended {date}" and "Ended". "Ended {date}" reads wrongly for an end still to come, so this records "Ends {date}" while on sale with an end date. Deanna confirmed (4 Dec 2026).
  - The brief asks for caches marked at each boundary. No cache holds plan data today, so there is nothing to mark and no timed job is needed; the boundary test checks the live flip instead. Deanna confirmed (4 Dec 2026).
  - The desk sell sheet on a class roster (sell_plan_at_desk) is a staff path, so it is treated like "Record a payment": shown with the tag, still sellable.
  - Decision 131 is reserved for the auto-renew build that follows (Deanna, 4 Dec 2026).

**Status:** built in Step 25, migration 381 (`20260833930000`), with Decision 133: the two columns, studio_by_slug's plan list carrying the sale sentence, and the window check in each purchase path, re-issued byte-faithfully. The member read policy is unchanged, because the coach desk reads plans through it and must still see an off-sale plan with its tag; every member and guest buy list filters by the window in the app, and the purchase functions enforce it. No new anon surface (sixteen plus resend_webhook_inbox). The website embed is not touched. **Amends:** Decision 24 (a), 88 (d), 88 (e), 118, 124. **Reuses:** Decision 23 (renewals), Decision 117, Decision 120. Deanna, 4 Dec 2026.

---

## 130 — "The app is here": a store banner on Home (recorded 3 Dec 2026)

When a studio has a store app, members on the web are told about it at the top of Home and sent to the right store for their phone. Inside the native app nothing changes.

- **0. Today.**
  - Home shows the "Add {studio} to your home screen" card (Decision 51, components/member/install-card.tsx) until it is dismissed or the page runs standalone. Its ✕ writes a member_dismissals row, so it stays dismissed on every device.
  - Settings has a "Your app" section linking to /install. /install and /instructor/install show the Add to Home Screen steps.
  - Since 127 (a) none of these show inside the native shell (lib/native-shell.mjs).
  - Settings, Store apps holds the verification fields from Decision 52a (Android package and fingerprints, iOS team and bundle) on the studios row. It has no store links.
- **1. Two store links.**
  - Settings, Store apps gains three optional fields: "App Store link", "Google Play link" and "Name on the banner". Owner only, like the rest of the page.
  - "Name on the banner" is the short name the banner title uses (up to 30 characters). Empty means the studio's display name.
  - Stored on studios beside the 52a fields, as app_store_url, google_play_url and app_banner_name, all nullable. The database refuses anything that is not https://apps.apple.com/... or https://play.google.com/... respectively, so a typo cannot send members to the wrong place. Blank clears the field.
  - studio_by_slug carries all three, as it already carries the 52a fields (drop and recreate, anon kept, the count stays sixteen). The links are public anyway: they are store pages.
  - Reform's App Store link and banner name are set in the same migration: https://apps.apple.com/us/app/rpc-pilates-studio/id6819538216 and "RPC", by slug reformcollective, with one audit row. Google Play stays empty until the listing is approved.
- **2. The banner.**
  - Shown at the top of Home, on the web only (the 127 (a) shell check), in place of the "Add to home screen" card, whenever the link for the member's platform is set.
  - Which store:
    - iPhone or iPad goes to the App Store. An iPad that reports itself as a Mac (touch points above 1) counts as an iPad.
    - Android goes to Google Play.
    - Desktop or anything else goes to the App Store if set, else Google Play.
    - If that platform's link is empty, no banner, and the old card shows as its fallback only when neither link is set. So an Android member at Reform today sees neither (Play is empty, App Store is set).
  - Look:
    - The app icon at 48 px, rounded 12 px, on a white tile with a soft pink shadow.
    - Title "The {name on the banner} app is here! 🎀", falling back to the studio's display name. Reform reads "The RPC app is here! 🎀".
    - Line "By popular demand. Faster booking, your plan at a glance, and a ping when your class is confirmed."
    - A pink pill button "Get it on the App Store →" or "Get it on Google Play →", opening the store in a new tab.
    - A blush gradient background with a 1.5 px accent border, two small ✦ sparkles, and a ✕ top right.
  - The icon: brand/rpc-app-icon-1024.png is Reform's own app icon, so it is resized once into a small web asset at public/app-icons/reformcollective.png (96 px, for the 48 px tile at 2x). A studio with no file there uses its existing PWA icon (/icon/192, Decision 51), so another tenant never shows RPC's icon.
  - ✕ hides it for 30 days on that device: localStorage with try and catch, and if storage is unavailable it simply hides for the visit. After 30 days it shows again.
  - The card mounts hidden and reveals itself after the client checks (shell, platform, dismissal), as the old card does, so nothing flashes in the shell.
- **3. Settings and /install.**
  - Settings "Your app" (web only, as today): when a link for the member's platform is set, the first line is "Get the {studio name} app →" to the store, and "Or add it to your home screen →" to /install is the second. With no link, as today.
  - /install and /instructor/install: when a link is set, the page opens with the store button first, then "Or add it to your home screen" and the existing steps. With no link, as today. In the shell, as 127 (a): "You're already in the {studio} app."
- **4. Tests.**
  - A node test of the one pure rule (lib/app-banner.mjs): shown for a fresh web member when the link is set; hidden under the shell flag; hidden after ✕ and shown again after 30 days; App Store for iPhone, iPad and iPad-as-Mac, Google Play for Android, App Store then Google Play for desktop, nothing when that platform's link is empty; the old card shows only when neither link is set.
  - A node test: /install renders the store link before the steps when a link is set.
  - A source test: Home, Settings and both /install pages call the one rule, and none of the new copy has an em dash.
  - SQL: the two columns refuse a wrong host, studio_by_slug returns them, anon is sixteen.
  - Checked in the browser preview, then on the live member Home in a desktop browser after the deploy.
- **Said out loud.**
  - The brief's title is "The RPC app is here! 🎀" using the studio display name. Reform's display name on hosted is "RPC Pilates Studio", so Deanna added the optional "Name on the banner" field (3 Dec 2026), set to "RPC" for Reform; other studios fall back to their display name.
  - The brief says the ✕ works "the same approach as the old card", with localStorage. The old card in fact stores its dismissal on the server, so it follows a member across devices. This decision does what the brief asks: per device, 30 days, localStorage. The old card keeps its own server dismissal as its fallback.
  - Setting Reform's link is a write to production. It goes in through the migration at supabase db push (with an audit row), not as a separate hosted write, so it needs no one-off authorisation of its own.
  - The website embed is not touched and does not need a re-paste.

**Status:** built in Step 22, 3 Dec 2026. One small migration (379, `20260833910000`): three studios columns (two with host checks), studio_by_slug recreated with them (anon kept, sixteen plus resend_webhook_inbox), Reform's App Store link and banner name set by slug with an audit row. **Amends:** Decision 51 (the install card), Decision 52a (Store apps), Decision 127 (a). **Reuses:** lib/native-shell.mjs. Deanna, 3 Dec 2026.

---

## 130 (a) — One app link for the bio and the website: /get (amendment, recorded 4 Dec 2026)

A studio gets one link, {member host}/get, that sends each visitor to the right store for their phone. It is the link for an Instagram bio and the website's "Download the app" buttons.

- **0. Today.**
  - The store links live in Settings, Store apps (app_store_url, google_play_url, Decision 130). Reform has the App Store link; Google Play is empty until the listing is approved.
  - A studio that wants one link has to pick /install, which shows the Add to Home Screen steps under one store button. That button is the visitor's own platform's store, and on a desktop the App Store if set, else Google Play (lib/app-banner.mjs, storeFor). /install never shows both store buttons today.
- **1. The route.**
  - GET {member host}/get, a route handler, public (no sign-in, like /install). It reads the studio through anonStudio (studio_by_slug already carries both links), so it adds no function and the anon list stays sixteen. An unknown studio is a 404.
  - The platform comes from the request's User-Agent, through the same platformOf rule the banner uses: iPhone, iPad or iPod is iOS, Android is Android, anything else is other.
  - Where it sends the visitor (a 302):
    - iOS: the App Store link.
    - Android: the Google Play link.
    - Other (desktop, unknown), or a phone whose own store link is empty: /install.
    - Neither link set: the member home, /.
    - Inside the native app (the shell's user agent, StudiiorApp/1): the member home, never a store.
  - Never cached: the Decision 126 (a) route shape (fetchCache force-no-store, revalidate 0, dynamic force-dynamic) and Cache-Control "private, no-store". It sets no cookie, adds nothing to the store URL, forwards no query string and logs nothing of its own.
  - /get is neutral for Decision 127 (b): visiting it never changes which side the app opens on.
- **2. /install on a desktop or unknown device.**
  - The brief says /install "already shows both store buttons first". It shows one today, so to make it true where /get sends people: on a desktop or unknown platform with both links set, /install shows both store buttons first, App Store then Google Play, then "Or add it to your home screen" and the steps. A phone still sees only its own store's button. With one link set, as today.
- **3. Settings, Store apps.**
  - A new block at the top, "Your app link": the studio's {member host}/get in full, a Copy button (copies the link and says "Copied"), and the line "Use this one link in your Instagram bio and website buttons."
  - Shown whenever the page is, with the note "Add a store link below and this link sends phones to it." while neither store link is set.
- **4. Tests.**
  - A node test of the redirect rule: iPhone, iPad and iPod to the App Store; Android to Google Play; desktop and an unknown agent to /install; an iPhone with the App Store empty and an Android with Google Play empty to /install; neither set to /; the shell agent to /.
  - The route answers 302 with Cache-Control "private, no-store" and no Set-Cookie, and declares the 126 (a) exports; test/route-cache.test.mjs pins /get's verdict.
  - /install on a desktop agent with both links renders both store buttons before the steps.
  - A source test: Settings, Store apps shows the /get link, the Copy button and the line, word for word; none of the new copy has an em dash.
  - After the deploy, /get is called on hosted with an iPhone, an Android and a desktop agent.
- **Said out loud.**
  - An iPad in desktop mode reports itself as a Mac, and a server cannot see touch points, so /get sends it to /install. /install's desktop rule then shows the App Store button first, so it still lands one tap from the right store.
  - Instagram's in-app browser reports the phone's platform, so a bio tap on an iPhone goes straight to the App Store page.
  - At Reform today an Android visitor goes to /install, because Google Play is empty. /install on Android shows the Add to Home Screen steps with no store button. Once the Play link is saved in Settings, /get sends Android there with no change to the link.
  - The Webflow schedule embed is not touched. The website's own buttons are edited in Webflow, not here.

**Status:** recorded 4 Dec 2026, Go given 4 Dec 2026, built in Step 28. App only: no migration and no new anon surface (sixteen plus resend_webhook_inbox). No store build. **Amends:** Decision 130 (part 3, /install), Decision 127 (b) (a neutral path). **Reuses:** Decision 126 (a), lib/app-banner.mjs, anonStudio.

---

## 130 (b) — The install page once the app is in the stores (amendment, recorded 4 Dec 2026)

When a studio has its app in a store, /install and /instructor/install stop teaching Add to Home Screen and simply hand the visitor the store. With no store link, the page is as it was.

- **0. Today.**
  - Both pages are one view (app/member/install/view.tsx). With a store link set (Decision 130 part 3, 130 (a) part 2) the page shows the studio icon, the heading and the welcome line, then the store button or buttons (a phone sees its own store, a desktop or unknown device sees both when both are set, App Store first), then "Or add it to your home screen", then on a desktop a QR of the page itself ("Scan to open this page on your phone."), the in-app browser warning on a phone, the Safari and Chrome steps, and on Android the Install button.
  - /get (130 (a)) sends a desktop or unknown device to /install, so that page is now where a computer visitor lands from the website and the bio.
  - Reform has both links set on hosted (checked after Step 28).
- **1. Store mode.**
  - The page is in store mode when the studio has at least one store link set (hasStoreLink, lib/app-banner.mjs) and the visitor gets at least one store button from installStores (see "Said out loud" for the one case where they do not).
  - In store mode the page shows only:
    - the heading: the studio icon tile and the title as today ("{studio}" on /install, "{studio} · Instructors" on /instructor/install);
    - on a phone (iPhone, iPad, iPod or Android): the visitor's own store button, and nothing under it;
    - on a desktop or unknown device: the store buttons, App Store first, then under them a QR code for each button side by side, each encoding that store link exactly (no tracking, no redirect through /get), labelled "App Store" and "Google Play" under the code, and under the pair the line "Scan with your phone to get the app". With one link set, one button and one QR with its label, and the same line.
  - Not rendered in store mode: the welcome line, "Or add it to your home screen", the QR of the page and its line, the in-app browser warning, the Safari and Chrome steps, the "Using an Android phone?" and "Using an iPhone?" folds, and the Android Install button.
  - The store buttons look as today (the pill with the app icon, opening the store in a new tab). The QR codes are drawn on the server with the same qrcode library and colours as today's page QR, each in its own white rounded tile.
- **2. No store link.**
  - Unchanged: the welcome line, the home-screen steps for the visitor's platform, the page QR on a desktop, the in-app browser warning and the Android Install button.
- **3. Inside the native shell.**
  - Unchanged from 127 (a): "You're already in the {studio} app." and "Go to Home →", in store mode and out of it.
- **4. Unchanged elsewhere.**
  - Settings "Your app" (130 part 3) and the Home banner and card (130 part 2, Decision 51) are not touched. Settings, Store apps and /get are not touched.
- **5. Tests.**
  - A node test of the one pure rule that picks the mode, with both links, one link and none, for iPhone, Android, desktop and an unknown agent.
  - /install rendered for a desktop agent with both links: two store buttons, App Store first, two QR codes whose decoded text is exactly the two store URLs, the labels "App Store" and "Google Play", the line, and none of "Or add it to your home screen", "On iPhone (Safari)", "On Android (Chrome)" or "Scan to open this page on your phone.".
  - The same for an iPhone and an Android agent: one button, its own store, no QR and no steps.
  - With no link: the old page (the steps and the page QR on a desktop).
  - The same checks for /instructor/install. The shell line is still wired on both pages (source test), and none of the new copy has an em dash.
  - Checked in the browser preview at desktop and phone widths, then on hosted after the deploy (Reform has both links).
- **Said out loud.**
  - "Show only the heading" is read as the icon tile and the title, without the welcome line under it. The welcome line ("Add {studio} to your home screen…" on the coach page, the studio's install welcome on the member page) talks about the home screen, which store mode no longer offers.
  - A phone whose own store link is empty while the other store's is set (an Android visitor when only the App Store link is saved) has no button of its own to show. That visitor gets the page as it is today, with the home-screen steps, rather than an empty page. At Reform this cannot happen today, since both links are set.
  - An iPad that reports itself as a Mac is a desktop to the server, so it sees both buttons and the QR codes; the App Store button is first, one tap away.
  - The in-app browser warning goes in store mode because store links open from Instagram's and Facebook's in-app browsers; only Add to Home Screen needed the real browser.
  - /instructor/install sends coaches to the same store app as members, because the one native app opens on the coach side for a coach account (127 (b)).
  - The Webflow schedule embed is not touched and needs no re-paste. No store build: the store apps load the hosted pages.

**Status:** recorded 4 Dec 2026, Go given 4 Dec 2026, built in Step 29. App only: no migration and no new anon surface (sixteen plus resend_webhook_inbox). No store build. **Amends:** Decision 130 (part 3, /install), 130 (a) (part 2), Decision 54 (the page QR). **Reuses:** lib/app-banner.mjs (hasStoreLink, installStores, platformOf), the qrcode library, 127 (a).

---

## 129 — Coach is in: flex classes after a running class stay open late (recorded 3 Dec 2026)

When a class runs, the flex classes straight after it with the same coach stay bookable instead of being cancelled at their flex cut-off, because the coach is already in the room. They run if somebody books before a final cut-off an hour before the class, and are cancelled at that final cut-off if nobody does.

- **0. Today.**
  - Reform's flex cut-off is a fixed time the night before: 8 PM (flex_deadline_mode previous_day_at, 20:00), flex minimum 2. Core classes are decided 12 hours before they start.
  - At the flex cut-off sweep_commitments (every 15 minutes) cancels a flex class under its minimum as "minimum not met", flex pay ₱0, and the coach hears in the instructor_daily_digest.
  - Where the brief says "the 12-hour decision" or "the 12-hour mark", this decision means the flex class's normal flex cut-off in whatever shape the studio uses. For Reform that is 8 PM the night before.
- **1. Held open.**
  - At its normal flex cut-off, a flex class with no paid bookings is held open instead of cancelled when the class immediately before it is running.
  - At the same cut-off, a flex class after a running class that has one or more paid bookings but is under its minimum is confirmed then, as if its minimum were 1 (Deanna, 3 Dec 2026). Its members get the ordinary "confirmed" email and the coach is paid on the heads at that cut-off.
  - The class immediately before it (its anchor) is the latest class with the same instructor in the same studio that ends at or before this class starts, where this class starts no more than 15 minutes after the anchor ends. The 15 minutes is fixed, not a setting, and is separate from the 90-minute adjacency setting.
  - Running means scheduled and one of: effective tier core, always-runs, a flex class that is confirmed (committed or at its minimum), or a flex class that is itself held open.
  - After only: a flex class before a running class is never held open by it.
  - Chains run through any running class. Classes are decided in start order in each pass, so 10 AM core holds 11 AM open, and the held-open 11 AM holds 12 PM open.
  - A held-open class gets a final cut-off: its start minus the new studio setting late_flex_cutoff_minutes (default 60, read in coalesce; 0 turns the whole rule off). The final cut-off and the anchor are stamped on the class when it is held open. If the final cut-off is already past at the normal cut-off, the class is not held open and is decided as today.
- **2. Until the final cut-off.**
  - The class stays bookable like any open class. For a held-open class the minimum is 1.
  - The first paid booking confirms it at once: the chip turns to "✓ Class confirmed" with the pop as today, and the member gets the ordinary booking confirmation, never "we'll confirm by". An unpaid drop-in does not count (Decision 81b).
  - If every paid booking is cancelled before the final cut-off, the class is held open again (21 (f) (1)).
- **3. At the final cut-off.**
  - One or more paid bookings: the class is committed through the normal guarantee run. Heads are counted at this cut-off ("booked at the cutoff" under 75 (l)), normal flex pay, and Decision 32's greater-of with the start count still applies. Members already told it is confirmed get no second email.
  - No bookings: the class is cancelled as "minimum not met", flex pay ₱0, nothing owed.
- **4. A chain collapses together.**
  - An empty held-open class whose anchor is cancelled is cancelled at the same moment as "minimum not met", ₱0.
  - When the sweep cancels the anchor (a core class at its cut-off, or a held-open anchor at its final cut-off), its followers are cancelled in the same pass. Any other cancellation of the anchor (by staff, or a closure) is picked up within a minute.
  - So 10 → 11 → 12 with 11 and 12 empty both end at 11's final cut-off, and the coach is never kept waiting on a maybe.
  - A follower that already has a booking is confirmed, not held open, and runs whatever happens to its anchor.
- **5. Members and the website.**
  - A held-open class with no paid bookings reads "Spots open · book by {time}", in the studio's clock format (Reform's is 12-hour), with the existing grey "open" tone and no animation. It never shows a count.
  - lib/flex-state.mjs and its SQL mirror member_chip stay in step, both tested against test/chip-states.json. The Webflow embed draws chip text from public_schedule and styles it by tone, so it needs no new CSS and no re-paste.
  - The Book list, the class page and public_schedule treat a held-open class as open.
  - The 21 (h) warning ("Switching to Flex cancels it now") does not fire for a class that would be held open. Before its final cut-off such a switch holds it open instead of cancelling it.
- **6. The coach.**
  - The night-before digest (instructor_daily_digest) lists held-open classes under Running, after the confirmed ones, in one line: "11:00 AM and 12:00 PM stay open for late bookings; you will know by 10:00 AM and 11:00 AM." The digest keeps its delivery time: the day's last normal cut-off. A final cut-off never delays it.
  - At each final cut-off one notice per class, by email and push through the existing queue (queue_shift_notice, push templates per Decision 128):
    - "11:00 AM is on, 2 pax" when it runs, with the heads at the final cut-off.
    - "11:00 AM did not fill; you are done after 10:50 AM." when it does not, where 10:50 AM is the end of the coach's last running class before it.
  - Each notice is queued once per class (deduped on the class) and signs off "Thank you!" then "RPC Studio".
- **7. Staff.**
  - Settings, Booking rules gains "Late flex cut-off (minutes)" with the helper "Flex classes right after a running class by the same coach stay bookable until this many minutes before they start. 0 turns this off." Manager-up, audited like the other guarantee settings.
  - The roster and the pay page show "Held open till {time}" on a held-open class, and the heads at its final cut-off once decided.
  - Decision 75 (l) note: for a held-open class the pay cut-off is its final cut-off. Deanna will add this to the term sheet.
- **8. Cron.**
  - Holding open happens inside the existing commitment sweep (sweep_commitments), at the flex cut-off.
  - Final cut-offs and chain collapses are checked every minute by a new step in the existing notifications group. No new cron job, so the spread rule (123 (a)) holds.
- **9. Worked example.** Saturday, one coach: 10 AM core with 3 booked, 11 AM and 12 PM flex with nobody booked, 50-minute classes.
  - Friday 8 PM: 11 AM is held open till 10:00 AM (its anchor is the 10 AM core), then 12 PM is held open till 11:00 AM (its anchor is the held-open 11 AM). Members see "Spots open · book by 10:00 AM" and "Spots open · book by 11:00 AM".
  - Friday 10 PM: 10 AM core commits with 3. The digest lists 10:00 AM under Running with "11:00 AM and 12:00 PM stay open for late bookings; you will know by 10:00 AM and 11:00 AM."
  - If two members book 11 AM on Saturday morning: it confirms at the first booking. At 10:00 AM it commits with 2 heads, and the coach gets "11:00 AM is on, 2 pax". 12 PM stays held open till 11:00 AM and is decided then.
  - If nobody books: at 10:00 AM, 11 AM is cancelled, and 12 PM is cancelled in the same pass because its anchor is gone. The coach gets "11:00 AM did not fill; you are done after 10:50 AM." and "12:00 PM did not fill; you are done after 10:50 AM." Pay: 10 AM core at 3 heads (₱975), 11 AM and 12 PM ₱0.
- **10. Tests.**
  - The flex cut-off holds a class open after a core, an always-runs, a confirmed flex and a held-open flex anchor, and confirms a class after a running class with one paid booking under a minimum of 2. It does not after a class with a different coach, after a gap of more than 15 minutes, before the running class, or when the setting is 0.
  - At the final cut-off one booking confirms and none cancels. A chain collapses together. Pay heads are taken at the final cut-off.
  - The chip text is the same in both mirrors (test/chip-states.json gains the held-open rows). The 21 (h) warning is suppressed. Each coach notice is queued once. public_schedule shows the class as open.
- **Said out loud.**
  - The brief's "12-hour" is Reform's 8 PM night-before flex cut-off. Core classes are the ones decided 12 hours out.
  - Reform's flex minimum is 2. Without the second bullet of part 1, a flex class after a running class with one paid booking at 8 PM would be cancelled while an empty one is held open and would run on one booking. Deanna chose to confirm it at the cut-off (3 Dec 2026).
  - The chip time follows the studio's clock format instead of always 12-hour, so a 24-hour studio does not get a mixed screen. Reform reads 12-hour either way.

**Status:** built in Step 21 (3 Dec 2026), migration 378 (`20260833900000_decision129_late_flex.sql`). One migration: two class_occurrences columns (the final cut-off and the anchor), one studio_settings column (late_flex_cutoff_minutes, default 60). Re-issued byte-faithfully, _run twins kept: occurrence_guarantee_run, evaluate_commitment, sweep_commitments, instructor_digest_block, member_chip, public_schedule, member_flex_states, the member readers' booking-pending flag, set_occurrence_day_tier_run and the push templates list. One new service-only step for the minute group. No new anon surface (sixteen plus resend_webhook_inbox). The embed does not need a re-paste. **Amends:** Decision 21, 21 (f), 21 (h), 22 (h), 75 (l), Decision 101 (the digest). **Reuses:** Decision 22, Decision 32, Decision 81b, Decision 123 (a), Decision 128. Deanna, 3 Dec 2026.

---

## 129 (a) — A coach can reopen a class that did not fill, for a walk-in (amendment, recorded 4 Dec 2026)

When a held-open flex class is cancelled for not filling and somebody walks in before it starts, its coach (or staff) can put it back on.

- **0. Today.**
  - A class held open under Decision 129 that has no paid booking at its final cut-off is cancelled as "minimum not met" (cancellation_cause unmet_minimum, held_open_until set), flex pay ₱0, and the coach gets "{time} did not fill; you are done after {time}." A follower whose anchor goes is cancelled the same way in the same pass.
  - A cancelled class cannot take a walk-in: add_walk_in refuses anything not scheduled.
- **1. Which classes, when, by whom.**
  - Only a class cancelled under Decision 129: status cancelled, cause unmet_minimum, and held open before (held_open_until set). Any other cancelled class is refused.
  - From the moment it was cancelled until its start time. For most that is from its final cut-off; for a follower cancelled with its chain it is from that earlier moment.
  - By the class's own coach (the existing instructor scope: their class, today) or by staff, front desk and up. Anyone else is refused.
- **2. Reopen for walk-in.**
  - The coach's desk shows "Reopen for walk-in" on such a class. Staff get the same on the roster.
  - One confirmation: "Reopen {time} for a walk-in? It runs as confirmed, and pay is counted at the start." It asks for the walk-in's name (email and mobile optional), as the desk walk-in already does.
  - In one transaction: the class is restored to scheduled and committed (confirmed), and the walk-in is added through the existing walk-in path, which uses the person's plan credit if they have one, a comp first class if they qualify, and otherwise an unpaid drop-in to collect at the studio. If the walk-in is refused, nothing is reopened.
  - Pay at the studio stays staff only for members (103 (p)); the coach's desk keeps the walk-in flow it already has.
  - The chain after it is not revived. Each cancelled follower can be reopened on its own, in its own window.
- **3. Pay.**
  - Heads are counted at the class start, not at the cut-off: the cut-off count is cleared on reopening, so the existing greater-of (Decision 32) takes the start count. One walk-in pays ₱900 (1 to 2 pax), per the term sheet.
- **4. The coach and the record.**
  - The coach gets "{time} is back on, 1 pax" (the heads at reopening) by email and push, after the earlier "did not fill", once per reopening, signed "Thank you!" then "RPC Studio".
  - An audit row records who reopened it, when, and the walk-in booking.
  - The class reappears on the member Book list, the public schedule and the embed as a confirmed class through the existing cache bust. Members could book its other spots until the normal booking cut-off. The embed needs no re-paste.
- **5. Tests.**
  - Refused before the cancellation, after the start, for a class cancelled any other way, for another coach, and for a member; allowed for the class's coach and for front desk.
  - After reopening: scheduled and committed, the walk-in booked, the cut-off count cleared, and pay at the start counts the walk-in (₱900 for one).
  - The "back on" notice is queued once with its push twin, and the audit row is written.
  - A follower stays cancelled when its anchor is reopened.

**Said out loud.**
- An unpaid drop-in walk-in is not counted at the start until it is paid (Decision 81 (b)), so the ₱900 applies when the walk-in uses plan credit, a comp first class, or has paid by the start. An unpaid one leaves the class at ₱0 until the desk collects.
- Restoring a class as confirmed writes its pay record, which only owners, managers and the sweep may do. The reopen sets the Decision 116 private pay flag for that one update, so the coach or desk who reopens it does not need manager rights.

**Status:** built in Step 23, 4 Dec 2026 (migration 380, `20260833920000`). One migration: a reopen function for the coach and staff, the "back on" template and its push entry, and the reopening stamp. No new anon surface. **Amends:** Decision 129 (part 3). **Reuses:** add_walk_in, Decision 32, Decision 103 (p), Decision 128. Deanna, 4 Dec 2026.

---

## 128 — Push notifications for the native app (recorded 3 Dec 2026)

Push is a second delivery channel beside email, for notifications the queue already sends. No new notification types, no marketing push. The same member preferences and the same per-studio template switches decide whether anything is sent, because push is written at the same moment as the email and only when the email is.

- **1. Which events push.** Each is an existing email template, queued today through queue_notification (members) or queue_shift_notice (staff). The push has a short fixed title and, as its body, the template's own rendered subject for this studio (overrides included). In the push body a spaced em dash in a subject becomes a colon, so the member's screen carries no em dash.

  | Event | Templates | Push title | Opens |
  |---|---|---|---|
  | Booking confirmed | booking_confirmed, flex_booking_pending | You're booked | the class (its manage link) |
  | Flex or free class confirmed | flex_booking_confirmed, free_booking_confirmed | Class confirmed | the class |
  | Class cancelled | class_cancelled, flex_booking_not_confirmed | Class cancelled | Book |
  | A place opened | waitlist_offer | A place has opened | the class |
  | Class reminder | class_reminder, at the email's own scheduled time | Class reminder | the class |
  | Plan or pack ending | credit_expiry, membership_expiring | Your plan ends soon | Account |
  | Payment received | plan_purchased, product_order_paid | Payment received | Account |
  | Staff: a member messaged the studio | message_to_studio | New message | the staff reply link, in the browser |
  | Staff: a website message | website_message_to_studio | New website message | the staff reply link, in the browser |

  - A place opening: the waitlist already exists (waitlist_offer, sent immediately on promotion by sweep_waitlist), so it is in.
  - flex_booking_pending is the booking confirmation for a flex class not yet decided (it replaces booking_confirmed), and flex_booking_not_confirmed replaces class_cancelled when a flex class misses its minimum. Both are included so a flex member hears the same moments as anyone else.
  - Staff pushes go to the user the email goes to (today the studio's first active owner), on any device where that user is signed in to the app.
  - credit_expiry and membership_expiring have sent nothing on hosted yet. Push follows whatever the email does.
- **2. Device tokens.**
  - New table device_tokens: id, user_id, studio_id, platform (ios or android), token (unique), app_version, last_seen_at, created_at, revoked_at.
  - RLS: a signed-in user selects and updates only their own rows (user_id = auth.uid()). Staff cannot read members' tokens, and no policy lets anyone read another user's. Writes go through two RPCs granted to authenticated only:
    - register_device_token(studio, platform, token, app_version), called by the member app inside the shell on sign-in, on every launch while signed in, and on token refresh. A token already held by another user moves to the caller, so a shared phone never pushes to the previous person.
    - revoke_device_token(token), called by the app before sign-out and by the Profile switch.
  - delete_my_account (Decision 69) is re-issued to revoke every token of the user.
  - Anon stays exactly sixteen functions plus resend_webhook_inbox; the migration asserts it.
- **3. Asking permission.**
  - Never at launch. After the member's first successful booking in the app, a sheet says one line: "Turn on notifications so we can tell you when your class is confirmed, changed or about to start." Its buttons are Turn on and Not now. Turn on shows the iOS or Android system prompt.
  - Not now is remembered on the device and asked again only after another booking 30 days later.
  - Profile gets a "Push notifications" switch for this device: on registers (asking the system first if needed), off revokes this device's token.
  - Outside the native app (a browser, the installed PWA) neither the sheet nor the switch appears.
- **4. Outbox and deliveries.**
  - New table push_outbox: one row per event per recipient user, written inside queue_notification and queue_shift_notice in the same statement block as the email row, only for the templates in part 1, only when the email row was actually written (so a preference or studio switch that stops the email stops the push), with the same scheduled time and a dedupe key of the email's key plus ":push".
  - New table push_deliveries: one row per outbox row per device, unique on the pair, so one event reaches one device at most once. Status sent, failed or coalesced, with the provider's reason.
  - Coalescing: a push to the same device with the same collapse key (template plus class or plan) within 60 seconds of one already sent is not sent; its delivery row says coalesced. The providers' own collapse id carries the same key.
  - There is no notification history screen in Settings today (only the member timeline's rescue emails and the Retention page's email failures). So Settings, Store apps, gains a Push notifications panel: connected or not, the number of devices signed in, the last 50 deliveries (when, who, event, status, reason), and a "Send a test push to my devices" button for the owner.
- **5. Sending.**
  - The existing one-minute notifications cron gains two steps: dispatch_push claims due outbox rows with the recipient's live tokens and posts them, at most 100 per request, with pg_net to https://app.studiior.com/api/push/dispatch; reconcile_push_sends reads each response and writes the delivery rows.
  - The route sends to APNs over HTTP/2 with token auth (an ES256 JWT, reused for up to 50 minutes) and to FCM HTTP v1 (an OAuth token from the service account). It answers with one result per device and writes nothing to the database itself.
  - A provider answer that the token is dead (APNs 410 Unregistered, 400 BadDeviceToken or DeviceTokenNotForTopic; FCM UNREGISTERED or NOT_FOUND) revokes that token in the reconcile step.
  - A request that gets no answer is not retried, so nobody receives the same push twice; its rows are marked failed with "no response".
  - APNs uses the production gateway, which serves TestFlight and App Store builds. A debug build run from Xcode does not receive pushes.
- **6. Authenticating the dispatch call: a per-studio dispatch key, derived and signed.**
  - The route needs no new secret. It derives each studio's dispatch key with HKDF-SHA256 from the INTEGRATIONS_ENCRYPTION_KEY it already holds (salt "studiior-push-dispatch", info the studio id).
  - The database gets that key once: on the Store apps page the owner presses Connect push notifications. The server action derives the key in the Vercel runtime and hands it to an owner-only RPC that stores it in Supabase Vault. It is never shown, never returned by any function, and never in chat or the repo.
  - Every dispatch request carries the studio id, a timestamp and an HMAC-SHA256 of timestamp plus body made in SQL with pgcrypto from the Vault key.
  - The route recomputes it, compares in constant time, and refuses with 401 (sending nothing) when the signature is missing or wrong or the timestamp is more than 120 seconds from now. A wrong key in one studio cannot sign for another.
  - Rotating INTEGRATIONS_ENCRYPTION_KEY means pressing Connect again.
  - Chosen over a shared key pasted into Vercel because nothing new has to be copied anywhere. Chosen over a database callback because that would need a seventeenth anon function.
- **7. Environment (Vercel only, names only).** APNS_KEY_P8, APNS_KEY_ID, APNS_TEAM_ID, FCM_SERVICE_ACCOUNT_JSON, and the existing INTEGRATIONS_ENCRYPTION_KEY. Never in the repo, never printed. A missing variable fails that platform's sends with the reason "not configured" and leaves the other platform working.
- **8. The native shell (version 1.1.0).**
  - Capacitor Push Notifications plugin on both platforms.
  - iOS: the Push Notifications capability (aps-environment production) in the entitlements, and the AppDelegate hands the device token to Capacitor.
  - Android: native/google-services.json moves to native/android/app/ and is committed. It is a client config (project studiior-b12f4, package app.studiior.reformcollective), not a secret. The POST_NOTIFICATIONS permission for Android 13 and later, a white notification icon made from the RPC icon's shape, and the accent colour #F2BFCD (Reform's own accent in Settings, read by sync-config).
  - Tapping a push opens its link through the existing deep link rule (https, exactly the member host); a staff reply link opens in the browser.
- **9. Tests.**
  - device_tokens RLS parity: a member cannot read or revoke another member's tokens. A caller with no staff row is refused, and so is staff of another studio.
  - An outbox row is written alongside each email event in part 1 and not for any other template, nor when a preference or studio switch stops the email.
  - A provider dead-token answer revokes the token.
  - Duplicates within 60 seconds are coalesced.
  - One node test per push type checks its deep link.
  - The route refuses an unsigned, a wrongly signed and a stale request with 401 and calls no provider.
  - Providers are mocked in every test.
- **10. The test push and what Deanna does once.**
  - In Apple Developer, create an APNs key (Keys, +, Apple Push Notifications service). Set APNS_KEY_P8, APNS_KEY_ID and APNS_TEAM_ID in Vercel. In Firebase, create a service account key for studiior-b12f4 and set FCM_SERVICE_ACCOUNT_JSON in Vercel. Press Connect push notifications in Store apps.
  - The test push is sent by Deanna pressing "Send a test push to my devices" on the Store apps page. That is an ordinary owner action in the app, not a hosted write by Claude, so Claude stays read-only and then reads back the delivery row.

**Said out loud.**
- The brief said "visible in the existing notification history in Settings". There is no such history, so part 4 adds the Push notifications panel to Store apps instead.
- "A new member or website message" is read as two message alerts: a member messaging the studio, and a website chat message. There is no new-member-joined email today, so no such push.
- Payment received covers plans and shop orders paid online. A desk payment sends no email today, so no push.
- Email subjects carry em dashes. The push body replaces a spaced em dash with a colon, and the email itself is unchanged.
- A staff push opens the staff app in the browser, because the native app is the member app.

**Status:** built in Step 20b, 3 Dec 2026 (migration 377, `20260833890000`; app 1.1.0). One migration (device_tokens, push_outbox, push_deliveries, the hooks in queue_notification and queue_shift_notice, the dispatch and reconcile steps on the existing cron, delete_my_account re-issued). No new anon surface (exactly sixteen plus resend_webhook_inbox). App 1.1.0. **Amends:** Decision 127 (part 8). **Reuses:** migration 030 (the notification worker), Decision 52a (Store apps), Decision 69 (account deletion), Decision 89, Decision 125. Deanna, 3 Dec 2026.

---

## 128 (a) — Coaches get push too (amendment, recorded 4 Dec 2026)

A coach inside the app is asked to turn on push the first time they open the coach side, and has the same switch members have. On the web nothing changes.

- **0. Today.**
  - The permission prompt is asked only after the account's first member booking, and the only switch is on member Profile. A coach-only account can reach neither, and a coach who is also a member has not been asked unless they booked a class.
  - On hosted, none of Reform's 11 active coaches has a device token, so the Decision 129 notices reach coaches by email only.
  - register_device_token already accepts an active staff row, so a coach's token registers once permission is given. The push bridge already runs on /instructor pages.
- **1. Asking.**
  - Inside the app, the first time a coach of this studio opens any /instructor page, a sheet asks: "Get a ping when a class is confirmed or your schedule changes", with Turn on and Not now. Turn on asks the system and registers this device.
  - Not now is remembered on the device and the sheet asks again only after 30 days, on a later /instructor visit. It never asks while the switch is off, and never once the system says granted or denied.
  - Android asks the same way (the system prompt on Android 13 and later).
  - The member rule (after the first booking) is unchanged on member pages.
- **2. The switch.**
  - The coach's Me page (/instructor/me) gets the same "Push notifications" switch members have in Profile: on registers this device (asking the system first if needed), off revokes this device's token. In the shell only.
  - Signing out from Me revokes this device's token first, as member sign-out does.
- **3. What reaches the coach's phone.**
  - The two Decision 129 notices ("{time} is on, {n} pax" and "{time} did not fill…") and the new "{time} is back on, 1 pax" from 129 (a), each opening /instructor/schedule. Email continues as today.
  - The push follows the email: written only when the email row is written, same dedupe key plus ":push".
- **4. Tests.**
  - A node test of the coach ask rule: asks on the first /instructor visit in the shell; not on member pages; not after Not now within 30 days; again after; never with the switch off.
  - A source test: Me renders the push switch, and the bridge's coach branch uses the one rule.
  - SQL: my_push_state reports whether the caller is a coach of the studio; a coach-only account's token registers and the 129 notices write push rows for it.
- **Said out loud.**
  - There is no message from the studio to a coach today. Messages are between members and the studio, and "a member messaged the studio" goes to owner, manager and front desk, not coaches. The brief's line ended "or a message comes in"; Deanna chose "or your schedule changes" instead (4 Dec 2026).
  - Only the 129 notices push. The other coach notices (cover, shift, assigned, cancelled, digest) stay email only, as Decision 128 listed.

**Status:** built in Step 23, 4 Dec 2026 (migration 380, `20260833920000`). my_push_state re-issued byte-faithfully to add the coach flag. No new anon surface, no store build (the plugin and permission are in 1.1.0). **Amends:** Decision 128 (part 3). **Reuses:** Decision 127 (a) (the shell check). Deanna, 4 Dec 2026.

---

## 128 (b) — Ask for push on first open (amendment, recorded 5 Dec 2026)

Inside the store app, the first screen after sign-in asks to turn on notifications, instead of waiting for a first booking or a first coach page. A phone where notifications were refused says so and points to the phone's Settings. On the web and the home-screen app nothing changes.

- **0. Today (STEP 0, read-only).**
  - The member ask (128) is a bottom sheet from the push bridge, inside the shell only, after the account's first booking: "Turn on notifications so we can tell you when your class is confirmed, changed or about to start.", Not now and Turn on. After Not now it asks again only after another booking and 30 days. The coach ask (128 (a)) is the same sheet on the first /instructor page with "Get a ping when a class is confirmed or your schedule changes", again after 30 days.
  - The phone remembers four localStorage keys: studiior.push.notnow ({at, bookings}, the member ask), studiior.push.coachnotnow ({at}, the coach ask), studiior.push.off (the Profile switch is off) and studiior.push.token (this phone's token). Turn on asks the system; anything but granted is remembered as Not now.
  - The server knows only device_tokens (one row per phone, revoked_at set by the switch, by sign-out or by a dead token). It never stores the system answer and cannot tell a switch-off from a sign-out. There is no Home card for push.
  - The shell (1.1.0) has the App, Push Notifications, Splash Screen and Status Bar plugins; none opens the app's settings. On iOS the shell hands any address it does not serve to the system, so app-settings: opens the app's own Settings page from web code. On Android no address does that; it needs native code.
  - How the app knows: on iOS, checkPermissions says prompt before the system prompt and denied after a refusal, and the prompt shows once per install. On Android 13 and later it says prompt, then prompt-with-rationale after one refusal (the system may ask once more), then denied. On Android 12 and earlier it always says granted, even when notifications are off in the phone's Settings.
  - Hosted, Reform: 292 member logins (not deleted, not demo); 8 with a live token, 284 without (web and home-screen users and app users not yet allowed, which the server cannot tell apart); none has turned the switch off, as no Reform token has ever been revoked. 2 of 11 active coaches with a login have a live token.
- **1. The first-open sheet.**
  - In the store app, the first screen after sign-in shows a pre-permission sheet once: Home for members, /creator for creators, /instructor for coaches.
  - Member: "Get a ping when your class is confirmed, when a spot opens, and when your plan is about to run out". Coach: "Get a ping when a class is confirmed or your schedule changes" (the 128 (a) line). Creator: "Get a ping when your session is confirmed and when your post or insights are due".
  - Buttons "Allow notifications" and "Not now". Allow asks the system at once and registers this phone when it says granted.
  - This replaces the after-first-booking ask (128) and the first-coach-page ask (128 (a)) as the first ask. Those stay only as a second chance, and only after a first Not now.
- **2. Who sees it.**
  - Already-installed users who were never asked see it on their next open after this deploys. Anyone whose system answer is already granted sees nothing, and neither does anyone whose answer is already denied (they get part 4 instead).
  - Never while the Profile switch is off on this phone.
- **3. Not now.**
  - Not now hides the sheet for 30 days, then it shows once more. After a second Not now it never shows again, and the Profile switch is the only way in.
  - One memory for every ask on this phone: the four keys stay, and the first-open sheet reads and writes the same Not now record as the 128 and 128 (a) asks (studiior.push.notnow for the member and creator sides, studiior.push.coachnotnow for the coach side), whichever sheet set it, with a count of Not nows added to the record. A second-chance ask after a booking or on a coach page counts as the second Not now.
- **4. Refused.**
  - When the system says denied, the Profile switch (and the coach's Me switch) and a card on Home (and on /creator and /instructor) read "Notifications are off for this app. Turn them on in your phone's Settings".
  - On iOS the card has a button "Open Settings" that opens the app's own Settings page through the app-settings: address, from web code, with no plugin and no rebuild.
  - On Android (the 1.1.0 shell) there is no button; the card shows the written steps: Settings, Apps, RPC Pilates Studio, Notifications, turn on.
  - Android 12 and earlier cannot report denied, so those phones never see this copy; their switch shows on as today.
  - The card shows while the answer stays denied and disappears once notifications are on.
- **5. Web and home-screen app unchanged.** There is no push there, so no sheet, card or copy.
- **6. One sheet at a time.**
  - The push sheet never shows on the same screen as the phone-number sheet (Decision 94) or the waiver card. Phone first, then push on the next open.
- **7. Tests.**
  - Node: the sheet decision for never asked, allowed, denied, Not now within 30 days, Not now after 30 days, Not now twice, the switch off, the phone sheet pending and the waiver card showing, for the member, creator and coach first screens; the second-chance asks only after a first Not now.
  - Screenshots on the local prod build with the shell user agent: member, creator and coach first open, and the denied state on iOS and Android.
- **Said out loud.**
  - The iOS Open Settings button is unverified until Deanna tries it on her iPhone after deploy.
  - The Android settings button needs native code. It is deferred to the next native build (1.2.0) as a follow-up, not this step; 1.1.0 shows the written steps.
  - Android 12 and earlier never report denied; a member there who refused notifications in Settings sees the switch on and nothing else.
  - The creator line and the denied card's place on /creator and /instructor are proposals in this record; the brief named "the Home card".
  - No store build, no migration and no embed re-paste.

**Status:** recorded 5 Dec 2026, Go given 5 Dec 2026, built in Step 38 (commit efc03c2). App only, no migration, no store build. The iOS Open Settings button is unverified until Deanna tries it on her iPhone; the Android settings button waits for the 1.2.0 native build. **Amends:** Decisions 128 (part 3) and 128 (a) (part 1). **Reuses:** Decision 127 (a) (the shell check), Decision 94 (the phone sheet). Deanna, 5 Dec 2026.

---

## 128 (c) — A cancelled booking's push is skipped (amendment, recorded 6 Dec 2026)

When a booking is cancelled, late cancelled, removed by staff, rebooked or its class is cancelled, any push for it that has not gone out is skipped, the same way its email reminder is already cleared. A member never gets a push about a class they are no longer in.

- **0. Today (STEP 0, read-only).**
  - A push row is written beside its email by push_enqueue_run, with the email's dedupe key plus ":push" and notification_id pointing at the email row. dispatch_push claims only rows that are scheduled and due; reconcile_push_sends writes deliveries only for rows dispatch claimed. A skipped row is never claimed, so it is never sent.
  - When a booking goes to cancelled or late_cancelled, tg_cancel_booking_notifications cancels its scheduled booking_confirmed and class_reminder emails. For push it skips only the creator reminder (134 (j)), with reason "booking cancelled". Every other push for the booking stays scheduled and goes out.
  - Every cancel path ends in that one status change: the member's cancel and late cancel (cancel_booking), staff removal (staff_remove_booking calls cancel_booking), a cancelled class (cancel_occurrence calls cancel_booking for each live booking), and the sweeps, plan changes, merges and deletions that set a booking cancelled.
  - Rebook is the exception. rebook_run and move_booking_here move the booking to the other class in place, with its status unchanged, so no booking trigger runs and nothing is cleared or queued.
  - Push rows keyed to a booking on hosted carry these keys: booking_confirmed (booking_confirmed, flex_booking_pending, creator_session_pending), free_booking_confirmed and free_confirmed (free_booking_confirmed), and class_reminder (class_reminder, creator_session_reminder).
  - Hosted push_outbox, 6 Dec: one unsent row in all. It is the class_reminder push 9df8d733, due 22 Dec at 9:00 PM Manila, for booking 3e10bb69 on the REFORMER FLOW creator session of 23 Dec at 9:00 AM. The booking was cancelled on 6 Dec at 8:06 AM, before migration 397, and its email reminder is already cancelled. Every other row is done.
  - Found on hosted: after a rebook the email reminder still follows the old class. Of the 15 rebooks so far, 12 reminders went out at the old class's time and 3 were later cancelled; none was queued for the new class. Example: a booking moved from Saturday 21 November 8:00 PM to Monday 23 November 11:00 AM got its reminder at 8:00 AM on Saturday 21 November.
- **1. The rule.**
  - Whenever a booking leaves booked, waitlisted or pending_payment for cancelled or late_cancelled, by any path, every push_outbox row keyed to it that is still scheduled is marked skipped, skip_reason booking_cancelled, done_at now.
  - Keyed to the booking means its dedupe key carries the booking id (the keys in part 0), or its notification_id is an email the same trigger cancels.
  - The notices that say a class is off are never skipped by this rule: class_cancelled, flex_booking_not_confirmed, creator_session_not_running and join_released. A member whose class is cancelled still gets that push.
  - The 134 (j) creator reminder clause folds into this rule, and its reason becomes booking_cancelled.
- **2. One trigger, not every path.** tg_cancel_booking_notifications is re-issued byte-faithfully with the wider push clause. Because every cancel path in part 0 ends in the status change, no cancel path is re-issued for this. A future cancel path is covered the day it is written.
- **3. Rebook.**
  - When a booking moves to another class (rebook_run or move_booking_here), the old class's unsent reminder push is skipped, reason booking_cancelled. The trigger also fires on a change of class, not only of status.
  - Confirmed at Go: the old class's email reminder is cancelled the same way, and a fresh reminder, email and push, is queued for the new class at the studio's reminder offset (12 hours at Reform; 24 hours for a creator session, as 134 (j)). Today the reminder follows the old class (part 0).
  - The rebook confirmation (booking_rebooked) is untouched.
- **4. Never sent.** dispatch_push claims only scheduled rows, so a skipped row is never posted and reconcile_push_sends writes no delivery for it. A push already claimed by dispatch (in flight, under a minute) cannot be called back.
- **5. Tests.** A new SQL suite, with a member and a device token for each case:
  - Each path: the member's cancel, a late cancel, staff removal, a cancelled class, rebook_run and move_booking_here. After it, the booking's confirmation and reminder pushes are skipped with booking_cancelled, its email reminder is cancelled, and for rebook a new reminder, email and push, is queued for the new class at the reminder offset.
  - A cancelled class keeps its class_cancelled push scheduled.
  - A booking that stays live, is attended or is a no-show keeps its pushes.
  - Another member's pushes in the same class are untouched.
  - dispatch_push posts none of the skipped rows and reconcile_push_sends writes no delivery for them.
- **6. The hosted clean-up.** After deploy, one authorised one-off hosted write, run only on Deanna's dated authorisation line for a one-off hosted write. The list is taken again, read-only, just before it. Every unsent push_outbox row whose booking is cancelled or late_cancelled is marked skipped, booking_cancelled. As of 6 Dec that is the one row in part 0. One audit row records it. No email row changes; the one for 3e10bb69 is already cancelled.
- **7. Security.** No new client-callable function. The re-issued trigger function keeps its grants; every flag read is coalesced; anon stays exactly sixteen, plus the insert-only resend_webhook_inbox.
- **Said out loud.**
  - Part 3's email half goes past the first brief, which named the push only. Deanna confirmed it at Go.
  - A rebooked booking is not cancelled, but its old reminder push is skipped with reason booking_cancelled, as the brief names it, rather than a reason of its own.
  - Hosted has one stray row, not a backlog; the trigger has been clearing creator reminders since 134 (j).
  - No app change, no store build, no embed re-paste.

**Status:** recorded 6 Dec 2026, Go given 6 Dec 2026 with the rebook email fix included, built in Step 43, migration 398 (`20260834100000`), commit 4fc8e6f. Build notes: the reminder tail of queue_booking_notifications became queue_booking_reminder_run, unchanged, so a rebook queues the same reminder; a rebook retires the old reminder's keys (email and push) with ":moved:" so the new one can take the slot; move_booking_here is the coach's same-day move. The hosted clean-up (part 6) was done 6 Dec 2026 on Deanna's line: push 9df8d733 skipped, one audit row. **Amends:** Decisions 128 (part 4) and 134 (j) (the creator reminder push). **Reuses:** Decision 92 (rebook from the roster). Deanna, 6 Dec 2026.

---

## 127 — RPC Pilates Studio native app: one Capacitor shell per studio (recorded 2 Dec 2026)

A native app for iPhone and Android that wraps the existing member app for one studio per build. The first build is Reform Collective, shown in the stores as "RPC Pilates Studio", bundle and package id app.studiior.reformcollective. The shell opens the hosted member app for that studio, so every web deploy reaches the app with no store release. Nothing changes for members on the web.

- **0. One studio per build, from one file.**
  - native/studio.json holds the slug, the display name, the bundle and package id, the splash background and the status bar colours. For this build: reformcollective, "RPC Pilates Studio", app.studiior.reformcollective.
  - The Capacitor config (server URL https://{slug}.studiior.app, app id, app name, splash, status bar, allowed hosts) is generated from studio.json and never typed by hand. A node test proves the config follows the file.
  - The iOS and Android projects live under native/ and are committed. Nothing secret is committed: no signing certificate, no provisioning profile, no keystore, no password.
- **1. Signed in across launches.**
  - The shell keeps the web view's cookies and storage between launches, so a member who signed in stays signed in, exactly as in the browser.
  - Sign out in the member app signs out of the shell.
- **2. Email links land back in the app.**
  - There is no magic-link sign-in today: members sign in with email and password. The email links that sign a member in are the signup confirmation, the password reset, the email change and the claim link.
  - Each of them opens the app, not the browser, through Universal Links (iOS) and App Links (Android) on the member host. The verification files already exist (Decision 52a, /.well-known/apple-app-site-association and /.well-known/assetlinks.json), filled from Settings, Store apps.
  - Today the confirmation, reset and email change links point at the Supabase verify address, a different domain, and only redirect to the member host afterwards. A redirect does not reliably open the app. The three email templates change to link straight to the member host callback, which already accepts token_hash and type. On the web the link signs the member in exactly as before. Deanna pastes the three changed templates into the hosted Supabase dashboard once (the templates are one per project).
  - A node test proves each link shape resolves to the right member screen: the callback, the reset page, the claim page, /class/{id}, the purchase page and /account.
- **3. The Xendit return lands back in the app.**
  - Checkout opens inside the app. When a wallet (GCash, Maya) hands off to its own app and back, the Xendit success address on the member host (/?paid=1, /account?paid=1, /purchase/{id}) opens the shell through the same Universal and App Links, and the member sees the same confirmation as on the web.
- **4. Splash and status bar in RPC's colours.**
  - The icon and splash sets are generated from brand/rpc-app-icon-1024.png (the file in the repo; the brief named it app-icon-1024.png). The splash is the icon centred on the icon's own blush background, the colour read from the icon's corner pixel and stored in studio.json.
  - The status bar uses the same blush with dark text.
- **5. Offline.**
  - The member app has no last-good schedule of its own: its service worker (Decision 82) passes every page and data request straight to the network. The last-good copy that exists is the public timetable's server cache (Decision 123).
  - So the shell carries one small bundled offline page. Each time the app opens online, the shell saves the studio's public timetable from the same public_schedule endpoint the website embed uses (Decision 123, no personal data, no new anon surface). With no connection, the offline page shows that saved timetable with "You're offline. This is the timetable as of {time}." and a Try again button. Booking waits for a connection.
- **6. Delete my account.**
  - It already exists (Decision 69): Profile, Delete my account, /account/delete, type DELETE to confirm, the soft-delete scrub. The shell adds no second path.
  - A node test proves the Profile link is present for a signed-in member, the action refuses without the typed confirmation, and a staff or instructor login is refused.
- **7. Build and sign.**
  - scripts/native-build.sh syncs the shell from studio.json, then produces a signed iOS archive (.xcarchive and exported .ipa) for TestFlight and an Android App Bundle (.aab) for Play internal testing.
  - Signing comes from Deanna's Xcode account (automatic signing, her team) and her Play Console (Play App Signing on). The Android upload key is generated once by the script into ~/.studiior-keys/, outside the repo. The script reports its location, never its contents or password.
  - native/README.md lists the exact steps Deanna runs once in Xcode, App Store Connect and Play Console.
  - Note, 2 Dec 2026: automatic signing needs a registered device, so the iPhone was registered on the team instead. Automatic signing signs an iOS archive for development first, and a development profile needs at least one iPhone on the team; with none, the upload failed with "Your team has no devices". Signing the archive with Apple Distribution was tried in c2a1b75 and reverted, because Xcode refuses a manual signing identity while automatic signing is on. Deanna's iPhone was plugged into the Mac, trusted, put in Developer Mode and registered on team 4K92SXJUZT by one Xcode build with device registration allowed; the build script is unchanged from Step 20a. A new Mac or a new team needs the same once (native/README.md, Apple step 1).
  - Note, 3 Dec 2026: the live apple-app-site-association answered 404 although Reform's Store apps settings held team 4K92SXJUZT and bundle app.studiior.reformcollective, so no universal link could open the app. The cause was caching. In Next 14.2, export const dynamic = "force-dynamic" on a route handler does not stop its fetches from being cached: the studio_by_slug call (a supabase-js POST) went into Next's Data Cache for a year, and Vercel keeps that cache across deploys, so the route kept reading Reform's row from before the Store apps save (02:30 UTC, 3 Dec) with no team or bundle. The 404 log line added the same day showed it: "not configured in Settings, Store apps (host=reformcollective.studiior.app slug=reformcollective)". The fix: the store lookup's client fetches with cache: "no-store", both /.well-known routes also declare fetchCache = "force-no-store" and revalidate = 0, and both answers (200 and 404) carry Cache-Control: no-store instead of max-age=300, so a Store apps save shows on the next request. Along the way both routes were changed to resolve the host the way the middleware does (the host header first, x-forwarded-host only as a fallback, through the one resolveHost); that was a guess and not the cause, and it stays because the two now agree. Every 404 logs one line with the reason (not a member host, unknown studio, lookup error, or not configured), the host and the slug, never a key. Node tests prove the route answers 200 application/json, Cache-Control no-store, for reformcollective.studiior.app with appID 4K92SXJUZT.app.studiior.reformcollective, and that nothing on the path can be cached. ITSAppUsesNonExemptEncryption = false was already in the iOS Info.plist from Step 20a (the app uses standard HTTPS only). The offline page shows "Reconnect to book" under its heading. No hosted data change.
- **8. Not in this step.**
  - Push notifications are Step 20b. The iOS app declares no push capability yet.
  - No native screens. Every screen is the member web app.

**Said out loud.**
- This replaces part of Decision 52. 52a planned Android as a Trusted Web Activity built in PWABuilder and never committed; Android is now a Capacitor project committed under native/. 52b planned the iOS project generated locally and gitignored; it is now committed, still with nothing secret in it. 52a's verification routes and the Settings, Store apps fields are kept and reused.
- CLAUDE.md's Stack line still says "Member PWA ... no app store". It was already out of date after Decision 52 and is left for a docs pass.

**Status:** to build in Step 20a. No migration, no new anon surface (the count stays sixteen). **Amends:** Decision 52. **Reuses:** Decision 52a, Decision 69, Decision 82, Decision 123. Deanna, 2 Dec 2026.

---

## 127 (a) — No "Add to home screen" inside the native app (amendment, recorded 3 Dec 2026)

Inside RPC Pilates Studio, the native shell, the member app never suggests installing itself. On the web nothing changes.

- **0. Today.**
  - The Home card "Add {studio} to your home screen" (Decision 51, components/member/install-card.tsx) hides only once dismissed or when the page runs in display-mode standalone. The Capacitor webview is neither, so a member who opens the native app sees the card on Home until they dismiss it.
  - Two more install hints reach the shell. Settings has a "Your app" section with "Add {studio} to your home screen →". The /install and /instructor/install pages show the Add to Home Screen steps.
- **1. One shell check.**
  - The shell is detected the way the push bridge already detects it: window.Capacitor exists and isNativePlatform() is true. Display mode is not used, because the webview reports "browser".
  - The check moves into one pure helper that both the push code and the install hints call, so the two can never disagree.
- **2. What hides in the shell.**
  - The Home card never renders in the shell, whether or not the member has dismissed it before. Nothing is written to member_dismissals, so the same member on the web still sees the card there until they dismiss it.
  - The Settings "Your app" section does not render in the shell.
  - /install and /instructor/install render as today on the web. In the shell they replace the steps with one line, "You're already in the {studio} app.", and a link to Home. No link in the shell leads there any more.
  - The card and the Settings section mount hidden and reveal themselves only after the check passes on the web, as the card's standalone check does today, so nothing flashes in the shell.
- **3. Tests.**
  - A node test: the one rule shows the card on the web for a fresh member (not dismissed, not standalone), hides it once dismissed or standalone, and hides it under the shell flag in every combination, including never dismissed.
  - A node test: the shell check is true only for a window whose Capacitor reports isNativePlatform() true. It is false with no Capacitor and false for Capacitor on the web.
  - A source test: the Home card, the Settings section and the install view all call the one rule, and the push code calls the same shell check.
  - The member app is checked in the browser preview with and without a stubbed shell flag.
  - After the deploy, Deanna opens the installed 1.1.0 and confirms there is no card. No new store build: the shell loads the hosted member app.

**Status:** built in Step 20c, 3 Dec 2026. App only, no migration, no new anon surface (sixteen plus resend_webhook_inbox), no store build. The website embed is not touched. **Amends:** Decision 51 (the install card), Decision 127. Deanna, 3 Dec 2026.

---

## 127 (b) — Inside the app, a coach opens on the coach side (amendment, recorded 4 Dec 2026)

Inside RPC Pilates Studio, the native shell, a cold start opens where the account belongs. On the web nothing changes.

- **0. Today.**
  - Every cold start opens the member app's Home ("/"); the shell does not remember where the account was last.
  - A coach-only account (no member row at the studio) is sent from Home to /signup, which reads "Almost there" and offers one tap to attach the account as a member. On hosted, 6 of Reform's 11 active coaches are coach-only.
  - An account that is both coach and member (5 of the 11) lands on member Home and reaches the coach side only through a link or /instructor/login.
  - Sign-in on /instructor/login already lands on /instructor in the app. Tapped push and email links already open their own page.
- **1. Knowing it is the shell, on the server.**
  - The shell appends "StudiiorApp/1 ({slug})" to its user agent (Decision 127, already in 1.1.0). The server reads that to decide a cold start, the way the client already reads window.Capacitor.
  - A browser or the installed PWA never matches, so everything below is shell only.
- **2. Where the app opens.**
  - The device remembers the last area used: a cookie set on this device only, "coach" when an /instructor page is shown and "member" when any other member app page is shown (not the sign-in, sign-up or install pages). It is not tied to the account and is not stored in the database.
  - Opening "/" in the shell with "coach" remembered goes to /instructor (or /instructor/login when signed out).
  - A coach-only account never sees the member /signup or "Almost there" screen in the shell: wherever the member app would send a signed-in account with no member row to /signup, the shell sends a coach of this studio to /instructor instead. This also covers a first start with nothing remembered yet, and a coach who signs in on the member sign-in page.
  - An account that is both opens whichever area it used last. A member-only account opens member Home as today.
  - Tapped push and email links still open their own page (the launcher hands the link over before "/" is ever loaded), and that page then becomes the remembered area.
- **3. The switch.**
  - For an account that is both coach and member, in the shell, the account page (/account) and the coach's Me page (/instructor/me) each show a two-way switch, "Member" and "Coach". One tap moves to the other side's home and remembers it.
  - A coach-only or member-only account never sees the switch. On the web the switch does not appear.
- **4. Tests.**
  - A node test of the pure rule: area by path; in the shell, "/" with "coach" goes to /instructor, signed out to /instructor/login; with "member" or nothing it stays; outside the shell nothing changes.
  - A node test: the shell user agent is recognised and a browser or PWA user agent is not.
  - A source test: the no-member-row redirect checks the shell and the coach before /signup, and /signup does the same for a signed-in coach.
  - A source test: the switch renders only for an account that is both and only in the shell.
  - After the deploy, a hosted read-only check that a coach-only Reform account's cold start in the shell (the shell user agent, a "/" request) resolves to /instructor.
- **Said out loud.**
  - "Remembered on the device" is a cookie rather than localStorage, so the decision is made on the server before Home draws and nothing flashes. It is cleared with the app's data, like localStorage would be.
  - A coach-only account with nothing remembered and no session still starts on the member sign-in page, which already has "Instructor? Sign in here". After that first coach sign-in, the device remembers "coach".
  - No store build: the launcher still opens "/" and the server decides.

**Status:** built in Step 23, 4 Dec 2026. App only, no migration for this part, no new anon surface, no store build. **Amends:** Decision 127. **Reuses:** Decision 127 (a) (the shell check), the instructor portal sign-in. Deanna, 4 Dec 2026.

---

## 123 (b) — The alarm emails only for a real outage (amendment, recorded 1 Dec 2026)

1. **Every check is recorded.** The 15-minute check keeps running at :07, :22, :37 and :52. It records each result (time, ok or failed or slow, duration, error) for 7 days.
2. **An alert means about 45 minutes down.**
   - An alert email (public_schedule_alert, subject "Your website schedule is down") is sent only when three consecutive checks have failed or gone over the 2-second threshold.
   - It is sent once per outage and never repeated hourly.
   - A single slow or failed check is recorded and never emailed.
3. **One recovery email per outage.** One recovery email (public_schedule_recovered, subject "Your website schedule is back") is sent when a check passes after an alert was sent. A blip that never alerted sends no recovery.
4. **Settings shows the checks.** Settings → Studio shows the last 7 days of checks (time in the studio clock, result, duration), so a blip can be seen without an email.
5. **Voice.** Both emails go to the owner, in the studio's voice, with a platform default and a Reform override.

Deanna, 1 Dec 2026: "I only want a message when it is really down and needs an urgent fix."

Today (STEP 0, 1 Dec): the rule sends an alert on the first check that errors or takes over 2 s, at most one an hour while it keeps failing, and a recovery on the first good check. Since 29 Nov Reform got 8 alerts and 7 recoveries (Manila time):

| Alert | Cause | Recovered |
|---|---|---|
| 30 Nov 16:00 | 2.1 s | 16:30 |
| 30 Nov 17:15 | 3.1 s | 17:30 |
| 30 Nov 21:30 | 2.5 s | 22:00 |
| 1 Dec 01:45 | 3.0 s | 02:00 |
| 1 Dec 03:15 | 3.1 s | 03:30 |
| 1 Dec 04:15 | 2.7 s | 04:30 |
| 1 Dec 05:15 | 3.8 s | 05:22 |
| 1 Dec 14:07 | 4.7 s | still failing at the time of this STEP 0 |

- Every one was slow. None was an error.
- No run reached three bad checks in a row, so under this rule none would have emailed.
- The checks themselves are not kept today. Only the latest state is, in public_schedule_health.

**Status:** settled, to build in Step 17. **Amends:** Decision 123 (5) and 123 (a) (3). Deanna, 1 Dec 2026.

---

## 100 (c) — Staff never hit the booking cut-off, and members see it before they tap (amendment, recorded 1 Dec 2026)

1. **Staff bypass the cut-off.**
   - staff_book_member (the roster "Book a member" and the profile "Book a class") and the instructor desk booking add a member inside booking_cutoff_minutes, up to the class start.
   - This works as a late add already does: the studiior.late_add bypass in book_class rule 2.1.3. The class start guard and every other rule are unchanged.
   - It writes the normal audit row, booking.booked_by_staff, with inside_cutoff true.
   - Members, the checkout hold and the waitlist promotion keep the cut-off.
   - This amends Decision 100's "cut-off applies exactly as for the member's own booking".
2. **Members see the cut-off before they tap.**
   - Inside the cut-off, the Book button on the Book list, the week view and the class page reads "Booking closed" and is disabled. Beside it is the line "Booking closed at {time}" in studio time, worked out from the settings.bookingCutoff the app already loads.
   - A cut-off of 0 shows nothing.
   - Settings → Booking help text under "Booking closes" reads "0 lets members book until the class starts. Staff can always add someone from the roster."

Today (STEP 0, 1 Dec):

- **Reform's setting.** booking_cutoff_minutes is 0 on hosted now. It was 120 earlier on 1 Dec, when "Booking has closed" refused Armie from the staff roster and members on the same day.
- **Paths that apply the cut-off:**
  - book_class rule 2.1.3, for a member booking and for staff_book_member before the class starts. staff_book_member sets studiior.late_add only after the start, so before it the cut-off applied to staff.
  - The checkout hold (book_class as the member).
  - The waitlist promotion (respond_to_offer calls book_class as the member).
  - book_first_free.
- **The one path that already bypassed it:** the instructor desk add_walk_in, which inserts the seat itself and never read the cut-off.
- **Refusals:** a refusal is not stored anywhere.
- **The app:** nothing in the app reads settings.bookingCutoff.

**Status:** settled, to build in Step 17. **Amends:** Decision 100. Deanna, 1 Dec 2026.

---

## 122 — Members see every live plan, and intro offers expire (recorded 29 Nov 2026)

A member who holds more than one plan sees all of them, and a plan whose validity has passed ends whatever its status.

- **1. Members see every live plan.**
  - A live plan is one that is not cancelled and not expired. A frozen plan is live but is not counted in the total.
  - Home: the "Classes left" tile shows the total classes left across every live plan, at the same size and look as today. It reads "Unlimited" when any live unlimited plan exists. The tile is tappable.
  - Tapping it opens a bottom sheet headed "Your classes: {total}". It lists one row per live plan, in the order book_class uses them (unlimited recurring, then limited recurring, then packs, intro offers and drop-ins; within each, soonest expiry first, then oldest).
  - Each row shows the plan name, "{n} classes" or "Unlimited", and "Use by {date}" (or "Renews {date}" for a recurring plan). The first row the next booking would use carries "Used first". A frozen plan is listed after the others as "Frozen until {date}" and is not totalled.
  - A plan with no end date (expires_on and the period end both null) counts in the total and reads "No expiry" instead of "Use by {date}". In the order it comes after every dated plan in the same rank (nulls last), ties by oldest purchase. book_class already orders this way (expires_on asc nulls last, then created_at asc), so it is unchanged and the helper copies it.
  - A "View my plan" link at the bottom of the sheet opens My plan.
  - My plan and Account show the same breakdown in full.
  - membershipState (lib/member.ts) returns every live plan, their order and the total. Every member screen that showed one plan uses it. The breakdown order comes from one reader, member_live_plans, which mirrors book_class's own order, so the app and book_class cannot disagree.
  - Renew prompts and recurring controls (Decision 66) stay tied to the recurring plan, never to whichever plan is newest.
  - The staff member profile shows the same breakdown.
- **2. Intro offers and trials expire.**
  - sweep_membership_periods ends a non-recurring membership (pack, intro offer, trial, drop-in) whose expiry has passed in any live status (trialing, active, past_due or frozen once its freeze has ended), exactly as it ends an active one today: status expired, a membership_events row and an audit row.
  - The sweep never ends a plan with no expiry date.
  - Unused credits on it are written off under Business Rules §6: a credit_ledger row with reason expiry and a negative delta for what was left, and credits_remaining set to 0. The active path gains the same write-off, which it has never written.
  - The migration ends every membership that is already past its expiry and still live, with the same rows and no member email. On 29 Nov that is Maxine's Intro Offer (expired 27 Nov, 0 credits, still trialing, no booking after expiry). It also writes off the credit still cached on the two Reform Single Drop-ins already marked expired with 1 credit each (Deanna, expired 4 Nov; Tin, expired 19 Nov), with an expiry ledger row and no email.
- **3. Buying a plan never removes credit from another plan.**
  - Confirmed 29 Nov: no Reform purchase has. Eleonor Rivera's Intro Offer kept its last credit when she bought a 10-Class Pack; the member app showed only the newest plan. A test guards it.

Today (STEP 0, 29 Nov):

- Two Reform members hold more than one live plan. Eleonor Rivera: Intro Offer 1 class, use by 4 Dec, and 10-Class Pack 10 classes, use by 28 Jan. Maxine: Intro Offer 0 classes, expired 27 Nov but still trialing, and Founding Unlimited, renews 25 Dec.
- No live Reform membership has no end date (expires_on and period end both null), of any plan type, including intro offers and trials. Reform's live plans today: 6 intro offers, 5 recurring, 1 pack, all dated.
- One membership on hosted is past its expiry and still live: Maxine's Intro Offer. It has no credits and no booking after its expiry.
- sweep_membership_periods expires a non-recurring plan only when its status is active. An intro offer is created as trialing (activate_purchase), so it is never ended. It also writes no expiry ledger row for unused credits.

**Status:** settled, to build in Step 14g. **Amends:** Decision 23 follow-up (non-recurring expiry), Decision 62, Decision 66. **Reuses:** Decision 1, Decision 3, Business Rules §6. Deanna, 29 Nov 2026.

---

## 121 — Staff use, move and add member credit, and every plan purchase is confirmed by email (recorded 28 Nov 2026)

Staff can use a member's credit when they record a sale, move credit between members, add it and remove it, all from the dashboard. Every plan purchase by a member with an account sends one confirmation email.

- **1. Use credit on Record a payment (desk-up).**
  - When the member has unused credit (reservation, gift or studio credit), Record a payment for a plan, pack or single class shows "Use their credit: {balance} available". It is on by default, and the amount can be edited up to the lesser of the balance and the price.
  - The price is the sale price or code price, worked out as today. Credit comes off after the discount.
  - "Amount to collect" shows the rest. The rest is recorded as the payment, with its method and reference (GCash, cash, card terminal, bank).
  - The promotion and the code are recorded on the payment even when credit covers part of the price. Decision 117's "only when the amount is the sale price" rule still holds, but it is judged on the amount plus the credit used.
  - A sale fully covered by credit records one credit-sourced payment with no method, the way the online full-credit checkout already does (103 (f)).
  - The credit used is stored on the payment (payments.credit_applied_cents). The online checkout fills the same column from its purchase.
  - Receipts, the BIR invoice, Sales and the member's Payments show "Credit used: -{amount}".
  - Intro eligibility (62), seat caps (24), sold-out caps (24 (a)) and codes (120) are checked exactly as today.
  - The same option appears on the instructor "Sold a plan at desk" and on the drop-in paid at the studio in the staff booking sheet. The instructor paths keep their own instructor scope.
- **2. Transfer credit (manager-up).**
  - On a member's profile, the Credits card gets "Transfer credit". Pick another member at the studio (search by name, email or phone), an amount up to the sender's unused balance, and a reason, which is required.
  - The credit moves through the ledger, never as a balance edit. The sender's unused credit is voided (oldest first, a part of one credit split off) and the same amount is re-issued to the receiver with the same type (reason). Both rows are linked both ways.
  - Credit carries no expiry today, so there is none to carry. If one is added later, it moves with the credit.
  - Both members get Journey rows, and the audit records member.credit_transferred_out and member.credit_transferred_in, in the shape of the 28 Nov one-off.
  - Two emails go out: credit_transferred_out, "Your {amount} credit has been sent to {name}", and credit_transferred_in, "{name} sent you {amount} studio credit".
  - It cannot cross studios and cannot exceed the unused balance. Front desk and instructors are refused.
- **3. Add credit (manager-up).**
  - The Credits card gets "Add credit": an amount, a reason (required) and an optional note to the member.
  - It is stored as studio credit (reason studio_credit) and used like reservation credit.
  - It writes Journey and audit rows and sends the email credit_added, "{amount} studio credit has been added to your account".
- **4. Remove credit (manager-up).** For mistakes. A reason is required. It voids unused credit only, never credit already spent. It writes Journey and audit rows. No email.
- **5. Plan confirmation email.**
  - **Who gets it.** Every plan, pack, intro offer, membership or private pack bought by a member with an account, online or at the studio, sends one email, plan_purchased. That covers member checkout, renewal, Record a payment, sell_plan_at_desk, the instructor desk sale, a 100% code and full-credit completion.
  - **Subject.** "Your {plan_name} is ready 🎀", or "Your {plan_name} is renewed" for a renewal.
  - **Body.** It says what they bought, then {credits_line} (the classes included, or Unlimited), then valid from {starts_on} to {expires_on} (or renews {renews_on}), then {paid_line}. {paid_line} is the amount paid and how, with the sale, code and credit used where they apply, for example "Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)". It ends with a [Book a class] button and the receipt link.
  - **Once only.** It is never sent twice for one purchase (dedupe on the payment).
  - **Not sent for:**
    - the guest /buy flows, which keep their own emails (118: plan_waiting_claim, plan_in_account, the claim);
    - gift purchases, which keep the gift emails;
    - group (Barkada) purchases, which keep the group flow;
    - complimentary grants, which are not purchases.
  - **Switch.** It is on the per-email switch and listed on the Templates page.
- **Emails.**
  - All five are in RPC voice: warm, no em dashes, tokens rather than typed prices ({amount} and the price tokens already include ₱), and a blank line between paragraphs.
  - Each ends with the sign-off "See you at the reformer!🎀", a blank line, then "RPC Studio".
  - Platform defaults plus Reform overrides are installed by the same mechanism as the earlier template installs.

Today (STEP 0, 28 Nov):

- Desk sales cannot use credit at all.
- The 28 Nov Mari Vargas sale (₱1,000 credit plus ₱439 GCash) was recorded by hand, promotion included.
- No plan purchase sends a confirmation email today, except the guest /buy emails.
- Reform's desk_pay_mode is staff_only.

**Status:** settled, to build in Step 14d. **Amends:** Decision 16, 103 (a), 103 (f), 117. Deanna, 28 Nov 2026.

### Amendment (a): Barkada purchases send the confirmation too (recorded 28 Nov 2026)

This amends part 5. A Barkada (group) purchase also sends plan_purchased to the buyer, once per purchase. For a group plan, the body adds {group_line}: how many people the package covers, and how the buyer adds their group members. {group_line} is empty for every other plan. The other exclusions stay: the guest /buy flows, gifts and complimentary grants.

**Status:** settled, to build in Step 14e. **Amends:** Decision 121 part 5 and Decision 76. Deanna confirmed 28 Nov 2026.

---

## 120 — Discount codes (recorded 25 Nov 2026)

**Decision.** Manager-up creates discount codes in Settings → Promotions → Discount codes. Two kinds. (1) A batch of unique single-use codes: name, percent off (1 to 90), how many codes, valid from and to (studio dates, 00:00 to 23:59), and which plans; the system generates that many codes in the form {STUDIO}-XXXX-XXXX from an unambiguous alphabet, unique per studio; each code works once, for one purchase, by anyone who has it. (2) A shared code: owner-chosen text (letters and digits, e.g. XMAS10, unique per studio), percent off, valid from and to, which plans, and a maximum number of uses; each person (member or buyer email) may use it once. Codes apply to plans, class packs, memberships, private packs and private session payments; never to shop items, gift cards or the reservation fee. Members enter a code in a "Have a code?" box at checkout (member checkout, /buy without an account, the private session pay step) and staff on Record a payment; the price updates at once. No stacking: when a promotion (Decision 117) is running, the buyer pays the lower of the sale price and the code price, and only that one is recorded. A code is held by a pending checkout for that checkout's life and released if it expires; it is used only when the payment succeeds; a refund while the code is still valid makes it usable again (for a shared code, the use is returned). Refusals: "That code isn't valid.", "That code has expired.", "That code has already been used.", "That code doesn't apply to this plan.", "You've already used this code.", "This code is being used in another checkout. Try again in 30 minutes." Payment rows record the code and the amount taken off; receipts and the BIR invoice show "Code {code}: -{amount}"; Sales shows a "Discount codes" line. Staff list per batch or shared code: each code with Unused / Used / Expired / Cancelled, who used it, when, on which plan, the amount off; copy one, copy all, download CSV; cancel an unused code. Guessing is blocked: codes are random and long, and code checks are rate-limited per studio, per buyer email and per member. No new anon function: plan_buy_begin gains an optional code argument (surface stays EXACTLY FIFTEEN). Audit: code batch created, code cancelled, code redeemed, code returned. The instructor desk sale (Sold a plan at desk) accepts a code too. A refund returns the code through every refund path (refund_payment_run, record_refund and apply_payment_refund), through one shared helper.

**Touches.** discount_code_batches, discount_codes, discount_code_uses (RLS, studio-scoped); code_check_run and price resolution inside plan_price_now_run's callers; xendit_begin_purchase, plan_buy_begin, record_manual_payment_run, the private session pay begin, xendit_activate_success_internal, refund path, sales_totals, sales_history, receipt/invoice reader re-issued; staff page; checkout UI.

**Status:** settled, to build. Deanna, 25 Nov 2026.

---

## 119 — A checkout that expires gets one rescue email (recorded 25 Nov 2026)

**Decision.** One hour after a Xendit checkout expires, is abandoned or fails without payment, the buyer (member or guest, Decision 118) gets one rescue email for what they tried to buy: plans, class packs, memberships, private packs, the Intro Offer, gift cards, shop items and the free first class reservation fee. Skipped when: they have since paid for that item (or, for plans, any plan); the same person already got a rescue email for that item in the last 7 days; the email is marked invalid; it is the studio owner's own account. Plans and packs: button "Finish my purchase" to /buy/{plan} at today's price (promotions apply). Gift cards: "Finish my gift" to /gift with the amount prefilled. Shop: "Finish my order" to the product. Reservation fee: if the class is still in the future and has a seat, the email names the class, day, time and spots left with "Hold my spot" to the class page (the member's free seat is booked again through the normal path, Decision 103 rules unchanged); if the class is full or past, it says the free class is still waiting with "Book my free class"; it always explains that the fee is not a charge for the class and comes back as studio credit for the next class pack or merchandise when they show up. Every rescue email has "Message the studio" (members: /messages; guests: the buy page with the studio contact) and its reply-to is the studio contact email. On the per-email switch. One-time send at release to every expired, abandoned or failed checkout since 9 Nov 2026 that is not skipped by the rules above, EXCEPT reservation fee checkouts: the reservation fee rescue applies only to checkouts started on or after 25 Nov 2026 and is never backfilled. Audit checkout.rescue_sent.

**Touches.** sweep_checkout_rescue (cron every 15 minutes), templates checkout_rescue_plan, checkout_rescue_gift, checkout_rescue_shop, checkout_rescue_reservation with platform defaults and Reform overrides, reply-to on the send path if missing, one-time backfill function.

**Status:** settled, to build. Deanna, 25 Nov 2026.

---

## 118 — Buy a plan before you have an account (recorded 25 Nov 2026)

**Context.** People find RPC on the website or a post and want to buy before making an account. Today every purchase needs an account first. Gift cards (Decision 110) already sell to people without accounts, so the same shape is used.

**Decision.** Every active plan the studio sells can be bought without an account: class packs, the drop-in, private packs, the group package, the Intro Offer and one-month memberships. The buyer picks the plan on the public buy page (https://{slug}.studiior.app/buy, all plans) or a per-plan link (https://{slug}.studiior.app/buy/{plan}), sees the price (the sale price and tag while a promotion runs, Decision 117), enters name, email and mobile number, and pays by card or GCash through Xendit. On payment the plan is held under that email as "waiting for account": a receipt email with "Set up my account" goes to the buyer. If an account with that email already exists, the plan attaches to it at once and the email says "It is in your account." Setup (or login) with a VERIFIED email claims every plan waiting under it; the waiver and phone number are required at setup as for any member; the free-first same-person check runs as at any signup. Validity starts on the day the plan is claimed (the setup day), so nobody loses days by setting up late; a one-month membership's month starts that day too. Intro Offer: eligibility is checked at claim; if the buyer is not eligible (has had the intro offer or is not a first-timer under the studio's rules), the plan is not attached, the buyer is told "The intro offer is for first-timers and you have had yours. We have refunded your payment." and the payment is refunded in full automatically through the Decision 111 refund path. Unclaimed purchases never expire: reminder emails at 2 days and 7 days; after 30 days staff see "Bought, not yet claimed for 30 days" on the daily check. Staff: Sales shows the payment the day it was paid, marked "Waiting for account"; a list "Bought, not yet claimed" with Resend setup email and Refund (a refund before claim cancels the waiting plan). Receipts, BIR invoices and promotions as for any purchase. Security: one new anon function, plan_buy_begin, built like gift_card_begin (validates plan, price from plan_price_now, rate limits per studio and per email, creates only a pending purchase, returns only the Xendit checkout link, never member data); the anon surface becomes EXACTLY FIFTEEN + resend_webhook_inbox. The buy page reads plans through the existing public reader (no second new anon function). Not in V1: auto-renewing memberships, several plans in one checkout, buying for someone else (gift cards cover that).

**Touches.** plan_purchase_holds (or xendit_purchases buyer_email + claim fields), plan_buy_begin (anon), xendit_webhook plan-guest branch, claim on verified signup/login, intro offer claim refund, reminder sweep + templates plan_waiting_claim / plan_claim_reminder / intro_offer_refunded (Reform overrides in RPC voice), studio public reader carries buyable plans, /buy and /buy/{plan} pages, staff Sales marker + unclaimed list, daily check item, Settings → Plans "Website link" copy button per plan.

**Build notes (agreed 25 Nov 2026).** plan_buy_begin copies the gift card shape exactly: it returns what the server needs to open the Xendit checkout, and the browser only ever receives the checkout link. studio_by_slug (already a public function) is re-issued to carry the buyable plans with their plan_price_now_run prices, so the anon surface becomes EXACTLY FIFTEEN functions plus the resend_webhook_inbox table. The intro offer refund at claim uses an internal refund function (the _run form of refund_payment) called from the claim's server action, and the Xendit refund itself is made by the server; intro eligibility at claim uses the same rules as checkout start, including the intro window. The price comes from plan_price_now_run. /buy and /buy/{plan} become public pages; Decision 57's sign-in requirement for them is lifted. Claim requires a verified email.

**Status:** settled, to build. Deanna, 25 Nov 2026.

---

## 108 (c) — The daily check respects settled lines (recorded 25 Nov 2026)

Both pay items in daily_money_check, the older "line differs from its basis" and the newer "line differs from 75 (l)", skip any pay line that carries a pay.line_corrected, pay.line_voided or pay.line_restored audit: a line someone deliberately settled is not a mistake. Both judge a class by its tier at decision time, the tier recorded on the pay line (or the occurrence's tier pin when the line records none), never by today's tier, so a class that was core when it was decided and whose series is flex today is checked as core. When the tier at decision time differs from today's, the 75 (l) comparison against a fresh calculation is not made and the line is checked against its own recorded basis instead. The two items share one helper, so they cannot disagree about which lines are settled or which tier applies.

**Status:** settled, to build in Step 13b. **Amends:** Decision 108 (b). Deanna, 25 Nov 2026.

---

## 108 (b) — The daily check catches pay mistakes (amendment, recorded 25 Nov 2026)

daily_money_check no longer lets one null item line wipe the list (member-less payments such as gift cards are excluded from "payment attached to nothing" and every item line is coalesced). New items: a class that ran with no pay line; a pay line whose amount differs from 75(l); an always-runs class past its start never committed; a cancelled or not-run class carrying pay that 75(l) says is ₱0; a held pay line older than 3 days.

**Status:** settled, to build in Step 13a. **Amends:** Decision 108, Decision 108 (a). Deanna, 24 Nov 2026.

---

## 106 — Growth insights within the core budget (recorded 18 Nov 2026)

Each instructor carries a budget, "Core classes per day", a single number from 1 to 3 that is the same every weekday for that coach, seeded once from the studio's actual November pattern (the per coach mode of core classes per day) and editable by a manager on the instructor's profile at any time. For Reform the seed is Hubert 1, Joseph 1, Migs 2, Alla 1, Illiana 3, Nikko 1, Rhon 1, Kai 1 (the minimum is 1, so Kai's zero floors to one); an occurrence with no instructor is ignored.

Every Monday at 7:00 studio time a card on the staff dashboard and a page under Retention show, per instructor and weekday, that coach's class slots ranked by a score, and propose the top {budget} of them as core and the rest as flex, each with its numbers beside it and a "Make core" or "Make flex" button. The score reads the last 8 weeks weighted to the last 4: booked of capacity (clamped at 1.0, since comps, guests and walk-ins can exceed it), attended rate and waitlist joins, minus no-shows and late cancels. Nothing is applied without a tap. "Make core" and "Make flex" apply through set_occurrence_day_tier for the coming week or set_series_guarantee for every week, each with an audit row.

**Four weeks of history, or no proposal.** A slot with fewer than four weeks of its own history shows "Collecting data, {n} of 4 weeks" with no proposal; the score still uses whatever weeks exist, up to eight, weighted to the last four. The qualifying rule and the raise signal only begin once four weeks exist: a slot qualifies as core only if it reached the studio's flex minimum in three of the last four weeks, and an unfilled budget place stays unfilled rather than filled with a weak slot. The budget grows only on a tap, never on its own: when a coach's qualifying slots exceed their budget for four straight weeks the card shows "Raise {coach}'s budget to {n+1}", and nothing changes until it is tapped.

**The page also surfaces demand and drift.** Slots members want (classes that took a waitlist or ran full) carry "Add a class here", and members booked often but not lately are listed to nudge.

**The summary reuses the existing insight path.** A one paragraph summary is written once per studio per week from the dashboard_facts numbers only, and only when ai_drafts_enabled is on and the platform key is present; when either is absent the numbers are shown without it. The weekly insight rows and the optional summary go through the existing ai_insights and morning_briefs machinery, so the Decision 92 verifier still holds: the summary may name only numbers the facts publish.

**Polish, no decision, checkout-body only.** The checkout credit line reads "gift credit applied" or "reservation credit applied" by source, or "credit applied" when both are used; at a total of zero the button reads "Complete" and the Pay at the desk option is hidden. This touches checkout-body and the credit-line helper only; the reserve, buy and plan surfaces are out of scope.

**Where:** a per instructor budget column with the November seed (service only, audited); growth_insights(p_studio_id, p_week) service only (the ranked slots, the qualifying rule, the proposals, the raise signal, the wanted slots and the members to nudge); a weekly pg_cron job per studio at 07:00 Monday writing the week's insight rows and the optional summary through the insight path; apply functions calling set_occurrence_day_tier and set_series_guarantee with audit; the Settings and profile budget field; the dashboard card, the Retention growth section (Make core, Make flex, Add a class here, nudge), and the two checkout polish items in checkout-body plus the source split in the credit-line helper. **Status:** settled, build in the next gate. **Reuses:** Decision 21 and 22 (flex and core tiers, the flex minimum), Decision 79b (ai_drafts_enabled, the per studio voice, the platform key), Decision 92 (dashboard_facts and the number verifier), Decision 91 (the dashboard), Decision 79a (the Retention page), Decision 103 and 110 (the checkout credit line). Deanna, 18 Nov 2026.

---

## 36 (a) — Staff cancel a booking and return the credit (amendment, recorded 21 Nov 2026)

**Context.** On 21 Nov a member booked a class by mistake and cancelled it 30 seconds later, inside the 12-hour window, so the cancel was late and used one Intro Offer credit. There was no staff action to give the credit back on an already-cancelled booking, so it took an authorised one-off write. Deanna's call: staff handle this with the ordinary cancel action, with a note; members get no undo window and keep the rule exactly as Decision 36 shows it before the tap.

**Decision.** The Decision 92(b) "Remove from class" control is renamed "Cancel booking" everywhere it appears (roster row, member profile). Its sheet is unchanged on a live booking: tick "Return their credit or free class" (on by default), a note, and the Cancel button; the booking is cancelled with no penalty and the credit or free class goes back. The same sheet now also opens on a booking that is already `late_cancelled` (from the member's Journey row and the roster's cancelled list): the booking is already cancelled, so the sheet shows only "Return their credit or free class" with the note and the button reads "Return credit". It returns what the late cancel took: the credit to the same membership or pack with its original expiry (the `cancellation_refund` ledger row `cancel_booking` writes on an on-time cancel), or the free first class eligibility when the seat was the free class, or nothing when the seat was a paid drop-in (the money stays; a refund is Decision 111). It voids the late-cancel infraction and any desk-pay strike that cancel alone caused. The booking stays `late_cancelled`, the seat stays free. One audit row `booking.credit_returned_by_studio` with the note and before and after balances; one Journey row "Credit returned by {staff first name}: {note}"; one email `credit_returned_by_studio` on the per-email switch, subject "Your credit for {class_name} is back", body states what came back and signs off in the studio voice. Refusals: the booking is not `late_cancelled`, the credit was already returned, or the membership has since been refunded or ended (say so, nothing changes). Desk-up (owner, manager, front desk); instructors do not get it. No time limit.

The reservation fee is never touched by this action: a fee kept on a late cancel stays kept, a fee already credited stays credit, and a fee due stays due; the fee follows Decision 103 only, and giving it back is a refund under Decision 111 or a waiver under 103(a), each its own action with its own audit row.

**Touches.** Migration: `return_booking_credit(p_booking_id, p_note)` desk-up, template `credit_returned_by_studio`, `member_activity` arm. App: rename the control, second state of the sheet on late-cancelled rows. Tests: credit case, free-class case, drop-in case, strike voiding, the three refusals. The 21 Nov one-off for Malyssa Alemania (audit `f5f972dc`) is the precedent and needs no replay. **Status:** settled, to build in Step 12 alongside Decision 117. Deanna, 21 Nov 2026.

---

## 103 (i) — The reservation state is always visible (amendment, recorded 21 Nov 2026)

Every free first class seat on the staff roster and the coach's roster shows one chip for its reservation state: 'Paid ₱{fee}', 'Credit covers', 'Fee waived', 'Due by {time}' or 'Not asked'. The Flex pending list shows classes, not seats, so it carries one line per class instead: '{n} free seats: {paid} paid, {due} due, {waived} waived'. The member's profile Reservation fees card and the class page agree with the chip.

**Status:** settled, to build. **Amends:** Decision 103, Decision 103 (h), Decision 22 (e). Deanna, 21 Nov 2026.

---

## 103 (j) — A seat is released only after it was asked for (amendment, recorded 21 Nov 2026)

An unpaid free first class seat is released at its deadline only when a 'pay to keep your spot' email was actually sent to the member. The sweep accepts any due row for the booking whose status is sent, including a resend row keyed with a suffix (free_reservation_due:{booking}:requeue:{date}), and releases on none other. A due whose email failed is retried through the normal retry path, and if it still has not been sent by the deadline the seat is kept and the daily check lists it. Two more emails go to an unpaid seat: a nudge 24 hours before the class and a last call 3 hours before the deadline, each with the Pay button and the line 'This is a reservation fee, not a charge for the class. Show up and the ₱{fee} comes back to you as studio credit to use on class packages or merchandise. If you don't show up or cancel late, the fee is kept.' Neither goes to a waived or credit-covered seat.

**Status:** settled, to build. **Amends:** Decision 103, Decision 103 (d), Decision 113. Found on 21 Nov 2026: three seats on Sun 22 Nov had a failed original due email and a delivered resend, and the sweep read only the original key. Deanna, 21 Nov 2026.

---

## 103 (k) — Staff paths ask for the fee at booking (amendment, recorded 21 Nov 2026)

When staff book a member's free first class, convert a booking to a free first class, or allow a free class on a flex class, the sheet shows 'Reservation fee ₱{fee} due by {deadline}' with a 'Waive the reservation fee' switch, off by default. With the switch off the due email goes out at once; with it on the booking is flagged waived with the note. The choice is required only when the studio's reservation fee is above zero; with the fee at zero the staff paths book exactly as today. The database function book_first_free refuses a studio call that has not chosen one of the two while a fee is set; a member's own call is unchanged.

**Build notes.** book_first_free gains the fee choice by being dropped and recreated with the new parameter and its grants re-applied exactly, so no second overload exists. The free class on a flex class is an option on the staff booking, not its own action, so it is covered by the same change.

**Status:** settled, to build. **Amends:** Decision 100, Decision 100 (b), Decision 30 (c), Decision 30 (e), Decision 103. Deanna, 21 Nov 2026.

---

## 21 (e) — A day tier switch clears stale latches (amendment, recorded 21 Nov 2026)

When a class is switched to flex for the day and is not committed, its reached-minimum marks are cleared, and set again only if its paid seats already meet the new minimum. A core class switched to flex therefore shows '{paid} of {min}' until it earns 'Running'.

**Status:** settled, to build. **Amends:** Decision 21 (b), Decision 22 (e). Deanna, 21 Nov 2026.

---

## 89 (b) — Message paragraphs (amendment, recorded 21 Nov 2026)

A studio message already keeps its line breaks in the email and in the app bubble. In the email ('New message from the studio') a blank line now starts a new paragraph and a single break stays a line break, and Windows line endings are normalised so pasted text does not double its spacing.

**Status:** settled, to build. **Amends:** Decision 89. Deanna, 21 Nov 2026.

---

## 108 (a) — Two pay watchdogs (amendment, recorded 21 Nov 2026)

The daily money check also lists any flex class before its cut-off that carries a reached-minimum mark with fewer paid seats than its minimum, and any pay line whose amount does not match its own recorded basis.

**Status:** settled, to build. **Amends:** Decision 108. Deanna, 21 Nov 2026.

---

## 80 — Note: three email tokens (recorded 21 Nov 2026)

Three tokens are available in every email: {flex_min} (the studio's flex minimum), {flex_cutoff} (the flex cut-off in words, '8:00 PM the evening before' or '{n} hours before class', per the studio's rule), and, in the month roster emails, {roster_table} (an HTML table Day · Time · Class with an aligned text fallback like the digest).

**Status:** settled, to build. **Amends:** Decision 80, Decision 59. Deanna, 21 Nov 2026.

---

## 106 (a) — The core budget is per week and informs, it does not block (amendment, recorded 21 Nov 2026)

A coach's core budget is the number of core classes they hold per week, not per day. The weekly growth review proposes every flex slot that qualifies on the data as core, whatever the budget, and every core slot that runs empty as flex. When a proposal would take the coach past their weekly budget, the card says so on that line, 'Hubert would hold 4 core classes this week, budget 3', and the button reads 'Make core and raise budget', which does both in one tap. A series core on two days counts as two. The field on Instructors → coach reads 'Core classes per week'. On the staff Schedule, a class with an open growth suggestion carries a suggestion marker: a soft glowing border in the studio accent with a small sparkle at the top right corner, on week and day views; tapping the class opens its sheet with the suggestion line at the top ('Reached 2 of 2 three weeks running. Make it core?' or 'Empty four weeks running. Make it flex?') and the same buttons as the card. The marker clears when the suggestion is applied or dismissed; 'Dismiss' hides it for four weeks.

**Build notes.** The budget range is 1 to 21. The Schedule marker matches on series plus weekday, not on a single class. Dismissals live in their own small table keyed on series, weekday and an expiry four weeks out. schedule_range is dropped and recreated with the flag, and its grants are re-applied exactly. Existing budget values carry over unchanged; Reform's per-coach values are set in the December apply, not in this build.

**Status:** settled, to build. **Amends:** Decision 106. Deanna, 21 Nov 2026.

---

## 35 (a) — Staff can mark attended until the day is finalised (amendment, recorded 21 Nov 2026)

On the roster, front desk and up and the class's own coach can mark a booked member attended at any time after the class starts and until the studio's attendance finalisation runs (midnight studio time at Reform), with the check-in timed at the class start and an audit row. After finalisation, a manager or owner can still flip a no-show to attended with a reason. That reversal voids the infraction, clears the desk-pay strike it caused (only when the member has no other no-show or late cancel on an unpaid drop-in), returns any kept reservation fee as credit through the existing trigger, and writes an audit row; the coach's pay does not change, because a no-show seat was already paid under 75(j). The existing mark_present is folded into this path. The member's app shows the visit as attended either way.

**Status:** settled, to build. **Amends:** Decision 35, Decision 75 (f). **Reuses:** Decision 73 (c) desk-pay restore, Decision 103 reservation credit, Decision 75 (j). Deanna, 21 Nov 2026.

---

## 21 (d) — Tier changes from a date (amendment, recorded 21 Nov 2026)

A series tier change, single or bulk, takes an 'Applies from' date (default today). Classes before that date keep the tier they have at that moment, pinned on the class, and classes from the date on follow the new series tier. Classes from the date on take the new tier, replacing any per-day pin. Committed classes are never changed. The series shows 'core from 1 Dec' until the date passes.

**Status:** settled, to build. **Amends:** Decision 21, Decision 21 (b), Decision 22, Decision 42b. Deanna, 21 Nov 2026.

---

## 19 — The filler keeps a coach's hours together (recorded 21 Nov 2026)

When Fill the timetable chooses between available coaches for a class, it first prefers the coach already assigned to the class immediately before or after in the same room that day, then the coach with the fewest classes that week. The preview shows the reason 'continues their block' where that applied.

**Build notes.** The fill preview tracks its own picks in memory, so adjacency and weekly counts in the preview match the real run.

**Status:** settled, to build. **Amends:** the fill engine (migrations 061 and 065). Number 19 was never assigned before; it now holds this rule. Deanna, 21 Nov 2026.

---

## 117 (a) — Recurring memberships can carry a promotion (amendment, recorded 21 Nov 2026)

**Context.** Decision 117 excluded recurring plans. Reform wants the monthly memberships in the Holiday Sale. Memberships are sold one period at a time (Decision 66), so a period's charge is an ordinary payment and the only question is what the next period costs.

**Decision.** Recurring plans are eligible for a promotion. The sale price applies to each period paid for while the promotion is running: the first purchase and any renewal paid inside the dates. A period paid for after the end date is at list price. The member tag on a recurring plan reads "{name}, {pct}% off this month" instead of "until {end day}", and the renewal screen shows the price it will charge. No change to the plan, its period or its credits. The `plan_recurring` refusal is removed.

**Touches.** promotion_save eligibility (all active plans of the studio except merchandise), plan_price_now unchanged, the renewal payment path reads plan_price_now like the first purchase, PriceTag wording for recurring, Promotions page plan list shows recurring plans with a "monthly" note. Tests: promotions suite renewal inside and after the dates. **Status:** settled, to build in Step 12b. Deanna, 21 Nov 2026.

---

## 117 — Promotions: a price cut on chosen plans for a date range (recorded 21 Nov 2026)

**Context.** Reform wants holiday sales: a percentage off class packs for a few weeks. Decisions 88 and 103 left discounts out of scope; this is the first discount mechanic and it is deliberately small: a price cut, nothing else.

**Decision.** A promotion is a row per studio: name ("Holiday Sale"), percent off (1 to 90, whole numbers), start date and end date in studio time (runs from 00:00 on the start day to 23:59:59 on the end day), and the plans it applies to, chosen from the studio's one-time plans only: class packs, private packs, drop-ins, one-time memberships, and the Intro Offer (unticked by default when creating). Recurring memberships and merchandise cannot carry a promotion. One promotion per plan at a time: saving a promotion whose dates overlap another live or scheduled promotion on the same plan is refused with "{plan} already has {other name} from {from} to {to}." The plan does not change: credits, validity days, class types and visibility are the plan's own; a 5-class pack bought on sale still gives 5 credits valid 30 days.

**Sale price.** List price less the percent, rounded to the nearest whole unit of currency (half up). The ₱20 Xendit floor from Decision 103(f) still applies to the amount actually charged.

**Member surfaces.** While a promotion is running, every place that shows the plan's price shows the sale price with the list price struck through and a tag "{promotion name}, {pct}% off until {end day}": Account → Plans, the class checkout plan picker, the free class convert path, the private booking pay step, the staff sell-a-plan sheet (with the line "Sale price applied: {name}, {pct}% off"). Outside the dates the surfaces show the list price with no tag. Public pages and the embed are unchanged (they carry no prices).

**Charging.** The price is fixed when the checkout starts: `xendit_begin_purchase` and `sell_plan_at_desk` read the promotion in force at that moment and write on the payment row `list_price_cents`, `promotion_id` and `discount_cents`. Reservation credit and gift credit are applied after the discount. The receipt and the BIR invoice show a discount line "{promotion name}: -{amount}"; Sales history rows show the sale price with "{pct}% off" and Sales totals gain "Discounts given". Dashboard revenue is net of discounts, as it is the amount received.

**Timing table.** Checkout started before the end and paid after it: sale price kept (the session carries its price). Checkout started after the end: list price. Promotion ended early ("End now") while a checkout is pending: that checkout keeps its price; new checkouts pay list. Checkout abandoned and restarted after the end: list price. Refund of a discounted purchase: the amount paid, never the list price. Plan list price edited while a promotion runs: the percent applies to the new list price from the next checkout; pending checkouts keep theirs. Promotion edited (percent or plans) after it has started: not allowed; end it and create a new one.

**Emails.** `{offer_price}` resolves to the sale price while the promotion covers the offer plan. New token `{promo_line}` on the plan and convert templates: "{promotion name}: {pct}% off until {end day}" while running, empty otherwise, and the renderer drops the line when the token is empty so no blank paragraph is left. No automatic announcement email: the studio announces with the Campaign frame or a post.

**Staff surface.** Settings → Selling → Promotions (manager-up): list with Scheduled / Running / Ended, create, edit only before the start, "End now" while running (sets the end to now, audited), archive after the end. Every change is audited with before and after.

**Permissions.** Manager-up to create, edit, end and archive; desk-up sees the sale price and the tag on the sell sheet; members see prices only.

**Not in V1.** Promo codes, fixed-amount discounts, per-member or first-purchase-only offers, stacking, recurring membership discounts, merchandise discounts, scheduled announcement emails. Each would be its own amendment.

**Touches.** Migration: table `plan_promotions` (RLS, studio-scoped), payments columns `list_price_cents`, `promotion_id`, `discount_cents`, reader `plan_price_now(plan_id, at)` used by every price surface, `xendit_begin_purchase` and `sell_plan_at_desk` re-issued byte-faithfully from the TRUE newest definitions with the price read, `sales_totals` and `sales_history` discount arms, invoice and receipt discount line, `render_email` `{promo_line}` and `{offer_price}` resolution, RPCs `promotion_save` / `promotion_end_now` / `promotion_archive` manager-up, `promotions_list`. App: Settings → Selling → Promotions page, price display component shared by Plans, checkout picker, private pay step and the sell sheet. Tests: a promotions suite covering the timing table, node tests for the rounding and the display string. **Status:** settled, to build as Step 12. Deanna, 21 Nov 2026.

---

## 116 (c) — Coaches on the private slot list (amendment, recorded 20 Nov 2026)

The Book entry reads 'Private sessions' with the line '1:1, Duo or Trio'. On the slot page the filter row is headed 'Coaches' and shows each private coach as a round photo (initials when there is no photo) with the first name under it, plus 'All' first; tapping a photo filters the times to that coach. Tapping a coach's name, under the photo or on a time card, slides up that coach's profile: photo, display name, the Bio and the Certifications staff wrote on Instructors → coach. A coach with an empty Bio still opens, showing photo and name. The profile is read through a member-only reader that returns name, photo, bio and certifications for the studio's active coaches and nothing else. When private sessions are on, the public schedule carries private_enabled and private_url, and the Webflow embed shows 'Book a private session ›' under the timetable, next to the gift link, pointing at the member app's private sessions page.

**Status:** settled, to build. **Amends:** Decision 116, Decision 116 (b), Decision 110 (a). Deanna, 20 Nov 2026.

---

## 116 (b) — A private keeps the class's coach (amendment, recorded 19 Nov 2026)

An empty class is offered as a private slot only with the coach assigned to that class. A true free hour, with no class in the room, is offered with every private coach who is available then. The slot list shows the coach against each time; a coach filter shows one coach's open times; there is no 'any coach' choice. Because no coach is ever displaced, a replaced class pays nothing and sends no coach email; the coach's private confirmation says it replaces their empty class. A coach not ticked as teaching privates keeps their own empty hours out of private booking. A hidden empty class is offered like any other. Nothing else in 116(a) changes: the 48 hour core window, the pending hold, the race refusal and the audit rows stand.

**Status:** settled, to build. **Amends:** Decision 116 (a). Deanna, 19 Nov 2026.

---

## 116 (a) — An empty class is down-time (amendment, recorded 19 Nov 2026)

A private slot is offered when the hour is empty, or when the only class in that hour is empty: no seats counted in booked_count, no live payment hold, no held waitlist offer, not committed, not private, still scheduled. An empty flex class can be replaced at any time. An empty core or always-runs class can be replaced only when the private starts within the studio's replace window (setting private_replace_core_hours, Reform 48 hours), so core classes keep their chance to fill. A pending private records the class it replaces (replaces_occurrence_id) and takes no room until it is confirmed; while pending it holds that class's slot so nobody else can target it, and the group class stays bookable by members. At confirm, under a row lock, the class is checked again: if it is still empty it is cancelled with the cause replaced_by_private and the private takes the room; if a member booked it or it committed in the meantime, the private is refused, the payment comes back as credit (or the pack session is returned), and the member is told 'That time was just taken. Pick another time.' on their return screen and by email (template private_time_taken). A replaced class sends no member emails; its coach is told (template private_replaced_class) unless that coach is the one teaching the private. The replaced class's coach, when they teach privates and are free, is offered first in the coach picker, and their own empty class never counts as them being busy. Pay for a replaced class: the core holding fee (core_unmet_pay_cents) when the class was core or always-runs, the flex standby amount (flex_unmet_pay_cents) when it was flex, and nothing when the displaced coach teaches the private. The cause never follows the not-confirmed path and reads 'Replaced by a private session' on staff screens and in the digest. Every replacement and every refusal writes an audit row.

**Status:** settled, to build. **Extends:** Decision 116, Decision 22. Deanna, 19 Nov 2026.

---

## 22 (f) — Members see a flex class's state too (amendment, recorded 21 Nov 2026)

**Context.** Since 22(e) staff see "1 of 2" and a green "Running" on flex classes; members see only the core chip "Always runs". Reform's bookings now cluster on core classes: members read a bare flex class as uncertain and the core chip as the safe choice, so off-peak slots stay empty even when they are one booking from running. Members are avoiding uncertainty, not the time slots.

**Decision.** Every member-facing class row and class page shows a flex state chip next to the time, using the same count the latch uses (seats that count toward the minimum, so the chip never says more than the truth): "Be the first" when nothing counts yet; "Needs {n} more" while short of the minimum ("Needs 1 more" is the invitation); "Running" in green once the minimum is reached or the class is committed, and from then on it reads exactly like a core class apart from the chip wording. Core keeps "Always runs". Private slots and hidden classes show nothing new. A flex class past its cut-off and not confirmed is cancelled by the existing path and never shows a chip. Surfaces: member Book (week and day), Home next-class card, the class page header, the free class picker, the Webflow embed (public_schedule carries the count and minimum), and the schedule posts, where the legend becomes "✦ always runs · ○ needs {flex_min} to run, be one of them" and a row one short reads "needs 1 more". No change to booking rules, cut-offs, pay or the latch itself; this is display only, read from fields the readers already carry or gain in the same build.

**Touches.** schedule_range (member arm) and member_next_class_day carry occ_paid_count, occ_min and occ_reached_minimum; public_schedule re-issued byte-faithfully with the two counts (still anon, surface unchanged at FOURTEEN); lib/flex-state.mjs gives the chip wording and colour from (paid, min, reached, committed, tier); components: class-card, free-class-list, class-detail header, Home card, embed script, schedule post rows and legend (Decision 93 styles). Tests: node for the wording table; schedule_range/public_schedule suites extended. **Status:** settled, to build in Step 12b. Deanna, 21 Nov 2026.

Superseded by 22 (h), 28 Nov 2026. Wording settled 22 Nov 2026: a flex class with nothing counting reads "Needs {min} to run"; short of the minimum "Needs {n} more to run"; minimum reached or committed "Confirmed" in green on rows and "Confirmed to run" on the class page header; core keeps "Always runs"; the staff chip from 22 (e) reads "Confirmed" instead of "Running" so staff and members say the same; posts legend "✦ always runs · ○ needs {min} to run", a row one short "needs 1 more". {min} is the class's flex minimum, never a typed number.

---

## 22 (e) — Flex state at a glance (amendment, recorded 19 Nov 2026)

On the staff Schedule and the Flex pending list a flex class shows its state using the same count the running latch uses: '{paid} of {min}' in grey until the minimum is reached, with ', {n} unpaid' added when unpaid seats are booked, a green chip 'Running' from the moment it reaches the minimum or is committed, and the existing 'not running' after a cut-off that cancels it. Core classes keep the Always runs chip. The block colour continues to mean staffing.

**Status:** settled, to build. **Extends:** Decision 22, Decision 21, Decision 81(b). Deanna, 19 Nov 2026.

---

## 21 (c) — Apply the minimum to future classes (amendment, recorded 19 Nov 2026)

Settings → Guarantees shows, under the flex minimum, the line 'Applies to new classes. {n} future flex classes still carry a different minimum.' with a button 'Apply to all future flex classes' (manager up). It sets the minimum on every active flex series and on every future flex class that is not committed and not yet past its cut-off, in one filtered pass with one audit row listing the counts. Classes inside their cut-off and committed classes are never touched. Saving the setting itself writes an audit row with before and after.

**Status:** settled, to build. **Extends:** Decision 21. Deanna, 19 Nov 2026.

---

## 18 (d) — Dates with their own hours (amendment, recorded 20 Nov 2026)

A month's availability can name specific dates as well as weekdays. A date row carries its own hours and wins over the weekday pattern for that date: it can add a day the pattern does not have, give a day different hours, or mark a day off. Instructors add date rows when they submit a month, in a 'Specific dates' section under the weekdays (pick a date, hours or 'Not available'), and can add or change them later the same way they block dates off. After a month is approved, a coach changes a single date through the Time off sheet, which offers 'Not available' or 'Different hours'. Staff see date rows in the review card under the weekday lines, as 'Mon 14 Dec 08:00 to 15:00', and edit, add or remove them in place like any other line. The availability function checks the date row first, then the weekday pattern. Every change writes an audit row, and staff edits send the same availability_edited_by_studio email. A standalone dated row, from time off or a date set outside a submission, wins over everything. Inside the approved month, the date row wins over the weekday rows. Date rows in a submission that is not yet approved do not count, like its weekday rows.

**Status:** settled, to build. **Extends:** Decision 18, Decision 18 (b), Decision 99. Deanna, 20 Nov 2026.

---

## 18 (c) — Staff can edit a submission (amendment, recorded 20 Nov 2026)

On the availability review page every card under Waiting for you and under Approved shows the submitted hours inline, one line per day such as 'Tue 09:00 to 20:00', under the coach's name and above the Approve and Ask for a change buttons. A manager or owner edits any line in place (day, from, to), adds a day or removes one, before or after approval; 'Save changes' appears next to Approve once something changed. An edit never touches the weekly pattern or any other month, and an approved submission stays approved. Every edit writes an audit row with the before and after rows and sends the instructor one email availability_edited_by_studio: subject '{studio_name} adjusted your {month} availability', body listing each change as a line such as 'Tue 09:00 to 20:00 is now 10:00 to 20:00', closing 'Reply to this email if this is not what we agreed.' If a removed or shortened day leaves the coach assigned to classes it no longer covers, the card warns '{First} is assigned to {n} classes in these hours. The assignments stay; reassign them from the Schedule.' and saves anyway. Staff edits are allowed after the cut-off; the cut-off binds instructors, not the studio.

**Status:** settled, to build. **Extends:** Decision 18, Decision 96. Deanna, 20 Nov 2026.

---

## 18 (b) — A month's submission is not the weekly pattern (amendment, recorded 19 Nov 2026)

Rows that belong to a month's availability submission are never read as part of the weekly pattern and never deleted by a weekly pattern save: the staff editor, its save, and the availability function all restrict pattern reads and writes to rows with no submission. A submission applies only to its own month; the current month keeps its own pattern and approved submission until it ends. The staff editor shows next month's submission in a separate read-only card. Saving the staff editor writes an audit row with the before and after ranges.

**Status:** settled, to build. **Extends:** Decision 18, Decision 46. Deanna, 19 Nov 2026.

---

## 116 — Private sessions (recorded 18 Nov 2026)

A studio can offer private sessions in its down time. Settings → Memberships & payments → Private sessions: on or off; up to three session types, each with a name, price, number of people, duration and coach pay (Reform: Private 1:1 ₱2,200 for 1, Duo ₱3,000 for 2, Trio ₱3,600 for 3, 50 minutes, coach pay ₱1,000, ₱1,400, ₱1,600); the buffer (default 10 minutes; Reform 10 minutes), the minimum lead time (default 24 hours; Reform 12 hours, so a slot freed by a flex cancellation at the cut-off is bookable), and which coaches teach privates. Members see 'Private sessions' on Book: they pick a type, a coach or any coach, and a time from the free gaps only: inside studio hours, no group class or private in the room for the duration plus the buffer either side, the coach available under their submitted availability and not on time off, at least the lead time ahead. Duo and Trio ask for the companions' names and emails; companions are invited by email to create or use an account and sign the waiver before the session, and appear on the roster. The booker pays the full price through Xendit, or with a 1:1 pack credit for a 1:1; staff can book a private for a member from the profile and record a desk payment. On payment the session is confirmed at once as a private occurrence: hidden from other members, the public timetable and the embed; capacity equal to the type; the coach assigned. The booker and companions receive private_confirmed; the coach receives private_booked. Cancel or move at least the lead time before and the payment returns as credit or the pack credit is returned; later than that the fee is kept and the coach is paid; one free reschedule inside the rule. If the studio cancels, the member chooses a full refund or a free rebook and the coach is not paid. The coach's My schedule, roster, digest (under Running) and pay page show the private with the client's first name; pay is the type's coach pay, recorded as a private pay record in the normal period. Sales shows a 'Private sessions' line with price, after VAT (12 percent inclusive), coach pay and studio keeps per session, and private packs under packs. Packs: 5 privates and 10 privates as packs (class pack plans valid for the 1:1 type only; Reform ₱10,500 and ₱20,000), no expiry unless set, redeemed at the private booking step. Every private booking, move, cancel and refund writes an audit row.

**The private occurrence.** A private is a one-off `class_occurrences` row (no series) marked both `is_private` and `hidden_from_members` true, so every member reader, the public timetable and the embed exclude it by the existing `not hidden_from_members` predicate, while staff and the assigned coach see it (the staff Schedule shows a "Private" block). `set_occurrence_visibility` refuses to unhide a private. The booker's seat and any companion seats are inserted in the same SECURITY DEFINER transaction that creates and hides the occurrence, before it is hidden, so the booker and companions see it through their own bookings (the `occ_member_own_read` policy) while no one else can; a plain `book_class` would refuse a hidden class with `class_hidden`, so the private flow never goes through it.

**Companions.** Duo and Trio reuse the guest mechanics (resolve or create the companion as a member, the member_invites claim link, the guest_passes roster row, the waiver-at-the-door gate and sign_waiver), but the companion's seat is part of the private booking, not a free comp guest pass; the free-once and one-guest-at-a-time gating of book_guest does not apply.

**Pay and the digest.** A private is already a flat pay line: compute_class_pay reads the type's coach pay (private_rate_cents, duo_rate_cents, trio_rate_cents on the rate version) and writes one `instructor_pay_records` row of type class with basis.kind the session kind, headcount ignored. Confirm-at-once sets committed_at, so the record is written and the private appears under Running in the digest and on the pay statement, held until the coach confirms. The digest Running row gains the client's first name for a private (a booking to member join the group digest does not carry).

**Sales.** dashboard_revenue already buckets a private by the occurrence's session_kind; sales_history and sales_totals gain a private arm so a "Private sessions" line shows with the price, the amount after VAT (12 percent inclusive, the BIR arithmetic), the coach pay read from the pay record, and studio keeps (price minus coach pay).

**Where:** `private_session_types` per studio (name, price, people, duration, coach pay, active); `class_occurrences.is_private`; the private builder sets is_private plus hidden in one definer transaction with the booker and companion seats; `set_occurrence_visibility` re-issued to refuse unhiding a private; `private_slots(p_studio_id, p_type_id, p_instructor_id, p_from, p_to)` member-callable returning the free gaps from availability (instructor_available_at_run), time off, room occupancy, the buffer and the lead time, inside opening hours; `private_book` through the Xendit begin and webhook branch and the pack-credit path with no session; `private_move`, `private_cancel` with the lead-time credit-return rule; the studio-cancel refund or rebook choice; staff book and desk payment; the companion invite and waiver reuse; `compute_class_pay_run` and `instructor_digest_block` re-issued from newest to carry privates and the client first name; `pay_statement` lists the private; the Sales readers (sales_history, sales_totals) gain the private arm with the VAT split, coach pay and studio keeps; the two 1:1 pack plans; the templates private_confirmed, private_booked (coach), private_moved, private_cancelled, private_studio_cancelled with platform defaults and Reform overrides in RPC voice (member sign-off "See you at the reformer!🎀 / RPC Studio", coach sign-off "Thank you! / RPC Studio", no prices typed, tokens for amounts); the Settings sections, the member Private sessions flow with the companions step and the pack purchase, the staff profile booking, the Schedule block, the roster, the instructor views, the Sales line. **Status:** settled, build in the next gate. **Reuses:** Decision 9 and 18 (availability and instructor_available_at_run), Decision 91 (hidden_from_members and set_occurrence_visibility), Decision 22 (the flat private pay line and session_kind), Decision 26 (guest companions, invite and waiver), Decision 63 (packs as class pack plans), Decision 40 (Xendit begin and webhook), Decision 88c (VAT invoice arithmetic), Decision 101 (the instructor digest), Decision 44 (studio opening hours). Off by default; no studio offers privates until it turns the section on. Deanna, 18 Nov 2026.

**Build notes (migration 20260833580000, 19 Nov 2026) — where the build differs from the wording above, and why.** (1) Companions are invited through a `member_invites` claim link (the guest invite's mechanism), with no `guest_passes` row: a `guest_passes` row would trip Decision 98's once-ever free-class index for the companion. The companion becomes a lead member; the waiver-at-the-door gate already applies to every member. (2) Coach pay is the session type's own `coach_pay_cents` (Settings), not the rate version's private/duo/trio rates, so a studio sets it once per type; `compute_class_pay_run` returns before the rate lookup for a private. (3) The occurrence name carries the client's first name ("Duo · Maria"), so the Schedule, My schedule, the roster, the pay statement and the digest's Running list all show who it is for without a per-reader change; `instructor_digest_block` therefore needed no re-issue. (4) A private pack is a `class_pack` plan flagged `private_pack` with a sentinel class-type restriction, and `book_class` skips private-pack memberships, so a holder of only a private pack books a group class as a drop-in exactly as before. (5) A Xendit private holds its seats pending until the payment lands; a failed or expired payment releases the whole session (room and coach free again), the drop-in sweep never releases one seat of a private, and a payment that succeeds after the release lands as account credit. (6) Account credit that covers the whole price books a private at once with no checkout (the free rebook after a studio cancel). (7) A coach already teaching anywhere over the session is never offered. (8) The free reschedule is once per booking for the member (staff may move it again). (9) On an on-time cancel or a studio cancel the coach is told with `instructor_class_cancelled`; a move re-sends `private_booked` with the new time.

---

## 110 — Gift cards (recorded 18 Nov 2026)

Anyone can buy a gift card for a studio from the public page {member host}/gift without an account: an amount from the studio's presets (default ₱1,000, ₱2,500, ₱5,000, editable in Settings then Memberships and payments then Gift cards) or any amount of at least ₱500, the recipient's name and email, the buyer's name and email, an optional message of up to 200 characters, and an optional delivery date up to 90 days ahead. Payment is through Xendit; nothing is issued until the payment succeeds. Each card has a unique code of the form {STUDIO}-XXXX-XXXX (letters and digits, no 0, O, 1 or I). On payment the buyer receives gift_card_receipt with the code; the recipient receives gift_card_sent with the code, the message and the buyer's name on the delivery date (at once when none is set). A code is redeemed under Account then Redeem a gift card, or on the signup page, by a member of that studio; the full amount becomes gift credit on the account, applied at checkout before any payment to plans, packs, drop-ins, merchandise and reservation fees, and a checkout whose total the credit fully covers completes without a payment page. Gift credit never expires, is not refundable or exchangeable for cash, and is not transferable once redeemed. The buyer is emailed gift_card_redeemed when the card is claimed. Staff see Settings then Gift cards (presets, on or off), a Gift cards page (code, amount, buyer, recipient, status unclaimed, claimed, used up, voided; resend, void with reason, manager up), Sales lines 'Gift cards sold' and 'Gift credit redeemed' for the period, and a member's gift credit on the profile Credits card. The studio's public timetable embed and the member site footer link to the gift page. Buying or redeeming writes an audit row.

**Surface note.** The anon surface becomes EXACTLY FOURTEEN functions plus the inbox table. `gift_card_begin` joins the list: anon-granted SECURITY DEFINER, returning only the secret ciphertext for the server action (the `xendit_checkout_context` pattern, decrypted in the server runtime under the env-only key, never in the browser), validating the amount against the studio presets and the ₱500 minimum, writing only pending rows, capped at 10 begins a minute per studio and 3 a minute per email, and never echoing any stored data back. The issue side reuses the existing anon `xendit_webhook` (its success branch gains a gift arm). `studio_by_slug` gains the gift presets and `gift_enabled` so the public page reads them with no new surface. There is no standalone anon-surface script; the FOURTEEN count is asserted in the gift-cards migration's DO block and the test suites, and `CLAUDE.md`'s canonical list names the fourteen.

**The refusal sentence has two forms.** Staff: 'Free first classes are core classes only. Pick a core class, or allow it on this flex class.'; member: 'Free first classes are core classes only. Pick a core class.' (the member cannot use the staff switch, so the member form drops the second clause).

**Where:** `gift_cards` table with RLS; `gift_card_begin` (anon, the surface note above) via a server action in the service context; `xendit_webhook` re-issued from newest with the gift branch (issue, code, two emails, delivery-date scheduling); `gift_card_redeem(p_code)` member-only writing gift credit to `member_credits` (reason `gift_credit`) with the audit row and the buyer email; `gift_card_void` manager-up; the Sales readers re-issued with the two lines; `member_bootstrap` carrying gift credit; the full-credit checkout path (Decision 103(f)) in the purchase and reservation functions re-issued from newest; four templates (gift_card_receipt, gift_card_sent, gift_card_redeemed, and the credit line in the existing checkout confirmations); the public `/gift` page, the Account redeem card, the signup code field, the Settings section, the staff Gift cards page, the Sales lines, the profile Credits line, the embed and footer links; `xendit_purchases` gains `gift_card_id` as a fourth target (XOR widened). **Status:** settled, build in the next gate. **Reuses:** Decision 40 (Xendit begin and webhook), Decision 103 (the credit store, the ₱20 floor), Decision 103(f) (full-credit checkout), Decision 49 and 88 (Sales and the Credits card), Decision 27 (the invite claim and signup), Decision 50 and 80a (templates and the frame). Deanna, 18 Nov 2026.

### Amendment (a): gift card presentation, visibility and corrections (recorded 18 Nov 2026)

Settings → Gift cards gains a gift card image upload (PNG or JPG, the brand kit resizer); gift_card_sent shows the card as an image with the amount and the code composited onto it, rendered once at issue by a Next route with next/og and stored on the card, falling back to a default card in the studio accent when no image is uploaded; the buyer's name and message sit beneath it. The recipient subject default becomes 'A gift of Pilates from {buyer_name} at {studio_name}'. The gift page offers presets and a custom amount in whole hundreds from ₱500; the card is issued at exactly that amount. A gift card's value is always the amount the buyer chose; any payment fee charged on top is recorded on the sale, never added to the card. Refunding a gift purchase voids the card when it is unredeemed and is refused when it has been redeemed. A member's Account shows a Credits card listing gift credit and reservation credit separately with their history (received, used on {purchase}, returned); Home shows 'You have {amount} gift credit' when it is above zero with a link to plans; the gift page and checkout name the credit by source. The member Plans page shows a separate section 'Give a gift card' under the plans and packs, one line and a button to the gift page prefilled with the member's name and email as the buyer, shown only when gift cards are on. Apple Pay is offered on the gift session only when the Xendit account has it enabled and verified for the host; a per-studio "Apple Pay verified" switch in Settings → Memberships & payments, off by default, passes an explicit channel list to Xendit (cards and e-wallets only) when off, so the session never offers an unverified Apple Pay. The public timetable embed links to the gift page when gift cards are on (public_schedule carries gift_enabled).

**Where:** `studio_settings.gift_card_image_path` and `gift_apple_pay_verified` (default false), registered; a Next route (runtime nodejs) using next/og ImageResponse to composite the amount and code over the uploaded or default-accent card (the member icon route pattern, no sharp), invoked after the gift payment is captured, uploaded server-side to a gift bucket, and the path stored on `gift_cards.card_image_path`; gift_card_sent re-issued to render the stored image with the buyer name and message beneath, and its subject default changed; `gift_card_begin` and the gift page validate a custom amount as whole hundreds from ₱500 and issue the card at exactly that amount, the processor fee recorded on the sale payment only; `refund_payment` and `apply_payment_refund` re-issued from newest to branch on `pay.gift_card_id`, voiding an unredeemed card (gift_card_void) and refusing a redeemed one; `member_bootstrap` splits gift credit and reservation credit by reason; the Account Credits card with the per-reason history and the Home gift line; the Plans page "Give a gift card" section with the member prefilled as buyer; `buildSessionBody` passes an explicit channel list (cards and e-wallets) when `gift_apple_pay_verified` is off; the embed gift link. **Build note (19 Nov 2026):** the card image is drawn on demand by the member host's `/giftcard/{card}/{code}/{amount}` route (next/og, cached immutably) and the path is stored on the card at issue; nothing is uploaded per card, because a server-side upload needs a write credential the anonymous webhook path does not have, and a per-card anon reader would add a fifteenth anon surface. The route reads the studio through the existing anon `studio_by_slug` and refuses a code that is not the studio's shape or an amount outside the gift rule. An image confers nothing: redemption checks the code against the database. **Status:** settled, build with Decision 116. **Reuses:** Decision 110 (gift cards, gift_card_begin, the webhook gift branch, member_credits, gift_card_void), Decision 103(e) and (g) (reservation credit, the credit-by-source wording), Decision 111 (refund_payment), Decision 88 (the Account Credits card and the member wallet), Decision 40 (the Xendit session body), Decision 60 (the brand kit resizer), the member icon next/og route pattern. Deanna, 18 Nov 2026.

---

## 103 (f) — Full credit checkout (amendment, recorded 18 Nov 2026)

When credit on the account covers the entire total of a checkout, the purchase completes at once with no payment page and a payment row of source credit; the ₱20 floor applies only when Xendit is used. A payment row of source credit is not new cash; `dashboard_revenue` and `studio_revenue_between` exclude it so gift money is counted once, at sale. The credit reader counts reservation and gift credit together, gift applied first.

**Where:** the full-credit branch in the begin functions (`xendit_begin_purchase`, `xendit_begin_product_purchase`, `xendit_begin_reservation`) re-issued from newest: when the available credit covers the total, write a `payments` row source `credit`, activate directly, and skip the Xendit session; `dashboard_revenue` and `studio_revenue_between` re-issued to exclude source `credit`; the credit reader sums reservation and gift `member_credits` and consumes gift first. **Status:** settled, build in the next gate. **Extends:** Decision 103, Decision 110. Deanna, 18 Nov 2026.

---

## 112 — Weekly campaigns by audience (recorded 17 Nov 2026)

Retention gains a Campaigns page where a manager or owner defines audiences from conditions (status, plan or no plan, free class done, class types attended and how many times, last visit, weeks since joining, credits left), gives each audience a weekly email or an ordered set that rotates, a send weekday and time, a limit (number of weekly sends, then monthly with a cap or stop) and a priority. Every week each eligible member lands in the first matching audience only and receives that audience's next email; a member who matches no audience receives nothing. Always excluded: unsubscribed, bounced, marked do not chase on the profile, or any studio email received in the last 3 days. A purchase removes a member from the no-plan audiences the same day; attending a second class type removes them from the one-format audience. The page shows a live preview of who gets each audience's email this week, and after each send who booked or bought within 7 days. Three audiences are created for a studio when campaigns are turned on, each with platform default copy: 'Free class done, no plan' (six weekly emails then monthly, capped at six monthly, Tuesday 10:00), 'Has a plan, tried one class type' (one email every two weeks until a second class type is attended or the plan ends, Thursday 10:00), 'Signed up, never booked, over 7 days' (four weekly emails, Wednesday 10:00). The email tokens add {top_class_type}, {top_class_count} and {untried_class_type}. Campaigns are off until the owner turns them on in Settings then Notifications. Audiences can be added, edited, paused or deleted without a build.

**Campaign emails are gated by marketing consent (Decision 114), not by the sequence_email preference; a member who has unsubscribed never receives one.**

**Where:** `campaign_audiences` and `campaign_sends` tables with RLS (manager-up read within the studio, writes via the definer only); a service-only audience matcher (first matching audience wins) and a weekly sweep on pg_cron per studio in studio time that queues through the existing `queue_notification` with per-audience dedupe and the 3-day quiet rule; the three starting audiences and the nine platform default templates (`convert_week_2` to `convert_week_6`, `convert_monthly`, `campaign_try_format`, `campaign_free_waiting`); `retention_email_context` re-issued with `{top_class_type}`, `{top_class_count}` and `{untried_class_type}` from `check_ins` grouped by class type; a do-not-chase switch on the profile; a Settings then Notifications switch Weekly campaigns, off by default. The Campaigns page carries the audience builder, the preview list, the schedule and the results. **Status:** settled, built in this gate. **Reuses:** Decision 50 (the campaign send path and `campaigns` composer), Decision 78 (the convert and keep queue and dedupe), Decision 114 (marketing consent), Decision 79a (the retention page). Deanna, 17 Nov 2026.

---

## 22 (d) — Phone layout for the member class surfaces (amendment, recorded 17 Nov 2026)

On the member Book rows, the free class picker, the class page header, and the Home hero and next-class cards: the accent bar sits outside the card content; the start and end time sit on their own line that grows with the text; the class name wraps to two lines and is never truncated (this explicitly covers the Home hero and the next-class cards, whose class name wraps and is never truncated); the Always runs chip drops below the name when there is no room; the coach photo is a fixed 40 px circle at the top right; every member screen is checked at 360 px with Android large text (font scale 1.3) as well as at 390 px.

**Where:** `components/member/class-card.tsx`, `components/member/free-class-list.tsx`, `components/member/class-detail-body.tsx`, and the Home heroes in `app/member/page.tsx`. **Status:** settled, built in this gate. **Extends:** Decision 22, Decision 68. Deanna, 17 Nov 2026.

---

## 21 (b) — Day tier switch (amendment, recorded 17 Nov 2026)

On the class sheet, for one occurrence only and before its cut-off, a manager or owner picks Core today or Flex today. Flex today on a core class makes that day's class take the studio's flex minimum and cut-off, cancels it at the cut-off if short, pays the coach on the flex rules for that day, and tells members already booked 'This class now runs if it reaches {min} by {cut-off}' followed by the normal flex notices. Core today on a flex class is Runs regardless of bookings. Each flip writes an audit row; every timetable, the digest and pay follow it; the Flex pending list offers both directions; after the cut-off the sheet is locked. The sheet shows the coach's core count for that day.

**set_occurrence_day_tier flipping core to flex sets flex true and minimum_bookings to the studio flex minimum for that occurrence only and queues the notice to booked members; flipping back before the cut-off restores the original values.** Core today on a flex class reuses the Runs regardless (always) path (Decision 21 amendment, `set_occurrence_always_runs`).

**Where:** `set_occurrence_day_tier(p_occurrence_id, p_tier)` manager-up with an audit row, gated scheduled and not committed and before start; the flex sweep (`evaluate_commitment`, `sweep_commitments`), the digest (`instructor_digest_block`) and pay (`compute_class_pay_run`) follow the occurrence tier via `occurrence_guarantee_run`; the day tier control on the class sheet (`block-panel.tsx`) and the Flex pending panel (`flex/panel.tsx`). **Status:** settled, built in this gate. **Extends:** Decision 21, Decision 22. Deanna, 17 Nov 2026.

---

## 30 (f) — The free class picker uses the member class card (amendment, recorded 22 Nov 2026)

While a member still has their free first class, the Book tab lists classes with the same card every other member sees: time range, the tier chip (Always runs, Needs {min} to run, Needs {n} more to run, Confirmed), class name, coach and room, duration and places left, coach photo, and one round button reading "Book for free" on every row (no asterisk). The long "Book free, your {fee} credit covers the reservation" strip leaves the list; the header line keeps explaining the reservation fee. The class page is unchanged: it keeps the credit box and the long button for a member with credit, and the reserve step for a member without. Found 22 Nov: the picker drew its own small rows and showed no chip at all on some classes. Status: settled, to build. Deanna, 22 Nov 2026.

## 30 (e) — Free class on a flex class (amendment, recorded 17 Nov 2026)

A manager or owner can allow one free first class booking on a flex class from the staff booking sheet with the switch 'Allow this free class on a flex class'. The class stays flex, the seat counts toward the minimum like any other, the member is told the class only runs if it reaches its minimum and gets the normal flex notices, and an audit row `booking.free_on_flex` is written. The reservation fee rules apply as on a core class.

**Where:** the free-on-flex switch path in `staff_book_member` with the audit row; the switch on the staff booking sheet. **Status:** settled, built in this gate. **Extends:** Decision 30, Decision 21. Deanna, 17 Nov 2026.

---

## Refusal sentences for the staff booking sheet (no decision, recorded 17 Nov 2026)

Every reason a booking function returns has a sentence; 'That could not be booked.' is never shown when a reason exists. `flex_not_allowed` has two forms: staff 'Free first classes are core classes only. Pick a core class, or allow it on this flex class.' and member 'Free first classes are core classes only. Pick a core class.' (the member cannot use the staff switch); `not_trial_class` 'This class is not open to first-timers.'; `free_seats_full` 'The free seats for this class are taken.'; `class_not_bookable` 'This class is not open for booking.'; `free_first_closed_here` 'Free first classes are closed on this class.'; `not_staffed_yet` 'No coach is assigned to this class yet.'; `class_hidden` 'This class is hidden from members.'; `peak_not_allowed` 'Their plan does not cover peak classes.'; `membership_frozen` 'Their membership is paused.'; `already_had_free` 'Their free first class has already been used.'; `already_member` 'They are already a member, so the free class does not apply.'; `not_first` 'The free class is for first-timers only.'; `missed` 'They missed their free class, so it counts as used.'; `late_cancel` 'They cancelled their free class late, so it counts as used.'; `not_enabled` 'Free first classes are off for this studio.' The convert override string maps to `not_trial_class`.

**Where:** `lib/booking-reasons.ts` (the `REASONS` map) and `app/staff/members/book-actions.ts`. **Status:** settled, built in this gate.

---

## Housekeeping (no decision, recorded 17 Nov 2026)

`template_sample_context` supplies method and reference for `payment_refunded`, and plan_link and button for `free_reservation_credited`, so the Templates preview and a test send render clean. Anon select and insert are revoked on `payment_refunds`. `member_activity` is re-issued so the reservation states render as Journey lines with the recorded wording: a returned reservation credit reads 'Credit returned', a kept one reads 'Credit kept', a staff-released hold reads 'Hold released by the studio' and a lapsed (unpaid, swept) hold reads 'Hold released, not paid'; `lib/statement.mjs` is updated to match.

**Where:** `template_sample_context`, the `payment_refunds` grants, `member_activity`, `lib/statement.mjs`. **Status:** settled, built in this gate.

---

## 111 — Refunds (recorded 17 Nov 2026)

A manager or owner can refund a succeeded payment from the member profile (the Reservation fees card and the Payments list), in full or in part, as long as any credit that payment produced is still unused; when the credit has been spent the button is replaced by the line "This fee was used as credit on {date}, so it cannot be refunded." A payment made through Xendit is refunded through Xendit to the same card or wallet: the sheet shows the amount, a reason, and Refund; the payment reads "Refund pending" until Xendit confirms, then "Refunded {amount} on {date}" with the Xendit refund id; if Xendit rejects it the sheet says so and nothing changes. A payment taken at the studio (terminal, cash, bank, GCash in person) is refunded outside the app and recorded with the method, the amount, the reference number of the refund transaction (required), the date and a note; it reads "Refunded {amount} on {date}, {method}, ref {reference}". A refund removes the matching unused credit, writes the Journey line "Fee refunded, {amount}" (or "Payment refunded"), emails the member payment_refunded with the amount, method and reference, shows on Sales as "Refunds" for the period with each refund listed, and writes an audit row payment.refunded with who, why and the reference. Instructors and the front desk cannot refund.

**Xendit refund path (read-only check, 17 Nov 2026).** An online payment (provider `xendit`) is refunded with `POST /v3/refunds` on `https://api.xendit.co` (HTTP Basic with the studio's secret key, header `api-version: 2024-11-11`). The body is `reference_id` (our new refund id), `payment_id` (the Xendit `py-` id, already stored in `payments.reference` by the success path), `reason` (one of FRAUDULENT, DUPLICATE, REQUESTED_BY_CUSTOMER, CANCELLATION, OTHERS; we send REQUESTED_BY_CUSTOMER), and an optional `amount` for a partial refund (omitted for a full one; no currency field, the original payment's currency is used). The refund can only go back to the original method. The immediate response status is PENDING, SUCCEEDED or FAILED; we record it pending and settle it from the webhook `refund.succeeded` or `refund.failed` (api_version v3), matching on `data.payment_id` (and our `data.reference_id`), reading `data.refund_id`, `data.status`, `data.amount` and `data.failure_code`. Partial refunds depend on channel support: cards support full and partial; GCash and other e-wallets support a full refund to the same wallet, and a partial refund where the channel allows it, with Xendit returning PARTIAL_REFUND_NOT_SUPPORTED otherwise, in which case the sheet says so and nothing changes. Methods with no debit instrument to return to (bank transfer, virtual account, over-the-counter, QR) are not refundable through the API; those and every desk or manual payment are studio-recorded only, with the reference number required.

**Where:** a `payment_refunds` table with RLS (manager-up read within the studio, writes via the definer only); `refund_payment(p_payment_id, p_amount_cents, p_reason, p_method, p_reference)` manager-up for both paths, the Xendit path recording a pending refund (the server action in the service context calls `POST /v3/refunds` and stores `rfd-` id and pending state) and the studio path recorded at once with the reference required, in both cases removing the matching unused credit, writing the Journey line and the audit row `payment.refunded`, and refusing a payment whose credit is already spent; the Xendit webhook re-issued from newest to settle a pending refund on `refund.succeeded` / `refund.failed`; the template `payment_refunded` with a platform default and Reform's override; `sales_history` and `sales_totals` re-issued with the Refunds line and the per-refund list; `member_reservation_fees` carrying the refunded state and the reference; the member app refund sheet on the Reservation fees card and the Payments list with the pending and refunded states, the spent-credit refusal line, and the Sales line. Instructors and the front desk are PT403. **Status:** settled, built in this gate. **Reuses:** Decision 40 (Xendit, the stored `py-` payment id), Decision 103 (the reservation fee and its credit, `member_reservation_fees`), Decision 83 (the Journey), Decision 49 and 88 (the Payments list and Sales), Decision 78e (per-email switch), Decision 80a (frame plus accent button). Deanna, 17 Nov 2026.

---

## 115 — Pay period override (recorded 16 Nov 2026)

When a pay period cannot close because classes have no check-in recorded, a manager or owner resolves each listed class with 'Ran as scheduled, pay the coach' (pay is computed as if the class ran with its bookings; bookings stay booked, neither attended nor no-show; no member email) or, only when the class has no live bookings, 'Did not run' (no pay; the held pay record is deleted; the occurrence is cancelled with the reason text 'not held' and no pay write and no member email); a class with live bookings offers only 'Ran as scheduled' and a link to the normal Cancel class, which refunds and notifies. There is also 'Resolve all as ran' to settle every listed class at once. Ran as scheduled uses confirm_class_for_pay with method manager. Each resolution writes an audit row pay.unrecorded_resolved with who and which choice; the class page and roster show 'Attendance not recorded. Resolved for pay by {name} on {date}'. The period closes once every listed class is resolved. The instructor's pay page shows the class as normal.

---

## 113 (a) — Webhook inbox is public surface (recorded 16 Nov 2026)

The resend_webhook_inbox table is part of the public surface and is listed with the anon RPCs in every surface check (THIRTEEN functions plus this one table). Inserts are capped at 600 a minute per source; rows that match no send are deleted after one day; the sweep never reads anything from a row except the provider message id and the event type. The cap is a per-minute count on the inbox (one source); unmatched rows are kept and purged after one day; the sweep selects only id, provider message id and event type.

---

## 109 — Members export (recorded 16 Nov 2026)

The staff Members page gains an Export button (owner and manager only) that downloads a CSV of every member matching the current search and filter, in the order shown. Columns: first name, last name, email, phone (E.164), status, plan, credits left or expiry, last visit, joined, free class state, marketing (yes when opted in under Decision 114, otherwise no). Under the button: 'Members marked no in the marketing column have unsubscribed or never opted in. Do not send them marketing.' The file is named {studio}-members-{date}.csv, UTF-8 with a header row, phone and dates as text so spreadsheets keep them. Each export writes an audit row members.exported with the filter and the row count.

---

## 108 — Daily money check (recorded 16 Nov 2026)

Every morning at 7:00 studio time a service job runs read-only checks on the studio's data and emails the owner one message, 'Studiior daily check for {studio}: {n} items' or 'all clear', listing each item in one line with the member and the class or payment: a reservation fee paid with no seat and no credit, a hold older than its window, a succeeded payment attached to nothing, a member with an active plan still marked lead, a live booking in a cancelled or ended class, a member double-booked in one class, a notification unsent for more than an hour, an attended booking with no signed waiver, and emails that failed in the last day with the reason. Nothing is changed by the job. The owner can turn the email off per studio in Settings → Notifications.

---

## convert_test:347 pin (test fix, no decision, 16 Nov 2026)

The morning-brief assertion (an unconverted_free line exists after generate_morning_brief) straddled the clock: the brief keeps only max_insights (default 5) by rank, and the fixture's many unstaffed near-now occurrences generate higher-rank time-sensitive insights that at some UTC hours fill the top 5 and crowd the rank-3 unconverted_free line out. Pinned by setting the fixture studio's max_insights to 50 via one insight_config row, so the always-qualifying line is never capped out and the assertion is clock-independent.

---

## 114 — Marketing consent (recorded 16 Nov 2026)

The signup form shows 'Send me studio news and offers' ticked by default; unticking it sets marketing_opt_in false. Every marketing email carries the one-tap unsubscribe link, which sets marketing_unsubscribed_at and is final until the member turns it back on under Account → Emails. A member counts as opted in for campaigns and for the members export when marketing_opt_in is true and marketing_unsubscribed_at is null. Existing members who never ticked the box and never unsubscribed are set to opted in once by migration with an audit row, since they have been receiving the studio's sequence emails with the unsubscribe link throughout.

---

## 113 — Every email gets delivered (recorded 16 Nov 2026)

The email worker never posts faster than 20 emails a second and never more than 1,000 in one run; the rest wait for the next run. A send refused with 429 or a network error is retried with backoff at 1, 5, 15, 60 and 240 minutes (five attempts) before it is marked failed with the reason; a send refused with 422 (bad address) fails at once and marks the member's email as invalid so no further email is attempted until the address is changed. The worker honours a retry-after header when Resend sends one, and a quota 429 (daily or monthly quota exceeded) is not retried; it fails with the reason and the daily check reports it. Resend delivery events are received at a webhook: delivered marks the row delivered; bounced marks the row and the member's email as bounced and stops further sends to it; complained marks the member as unsubscribed from marketing. The Retention and Members pages show an 'Email bounced' chip, and the daily check lists failures from the last day. The 61 sends dropped by the rate limit in the last 30 days are re-queued once where still relevant: day 3, day 7, last day, missed you, drifting, and book first for members who still have no booking; before class and after class are not re-sent.

---

## Coach photo on the Book rows and free class picker (no decision, 16 Nov 2026)

Coach photo (no decision): the free class picker rows and the Book tab rows at phone width gain the coach photo, a 40 px circle at the top right of the card beside the time and class name, using the existing Avatar component with the initials fallback; the Book page already fetches avatar_url, and free_first_class_list and its _run twin are re-issued to return it.

---

## 107 — Pull to refresh, and an update prompt (recorded 15 Nov 2026, POOLED, not yet built)

On the member and instructor apps, pulling down from the top of any main screen (Home, Book, My schedule, Open classes, Account, Me) reloads that screen's data with a small spinner, the native way on both phones; the page itself does not reload. When a new version of the app has been deployed, an open app shows a small bar "A new version is ready" with a button "Refresh" within a minute of the deployment; tapping it reloads once. The app never reloads on its own while a member is in checkout or mid-form.

**Where:** a pull-to-refresh gesture on the main member and instructor screens re-fetches that screen's server data (a router refresh or a re-read, with a spinner, no full page reload); a deploy-version check (the build id polled or pushed to the open app) surfaces the "A new version is ready" bar with a one-tap "Refresh" within a minute, suppressed while a checkout or a form is in progress. **Status:** pooled for the next build. Deanna, 15 Nov 2026.

---

## 105 — Members list search and polish (recorded 15 Nov 2026, POOLED, not yet built)

The staff Members list gains a search box at the top ("Search name, email or phone") that filters as you type on name, email and phone digits (any 4 or more digits match the stored E.164 number), and keeps the search, filter and sort in the page URL so refresh and Back return to the same view. Filter chips with live counts sit under the search: All, Active, Leads, Unpaid, Free class pending, Needs attention, Deleted. Needs attention collects members with an unpaid reservation fee due, a possible duplicate, or no signed waiver with a booking ahead. Each row shows the name, a status chip (Active, Lead, Unpaid, Deleted), the plan state in one line (plan name with credits left or expiry, or "No plan"), last visit as a relative day, the phone as a tap-to-call link, and small chips "Possible duplicate" and "Fee waived" where they apply. Sort by name, last visit or joined, newest first by default for joined. At phone width each row renders as a card. The list loads in one query per page with no per-row calls; paging stays as today.

**The reader (settled from STEP 0).** A new staff-only `members_list(p_studio_id, p_search, p_filter, p_sort, p_page)` (desk-up, no new anon RPC) carries every row field in one call with no N+1: everything `member_plan_overview` carries, plus the phone, a possible-duplicate flag (set-based on the IMMUTABLE `normalise_name`/`normalise_phone`: a normalised name on two or more live members, or a normalised phone on two or more), an unpaid-reservation-fee-due flag (the studio-wide form of the `sweep_free_reservation_dues` predicate, since `member_reservation_dues` is self-scoped), and a waiver-missing-with-a-future-booking flag (the `member_waiver_current` logic inlined, plus an EXISTS future booking). It returns the chip counts over the whole studio set in the same call. A broader relative-day helper (Today, Yesterday, N days ago, N weeks ago, else the date) is node-tested. A member calling it is refused PT403.

**Where:** `members_list` staff-only; the search box with URL state, the filter chips with counts, the sort control, the row and phone-width card with the status, "Possible duplicate" and "Fee waived" chips and the tap-to-call phone; the broader relative-day helper; `lib/members-list` for the filter and sort logic. **Status:** pooled for the next build. **Reuses:** Decision 49 (`member_plan_overview`, `StateChip`), Decision 98 and 102 (same-person duplicate), Decision 103 (fee due, fee waived), Decision 34 (waiver). Deanna, 15 Nov 2026.

---

## 103 — Reservation fee for the free class (recorded 13 Nov 2026)

A studio may charge a small reservation fee when a first-timer books their free class, to stop no-shows holding a seat and never turning up. The fee is not a charge for the class. Show up and it comes back as account credit; don't show up or cancel late and the studio keeps it. The fee is per studio, off by default, and touches only free first class bookings: paid bookings, plan bookings and drop-ins never carry it.

**Wording rule, used verbatim everywhere the fee appears** (the picker line, the checkout page, the confirmed email, the `free_reservation_due` email and notice, and My purchases): *"This is a reservation fee, not a charge for the class. Show up and the ₱{fee} is credited back to your account to use on class packages or merchandise. If you don't show up or cancel late, the fee is not refunded."* The picker button stays *"Book free, ₱{fee} to reserve"*.

**The setting.** `studio_settings.free_first_reservation_fee_cents`, default 0 (off), registered, at Settings → Memberships & payments → Free first class, field "Reservation fee" in pesos, helper *"Charged only when a first-timer books their free class. Comes off their next purchase when they show up. Kept if they don't."*

**The picker.** When the fee is on, the free class picker's button reads *"Book free, ₱{fee} to reserve"* and the line under the heading reads *"A ₱{fee} reservation fee holds your spot and comes off your next purchase when you show up."*

**Checkout.** Tapping the button opens the checkout page for that class with the class card, the wording rule above, the payee notice, and "Continue to pay". The seat is held as `pending_payment` for the drop-in payment window (`dropin_payment_window_minutes`). Xendit (card or GCash) opens as today. On return the member lands on the class page, which shows one of three states: *"You're in. {class_name}, {day} at {time}. Your ₱{fee} reservation fee comes off your next purchase when you show up."* once the webhook has confirmed; *"Finishing your payment..."* with a refresh while it is pending; *"Your spot wasn't held. Book again."* when the window passed unpaid. The booking confirmed email goes out only after payment, with the reservation sentence added. If the member abandons Xendit, the hold expires through the existing `sweep_unpaid_dropins` and the seat frees; nothing is charged.

**How the seat completes on payment.** `payments.kind` is a new column; a reservation fee payment carries `kind = 'reservation_fee'` and the held `booking_id`. The `xendit_purchases` target check widens from exactly one of {plan_id, product_order_id} to exactly one of {plan_id, product_order_id, booking_id}, and `xendit_activate_success_internal` gains a reservation branch: on success it calls the split `book_first_free_run` to complete the held `pending_payment` seat into the comp free first seat (flip to `comp`, write the once-ever `guest_passes` row, confirm provisional seats) and writes the `reservation_fee` payment. An abandoned hold is swept by the existing `sweep_unpaid_dropins` with no new sweep.

**After the class.** Checked in: a cash credit of the fee amount is written to the member's account with reason `reservation_credit`, shown in My purchases as *"₱{fee} reservation credit. Use it on your next purchase."* No-show or late cancel: the fee is kept, no credit, and the class page and the existing no-show or late-cancel email say *"Your ₱{fee} reservation fee was kept."* On-time cancel: the credit is written at once with the same wording, so a rebook of the free class or any purchase can use it. Unused credit does not expire. (Credit-ledger today is class credits only, with no cash value, so this cash-value `reservation_credit` is a new store keyed on the member with a used/unused state.)

**The credit applies automatically at the next checkout.** It applies at the next plan or pack checkout AND at merchandise (product order) checkout, whichever comes first, with the line *"₱{fee} reservation credit applied"* on the checkout and on the receipt, the price shown with it deducted. Partial use is allowed: the remainder stays on the account and does not expire. It is applied once and not twice.

**Deviation: the credit is applied up to the purchase total minus ₱20, so every purchase still goes through Xendit.** A reservation credit never reduces an online payment below the processor minimum (₱20), so there is always a positive amount to pay and no zero-amount Xendit session. When the credit is larger than it could apply, the checkout shows *"₱{applied} reservation credit applied. ₱{remaining} stays on your account."* and the remaining credit stays for a later purchase. A later decision will allow a purchase that is fully covered by credit to complete with no Xendit step.

**Staff.** The payment shows in the member's Payments panel as "Reservation fee" and can be refunded there like any payment; refunding removes any unused credit from it. The Members chip and the Journey show *"Reservation credit ₱{fee}"* while unused. The roster row shows *"Reserved ₱{fee}"* on a free seat that paid. Invoices and receipts cover the fee like any payment.

**Existing free bookings.** Free bookings made before the setting is turned on are untouched unless the studio sets a second setting: Settings → Memberships & payments → Free first class → "Reservation fee applies to classes from", a date, default empty (= new bookings only), editable any time. When set, every free booking already made for a class on or after that date that was booked before the fee was on gets one email `free_reservation_due` (subject *"A ₱{fee} reservation fee now holds your free class on {day}"*; body: the class card, *"From {from_date} a ₱{fee} reservation fee holds free class bookings."*, the wording rule above, then *"Pay it by {deadline} to keep your spot, or cancel if you'd rather not. If we don't hear from you by then, we'll release the spot and your free class stays yours to rebook."*; buttons "Pay ₱{fee} to keep my spot" and "Cancel my booking") and the same notice on Home and the class page with the same two buttons. The deadline is the booking's cancellation cut-off (`cancellation_cutoff_minutes` before the class). Paying follows the checkout flow and the booking then shows *"Reserved ₱{fee}"*. Not paying by the deadline: a sweep step cancels the booking through the on-time path (the free class stays available to the member) and one email `free_reservation_released` goes out (*"We released your spot in {class_name} on {day}. Your free class is still yours. Book again when you're ready."*); the instructor's digest counts it as a cancelled seat like any other. Cancelling from the notice is the normal on-time cancel. Each booking is asked once (dedupe `free_reservation_due:{booking}`). Bookings whose cut-off has already passed when the date is set are left as they are.

**Where:** `studio_settings.free_first_reservation_fee_cents` and the applies-from date, registered; `payments.kind`; the new cash-value `reservation_credit` store; the `xendit_purchases` target check widened to include `booking_id`, with a reservation branch in `xendit_activate_success_internal` calling the split `book_first_free_run`; the credit application in the plan, pack and merchandise checkout totals; the check-in / no_show / late_cancel / on-time cancel hooks; `member_wallet`, `member_plan_overview` and the roster reader re-issued from newest; the two new templates (`free_reservation_due`, `free_reservation_released`) and the kept-fee sentence added to the no-show and late-cancel templates and the reservation sentence to the confirmed email; the sweep step for unpaid dues past the deadline; the member app (picker button and line, checkout line, the three class page return states, My purchases line, price lines, the Home/class-page due notice); the staff Payments panel label and refund, the roster chip; the Settings UI fields. **Status:** settled. **Reuses:** Decision 30 (free first class), Decision 30d (no_show/late_cancel use the free class), Decision 40 (Xendit checkout), Decision 67b (payee notice), Decision 73c (desk pay), Decision 88 (checkout page and My purchases), Decision 101 (instructor daily digest counts the released seat). Off by default; no studio is affected until it sets a fee. Deanna, 13 Nov 2026.

### Amendment (a): waive the fee for a member, show the credit on checkout (recorded 13 Nov 2026)

A manager or owner can waive the reservation fee for one member from the profile: a switch "No reservation fee" with an optional note, audited. While it is on, that member's free class books straight away as before the fee, the picker button reads "Book free" with no fee line, any open `free_reservation_due` for them is withdrawn (the booking stays, the notice disappears, no email), and nothing is charged. Switching it off returns the member to the normal rule for new bookings only. Settings → Memberships & payments → Free first class shows "Members with the fee waived: {n}" linking to a filtered Members list. The Members chip reads "Fee waived". The plan, pack and merchandise checkout pages show "₱{applied} reservation credit applied." and, when credit remains, "₱{remaining} stays on your account." above the total, and the receipt carries the applied line.

**Where:** `members.reservation_fee_waived_at` / `_by` / `_note`; `staff_set_reservation_fee_waiver(p_member_id, p_on, p_note)` manager-up with an audit row; the fee gate (`reserve_free_first` / the picker read) and the due sweep (`sweep_free_reservation_dues`) re-issued from newest to honour the waiver (a waived member books free directly, and an open due is withdrawn when the waiver is set); `member_bootstrap` carries `fee_waived` so the picker button and line drop the fee; `member_plan_overview` carries the "Fee waived" chip; the profile switch, the Members list filter and chip, the Settings count link; the credit lines ("₱{applied} reservation credit applied." and, when credit remains, "₱{remaining} stays on your account.") on the plan, pack and merchandise checkout pages and the receipt. **Status:** settled. **Reuses:** Decision 103 (the fee, the `reservation_credit` store, the ₱20 floor and `credit_applied_cents` already computed in the begin functions), Decision 49 (the Members chip and filter), Decision 88 (the checkout pages and receipt). Off by default; a member is only waived when a manager turns the switch on. Deanna, 13 Nov 2026.

**Email fixes (recorded as notes, built with the amendment):** `instructor_closure_notice`'s `{class_list}` renders one class per line as a class card in HTML (today the lines collapse into one paragraph). `template_sample_context` carries the closure sample tokens (`{from}`, `{to}`, `{resume_date}`, `{notice}`) so the Templates preview fills them. The instructor digest's table tokens (`{going_ahead_table}`, `{cancelled_table}`) and the flex rescue `{class_list_core}` card token are available to overrides. The digest table heading reads "Running" instead of "Going ahead". The plain-text body of `free_booking_confirmed` gets a space before `{reservation_line}` so the reservation sentence does not abut the prior one.

**Note, 19 Nov 2026 (wiring gap):** Found on Roselyn Ko: the Book list, the class page and the reserve page did not read the member's waiver (feeWaived was set in lib/member.ts and read nowhere), so a waived member was sent to Continue to pay and refused with fee_waived, which had no sentence. Rule restated: a member whose fee is waived books their free class through the ordinary free path and never sees the reserve page or a fee line; the server refuses to start a reservation payment for a waived member, and for a seat that is already booked unless it has an open reservation due.

### Amendment (b): the credit-back email (recorded 15 Nov 2026, POOLED — not yet built)

When a reservation credit is written after a check-in, one email `free_reservation_credited` goes to the member. Subject: "Your ₱{fee} is back on your account". Body: "Thanks for coming to {class_name} today. Your ₱{fee} reservation fee is now credit on your account. It comes off your next class package or merchandise automatically." with a button "See plans" to the plans page. On the per-email switch (Decision 78e). Platform default only; Reform's override is Deanna's to write.

**Where:** the `write_reservation_credit` path (where the credit row is written after an attended check-in, Decision 103) queues `free_reservation_credited` once per credit; the new platform template (`free_reservation_credited`, 80a frame, the "See plans" accent button to the member `/account/plan`); `lib/templates.mjs` lists the key under the Free first class group (audience Members, feature `free_first`); `template_sample_context` extended for the preview. **Suite test:** a check-in on a reserved free seat writes the credit and queues exactly one `free_reservation_credited`; a no-show writes no credit and queues none. **Status:** pooled for the next build. **Reuses:** Decision 103 (the credit on check-in, `write_reservation_credit`, `tg_reservation_credit`), Decision 78e (per-email switch), Decision 80a (frame + accent button). Deanna, 15 Nov 2026.

### Note (recorded 14 Nov 2026) — the checkout Total shows the net

On every checkout the Total shows the amount the member will actually pay after the reservation credit, with the gross price and the credit line above it. Today the Total line on the plan, pack and merchandise checkout pages shows the gross price while the applied/remaining lines sit above it; the Total becomes `price minus applied`, so the member reads what they pay. The ₱20 floor is unchanged: a credit never reduces the net below the processor minimum, so the net is `max(price minus applied, floor)` exactly as the begin functions compute. **Status:** settled. Deanna, 14 Nov 2026.

### Amendment (c): an unpaid hold never looks booked (recorded 15 Nov 2026, pooled, not yet built)

A reservation hold (a pending_payment comp seat created when a member starts paying the reservation fee) is never shown as booked. On the member Book row, the class page and Home it reads "Payment pending" with the minutes left on the hold, a button "Finish paying" that reopens the payment page, and a plain link "Cancel" that releases the hold at once. Tapping Book again on that class shows "Finish paying for this class first, or cancel the hold." instead of "You are already on the list for that class." A hold never appears in History, the roster, the instructor digest or the booked counts members see, and sends no email. When the hold is released by the sweep the row returns to Book with no notice. An existing free booking that owes the fee (Decision 103(d) pay-to-keep) reads "Booked, {fee} due by {deadline} to keep your spot" with a button "Pay" on the row itself, in addition to the due card, and the flex line "we'll confirm by" follows it on the next line. The squashed layout of a booked row on the Book tab at phone width is fixed: time, name, status and the flex line each keep their own line. On the free class picker ("Book your free class") and on any Book row where the action label is longer than one word, the action button sits below the text on its own full-width line, never beside it; the class name, coach and studio never truncate, and the time stays on one line. The fee in buttons and notices is written without trailing decimals when it is a whole amount (₱500, not ₱500.00). Stale pending xendit_purchases rows whose booking is cancelled are expired by the sweep that cancels the hold, not by the daily reconcile.

**Where:** `member_pending_bookings` re-issued from newest to return the booking status and `hold_until` so the app can tell a hold from a booking (no new anon RPC); `sweep_unpaid_dropins` re-issued from newest to expire the matching pending `xendit_purchases` row when it cancels a hold; the Book row, class page and Home render the hold state ("Payment pending", minutes left, "Finish paying", "Cancel", where Cancel calls the existing cancel path for a pending_payment booking), the pay-to-keep row line with "Pay", and the re-tap message; the booked-row layout fix (time, name, status and flex line each on their own line at phone width); the picker and Book-row layout change at phone width (the action button below the text on its own full-width line when the label is more than one word, no truncation of class name, coach or studio, the time on one line); a money formatter that drops `.00` for whole amounts, used by the picker, the reservation notice and the `free_reservation` templates. **Node tests:** the hold label and minutes-left; the money formatter (500 → ₱500, 1050 → ₱1,050, 499.5 → ₱499.50). **Suite:** a hold shows as pending not booked in `member_pending_bookings`, is absent from the digest and roster counts; the Book re-tap refusal text; cancel releases the hold and frees the seat; the sweep cancels the hold and expires the `xendit_purchases` row; the pay-to-keep row stays booked with the fee due. **Status:** pooled for the next build. **Reuses:** Decision 103 (the reservation hold, `reserve_free_first`, `sweep_unpaid_dropins`, the daily reconcile), Decision 103(d) (pay-to-keep), Decision 21 (the flex "we'll confirm by" line), Decision 55 (the free class picker), Decision 68 (one button per class, four states). Deanna, 15 Nov 2026.

### Amendment (e): a paid fee always lands (recorded 15 Nov 2026, pooled, not yet built)

A reservation hold lasts as long as the Xendit payment it belongs to: xendit_begin_reservation sets the invoice to expire 30 minutes after it is created and the hold's hold_until to the same moment; the sweep releases a hold only after its hold_until, or at once when Xendit reports the invoice expired or failed. The member sees the minutes left from hold_until. When a reservation payment succeeds and the hold has already been released: if a seat is still free the booking is restored as booked and confirmed as normal; if the class is full or past, the fee becomes reservation credit at once with the email 'Your seat was gone before the payment arrived, so the fee is credit on your account. Book another class and it is used for that.' A paid reservation fee carries over: when a member holds reservation credit of at least the fee (from an on-time cancel, a lost seat, or a refund) and books a free class that needs the fee, the credit is applied and no payment page is shown; the row reads 'Book free, your ₱{fee} credit covers the reservation' and the confirmation says the credit was used. Reservation fees are visible as money: the staff Sales (revenue) page shows them as their own line 'Reservation fees' with the count and total for the period, and each fee listed under payments with the member and the class it held. The member profile gains a card 'Reservation fee' with one row per fee: the date paid, the class it held, and its state now: held for {class}, credited back on {date}, kept (no-show or late cancel) for {class}, used as credit for {class or purchase} on {date}, or refunded. The Credits card shows reservation credit separately from class credits with the fee it came from. The member Journey on the staff profile never shows a hold as Booked; the fee flow has its own lines: 'Payment pending' when the hold starts, 'Hold released, not paid' when it lapses, 'Reservation fee paid, {fee}' when the payment lands (the Booked line follows), 'Seat restored after payment' when a released hold is re-booked, 'Fee credited back, {fee}' on check-in or an on-time cancel or a lost seat, 'Fee kept, {fee}' on a no-show or late cancel, and 'Credit used for a reservation' when credit covers a new booking. Existing hold-derived Journey lines are relabelled once. When a reservation payment restores a released hold, the restored seat follows the normal free-first rules (provisional until the class reaches the confirm-at count), exactly as a timely payment would.

**Status:** pooled for the next build (Decision 103(e)). **Reuses:** Decision 103 (the reservation fee, reserve_free_first, the hold, write_reservation_credit, member_credits, the daily reconcile), Decision 103(c) (the hold never looks booked, member_pending_bookings, sweep_unpaid_dropins), Decision 103(d) (pay-to-keep), Decision 30 (grouped free first, the confirm-at count), Decision 88 (the member wallet and Sales readers), Decision 83 (the member Journey). Deanna, 15 Nov 2026.

### Amendment (g): credit returned on an on-time cancel (recorded 17 Nov 2026)

When a free booking covered by reservation credit is cancelled at least 12 hours before class, the credit is returned in full at the moment of cancellation, exactly as a paid fee is. A late cancel or a no-show of a credit-covered booking keeps the credit, exactly as a paid fee is kept. The member is emailed `free_reservation_returned`: "Your ₱{fee} is back on your account. Book your free class and it covers the reservation." with a Book button; a late cancel or no-show sends the existing kept-fee wording. The Journey shows "Credit returned, ₱{fee}" or "Credit kept, ₱{fee}".

**Where:** `cancel_booking` and the credit trigger (`tg_reservation_credit` / `write_reservation_credit`) re-issued from newest so an on-time cancel of a covered booking returns the consumed credit (the gate today requires a reservation-fee payment, which a covered booking has none, so the credit was silently lost); the new template `free_reservation_returned` with a platform default and Reform's override; the kept-fee wording reused on a late cancel or no-show; the Journey lines. **Status:** settled, built in this hotfix. **Reuses:** Decision 103 (the fee, `write_reservation_credit`, `member_credits`), Decision 103(e) (credit covers a free class), Decision 83 (the Journey), Decision 78e (per-email switch), Decision 80a (frame plus accent button). Deanna, 17 Nov 2026.

### Amendment (h): a covered booking is paid (recorded 17 Nov 2026)

A booking covered by reservation credit carries a covered marker from the moment it is made. It is never reported as owing the fee: no due card on Home, no `free_reservation_due` email, never released by the cut-off sweep, and the pay-to-keep line never shows for it. The confirmation email says the credit was used. The profile Reservation fees card and the member's own Account show the credit's current state and follow it to the booking it covers now: "Covering {class} on {date}", with the history under it. The daily check lists any covered booking reported as due.

**Timing table** (recorded under 103(h)):

| Situation | Result |
|---|---|
| Paid on time | Booked, fee held |
| On-time cancel of a paid booking | Credit returned, email |
| Late cancel or no-show of a paid booking | Fee kept, email |
| Credit-covered booking | Booked, never due |
| On-time cancel of a covered booking | Credit returned, email |
| Late cancel or no-show of a covered booking | Credit kept, email |
| Credit used at a plan, pack or merch checkout | Credit used, confirmation line |
| Refund | Credit removed, email |

A reservation seat clears its `hold_until` and `hold_reason` the moment it is confirmed, whether by a paid fee or by credit; the daily check's stale-hold item looks only at `pending_payment` holds. The four paid seats carrying stale hold fields on 17 Nov are cleared by the migration.

**Where:** a `bookings` covered marker column written by `reserve_free_first`'s credit path and backfilled from the `reservation.credit_used` audit rows; `member_reservation_dues`, `sweep_free_reservation_dues` and `member_reservation_fees` re-issued from newest to treat a covered booking as paid (follow the credit to the booking it covers now rather than looking for a payment); `member_pending_bookings` and `member_activity` carry the covered marker so the pending lines and the Journey render it; the stale-hold clear in `book_first_free_run` and the restore path plus a one-time backfill of the four paid seats; the daily check gains a line for any covered booking reported as due; the app suppresses the Home due card and the pay-to-keep line for a covered booking and the Account and profile Reservation fees cards follow the credit with its history. **Status:** settled, built in this hotfix. **Reuses:** Decision 103 (the fee, the credit store, the owing readers), Decision 103(c) (member_pending_bookings, the pay-to-keep line), Decision 103(e) (credit covers a free class, the Reservation fees card, the Journey lines), Decision 108 (the daily check). Deanna, 17 Nov 2026.

---

## 102 — One name stays one name, one phone one account (recorded 14 Nov 2026)

When only one name is given anywhere a person is created or claims an account, it is the first name and the last name is left empty. Nothing copies the first name into the last name. Every display of a full name uses the first name alone when the last name is empty. The Decision 98 same-person test treats an empty last name as matching on first name plus phone only, never on first name alone. Existing members whose first and last name are identical are corrected once by the migration: the last name is cleared and an audit row is written. A phone number belongs to one member per studio. The member's required phone sheet and Account → Your details refuse a number already on another account: *"This number is already on another account ({masked email}). Sign in to that account instead, or message the studio."* with a "Message the studio" button, and the sheet stays until a different number is saved. Staff setting a phone get the same refusal with a link "Open {name}'s profile" and the Merge action. Existing pairs that already share a phone are not changed; they keep the Possible duplicate chip.

**The split rule, settled from STEP 0.** The two self-signup claim functions (`claim_member_account`, `claim_member_by_email`) and `add_walk_in` copy the first name into the last name today when one word is given (the `substring(from position(' ')+1)` trick returns the whole string; `add_walk_in` does `if v_last = '' then v_last := v_first`). They are re-issued to leave the last name empty. `book_guest` and `import_commit` stop writing the `—` placeholder for an empty last name and leave it empty. The staff new-member form no longer requires a last name. Instructor invite and claim use a single `display_name` and are untouched.

**Phone uniqueness is a check in the two phone writers, no index now.** `updateProfile` (the member required-phone sheet and Account → Your details) and `staff_set_member_phone` refuse a number already held by another live member of the same studio with reason `phone_taken`, before writing; the member path surfaces the sentence above with the "Message the studio" button, the staff path surfaces it with the "Open {name}'s profile" link and the Merge action. Two live members on hosted Reform already share a phone (both the founder's own test accounts); they are left as they are and keep the Possible duplicate chip. A later migration may add a partial unique index on `(studio_id, phone)` for live members once those test rows are gone.

**The one-time correction.** The migration clears the last name of every live member whose first and last name are identical (50 on hosted Reform, all `self_signup`, e.g. "Adeline Adeline") and writes one audit row per correction. `same_person_match` is re-issued so an empty last name matches on first name plus phone only, never on first name alone. `member_bootstrap` carries `free_first_core_only` (for the Decision 30 picker, below), added in the same migration.

**Where:** `claim_member_account`, `claim_member_by_email`, `add_walk_in`, `book_guest`, `import_commit`, `same_person_match` re-issued; the member one-time name correction with audit; the phone writers (`updateProfile` path and `staff_set_member_phone`) given the `phone_taken` check; a `fullName` helper used everywhere a full name is displayed (first alone when the last is empty); the member phone sheet, Account → Your details and the two staff refusals with their buttons; the staff new-member form (last name optional); `member_bootstrap` carries `free_first_core_only`. **Status:** settled. **Extends:** Decision 94 (required phone), Decision 98 (same-person test). **Reuses:** `lib/phone.mjs`, the Decision 97 merge flow (the staff refusal's Merge action), the Possible-duplicate chip. Deanna, 14 Nov 2026.

---

## 30 — The free class picker lists core classes only when the limit is on (amendment, recorded 14 Nov 2026)

When the studio limits the free first class to core classes, the member's free class picker lists core classes only; flex classes do not appear in that mode, and the day strip shows dots only for days with a core class. The heading reads "Book your free class" and the line under it reads "These classes always run. Pick one." (with the reservation sentence after it when the fee is on). "See the full timetable" stays under the list as "See all classes". When the limit is off the picker lists every class with the same heading and the line "Pick one." No em dashes on the page.

**Settled from STEP 0.** `free_first_eligible_classes_run` already honours `studio_settings.free_first_core_only` (it requires the configured tier `= 'core'` when on), so the eligible-classes reader is **not** re-issued and the day-strip dots are already core-only by construction. `member_bootstrap` carries `free_first_core_only` (added in the Decision 102 migration) so the picker chooses its line. The heading changes from the em-dashed "Choose your free class — open to first-timers" to "Book your free class"; the link "See the full timetable" becomes "See all classes".

**Where:** the member picker component (heading, the core-only vs plain sub-line, the "See all classes" link, no em dashes); `member_bootstrap`/settings carry `free_first_core_only`. **Status:** settled. **Reuses:** Decision 30 (free first class), Decision 30b (`free_first_core_only`), Decision 55 (the day-strip picker), Decision 103 (the reservation sentence after the sub-line when the fee is on). Deanna, 14 Nov 2026.

---

## 101 — Instructor daily digest (recorded 13 Nov 2026)

Instructors stop getting a separate "your class is confirmed" and a separate "your class was cancelled" for every class decided at the day's flex cut-off. Instead, one digest per instructor per day, sent at the cut-off once the decisions are made, listing what is going ahead and what was cancelled for want of bookings. Plus a polish pass on every instructor template. Two parts: (a) the digest, (b) the 80a polish.

**(a) The digest.** At each day's flex cut-off, after the decisions are made, every instructor with at least one class decided that day gets one email `instructor_daily_digest`. Subject: `"Your classes for {day}: {n_running} going ahead, {n_cancelled} cancelled"`. Body: a line `"Here's how {day} looks."`, then a table "Going ahead" with columns Time, Class, Booked (as `"4 of 6"`), then a table "Cancelled, not enough bookings" with columns Time, Class, Booked (as `"1 of 3 needed"`). An empty table is replaced by one line (`"Nothing cancelled."` / `"No classes going ahead."`). Then the pay line already used today, and a "See my schedule" accent button. Times in the studio clock. The tables render as real HTML tables inside the 80a frame and as aligned text in the plain body. Dedupe key `instructor_digest:{instructor}:{date}`, so one digest per instructor per day and a second sweep is a no-op. On the per-email switch (Decision 78e), on by default like the sends it replaces.

**What it replaces, and what still fires per class.** `core_committed` no longer sends to instructors, and `flex_going_ahead` (the flex-tier twin of `core_committed`: the per-class "going ahead" email to the instructor when a flex class reaches its minimum at the early latch) is replaced by the digest for the same reason, so a flex studio is not told twice. `instructor_class_cancelled` no longer sends when the cause is "not enough bookings". `instructor_class_cancelled` still sends immediately for a studio reason, an instructor reason, or something beyond anyone's control, and gains the class time in its wording. `core_committed` is removed from the Templates page (it no longer sends to anyone); the template row stays in the database, unused. Members keep their own per-booking emails unchanged. The digest never touches member mail.

**(b) The polish.** Every instructor template gets the 80a class card per class and a "See my schedule" accent button, and names the class with its time: `"{class_name} on {day} at {time}"`, plus the room when the studio has more than one room. No em dashes. The three roster and closure templates (`month_roster`, `month_roster_plain`, `instructor_closure_notice`) already carry their own action link and class list, so they are left for Deanna's overrides rather than re-dressed in this build. Platform defaults are corrected in this build; Reform's own overrides are rewritten by Deanna from drafts, so the build does not write tenant override text.

**Where:** the flex decision sweep (where the day's cut-off decisions are made, Decision 21), re-issued to queue one `instructor_daily_digest` per instructor per day and to skip the two replaced sends for the not-enough-bookings cause; the instructor template family and its platform defaults, re-dressed with the 80a card and the button and given the `{time}` and `{room}` tokens they lack; `render_email` for HTML table support if needed; `template_sample_context` extended; the Templates page row. **Status:** settled. **Reuses:** Decision 21 (flex cut-off and its decision sweep), Decision 39 (instructor class reminders, left as they are), Decision 78e (per-email switch, on by default), Decision 80a (frame, cards, accent button). Deanna, 13 Nov 2026.

---

## 100 — Staff book for a member, and edit contact details (recorded 12 Nov 2026)

Staff can book a class on a member's behalf, and can edit a member's phone and emergency contact. Both reuse what already exists rather than inventing a parallel booking engine or a parallel phone rule.

**Where.** The roster gains "Book a member" (search by name or email). The member profile gains "Book a class" (a class picker: the next 14 days of scheduled, visible classes with spots). Both open the same sheet.

**The sheet.** It shows the class, then "Pay with" as a dropdown listing only what applies to this member and this class: each active plan or pass that covers it ("Intro Offer, 3 of 3 credits, valid to 27 Nov"; an unlimited membership as "Founding Member Unlimited"); "Free first class" when the member is eligible, or, when not eligible, "Free first class (override)" for manager-up only; "Drop-in, paid at the studio"; "Drop-in, pay later" only when the member's unpaid cap allows it; "Complimentary" for manager-up. The first covering plan is preselected. An optional note.

**Booking goes through the member's own rules.** Capacity, cut-off, hidden, desk pay blocked, duplicate, and waitlist when full (with the member's consent box ticked) all apply exactly as they do for the member's own booking. `staff_book_member` never re-implements the plan pick: it calls the existing paths. A plan or pass spends a credit exactly as a self-booking does, through `book_class`. When staff pick a specific plan or pass in the dropdown, that choice is honoured: `book_class_run` gains an optional `p_membership_id` that pins the candidate, and if that plan does not cover the class it is refused with `plan_not_covering`; the member's own calls leave `p_membership_id` null, so nothing changes for them. "Drop-in, paid at the studio" records the desk payment the way `record_desk_dropin_paid` does today. "Free first class" uses `book_first_free`, and the override uses `convert_booking_to_free_first`. "Complimentary" books a comp seat with reason `staff_comp`. The member gets the normal booking confirmed email.

**Refusals and the trail.** A refusal shows the member-facing sentence from `lib/booking-reasons.ts` with the member's name in front ("Maxine: Booking has closed for that class."). One audit row, and a Journey row "Booked by {staff first name} with {source}".

**Roles.** Desk-up can book with a plan, a free first class when the member is eligible, and drop-ins. Manager-up can also override free first and give complimentary.

**Contact details.** Desk-up staff can edit a member's phone and emergency contact on the profile, with the same validation as the member's own sheet (Decision 94: a PH mobile stored as E.164, shown as +63 9XX XXX XXXX, the error "That doesn't look like a mobile number."). `staff_set_member_phone` only normalises and writes, because the Decision 98 same-person check is already a trigger on any phone change (`members_phone_recheck`), so it runs exactly as a member's own save does. Name and email edits stay as they are today. One audit row "Phone changed by {staff first name}".

**Where:** Business Rules §2 (booking) and §5 (member records); Permissions §5 and §6; migrations 002/028/319 (`book_class`), 081a (`add_walk_in`, `record_desk_dropin_paid`, `sell_plan_at_desk`), 158/163 (`book_first_free`), 295/370 (`convert_booking_to_free_first`), 336 (Decision 94 phone), 341 (Decision 98 phone recheck trigger). **Status:** settled. **Extends:** Decision 15 (lead booking), Decision 30 (free first class), Decision 73 (desk pay, unpaid cap), Decision 94 (phone), Decision 98 (same-person recheck). **Reuses:** `book_class`, `book_first_free`, `convert_booking_to_free_first`, `record_desk_dropin_paid`, the `members_phone_recheck` trigger, `lib/phone.mjs`, `lib/booking-reasons.ts`. Deanna, 12 Nov 2026.

**Amendment (b): late add from the roster (recorded 15 Nov 2026).** From a class roster, after the class has started and until it ends, a front desk, manager or owner can add any member, and the instructor teaching that class can add a member to that class only. The same picker as Decision 100 chooses which credit or free class to use. The seat is created booked and marked attended at once with check-in method staff (or instructor). If the member's free class needs the reservation fee: staff see a switch "Waive the reservation fee" (on by default for a late add) with the helper "They are already in the room. Off means the fee is due by the end of today."; an instructor sees no switch and the fee is due by the end of the studio day, with the line "The reservation fee is due by the end of today. The studio can waive it." In both cases a fee that is due queues `free_reservation_due` with the end of the studio day as the deadline, and an unpaid fee at that deadline is handled as a kept fee, not a released seat, since the class was attended. The member receives the normal confirmation. One audit row `booking.late_add` with who added and the reason. After the class ends the roster offers no add; the refusal reads "That class has already ended." Members cannot late add.

**Implementation.** Built on `staff_book_member` and `book_class` (the `class_in_past` guard becomes `class_ended`, checked against `ends_at`, for a desk-up or the class's own instructor; members keep the `starts_at` guard), on the instructor roster's existing Add walk-in (Decision 81a), which gains the Decision 100 member picker and the end-of-day due line, and on `record_check_in` for the attended mark.

**Test pins (no decision).** Three pre-existing date-fragile fixtures anchored to a fixed studio-local day: `series_test` BYDAY Mon/Thu materialise fixture, `flex_rescue` 2-day gate, and `platform_billing` sweep-warning window. The `platform_billing` anchor is chosen to keep the complimentary studio unambiguously past grace and never at day 14 noon, so it does not trip the premature lock that would break the "front desk can resolve during grace" positive control.

## 100(a) — Staff see studio time

Every time shown to staff in the booking sheet (the Book a class picker, the confirmation sheet, and any refusal sentence that quotes a time) is the studio's local time in the studio's clock format (12h at Reform), never the viewer's browser zone or locale. It uses the same formatter as the roster and the Schedule. Found 21 Nov 2026: a 10:00 class read "Sun, Nov 22, 02:00 AM" to a viewer in another zone. **Status:** settled, to build. Deanna, 21 Nov 2026.

---

## 99 — Instructors block off dates (recorded 12 Nov 2026)

References Decision 18 for availability and its per-date exceptions (`instructor_availability.exception_date`, `set_availability_exception()`, migration 053). This adds one action and changes nothing in Decision 18: it reuses the exception mechanism rather than inventing a second kind of time off.

**The instructor blocks a date or a range.** From their app, My schedule gains "Time off": pick a start and end date, an optional reason, "Save". It writes one unavailable exception per day in the range through the existing exception mechanism, with the reason stored as the note on each day. An instructor can block dates; they cannot touch the studio's exceptions on any other coach, and the block and unblock functions resolve the caller from auth and act only on their own rows.

**Rules.**
- A date in the past is refused.
- A date that already has the instructor assigned to a scheduled class is allowed, not refused. The sheet warns before saving, "You're down to teach {n} classes in these dates. The studio will need to cover them.", and on save the studio gets one email, template `instructor_time_off`, subject "{instructor_name} is off {range}", listing those classes with a link to each roster. One email per save, to the studio owner login via `queue_shift_notice`.
- A block inside the published month is allowed up to the shift cut-off the studio already uses for swaps. Past that cut-off the instructor asks for cover on the class instead, exactly as Decision 18 already provides.

**The instructor's own list.** Time off shows under My schedule as a list of ranges with the reason and a "Remove" per range. Removing clears those days' exceptions. Past days cannot be removed: a block that has already happened is history, like a past booking.

**Staff.** The coach's Availability page shows the same ranges, read-only, with the reason. Staff clear them exactly as they clear any exception today (manager-up write, Decision 18). Blocking an instructor's dates reassigns nothing: the class stays assigned to them until the studio covers it, which is the unstaffed and cover flow Decision 18 already runs, and the email is what tells the studio there is cover to arrange.

**Note (12 Nov 2026):** the `instructor_time_off` email's text class list bullets each line with "· " (the HTML list already bullets through `<li>`). The bullets are built by `instructor_block_dates` into the `{class_list}` token, not the template default, so the function was re-issued from its newest definition (migration 342) with the leading "· "; the template default carries only the token and was re-asserted byte-identical (migration 343, `20260833390000`).

**Note (12 Nov 2026):** Time off lives under Me, below My availability. The Time off card and list move from My schedule to the Me tab, directly under the My availability card, heading "Time off". App-only, no SQL.

**Where:** Business Rules §3.3; Permissions §6; migration 053 (availability exceptions). **Status:** settled. **References:** Decision 18 (availability, per-date exceptions, cover). **Reuses:** `set_availability_exception()` (through a `_run` twin where staff-guarded), `queue_shift_notice`, the roster page, and the studio's existing shift cut-off for swaps. Deanna, 12 Nov 2026.

---

## 98 — One free class per person (recorded 12 Nov 2026)

A new member's first class is free (Decision 30), kept once-ever on the normalised email key. A second email defeats it: on hosted Reform two people (Jen De Guzman, Jason Caling) have taken a free class twice, each with two Gmail addresses. This decision closes that by testing the person, not the email, and it changes nothing about who is already a member.

**Same person.** Two members are the same person, within one studio, when their normalised full name is equal OR their phone is equal. The normalised name is lower-cased, trimmed, internal whitespace collapsed to single spaces, and accents stripped by an IMMUTABLE `translate()`-based accent strip (not `unaccent`, which is not installed on local or hosted and is `STABLE` not `IMMUTABLE`, so it cannot back a functional index or an immutable helper). The phone is normalised to digits (E.164 where the country gives one), mirroring `lib/phone.mjs`. A blank name or a blank phone never matches anything. "Has had a free class" means any booking with `payment_source = 'comp'` in status booked, attended, no_show or late_cancelled, or the member's free-first marked used.

**The gate gains a reason.** `free_first_eligibility_run` keys everything on the email key today; it gains a `same_person_match(p_studio, p_member)` read and a new refusal reason `duplicate` when another member of the studio is the same person and has already had a free class. The reason sits alongside `already_member` and `already_had_free`.

**Invite time.** A guest invite captures first name, last name, email, no phone (`book_guest`). So the invite-time check is name only: if the invited name matches an existing member who has had a free class, the invite is refused. Member-app copy: "It looks like {first_name} already has an account with us. Ask them to sign in instead." Staff copy: "{name} looks like an existing member who has already had a free class. Invite them as a paying guest, or find their account."

**Claim time and phone-save time (a new hook).** The claim flow runs no eligibility check today; it gains one. When a guest claims their account (`claim_member_account`) and when a member saves a phone number for the first time (Decision 94's phone sheet / `updateProfile`), the same-person test runs. If it now matches someone who has had a free class, the member's pending free booking is marked ineligible: the comp seat becomes `pending_payment` with a 24-hour hold, reason `duplicate`. The 24-hour hold has its OWN `hold_until` column and its OWN sweep step; these held bookings are EXCLUDED from the existing 15-minute drop-in sweep (`sweep_unpaid_dropins`), whose window keys on `booked_at` and would otherwise cancel a re-flagged booking at once. The member sees a line on Home and on the class page ("This class is no longer free on your account, because it looks like you have taken one with us before. Pay to keep your spot before {time}.") with a checkout button, and gets one email, template `free_class_duplicate`, on the per-email switch. The host is not emailed. Unpaid at the end of the hold, the booking is cancelled the normal way (seat freed, waitlist promoted, no penalty).

**Staff.** A member who is a same-person match to another member shows a "Possible duplicate" chip on the profile, which opens the Decision 97 merge flow with both sides preselected (owner or manager confirms as usual). "Make this their free class" (Decision 30c) still overrides the `duplicate` reason, exactly as it overrides `late_cancel`.

**Nothing retroactive.** The migration cancels nothing and refunds nothing. Existing duplicate pairs (the two real ones on hosted, plus the studio's own staff and test rows) are only surfaced as chips; a free class already taken stays taken. The gate applies from here forward.

**Where:** Business Rules §2 (free-first eligibility), §3 (the drop-in hold); Permissions §5; migrations 158 and 163 (free first class), 237 (self-deletion scrub reused by the chip's merge), 336 (Decision 94 phone), 340 (merge). **Status:** settled. **Extends:** Decision 30 (free first class, and 30c "Make this their free class"), Decision 94 (phone). **Reuses:** `free_first_eligibility_run`, `claim_member_account`, `updateProfile`, the merge flow (Decision 97), `lib/phone.mjs`. Deanna, 12 Nov 2026.

---

## 97 — Merge members, staff delete, invite trail (recorded 12 Nov 2026)

Three things a studio needs once it has real member data: a staff member can delete a member, merge a duplicate member into the one to keep, and the invite trail survives both. Decision 69 built member self-deletion (the scrub); this extends it. Nothing is ever purged. Anon stays THIRTEEN.

**Invite trail.** `guest_passes` (the invite record found in STEP 0) gains `host_name_at_invite` and `invited_at`, filled at invite time (`book_guest`) and backfilled once from current names, but **only where the host name is still live** (a host already scrubbed to "Deleted member" keeps a null snapshot, not the sentinel). The guest profile panel reads the snapshot, not the live host join: "Jason was invited by Maria on 10 November." and, when the host account is since deleted or merged, "Jason was invited by Maria (account deleted) on 10 November." The Journey shows "Invited {guest first name} to {class}" on the host and "Invited by {host first name}" on the guest; both rows are derived from the snapshot so they survive the host's deletion and merge. Scrubbing never blanks these snapshots.

**Staff delete.** An owner or manager, on a member profile, presses "Delete member", types the member's first name to confirm, and `delete_member(p_member_id)` runs the same scrub as `delete_my_account`: future bookings cancelled with no penalty, memberships ended, the login removed, history kept and the row scrubbed to "Deleted member" with `deleted_at` set. The `account_deleted` email goes to the pre-scrub address. Refusals: the member is studio staff or has an instructor login, or is already deleted. Deleted members leave the Members list; a "Show deleted" filter brings them back read-only.

**Merge.** An owner or manager opens the duplicate member's profile, presses "Merge into another member", picks the member to keep (search by name or email, **same studio only**), and a confirm screen lists what moves (counts of bookings, payments, credits, passes, check-ins, messages) and the email that stays, with a typed confirmation of the kept member's first name, then `merge_members(p_keep, p_remove)`. Everything from `p_remove` moves to `p_keep`. Collisions: the same class booked live by both keeps the earlier booking and cancels the other through the normal path with no penalty; two active memberships keep both (both move, flagged on the confirm screen); a free first class counts as used on the kept member if either had used it, and a pending free booking moves as is; the earliest waiver signature stands; marketing opt-in is on if either was on; the removed member's message thread folds into the kept member's thread (its messages move into the kept thread, the removed thread is dropped). Then `p_remove` is scrubbed exactly like a self-deletion **but with no `account_deleted` email** (the history lives on under the kept account), and its profile shows "Merged into {kept name} on {date}" via a new `members.merged_into`. One audit row. Refusals: different studios, either side is studio staff or an instructor login, the same member on both sides, or either side already deleted.

**The scrub is one implementation.** `delete_my_account`'s body (the per-member steps, steps 1 to 5 of STEP 0) is extracted into a service-only `delete_member_run(p_member_id, p_send_email)` twin keyed on the member id; the `studiior.account_deleting` guard branch is who-agnostic and column-narrowed, so a staff or service caller may scrub the row. `p_send_email` is true for self-deletion and staff delete and **false for merge**. The login is removed only when the member being scrubbed is the **last non-deleted member row for that `user_id`**, so a single-studio delete or merge never signs the person out of their other studios. `delete_my_account` stays the thin `auth.uid()` wrapper that loops the login's member rows through the twin (the last call removes the login). The twin never blanks `host_name_at_invite`/`invited_at` on any `guest_passes` row.

**Where:** Business Rules §5; Permissions §5 and §6; migrations 027 (invites), 127 (guest passes), 237 (self-deletion), 311 and 313 (messages). **Status:** settled. **Extends:** Decision 69 (self-deletion scrub), Decision 26 (guest passes / invite trail). **Reuses:** `cancel_booking`, `guard_member_self_update`'s `account_deleting` flag, the `account_deleted` template. Deanna, 12 Nov 2026.

Amendment (a), 12 Nov 2026. Merge trace on the kept profile. The removed member is scrubbed, so a studio looking at the kept member cannot see what was folded in. The kept member's profile shows a line under the header, one for every merge into it: "Merged from {removed first name} {removed last name} ({removed email}) on {date} by {staff first name}". The Journey carries the same as a row, "Merged {removed email} into this account". Both are read from the `member.merged` audit rows (actor and before/after captured at merge time), not from the scrubbed removed row, so past merges show too and the names and email survive the scrub. Ships in the Decision 98 build.

---

## 96 — Reopen availability before the cut-off (recorded 11 Nov 2026)

Decision 18 governs how an instructor submits a month of availability and how a manager reviews it (submitted, approved, changes_requested). This decision adds one action on top of that flow and changes nothing in Decision 18.

An owner or manager can reopen a submitted or approved availability submission so the instructor can edit it, with a button "Reopen for editing" on the review page and an optional note. Reopening puts the submission and its rows back to `changes_requested` and sends the existing `availability_changes_requested` email with the note, or with "Reopened by {studio_name} so you can make changes." when no note is given. Reopening is allowed only while the studio-local date is on or before the availability due day for that period (`availability_due_day` of the month before). The cut-off date is read from `availability_cycle(studio_id, period_start)->>'due_on'`, the single existing source, and is not computed again. After the cut-off the button is gone and the function refuses with reason `cutoff_passed`: "The cut-off for {Month} was {date}. Ask the instructor to send a change request instead." Rows already used by auto-assign are not touched by reopening; assignments stand until changed, exactly as `request_availability_changes` already behaves (it flips the submission and its `instructor_availability` rows to `changes_requested` and touches no `class_occurrences`). The reopen reuses the `request_availability_changes` body through a shared service-only `_run` twin, so there is one implementation of "send a month back to the instructor"; the cut-off check and the note default sit in the reopen wrapper, and the existing public `request_availability_changes` (which still requires a note) is unchanged. Status before this: Approve and Ask-for-a-change showed only on a `submitted` submission, and an `approved` month had no action at all, so a studio could not let an instructor amend an approved month even before the cut-off.

**Where:** Business Rules §3.3; migration 066 (availability submissions and review). **Status:** settled. **References:** Decision 18 for the submission and review flow. **Reuses:** `request_availability_changes` (through a shared `_run` twin), `availability_cycle` for the cut-off, the `availability_changes_requested` email. Deanna, 11 Nov 2026.

---

## 95 (b) — Rescue emails point at the nearest flex class first (amendment, recorded 21 Nov 2026)

**Context.** The flex and free rescue emails ("your class still needs {n_more} more") offer a list of core classes to move to. That rescues the member but drains the flex slots: the booking leaves a class that was one short and lands on one that was already running. The list should first try to make the member's own kind of class run.

**Decision.** The list token the four rescue templates use (`{class_list_core}`, name kept so Reform's overrides need no change) is filled in a new order: first flex classes in the next 7 days that are one booking from running (same minimum rule, not hidden, not full, not past, not the member's own class), nearest in time first, each labelled "Needs 1 more"; then flex classes two short, labelled "Needs 2 more", only if fewer than four rows so far; then core classes as today, labelled "Always runs", up to the existing cap of 8 rows plus "See the full schedule". "Move me to this class" works unchanged on every row. The intro sentence above the list becomes "Pick one that needs you, or one that always runs:". Free first class rescues apply the same order, respecting free_first_core_only when it is on (then the list stays core-only, as the setting says).

**Touches.** core_classes_for_rescue re-issued (function name kept) with the new ordering and labels; flex_rescue_block label line per row; four platform defaults' intro sentence; Reform's four overrides left as they are (their token still works). Tests: flex_rescue_test ordering section. **Status:** settled, to build in Step 12b. Deanna, 21 Nov 2026.

---

## 95 — Flex rescue: move to a core class before the cut-off (recorded 11 Nov 2026)

A booking in a flex class that is still under the studio's flex minimum gets two member emails offering a one-tap move to a core class that is going ahead, so a quiet flex slot turns into a kept booking instead of a cancellation. Instructors are not emailed by this decision.

**The two emails.** `flex_rescue_2days`, sent once 2 days before the class, at the **10:00 studio-local** convention (quiet-hours-shifted via `quiet_hours_shift`). `flex_rescue_final`, sent once `{flex_rescue_hours_before}` hours before the flex cut-off (a new `studio_settings.flex_rescue_hours_before`, default 3, registered). **Neither sends** if the class has **reached its minimum** (`flex_reached_minimum_at` set, Decision 21's early latch), is cancelled, or the member has already moved or cancelled. Both ride the per-email switch (Decision 78e, `studio_template_enabled`). Platform default subjects: `"Your {class_name} on {day} still needs {n_more} more to run"` and `"Last call: move your {class_name} booking before {cutoff_time}"`.

**`{class_list_core}`.** Both bodies carry the studio's core classes in the next 7 days from the flex class's start. Core classes **with at least one booking first** (each line "{n} in already" then "{spots} spots left"), then the rest, each a card with the time, the coach and a button **"Move me to this class"**. Max 8 cards, then **"See the full schedule"**. Built by a new reader `core_classes_for_rescue(occurrence)` ordered as recorded.

**The move link.** A **signed-in member page** (the same `{manage_link}` mechanism, the member opens it on the member host while logged in) carrying `?booking=X&target=Y`, which calls `move_booking(p_booking_id, p_target_occurrence_id)`: **member-guarded** (`auth.uid()` does the real authorization, so there is no anon token surface), allowed only from a booking in an **unconfirmed flex class** to a **scheduled class in the same studio**; an **in-place occurrence move exactly as `rebook_member`** (seat type, free first class and credit travel intact, no cancel or confirm triggers fire). It shares `rebook_member`'s body through a common `rebook_run` twin, so the desk path (Decision 92) and the member path are one implementation. Refusals: `plan_not_covering`, `already_in_class`, `class_full`, `class_in_past`, `class_hidden`, `source_confirmed` (the flex class already reached its minimum). On success the page says **"You're in. {class_name}, {day} at {time}."** and sends the existing `booking_rebooked` email (queued by `rebook_run`). On refusal the page shows the reason sentence and the same list of core classes.

**Sweep.** A dedicated `sweep_flex_rescue(now)` queues `flex_rescue_2days` on its nightly pass and `flex_rescue_final` on an hourly pass. Dedupe is the existing `queue_notification` key (`flex_rescue_2days:{booking}` / `flex_rescue_final:{booking}`) so a member never gets either twice; there is no new marker table.

**Staff.** Nothing new except a **"Rescue email sent"** row in the member's Journey, a derived `member_activity` arm over `notifications` where `template_key in ('flex_rescue_2days','flex_rescue_final')` (the Decision 83 "contacted" shape). The Templates page lists both keys with their audience (Members) and when they send.

**No new anon RPC** (the move page is login-gated and `move_booking` is member-guarded), so anon stays THIRTEEN.

**Where:** a migration adding the setting + registry, the two templates with platform defaults, `core_classes_for_rescue`, the shared `rebook_run` twin + `move_booking`, the re-issued `rebook_member` + `member_activity`, and `sweep_flex_rescue`; the member move page; the Templates rows; the Settings entry for `flex_rescue_hours_before`. **Status:** settled. **Reuses:** Decision 92 (`rebook_member`), Decision 21 (flex), Decision 78e (per-email switch).

### Amendment (a) — free first class twins (recorded 11 Nov 2026)

When the booking in the under-minimum flex class is a **free first class** (a `comp` seat with a host-null `guest_passes` row, the Decision 30 signature), the sweep queues **`free_rescue_2days`** and **`free_rescue_final`** instead of the flex pair, with the **same timing, same suppression, same dedupe keys** (`flex_rescue_2days:{booking}` / `flex_rescue_final:{booking}`, so a booking still gets one email per phase whichever variant it is), the **same `{class_list_core}`** and the same move link. Platform default subjects: **"Your free {class_name} on {day} still needs {n_more} more to run"** and **"Last call: move your free class before {cutoff_time}"**. The bodies say **"free class"** instead of "credit" and end with the reminder that **the free class is kept when they move or when the class does not run**. Both are on the per-email switch (Decision 78e), feature-gated to `free_first`, and listed on the Templates page under Free first class.

**Sweep schedule (from the read-only hosted check).** `sweep_flex_rescue` is scheduled on hosted as **one** pg_cron job `studiior-flex-rescue`, `0 * * * *` (hourly), running `select sweep_flex_rescue()`. That single hourly call runs **both** passes: the 2-day pass is gated to the studio-local date 2 days before the class and deduped to once per booking (so running hourly it fires once), and the final pass runs each hour near the cut-off. Neither pass is missing, so no schedule is added in this build; the free twins ride the existing job.

**Where:** a migration adding the two `free_rescue_*` templates with platform defaults and re-issuing `sweep_flex_rescue` to pick the free pair for a free-first booking; the Templates rows. **Status:** settled. **Reuses:** Decision 95 (the flex-rescue machinery), Decision 30 (free first class).

---

## 94 — Members must give a phone number (recorded 11 Nov 2026)

A member's phone number is required. When it is empty the member app shows a sheet that cannot be dismissed until a number is saved; the number is checked per the studio's country; staff see it with tap-to-call and tap-to-text; instructor projections stay without it.

**The prompt.** When a member's `phone` is empty, Home and Book show a sheet that cannot be dismissed: title "Add your phone number", line "We'll call or text you about your classes and any changes to your bookings.", one field (keyboard set to phone), and a "Save" button. It appears every time the app opens until a number is saved. **The QR check-in page and the class page are NOT blocked**, so nobody is stuck at the door.

**Validation.** When the studio's country is PH the number is checked as a Philippine mobile (`09XXXXXXXXX` or `+639XXXXXXXXX`); otherwise it is any number of 7 to 15 digits. The canonical value stored is **E.164** (`+639171234567`), displayed as `+63 9XX XXX XXXX`. A bad entry shows "That doesn't look like a mobile number." under the field.

**Account.** Account → Your details keeps the same phone field; saving there also clears the prompt (the same validation).

**Staff.** The roster row and the member profile show the number with tap-to-call (`tel:`) and tap-to-text (`sms:`) links. **Instructor projections stay without the phone** (the §14 rule, unchanged).

**Reader.** `member_bootstrap` carries `has_phone` (re-issued from its newest definition, same argument signature `(p_slug text)`; adding the column to its RETURNS TABLE is a DROP+recreate that re-asserts the authenticated-only ACL). **No notification or SMS sending is part of this decision.** The requirement is a number on file, not a channel.

**Where:** a migration re-issuing `member_bootstrap` with `has_phone`; the pure `lib/phone.mjs` (`normalisePhone(country, input)`); the member Home/Book sheet (`components/member/phone-sheet.tsx`) reusing the existing profile update action; Account → Your details; the staff roster row and member profile `tel:`/`sms:` links. **Status:** settled.

---

## 89 — Studio messages (recorded 1 Nov 2026)

Members can message the studio from the app. Every staff role — owner, admin, manager, front desk — sees a **Messages** tab on the staff app and can reply. **Instructors cannot send or see messages.** One thread per member per studio; messages never cross studios.

**Setting.** `studio_settings.messages_enabled boolean default false` (register in `lib/settings-registry.mjs`; Settings → Studio switch "Members can message the studio"). When off: the member-app row is hidden and the message RPCs refuse with "Messages are off for this studio". Reform turns it on from Settings.

**Schema (new migration).**
- `message_threads`: id, studio_id, member_id, last_message_at, last_member_read_at, last_staff_read_at, created_at. Unique `(studio_id, member_id)`.
- `messages`: id, thread_id, studio_id, `sender_kind` (`'member' | 'staff'`, an enum carried in its **own** migration — a new enum value cannot be used in the transaction that adds it), sender_user_id, body text (1–2000 chars), attachment_path, attachment_name, attachment_bytes, attachment_mime, created_at.
- RLS: members read their own thread only; staff read their studio only; **no direct inserts — every write goes through an RPC.**
- Storage bucket `message-attachments`, **private**, `file_size_limit 1048576` (1 MB), allowed mime: `image/jpeg`, `image/png`, `image/webp`, `application/pdf`. Path `{studio_id}/{thread_id}/{message_id}/{filename}`. Signed URLs, 1 hour. **Size and type enforced in the RPC too** (never only at the bucket). Refusals returned as reasons.

**RPCs (all authenticated and studio-scoped, none anon; the anon surface stays EXACTLY THIRTEEN):** `member_messages`, `member_send_message`, `staff_message_threads`, `staff_message_thread`, `staff_send_message`, `staff_mark_thread_read`. Member RPCs are guarded to the member's own thread; staff RPCs are guarded to staff of the studio with any role.

**Member app.**
- Account tab row "Message the studio" (hidden when the setting is off).
- Screen title "Messages". Empty state: "No messages yet. Ask us anything about your bookings, plans or the studio."
- Compose box placeholder "Write a message". Plain link under it: "Attach a photo or PDF (up to 1 MB)". Button "Send".
- Over size: "That file is over 1 MB. Try a smaller photo or PDF." Wrong type: "Photos and PDFs only."
- Each message shows sender name, date and time via `fmtClock`, body, and the attachment as a link with its name.

**Staff app.**
- New top-level tab "Messages" with an unread-count pill (threads with a member message newer than `last_staff_read_at`).
- List: newest first; each row shows member name and photo, the first line of the latest message, date and time via `fmtClock`, and an "Unread" chip when applicable.
- Thread: header with the member's name linking to their member page, their plan chip, the existing chips **Unpaid booking** / **No desk pay** when true, and a link "Next booking: {class_name}, {when}" when they have one. Full exchange below. Reply box with the same attachment rule and button "Send". **Opening a thread marks it read.**

**Emails (two new templates on the Templates page, each on the per-email switch, sample context filled).**
- `message_to_member`: sent when staff reply. Subject "New message from {studio_name}". Body: "Hi {first_name}, {staff_first_name} replied to your message:" then the reply as a quoted block, then a button "Open message" to the member Messages screen. Member sign-off from the studio's templates.
- `message_to_studio`: sent to the studio's notification email when a member sends. Subject "New message from {member_name}". Body: "{member_name} sent a message:" then the message as a quoted block, then a button "Reply" to the staff thread. **Sent once per member message, not per staff user.**

**Not in scope:** instructors messaging, group messages, read receipts for members, push notifications, more than one attachment per message.

**Where:** Permissions (Messages row, added in this step). **Status:** recorded — not built.

### Amendment (a), 2 Nov 2026 — message UI polish + delete conversation

Member header shows a speech-bubble icon top right next to the avatar on every member screen, including Home, when `messages_enabled` is on; it opens `/messages` and shows a small dot when there is a staff message newer than `last_member_read_at`. The Account row "Message the studio" stays. Message bubbles follow chat conventions on both member and staff sides: no sender name on each bubble; the member's bubbles sit left in grey, the studio's bubbles sit right in the studio accent; the time alone in small muted text at the bottom right inside the bubble via `fmtClock`; the date once as a small centred divider between days ("Today", "Yesterday", else "Monday 2 November"). A photo attachment shows as a thumbnail inside the bubble and opens full size; a PDF shows as a small file chip with its name. Staff thread keeps the member header card above the bubbles. Staff can delete a whole conversation from the thread page with the button "Delete conversation"; confirm text "Delete this conversation? This removes it for {first_name} too." with buttons "Delete" and "Keep". Deleting removes the thread, its messages and its attachments from storage, is audited, and the member's screen returns to the empty state. Single messages cannot be deleted.

---

## 83 — Journey and History rows say what happened and where the money went (2026-10-27)

One feed, `member_activity`, serves both the member History and the staff Journey. Every row names the class (or the plan) and the date. A booking row says what it drew from: "Drew 1 from {plan} — {n} left", or "Free first class", or for an unpaid drop-in "Unpaid — {amount} due". A cancellation row says "Credit returned to {plan}" or "Class used". Money rows show the amount. The running balance shows on both screens. Rows link to the real thing, never duplicate its controls: a class row opens the class page for a member and the roster (with that member highlighted) for staff; a money row opens the membership and payment panel on the member's profile. Cancel, book again and record payment stay where they live today. There is no Reschedule anywhere; the history line for a moved class reads "Class moved to {day} {time}". `member_activity` keeps its guard and grants — anon stays EXACTLY THIRTEEN.

### Amendment (a), 2026-10-28 — the row wording every surface uses

Every row says which class, when, with whom, and what it cost. This table is the canonical wording for every surface (it supersedes the sentence fragments in the paragraph above). One shared helper builds it; no surface keeps its own phrasing.

| Row | First line | Second line |
|---|---|---|
| Booked, from a plan | Booked {class} | {Day} {date}, {time} with {instructor} · 1 class from {plan}, {n} left |
| Booked, free first class | Booked {class} | {Day} {date}, {time} with {instructor} · Free first class |
| Booked, unpaid drop-in | Booked {class} | {Day} {date}, {time} with {instructor} · Drop-in, {amount} due at the desk |
| Booked, paid drop-in | Booked {class} | {Day} {date}, {time} with {instructor} · Drop-in, paid |
| Booked, complimentary | Booked {class} | {Day} {date}, {time} with {instructor} · Complimentary |
| Attended | Attended {class} | {Day} {date}, {time} with {instructor} |
| No-show | Missed {class} | {Day} {date}, {time} · Class used from {plan}, {n} left / Free class used / Nothing owed |
| Cancelled in time | Cancelled {class} | {Day} {date}, {time} · Class returned to {plan}, {n} left / Free class kept |
| Cancelled late | Cancelled late {class} | {Day} {date}, {time} · Class used from {plan}, {n} left |
| Cancelled by the studio | Studio cancelled {class} | {Day} {date}, {time} · Class returned to {plan}, {n} left |
| Cancelled, complimentary or free first | Cancelled {class} | {Day} {date}, {time} · Complimentary / Free class kept |
| Class moved | {class} moved | Now {Day} {date}, {time} |
| Bought a plan | Bought {plan} | {amount} · {classes} classes, valid to {date} · {method} at the desk |
| Paid for a drop-in | Paid for {class} | {amount} · {method} at the desk |
| Classes added or adjusted | {k} classes added to {plan} | {reason} · {n} left |
| Plan ended | {plan} ended | {unused} class(es) unused |
| Joined | Joined the studio | |

Staff surfaces append " · recorded by {name}" on desk payments; member surfaces do not. Rows stay links as built (member to the class page, staff to the roster or the payment panel). No em dashes.

---

## 84 — Password reset (2026-10-27)

All three logins (member, instructor, staff) get self-service reset. **Mechanism:** anon `resetPasswordForEmail` → Supabase recovery link → per-host `/auth/callback` → per-host `/reset` page where the recovery session calls `updateUser({password})`; then sign out all other sessions (scope `'others'`). **No service-role client is introduced** — `auth.admin.generateLink` is rejected for that reason. The request is a Next server action, not an RPC; the anon RPC surface stays EXACTLY THIRTEEN. The request returns the same response whether or not the email exists; Supabase's existing rate limits apply; links expire in 1 hour. The recovery email is Studiior-branded and project-wide (`recovery.html`): one button, expiry line, "if you didn't ask for this, ignore it". Staff reset is Studiior-generic by nature (a staff user may belong to several studios). **84b (later, sequenced to follow Decision 83):** move reset, confirm and invite emails into the per-studio 80a frame via the Send Email auth hook. (Housekeeping 27 Oct: the recovery email copy and subject now say "your studio's booking app" with a lighter "runs its bookings on Studiior" line, matching the dashboard; still project-wide, no studio tokens.)

---

## 76 — Group packages (Barkada)

**Decision.** A studio can sell a GROUP plan: `membership_plans.type = 'group'`, with `name`, `price_cents`, `group_size` (2..capacity), one class for the whole group together, an optional class-type restriction (reusing `restrictions.class_type_ids`), a book-by window (`group_book_within_days`, default 30), conversion-bonus eligibility, and `featured`/`badge` like any plan. `'group'` is a NEW `plan_type` enum value, so — house rule, a new enum value cannot be used in the transaction that adds it — it is added in its own migration first and used in the next.

The buyer (host) pays through the existing plan rail: desk (`record_manual_payment`) or Xendit (`xendit_begin_purchase`, which admits `'group'` as a one-time plan alongside class_pack/drop_in/trial). A group purchase has NO membership, so `activate_purchase` creates a `group_purchases` row (host, plan, size, `expires_on = today + group_book_within_days`, status `unbooked`/`booked`/`cancelled`/`expired`) instead of a membership and credits; BOTH activation callers — the desk path and the Xendit internal — branch on `plan.type = 'group'`, and the payment is recorded against a new nullable `payments.group_purchase_id` (the Decision 63b merch pattern; `membership_id` stays null).

The host then picks any scheduled class with at least `group_size` free seats inside the booking window and enters `group_size − 1` guest emails. `book_group` (authenticated, host-only) books all seats in ONE transaction, all or none, under the occurrence `for update` lock: the host is seat one; the remaining emails must be distinct, and an email that resolves to a member ALREADY booked on that class is refused up front with a message naming that email (no partial group is ever created). An existing member gets a normal booking with `payment_source = 'group'` and no credit consumed; a non-member becomes a `lead` with a booking and the guest-pass waiver flow (the claim+waiver invite is minted inline and the existing `guest_invite` email is sent) — and the group seat does NOT create a `guest_passes` row, so it never consumes the guest's free first class or guest pass. The waiver gate at the door still applies through `enforce_guest_waiver`'s member arm (Decision 35). If the group fills the class it is simply full (private in effect); a studio may sell a "private class" package the same way with `group_size = capacity`.

The host can swap a guest email until the cancellation cut-off (swap = cancel that seat, book the replacement, in one transaction). Cancellation is the host's, for the whole group, under the normal cut-off: EARLY — the group's seats are cancelled (freeing them to the waitlist) and the `group_purchases` row returns to `unbooked`, rebookable within its window; LATE — the seats are cancelled as plain `cancelled` (never `late_cancelled`, so no guest is stamped with a late cancel they did not make) and the group purchase is forfeited (status `cancelled`, no refund). Individual guests cannot cancel their own seat — the host swaps them; staff can cancel or rebook a group from the roster.

Check-in, no-show finalisation, instructor headcount and pay, and statements treat each seat as a normal booking (pay counts `booked_at_cutoff`/`booked_at_start` and never reads `payment_source`, so 6 booked = 6 heads). The member statement shows "Booked by {host} · {plan name}"; the host's statement shows the group purchase and the group booking with all the names. Unbooked groups expire at the window end (no refund; staff may extend). No new anon RPC — the anon surface stays EXACTLY THIRTEEN; non-member guests receive the existing guest invite email, no public endpoint.

**Non-goals.** No split payment between guests; no partial groups (fewer than `group_size`); no recurring group plans; no per-guest cancellation.

**Touches.** Migrations: (i) add the `'group'` `plan_type` value (its own migration); (ii) group columns on `membership_plans` (`group_size`, `group_book_within_days`), `group_purchases`, a `group_bookings` link table, `payments.group_purchase_id`, the `activate_purchase` group branch + both callers, `xendit_begin_purchase` admitting `'group'`, `book_group` / `cancel_group` / `swap_group_guest` RPCs (authenticated, host-only), and the `member_activity` group statement lines. Staff Plans form (group fields). Member group-booking flow (buy → pick class → emails → confirm; host view; guest view). Roster group display. Tests.

**Split.** 76a = plan kind + purchase + `book_group` + cancel/swap + roster display + tests (SQL: atomic all-or-none when seats run out mid-transaction, member and non-member guests, free-first untouched for guests, cut-off early/late paths, expiry, host-only RPCs, anon THIRTEEN). 76b = member UI (buy → pick class → emails → confirm; host/guest views) + statement lines + staff Plans form fields, node tests, staff screenshots.

**Status:** recorded, not built. **Reuses:** Decisions 16/40 (plan rail), 24 (seat cap), 26/30/35 (guest lead + waiver + free-first key), 63b (payments tag pattern), 75a (statements).

---

## 77 — Closure notice for multi-day closures, and the shared email composer

**Context.** Reform's machines are late and the 9 Nov opening may move to 16 or 23 Nov. Closures (migration 074, Decision 47) already cancel every class in a range through §3.2 — credits back, no late fee, class_cancelled per booking, instructor notice, generator skips the days. Gaps for a launch delay: a member with four bookings gets four identical emails and none says why or when classes resume; members with no booking hear nothing; the studio has no say in the wording. Campaigns (Decision 50) cannot carry this — marketing-consent-only, and a delay notice is operational. Separately, the campaign composer is plain text only; studios want photos in their emails. Nothing here is announced until the owner confirms a closure; the build leaves Reform untouched.

**Decision.**
(a) **Shared email composer** (`components/staff/email-composer.tsx`), used by Campaigns and by the closure notice. Subject; body in a plain textarea with a small, fixed markup: blank line = paragraph, `**bold**`, `[text](https://url)`, and an image line `![alt](url)` produced by an **Insert image** button (uploads through Branding's bucket/path convention, inserts at the cursor; images render full-width between paragraphs; any number). Live preview renders exactly what the email will show. "Send me a test". Nothing else: no headings, no colours, no tables, no raw HTML (angle brackets are escaped).
(b) The renderer is ONE pure function, `lib/email-body.mjs` (`renderBody(text) → {html, text}`), node-tested, used by the Next preview and the sender; the SQL paragraph-split renderers in 20260832170000 are retired and the campaign sender receives the rendered html/text from Next, which is the only place the markup is parsed. Existing campaign bodies (plain paragraphs) render identically under the new renderer.
(c) Campaigns adopt the composer. Nothing else about campaigns changes: consent-only audience, marketing_from_domain, unsubscribe footer.
(d) When a closure spans more than one studio-local day, the Closures form offers **"Send one notice to every member instead of per-class emails"** — default OFF. Single-day closures unchanged. Ticking it opens the composer plus **"Classes resume on"** (date, defaults to ends_on + 1). Subject and body required when the notice is on.
(e) With the notice on, close_studio sets a column-narrowed guard flag (`studiior.closure_notice`, same pattern as `studiior.account_deleting`) for its loop. Under the flag (`studiior.closure_notice`, a plain transaction-local read-flag like `studiior.releasing`), cancel_occurrence's two member-email queue points — class_cancelled/flex_booking_not_confirmed in queue_occurrence_cancelled and free_booking_not_confirmed in release_provisional_seats_run — are skipped, while credit return, waitlist handling, calendar cancel, audit row and status changes happen exactly as today. Closures have never emailed instructors; with the notice on, close_studio additionally queues `instructor_class_cancelled` per cancelled class, as the Decision 47 cancel-from-Schedule path does. Single-day closures are unchanged.
(f) After the loop, close_studio queues ONE `studio_closure_notice` email per member (members.deleted_at is null, has email). Transactional: from_domain (not marketing_from_domain), ignores marketing consent, no unsubscribe footer. Body = the studio's composed body → a system block the studio does not edit but sees in the preview: if the member had bookings cancelled, the list ("{class_name} · {when}", fmtClock) and one line that their credit or free first class is back (provisional free seats are already restored by release_provisional_seats_run deleting the guest_passes row; a CONFIRMED free-first seat was not — so cancel_occurrence, for any cause, now also deletes the member's host-null guest_passes row when the cancelled booking was their free first class. §3.2: the member owes nothing for a studio cancellation, and that includes their free class.) → "Classes resume {resumes_on}" → button to {member_host}/book?d={resumes_on}. Members with no cancelled bookings get the same email without the list.
(g) studio_closures gains `subject text`, `message text`, `resumes_on date`, `notice_sent_at timestamptz` (nullable). closure_impact gains `members_total` so the confirm step says "Cancels 14 classes · 9 members had bookings · notice goes to 37 members". Closure columns, not studio_settings — audit-settings-ui rule 3 does not apply.
(h) The form warns (does not block) when resumes_on is beyond the generation horizon: "Members following the link will see no classes yet — extend the horizon in Settings first."
(i) Reopening unchanged (not an undo; regenerates only never-made classes). Shortening = reopen, then a new shorter closure; no bookings on those classes so no member emails; notice OFF by default on the second closure.
(j) NOT in scope: WYSIWYG/rich-text toolbar, headings, colours, templates/layouts; bulk plan extension (no paid members exist; extend_membership by hand if ever needed); listing the resume week's timetable in the email (the link is the timetable).
(k) Storage: the `studio-branding` bucket write policy widens from owner-only to manager-up (Decision 70 made managers run the studio; an email photo is day-to-day work). The Branding page itself stays owner-only. Images still 2 MB, png/jpeg/webp/svg, path `${studioId}/email-${Date.now()}.${ext}`.

**Touches.** One migration (closure columns, template insert on-conflict-do-nothing, re-issue close_studio + closure_impact + cancel_occurrence + queue_occurrence_cancelled + release_provisional_seats_run from newest definitions, storage policy re-issue for studio-branding (manager-up), campaign sender takes pre-rendered html/text), components/staff/email-composer.tsx, lib/email-body.mjs + lib/closure-notice.mjs with node tests, Campaigns editor swapped to the composer, Closures form + action with test-send, suites. No new enum. No new anon RPC — THIRTEEN stays THIRTEEN. Every opt-in defaults OFF. Deanna, 12 Oct 2026.

Amendment, recorded 3 Nov 2026. (1) studio_closure_notice gains the token {upcoming_classes}: the first eight scheduled, published, bookable classes on or after the resume date, core classes first, rendered as a card list with day and date, time via fmt_clock, class name and instructor first name, followed by the button 'See the full schedule' to {book_url}. Empty when nothing is published past the resume date; the template then falls back to the plain book link. (2) When close_studio runs with the all-member notice on, instructors no longer receive one instructor_class_cancelled per class; each assigned instructor with a login receives one instructor_closure_notice listing all of their cancelled classes in the window, tokens {first_name}, {notice}, {from}, {to}, {class_list}, {resume_date}, {schedule_url}. Default subject 'Your classes {from} to {to} are cancelled ({studio_name})'. Default body: 'Hi {first_name}, {notice} These classes of yours are cancelled: {class_list} Your classes from {resume_date} are unchanged. Pay for cancelled classes follows the studio's rules; you'll see it on your statement in My pay.' with button 'Check my schedule' to {schedule_url} and the instructor sign-off. Deduped per instructor per closure. Both templates stay on the per-email switch. Closures without the all-member notice keep per-class emails. (3) Nothing is sent without the owner seeing it: Settings → Closures shows, before the final button, the member email and the instructor digest rendered with the real cancelled classes and upcoming classes for a sample affected member and the most affected instructor, an editable Notice text box that both emails use, a 'Send me a test' link for each, and the counts 'This will email {n} members and {m} instructors.' The final button is 'Close and send'. A second button 'Close without emails' cancels the classes and sends nothing, for a studio that will tell people another way.

---

## 78 — Convert and keep: automated sequences with a human handoff

**Context.** The product already knows the facts — who took a free class and hasn't bought, whose rhythm has halved (Decision 14), whose plan ends Friday — and tells staff. Nothing acts on them. Reform has no front desk; the owner does outreach herself, on Viber. Automation's job is the timing and the paperwork; the conversation stays human.

**Decision.**
(a) Every sequence and task rule in this decision is a per-studio toggle in Settings → Memberships & payments → "Convert and keep", **default OFF**. Templates ship pre-written and are editable in the shared composer (Decision 77). All member-facing mail is transactional (from_domain), honours the member's existing notification preferences, and never requires marketing consent — these are about the member's own booking, plan or offer. A sequence stops the moment its goal is met (a purchase, a renewal, a visit). Every 78 template is gated by a new notification_preferences.sequence_email (default true) in notification_wanted, so a member can switch the sequences off without touching booking or reminder mail. Tasks and the instructor FYI line are staff-side and not affected.

(b) **Intro offer.** `studio_settings.intro_offer_plan_id` (dropdown of the studio's active plans, nullable = no offer) and `intro_offer_days` (default 14). The chosen plan is what the convert sequence promotes; its price and content are the plan's own. `intro_offer_exclusive` (default OFF): when ON, that plan is visible only to members within their intro window (free class taken, not yet purchased, within N days) and hidden from the public catalogue and from everyone else. A member's intro window starts at their free class's check-in (or class end if unmarked) and is once ever.

(c) **Convert sequence** (toggle). For a member whose free class is booked: evening before, "what to expect" (what to wear, arrive 10 min early, instructor's first name). After the class (2 h after end, only if checked in): "how was it" with one call to action — the intro offer, or the plans page if none is set. Day 3 and day 7 if not yet purchased: short, one link. Day N (intro_offer_days) if an offer is set: "last day" — true, because the window closes. Day 7 also creates a **task** (see e). Members who no-showed get one "we missed you — rebook your free class" instead of the sequence. free_first_eligibility is amended: a member whose only free-class booking is a no_show (payment_source comp, no attended free booking, no membership ever) is eligible once more; a second no-show ends it ('missed_twice'). The attempt count comes from the member's comp no_show bookings, not the ledger: book_first_free REUSES the single once-ever guest_passes row on a rebook (upsert on guest_passes_one_per_email), so the non-partial unique index and its hard once-ever guarantee stay untouched — the index was the collision, and reusing the row keeps it intact rather than relaxing it.

(d) **Keep sequence** (toggle). Renewal: 7 days before expiry, 1 day before, day of, 3 days after lapse ("we kept your spot"); each carries a one-tap link to /buy/{plan} for the same plan (falling back to /account/plan if the plan is archived). Credit expiry: existing credit_expiry re-pointed to "N classes left, expiring {date} — this week's classes" with the schedule link, sent at 7 and 2 days. Win-back: 30 and 60 days after a membership ends with no replacement, one message each, then silence.

(e) **Tasks** (toggle). A `member_tasks` table: studio, member, kind (unconverted_day7 | at_risk | drifting_fyi), reason text (from the health band or the convert state), suggested message (template, rendered with the member's name and reason), assigned_role (owner_manager | front_desk — `studio_settings.retention_tasks_to`, default owner_manager), status (open | contacted | dismissed), contacted_at/by. Created by the hourly sweep; one open task per member per kind; auto-closed when the goal is met. **Contacted** writes a Journey event ("Deanna messaged Maria — at risk"). Instructors never get tasks; they get an FYI line on their roster and week-ahead email for members in their classes who are drifting or in an intro window ("Maria — first-timer" / "Maria — drifting, usually your Tuesday"). The conversion bonus (Decision 32 lineage) is unchanged and already pays the instructor for the result.

(f) **Retention screen** `/staff/retention` (manager-up; front desk when retention_tasks_to = front_desk): sections Unconverted free classes · Drifting · At risk · Expiring this week · Lapsed this month, each row: member, reason, phone (tap to copy), instructor they attend most, task status, Contacted / Dismiss. Counts feed the dashboard and the morning brief.

(g) **Sweep.** One hourly `convert_keep_sweep(studio)` evaluates every rule, idempotent (a dedupe key per member/rule/day), guarded by the toggles, never sends to deleted members, and respects quiet hours (nothing between 21:00 and 08:00 studio time — queued for 08:00). A driver convert_keep_sweep_all loops studios where status = 'active' and the studio has at least one 78 toggle on, like queue_all_credit_expiries; both service-role only.

(h) NOT in scope: SMS/Viber sending (outreach is manual via Viber; the system supplies the copyable message), discounts or coupon codes (the offer is a plan), AI-written copy, per-instructor retention bonuses.

**Build order.** 78a Convert (b, c, the unconverted list, the day-7 task, the tasks table since c needs it) — hosted push held until Reform's closure notice has been sent. 78b Keep (d). 78c Act (remaining e, f, Settings page with all toggles and templates). Each its own migration(s); new enum values in their own migration; no new anon RPC — THIRTEEN stays THIRTEEN. Deanna, 14 Oct 2026.

### Amendment (d) — the signed-up-but-never-booked nudge (Deanna, 28 Oct 2026)

(d) A member who signed up, has never held a booking, and is eligible for a free first class receives convert_book_first one day after signing up and again at day 7 if still nothing booked; any booking stops it. It sends whenever the studio has published bookable classes, including before the opening date (exempt from the Decision 14 (c) opening skip), because it asks for a booking rather than following a class. Gated by Run the convert sequence; one per member per step via dedupe. At most convert_book_first_daily_cap emails per studio per night (default 30), oldest sign-ups first; the rest wait for the next night. Recorded 2026-10-28.

### Amendment (e) — a studio can switch off any one email (Deanna, 29 Oct 2026)

(e) A studio may silence any single template without turning off a whole sequence. `studio_settings.disabled_templates text[]` (default `'{}'`; a key present = that email is off), registered in the settings registry. One predicate `studio_template_enabled(studio, key)` = `key <> all(disabled_templates)`, checked in BOTH queue choke points — `queue_notification` (member mail) and `queue_shift_notice` (instructor mail) — so one switch governs every path. **Default ON** (nothing disabled, today's behaviour) and **the master switch wins**: a sequence whose master is off never reaches the per-email gate, so the per-email switch only ever silences mail the master lets through. Checked at QUEUE time; a notification already queued still sends. Surfaced in two places so the owner finds it where they expect it: an On/Off control on each template's own `/settings/templates/[key]` screen, and a per-email list under each master switch on Settings → Convert and keep (the convert sequence's keys and the keep sequence's keys). No new anon RPC — THIRTEEN stays.

---

## 79 — Retention page: see the person, send the right message, learn what worked

**Context.** /staff/retention (78c) lists who needs attention with Contacted / Dismiss and a copyable Viber line. It sends nothing, shows nothing about the person without leaving the page, and never tells the owner whether the outreach worked. Reform's owner does this herself, in between classes, on a phone.

**Decision.**
(a) **Snapshot panel.** Clicking a row opens a side panel (no navigation): name, phone (tap to copy), email, state in plain words ("Free class taken 9 days ago · no plan yet"; "Was coming twice a week · 16 days since last visit"; "Unlimited Monthly ends Fri 24 Oct"), last visit, visits in the last 30 days, usual class and instructor, open task and its reason, last contact (when, by whom, how), the last five Journey lines, "Open full profile". One RPC `member_snapshot(member)` (manager-up; front desk when retention_tasks_to = front_desk) returning that shape; it reuses member_plan_overview, member_activity and the health columns, no new denormalised data.
(b) **Email from the panel.** "Email" opens the shared composer pre-filled by situation: unconverted → the convert day-7 copy; at_risk → a personal note; drifting → the soft note; expiring → renewal; lapsed → win-back. Each is a staff-side template (`retention_<situation>` keys, editable at /settings/templates, placeholders {first_name}, {last_class}, {last_class_date}, {instructor_first}, {days_since}, {plan_name}, {expires_on}, {offer_plan_name}, {buy_url}, {book_url}, {studio_name}) rendered for this one member. From: the studio's usual sender (from_domain, studio name). Reply-To: studios.contact_email. Send me a test; Send. On send: one row in a new `member_contacts` table (studio, member, situation, method ('email'|'viber'|'call'|'in_person'), subject, staff_id, contacted_at, outcome, outcome_at, outcome_days) and a Journey event "Emailed by {staff}" / "Contacted by {staff} (Viber)". Where an open member_tasks row exists for that member and situation it is marked contacted and linked (member_tasks.contact_id); drifting, expiring and lapsed need no task — the contact row is the record. "Copy Viber message" and "Mark contacted (Viber / call / in person)" sit beside it; each logs the method.
(c) **Bulk.** Each section has "Select" → checkboxes → "Email selected" opens the composer once with the section's template; on send, one email per member, each rendered with that member's fields (never one email with a list of names), capped at 50 per action, test-send required before the first bulk send of a session. Each lands in its member's Journey.
(d) **Outcome.** Every member_contacts row is checked by the sweep (78) for 14 days after contacted_at: a booking, a check-in, a purchase or a renewal → outcome ('booked', 'visited', 'bought', 'renewed') with the day offset, else 'none' at day 14. Rows show "Booked 2 days after you emailed" / "No change after 14 days". Section header shows the month's "contacted → came back" count. Snooze: "Remind me in N days" sets member_tasks.due_at where a task exists; for task-less sections, snooze creates a lightweight task of kind 'follow_up' (new kind, own enum/CHECK migration) with due_at; snoozed tasks hide until due.
(e) **AI drafts (79b).** Per-studio toggle `ai_drafts_enabled` (default OFF) and `studio_voice text` (a few lines about how the studio speaks, set in Settings). "Draft with AI" in the composer sends the snapshot (first name, situation, last class/instructor/date, days since, plan/expiry, offer name and price), the studio voice, and the current template text to a model via a Next server action; the reply (subject + body in composer markup, ≤ 120 words, nothing promised that isn't in the data) lands in the composer for editing — never sent automatically. The API key is a platform secret in Vercel env, never per tenant, never in a migration, log or client bundle. Usage logged per studio (member, situation, model, input/output tokens, who) for later billing; soft cap 200 drafts/studio/month. The member's name and history leave the database for the draft; the privacy page gains one sentence; the toggle's label says so. Template-based drafts (b) always work with the toggle off. The dashboard narrative's in-database Anthropic path (Vault key, pg_net) stays as it is; 79b uses a Next server action with a platform key in Vercel env (`ANTHROPIC_API_KEY`), model configurable in notification_config-style settings, default the current Sonnet. Two secrets, both set by the owner in the respective dashboards.
(f) NOT in scope: sending Viber/SMS, auto-sending anything AI-written, per-instructor outreach tasks, replying to member emails inside the app.

**Build order.** 79a: (a) (b) (c) (d). 79b: (e). Migrations as needed; new enum values in their own file; no new anon RPC — THIRTEEN stays THIRTEEN; every opt-in defaults OFF. Deanna, 21 Oct 2026.

---

## 82 — The member host is slow, and instructors must check everyone in

**Context (STEP 0, measured).** Reform on hosted is tiny — 709 occurrences, 119 bookings, 107 members, 3 check-ins — in Asia/Manila; the Vercel functions run in **iad1 (Virginia)** and Supabase in **us-east-2 (Ohio)**, so function→DB is ~15 ms and **no query is the bottleneck** (the Home bookings join is **7.8 ms**; `member_bootstrap` **27 ms**; `member_activity` **99 ms** — fixed UNION/window overhead for 22 rows, not row volume). What was slow: **every route is `force-dynamic` with no caching, so each request is a serverless invocation** — measured cold TTFB **4.05 s**, warm **~0.7–1.2 s** even for a route that only redirects; there is **no service worker**, so every in-app tap is a full round trip to Virginia; and members are in Manila, ~350–400 ms each way. Client bundles are healthy (87–104 kB First Load JS; none near 200 kB). The DB is not the problem and there is no missing index — the tables are too small for one to matter.

**STEP 1 — what changed.**
1. **Serial waves.** `my_instructor` re-issued to carry `uses_payroll` + `unread`, so `instructorScreen()` is ONE wave not two (every instructor page). `/account` folds `membershipState` into its `Promise.all` (−1 wave). `instructor_week` re-issued to return `next_teaching_week`, so `/instructor/schedule`'s default landing queries the current week in the main wave and pays a second wave ONLY when this week is empty. No behaviour change; both re-issues are jsonb-additive, ACL/anon untouched.
2. **History bounds the window.** `member_activity` already computes the running balance over the ALL-TIME `credit_ledger` (per-row balance is `l.bal` or the nearest prior ledger balance), and its payment↔grant rank-joins REQUIRE that all-time universe — so the opening balance is carried for ANY display window by construction, and windowing the internals would risk mis-matching a refund to the wrong purchase. So History asks for the **last 3 months by default** with **"Show earlier"** widening it; balances stay correct across the boundary. **App-only, no re-issue.** (The ~99 ms is fixed overhead that does not shrink with the window; a deeper rewrite is deferred as a correctness risk on the money statement not worth tens of ms.)
3. **Service worker, member host only.** A `/sw.js` route (bypassing the host rewrite, like `.well-known`) carrying the deploy's commit sha in its cache name; **cache-first for `/_next/static/` and same-origin script/style/font/image** (content-hashed, no personal data), **network pass-through for navigations/RSC/data** (no stale HTML, no personal page cached), old caches purged on activate, `skipWaiting`+`clients.claim`. Registered only from the member layout. A second navigation re-uses the cached chunks and fetches only the document — the ~90 kB of JS/CSS is not re-downloaded over Manila mobile. **Deviation, recorded:** the brief also asked to raise `staleTimes.dynamic` to 30 s on the member host and keep staff at 0; `staleTimes` is a single global build setting with no per-host/per-route form in Next 14.2, so it cannot differ by host in one deployment. Staff stays at **0** (rosters fresh) and the service worker delivers the member-side navigation win instead.
4. **Cold starts — NOT fixed on the current plan.** The project is on Vercel's **Hobby** plan, which allows at most 2 crons each running **at most once per day** and rejects a sub-daily (`*/5`) schedule at deploy. So the warm cron (`vercel.json` + `/api/warm`, hitting member `/login` and `/instructor/login`) is set to **daily `0 6 * * *`** — it exercises the path but does **not** keep the lambdas warm through the day, so the ~4 s cold start stands. The endpoint is kept so a frequent schedule works the moment the plan allows it. **The real fix is Pro + Fluid Compute / minimum instances** (keeps instances warm without a cron), which needs a plan upgrade — recorded as the owner's call. **Warm-floor profile:** of the ~0.7 s warm `/login`, `studio_by_slug` measured **51 ms on hosted** and the member layout called it **twice** (generateMetadata + generateViewport) — now deduped to one with React `cache()` (~50 ms saved per member render); `member_bootstrap` 27 ms; the middleware `getClaims()` is a LOCAL signature verify (no network). The remaining ~0.5 s is Next SSR + serverless + Manila→Virginia network, with **no middleware/auth one-liner** to cut — the levers are the plan upgrade (warming) now and the DB region later.
5. **Region (cause 3) — DEFERRED, not done.** Moving the functions to Singapore is refused: with the DB in Ohio, each serial DB wave would cost ~200 ms from sin1 instead of ~15 ms, erasing the gain on every multi-wave page. The right move is the **database to ap-southeast-1 after opening**, as its own decision with a maintenance window. Measured justification: function↔DB ~15 ms today (iad1↔us-east-2); a Manila member's document leg is ~350–400 ms each way regardless; moving the DB near the members (with the functions) cuts the member leg and keeps function↔DB small — a coordinated, post-launch move.

**STEP 2 — instructor check-in reminders (pay is on who's checked in).**
- **(a) Roster banner while the class is live** — from check-in opens until 30 min after end, a new `live` flag on `instructor_roster` (since `can_check_in` is always true for staff): *"Check everyone in — ask members to check in on their app, or enter their code / scan their QR below. You're paid on who's checked in."* **Dismiss for this class only** (per-device, per-occurrence).
- **(b) "{checked_in} of {booked} checked in"** on each My-schedule row once check-in has opened — `instructor_week` gains `checkin_count`, shown when `checkin_open`.
- **(c) `instructor_class_ended_unmarked` email at class end + 5 min**, once per class (dedupe `class_ended_unmarked:{occ}`), login instructors only, for studios with `finalise_attendance` ON (so "mark them before midnight or they count as no-shows" is true; the existing midnight `instructor_unmarked_bookings` stays). New `sweep_class_ended_unmarked()` on a 15-min cron; **editable** (Templates composer, a new "Instructors" group). Gated on `finalise_attendance` so a studio that opted into nothing sends nothing — the all_off canary covers it.
- **(d) Week-ahead email** gains one standing line: *"Remember to check everyone in — you're paid on who's checked in."*

**Before / after (hosted, warm TTFB unless noted):** _[filled after the deploy is live]_

---

## 80 — Emails that look like the studio, and a composer anyone can use

**Context.** Every email Studiior sends is correct and plain: logo, paragraphs, a text link. For a studio the email is the brand, and the owner writes them in a text box using markup. Decision 77 made one renderer; this decision makes its output beautiful and its input effortless, without turning the composer into a page builder.

**Decision.**
(a) **The frame (80a).** One email frame, built from Branding and wrapped around every email the system sends — system templates, sequences, campaigns, retention, closure notice. Header: the studio logo on white with an accent-colour rule beneath it — the current look, kept; no header toggle. Body: a single centred column, 600px, system font stack, the studio's accent on buttons and links. Footer: studio name, address, contact email/phone, Instagram handle (new Branding field), "manage your emails" link; the unsubscribe line only on marketing mail as today. Built as table-based, inline-styled, email-client-safe HTML (Gmail iOS/Android, Apple Mail, Outlook) — hand-built single column, no MJML dependency. Where the frame is assembled stays where it is (SQL at delivery) but is rewritten to this spec; Branding changes apply to the next email sent.
(b) **Blocks.** The 77 markup grows four blocks, each rendered by the ONE renderer (lib/email-body.mjs) into email-safe HTML: an image (renders full-width within the column; optional, never required by any template); a button `[Label](url){button}`; a card `::: card` with name / detail / price / button lines (and a shorthand `::: plan <plan_id>` / `::: class <occurrence_id>` that the renderer fills from data at render time); a quote `> text — name`; a divider `---`. Plain paragraphs, bold and links unchanged. Every existing body still renders identically.
(c) **System templates re-dressed.** The member-facing templates (booking, free class, convert_*, keep_*, retention_*, closure notice, receipts) are rewritten to use the blocks — the "how was it" email shows the intro offer as a plan card with price and a button; a booking confirmation shows a class card. Wording unchanged except where a sentence becomes a card. No re-dressed template ships with a photo; cards and buttons carry the design. Per-studio overrides (78c) keep winning.
(d) **The editor (80b).** The composer becomes a block editor (TipTap-based) that reads and writes the same markup, so no other code changes: rich text with a small toolbar (bold, link), a "+" menu to add Photo (upload, auto-sized), Button (label + destination with sensible defaults per situation), Plan card / Class card (dropdown; fills itself), Quote, Divider; drag to reorder; one-tap delete. Placeholders are chips chosen from a row (First name, Instructor, Offer price…), never typed. Starting layouts: Announcement, Offer, Note (plus Draft with AI where on). Live preview is the phone-width email in the studio's frame; Send me a test one tap. The same editor mounts in Campaigns, Templates, the Retention panel and the closure form. The raw markup stays reachable behind an "Edit as text" link for the rare case.
(e) NOT in scope: multi-column layouts, product grids, a theme gallery, per-email colour overrides, A/B testing.

**Build order.** 80a: (a) (b) (c) — every email looks right within days. 80b: (d). No new anon RPC — THIRTEEN; every new Branding option defaults to today's look where one exists; commit + git push + db push back to back after the gate, because a GitHub push is a production deploy. Deanna, 21 Oct 2026.

### Amendment (80c follow-on) — every member and instructor email is editable, grouped (Deanna, 29 Oct 2026)

The Templates screen (Decision 78c) lists only the convert / keep / retention / closure / instructor keys; `render_notification` already prefers a per-studio override for ANY key. Extend `/settings/templates` to the whole member- and instructor-facing set, grouped: **Bookings · Classes · Plans and credits · Account · Convert · Keep · Retention · Closures · Instructors**. The extension is pure `lib/templates.mjs` data — the groups grow and `isEditableTemplate` widens — and the list is filtered to keys that actually exist in `notification_templates` (a key with no row would `notFound` its editor). No SQL and no new route: `render_notification` honours an override by key, `send_template_test` renders any key, and the `/settings/templates/[key]` editor is key-generic. THIRTEEN stays.

### Amendment (80d follow-on) — one preview, the real frame, mobile and desktop (Deanna, 29 Oct 2026)

The composer's preview is a hand-built React look-alike of the email frame at a fixed ~380px, so it can disagree with what members receive. Replace it with the real thing. New read-only `preview_template(studio, key, subject, body)` — manager-up, SECURITY DEFINER — builds the same complete sample context `send_template_test` uses and returns `render_notification`'s HTML **without queueing a notification row**; not anon (the anon surface stays EXACTLY THIRTEEN). One preview component renders that HTML in an iframe with a **Mobile (375px) / Desktop (600px)** toggle and is used by Campaigns, every template screen and the closure composer; the hand-built React frame is deleted. The two specifics confirmed in STEP 0: the switch of 78(e) is checked in both `queue_notification` and `queue_shift_notice` (instructor mail does not pass the former), and this preview is a new RPC returning HTML, never a reuse of `send_template_test`, which queues.

### Amendment (80e follow-on) — highlight card (Deanna, 7 Nov 2026)

(e) Recorded 7 Nov 2026. The composer card block accepts an optional line 'style: accent'. An accent card renders with the studio accent as background, white text, the name line bold, the detail line regular, and a button if given rendered white on the accent with the accent text. Without the line the card renders as today. Plain-text version unchanged. Preview and Send me a test render it.

STEP-0 note (build): the ONE card renderer is `renderBody()` in `lib/email-body.mjs`; `render_email` does not parse `::: card` markup (every caller pre-renders the body in TS and passes HTML, `render_email` only substitutes `{token}`s and frames). The accent card is therefore expressed with the `{accent}`/`{accent_on}` tokens `render_email` already fills — accent cell `background:{accent}`, white text literal, inverted button `background:#FFFFFF` + `color:{accent}` — so `render_email` needs no logic change; it is re-issued byte-for-byte to carry the contract and the anon assertion. THIRTEEN stays.

---

### Amendment (e) continued — accent text uses accent_on on every surface (recorded 15 Nov 2026, POOLED, not yet built)

Text on an accent-coloured surface always uses the studio's accent_on colour, never a hard-coded white or ink. One helper supplies the pair and every accent card, chip and button uses it.

**Where (settled from STEP 0).** Today about thirty accent-solid surfaces already pair with `var(--accent-on-solid)` but as a repeated inline literal, and accent-tint surfaces use `var(--ink)` on `var(--accent-chip)`; the one genuine hard-code is `#fff` on the brand accent in `components/staff/schedule-post.tsx`. A new `lib/accent-pair.mjs` supplies the pair(s); the repeated inline accent literals route through it, and the `#fff` in `schedule-post.tsx` is fixed to the brand on-accent. **Status:** pooled for the next build. **Extends:** Decision 80e (the highlight card's `{accent}`/`{accent_on}` pairing, now generalised to every accent surface). Deanna, 15 Nov 2026.

### Note: the billing line is for the owner (20 Nov 2026)

The billing footer line appears only on emails to the owner. The footer sentence on emails that always send reads "We always send this one. It is about your booking or your membership."

---

## 70 — Studio team access

**Decision.** (a) **Settings → Studio → Team** (`/settings/team`, registered in the settings registry under the Studio group): the owner sees every `studio_staff` row (name, email, role, status, last sign-in), invites a person by email as **Manager** or **Front desk**, changes a role (including promoting to Owner), and removes access. A **Manager may invite and remove Front desk only** (Permissions §4 note 2) and may not touch Managers or Owners. The **last active Owner can never be removed or demoted**. Invites reuse the instructor-invite mechanism (claim link by email, same expiry); an invited person who is also an instructor keeps one login. (b) **Manager widened** (amends Permissions matrix §3): a Manager may now edit the studio profile, branding, location/coordinates, check-in code, opening hours, all Settings pages, and Store apps. **Owner-only stays:** connecting or disconnecting a payment provider (Stripe/Xendit pages and secrets), changing roles, inviting/removing Managers or Owners, the audit log, and immediate cancel-with-refund. Enforced in RLS and RPC, not only in the UI.

**Non-goals.** No per-person custom permissions; no front-desk refunds; no change to instructor or member access. No new anon RPC — the anon surface stays EXACTLY THIRTEEN.

**Touches.** Migration (`invite_staff`, `set_staff_role`, `remove_staff` RPCs — authenticated; `studios`/`studio_settings` write policies widened to owner+manager with payment-provider columns kept owner-only; last-owner guard), Settings → Team page + registry entry, permissions doc amendment (§3), tests.

---

## 71 — Settings: six groups, one page each, search

**Decision.** The staff Settings area becomes a home page with a search box and six groups, each group ONE scrolling page with headed sections: Studio (`/settings/studio`), Booking & cancellation (`/settings/booking`), Classes & instructors (`/settings/classes`), Memberships & payments (`/settings/memberships`), Communications (`/settings/communications`), Apps & integrations (`/settings/integrations`). Every existing panel keeps its logic and its write path and is moved, not rewritten. Pages that must stay standalone (Stripe connect, Xendit connect, Store apps, printable check-in code, Closures, Horizon preview→apply, Waiver publishing) keep their own route and are linked from their group with a one-line summary of their current state. Old routes (`/settings/timetable`, `/settings/guarantees`, `/settings/fair-use`, `/settings/features`, `/settings/instructors`, `/settings/payroll`, `/settings/location`) redirect to the new page and section. A single settings registry (`lib/settings-registry.mjs`) lists every setting with its group, plain-language label, 2–4 synonyms, page, section anchor, and owner-only flag; the search box on the Settings home filters this registry as you type (client-side, no RPC) and jumps to the page and section with the field highlighted. The registry also drives the group pages' section headings and feeds `audit-settings-ui`: a `studio_settings`/`plans` column with a write path that is not in the registry fails the audit. Jargon labels are replaced per the Decision 71 inventory (e.g. "Cycle anchor" → "Pay cycle starts on", "Accuracy cap" → "Ignore GPS readings less accurate than", "Escalate" → "Remind the studio after", "materialised" → "generated"). `booking_window_days` gets ONE editor (Booking & cancellation); the Timetable panel's copy is removed. Studio identity gains a post-onboarding editor: name editable (owner, existing studios RLS); member app address, time zone, currency and country shown read-only with "contact Studiior to change". Managers see owner-only items greyed with "Owner only".

**Non-goals.** No new settings, no behaviour change to any setting, no migration, no new RPC (anon stays EXACTLY THIRTEEN). No change to `/branding` or `/publish` routes beyond linking them from their groups. Decision 70 (team access) is separate.

**Touches.** `app/staff/settings/**` (home, six group pages, redirects), `lib/settings-registry.mjs` (+ `.d.ts`), `components/staff/settings-search.tsx`, `scripts/audit-settings-ui.py` (registry rule), label copy in existing panels, tests.

---

## 72 — Force-commit tells the instructor; headcount pay basis ratified

**Decision.** (a) The per-class pay tier is computed from `greatest(booked_at_cutoff, booked_at_start)` — the headcount at the cut-off or at class start, whichever is higher — which Decision 32 already made live for **every** studio: a member who books after the cut-off raises the instructor's tier, and a late cancel never lowers it. This is ratified as the pay basis for all studios; there is **no** per-studio headcount setting. (b) `force_commit_occurrence` (Decision 22's "Run anyway") queues the existing `core_committed` notice to the **assigned instructor — only if they have an app login** — after a successful commit, carrying `occurrence_id`, so an instructor whose class is forced to run is told it is confirmed. Built the way the other `queue_shift_notice` call sites build the payload; same signature, same ACL (`force_commit_occurrence` is SECURITY DEFINER owned by postgres, so it may call the service-role-only `queue_shift_notice` the way the sweeps do). No new template.

**Non-goals.** No change to rates, tiers, holding pay, bonuses, pay periods, or the run/no-run decision (core minimum at its cut-off, flex minimum at its deadline). No new anon RPC — the anon surface stays EXACTLY THIRTEEN. No data update on hosted.

**Touches.** Migration (re-issue `force_commit_occurrence`, re-assert ACL), the `forceCommit` server action (remove the "notify not possible" note), tests (`guarantee_pay` suite).

---

## 73 — Unpaid bookings: per-member cap, no booking while the free class is pending, and Pay now

**Decision.** Members may book and pay either at the desk or in the app (Decisions 15/16 stand). New studio setting `max_unpaid_bookings` (int, null = no limit = today's behaviour; Reform will set 1): `book_class` returns reason `pay_first` (house style, not a raise) for a member's new app booking that would be unpaid while they already hold that many unpaid bookings; the app shows "Pay for your booked class first, or pay at the desk when you come in." Staff roster bookings are not capped. A paid booking no longer counts toward the cap. A member's free first class (Decision 30) is never unpaid and never counts. While a member's free first class is still provisional (waiting for confirmation), `book_class` and `join_waitlist` return reason `free_first_pending` for any other app booking by that member; the app shows "Your free first class is still waiting for confirmation. You can book more once it's confirmed." Staff roster bookings are not affected. On an unpaid booking the member app shows two options: **Pay now** and **Pay at the desk** (informational). **Pay now** on an unpaid booking opens the studio's public active `drop_in` plan purchase (`/buy/{plan}?return=/class/{id}`) through the existing Xendit plan rail. On activation (`activate_purchase` / `xendit_activate_success_internal`), if the buyer holds unpaid app-booked drop-ins, the new credit is applied to the OLDEST one: the booking is linked to the new membership, the credit is consumed through the existing ledger path, `payment_source` changes from `drop_in` to the membership source, and the booking no longer counts toward the cap. A desk payment (`record_manual_payment`) continues to settle a booking as today. No new Xendit begin function and no `xendit_purchases` column. Editable on Settings → Booking & cancellation; registered in the settings registry.

**Split.** 73a = the `max_unpaid_bookings` cap + the `free_first_pending` guard (`book_class` + `join_waitlist` re-issues, settings panel + registry, app messages, tests). 73b = Pay now (the activation hook applying the credit to the OLDEST unpaid booking, the two-option card on an unpaid booking, the `return` param on the buy flow, tests incl. webhook-replay idempotency: a second activation does not apply twice).

**Non-goals.** No expiry sweep for unpaid holds; no change to Stripe `pending_payment`; no auto-booking after purchase. No new Xendit begin function, no `xendit_purchases` column, no new anon RPC — the anon surface stays EXACTLY THIRTEEN.

**Touches.** 73a: migration (`studio_settings.max_unpaid_bookings`; `book_class` + `join_waitlist` re-issues), member booking card / class-sheet messages, settings panel + registry, tests. 73b: migration (re-issue `activate_purchase` / `xendit_activate_success_internal` to apply a drop-in credit to the oldest unpaid booking — reusing the existing ledger + webhook path), the two-option unpaid-booking card, the `return` param on `/buy/[plan]`, tests.

### Amendment (c) — pay at the desk is earned (Deanna, 2 Nov 2026)

(c) Pay at the desk is earned. Recorded 2 Nov 2026. Pay at the desk is offered to a member only while they have no late cancellation and no no-show on a desk (unpaid drop-in) booking. After one, the option disappears for that member and they pay online when booking. The class page then says: "Pay online to book. Paying at the desk is not available on this account." Staff can restore it from the member's profile with the button "Allow pay at the desk again"; the restore is audited. A studio may instead set desk pay to "First visit only", meaning a member may ever hold one desk booking. Setting lives in Settings → Booking and cancellation rules as "Pay at the desk" with two options: "Earned" (default) and "First visit only". Members list shows a chip "No desk pay" for blocked members. The one-at-a-time unpaid cap (Decision 81b) stays. Instructor walk-ins are unaffected. Cancelling in time keeps the record clean.

---

## 75 — Statements and the checked-in pay basis

**Decision.** (a) Member History becomes an itemised statement: every booking, waitlist, check-in, no-show, cancellation (early / late with class used / studio cancelled with credit returned), purchase, refund, free first class, class rescheduled and instructor-changed event, in time order grouped by month, with the credit movement and a running balance computed from `credit_ledger` (sum of deltas, not the stored column). Filter All / Classes / Credits & payments. The staff member profile shows the same statement (plus `joined` and `message_sent`), replacing the journey timeline's content; `timeline_events` and its triggers are retired in a later follow-up once parity is proven. (b) New table `occurrence_events` (`moved` / `instructor_changed` / `cancelled` / `committed` / `reopened`, before/after jsonb, actor, at), written by `move_occurrence`, `reassign_occurrence`, `cancel_occurrence`, `cancel_occurrences_for_period`, `open_shift`, `assign_occurrences_for_period_run`, `force_commit_occurrence` and the commit path; history starts from launch. (c) Attendance finalisation: new studio setting `finalise_attendance` (boolean, default false; Reform on). When on, at midnight studio time on the day after a class (`finalise_days_after` int default 1), any booking still `booked` becomes `no_show` with `no_show_at` and actor = system, independent of the suspension switch; an instructor reminder of unmarked bookings is queued the morning after the class. Desk-up and the instructor can still mark attendance until finalisation. (d) Instructor pay basis changes from booked headcount (overturns the pay-basis part of Decisions 32 and 72) to CHECKED-IN headcount: for a class that ran, the pay tier uses attended bookings at finalisation; run/no-run, holding fees, flex standby and bonuses unchanged; the pay line is held until finalisation then trued up in place (open period) or as an adjustment (closed period) using the existing machinery. (e) My pay becomes a per-period statement: Open / Closed / Paid chip and total; one line per class "N booked · M checked in · paid on M" with tier and amount; holding fee, bonus, adjustment, cover, cancelled, moved lines; "Something looks wrong" queues a notice to the studio quoting the line; staff Payroll shows the identical statement per instructor; a period-close email carries the statement as a PDF built in the Next runtime. No new anon RPC — the anon surface stays EXACTLY THIRTEEN.

**(f) Attendance truth is `check_ins`, not booking status (75a correction).** Inventory found that instructor/desk scans (`checkInMember`, `scanCheckIn`) write a `check_ins` row but leave the booking `booked`, while `self_check_in` flips it to `attended`; `finalise_attendance_sweep` then no-shows every still-`booked` booking, scanned-in members included. Fix, in this order: every check-in path sets the booking to `attended` (matching `self_check_in`); the sweep treats any booking with a `check_ins` row as attended (flipping it, never no-showing it) before marking the rest no_show; a backfill in the same migration flips historical booked-with-check-in rows to attended. The checked-in headcount everywhere in 75d is `count(distinct member) from check_ins for the occurrence`.

**(g) 75d mechanics.** The pay line is written at commit on today's basis (unchanged) and trued up once more at finalisation on checked-in heads, reusing `snapshot_start_headcount`'s tail exactly (in place while the period is open; an adjustment in next_open_pay_period when closed; idempotent on `basis->>'finalise_of'`). When `finalise_attendance` is OFF for a studio the basis stays `greatest(booked_at_cutoff, booked_at_start)` — pay-on-checked-in is the behaviour of finalisation ON, never a silent cut. At finalisation the pay row's `instructor_id` is re-copied from the occurrence, so an accepted cover is paid for the class they taught; the displaced instructor's row is not duplicated. Holding fees, unmet-minimum pay, cause-based pay and bonuses unchanged. Private/duo/trio flat lines unchanged.

**Superseded for the headcount (20 Nov 2026).** The 75d headcount at finalisation is replaced by 75(j) "pay follows the seat, not the body" below; checked-in heads no longer set the pay line.

**(h) Period close is a human act with a button.** `close_pay_period` stays manual and keeps its refusal while held (unconfirmed) class records exist; 75e adds the button on the staff period page, with the refusal shown as a reason listing the held classes. `pay_settle_on` is what "paid on the 15th / month-end" means in the product; Studiior never moves money. Straggler class records gain `basis.original_period` so the statement can label them; true-up adjustments already carry it. The statement label for both is "from the previous period".

**(i) 75e wires what exists.** `pay_statement` (currently uncalled) is the one statement source for both the instructor My pay page (period picker: Open / Closed / Paid, defaulting to the current period) and the staff per-instructor statement; `instructor_pay_summary` is retired from the page once `pay_statement` carries its fields. Per class line: "N booked · M checked in · paid on M" when finalised, "N booked · awaiting attendance" before; the Decision 32 cutoff/start note moves to the detail line. Conversion bonus lines show the member's first-class date in the detail so a bonus landing in a later period reads sensibly. Wording helpers in `lib/pay-statement.mjs` (new; `pay-copy.mjs` stays Decision 35's). "Something looks wrong" = a mailto to the studio contact email with the line prefilled, no new table.

**Build order.** 75b-1: (f) and (g) — the attendance fix is hosted-urgent and goes first in its own migration. 75b-2: (h) and (i). 75c unchanged (PDF period-close email, after 75b-2). Deanna, 15 Oct 2026.

**Builds.** 75a = (b) + (c) + (a) member statement + staff profile statement. 75b = (d) + (e) instructor statement + staff Payroll statement, built after 9 Nov and before Reform's first period closes 15 Nov. 75c = PDF period-close email + dispute link.

**Non-goals.** No credit-expiry ledger rows (expiry stays silent for now); no change to suspension; no retroactive events before launch.

### Amendment (j): pay follows the seat, not the body (20 Nov 2026)

The pay true-up at finalisation counts the greater of the seats booked at the cut-off and the seats consumed: attended, no-show and late cancelled (after the cut-off) seats all count, because each used the member's credit, class or free class. Seats cancelled on time before the cut-off never count. For a class booked 6 of 6 where 4 attend and 2 no-show, the coach is paid on 6. Pay never drops below the count at the cut-off (Decision 32). No-show tagging itself is unchanged.

Pay lines finalised before this amendment are not recalculated; the studio settled them by hand. The period-close clause (h) above stands unchanged.

---

## 74 — Plan display order and featured plans

**Decision.** `membership_plans` gains `sort_order int` (unique per studio among live plans; new plans append to the end), `featured boolean not null default false`, and `badge text null` (max 24 chars, e.g. "Most popular", "Best value"). The staff Plans list is reorderable by drag and drop (with Up/Down buttons as the keyboard/mobile fallback) and each plan has a Featured toggle and badge field. Everywhere plans are shown to members — the member plans page (`/account/plan`), the class-sheet Buy path, and the public website embed — plans are listed by `sort_order` with featured plans first and visually highlighted (accent border + badge chip). Public visibility rules, prices and buy links are unchanged. Reorder and feature writes go through the existing staff plan write path (owner/manager RLS). No new anon RPC — the anon surface stays EXACTLY THIRTEEN; if the website embed reads plans through one of the thirteen, that function's output gains the three fields.

**Non-goals.** No per-plan images; no scheduling of featured periods; no change to which plans are public.

**Touches.** Migration (three columns + backfill `sort_order` by `created_at` per studio), staff Plans page (drag reorder, Featured, badge), member plans page + embed ordering/highlight, settings registry if any plan-level audit applies, tests.

---

## 52 — Native store apps: one thin shell per tenant (Android TWA + iOS Capacitor)

**Decision.** Each tenant can have two native store listings that are thin shells over its live member web app (`https://{slug}.studiior.app`), so every web deploy is picked up with no store resubmission. First shell: "RPC Pilates Studio" (package/bundle `app.studiior.reformcollective`, SKU `reformcollective`), target live in both stores by 9 Nov 2026. The web app changes only to (1) serve the store-verification files per tenant and (2) let the owner enter the per-tenant store identifiers in Settings. No new anon RPC — the anon surface stays EXACTLY THIRTEEN. Push notifications are deferred: the iOS App ID declares the capability but nothing is wired until after launch. Reuses Decision 51 (manifest/icons), Decision 35 (QR check-in via the existing web camera path), the existing `.ics` routes (add to calendar), Decision 69 (in-app account deletion, required by both stores).

### 52a — Android: Trusted Web Activity + verification files

**Scope.** Per-tenant columns on `studios`: `android_package`, `android_sha256_fingerprints` (text, comma-separated, one or more — Play App Signing cert plus optional upload cert), `ios_team_id`, `ios_bundle_id`; all nullable, owner-editable on a new Settings → Store apps page. Two public route handlers on the member host: `/.well-known/assetlinks.json` and `/.well-known/apple-app-site-association`, host-aware, `application/json`, no auth, no redirect, 404 until the tenant has values. `middleware.ts` matcher excludes `/.well-known` so these paths are never rewritten or session-refreshed. The Android AAB itself is generated by PWABuilder (Play App Signing on) and is not committed; the SHA-256 Play issues after upload is what goes in Settings.

**Non-goals.** No service worker, no Android push, no native Android code.

### 52b — iOS: Capacitor shell (built after 52a ships)

**Scope.** A Capacitor iOS project loading the member URL via `server.url`, iPhone-only, with `NSCameraUsageDescription` (web QR scan keeps working in WKWebView), Associated Domains `applinks:` + `webcredentials:` for the tenant host, Push capability declared but unwired. Review notes present memberships as an in-person physical service (external payment permitted, guideline 3.1.3(e)). The iOS project is generated locally and gitignored for signing; nothing secret is committed.

**Non-goals.** No offline bundle, no native UI, no push sender.

**Status:** settled (52a to build now; 52b after 52a ships). Deanna, 6 Oct 2026.

---

## 69 — Member self-service account deletion

**Decision.** A member can delete their own account from their Profile in the member app, immediately, after a confirmation step. Deletion SCRUBS rather than purges: the member row is kept with name, email, phone and any other personal fields blanked and `deleted_at` set; the auth login is removed; all FUTURE bookings are cancelled through the normal member-cancellation path so seats free up and waitlist promotion fires as usual (no late-cancel penalty applied — the account is gone); all memberships (paid and complimentary) are ended; marketing is unsubscribed; push/device rows if any are removed. Sales history, purchases, refunds, attendance history and signed waivers remain attached to the anonymised row for the studio's accounting and legal records. No automatic refund — refunds remain a staff decision. Staff UI shows "Deleted member" wherever the person appears in history; deleted members are excluded from member lists, search, campaigns and rosters. Refused with a clear message if the same login is also studio staff or an instructor (they contact the studio). Public URL for the Play Data Safety form: `https://{slug}.studiior.app/account/delete` (login required). A confirmation email is sent to the pre-scrub address via the existing Resend path.

**Why.** Both stores require it and it is launch-blocking for Decision 52 — Apple App Review Guideline 5.1.1(v) (an app that supports account creation must let a user initiate deletion from within the app) and Google Play's User Data policy (an in-app deletion path plus a web URL for the Data Safety form). Scrub-not-purge keeps the studio's accounting and legal records intact (sales, refunds, attendance, signed waivers) while removing the person's identity and login.

**Non-goals.** No grace period / undo. No staff-initiated deletion in this decision (staff keep archive). No purge of financial records. No new anon RPC — the anon surface stays EXACTLY THIRTEEN.

**Touches.** Migration (`members.deleted_at` + authenticated `delete_my_account()`), member Profile UI + `/account/delete` page + a public "account has been deleted" page, staff display of deleted members (excluded from lists, search, campaign audiences, rosters/waitlists), one notification template (`account_deleted`), tests. **Status:** settled. **Reuses:** `cancel_booking` (future-booking cancellation + waitlist promotion), `end_membership` (Decision 49), `unsubscribe_marketing` (Decision 50 — called internally, not the anon surface), the Resend notification path, `studios.contact_email` (Decision 65). Deanna, 6 Oct 2026.

---

## 68 — One button per class, four states

**Decision.** Everywhere a member sees a class they can act on — the Book list, the class page, Home's next-class card, My bookings — the class carries ONE button whose label and colour say where they are: **Book** (light accent tint) before booking; **Reserved** (light accent tint, not tappable; tapping opens the class page where Cancel lives) once booked; **Check in now** (solid accent, dark) from `checkin_opens_minutes_before` before the start until `checkin_closes_minutes_after` after it, running the existing `self_check_in` with the phone's location — success flips it to **Checked in** (grey, not tappable); a refusal shows the reason under the button as a sentence, in particular *"You're too far from the studio to check in."* (too_far), *"Your phone can't place you closely enough — try again outside."* (low_accuracy), *"Turn on location to check in, or ask at the desk."* (no_location), *"Check-in opens {N} minutes before class."* (window not yet open). A flex class awaiting confirmation (Decision 21) shows **Waiting for confirmation** in place of Reserved until it is confirmed. When the window closes without a check-in the button reads **Reserved** until the class starts and then the row leaves the upcoming lists (today's behaviour). Waitlisted stays **Waitlisted**; a cancelled class shows the existing cancelled state. The check-in window is per studio and editable on Settings → Booking rules ("Check-in opens {N} minutes before class / closes {M} minutes after"); Reform sets 10 / 30. The printed studio QR and the instructor scan (Decision 35) remain the alternatives; a member checked in by any door shows **Checked in**.

**Why.** The owner wants the Marianatek flow: one button that moves from Book to Reserved to Check in now to Checked in, so a member never has to find the check-in. The geofenced self check-in already exists on Home only; this puts it on every class row with one consistent state machine.

**Where.** `lib/class-button.mjs` (pure: state from booking status, confirmation, window, check-in — node-tested) + `components/member/class-button.tsx` (one component, used by the Book list rows, class page, Home card, My bookings/Also booked); no migration — the window is read from the existing member settings (`checkin_opens_minutes_before`/`checkin_closes_minutes_after`, surfaced by `member_bootstrap`/`studio_member_settings`) and `checked_in` is read per occurrence through the existing `checkins_self_read` RLS policy (each list broadens its bookings read to include `attended` and reads the member's own `check_ins` directly — no new reader, no member insert policy). Settings → Booking rules gains the two window fields (columns exist; nothing edited them before). **Status:** settled. **Reuses:** Decision 35 (`self_check_in`, geofence, reasons), Decision 21 (flex pending states), Decision 55 (times). **No new rule, no new switch**; the window defaults are unchanged. Deanna, 6 Oct 2026.

### Amendment — the Book-list regression proven, and the Check-in tab becomes two doors (6 Oct 2026)

**(1) The Book-list "still reads Book after checking in" bug.** Root cause: `self_check_in` flips the booking to `status='attended'`, and before Decision 68 the Book list's bookings read was `.in('status', ['booked','waitlisted'])` — so once a member checked in (at the door via the printed QR, or anywhere) the booking dropped out of the per-occurrence map, the row fell through to `none`, and it rendered **Book**. Decision 68's build already fixes it (the Book list now reads `['booked','waitlisted','attended']` and reads the member's own `check_ins` for the day), so a checked-in row reads **Checked in** and a booked-not-yet row reads **Reserved**. This amendment PROVES it: a SQL assertion that the member's own session (RLS) returns both a `booked` and an `attended` booking through the Book-list query and the self `check_ins` read (with teeth: the old two-status query misses the attended one), plus node cases that map those rows to `reserved` / `checked_in`. No code change beyond the test if the proof holds; otherwise fixed with it.

**(2) The Check-in tab is two doors.** The member Check-in tab shows two large choices. **Scan the studio code** — tapping opens the camera (the Decision 35 scanner: `BarcodeDetector`, bundled jsQR fallback, no CDN), decodes the printed studio QR's URL and runs the SAME `/checkin/{slug}` flow in-app (resolve the slug → `self_check_in` with the phone's location → the window + geofence + reason sentences), without leaving the app. **Show my code** — the existing personal rotating QR with the 8-character code printed beneath it in large type, for an instructor to scan or type. Camera permission is requested **on tap, never on page load**. The URL→slug extraction is a pure, node-tested helper that accepts ONLY this studio's own member-host check-in URL (`https://{slug}.{member_app_domain}/checkin/{code}` for the signed-in studio) and rejects anything else with *"That's not this studio's check-in code."* "Check in now" on the class row stays the primary path; the tab is the fallback door. **No migration** — reuses Decision 35's scanner, the `/checkin/[slug]` route and `self_check_in`, and the existing personal-code reader. Deanna, 6 Oct 2026.

---

## 57 — Website buy links: one URL per plan, and the member app does the rest

**Decision.** Every one-time plan (`class_pack`, `drop_in`) has a public link on the studio's member host — `https://{slug}.{member_app_domain}/buy/{plan_id}` — that the studio pastes behind the "Buy" button on its own website. A signed-in member who opens it sees the plan (name, price, what it includes, expiry rule) and one **Buy** button that runs the existing Decision 40 checkout (`xendit_begin_purchase` → hosted Xendit checkout → the `/purchase/{id}` confirmation screen). A signed-out person sees the studio's logo and *"Sign in or create your account to buy this plan."* with Sign in / Create account, both carrying `?next=/buy/{plan_id}` so they land back on the plan after sign-in or after the email-confirmation link, exactly as Decision 41 already carries `next`. The page refuses gracefully: a plan that is archived, not for sale, recurring (Part A sells one-time plans only — Decision 40), or belonging to another studio shows *"This plan isn't available online. Ask the studio."* and a link to the plan list; a studio with no connected payment provider shows *"Online payment isn't set up yet — pay at the studio."* **The staff plan page shows the link** with a "Copy website link" button for one-time plans, and for a recurring plan says *"Online buying for recurring plans comes with subscriptions (Part B)."* The signed-out page reads plan details ONLY after sign-in; before sign-in it names nothing more than the URL would reveal (the studio and "a plan") — **no new anon surface**: anon stays exactly thirteen. A `/buy/{plan}` opened by a member who already holds that plan still buys again (a second pack is a legitimate purchase); the page says *"You already have {plan} — buying again adds to it."* when a live membership on that plan exists.

**Why.** Reform's website sells the packs; today the buyer has to find the app, sign in, find the plan, then buy. One link per plan is the whole feature — the checkout, the account creation and the confirmation already exist and are proven (Decision 40 amendments 1–9, Decision 41). Not reading the plan anonymously is deliberate: the alternative is a fourteenth anon surface for a convenience the website already provides (it shows the price).

**Where.** `app/member/buy/[plan]/page.tsx` (reusing `app/member/account/plan/buy.tsx`'s `BuyPlan` button), `app/member/login` / `signup` (already carry `next` — verified; the login↔signup cross-links now preserve it too), `app/staff/plans/[id]/page.tsx` (link + copy button), `lib/member-urls.mjs` (the `/buy/{plan}` path/url builder, node-tested) composed with `memberOrigin(slug)` from `lib/tenant.ts`. The buyability predicate is reused exactly from `/account/plan`: `xendit_enabled` AND `type ∈ {class_pack, drop_in}` AND `visibility='public'` AND `status='active'`; `next` is validated by the existing `safeNext` (relative-only, rejects `//host`/absolute/backslash/control/empty). **No migration** — everything reuses Decision 40 (`xendit_begin_purchase`/`buyPlan`, `xendit_enabled`), Decision 41 (`next`, `safeNext`), Decision 51 (`studio_by_slug`/`anonStudio` for the signed-out frame). **Status:** settled. Deanna, 4 Oct 2026.

**Follow-up (migration 235, 20260832350000).** A capped plan that is full now refuses a NEW place online at `xendit_begin_purchase` (PT409 "{Plan} is full.", counting `plan_seats_taken` under `seat_caps_enabled`, the desk's rule) and both buy surfaces hide the Buy when full — `/buy/{plan}` shows "This plan is full — ask the studio" and `/account/plan` respects `on_limit_reached` (`hide` omits the card, `staff_only` shows the sentence). A renewal (recurring plan the member already holds live) is never cap-gated; the webhook keeps its Decision-40 cap bypass (money captured), so a checkout begun while a place was free still activates and the studio goes one over (shown as `is_over`). Anon stays thirteen. Deanna, 6 Oct 2026.

---

## 67 — Automatic renewal with a saved card

**Decision.** (a) Deferred. Automatic renewal of a recurring membership with a saved card (Xendit Subscriptions) is a per-studio switch, to be built once a studio is on its own Xendit account — a saved card or subscription cannot move between Xendit accounts (Decision 66). Until then, online recurring plans renew by hand, one period at a time (Decision 66).

(b) Recorded 3 Nov 2026, wording amended 3 Nov 2026. When a studio's online payments settle to an account under a different legal name, the member is told before they leave for Xendit. studio_settings.payee_notice_name text null, registered; set in Settings → Payments as 'Payment processor name shown at checkout' with the help line 'Leave blank if payments settle to the studio's own account.' The notice text is exactly: 'Note: Card and GCash payments for {studio_name} are processed by {payee_notice_name}.' (one sentence, nothing after it; a trailing period on the stored name is stripped so the sentence's own period never doubles). The notice shows on every screen that sends a member to Xendit: the class checkout and its pay sheet, Account → Plans (once, under the title, above the plans), and the shop purchase step. Blank means no line. Reform sets it to 'DSV Digital Management Corp.' until the keys move to RPC's own Xendit account.

---

## 66 — Recurring plans online, one period at a time

**Decision.** A member can buy a **recurring** plan (e.g. Unlimited Monthly) in the app or from its website link (Decision 57) as a **single period**: a one-time Xendit Payment Session for one period at the plan's price, exactly like a pack purchase (Decision 40 Part A). No card is saved, no Xendit subscription is created; `activate_purchase` creates the membership with `auto_renew = false` and the period ending on `current_period_end`. **Renewing is the member's action:** from seven days before the period ends, and while `past_due` inside Decision 4's grace, the plan screen shows *"Your {plan} ends {date} — Renew for another {month/period}"* → the same one-time checkout; a successful renewal **extends the existing membership by one period from its current end** (never a second membership, never a gap; credits reset per Decision 3). A `membership_expiring` email goes once, seven days before the end, with the Renew link; the existing past-due handling (grace, then expiry) is unchanged. Staff see *"Online · one period at a time · ends {date}"* on the member page and each renewal shows as a Sales row flagged Renewal. Desk-sold recurring memberships are unchanged. **Automatic renewal with a saved card (Xendit Subscriptions) is a later decision (67)** and will be a studio switch; until then this is the only online path for recurring plans. The buy page's "Online buying for recurring plans comes with subscriptions" sentence is retired; a recurring plan's website link works like a pack's.

**Why.** Reform wants to sell the Unlimited Monthly online now but will move to its own Xendit account soon, and a saved card or subscription cannot be moved between Xendit accounts. Single periods have nothing to migrate: when the new account is connected, the next renewal simply runs through it.

**Where.** `xendit_begin_purchase` admits recurring plans (one period) and, when the member already holds a live/`past_due` membership on that plan, stamps the new `xendit_purchases.renews_membership_id` (the renew path, decided at begin so the webhook / belt / reconcile all extend rather than create). `xendit_activate_success_internal` re-issued: a purchase carrying `renews_membership_id` (and whose membership is still active/past_due) **extends** via `advance_membership_period_run` (a new unguarded `_run` twin of `advance_membership_period` — the anon webhook is neither desk nor service context at runtime, so it cannot call the guarded wrapper, the amendment-9 trap; the guarded `advance_membership_period` becomes a thin wrapper over it, so the desk path is byte-unchanged) instead of `activate_purchase`; if the membership has drifted (cancelled/expired/frozen) it falls back to a fresh `activate_purchase`. `advance_membership_period_run` extends from `coalesce(current_period_end, now())` (the OLD end — an early renewal never shortens the period, Decision 3 resets credits), and a `past_due` renewal is allowed and lands `active`. A new `sweep_membership_expiring` (daily cron) queues `membership_expiring` once per period (dedupe on the membership + period-end date) for a recurring, `auto_renew=false`, non-subscription membership whose end is within 7 studio-local days; `notification_wanted` is untouched (an unlisted template sends). `sales_history` drop+recreated to add `is_renewal` (the shown payment's membership has an earlier succeeded payment — no change to its one-row-per-membership shape). `lib/plans` gains `isOnlineBuyable` (class_pack / drop_in / trial / recurring) — the three buy surfaces (`/account/plan`, `/buy/[plan]`, the staff plan page's website link) key on it; `isOneTimePlan` keeps its literal meaning. `sweep_membership_periods`'s treatment of an `auto_renew=false` membership at period end is **unchanged**: it marks it `past_due` (it does not read `auto_renew`); grace and the existing expiry handling are untouched (Decisions 3/4). UI as above. **Status:** settled. **Reuses:** Decision 40 (checkout/webhook/belt/reconcile), 49 (Sales, actions), 57 (website link), 62 (one-time predicate), 3 (no rollover), 4 (grace). **No setting** — this is the only online recurring path until Decision 67. Deanna, 5 Oct 2026.

---

## 65 — Replies go to the studio

**Decision.** A studio sets a **Reply-to address** in Settings → Branding (the "how members see it" group). When set, every email Studiior sends on the studio's behalf — booking, reminder, waitlist, account, membership, instructor and campaign mail — carries `Reply-To: {Studio name} <{email}>`; the From address stays `{Studio name} <notifications@{from_domain}>` (or the marketing domain for campaigns, Decision 50). When empty (default), emails carry no Reply-To, exactly as today. The address is validated as an email on save. Platform emails to the studio owner (billing, Studiior account mail) are unchanged.

**Why.** Members reply to booking emails. With no Reply-To, those replies land in Studiior's notifications inbox and the studio never sees them. Reform's replies belong at its own inbox.

**Where — this was ALREADY built and only needed the display name.** The reply-to has been driven by **`studios.contact_email`** (migration 034, nullable, null = no header) since before this decision: `render_notification` returns `reply_to = s.contact_email`, `deliver_notification` passes it, `send_via_resend` puts `reply_to` in the Resend body for every template. The Branding form already exposes `contact_email` with email validation ("…a member who hits reply…"). So Decision 65 adds **no column** (it reuses `contact_email` — a separate `reply_to_email` was considered and rejected as a duplicate of a column that already does exactly this) and **no UI** (the field and its validation exist). The ONLY gap was that the header carried the bare email; the one change is `send_via_resend` re-issued (`create or replace`, signature and ACL unchanged) to wrap it as `{p_from_name} <{email}>` — the same name wash the From header uses — idempotent against an address that already carries a `<…>`. **Status:** settled. **Reuses:** migration 034 (`contact_email` + the reply-to plumbing), the one transport, Decision 50 (`notification_envelope_domain`), Decision 51 (Branding group). **Off by default:** `contact_email` null → no Reply-To; `all_off` asserts null. Deanna, 5 Oct 2026.

---

## 63 — Merchandise: inventory, desk sales, and in-app purchase with pickup at the studio

**Decision.** A studio can sell things that are not classes. **Products** (Selling → Shop, manager-up to edit, desk-up to sell): name, short description, photo (uploaded, Decision 60's pattern, public bucket `product-photos`), price, **stock on hand** (a number, or "not tracked"), a low-stock threshold, active/archived, display order. Sizes and colours are separate products ("Grip socks — S"), because that is how stock is counted. **Two ways to sell.** (1) **At the desk:** staff pick the product, quantity, optionally the member, and the payment method (cash / GCash / card at the terminal) — `record_product_sale` writes one `payments` row linked to a `product_orders` row, decrements stock, and marks the order collected. (2) **In the app:** the member app gains a **Shop** (a Home card and an Account entry → `/shop`) listing active products with photo, price and "N left" / "Sold out"; tapping Buy with a quantity starts the **existing Xendit checkout** (Decision 40: one-time payment, hosted checkout, the `/purchase/{id}` confirmation screen); stock is **reserved when the checkout starts** and released if the checkout fails, is cancelled, or expires (the existing 2-hour reconcile sweep); on payment the order becomes **Paid — collect at the front desk**, the member is emailed, and the desk sees it under Shop → To collect, where staff tap **Collected**. The member sees their orders and status under Account → My orders. If the studio has no online payment provider connected, the shop still shows the products with "Ask at the front desk" instead of Buy. **Money.** A merchandise payment is a `payments` row like any other: the dashboard's "Where it came from" gains **Merchandise**, Sales history shows product sales with the product name and gains a Merchandise filter, `sales_totals` includes them, refunds go through the existing `record_refund` with a **"Put it back in stock"** tick. Merchandise never touches memberships, credits, bookings, guarantees or instructor pay. Low stock shows a line on the dashboard ("Grip socks — S: 2 left"). **Not in V1:** a public website shop (it would need a new anonymous surface — the website links to the app's shop instead), shipping, carts with several products, discounts.

**Why.** Studios sell socks, water, towels, merch; today that money either goes untracked or through a note on a drop-in. Members already pay through the app, the studio already has a sales record and refunds — merchandise is a products table, a stock count and two sell paths on top of what exists.

**Where.** 63a: `products`, `product_orders` (+ `stock_movements` ledger: sale / restock / adjust / refund_restock / reserve / release), `record_product_sale`, `adjust_stock`, `mark_order_collected`, `product_low_stock`, the `product-photos` bucket + policies, Sales/dashboard readers re-issued for the Merchandise category, staff Shop screens, the member `/shop` read-only listing + My orders. 63b: `xendit_purchases.product_order_id` (nullable; CHECK exactly one of plan_id / product_order_id), `xendit_begin_product_purchase` (member-guarded; reserves stock), `xendit_webhook` + `xendit_activate_success_internal` + `xendit_fail_purchase_internal` + `xendit_reconcile_sweep` + the owner "check pending" path re-issued to branch on a product order (paid → order paid + payments row + stock movement + email; failed/expired → release the reservation), the member Buy flow and `/purchase/{id}` wording for a product, the `product_order_paid` template. The merch payment is tagged by a nullable `payments.product_order_id` FK — a payment points at what it paid for, exactly as `membership_id` / `booking_id` already do — so `dashboard_revenue`'s `by_source` CASE gains a `'merch'` branch (checked first), `sales_history` UNIONs merch rows (plan_type `'merch'`, the product name), `sales_totals` includes merch payments, and `record_refund` is drop+recreated 4-arg (`+ p_restock boolean default false`). A merch purchase **rides the existing `xendit_webhook`** — no new anon surface; anon stays EXACTLY THIRTEEN. **Status:** settled. **Reuses:** Decision 40 (checkout/webhook/belt), Decision 49 (Sales, `record_refund`), Decision 60 (photo upload), Decision 56 (dashboard). **Inert by default:** a studio with no products sees no Shop anywhere (the member Home card and Account entry appear only when at least one active product exists). Deanna, 5 Oct 2026.

---

## 64 — Removing and re-issuing an instructor's app login

**Decision.** On an instructor's page, a manager-up sees the login line — *"App login: {email} · signed in {d Mon} / never"* — with **Remove app login**. Removing it: detaches the login from the instructor (the teaching record, its classes, availability, pay and history are untouched), marks the studio-staff row for that email as removed so it can no longer sign in to this studio's apps (sessions stop working on the next request), withdraws any pending invite, and writes an audit row. The instructor then shows "no app login yet" and **Invite** is available again with any email, including a different one. Removing a login never deletes an account at the platform level (the person may be a member or staff elsewhere); it only ends their access to this studio as an instructor. A manager cannot remove their own login this way (PT409 *"You can't remove your own login here."*). The same control exists for staff rows under Settings → Team where it does not already.

**Why.** Reform's first instructor login was created against a test alias; the owner now needs it on the instructor's real email, and there was no way to unlink the old one. Instructors also leave and come back with new addresses.

**Where.** Migration (`20260832280000`): `remove_instructor_login(p_instructor_id)` (manager-up; sets `instructors.staff_id = null`, `studio_staff.status = 'removed'` + `removed_at` (column added here), cancels the pending `studio_invites` for that instructor, `audit_logs` `instructor.login_removed`); refuses not-manager / cross-studio (PT403), no login (PT409 *"{Name} has no app login."*), own login (PT409). **Security fix:** `is_this_instructor` ignored `studio_staff.status` (it checked only `user_id = auth.uid()`), so a removed login still passed the self-guard on `instructor_week` / `instructor_open_classes` / `cover_available_to` and ~20 other readers — re-issued to filter `status = 'active'` (one function, every caller fixed). `auth_role_in` / `auth_instructor_id` / `instructor_user_id` / `my_instructor` already filter `status = 'active'`, so manager/desk guards, the instructor-identity guards and the session context already deny a removed row. `invite_instructor` re-issued to reactivate a previously-removed staff row of the same email (the `studio_staff` email index is not partial) so a same-email re-invite does not conflict; a different email just inserts a new row. UI: `app/staff/instructors/[id]` login line + Remove (confirm naming the email) + Invite. **Status:** settled. **Reuses:** the invite flow (Decision 45/41), `studio_staff.status`. Deanna, 5 Oct 2026.

---

## 62 — An intro offer is bought once per person

**Decision.** A plan of type `trial` (the studio's intro offer — e.g. Reform's "Intro Offer", 3 classes valid 14 days) can be bought **once per member, ever**, by any route: the website buy link, the member app, the Xendit checkout, or a staff manual sale. The check is in the database: a member who has ever held a membership on ANY trial plan of the studio (any status — active, expired, cancelled, refunded) is refused with the sentence *"The intro offer is for first-timers — you've had yours. Choose a pack or membership instead."* (PT409). The member app and the `/buy/{plan}` page show the same sentence in place of the Buy button; the staff manual-sale screen shows it in place of the plan option. A **trial plan is a one-time plan** for Decision 57: it has a website link, the staff plan page shows it, and `/buy/{id}` sells it. A refund of a trial does not restore eligibility (a refund is not an un-purchase; staff can grant a complimentary membership if they want to make an exception — Decision 61).

**Why.** An intro offer priced below the packs exists to bring a new person in once; without the rule it is simply the cheapest pack. The owner stated the rule as one per person.

**Where.** Migration: `activate_purchase` refuses a second trial for the member (before any membership/credit write — a comp grant on a non-trial plan is never touched, so Decision 61 is unaffected); `xendit_begin_purchase` admits `trial` as a one-time plan and refuses early with the same sentence so no checkout session is created; `member_bootstrap` exposes `trial_used boolean` for the member-app UI. `lib/plans` gains `isOneTimePlan` (class_pack / drop_in / trial — the single predicate `/account/plan`, `/buy/[plan]` and the staff plan page share) and `INTRO_USED_SENTENCE`. The staff manual-sale screen passes `trial_used` and shows the sentence when a used trial is picked. **Status:** settled. **Reuses:** Decision 12 amendment (trial = pack), Decision 40, Decision 57, Decision 61. **No setting; applies to every studio** (a studio without a trial plan is unaffected). Deanna, 5 Oct 2026.

**Note (20 Nov 2026).** The refusal sentence loses its em dash: "The intro offer is for first-timers and you have had yours. Choose a pack or membership instead." The app and the database use the same words.

---

## 61 — Complimentary memberships are granted, not sold

**Decision.** A manager-up can **grant a complimentary membership** to any member from the member's page: *Grant complimentary → plan (any active plan, usually a staff-only "Complimentary" plan the studio creates once) → until (a date, or "until I end it") → reason (required, e.g. "owner", "studio manager", "ambassador")*. The grant creates a membership with `complimentary = true`, **no `payments` row**, status active, credits per the plan (unlimited for a recurring plan, the pack size for a pack), and for a recurring plan it **renews itself each period with no payment due** until its end date or until staff end it (the existing End action). A complimentary membership is **excluded from every money figure**: dashboard revenue, "memberships sold", Sales history and totals, `sales_totals`, the revenue narrative; the member's plan line and the Members list show a **"Complimentary"** chip. **Everything about attendance is unchanged**: a comp member books with their membership like anyone else, counts toward the core/flex minimum and the instructor's per-head pay (Decision 22 — a person in the room is a person in the room), takes a seat, gets reminders, is subject to late-cancel rules. A comp membership can be ended, frozen or extended with the existing actions; it can never be "marked paid" or refunded (those buttons are hidden for it). The member sees it in the app as their plan, named as the plan is named, with no price. Grants are audited (`membership_events` kind `complimentary_granted` with the reason and who granted).

**Why.** The owner, the studio manager and a few friends of the studio train for free, ongoing. Faking that with a ₱0 payment on a staff-only plan would count as sales on the dashboard the owner is about to start trusting, and a ₱0 recurring plan would still fall into the payment-due sweep. A grant is the honest shape: no money, no sale, a real membership.

**Where.** Migration 224 (`20260832240000`): `memberships.complimentary boolean not null default false` + `complimentary_reason text`; `grant_complimentary_membership(p_member_id, p_plan_id, p_ends_on date default null, p_reason text)` (manager-up; reuses `activate_purchase` for the membership + credits with NO payment row, then stamps `complimentary`/reason/end date and audits). The comp's end date is stored in `expires_on` (same column packs use). `sweep_membership_periods` re-issued so a comp recurring membership is NEVER marked `past_due` and instead rolls to the next period (via `advance_membership_period`), or is ended when its `expires_on` passes — no money ever due. The money readers that go through `payments` already exclude a comp naturally (`studio_revenue_between`, `dashboard_revenue` revenue, `sales_totals` gross); the two that count `memberships` rows are re-issued — `dashboard_revenue.memberships_sold` and `sales_history` exclude `complimentary` (so `sales_totals.count`, which reads `sales_history`, follows). `member_plan_overview` re-issued (drop+recreate) to carry the `complimentary` flag for the chip and the list filter. `mark_membership_paid` + `refund_membership` re-issued to refuse a comp (PT409 "This membership is complimentary — there is nothing to pay or refund."). UI: member-page Actions row gains **Grant complimentary**; the comp chip (`components/state-chip.tsx`) on the member page and Members list; Mark paid / Record refund hidden for a comp; the member app plan screen shows the plan with no price line; the Members plan filter gains "Complimentary". `membership_events.type` is plain text, so `complimentary_granted` needs no enum change. **Status:** settled. **Reuses:** Decision 49 (membership actions, `member_plan_overview`, Sales), Decision 12 (credits), Decision 22 (pay from bookings — untouched). **Decision 18 untouched. Inert by default:** no studio has a comp membership until a manager grants one. Deanna, 4 Oct 2026.

---

## 60 — An instructor's photo is uploaded, not linked

**Decision.** The instructor form (staff, manager-up) replaces the "Photo URL" text field with **Upload photo** (PNG/JPEG/WebP; the browser shrinks the image to a centred square of at most 800 px before upload, so a phone photo just works) plus **Remove**. The instructor portal's **Me** page gets the same control, so an instructor can upload their own photo. Files live in a new **public** storage bucket `instructor-photos` under `{studio_id}/{instructor_id}/{timestamp}.{ext}`; the saved public URL goes into the existing `instructors.avatar_url`, so every reader that already shows the photo — the member booking list and class page, the Home card, the instructor roster, the public schedule and the website embed — shows it with no change. A previously pasted external URL keeps working until replaced. Writes are allowed to a manager of that studio or to the instructor themselves (storage policies keyed on the path's `studio_id`/`instructor_id`); anyone may read (the photo is public by design — it is on the studio's website). Removing clears `avatar_url` and deletes the object. Limit 5 MB before shrinking; the stored file is typically well under 200 KB.

**Why.** The owner was asked to paste a URL for each instructor's picture, which means hosting it somewhere else first. Members and the website already show the photo; the missing piece was only a way to put the file in.

**Where.** Migration 216 (`20260832210000`): the `instructor-photos` bucket + four storage policies (insert/update/delete for a manager of the path's studio OR the instructor themselves; select public). No function is created or re-issued. `lib/image-shrink.mjs` (canvas shrink + the pure `squareCrop` box maths, node-tested) and a shared `components/instructor/photo-upload.tsx`; `app/staff/instructors/form.tsx` loses the URL field (and `saveInstructor` stops writing `avatar_url`, so saving the details never wipes the photo) with the control on the edit page via `app/staff/instructors/actions.ts` (`uploadInstructorPhoto`/`removeInstructorPhoto`); the portal screen is `app/member/instructor/me/page.tsx` with `app/member/instructor/me/actions.ts` (`uploadMyPhoto`/`removeMyPhoto`). **The self-branch does not call `instructor_user_id`** — that function is not granted to `authenticated` (would be a new unguarded data-returning surface), so the policy inlines the `instructors`→`studio_staff` join under RLS visibility plus `auth.uid()`, exactly the member-avatar policy pattern; an instructor-with-login is staff, so their own rows are visible and nobody else's path matches. The existing `instructors_self_update` RLS already lets an instructor set their own `avatar_url`, so no self-update function is added. **Status:** settled. **Reuses:** migration 450000's member-avatar upload pattern and `uploadLogo`'s server-action-takes-a-File shape, `components/member/avatar.tsx`, Decision 51's public-instructor-name rule (unchanged). **Decision 18 untouched. No settings, nothing to switch.** Deanna, 4 Oct 2026.

---

## 59 — The monthly schedule email states the classes and the cover rule, and asks for confirmation only when confirmations are on

**Decision.** The `month_roster` email that `publish_month` sends each instructor (Decision 25) has two versions chosen by `studio_settings.assignment_confirmations`. **Confirmations off (Reform):** subject *"Your {month} schedule at {studio}"*; body: *"Hi {name}, here is your {month} schedule at {studio} — {count} classes: {roster}. If you can't make a class, ask for cover in your instructor app at least {hours} hours before it starts — you can ask a colleague directly and they confirm from their phone. Open your schedule: {href}"*. No "confirm", no "flag", no `roster_confirmations` ask shown. **Confirmations on:** today's wording stays, with the cover sentence added after the roster. `{hours}` is the studio's `cover_escalation_hours` (Reform: 12) — one number for "how late is late", not a second setting. **Re-send.** The staff Publish page gains, on a published month, **"Send this month's schedule to instructors"** (manager-up): one email per instructor with a login and at least one class that month, the same template, keyed per send so it CAN be sent again (the publish-time send stays once-per-month); the sentence returned is *"Sent to N instructors. M have no login yet: {names}."* Instructors without a login are listed, never silently skipped. The instructor app's Home shows the same cover sentence under the next-week card for a published month. Nothing changes in what an instructor must do: with confirmations off their only actions remain *Ask for cover* (and *Take this class*).

**Why.** The owner scheduled November from availability her instructors gave on paper; she does not want them re-confirming each class, she wants them told their schedule and the one rule — ask for cover in time, and ask a colleague. The email already existed but said "please confirm" regardless of the switch, and it is sent only at publish time, which at Reform happened before most instructors had logins.

**Where.** Migration 215 (`20260832200000`): two templates (`month_roster` re-issued with the cover sentence + `{hours}`, and a new `month_roster_plain` for the off version — keeps `publish_month`'s payload simplest, one picked by the switch); a shared `month_roster_lines(studio, month)` internal (the per-instructor roster build, now through `fmt_clock` not raw `HH24:MI`) so `publish_month` and the new `resend_month_roster(studio, month)` (manager-up, re-send key `month_roster_resend:{instr}:{month}:{epoch}`) do not duplicate the roster SQL; `publish_month` re-issued to pick the version + pass `hours`; `my_month_roster` re-issued with a `confirmations_on` flag so the portal hides the "confirm the month" prompt when off; `notification_ics` re-issued to attach the month `.ics` to the plain version too. `app/staff/publish/*` (the button + sentence, and the staff confirm-tracking gated on the switch), `app/member/instructor/{page,month}.tsx`. The `roster_confirmations` row is still written (it carries `classes_at_notify` for "added since" and feeds Decision 41 carry-forward); the switch gates the PROMPT, not the record. **Status:** settled. **Reuses:** Decision 25 (`month_roster`, `roster_confirmations`), Decision 38 (the switch), Decision 58 (directed cover), Decision 18. **Inert by default:** a studio with confirmations on sees today's email plus one sentence. Deanna, 4 Oct 2026.

---

## 58 — The instructor app opens on the next week they teach, asks for nothing when confirmations are off, and lets an instructor ask a named colleague for cover

**Decision.** (1) **Next teaching week.** *My schedule* opens on the current studio-local week when it holds a class for this instructor; otherwise on the first future week that does, with the line *"Your next class is in the week of {d Mon}."* above the list; *Earlier* / *Later* still step one week, and when the instructor has no future classes at all the current week shows today's empty state. Home's "this week" card follows the same rule (it names the next week when this one is empty). (2) **Confirmations off = nothing to confirm.** When `studio_settings.assignment_confirmations` is off, the instructor portal shows no "needs your confirmation", no "Confirm week", no "Confirm all / Confirm / Hand back", and no confirmation emails are sent — including for requests that were created while the switch was on: `instructor_assignment_requests` returns no rows while the switch is off, the week confirmation sweep sends nothing, and the staff Schedule/Assign panel shows no "unconfirmed" marks. Turning the switch back on resumes exactly where it left off (nothing is deleted). Classes assigned while the switch is off are simply on the instructor's schedule; the instructor's only actions on a class are *Ask for cover* and (where enabled) *Take this class*. (3) **Cover from a named colleague.** *Ask for cover* gains an optional *"Ask someone in particular"* picker listing the studio's other active instructors with a login; choosing one sends the cover request to that person alone (`cover_available` email + the portal's Open classes list shows it to them as *"{Name} asked you to cover {Class} · {day} {time}"* with **Confirm I'll cover** / **Can't**). If the named colleague declines, or has not answered after the studio's `cover_escalation_hours`, the request opens to everyone exactly as today. **What makes it final is unchanged** (Decision 18): the colleague's confirm is an acceptance that staff approve with one tap (*Shifts → Cover*), **or**, when the studio has `cover_auto_accept_enabled` on, a **directed** acceptance is final at once whatever the lead time — the two instructors have already agreed, and the studio chose the switch; an everyone-cover keeps today's auto-accept rule (close-to-class only). The requester is told when it is covered; the original instructor stays on the class until then.

**Why.** Reform's instructors gave their November availability on paper and the owner scheduled from it; asking them to confirm each class again is noise, and the setting that says so must actually silence the app. The app opened on an empty October week and hid November behind five taps. And instructors arrange cover between themselves in person or on chat — the app should record that agreement and let the studio approve it, not pretend the agreement did not happen.

**Where.** Migration 214 (`20260832190000`): `instructor_assignment_requests` re-issued to return nothing when the switch is off (`series_confirmation_summary` too, for the staff series page); `sweep_week_confirmations` re-issued to skip a studio with the switch off; both `instructor_week` overloads gain a top-level `confirmations_on`; `instructor_next_teaching_week(instructor, today)` reader; `instructor_colleagues(instructor)` reader (other active instructors with a login); `cover_requests.asked_instructor_id` + the `accepted_pending` status (CHECK widened — `status` is text, not an enum, so no enum migration); `request_cover(p_occurrence_id, p_reason, p_ask_instructor_id)` (signature change → drop + recreate, ACL re-asserted); `accept_cover` re-issued (directed + auto-accept → final, close-enough bypassed; directed + auto-accept off → `accepted_pending`, staff told `cover_needs_approval`; a non-asked instructor is refused while directed); `decline_directed_cover(request)` for the colleague's *Can't* (clears the ask, opens to everyone, tells the requester); `sweep_cover_escalations` re-issued (a directed request past the hours opens the same way); `instructor_open_classes` re-issued (directed asks to THIS instructor returned as `directed_covers`; `cover_available_to` excludes directed-to-others); `approve_cover_request` re-issued to accept an `accepted_pending` row; two templates (`cover_needs_approval`, `cover_colleague_declined`). Portal: `app/member/instructor/{page,schedule,shifts,actions-ui,actions}.tsx`; staff: `components/schedule/{calendar,block-panel}.tsx` (hide the confirmation marks + the "already confirmed" tick when off), `app/staff/shifts/cover/{page,form}.tsx` (approve an agreed cover). **Status:** settled. **Reuses:** Decision 38 (confirmations), Decision 18/54 (cover, Open classes), Decision 45 (links), Decision 55 (fmt_clock). **Off by default:** the picker exists for every studio (it is a request, not a setting); auto-accept stays off unless the studio turns it on; `all_off` unchanged. Deanna, 4 Oct 2026.

### Amendment — the picker shows every instructor, and a directed ask is a full flow (Deanna, 5 Oct 2026)

**The picker lists every active instructor of the studio**, not only those with a login; a colleague without a login appears greyed as *"{Name} — no app login yet"* and cannot be chosen (the request would reach nobody). **A directed ask sends its own email**, `cover_asked`: subject *"{Requester} is asking you to cover {class} on {day d Mon}"*; body: *"Hi {name}, {requester} can't make {class} on {day d Mon} at {time}{ in {room}} ({booked} booked) and is asking you to cover. {reason line if given}. Confirm in your instructor app: {href → /instructor/shifts}. If you can't, tap Can't there and it opens to everyone."* — never the generic "whoever takes it first" template. **When the colleague confirms**, the requester is emailed `cover_asked_confirmed` (*"{Name} is covering {class} on {day} — you're off it."* when auto-accept made it final, or *"{Name} agreed to cover {class} on {day}; the studio will confirm."* when it awaits approval) and the studio gets the existing staff notice; when the colleague taps Can't or the escalation opens it, the requester is emailed `cover_asked_declined` (*"{Name} can't cover {class} on {day} — it's now open to everyone."*). The in-app card on the colleague's Open classes (Decision 58) is unchanged; the roster page's sentence under Ask for cover reads *"You stay down to teach it until a colleague confirms or the studio arranges cover."* and, when auto-accept is on, adds *"If the person you ask confirms, it's theirs."* **Decision 18 untouched** — nothing new makes a cover final; only staff approval or `cover_auto_accept_enabled`. `request_cover` refuses a no-login colleague with PT400 *"{Name} doesn't have an app login yet — ask the studio to invite them."* **Where.** Migration (`20260832270000`): `instructor_colleagues` re-issued to return all active instructors with `has_login boolean` (drop+recreate, a `returns table` column change); templates `cover_asked`, `cover_asked_confirmed`, `cover_asked_declined`; `request_cover` directed branch queues `cover_asked` (class name, day, time, room, booked count, reason, requester name, href); `accept_cover` directed branches queue `cover_asked_confirmed` to the requester (the right sentence for auto-accept vs pending); `decline_directed_cover` and the escalation sweep queue `cover_asked_declined` to the requester. All re-issued from newest; ACLs kept.

---

## 50 — Email campaigns: the studio writes to a filtered group of members, with consent and a working unsubscribe

**Decision.** A manager-up **Campaigns** screen (Selling → Campaigns) lets the studio write one email — subject + body, plain text with blank-line paragraphs, the studio's existing email frame — and send it to an **audience** chosen with the same filters the Members page already has: plan state (everyone / on a plan / expiring / expired / free class only / no plan), health band, and "joined in the last N days". The audience count is shown live before sending and is recomputed at send time. **Consent is the member's `marketing_opt_in` flag and nothing else**: a member who has not opted in is never a recipient, whatever the filter says; the audience count is the opted-in count. Every campaign email ends with a footer — *"You're receiving this because you said yes to news from {Studio}. Unsubscribe"* — and the Unsubscribe link works for a signed-out person in one tap: it sets `marketing_opt_in=false` and stamps `marketing_unsubscribed_at`, shows *"You've been unsubscribed from {Studio} news. Booking emails still arrive."*, and never touches booking/reminder/waitlist mail. A campaign is **Draft → Scheduled → Sending → Sent**; "Send a test to me" emails the signed-in staff member only; "Send now" or "Schedule for {date} {time}" enqueues one `notifications` row per recipient (template `campaign`, dedupe `campaign:{campaign}:{member}`) and the existing worker (`send_due_notifications`) delivers them exactly as it delivers booking mail — the campaign shows sent / failed counts from those rows. A Sent campaign is read-only; **Duplicate** makes a new draft. Front desk and instructors never see Campaigns. **No AI drafting in v1** (Business Rules §11 — nothing AI-written sends itself; there is no composer assist at all, the owner writes it). No open/click tracking in v1 (that needs provider webhooks — a later amendment). Campaigns send from the studio's name at the SAME verified domain transactional mail uses (`notification_config.from_domain`), via a NEW config row `marketing_from_domain` that defaults to `from_domain`, so moving marketing to `mail.studiior.app` later is a Resend verification plus one config row, not a code change.

**Why.** The owner asked for "an email to filtered members, like Mailchimp". Members already carry a consent flag and the studio already has a working, verified email pipeline with a worker, retries and provider ids — a campaign is one more sender into that queue, not a second mail system. Consent-only sending and a one-tap unsubscribe are what keep the studio's booking mail out of spam folders (and are the law in most places members live).

**Where.** Migration 212: `campaigns`, `campaign_recipients` tables (manager-up RLS), `members.marketing_unsubscribed_at` + `members.marketing_token` (uuid, default gen_random_uuid(), unique), `campaign_audience(studio, filter jsonb)` (manager-up reader, count + ids), `send_campaign(campaign, when)` / `send_campaign_test(campaign)` (manager-up writers), `campaign_status(campaign)` (reader), `unsubscribe_marketing(token)` (**anon — the thirteenth**), the `campaign` notification template, `marketing_from_domain` config row. `app/staff/campaigns/*`, `app/member/unsubscribe/[token]/*`, `lib/nav.ts`. **Status:** settled. **Reuses:** migration 400000 notification delivery (worker, Resend, `notification_wanted`), Decision 49 `member_plan_overview` (plan_state), the Members health band, Decision 33 (year in dates). **Inert by default:** a studio that never opens Campaigns sends nothing; a member who never opted in receives nothing. Deanna, 3 Oct 2026.

---

## 56 — The dashboard shows recent bookings and cancellations, and suggests core/flex tier changes from real demand

**Decision.** Two additions to the owner's dashboard, both read-only views over data that already exists. (1) **Recent bookings.** A "Recent bookings" block lists the newest bookings and cancellations across the studio — "{Member} booked {Class} · {day} {time}", "{Member} cancelled {Class} · {day} {time}" (late cancellations say "cancelled late"; a staff-side class cancellation that released seats says "{Class} · {day} {time} was cancelled — N members notified"). Free-first provisional seats read "booked a free class". Newest first, 10 rows, "Show more" to 30. Visible to desk-up (bookings are desk work), no amounts anywhere in it. The existing "Everything happening" feed is unchanged (it deliberately excludes bookings). (2) **Tier suggestions.** When guarantees or flex are enabled, the dashboard shows a "Tier suggestions" block and the Series page gets the same list: for each active recurring class with at least 4 completed occurrences in the last 28 studio-local days, compare the booked count at class start (confirmed seats only — provisional free-first seats and waitlist excluded) against the studio's minimums. A **core** class whose booked count was below `core_min_bookings` in 3 or more of its last 4 completed classes → "Consider making {Class} flex — N of the last 4 classes had fewer than {core_min} booked (avg X)". A **flex** class whose booked count met `core_min_bookings` in all of its last 4 → "Consider making {Class} core — all of the last 4 met the core minimum (avg X)". Each row links to the series page where the owner changes the tier themselves; **nothing changes automatically, ever, and no email is sent.** Manager-up only (tier is a pay decision, Decision 22). Classes with fewer than 4 completed occurrences in the window show nothing ("Not enough classes yet to suggest tier changes." when the whole list is empty for that reason; the block is hidden entirely when both guarantees and flex are off). Suggestions are computed on read; nothing is stored; no AI call is made — the rule above IS the suggestion.

**Why.** The owner asked to see what members are doing as it happens, and to be told when a class's tier no longer matches its demand. The booking feed makes the member app's activity visible at the desk. The tier rule is the instructor-pay logic (Decision 22: core minimum guarantees a fee whether or not members come) read backwards: a core class that keeps missing its minimum costs the studio a guarantee it is not earning; a flex class that always clears the minimum is under-paying the instructor relative to a core class. A plain rule the owner can verify beats an opinion.

**Where.** Migration 211: `dashboard_recent_bookings(studio, limit)` (desk-up) and `tier_suggestions(studio)` (manager-up), both readers, both `stable`. `components/dashboard/recent-bookings.tsx`, `components/dashboard/tier-suggestions.tsx`, `lib/dashboard.ts`, `app/staff/page.tsx`, the Series page. **Status:** settled. **Reuses:** Decision 22 (core minimum), Decision 21 (flex), Decision 30 amendment (`bookings.provisional`), Decision 55 (`fmt_clock`), Decision 47 (`no_instructor` / staff cancellations). **Inert by default:** a studio with guarantees and flex both off never sees the suggestions block. Deanna, 3 Oct 2026.

---

## 55 — Per-tenant 12-hour time format, and the free-class picker on the day strip

(1) A studio chooses how times are shown: 24-hour (13:00) or 12-hour (1:00 PM). `studio_settings.time_format text not null default '24h' check in ('24h','12h')` — default keeps today's behaviour product-wide; Reform Collective uses 12h. One formatter honours it everywhere a member, instructor or staff user sees a clock time: member app, instructor portal, staff app, notification emails and .ics descriptions (never the .ics DTSTART itself), the website embed (`public_schedule` exposes the setting), the Install and login pages. Dates are unaffected. (2) The free-first-class picker (Decision 30 amendment) uses the same day strip as regular booking: the member picks a day and scrolls, sees only the classes they can book free, each with 'Book free' and a '{n} going' chip, chronological within the day; the strip opens on the first day with an eligible class and marks days that have one. The long flat list is removed. Deanna, 2 Oct 2026.

### Amendment (b) — every published day is instant (recorded 15 Nov 2026, POOLED, not yet built)

The member Book page loads every published, member-visible occurrence from the strip's first day through the studio's last visible day in one server render, capped at 120 days, and builds the per-day bundles for all of them. Tapping any day in that range, in the week strip or the month grid, switches on the client with no server call; the strip highlight and the class list always change together. Tapping a day beyond the loaded range (the only case left) shows a skeleton list immediately while the page re-renders; the previous day's rows are never shown under a new highlight. A day past the last visible day keeps the existing "The timetable is published through {date}" note.

**Where (settled from STEP 0).** The Book page widens `winFrom`/`winTo` from the current 7-day week to the strip's first day through the studio's last visible occurrence (capped at 120 days) and builds a bundle per day across that range, so `pickDay` is client-only for every loaded day and the strip highlight and list move together. For an out-of-range tap (the only window-change case left), a loading state shows a skeleton list at once so the old rows never sit under a new highlight. **Measured context:** Reform has about 189 published, member-visible occurrences through its horizon (30 Nov), about 80 KB in one load; the lag today is an out-of-window `router.push` to a force-dynamic render over a Manila-to-US round trip with no loading state. **Status:** pooled for the next build. **Reuses:** Decision 55 (the day strip and the client switch), Decision 25 (published months). Deanna, 15 Nov 2026.

**Mechanism — the setting.** `studio_settings.time_format` (default `'24h'`, CHECK in `('24h','12h')`). Set in **Settings → Branding** (not Timetable): it is a presentation choice about what members see — the same screen that carries the accent, theme preset, login tagline and the public instructor-name rule (Decision 51), all "how it looks to members". Exposed through `studio_by_slug` (the pre-login login / install pages), `member_bootstrap`, the staff ctx (`staff_bootstrap`), the instructor ctx, and `public_schedule` (as `time_format`) — **no new anon surface, still exactly twelve**.

**Mechanism — one formatter, two sides.** TypeScript: `lib/time.ts` gains `fmtClock(value, tz, format)` (a Date or minutes-of-day → `"13:00"` or `"1:00 PM"`), and every existing clock-time rendering routes through it — the member app, the instructor portal, the staff schedule, the embed (which reads `time_format` from `public_schedule`). SQL: one helper `fmt_clock(ts, tz, format)` replaces every member/instructor-facing `to_char(..., 'HH24:MI')` in a notification payload or digest (`when`, `deadline_short`/`deadline_long`, `{time}`, `cutoff_long`, `cancel_deadline`, the instructor week/tomorrow digests), each sender re-issued from its newest definition and passing the studio's `time_format`. **Dates and day names are unchanged; the `.ics` `DTSTART`/`DTEND` stay the machine `HH24` UTC format** — only the human description text a person reads is reformatted. Midnight is `12:00 AM`, noon `12:00 PM` under 12h.

**Mechanism — the free picker.** The Decision 30 amendment's flat `free_first_class_list` list in `app/member/book` is replaced by the regular-booking day-strip layout, fed by the same `free_first_class_list` grouped by studio-local day and chronological within the day. Each row: the time (per the setting), class name, instructor, room, a `{n} going` chip (headcount including provisional seats), and 'Book free'; a cap-full class is shown muted as 'Full for free classes' and is unbookable. The strip marks (a dot) every day with at least one eligible class and opens on the first such day; a day with none shows "No free-class slots this day — try another day." The header stays "Your free class — pick one." with the sub-line "Days with people already in are a good bet." Once the member's free class is used the picker disappears, as today (they are no longer eligible).

**Where:** migration (time_format + `fmt_clock` + the re-issued senders + the exposers); `lib/time.ts` `fmtClock`; `app/member/book` free picker. **Status:** settled. **Reuses:** Decision 30 amendment (the free-class eligibility + provisional machinery), Decision 51 (the Branding "how members see it" group). **Off by default** (`'24h'` = today), asserted inert by the `all_off` canary.

**Follow-up, 16 Oct 2026 (Reform member report).** An eligible member saw 'Book free' on flex classes, tapped, and was refused with the core-classes sentence — the button and the rule contradicted each other. (a) On the timetable, 'Book free' appears only on rows present in free_first_class_list; every other row shows the normal paid button plus a muted note 'Free class not available for this one'. (b) While a member is eligible and has no free booking, the Book tab opens with the picker expanded under the heading 'Choose your free class — open to first-timers', with the day strip and class-type chips filtered to eligible classes and a 'See the full timetable' link; after booking, or when the member is not eligible, nothing changes. (c) The refusal sentences stay for the direct-link case. No setting, no migration.

---

## 54 — Instructor portal polish (owner's first walkthrough), install-page tightening, and two Decision 55 follow-ups

Instructor-portal copy and signals, from the owner's first walkthrough: (1) the portal speaks in weeks, never 'fortnight' — My schedule shows this week with Earlier/Later paging by week, and empty states say 'Nothing on this week'; (2) every class an instructor sees carries a small core/flex tag, and a flex class shows when it is decided ('flex · decided by 8:00 PM Mon') — instructors never see headcount-to-minimum wording ('needs 3 more'), and members and the website never see the tag at all (Decision 21); (3) the open-shift tab and screen are called 'Open classes', with 'Take this class' as the action, never 'Claim'; (4) the manual Fill tool offers the Decision 38 'already confirmed with the instructor' tick like the Assign panel, default ticked; (5) the Home empty-state link reads 'See what's on'; (6) the Install page shows the QR code only on desktop, shows only the viewer's own platform's steps with the real icons drawn inline, and warns about in-app browsers. Deanna, 2 Oct 2026.

**Mechanism — weeks, not fortnights.** The instructor portal already pages `instructor_week` by a `(from, to)` window; My schedule now defaults to the current studio-local week (`studio_week_start`), Earlier/Later move one week, "This week" returns. Every 'fortnight' string is removed from the member/instructor tree and from instructor-facing notification templates. Empty state: *"Nothing on this week. Classes you're down to teach appear here as soon as the studio schedules them; open classes you can take are under Open classes."* The Home empty-state link reads **"See what's on"**.

**Mechanism — the core/flex tag (instructor-facing only).** Each instructor-facing class row (My schedule, Month, Open classes, roster header, cover offers) carries a small tag: **"core"**, or **"flex · decided by {deadline_short}"** read from `flex_deadline_for_run` (the service-role twin) through `fmt_clock`; after the decision it is **"flex · confirmed"** or the cancelled state. **Headcount-to-minimum wording is removed from instructor screens** — no "needs N more", no "still waiting on numbers"; the booked count (0/6) stays. **Members and `public_schedule` never gain a tier field** (Decision 21) — asserted by grep and by the `public_schedule_test` column assertion.

**Mechanism — Open classes.** The Decision 17 open-shift tab/screen is renamed **"Open classes"**, the action **"Take this class"**, the pending state **"You've asked for this class — the studio will confirm"**. Staff-side wording (the roster `open_shift`, `/shifts`) is unchanged — this is the instructor portal's vocabulary only.

**Mechanism — Fill tool confirmed tick.** The manual Fill tool (`assign_instructors`, "fill a month") gains the Decision 38 **"Already confirmed with the instructors — don't ask them"** tick, default ticked, exactly as the Schedule Assign panel (Decision 42a). `assign_instructors` gains `p_confirmed boolean default false`; when true it stamps `assignment_confirmed_by` and skips the Decision 38 ask (the same `mark_assignment_confirmed` path `assign_occurrences_for_period` uses), when false the existing per-instructor-per-day coalesced ask is queued.

**Mechanism — Install page.** QR shows **only on desktop** (no touch, wide viewport) — *"Scan to open this page on your phone"*; on a phone, no QR. iPhone vs Android is read from the UA and **only that platform's steps** render (the other folded under "Using a different phone?"), steps large and one per line with the **real icons drawn inline as SVG** (Share, add-to-home, ⋮, ⋯). An in-app-browser warning: *"If you opened this in Instagram or Facebook, tap ⋯ and 'Open in browser' first."* The Install button shows only on Android where `beforeinstallprompt` fires. Same on `/instructor/install`.

**Mechanism — free-picker rows (Decision 55 follow-up).** Each row in `components/member/free-class-list.tsx` is tappable and opens the class page (`/class/{id}`) like a regular booking row, with the same detail and the same eligibility sentences there; the row's inline **Book free** still books directly.

**Mechanism — finish the time format (Decision 55 follow-up).** The surfaces Decision 55 deferred are routed through `fmt_clock`/`fmtClock`: the cover/shift/waitlist/assignment email senders; the `guarantee_report`/`pay_statement`/`instructor_pay_summary`/`instructor_roster` labels; the staff roster, publish, shifts `when()`, timeline and dashboard activity; and the instructor Open-classes calendar (end time computed from the canonical `HH:MM`, formatted only for display). No member/instructor/staff-facing `HH24:MI` remains except the `.ics` machine fields — asserted by grep.

**Where:** a migration (re-issued senders/readers + `assign_instructors` `p_confirmed`); the instructor portal (`app/member/instructor/**`), `app/staff/schedule/fill/*`, `app/member/install/*` + `/instructor/install`, `components/member/free-class-list.tsx`, and the staff time-format surfaces. **Status:** settled. **Reuses:** Decision 55 (`fmt_clock`/`fmtClock`), Decision 38/42a (the confirmed-tick path), Decision 21 (members never see the tier), Decision 51 (the Install page). **Inert by default** where it touches the tag/flex (a studio with flex off sees only "core").

---

## 53 — Complimentary (house) studios on platform billing

A platform admin can mark a studio complimentary: it is never billed, never warned, never locked, and never enters past_due or trialing. For Studiior's own studio (Reform Collective) and any partner studio Studiior chooses to comp. New `platform_status` value `'complimentary'`. Set and cleared only from `/admin/billing` by a platform admin, with a note; clearing it starts a fresh 14-day trial from that moment, so a comped studio that is later charged gets the same runway as a new one. The Billing page for a complimentary studio shows "Complimentary — Studiior does not bill this studio." and no payment controls. Every sweep that warns, locks or charges skips complimentary studios. Deanna, 2 Oct 2026.

**Mechanism.** `platform_status` gains `'complimentary'` (its own migration step — a new enum value cannot be USED in the txn that adds it). `platform_subscriptions` gains `comp_note text`, `comp_set_by uuid`, `comp_set_at timestamptz`. `set_studio_complimentary(studio, note)` and `clear_studio_complimentary(studio)` — both `is_platform_admin`-guarded (PT403 otherwise), each writing an `audit_logs` row (`platform.complimentary_set` / `platform.complimentary_cleared`). Set: `status = 'complimentary'`, the note/actor/time stamped, `grace_ends_at`/`locked_at` nulled. Clear: `status = 'trialing'`, `trial_ends_at = now() + 14 days`, `grace_ends_at`/`locked_at`/comp fields nulled. **Why most readers need no change:** `'complimentary'` is a status outside `{trialing, past_due, locked}`, and every warning/lock decision filters on those — `sweep_platform_billing` selects only `trialing`/`past_due` (so a comp studio is never lapsed, warned or locked), `studio_is_locked` is `status = 'locked'` (false for comp), and `staff_bootstrap`/`member_bootstrap` compute `billing_locked` as `status = 'locked'` (false), so the staff/member gate never locks a comp studio. **The one function that would overwrite it is the Stripe webhook:** `stripe_platform_handle` is re-issued to return early (`'ignored_complimentary'`) for a comp studio, so a stray `invoice.paid` / `payment_failed` / `checkout.session.completed` / `subscription.deleted` can never flip it off complimentary. **UI:** `/admin/billing` gains a per-studio "Make complimentary" (note required) / "Stop complimentary" control, the status rendered `complimentary · since {date} · {note}`; the member `/billing` page for a comp studio shows the sentence and no Stripe button, and the "Payment needed" banner never shows. **Also fixed here (bug):** `/admin/billing` used `staffScreen()`, which requires a studio staff context, so a platform-admin login that is staff of no studio was redirected to `/admin` (the "Studio billing" link looped) — rebuilt on the `/admin` frame (`AdminShell` + `is_platform_admin`, no `staffScreen`).

**Where:** Platform billing (migration 044/046 family); `platform_subscriptions`; `/admin/billing`; the member `/billing` page. **Status:** settled. **Extends:** the platform-billing model (a studio pays Studiior). **Reuses:** `is_platform_admin`, the existing status-filtered sweeps/gate (unchanged), `audit_logs`.

---

## 51 — The studio's app on the home screen (per-tenant PWA)

Each tenant's member app installs to a phone's home screen as that studio's own app: its name, its logo as the icon, its accent as the theme colour, opened full-screen. The instructor portal installs separately as "{Studio} — Instructors". A public Install page per tenant (`{slug}.studiior.app/install`) carries the logo, a QR code and iPhone/Android instructions, for the website's "Download the app" button. Members see a one-time "Add to your home screen" card after first sign-in, and the instructions live under Settings. Settings → Branding gains an editable login tagline, an install welcome line, and the public instructor-name rule (first name only, or full name) used by the website schedule. Everything derives from Branding — no per-tenant files are hand-made. The word "Studiior" appears nowhere a member sees. Deanna, 2 Oct 2026.

**Mechanism.** Two nullable `studios` columns — `login_tagline` (the sign-in sub-line, default shown "Book your classes, check in, and see your plan.") and `install_welcome` (the Install-page line, default "Add {studio} to your home screen for one-tap booking.") — edited in Settings → Branding with a live login-sheet preview. `studio_by_slug` (the one anon pre-login lookup, migration 004 — one of the TWELVE anon surfaces) returns both; it is a `returns table`, so adding columns is a DROP + recreate that re-grants anon/authenticated/service_role and re-asserts exactly twelve. **Icons** are generated, never hand-made: a route on the member host renders the studio logo onto a square of the accent (or the neutral initial letter when there is no logo) at 180 / 192 / 512 and a maskable 512 with safe padding, via `next/og` `ImageResponse` (bundled with Next, on Vercel's runtime — **`sharp` is not a dependency and is not used**), cached immutably with a version derived from the logo URL so a new logo busts it. **Manifest** `/manifest.webmanifest` per tenant: name, short_name (studio name), `start_url`/`scope` "/", `display` "standalone", `background_color` (paper), `theme_color` (accent), the generated icons, `id` the slug; `/instructor/manifest.webmanifest` is the same with name "{Studio} — Instructors", `start_url`/`scope` "/instructor". The member layout links the member manifest + apple-touch-icon + `apple-mobile-web-app-title` + theme-color; a new instructor layout links the instructor manifest with its own title. **Install page** `/install` (public, anon lookup only) — logo, name, `install_welcome`, a server-generated QR of the page URL (the `qrcode` dependency, no third-party), iPhone (Safari → Share → Add to Home Screen) and Android (Chrome Install / ⋮ → Add to Home screen) sections, platform detected from the user agent, a real Install button where `beforeinstallprompt` fires, and "Already installed? Open the app"; same page at `/instructor/install`. **The Home card** is a one-time "Add {studio} to your home screen" → `/install`, dismissed into a `member_dismissals` row (key `install_card` — the migration-166 durable-per-member pattern, NOT localStorage) and hidden in standalone mode (the `display-mode: standalone` media query). Settings gains "Add to home screen" → `/install`. **The staff app (`app.studiior.com`) is unchanged.**

**Routing note.** The icon/manifest routes live in the member subtree and resolve the slug from the request host like every member page; the middleware matcher excludes `.png`, so the icon routes use extension-less paths (`/icon/192`, `/icon/180` for apple-touch) referenced from the manifest and the `<link>` — iOS and Android key on the Content-Type and the manifest `type`, not the URL suffix.

**The public instructor-name rule.** `studio_settings.public_instructor_name` (`text not null default 'first' check in ('first','full')`) governs how an instructor is named on the WEBSITE schedule (the `public_schedule` embed) only — the member app and staff screens are unchanged. `public_schedule` fills `instructor_first_name` with `split_part(display_name, ' ', 1)` when `'first'` (the default and today's behaviour) or the full `display_name` when `'full'`; the column name is kept for embed compatibility, and the embed's `initials()` takes up to two initials so a full name renders two. Set in Settings → Branding ("Instructor names on the website: First name only / Full name"). Default `'first'`, so the `all_off` canary and every existing studio are unchanged.

**Where:** Data Model (the two `studios` columns); `studio_by_slug`; migration (columns + drop/recreate). **Status:** settled. **Extends:** Decision 29 (member-app branding), Decision 41 (per-request member host), Decision 166's `member_dismissals`. **Reuses:** Branding (logo/accent/preset), `studio_by_slug`, `next/og`, `qrcode`, `member_dismissals`. **The word "Studiior" appears nowhere a member sees** (the long-standing member-app rule).

---

## 49 — Members overview filters, a Sales history page, and membership actions

The staff app shows plan and payment history across members, not only one member at a time, and gives staff the controls a membership needs. (1) Membership actions (none existed): End membership, Freeze/Unfreeze, Extend expiry, Mark paid, Record refund — each a guarded SQL function with an audit row and a sentence result; the member is emailed for End and Freeze; a refund is recorded here, never pushed to Xendit (a Xendit refund is done in the Xendit dashboard and then recorded). (2) Members list: beside the health-band filters, plan filters — On a plan (an active membership or pack with credits), Expiring in 14 days, Expired, Free class only (had their free class, never bought — the conversion list), No plan yet — and columns for current plan and expiry/credits. (3) A Sales page (/sales) reachable from the dashboard revenue tile and the Selling menu: every plan purchase newest first with member, plan, type, amount, payment source, bought on, starts, expires, status (active / expiring / expired / refunded / unpaid / frozen), filters by plan, status and month, a totals line for the filtered set, CSV export, and per-row the membership actions above. Owners and managers; front desk sees the Members filters but not Sales amounts. Every figure computed in SQL; times via fmt_clock. Deanna, 3 Oct 2026.

**Mechanism — the actions.** Five manager-up SQL writers, each an audit row (`membership_events`) and a sentence result: `end_membership(membership, keep_credits, reason)` (status→cancelled, credits forfeited via a `credit_ledger` row unless kept, future bookings left in place and counted in the sentence, member emailed `membership_ended`); `freeze_membership(membership, until)` / `unfreeze_membership(membership)` (honours `plan.freeze_allowed`/`max_freeze_days` with a PT422 sentence, sets `freeze_start=today`/`freeze_end=until`, status→frozen, pushes `expires_on`/`renews_on` by the frozen days on unfreeze, member emailed `membership_frozen`); `extend_membership(membership, new_expires_on, reason)` (reason required); `mark_membership_paid(membership, amount_cents, method)` (a succeeded `payments` row + membership active, refuses if already paid). **The refund keeps ONE implementation.** `record_refund(payment_id, amount_cents, reason)` already exists (migration 040, payment-keyed, manager-up, partial/full, credit forfeit on full, membership cancel on full, audit). The membership-level action named in the decision, `record_refund(p_membership_id, …, p_end)`, is built as **`refund_membership(membership, amount_cents, reason, end)`** rather than an overload of the existing 3-arg `record_refund` (two `record_refund`s differing only by a trailing boolean is the 028 overload footgun) — it resolves the membership's originating succeeded payment and **delegates to `record_refund(payment_id,…)`** so Sales and the dashboard share one refund definition, applies `p_end` for a partial refund that should also cancel, and **never calls Xendit**: the sentence is *"Recorded. Refund the money in Xendit if it was paid there."* **The `membership_frozen` booking reason.** `book_class` is re-issued from its newest definition with one early gate: a member whose only usable plan is frozen-now is refused with reason `membership_frozen` and the sentence *"Your membership is paused until {date}."* (a non-frozen pack with credits still books). **Reads.** `member_plan_overview(studio)` (desk-up, **no amounts**) returns per non-archived member the list fields + `current_plan_name`, `plan_type`, `status`, `expires_on`, `credits_remaining`, `had_free_class`, `has_ever_paid`, and `plan_state ∈ (on_plan, expiring, expired, free_only, none)` — an expired pack then an active membership is `on_plan`; `expiring` is within 14 studio-local days; `free_only` requires a `guest_passes` (free-first, host-null) row and no paid membership ever. `sales_history(studio, from, to, plan_id?, status?)` + `sales_totals(…)` (manager-up) derive status and the paid total through the SAME `studio_revenue_between` / `status in ('succeeded','partially_refunded')` set `dashboard_revenue` uses, so the Sales totals and the dashboard never disagree for a month. **UI.** `/members` gains a second (plan) filter row combinable with the health filter + current-plan/expiry/credits columns; the member page gains an Actions row on the live membership (past memberships read-only); `/sales` (manager-up) is the table + filters (plan/status/month, defaulting to this month) + totals + server-rendered CSV export + the same per-row actions; the dashboard revenue tile and the revenue chart page link to `/sales?month=this`; the Selling menu gains "Sales". Front desk sees the Members filters, never Sales. Every figure SQL; times via `fmt_clock` (Decision 55); email dates carry the year (Decision 33 amendment).

**Where:** new migration (6 writers incl. `refund_membership`, 2 readers, `book_class` re-issue, 2 templates); `/members`, `/members/[id]`, new `/sales`, the revenue page + dashboard tile, `lib/nav.ts`. **Status:** settled. **Extends:** Decision 16 (manual payments / `record_refund`), Decision 23 (membership periods / who owes), Decision 12 amendment (drop_in/trial are packs), Decision 40 (Xendit — refunds stay in its dashboard). **Reuses:** `studio_revenue_between` + `dashboard_revenue`'s paid/refunded set, `record_refund`, `membership_events`, the notification pipeline, `fmt_clock`, `formatMoney`.

**Members list polish, 20 Oct 2026.** Presentation only; `plan_state` unchanged (Campaigns, Retention and the dashboard untouched — they read `plan_state`/`free_only`). `member_plan_overview` gains one additive column `free_stage text`: `'booked'` (a comp booking in the future or not yet finalised), `'taken'` (an attended comp booking), `'missed'` (only no_show comp bookings, no later booking of any kind), `null` otherwise; a cancelled comp booking does not count. The list shows three chips in place of "Free class only" — **Free class booked / Free class taken / Free class missed** — and renames "No plan yet" to **"Signed up, nothing booked"**. The health chip is hidden for members with zero visits; **"New" stays**. Every filter chip shows its count, zeros included. When no member in the studio has a visit yet, the default sort is newest sign-up; otherwise By attention as today. `?plan=free_only` stays backward-compatible (maps to the three free chips combined). The stage rule and the default-sort decision are pure helpers in `lib/members-list.mjs` (node-tested). Deanna, 20 Oct 2026.

---

## 48 — Hide unstaffed classes from members, per tenant

Decision 17 made an open shift publishable and bookable by members. A studio may instead keep a class off the member side until an instructor is on it. Per-tenant switch `studio_settings.hide_unstaffed_from_members`, OFF by default product-wide (`all_off` canary), ON for Reform Collective. When on: a scheduled class in a published month with `staffing <> 'assigned'` is not listed in the member app (schedule, class page by id, Home, free-first list), not returned by `public_schedule` (the website embed), and `book_class` / `book_first_free` / `book_guest` refuse it with reason `'not_staffed_yet'` and the sentence "This class isn't open for booking yet." Existing bookings on a class that later loses its instructor are untouched — the class stays visible to those members and on their calendar feeds, just closed to new bookings until someone is assigned. Staff screens, instructor screens, open-shift claiming (Decision 17) and cover (Decision 18) are unchanged. "Assigned" means `staffing = 'assigned'` — a Decision 38 confirmation still pending does not hide the class. Deanna, 1 Oct 2026.

**Mechanism.** One predicate `occurrence_member_visible_run(p_occurrence_id, p_member_id default null)` — the existing visibility rules (published month, scheduled) AND (the switch off OR `staffing = 'assigned'` OR `p_member_id` holds a non-cancelled booking on this occurrence). Every member reader and the three booking writers go through it. The booking refusal (`not_staffed_yet`) sits with the occurrence checks, before the booking window, mirroring `month_not_published`. `public_schedule` applies the same staffing rule with no booking exception (it has no caller). The member calendar feed keeps the classes the member is booked on and otherwise applies the same rule. "Assigned" is `staffing = 'assigned'`, so a pending Decision 38 confirmation (still `assigned`) never hides the class.

**Why `staffing`, not `instructor_id`.** `tg_derive_staffing` keeps `staffing` and `instructor_id` in lockstep (`'open'` iff no instructor), and `staffing` is what Decision 17's open-shift state is expressed in — a class in the open-shift/cover flow is exactly `staffing <> 'assigned'`, which is what this hides.

**Where:** Business Rules §2 (booking gate); Data Model §5; migration (the column + the predicate + the re-issued readers/writers). **Status:** settled. **Extends:** Decision 17 (open shift — now hideable), Decision 25 (published-month visibility), Decision 30 (free-first list). **Reuses:** the existing member-visibility rules, `month_not_published`'s refusal placement, the `all_off` canary opt-in-off-by-default shape.

---

## 47 — Staff can cancel a specific class (or the rest of its weekday this month) from the Schedule

Staff (manager-up) can cancel one scheduled class, or that series' remaining classes on the same studio-local weekday in the same month, from the Schedule panel and the roster page. It goes through the existing `cancel_occurrence` path, so booked members get the Business Rules §3.2 treatment (credit back regardless of timing, fee waived, `class_cancelled` email, calendar cancellation) and the instructor, if any, is told. New `cancellation_cause` `'no_instructor'` for the case this exists for — nobody available to teach — which pays nobody (there is no instructor). The other staff-chosen causes are offered too: `studio_fault` (pays the assigned instructor base, as Decision 22 says), `force_majeure` (pays nothing). The recurring class (series) is never touched — cancelling November's Mondays leaves December's Mondays on the calendar. A cancelled class stays visible on the staff Schedule as cancelled, not deleted. Deanna, 1 Oct 2026.

**Mechanism.** `cancel_occurrences_for_period(p_occurrence_id, p_scope in ('one','month'), p_cause cancellation_cause, p_reason text)` — a manager-up guarded wrapper over a service-role `_run` twin. It resolves the target set exactly as `assign_occurrences_for_period_run` does after the 42a amendment (a): 'one' = this occurrence; 'month' = this series' scheduled occurrences in the same studio-local calendar month, same studio-local weekday as the clicked class (never the series' other weekdays), with `starts_at >= this one`. It skips already-cancelled/completed occurrences and calls `cancel_occurrence` per target inside a savepoint, so one failure never aborts the batch. `p_cause` is restricted to `no_instructor | studio_fault | force_majeure` — never `unmet_minimum` (that is the flex sweep's own cause, Decision 21) or a closure cause (Decision 44 owns those). `no_instructor` on a class that HAS an assigned instructor is refused PT422 ("This class has an instructor — choose a different reason."). `no_instructor` writes no pay record (there is no instructor to pay); `studio_fault` pays the assigned instructor base and `force_majeure` pays nothing, both through the existing `cancel_occurrence` → pay path (Decision 22). Returns `{cancelled, skipped:[{occurrence_id, when, reason}], members_affected}`, one audit row per call.

**The enum value is added in its own migration step** (CLAUDE.md's rule: a new enum value cannot be USED in the transaction that adds it), then the function migration follows.

**UI.** The Schedule block panel and the roster header gain a "Cancel this class" control opening a confirm: a cause radio (No instructor available / Studio's own reason / Beyond anyone's control), an optional reason line, a scope (Just this class / Every {weekday} this month), and the count — "N members are booked across these classes — they'll get their credit back and an email." The result sentence reads "Cancelled 4 classes. 1 member told." A cancelled class keeps rendering on the Schedule (not deleted); its panel shows the cause and reason and no Assign control.

**Where:** Business Rules §3.2; Data Model §5; Decision 22 (pay by cause); migrations (the enum step + the function). **Status:** settled. **Extends:** Decision 42a (same-weekday scope from the Schedule), Decision 22 (cancellation pay by cause), Decision 21 (flex cancellation path unchanged). **Reuses:** `cancel_occurrence` (the §3.2 path, the only credit-returner), `assign_occurrences_for_period_run`'s target-set resolution.

---

## 46 — "No stated availability means not available" (per-studio switch, off by default), end dates, and a published month locks availability

**Decision.** A per-studio switch `studio_settings.assign_requires_availability` (default false = today's behaviour) flips the meaning of silence: when on, an instructor with nothing on file for a time is NOT available (the automatic engine leaves the class open; the manual Schedule assign still places them with a warning — Decision 9). Under the switch a standing weekly pattern needs an end date, and a published month locks an instructor out of changing their availability for it. Migration 213 (`20260832180000`). **Status:** settled. Deanna, 3 Oct 2026.

**Follow-up (no migration).** The Instructors list/detail "Availability" line counts a STANDING PATTERN, not only a monthly submission: a studio that entered each instructor's weekly availability admin-side writes `instructor_availability` rows (day_of_week set, submission_id null, approved) with no submission, so every one read "nothing yet" while the scheduler read the pattern fine. `lib/availability-line.mjs` `availabilityLine` (precedence: submission > covering standing pattern > nothing) + `lib/availability-standing.ts` `standingCoverage` (a row covers the collected month when `(effective_from is null or <= last) and (effective_to is null or >= first)`; open-ended wins).

### Amendment — the instructor app shows the availability the studio entered, and does not nag for a covered month (Deanna, 5 Oct 2026)

A month's availability "on file" for an instructor is EITHER their approved submission for that month OR a standing weekly pattern (entered by the studio) whose dates cover it — the same precedence the Instructors list uses (the follow-up above, `availabilityLine`). Everywhere the instructor app speaks about a month it uses that definition: (1) **Availability page** — with no submission but a covering pattern, the seven day cards show the pattern's ranges (read-only, no Save bar — the studio owns a pattern) under the line *"The studio has your {Month} availability on file — weekly pattern{ through d Mon yyyy}. Ask the studio if something has changed."*; when the month is published the lock sentence stands and the two sentences are never shown together ("Not sent yet … ask the studio to reopen" disappears when a pattern covers the month). (2) **The "Waiting on you" prompt and the `availability_due` email** fire only when the month has NO submission AND NO covering pattern AND is not published; a covered or published month is never asked for. (3) **Home's availability line** reads *"{Month}: on file"* in that case. December stays exactly as today: nothing on file → the prompt and the due email as before. **Where.** Migration (`20260832300000`): `instructor_month_covered(p_instructor_id, p_period_start) returns text` ('submitted'|'approved'|'changes_requested'|'pattern'|'none' — submission wins, else a covering pattern, else none; instructor-or-manager guarded + service) read ONCE by the sweep, the Home reader and the page; `availability_submission_week` re-issued to return the pattern's ranges + `source='pattern'` (+ `pattern_ends_on`) when no submission exists; `queue_availability_reminders` re-issued to skip an instructor whose month is covered (`instructor_month_covered <> 'none'`) or published. A pure `monthCoveredState` TS twin in `lib/availability-line.mjs` is node-tested to agree with the SQL on the five cases. **Decision 18 untouched.** All from newest; ACLs kept.

---

## 45 — Instructors enter their monthly availability on their phone, and every instructor notification link points at the tenant portal

Instructors enter and submit their monthly availability from their phone, inside the tenant instructor portal (`{slug}.studiior.app/instructor/availability`), using the same month-submission mechanism the desktop editor uses (`availability_submission_week` / `submit_availability`; draft → submitted → approved / changes_requested; the whole week saves as ONE payload). The portal editor is the Calendly-style pattern already in the desktop week editor — per weekday time ranges plus copy-a-day — laid out phone-first. All instructor-facing notification links are absolute and point at the tenant portal, built by one helper so they cannot drift. The desktop editor stays for managers.

**What started this.** The availability-due email rendered its link as `http:///instructors/<id>/availability` — no host, and a staff-host path — because the sender put a bare relative staff path in `href` and nothing prefixed it. And the portal's read-only availability view linked to `/my/availability`, which 404s on the tenant host. Two bugs, one class: instructor mail and the instructor portal were pointing at the staff app.

**Part A — the phone editor.** `app/member/instructor/availability/page.tsx` becomes the editor, not a read-only view with a link out. It collects the same month the desktop does (next month by default, `?p=YYYY-MM-01` to open another), shows the shared `STATUS_LINE` and the `changes_requested` note, and renders seven day cards (each showing its ranges or "Not available"). Tapping a card opens a bottom sheet (the member app's `m-sheet` CSS, driven by in-component state rather than the intercepting-route `Sheet`, because the whole week is one client form and nothing is saved until the sticky bar) with From/To `<input type="time">` rows, "+ Add another range", a "Not available" toggle, and "Copy to…". A sticky bar posts the WHOLE week through a portal server action (`submitMyAvailability`) that calls `submit_availability` with the same draft/submit distinction the staff action uses. Validation (`from < to`, no overlap within a day, 15-minute steps) is extracted to `lib/availability.ts` and used by both editors; the database's `to > from` check remains the boundary. Status rules exactly as desktop (approved → read-only, submitted → still editable, none/draft → editable). Home shows an "availability due" prompt when the collected month is not yet submitted, dated from `availability_due_day`. **No new SQL for Part A** — `submit_availability` / `availability_submission_week` already take and return this exact shape.

**Part B — one helper, every instructor link absolute.** New SQL `instructor_portal_url(p_studio_id, p_path)` returns `https://{slug}.{member_app_domain}{path}` (default domain `studiior.app`), so an instructor-facing link is one function call and cannot drift into a staff path. The senders whose instructor link was wrong are re-issued from their newest definitions to use it: `queue_availability_reminders` (`availability_due` → `/instructor/availability`), `sweep_week_confirmations` (`week_confirm_ask` + `week_confirm_reminder` → `/instructor/schedule`), `request_cover` (`cover_available` → `/instructor/shifts`), and `approve_shift_application` + `decline_shift_application` (`shift_declined` → `/instructor/shifts`). The `availability_due` and `availability_changes_requested` template copy changes from "Open the staff app" to "Open your instructor app". **Links to a STAFF recipient stay on the staff origin** — `applications_url`, `shifts_url` for a manager, `cover_url` (`/shifts/cover`, the manager's arrange-cover page), `billing_url` — and the member booking links (`/class/{id}`) are unchanged. The senders that already emit `https://{slug}.studiior.app/instructor/...` inline (`queue_assignment_request`, `sweep_instructor_class_reminders`, `queue_instructor_booking_alert`, `publish_month`, `notify_open_shifts`) are left as they are; routing them through the helper is a zero-output refactor deferred to keep the migration focused.

**Where:** Business Rules §3.3, §5; Data Model §5; migrations 066 (availability), 067/112 (week confirmation), 054/161 (cover), 048 (shifts). **Status:** settled. **Extends:** Decisions 18, 25, 57. **Reuses:** the member app shell and `m-sheet`, `submit_availability`.

---

## 44 — Studio opening hours

A studio may set one opening window (`open_time`, `close_time`, studio-local) in Settings → Studio. Optional and unset by default product-wide: with no hours set, nothing anywhere changes (the `all_off` canary holds). A class is INSIDE opening hours when its START time falls within `[open_time, close_time]` — the end may run past close (Reform's last class is 22:00–22:50 with a 22:00 close; a studio closes when the last class ends). A class outside hours is a WARNING at creation (one-off and series) and on a drag, never a block — the same posture as Decision 37 amendment (c) for availability. When hours are set, the staff Schedule's Day and Week views span the opening window (plus any class outside it) instead of deriving the visible hours from the classes present. Per-weekday hours and closures-by-date are deferred; the existing closures mechanism is unchanged. Deanna, 30 Sep 2026.

**Schema + the predicate.** `studio_settings.open_time`/`close_time` (`time`, null) with a CHECK — both null (not set) or both set with `open_time < close_time`. `occurrence_outside_hours(studio, starts_at)` (SECURITY DEFINER, service-role only, no caller guard — it reads only the studio's own settings) is the one test: false when hours are unset, else the studio-local start time is outside `[open, close]`. `create_occurrence` and `move_occurrence` (re-issued from their newest definitions, create-or-replace) append `'outside_hours'` to their `warnings` array when it returns true — alongside `outside_availability` and `standalone_flex`, never a refusal.

**The copy is a pure builder** (`outsideHoursSentence` in `lib/flex-copy.mjs`, node-tested), like `standaloneFlexSentence`: `" It starts outside the studio's opening hours (06:00–22:00)."` for a one-off, `" These start outside the studio's opening hours (06:00–22:00)."` for a series, empty when the window is unset. The window is formatted HH:MM (24-hour, as the staff app shows time). The series paths compute the warning in TS (`seriesOutsideHours`, comparing the series' `time_of_day` against the window) since a series is a `class_series` row materialised by a trigger, not a `create_occurrence` call; `/series/new` carries it to the series detail banner via a query param, the calendar modal renders it inline, and a drag's notice adds "that is outside the studio's opening hours".

**The visible hours.** `hourBounds` (`lib/schedule-bounds.mjs`) gains optional open/close minutes: when set, `minHour = floor(open)` and `maxHour = ceil(close)+1`, then WIDENED (never narrowed) to include any class outside the window — a 05:30 class pulls minHour to 5, a 22:00–22:50 class at a 22:00 close pushes maxHour to 24 (the `hour>=24` clamp in `wallAt` keeps `max` on the anchor day, the strip-at-the-bottom regression). Unset → exactly today's class-derived behaviour. The Schedule page passes the studio's hours in.

**Migration 190** (`20260831950000`). Tests: `test/opening_hours_test.sql` (space `0d44`, 14 assertions — the CHECK both ways, the predicate inside/outside/unset, a Manila 07:00 judged in the studio zone, and `create_occurrence` warning-not-blocking at 22:15/05:45 and silent at 22:00 and unset) + node tests for `hourBounds` (window-only, widened to 5, the 22:50 regression) and `outsideHoursSentence`. Browser-verified: Settings → Studio saves 06:00–22:00 and clears; a 22:15 one-off renders the warning and is created; the Day view shows the 06:00–23:00 gutter on a day whose classes end at 12:50.

**Where:** Business Rules §5; Data Model §5; migration 190. **Status:** settled. **Extends:** Decision 37 amendment (c) (warn, never block). **Reuses:** `create_occurrence`/`move_occurrence`'s warnings array, the flex-copy pure-builder pattern, `hourBounds`.

---

## 43 — Automatic instructor assignment is a per-tenant switch, off by default

Automatic instructor assignment is a per-tenant switch, `studio_settings.auto_assign_open_classes`, OFF by default product-wide (`all_off` canary). When off, materialising a series never assigns anyone: occurrences are created unassigned (`staffing 'open'`, no instructor line per Decision 17), and no sweep assigns later. When on, today's behaviour (`tg_assign_after_series → assign_instructors_run`) is unchanged. Reform Collective leaves it off: the owner assigns by hand from the Schedule against the availability instructors submitted (Decision 45), and whatever stays open is offered to instructors as open shifts (Decision 17). Deanna, 1 Oct 2026.

**Mechanism.** `auto_assign_enabled(studio)` (SECURITY DEFINER, reads the one column, defaults false) is the predicate every AUTOMATIC engine entry gates on. The automatic paths — `tg_assign_after_series` (the materialise/series-edit trigger) and the availability auto-fill (`set_instructor_availability`, `submit_availability`, `approve_availability_submission`, each of which called `assign_instructors_run` after an availability change) — return early / skip the engine call when the switch is false. The **manual** `assign_instructors` ("fill a month") wrapper is UNGATED: it is a deliberate manager action, not automatic, and `assignment_test.sql` exercises it directly. So a switch-off studio's engine never fires on its own, while a manager who explicitly clicks "fill" still can.

**Where:** Data Model §5; migration 193. **Status:** settled. **Extends:** Decision 17 (unstaffed → open shift), Decision 45 (hand-assign against submitted availability). **Reuses:** the `all_off` canary pattern, the per-tenant opt-in-off-by-default shape.

---

## 42a — Assignments are made per class or per period from the Schedule, not on the series template

Assignments are made per class or per period from the Schedule, not on the series template. Clicking a class opens Assign: an instructor dropdown (all active instructors; an availability mismatch is a warning per Decision 37 amendment (c), never a block) and a scope — 'Just this class', 'Every week this month' (this series' occurrences in the same studio-local calendar month, from this class forward), or 'Until <date>'. Each occurrence is written through the existing single-occurrence assign path so Decision 38's confirmation request, the double-booking exclusion constraints and the audit all apply unchanged; an occurrence that would double-book the instructor is skipped and listed, never silently reassigned. The series template's instructor is untouched — a series may carry no instructor at all, and normally does. Unassign is the same control with the same scopes; an unassigned occurrence returns to 'open' and any pending Decision 38 request for it is withdrawn. A manager may also clear every assignment in a month from the Publish page in one action, allowed when the month is unpublished OR has no member bookings (Decision 25 offers no unpublish by design, so the clear cannot require one); a published month with bookings is refused and assignments are changed class by class from the Schedule instead. Deanna, 1 Oct 2026.

**Mechanism.** `assign_occurrences_for_period(p_occurrence_id, p_instructor_id | null, p_scope in ('one','month','until'), p_until date, p_confirmed boolean)` — a manager-up guarded wrapper over a service-role `_run` twin. It resolves the target set ('one' = this occurrence; 'month' = this series' scheduled occurrences in the same studio-local month with `starts_at >= this one`; 'until' = this series, this one through `p_until` inclusive; a one-off with no series collapses every scope to just this occurrence) and, per target, calls the EXISTING single-occurrence path: `reassign_occurrence` for an assign (→ `move_occurrence`, so Decision 38's request-stamping triggers, the GiST exclusion constraints and the audit all apply), `move_occurrence(p_clear_instructor => true)` for an unassign. A refusal (`instructor_busy` from the exclusion constraint, `outside_availability_dates` from the hard validity gate) is caught per occurrence and recorded as a skip with a human reason; a raw `23P01` is also caught so one clash never aborts the batch. `p_confirmed true` = Decision 38's bypass tick: after each assign it calls `mark_assignment_confirmed` (stamps `assignment_confirmed_by`, cancels the now-empty digest); `p_confirmed false` lets the AFTER trigger queue the one coalesced request per instructor per day. Availability (the Decision 37c HOURS warning, via `instructor_available_at_run`) is surfaced as an aggregate `outside_availability` warning, never a block — the validity-DATES hard refusal in `move_occurrence` is a skip, and does not fire for Reform's instructors (all `valid_on` everywhere). Returns `{assigned, skipped:[{occurrence_id, when, reason}], warnings}`. Never touches `class_series.instructor_id`.

**The month-clear.** `clear_month_assignments(p_studio_id, p_month date, p_clear_templates boolean)` (manager-up). Refused with PT409 only when `month_published(studio, month)` AND the month has any member booking `status <> 'cancelled'` ("This month is published and members have booked into it — change assignments class by class from the Schedule instead."); allowed for a draft month (publication on, not yet published — `month_published` false) with or without bookings, and for any month with zero non-cancelled bookings. Unassigns every scheduled occurrence in the studio-local month through the same `move_occurrence(p_clear_instructor)` path and withdraws the pending digests; returns the count. `p_clear_templates` (default ON in the UI): sets `class_series.instructor_id = null` for series with occurrences in that month, so FUTURE months start unassigned — template only; existing occurrences in OTHER months are untouched. (At a switch-ON studio, nulling the template re-fires `tg_assign_after_series`; the clear is a tool for the hand-assigning switch-OFF studio, where the Decision-43 early-return makes the template clear stick.)

**UI.** The Schedule block panel's Assign section gains the "Unassigned"-at-top dropdown, the three scope radios (with the 'Until' date input), the "Already confirmed with the instructor — don't ask them" tick (default ticked, as on the create form), and the result sentence ("Assigned Ada to 4 classes. Skipped 1: Mon 10 Nov 07:00 — Ada already teaches Reformer Flow at that time." plus the availability-warning sentence where applicable). Unassigned classes show no instructor line (Decision 17), never TBC/TBD. The Publish page gains "Clear all instructor assignments for this month" behind a confirm, shown on a qualifying month and the refusal sentence otherwise.

**Where:** Business Rules §5; Data Model §5; migration 193. **Status:** settled (42a only; 42b — bulk edits on `/series` — is a separate later build). **Extends:** Decision 38 (confirmation request), Decision 37 amendment (c) (availability warns), Decision 25 (no unpublish), Decision 17 (open shift). **Reuses:** `reassign_occurrence`/`move_occurrence` (the single-occurrence path), `mark_assignment_confirmed`, `queue_assignment_request`, the block panel.

### Amendment — the owner may clear a published month with bookings (Deanna, 1 Oct 2026)

clear_month_assignments may run on a published month that members have booked into, but only by an OWNER (not a manager), with an explicit acknowledgement. Member bookings are never touched by it — only the instructor comes off each class and the class becomes an open shift until assigned. Managers still get the refusal. Deanna, 1 Oct 2026.

**Why:** Reform's November is published (auto-published when publication was turned on, because eight real members had already booked) and the owner needs to strip the auto-assigned instructors from all 346 classes and assign by hand (Decisions 43/42a). Cancelling members' bookings to qualify is not acceptable, so the published+bookings refusal needed an owner-only exit.

**Mechanism (migration 194).** `clear_month_assignments` gains `p_acknowledge boolean default false` (a signature change, so the 3-arg function is DROPPED and recreated 4-arg, ACLs re-asserted — the 028 trap). Today's rule is kept; the published-AND-bookings branch now allows the clear when the caller is the studio OWNER (`coalesce(is_owner(p_studio_id), false)`, null-safe) AND `p_acknowledge` is true, otherwise the same PT409 sentence. A manager with acknowledge still gets PT409. The per-occurrence unassign path is byte-for-byte unchanged — `move_occurrence(p_clear_instructor => true)`: member bookings are untouched (`move_occurrence`'s member notification is gated on `v_moved and booked_count > 0`, and clearing the instructor is not a time move so `v_moved` is false; `queue_instructor_assigned` is skipped because the cleared instructor is null), pending Decision 38 requests are withdrawn, and `staffing → open`. **No member notification is queued** by the clear, confirmed by reading `move_occurrence`.

**UI.** On the Publish page, a published month with bookings shows the OWNER (not a manager) the sentence *"This month is published and N members have booked into M classes. Their bookings stay exactly as they are; every class becomes an open shift until you assign it. Members are not told."*, then a tick *"I understand — members' bookings are not affected"* and the Clear button (disabled until ticked), with the same "also remove from the recurring classes" tick as a draft-month clear. A manager still sees the refusal sentence.

**Status:** settled. **Extends:** this Decision (42a) and Decision 25 (no unpublish — so the only exit is an owner acknowledgement, never a withdrawal of the publication). **Reuses:** `is_owner`, the unchanged per-occurrence unassign path.

### Amendment — scope is the same weekday, and the dropdown defaults to the current instructor (Deanna, 1 Oct 2026)

**(a) Scope = same weekday.** A series may run on several weekdays with different instructors per day ("every Monday and Thursday at 11:00", Nikko on Mondays, Joseph on Thursdays). The 'month' and 'until' scopes resolve to the same series AND the same studio-local weekday as the clicked class, never the series' other weekdays. `assign_occurrences_for_period_run` adds `and extract(dow from starts_at at time zone <studio tz>) = <dow of the clicked occurrence>` to both scopes. Labels read "Every Thursday this month" / "Every Thursday until…", the weekday taken from the clicked class. The same weekday rule governs the Decision 47 cancel scopes.

**(b) The dropdown defaults to the current instructor.** The Assign dropdown includes and defaults to the class's current instructor (the block panel previously filtered them out, so a scope could not be applied to the same person without re-choosing them). When the class has an instructor the dropdown defaults to them at the top of "Qualified and available", labelled "{name} (current)"; "Unassigned" stays available. The button reads "Assign" when the chosen instructor differs from the current one, "Apply to {weekday}s this month" / "Apply until…" when it is the same person with a wider scope, and is disabled for "Just this class" with the same instructor. Server-side, the same instructor on an already-assigned occurrence is a no-op for that one and the rest of the scope is assigned.

**Status:** settled. **Extends:** this Decision (42a). **Reuses:** `assign_occurrences_for_period_run` (the weekday filter added to its existing scope resolution), the block panel.

### Amendment (c) — drag safety, and the top-up never re-creates a moved slot (Deanna, 2 Oct 2026)

On hosted, two Reform series ended up with occurrences at a second clock time on the same weekday (a Wed 07:00 series with 18:00 copies; a Sat 17:00 series with 09:00 copies). The most likely cause: a Day-view drag that changed the **time** as well as the instructor column (a slip between columns that also moved vertically), after which the nightly top-up (`generate_occurrences`) re-created the vacated slot — so the class read as *moved and also still there*. The scope bug this exposed (a period scope that swept both times) is fixed in migration 199; this amendment removes the CAUSE and makes any strays visible and fixable.

**(1) A drag that changes the TIME confirms; a drag that only changes the instructor column does not.** On the staff Schedule, a drag whose start instant differs from the class's current one opens a confirm — *"Move {class} from 07:00 to 18:00 on Wed 11 Nov? {n} members are booked and will be emailed."* — with Move / Cancel; a drag that keeps the time and only changes the resource column keeps today's behaviour (the instructor swap, which does not email members). This is distinct from the existing booked-members confirm (which only fires when members are booked): a time change always asks, because an unintended retime is the failure here. **Day view additionally snaps the drop to the original time unless the vertical movement exceeds one full slot**, so a drag that lands a class in a different instructor's column without a deliberate vertical move never retimes it — the slip that produced the strays can no longer change the time by accident.

**(2) The top-up treats a moved class as moved, not missing.** `generate_occurrences` must not re-create a slot for a series on a studio-local day where an occurrence of that series **already exists at any time** — so a class dragged from 07:00 to 18:00 on a Wednesday leaves one Wednesday occurrence, and the next nightly run does not add a 07:00 back. (Until now the materialise guard keyed on `(series_id, series_slot_at)` and the exact start instant; a moved occurrence keeps its `series_slot_at`, but a top-up that computed a fresh slot for that date and found nothing at that precise instant re-created it.) The per-day-per-series rule is the backstop: one class per series per day, wherever on that day it sits.

**(3) Strays are visible and fixable on the series page, never auto-corrected.** The series page gains a "Classes not at the usual time" list — its future scheduled occurrences whose studio-local time or weekday differs from the template's `time_of_day` / `BYDAY` — each with a "Move back" link that calls `move_occurrence` to the template time on that occurrence's own date. No automatic correction: a stray may be deliberate, and moving a class members have booked emails them, so it stays a one-click manager action.

**Status:** settled. **Extends:** this Decision (42a), Decision 37 (series editing / materialisation), Decision 2 (a significant move's free cancellation). **Reuses:** `move_occurrence` (the time-change confirm is its existing booked-members path; "Move back" calls it), `generate_occurrences` (the per-day guard added to its existing slot resolution).

---

## 42b — Bulk changes to recurring classes from the list

On the Recurring classes list a manager selects any number of series and applies one change to all of them: minimum bookings, tier (core/flex/always), room, end date, start date, or the template instructor (including Unassigned). A preview lists exactly what will change per series before anything is written; the apply goes through the SAME single-series functions the series page uses (`set_series_guarantee`, `update_series`, and the template instructor write) one series at a time inside one transaction with a savepoint per series, so every existing rule, warning and refusal applies unchanged; one audit line records the batch. Tier/minimum/room/date changes apply to the series and its future scheduled occurrences exactly as the single-series page does today — no new propagation rule; a room change that would double-book the room on some occurrence is refused for that series and listed. A start-date change on a series whose earlier occurrences have bookings is refused for that series and listed, never forced. The template instructor is a seed for future materialisation only (Decisions 42a/43): changing it never touches existing occurrences. Deanna, 1 Oct 2026.

**Mechanism.** `bulk_update_series(p_series_ids uuid[], p_change jsonb, p_preview boolean)` — a manager-up guarded wrapper over a service-role `_run` twin. The series must all belong to the caller's studio (resolved as `count(distinct studio_id) = 1` across the given ids, every id present; PT403 otherwise, before any work). `p_change` carries exactly ONE change: `{minimum}` / `{tier[, minimum]}` → `set_series_guarantee`; `{room_id}` / `{ends_on}` / `{starts_on}` → `update_series` (the room and date writer, which re-rooms/moves future occurrences and refuses `members_booked_on_dropped_classes` / `capacity_below_booked` exactly as the series page does); `{instructor_id}` → a direct `class_series.instructor_id` write under the `studiior.series_editing` flag (template only, trigger suppressed, no occurrence touched — the 42a/43 posture, since there is no single-series template-instructor writer to reuse). Each series runs inside a `begin … exception` subtransaction (savepoint); **preview** forces a rollback after calling the real function (with `confirm = true`, so a room clash surfaces as `update_series`'s non-empty `conflicts` array and is classified a refusal); **apply** keeps a clean result and rolls back only the one series that refuses or raises. A refusal is listed with the series name, its "Mon 07:00" slot and a human reason (a room clash → "the room is taken on some of its classes"; `members_booked_on_dropped_classes` on a start-date change → "earlier classes have bookings", on an end-date change → "later classes have bookings") — never silently applied. Returns `{ok, preview, change_type, changed:[…], refused:[{series_id, name, when, reason}], warnings:[{series_id, code}]}`; one `series.bulk_updated` audit row on apply. The standalone-flex warning from `set_series_guarantee` is carried through as a `standalone_flex` warning per series.

**The seventh change type — `{free_first_allowed}` — is NOT built**, because the Decision 30 amendment column (`class_series.free_first_allowed`) does not exist yet. When it lands, it is added as a seventh `p_change` shape.

**UI.** The list view (`/series?view=list`) gains a checkbox per row, Select all/none (over the active filter), and a "Change" bar — a dropdown (the six change types, the tier/minimum two shown only when guarantees or flex is on) with the matching input, a Preview button (disabled until at least one series is ticked), a preview table (Recurring class · change · note, scrolls inside its own container at phone width), and an Apply button carrying the count. The result sentence reads *"Changed N recurring classes. M refused: {name} {when} — {reason}; …"* (plus a standalone-flex line where applicable). The Grid view is not a selection surface — bulk edits are a list operation.

**Migration 195** (`20260832000000`). Tests: `test/bulk_series_test.sql` (space `b012`, 31 assertions — preview writes nothing (md5 unchanged); minimum/tier/room/ends_on applied to several series, past and cancelled occurrences untouched; a room clash refused and listed while the rest apply; a start-date change over booked earlier occurrences refused; the template instructor changed with the occurrence set md5 unchanged; foreign-studio and unknown ids PT403; a non-manager PT403; the audit row). Browser-verified as the Reform owner: a three-series minimum change previewed 3 rows and applied ("Changed 3 recurring classes.") with the series page reflecting the new minimum; a mixed end-date batch previewed one change + one refusal and applied to *"Changed 1 recurring class. 1 refused: Reformer Flow Mon 07:00 — later classes have bookings."*; at 375px no page overflow and the preview table scrolls in its container.

**Where:** Business Rules §5; Data Model §5; migration 195. **Status:** settled. **Extends:** Decision 42a (per-class/period assignment), Decision 37 (series editing). **Reuses:** `set_series_guarantee`, `update_series`, the `studiior.series_editing` flag, the single-series refusal reasons.

**Note (21 Nov 2026): series end-date fix.** An End-date-only change sets the end date and cancels the series' classes after it, and nothing else; it never replays the template over earlier dates. Classes moved off their series time by staff are left where staff put them.

---

## 41 — The sign-up confirmation redirect is chosen per studio, not from the project-wide Site URL

A member signing up at `reformcollective.studiior.app` clicked the confirmation link and landed on the **staff login** at `app.studiior.com`. Cause: `signUp` called `supabase.auth.signUp` with no `emailRedirectTo`, so GoTrue used the project-wide **Site URL** — one value for every studio, and it points at the staff app. A multi-tenant platform cannot use Site URL for this: **the redirect must be chosen per request from the member host.**

**`emailRedirectTo` is built per request from the member host, never a hardcoded slug and never Site URL.** `signUp` (and `resetPasswordForEmail`) pass `${memberOrigin}/auth/callback?next=${next}` where `memberOrigin` comes from `currentMemberOrigin()` (the actual request `Host` — `https://{slug}.studiior.app` hosted, `http://{slug}.lvh.me:3000`/`.localhost` locally) and `next` is the signup/login page's own `?next` (the embed passes `/class/{id}`), default `/`. The builder (`buildAuthCallback`) and the open-redirect guard (`safeNext` — a RELATIVE path only; an absolute URL, `//host`, `/\`, control char or non-string collapses to `/`) live in `lib/auth-redirect.mjs` — plain ESM so `node --test` runs them without a bundler (this project has no JS test runner; Node 20 here cannot import a `.ts`), with a sibling `.d.ts` for the app.

**A new member callback route, `app/member/auth/callback/route.ts`**, handles both shapes GoTrue may send — `?code=` (`exchangeCodeForSession`) and `?token_hash=&type=` (`verifyOtp`) — establishes the session with the `@supabase/ssr` cookie client (a Route Handler can write cookies; a Server Component cannot), then redirects to `next` only if `safeNext` keeps it. On any failure it lands on the studio's own **member** `/login?error=confirm`. **The redirect base is the request's own `Host` header, not `url.origin`** — behind the middleware rewrite (and bound to `localhost` in dev) `url.origin` is the server origin, so redirecting there would send the member to the staff login, the very bug. The route lives in the member subtree so the middleware host rewrite reaches it, and middleware lets `/auth/callback` through **without a session** (there is none yet) — it rewrites into the member subtree but skips the session refresh so the route owns the cookie write. **The download routes and everything else are unchanged.**

**Supabase config.** `additional_redirect_urls` gains the local member globs (`http://*.lvh.me:3000/**`, `http://*.localhost:3000/**`) — without the host on the allowlist GoTrue silently ignores `emailRedirectTo` and falls back to Site URL, so this is load-bearing, verified locally (the confirmation email's `verify?redirect_to=` carried the member host, not Site URL). **Hosted `Authentication → URL Configuration` must list `https://*.studiior.app/**` in Redirect URLs**, and **Site URL is no longer relied on** (leave it at a neutral page). The confirmation email body is a **neutral, studio-agnostic** template (`supabase/templates/confirm.html`, wired in `config.toml` for local, pasted into the hosted dashboard once): "Confirm your email", one button, "You're creating an account to book classes with a studio that uses Studiior" — because auth templates are project-wide. Per-studio branding of auth emails is a **later decision** via the Send Email auth hook. The sender stays `Studiior <accounts@studiior.app>` (a dashboard SMTP setting; local shows the CLI default).

**No migration; anon surface stays eleven.** Tests: `test/auth_redirect.test.mjs` (`node --test`, 4) — member host → correct callback origin, `next` must be relative, absolute/`//`/backslash `next` rejected; and the callback live-tested (a bad `code` and a bad `token_hash` each → the member host's `/login?error=confirm`, an absolute `next` neutralised). The full chain was proven locally through real GoTrue: the confirmation email's link carries `redirect_to=http://reform.lvh.me:3000/auth/callback?next=%2Fclass%2Fabc123`.

**Amendment — the sign-up loop.** The callback established the session and redirected to `next` (default `/`), but a fresh self-signup has **no member row** until `claim_member_by_email` runs — which only happened when they tapped the finish button on `/signup`. So Home (which needs a member row) sent them to `/login`, login succeeded, Home again → `/login`: a loop. Reproduced on hosted with a fresh address. **The confirmation callback now attaches the member itself**: after the session is established, `app/member/auth/callback/route.ts` resolves the studio from the request host (`studio_by_slug`) and calls `claim_member_by_email(studio_id)` — the SAME function the finish button calls, so there is one attach path. A null `failure_reason` (attached, or already linked in this studio — idempotent) **or** `already_claimed` → redirect to the safe `next`; any other reason (`email_not_verified`, `no_such_studio`) → `/signup`, which still shows the finish button and the reason; a confirmed-but-unattached member is **never** sent to `/`. The decision is a pure helper **`confirmDestination(sessionOk, claimReason, next)`** in `lib/auth-redirect.mjs` (node-testable). **The belt:** `memberScreen()` used to redirect a null context to `/login` for both "no session" and "session but no member row" — the latter is the loop, so it now redirects a **signed-in** user with no member row to `/signup` (via `currentUserId()`), and `/login` only when there is no session at all. This also fixes the `signIn` follow-up, which navigates to Home and so inherits the same routing. The `/signup` finish button stays as the fallback. **No migration.** Tests: `confirmDestination` (attached → next, `already_claimed` → next, `email_not_verified` → `/signup`, no session → `/login?error=confirm`) in `test/auth_redirect.test.mjs`; and `member_accounts_test` asserts `claim_member_by_email` for a verified user creates the member row and is idempotent on a second call.

**Amendment 2 — a self-signup has no `profiles` row.** With amendment 1 in place, the callback's `claim_member_by_email` then failed on hosted with `members_user_id_fkey`: `members.user_id` references `profiles`, and **nothing created a `profiles` row for a self-signup** — the invite path (`claim_member_account`) inserts one, `claim_member_by_email` never did, and there is no trigger on `auth.users`. So the member link/insert (both set `user_id = auth.uid()`) violated the FK, and every self-signup attach failed (3 confirmed users on production had no profile). Fix (migration 178, `claim_member_by_email` re-issued `create or replace`, ACL held — authenticated/service-role, **not anon**): before linking or inserting the member it does `insert into profiles (id, email, full_name) values (auth.uid(), u_email, coalesce(raw_user_meta_data->>'full_name',''))` (the name `signUp` sets) `on conflict (id) do nothing`; the member insert then takes first/last from that profile as before. **The `email_confirmed_at` gate is unchanged** — an unverified user is still `email_not_verified` and gets no profile. **Every other `user_id`→`profiles` FK is unaffected:** `notifications.user_id` is set only for staff-addressed rows (member notices carry `member_id`); `push_subscriptions` has no writer; `studio_staff` is profiled via the invite path; `member_bootstrap`/`getMemberContext` read names off `members`, not `profiles`. Test in `member_accounts_test`: a self-signup with NO profile gets one created (`full_name` from `raw_user_meta_data`), the member row inserted with the right first/last names, idempotent on a second call; an unconfirmed user is refused with no profile created.

**Amendment — login-page wayfinding (Deanna, 30 Sep).** Members and instructors sign in on the same tenant host but at different URLs (`/login`, `/instructor/login`), and neither page pointed at the other, so people landed on the wrong one. Each login now carries a small micro-text link across: the member login shows "Instructor? Sign in here" → `/instructor/login` (white 60% on a photo, `--ink-3` on the gradient), the instructor login shows "Member? Sign in here" → `/login` (`m-micro text-ink-3`). Same host, no new helper, no env, no migration; the member login's "the word Studiior never appears" rule still holds.

## 40 — Xendit is the second payment adapter (Part A: connect, one-time purchases, callbacks, reconciliation)

Decision 16 made payments provider-agnostic: `payments.provider` is `manual|stripe`, and a manual payment and a Stripe payment activate a membership, grant a pack and confirm a drop-in through the SAME `activate_purchase()`. **Stripe does not serve Philippine merchants; Reform Collective has a verified Xendit business account.** Xendit becomes provider `'xendit'`, through the same `activate_purchase()`, nothing else. **Studiior INITIATES every payment** (creating the Xendit Payment Session stamped with our own ids) and learns the outcome from Xendit's callback; it never scrapes Xendit for unexplained payments. **This is Part A — one-time purchases only. Subscriptions / monthly auto-charge are Part B, not built.**

**One-time only means non-recurring PLANS: `class_pack` and `drop_in`.** A recurring plan is a subscription (auto-charge = Part B), so its Buy button does not appear; recurring plans keep the Decision-16 "how to buy at the desk" text. The buyable products are the plans on `/account/plan` whose `type in ('class_pack','drop_in')` — each activates through `activate_purchase()` exactly as a cash pack does, so a Xendit pack and a cash pack are the same membership row, distinguished only by the `payments.provider` and `reference`.

**The Xendit facts, verified against docs.xendit.co and a live test-mode call, not guessed.** Create a session: `POST https://api.xendit.co/sessions`, HTTP Basic with the tenant's **secret key as the username** (empty password); body `reference_id` (OUR purchase id), `session_type:'PAY'`, `mode:'PAYMENT_LINK'`, `amount`, `currency:'PHP'`, **`country:'PH'` (required — the docs omit it from prose but reject without it)**, `customer`, `description`, `metadata {studio_id, member_id, kind, plan_id}`, `success_return_url`, `cancel_return_url`; the response carries `payment_session_id`, `payment_link_url`, `status`. **AMOUNT IS IN MAJOR UNITS (whole pesos), not centavos** — proven live: a session created with `amount:1500` renders as **₱1,500** on the hosted checkout (centavos would show ₱15.00). Our DB stores `amount_cents`, so `xendit_amount = amount_cents / 100` on the way out and `amount_cents = round(xendit_amount * 100)` on the way back — the one unit assumption is isolated in a single helper each side. Session status: `ACTIVE|COMPLETED|EXPIRED|CANCELED`. Get status (for reconciliation): `GET /sessions/{payment_session_id}` → `status`, `payment_id`. Callbacks: the terminal events for a PAY session are `payment.succeeded`/`payment.capture` (docs pages disagree on the name) and `payment.failure`, header **`x-callback-token`** equal to the tenant's callback verification token; the payload carries `event`, `business_id`, `created`, and `data` with `reference_id` (OUR purchase id), `payment_id` (Xendit's), `status` (`SUCCEEDED`), and `metadata`. **The webhook keys off `data.status = 'SUCCEEDED'`, not the event name**, so the name disagreement cannot break it. Test connection: `GET /balance` (Basic auth) — a harmless 200/401.

**Secrets: encrypted at rest under an env-only key, and the DB never holds plaintext.** `studio_payment_providers (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256, key_last4, test_mode, connected_at, connected_by, last_verified_at)`, PK `(studio_id, provider)`. The secret key and callback token are AES-256-GCM encrypted in the Next runtime under `INTEGRATIONS_ENCRYPTION_KEY` (32 bytes, base64, held ONLY in the Vercel env — never in the DB, never in the repo, never logged); the stored ciphertext is `v1.` + base64(iv‖authTag‖ciphertext). RLS makes the row readable **only by owner-role sessions** (`is_owner(studio_id)`), and the purchase path reaches the secret through a SECURITY DEFINER `xendit_checkout_context(studio_id)` that returns the secret ciphertext + `test_mode` to an authenticated member of that studio — **the ciphertext is useless without the env key**, which lives only in the server runtime, so this respects the no-service-role-client rule (the member's server action decrypts and calls Xendit; the browser never sees ciphertext or key). **Why a table and not Vault** (where the Stripe platform secret lives): these are PER-TENANT secrets, one row per studio, connected and rotated by the studio owner through the app — Vault is a platform-wide store with no per-tenant CRUD or RLS. **What it costs:** ciphertext sits in a queryable table; the mitigation is that it is AES-GCM under a key the DB does not have and RLS is owner-only, so a full table read yields nothing usable.

**The callback token is stored BOTH as ciphertext AND as a sha256 hash, and the hash is the load-bearing one.** `xendit_webhook` is granted `anon` (a callback carries no session) — so, exactly like `stripe_webhook`, the credential must be verified INSIDE the function in SQL, or the anon RPC would be an unauthenticated "activate this purchase" surface that the Next route's own token check cannot protect (anyone can call the RPC directly, bypassing the route). Stripe verifies an HMAC in SQL against a Vault secret; Xendit's token is per-tenant and encrypted under an env key the DB cannot read, so the webhook instead verifies `encode(digest(p_token,'sha256'),'hex') = callback_token_sha256` for the studio resolved from the payload's `reference_id`. The ciphertext is kept for parity/rotation; the hash is what gates activation. **The route is a thin pass-through**: it hands the raw payload and the `x-callback-token` header to `xendit_webhook(p_event jsonb, p_token text)` and maps `PT401`→401; all tenant resolution and token verification happen in SQL. This is the `stripe_webhook` shape faithfully — the credential is an argument, checked in the function.

**`xendit_webhook` is the TWELFTH pre-login surface.** It is SECURITY DEFINER, granted anon, and guards inside: resolve the purchase from `reference_id` (unknown → `ignored`, stores nothing); verify the token hash for that purchase's studio (mismatch → `PT401`, stores nothing); store the event idempotently (`xendit_events.event_id` unique, `on conflict do nothing` → replay is `duplicate`, no second activation); require the purchase still `pending`; on a success event require `amount` and `currency` to match the purchase when the payload carries them (mismatch → refused + logged, no activation); then call `activate_purchase(..., p_enforce_seat_cap => false)` (money already captured — never refuse a completed payment, the Stripe-checkout rule), insert the `payments` row (`provider='xendit'`, `reference` = Xendit `payment_id`), and flip the purchase to `succeeded`. A failure event flips it to `failed` and notifies the member. The canonical anon list becomes **twelve** (the eleven plus `xendit_webhook`), asserted in the migration and named in `public_schedule_test`; nothing else becomes anon.

**A pending-intent tracker, because there is no `purchases` table and `payments` is money that MOVED.** `payments` records money received (written on success, as the Stripe handler does); it has no plan/session columns and mixing a pending intent into it muddies "payments = what was actually paid". So `xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status pending|succeeded|failed|expired|cancelled, payment_session_id, payment_link_url, xendit_payment_id, failure_reason, created_at, updated_at, completed_at)` is the intent + session tracker; its `id` is the `reference_id` we send Xendit, and it is what the member's `/purchase/{id}` poll screen reads. On success the `payments` row is written with `provider='xendit'` and `reference` = the Xendit payment id, so the existing revenue/payments screens show it with no change beyond a provider label.

**`xendit_events` is the idempotency ledger:** `(id, studio_id, event_id unique, event_type, payload, received_at, processed_at, purchase_id)`, stored only AFTER token verification, unique on `event_id` (`coalesce(data.payment_id, event.id, sha256(payload))`), so a replay is a no-op.

**Reconciliation is two pieces, because the outcome can only be learned from Xendit (env key + an HTTPS call), which a pg_cron SQL function does not have — and a cross-tenant AUTOMATIC ask-Xendit would need either a service-role client (forbidden) or a thirteenth anon secret-returning surface (forbidden by "anon is exactly twelve").** A pure SQL sweep cannot decrypt the AES-GCM secret (no env key in the DB) nor make the Basic-auth GET; and any cross-tenant function that returned secrets to a client role would be the very leak the encryption exists to prevent. So the rule-respecting realization: **(1)** a pg_cron sweep `xendit_reconcile_sweep()` (service context — the "existing sweep mechanism") marks purchases pending beyond a generous window (2 h) as `expired` and notifies the member, writing one `audit_logs` row per pass. This is safe precisely because it does NOT decide success: **the webhook activates any not-yet-`succeeded` purchase, not only a `pending` one**, so a late or retried success callback still lands (and Xendit retries webhooks on a non-2xx). **(2)** an owner-triggered **"check pending payments with Xendit"** on the settings screen: an owner session (owner-guarded) decrypts THIS studio's own key and `GET /sessions/{id}` for its pending purchases, applying `COMPLETED` via the same activation path and `EXPIRED`/`CANCELED` as a mark-and-notify. This asks Xendit where the rules allow it — owner-scoped, per-tenant — and keeps the anon surface at exactly twelve, with no service-role client and no shared cron secret. **Cost, stated:** there is no fully-automatic cross-tenant "ask Xendit" — a missed callback is caught by Xendit's own webhook retries, then by the owner's on-demand check, and only its local expiry is automatic.

**Payments UI:** the existing payments/revenue screens show `provider='xendit'` with the Xendit `payment_id` as the reference. **No Xendit-initiated refunds in Part A** — refunds stay on the existing adjustment path (`record_refund`), and the screen says so.

**The member's `has_payment_provider` stays Stripe-specific** — it gates a saved-cards screen whose language ("add a card, it is saved for next time") is untrue of Xendit's hosted checkout, so overloading it would mislabel that screen. Instead `member_bootstrap` gains a separate `xendit_enabled` flag (a connected `'xendit'` provider row exists), and `/account/plan` shows Buy on one-time plans (`class_pack`/`drop_in`) only when it is true; a studio with no provider still shows the unchanged "how to buy" text.

**Amendment — expired is not final.** The local reconcile sweep marks a purchase `expired` after a generous window, but the member may have paid: a local timeout cannot be the last word. The activation path already honoured this — `xendit_activate_success_internal` skips only an already-`succeeded` purchase, so both `xendit_webhook` (a later `payment.succeeded`) and `xendit_apply_session` (the owner's "check with Xendit" reporting `COMPLETED`) activate an `expired` purchase, with the amount/currency checks unchanged. What was missing was a **trace**: `xendit_activate_success_internal` is re-issued (migration 177, `create or replace`, ACL held — service-role only, anon stays EXACTLY TWELVE) to write an `audit_logs` row **`xendit.expiry_overridden`** (carrying `prior_status` and the Xendit `payment_id`) whenever the purchase it activates was `expired`, so a paid-after-timeout activation is auditable. A replay is still a no-op (the event idempotency and the `succeeded` short-circuit both hold). Test in `test/xendit_test.sql`: mark a purchase `expired`, deliver a `payment.succeeded` → the membership/pack activates and an `xendit.expiry_overridden` audit row is written; a replay returns `duplicate` with no second activation.

**Amendment 2 — the callback must never 500 on a sample payload.** Xendit's "Test and save" on the Webhooks page posts a sample `payment.succeeded` whose `reference_id` is NOT a UUID (`a5151a05-…-1ref3e7fb3a`, currency IDR, `business_id` `sample_business_id`), with a valid `x-callback-token`. `xendit_webhook` resolved the purchase by casting `reference_id::uuid` BEFORE verifying the token, so the cast raised `22P02` and the route returned **500 with the raw Postgres message** — Xendit then refuses to save the URL. Fix (migration 179, `create or replace`, ACL held — anon stays EXACTLY TWELVE): **verify the token FIRST by the studio that OWNS it** (`callback_token_sha256` → studio; the token is the per-studio credential), THEN validate `reference_id` against the UUID regex before casting. A bad reference, an unknown purchase, or a purchase belonging to a **different** studio than the token matched (cross-tenant) is stored in `xendit_events` (marked processed, with the reason) and returned as `{result:'ignored'}` — **never raised**; only a token matching no connected studio raises `PT401`. The return key became `result` (was `status`). **The Next route** maps `ignored`/`duplicate`/`processed`/`refused` (no error) → 200, `PT401` → 401, and anything else → 500 with a **generic** `{"error":"callback failed"}` (the real error only in the server logs — never echo a database message to the caller). Tests: the exact hosted sample with a valid token → 200 `{result:'ignored'}`, event stored, nothing activated; a valid reference to ANOTHER studio's purchase with this studio's token → `cross_tenant` ignored, not activated (teeth); wrong token → 401; the succeeded/duplicate/mismatch cases unchanged. Verified live: the exact sample through the route returns 200 (not 500).

**Amendment 3 — the `customer` object needs `reference_id`, and the dedupe key needs the event type.** Two fixes. **(a)** Tapping Buy failed with *"customer must have required property 'reference_id'"*: Xendit's `POST /sessions` requires the `customer` object to carry `type` + `reference_id` + `individual_detail` (verified against docs.xendit.co — `customer.required = [type, reference_id, individual_detail]`, and `reference_id` must be **alphanumeric with no special characters**). `lib/xendit.ts` `buildSessionBody` (extracted pure, so it is unit-testable) now sends `customer = { reference_id: <member id with hyphens stripped>, type: 'INDIVIDUAL', email, individual_detail: { given_names, surname } }`; the buy action reads the member's `first_name`/`last_name`/`email` (own-row RLS) for it. **The whole session request is a client-side call, exercised only against Xendit** (there is no JS suite for `lib/xendit.ts`); it is verified LIVE against Reform's test account — the real `buildSessionBody` output returns **201**, and a compiled unit assertion confirms the shape (hyphen-stripped `reference_id`, `individual_detail.given_names`/`surname`, no customer when the ids are absent). **(b)** The event idempotency key was the payment id alone, so a `payment.failure` and a later `payment.succeeded` for the same payment id would collide as a "duplicate" and the success would never activate. Migration 180 re-issues `xendit_webhook` (`create or replace`, ACL held, anon stays TWELVE) so the `event_id` is `<event_type>:<payment_id-or-id-or-hash>` — the two are now distinct events. Test in `test/xendit_test.sql`: a `payment.failure` then a `payment.succeeded` for the SAME payment id → both processed (two stored events), the success not a duplicate.

**Amendment 4 — resolve the purchase robustly (Xendit appends a suffix to the payment's `reference_id`).** A real hosted purchase (PHP 8,500 pack) succeeded at Xendit but the app stayed on "Confirming your payment…": Xendit's PAYMENT object carries `reference_id = <our session reference_id>_<suffix>`, so the UUID-regex check filed the callback as `bad_reference` and ignored it. Fix (migration 181): the callback resolves the purchase in order via a shared `xendit_resolve_purchase(data)` — **(1)** `data.metadata.purchase_id` (now stamped into the session metadata on creation — the authoritative path), **(2)** `data.payment_session_id` matched to the session id stored on the purchase, **(3)** `reference_id` with any `_suffix` stripped and validated as a UUID; only if all three fail is it `bad_reference`. Token-first order and the cross-tenant check (the resolved purchase's studio must match the token's) are kept; amount/currency unchanged. **Recovery for a callback filed before the fix:** `xendit_reprocess_ignored(studio)` (manager-up) re-runs the resolution on the studio's STORED ignored events and activates any that now resolve to a pending success (idempotent); it is folded into the settings **"Check pending payments with Xendit"** action, which also GETs each pending purchase's session status and activates a `COMPLETED` one. **For the member's specific stuck purchase, the recovery is that button** — its session is `COMPLETED` at Xendit, so the session-status GET activates the pack even though no resolvable callback event was stored. The **"Confirming your payment…"** screen already gives up after 2 minutes with "we'll email you" (a 120s poll cap), so it does not spin forever. `test/xendit_test.sql` grows to 59: a `<uuid>_SUFFIX` reference activates; a bad `reference_id` with `metadata.purchase_id` activates; a stored ignored event reprocesses to activate a pending purchase and is idempotent; a non-manager is refused `xendit_reprocess_ignored` (PT403); the sample still returns `ignored`. Verified on hosted read-only that the only stored events were the two "Test and save" samples (`bad_reference`) — the member's real callback was never stored, which is why the session-status recovery (not a stored-event replay) is what activates her purchase.

**Amendment 6 — reuse the Xendit customer, don't recreate it.** (Labelled "amendment 5" in the request, but 5 was `payment_session.completed`.) A member's SECOND checkout failed 409 *"customer: The reference_id entered has been used before"* — the first checkout created a Xendit customer with `reference_id` = our member id, and Xendit refuses to create it again. Verified live: a customer object with a fresh `reference_id` → 201 + `customer_id`; a second session with `customer_id` (no customer object) → 201; a third with the same `reference_id` in a customer object → 409; `GET /customers?reference_id=…` → the existing id. Fix (migration 183): a small `member_payment_customers (studio_id, member_id, provider, customer_ref)` table (a table, not a column on `members`, so `guard_member_self_update` is untouched and a second provider slots in later), RLS member-self-read + desk-up-staff-read, written by the SECURITY DEFINER `xendit_set_customer` (guarded to the member). On checkout the buy action reads the stored `customer_ref`: present → send `customer_id` (no customer object); absent → send the customer object and, on the 201, store `data.customer_id`. If Xendit still reports the `reference_id` used (the id was lost — the pre-fix state), it looks the customer up via `getCustomerByReferenceId` (`GET /customers?reference_id=<stripped member id>`), stores it, and retries the session once with `customer_id`. `buildSessionBody` sends `customer_id` XOR the customer object. Tests: `xendit_set_customer` stores + upserts, a member sees only their own row (not another studio's), desk-up staff see their studio's, a non-member is refused PT403; the `buildSessionBody` branches are asserted (compiled). Verified live: two sessions for the same member → both 201.

## 39 — Instructor class reminders (their week ahead, and the evening before)

An instructor with a login should get their schedule pushed to them, not have to open the app — the same courtesy the member app gives. **Per-tenant, opt-in, OFF by default** (`studio_settings.instructor_class_reminders`), Settings → Instructors under booking alerts; Reform turns it on. Two emails, in **studio time**, through the existing notifications pipeline and templates, **only to instructors WITH A LOGIN**, **published months only**, **scheduled occurrences only**:

1. **Weekly digest — Sunday 18:00 studio time.** *"Your classes this week"*, Monday to Sunday, grouped by day, each line: time, class type, room, headcount/capacity, plus the add-to-calendar/feed link that already exists (Decision 33). **Skipped when the instructor has no classes that week.**
2. **Evening-before reminder — 19:00 studio time.** Tomorrow's classes for that instructor, same line format. **Skipped when none.**

**Dedupe key per instructor per digest per date**, so a re-run never sends twice. Scheduling via the **existing sweep/cron mechanism** the booking alerts use (a 15-minute sweep that checks each studio's local clock and fires once past the threshold, the dedupe making it idempotent); a durable **`audit_logs` row per pass**. A class **cancelled after** the email is not re-sent — the booking-alert precedent already accepts this (the calendar feed is the live channel). Not anon; the anon surface stays **exactly eleven**. No new enum values.

**Recorded before code**, in the family of Decisions 33/38 (per-tenant instructor communication switches, off by default).

---

## 38 — Instructors confirm the classes the studio assigns them (assigned is not agreed)

The owner builds the timetable and assigns instructors to classes. Today that assignment is **silent to the instructor** — a class lands on their week with no ask, and the studio has no signal whether the person who is meant to teach it has even seen it. **Assigned is not agreed.** The instructor should be able to see what they have been given, **confirm** it, or **hand it back** — in the app, with an email nudge — **without the owner's assignment ever being blocked or undone by the instructor's silence.** Silence changes nothing: the class stays on the timetable, assigned, unconfirmed.

**Per-tenant, opt-in, OFF by default** (`studio_settings.assignment_confirmations`), so a studio that never turns it on sees no trace (the `all_off` canary proves it). Reform turns it on in Settings → Instructors, beside booking alerts, help text *"Instructors are asked to confirm classes you assign them. Unconfirmed classes stay on the timetable."*

**A request is recorded, not a state machine.** `class_occurrences` gains `assignment_requested_at` and `assignment_confirmed_at` (both timestamptz, null = never asked / not confirmed). A request is stamped whenever an occurrence **becomes assigned to an instructor who has a login** while the setting is ON — through **any** path (series materialisation, one-off create, move/reassign, engine assignment), because it is a **trigger on `class_occurrences`** (the "a booking is made from four places" lesson), not a call bolted onto each writer. **Reassignment to a different instructor clears both and re-requests** for the new person; **unassigning clears both**. Classes assigned **before** the setting turned on are **not** retroactively requested — the trigger only fires on the assignment event; the series page carries an explicit **"Ask {instructor} to confirm"** action that requests all future unconfirmed occurrences of that series.

**One email per instructor per day, coalesced**, through the existing notifications pipeline and the coalescing pattern Decision 33's booking alerts use (a per-instructor-per-day dedupe key, the pending list recomputed into the payload, scheduled for the end of the studio-local day so the day's assignments arrive as one digest), listing the classes **grouped by series** (*"Every Mon 07:00 Reformer Flow — 8 classes, 9 Nov to 20 Dec"*) with a link to My schedule. **Published months only**, same as booking alerts (an instructor cannot see a draft month, so it is not emailed about one; the request timestamp is still recorded, and the in-app ask appears when the month publishes). **No reminders, no deadline, no auto-unassign** — silence is a permanent, harmless state. A per-tenant deadline and reminders are **deferred**.

**Confirm and decline.** The instructor's My schedule gains a **"Needs your confirmation"** section at the top — future occurrences assigned to them, requested, not yet confirmed, grouped by series, with **"Confirm all"** and per-class **"Confirm"** / **"Can't make it."** `confirm_assignment(occurrence)` (SECURITY DEFINER, guarded to the **assigned** instructor) stamps `assignment_confirmed_at`.

**"Can't make it" = a cover request, per Decision 18, unchanged.** An instructor never releases a class themselves. "Can't make it" calls the **existing `withdraw_from_shift()`**: it raises a **cover request**, the owner/managers get the **existing cover notification**, and the class **stays assigned to the instructor** until someone covers it — it never becomes open by itself. Nothing about the confirmation state changes on decline: the class stays **requested-and-unconfirmed** until it is covered or confirmed. There is **no `decline_assignment` function** and no Decision 18 amendment.

**Owner-side state, never a blocker.** The roster and the schedule calendar show a small state on assigned classes — a confirmed tick, "awaiting" when requested and unconfirmed, nothing when never asked. The series page shows **"6 of 8 confirmed."** None of it gates or reverses the assignment.

**RLS and boundaries.** An instructor sees and confirms only their **own** requested classes; front desk cannot confirm or decline on anyone's behalf (the confirm/decline guards key on `auth_instructor_id` = the occurrence's instructor). Not anon; the anon surface stays **exactly eleven**. No new enum values.

**Recorded before code.** Decision 18 is **unchanged** — an instructor never releases a class themselves — and this adds a new per-tenant switch in the family of Decisions 24/25/33.

### Amendment — the "already confirmed" bypass (paper-first studios)

Studios usually agree the month with instructors **on paper first**, so asking again in the app is the exception, not the rule. When `assignment_confirmations` is ON and an instructor is selected, the calendar create form (one-off **and** repeating) and `/series/new` show a tick **"Already confirmed with {instructor} — don't ask them", DEFAULT TICKED**. Ticked → every occurrence created is stamped `assignment_requested_at = now()` **and** `assignment_confirmed_at = now()` **and** a new column `assignment_confirmed_by` (uuid, the staff user; **null when the instructor confirmed themselves**), so it reads as confirmed everywhere and **never enters the request digest**. Unticked → today's behaviour (request stamped, digest queued). The series page gains **"Mark all confirmed"** beside "Ask {instructor} to confirm" — the same stamping, for series created before this. Roster/schedule chips are unchanged (confirmed is confirmed); the **series page summary splits "confirmed by studio" vs "confirmed by instructor"** (by whether `assignment_confirmed_by` is set). **Reassignment to another instructor clears all three stamps and re-requests**, as before. When the setting is **OFF** the tick is hidden and nothing is stamped. The mechanism is one manager-up writer (`mark_series_confirmed` / `mark_assignment_confirmed`) that stamps and then **re-runs the digest queue, which cancels the now-empty scheduled digest** rather than sending a "please confirm" for classes already confirmed.

---

## 37 — A class OR a repeating series is created from any empty slot on the Schedule calendar, all three views

Migration 089 gave the calendar click-to-create, but **one-off only**, on **Day view alone**, and the form said in words "Repeating classes live in Recurring" — the deliberate narrowing recorded in migration 089's notes: "a calendar that silently created a year of classes from one click would be a bad surprise; recurring belongs at /series where the whole rule is visible." **Deanna has overridden that narrowing for the tenant.** The studio should be able to click any date/time on **Day, Week or Month** and create **either a single class or a weekly series** without leaving the calendar — provided the whole rule stays **visible inside the form** so nothing is hidden (which is the concern 089 raised, answered rather than dismissed: the surprise came from hiding the repeat, not from allowing it).

**The form is one unified create panel.** Fields, in order: class type; an instructor dropdown (active instructors + "Unassigned", defaulted to the clicked column on Day, **required to choose** on Week/Month where there is no column); the guarantee tier via the existing `TierField` (shown only when the studio has guarantees/flex on, as today); date and start time prefilled from the click — **Month has no time**, so the time field is editable and **required** there; duration/capacity as today; a **"Repeats weekly" toggle, OFF by default**. When ON: a days-of-week multi-select defaulted to the clicked weekday, and an **"Until" date, required, after the start**. A **live summary** reads back the whole rule — *"Every Mon and Thu 07:00 with Rhon until 20 Dec — 24 classes"* — so a studio sees exactly what one press will make.

**Server — no second series creator, no new SQL.** A one-off goes through the **unchanged** `create_occurrence()` path (migration 089's gate, the same one `move_occurrence` uses). A repeating class goes through **the same mechanism `/series/new` uses** — the `class_series` INSERT whose 057 trigger materialises twelve months and 061 assigns — with `rrule = FREQ=WEEKLY;BYDAY=…`, `starts_on` = the clicked date, `ends_on` = the Until date, and the tier applied through the existing `set_series_guarantee()` (the canonical per-series tier writer, which `/series` already uses on the detail page). The series **name is derived from the class type**, as the one-off's occurrence name is. The insert and its validation are **extracted and shared** with `createSeries` rather than duplicated. The blocks the series mechanism surfaces are surfaced in the form as the one-off's are (RLS → owners/managers only, a rule the parser refuses → PT422, no location, and the form requiring a room when the studio has more than one); the per-week room/instructor clashes are handled by the generator exactly as `/series/new` handles them (the weeks that clash are skipped, `generate_occurrences` being revoked from clients so there is no client path to report them per-week — the same behaviour `/series/new` has always had). On success the panel shows any warnings (the `standalone_flex` heads-up from `set_series_guarantee`) and a **"View series"** link to `/series/{id}`.

**Calendar — slot selection on all three views.** `onSelectSlot` was gated `if (view !== "day") return` because instructor columns (resources) exist only on Day. It is enabled for Week (start/end wall time, no resource → the instructor is chosen in the form) and Month (a date only → the time is entered in the form).

**The instructor-column default gains a visible toggle.** Day view hides instructors not teaching that day (a column per instructor does not scale — the migration-that-added-columns lesson), switchable today only through a "Showing the N…" text link. That default stays, but a visible **"Teaching today / Everyone"** toggle joins the toolbar beside the instructor filter, carried in the URL (`?all=1`) like the filter, so it survives navigation.

**Recorded before code, per this project's rule.** No decision-log entry contradicts this; it amends migration 089's stated narrowing, and 089's own reason (keep the whole rule visible) is honoured by the form rather than by forbidding the feature.

### Amendment (c) — a series assigned to an instructor warns on weeks outside their agreed dates, and blocks nothing

A one-off `create_occurrence()` **hard-blocks** an instructor outside their agreed availability dates (`instructor_valid_on` false → `outside_availability_dates`); the series-materialise path (the 057 trigger's `generate_occurrences`) does **not** consult `instructor_valid_on` at all, so a repeating series assigned to an instructor is created whatever their stated dates. Rather than teach the generator to block (which would refuse weeks and complicate building a month before anyone has submitted dates), a series **keeps every week assigned** and **warns**: both create paths (the calendar slot-create and `/series/new`) surface *"3 weeks are outside Rhon's agreed dates."* alongside the existing skipped-weeks warning. **No block, no diversion to open shifts** — the studio built it deliberately and is simply told. The count is the future scheduled occurrences of the series whose assigned instructor is not `valid_on` their local date; with **no availability rows** (the state of every Reform instructor today) `instructor_valid_on` is true everywhere, so there is **no warning** — the warning only appears once an instructor has submitted a month that excludes these weeks. **The one-off's hard `outside_availability_dates` block is to be revisited** once real instructors are submitting months (it may want to become a warning too, for consistency); recorded, not changed here.

---

## 36 — The member app's booking horizon is the MEMBER's, resolved exactly as book_class rule 2.1.2 does (amendment to the booking-window rule)

Business rule **§2.1.2** has always said the booking window is the member's **highest-priority usable membership's plan window**, falling back to `studio_settings.booking_window_days` — "a plan-level override wins over the studio default." `book_class()` implements it: it reads `membership_plans.booking_window_days` from the member's highest-priority usable plan (recurring > trial > pack, earliest expiry; the row also carrying the daily cap) and coalesces to the studio value. **The member app never learned this rule.** `member_bootstrap` (migration `20260831680000`) exposed only `coalesce(studio_settings.booking_window_days, 30)` — the studio value alone — and `lib/member.ts` / `app/member/book/page.tsx` built "Opens for booking …", "Classes start …" and the class-detail gate from it. So a member on a **60-day plan** at a studio whose row still holds the onboarding default of **30** saw "Opens for booking Saturday 10 October" for a 9 November class that `book_class` would have **accepted**. **The screen and the rule disagreed, and the rule is right** — a member turned away from a class they could book is the worst version of this bug.

**The fix makes divergence impossible rather than copying the rule into TypeScript.** The §2.1.2 resolution is extracted into one function, **`member_booking_window_days(p_member_id)`** — SECURITY DEFINER, guarded so the caller must be the member, staff of that studio (`is_desk_up`), or a trusted backend role (`is_service_context()`), never anon; it replicates book_class's **exact** row selection (the same `booking_window_days IS NOT NULL OR max_bookings_per_day IS NOT NULL` filter and priority order, so it picks the same plan book_class does) and coalesces to the studio value. `book_class` is re-issued to **call it** for the window (keeping its own read of the same row for the daily cap; behaviour identical, the existing suites prove it), and `member_bootstrap` resolves `booking_window_days` **through the same function**. One definition of the horizon, read by the rule and the screen alike — a second implementation would have agreed exactly once. The guard mirrors book_class's own permission (`is_service_context() OR is_desk_up OR is_self`) precisely, so calling it inside book_class can never refuse a booking book_class would allow.

**The client stops inventing 30.** `lib/member.ts` and the book page use the server-resolved value for all three surfaces; the `?? 30` fallback is gone. If the value is null (a studio with no setting AND no plan window), the screen does **not** substitute 30 — it fails loudly in dev, because a made-up horizon is the bug in a quieter form.

**Second gap, closed here: `studio_settings.booking_window_days` had no settings UI.** Its only writer was the onboarding wizard (`app/staff/onboarding-actions.ts`), so a studio could never change it after setup — the twenty-six-columns-without-UI trap again. Settings → Timetable gains **"How far ahead members can book"** (days), writing the column, with the help text **"A membership plan's own window overrides this."** so an owner understands the plan takes precedence. `scripts/audit-settings-ui.py` stops listing the column.

**Recorded before code, per this project's rule.** Migration `20260831760000`; teeth in `series`/`book_class`/`member_app` scope — the standing assertion is that `member_bootstrap.booking_window_days` equals what `book_class` used for the same member, and it fails if either side is changed to read the studio value directly.

### Amendment — the cancellation rule is shown before the tap (Deanna, 9 Nov 2026)

Decision 36 made the member app show the **booking-window** truth before the member taps Book. This is the symmetric rule for Cancel: show the **cancellation-cutoff** truth before the member taps Cancel, so a free class or a credit is never silently spent. The cutoff and the member's seat type decide the wording; the numbers come from settings (`cancellation_cutoff_minutes`), never typed; the times are in the studio clock; no em dashes.

**Before the cutoff**, under the Cancel button:
- Credit or free class: *"Free to cancel until {cutoff_time} on {cutoff_day}. After that your {credit | free class} is used."*
- Unlimited membership: *"Free to cancel until {cutoff_time} on {cutoff_day}. After that it counts as a late cancel."*
- Drop-in (paid or unpaid): *"Free to cancel until {cutoff_time} on {cutoff_day}."*

**After the cutoff, before the class starts**, the button stays and the line becomes:
- Credit or free class: *"It's less than {N} hours before class. Cancelling now uses your {credit | free class}."*
- Unlimited: *"It's less than {N} hours before class. Cancelling now counts as a late cancel."*
- Drop-in: *"It's less than {N} hours before class."*
The confirm sheet repeats the same sentence, with the buttons *"Cancel anyway"* / *"Keep my spot"*.

**Results** (the sentence the member sees after cancelling):
- Late, with a credit or free class used: *"Cancelled. Your {credit | free class} was used."*
- On time, credit returned: *"Cancelled. Your credit is back on your account."*
- On time, free class kept: *"Cancelled. Your free class is still yours."*
- Everything else: *"Cancelled."*

**Class already started**: the button is gone and the line reads *"This class has started."*

**Retired from the member app**: *"Cancelled, inside the notice period."* and the SQL `reason` sentence — the member now reads the seat-specific result above instead.

Build: a pure helper `lib/cancel-notice.mjs` picks the sentences from `{startsAt, cutoffMinutes, now, seatKind}`; the class page (full and modal), the Home card and `cancelBooking` in `app/member/actions.ts` all read it through the same helper, so the before-tap line, the confirm sheet and the result cannot drift. `member_bootstrap` carries `cancellation_cutoff_minutes` (confirm; add to the existing bootstrap reader if absent, no new RPC). Depends on Decision 30(d)'s "late cancel uses the free class" amendment (recorded alongside) so the free-class wording is true. Recorded 2026-11-09, before code.

---

## 35 — Check-in at the door: member self check-in with a geofence, a printed studio QR, and instructor scanning

Today check-in is a rotating code a member holds up and a desk **types back** (`resolve_checkin_code` verifies identity only, is desk-up, and the occurrence comes from the roster the operator is standing on; the instructor roster inserts `check_ins` directly as `'staff'`). Decision 35 moves the act to the door: a member checks themselves in **from their phone**, a printed studio QR opens the same flow, and an instructor **scans**. This replaces the kiosk-first idea — a shared tablet is deferred (§6 below).

**This amends Permissions §8 note 13**, which reads "Self check-in by presenting a rotating QR code, scanned at the desk." It now reads: a member may check themselves in from their phone, inside the window, when they are at the studio. The §8 table's Mem ⚠¹³ stays ⚠ (still conditional — window, location, waiver), and the amendment is written in the same breath as the migration, per this project's rule about a doc that disagrees with itself.

**1. Member self check-in, phone-first.** Inside the §8 window (`checkin_opens_minutes_before` / `checkin_closes_minutes_after` — the existing per-studio settings, migration 007; Reform to set 30/…), the Home "next class" card gains a **Check in** button. It calls a new **`self_check_in(p_booking_id, p_lat, p_lng, p_accuracy_m)`** — SECURITY DEFINER, guarded on: the booking being the **caller's own** (via `members.user_id = auth.uid()`, the `coalesce(...)` null-safe idiom, PT403 otherwise), the **window open**, the class **scheduled** and in a **published month** (Decision 25), the **waiver signed on the current required version** (the member gate at the door — see the flag below), and the **geofence** (§2). It writes `check_ins` with **`method = 'self'`**, `checked_in_by =` the member's own profile, and the **distance and accuracy** on the row — **never the coordinates** (§3/privacy: the lat/lng compute the distance and are then discarded). **It is SECURITY DEFINER precisely so no member INSERT policy is added to `check_ins`** — the existing invariant ("`check_ins` has no member insert policy and should not gain one") stands; a guarded function writes as its owner, the member never inserts directly. **Idempotent:** a second call for the same booking (the `check_ins.booking_id` unique index → 23505) returns the same `You're checked in` result, not an error. **Occurrence selection is a non-problem here:** the button is **per booking**, so a member with two bookings in overlapping windows sees **two cards** and taps the right one — nothing is guessed, which is the ambiguity a kiosk-with-a-bare-code would have had.

**2. The geofence — and it goes on `locations`, not `studios`.** `locations` is **not** dormant: every room, series and occurrence carries a `location_id`, and the seed creates a primary location. A geofence is a property of a **physical place**, so `latitude`, `longitude`, `self_checkin_radius_m` (default 200), `self_checkin_accuracy_cap_m` (default 150) and `self_checkin_requires_location` (boolean, default true) go on `locations`, and the check is against the **occurrence's own location** (`class_occurrences.location_id`), which is future-proof for multi-location and correct for a studio with two rooms across town. **The reported accuracy is added to the radius, but CAPPED first — because accuracy is client-supplied, and without a cap a phone reporting `±5000 m` would pass from anywhere.** So `self_check_in` refuses **PT422** with `reason`: `low_accuracy` when `accuracy_m` exceeds `self_checkin_accuracy_cap_m` (*"Your phone can't place you closely enough — try again outside, or show your code at the desk"*); `too_far` when `distance > radius + min(accuracy_m, accuracy_cap_m)`; `no_location` when the location requires it and none was supplied; and `studio_has_no_location` when the occurrence's location has no coordinates. The `low_accuracy` check runs first, so a phone reporting 4000 m at distance 50 m is **refused `low_accuracy`, not passed** — the cap is the whole point. The member screen requests browser geolocation **on the button press**, sends whatever it gets, and renders the reason as a sentence — *"You need to be at the studio to check in — or show your code at the desk."*

**Browser location can be faked, and this is a convenience gate, not a security boundary — stated plainly.** The only incentive to cheat is dodging a no-show mark; **pay is unaffected** (Decision 32: pay is from bookings, `greatest(booked_at_cutoff, booked_at_start)`, never attendance), self check-ins are **marked on the roster**, and the desk can **correct a self check-in to no_show** exactly as today. A studio that turns `self_checkin_requires_location` **off** has made both the phone button and the printed QR a **trust-based** check-in, and the settings copy says so.

**Staff UI:** Settings → Studio gets, for the primary location, a **coordinates** field, the **radius**, the **accuracy cap** (editable beside the radius), and the **require-location** switch. **No paid geocoding key**, so this is **lat/lng inputs** with an "**open in Google Maps to verify**" link (prefilled from the stored address where there is one) rather than an embedded map/pin — feasible with nothing bought, and honest about it.

**3. The printed studio QR.** Settings → Studio → **"Print check-in code"**: a per-studio **static** slug (`encode(gen_random_bytes(...),'hex')`, re-mintable — re-minting kills the old printout), rendered as a QR encoding **`{member_app}/checkin/{slug}`** — **a URL that opens the member app**, not a credential. Scanning it opens a screen that runs the **same** `self_check_in` (window + geofence + waiver) for the member's open booking at that studio. Signed-out → login, then return to the same screen. It is a **shortcut, not an identity**: it says which studio, the member's session says who; with `require_location` off it is trust-based (above). **Do not confuse the two QR codes:** the **member's personal** QR keeps encoding the **8-char rotating code** (scanned BY staff/instructor, §4); the **printed studio** QR encodes a **URL** (scanned BY the member's own camera to open the app).

**4. Instructor scanning.** A new **`instructor_resolve_code(p_occurrence_id, p_code)`** — guarded on `auth_instructor_id(studio) =` the occurrence's instructor **AND** the window open — returns the member **only if booked in THAT occurrence** (the roster context supplies the class, as it does for the desk). The roster **CheckIn writes `method = 'instructor'`** — a **new `checkin_method` enum value**, which needs its **own migration first** (a new enum value cannot be used in the transaction that adds it — the recorded enum trap). In the same enum migration, **the importer switches from `'staff'` to `'import'`** (also a new value) so that `'staff'` finally means *a human at the desk* — existing imported rows keep `'staff'` (historical; the change is not retroactive, noted so nobody reads old imports as desk check-ins). Camera scan on the roster uses **`BarcodeDetector` with a jsQR fallback**, and the **typed-code box stays as the always-works path** (a camera that will not focus in a dark studio is a real thing). The member's personal QR keeps encoding the 8-char code, so one code serves both the desk and the instructor scanner.

**5. Roster and records.** The staff and instructor rosters show the **method per checked-in member** (self / scanned / desk) and, **for self, the distance** — the stored `distance_m`. The raw lat/lng are **never stored** (they compute the distance in `self_check_in` and are discarded); only `distance_m` and `accuracy_m` persist on `check_ins`. The desk can correct a self check-in to `no_show` as today. **Reports are unchanged** — a check-in is a check-in whoever made it, and pay never read attendance anyway.

**6. Kiosk role — DEFERRED, not in this decision.** A shared tablet at the counter is a possible later addition: a sixth role, contained by auditing every `auth_staff_studios()`-scoped policy (a plain staff row inherits every staff read, which is the real work), and `resolve_checkin_code`'s desk-up guard widened or a new function. Recorded here so it is a deliberate later choice, not a forgotten one.

**7. Off by default by EXISTENCE, no switch.** Self check-in is on when the occurrence's location **has coordinates**. With no coordinates and `require_location` on, the Home button is **absent** and the printed QR screen says "check in at the desk" — the challenge/announcement optional-by-existence pattern. **The `all_off` canary is unchanged:** its studio sets no coordinates, so the new columns default null, nothing is self-checkable, and no sweep or trace appears — asserted as absence, not a new zero.

**Contradictions and tensions flagged (per the brief):**

- **The member waiver-at-the-door applies at EVERY door — decided (b).** Decision 34 put the member re-sign check at **booking** (`book_class` 2.1.4) and the *guest* re-sign check at the **door** (`enforce_guest_waiver`, scoped to the `guest_passes` join). Decision 35 extends `enforce_guest_waiver` so a **member** whose signature is **missing or on an older required version** is refused at **self check-in, at the desk, AND by an instructor scan** — `enforce_guest_waiver`'s trigger fires on **every** `check_ins` insert, so all three doors are covered by one rule. The refusal is **PT422 `waiver_not_signed`** (reusing the booking-gate reason, not a new code), with the sentence pointing at **their phone** (*"Please sign the studio waiver in the app before checking in"*); the desk's **paper path (`record_document`) stays as the fallback**, confirming the signature and clearing the gate exactly as it does for a guest. This is a change from today, where a member is gated only at booking — a member whose studio just turned on `require_waiver` + `requires_resign` with existing bookings is now stopped at every door until they sign. `self_check_in` also checks the waiver itself (belt-and-braces) so the sentence is clean rather than a raw trigger error.

- **§14 and the coordinates — the raw lat/lng are never stored.** §14 keeps a member's contact details and address with the office. The coordinates are used **only to compute `distance_m` inside `self_check_in` and are then discarded**; `check_ins` persists `distance_m` and `accuracy_m` and nothing more. A check-in **distance** ("40 m") is an operational fact about this check-in, not a location trail, so surfacing it to the instructor on the roster is fine and breaches nothing — there is no raw coordinate for the roster reader to leak.

- **"Instructor check-in" already means something else (Decision 28).** Decision 28's instructor check-in is the instructor confirming **their own** attendance for **pay** (`instructor_confirm_class`, a held pay record). Decision 35's instructor scanning is the instructor recording a **member's** attendance (`check_ins`). Different tables, different purpose, no collision — flagged so the two are not conflated in code or copy.

- **The window trigger still fires.** `check_ins_window` (before insert, migration 007) and the extended waiver trigger fire on **every** insert including `self_check_in`'s, so the function's own window/waiver guards are belt-and-braces (and give better sentences); a self check-in outside the window is refused either way.

**Where:** Permissions §8 (amended) and §14; Business Rules §8; Data Model §5 (`locations`, `check_ins`); Decisions 25 (published month), 28 (distinct), 32 (pay unaffected), 34 (waiver at the door). **Status:** entry written, build not started. **Build in two halves, each through the full loop.** (A) the enum migration (`'instructor'`, `'import'`); `locations` coordinates + radius + accuracy cap + switch + the Settings UI; `self_check_in` with geofence (capped accuracy) + window + member waiver-at-door (every door); the Home card button + reasons as sentences; `distance_m` + `accuracy_m` on `check_ins` (never coordinates); roster method + distance display; tests (own booking only; window closed → refused; too far → `too_far` with capped accuracy honoured; accuracy 4000 at distance 50 → `low_accuracy` not a pass; no location → `no_location`; studio without location → button absent; waiver missing/stale → PT422 `waiver_not_signed` at self/desk/instructor; idempotent; another member's booking → PT403; `all_off` unchanged); browser-verify at phone width with mocked geolocation inside and outside the radius. (B) the printed studio QR (slug, print view, re-mint) + the `/checkin/{slug}` route; `instructor_resolve_code` + camera scan on the roster + `method = 'instructor'`; tests; full loop.

**Part A built** (migrations 169–170): the enum values `'instructor'`/`'import'`, the `locations` geofence columns + Settings UI, `self_check_in` (capped-accuracy geofence + window + member-waiver-at-every-door), the Home card, `distance_m`/`accuracy_m` on `check_ins` (never coordinates), roster method + distance.

**Part B built** (migration `20260832360000`, 6 Oct 2026). §3 the printed studio QR: `studios.checkin_slug` (`encode(gen_random_bytes(16),'hex')`, minted lazily by `ensure_checkin_slug`, re-mintable by `remint_checkin_slug` — re-minting kills the old printout), a Settings → Studio print view (studio name/logo + a QR of `https://{slug}.{member_app_domain}/checkin/{checkin_slug}`) and the member route `app/member/checkin/[slug]/page.tsx` (signed-out → login with `next`; signed-in → resolve the slug to this studio, then the member's open booking(s) run the SAME `self_check_in` — no new writer). §4 instructor scanning: `instructor_resolve_code(occurrence, code)` (guarded on the occurrence's instructor or manager-up AND the window open; returns the booked member only, mirroring `resolve_checkin_code`), the roster `checkInMember` writes **`method='instructor'`** (not `'staff'`), and a camera **Scan** button (`BarcodeDetector` with a bundled jsQR fallback) decodes the member's 8-char rotating QR → `instructor_resolve_code` → check in; the typed-code box stays. §5 the roster already shows the method (instructor path reads "Scanned"). **Anon stays EXACTLY THIRTEEN** — `/checkin/{slug}` signs the member in first and resolves the slug through a new **authed-only** `checkin_slug_studio(slug)` reader (returns only the owning studio's id, a slug that opens a page is not a credential), so the anon `studio_by_slug` is **not** touched. `check_ins` gains no member insert policy (the instructor is studio-staff via `checkins_staff`). Decision 18 untouched; opt-in by existence (a location with no coordinates + require-location on → "check in at the desk").

**Amendment, 10 Nov 2026 — QR page notices.** The `/checkin/{slug}` page and the class-page check-in block tell the member *why* they cannot check in yet, instead of showing a bare "No class to check in to right now" for every not-yet-open booking. Four states, exact sentences, times via `fmtTime` in the studio clock, no em dashes:

- **Booked today, window not open yet:** *"You're booked for {class} at {time}. You can check in 15 minutes before class."* The **"15" is the studio's `checkin_opens_minutes_before`**, read from settings, never typed; `{time}` is the class start via `fmtTime`.
- **Booked today, window closed:** *"Check-in for {class} closed at {closes_at}. Check in with your instructor."* `closes_at` is the occurrence end (or start, when there is no end) plus `checkin_closes_minutes_after`, via `fmtTime`.
- **No booking today:** *"No class to check in to right now."* plus the existing next-class line.
- **Waiver not signed** (studio requires it): a **notice card ABOVE the check-in button**, on the QR page **and** the class page, reading *"Please sign the waiver first before checking in."* with a **"Sign the waiver"** button that opens `/waiver` and **returns to the QR page after signing** (`?next=/checkin/{slug}`); the check-in button **stays visible but disabled** until the waiver is signed. The `self_check_in` **PT422 stays the backstop** (a stale page, or signing elsewhere). Signed state comes from **`current_waiver`** — the member-callable reader that returns `require_waiver` + whether a version exists + whether this member signed it, mirroring the service-only `member_waiver_current` (blocked ≡ `require_waiver AND exists AND not signed`).

Three existing refusal sentences change — Decision 35's desk-first copy predates the instructor being the only staff in the room (Decision 81): `no_location` becomes *"Turn on location to check in, or check in with your instructor."*, `studio_has_no_location` becomes *"Self check-in isn't set up here. Check in with your instructor."*, and `low_accuracy` loses its em dash to become *"Your phone can't place you closely enough. Try again outside."* (`too_far` and `window_closed` are unchanged.)

**Where:** `lib/checkin-notice.mjs` (new, pure — picks the sentence from `{booking, now, opensBefore, closesAfter, waiverOk}`, node-tested: not-open / closed / none-today / waiver-missing), `app/member/checkin/[slug]/page.tsx` (window sentences + the waiver notice + return-to), the class-page check-in block (the same waiver notice, both the full page and the sheet intercept, with the in-window button disabled via a new `ClassButton checkinBlocked`), `WaiverSign` + `/waiver` (the `?next` return), and `SELF_CHECKIN_REASONS` in `app/member/actions.ts` (the three sentence changes). **No SQL** — reuses the member-callable `current_waiver`, `checkin_opens_minutes_before` / `checkin_closes_minutes_after` (already surfaced on the bootstrap), and `/waiver`. Anon stays EXACTLY THIRTEEN.

---

## 34 — The waiver is a real, versioned, signed document

Until now "signed the waiver" meant a bare `members.waiver_signed_at` timestamp: the studio could not supply waiver text (the `studio_settings.waiver_text` column was never read or written), the member was shown nothing before tapping "Sign the waiver", and nothing recorded what was agreed. Decision 34 makes the waiver a document a studio provides, a member reads and signs, and the product stores as a signed PDF.

**Source, in Settings → Member features, text OR PDF, versioned and immutable.** A studio provides its waiver as rendered **text** or an uploaded **PDF** (the `studio-branding` bucket pattern, size-capped like the login image). A new `waiver_versions` table holds each version (studio, format, body-or-storage-path, **content hash**, created_by, created_at, `requires_resign`). **A new version supersedes; it never edits** — the old version is retained because signatures point at it. The dead `studio_settings.waiver_text` column is abandoned in favour of this table (not read again).

**Signing: phone-first, full content, reach-the-end, drawn signature.** The member signs the **current** version on a screen that shows the whole thing — text rendered natively, a PDF rendered page by page — and the Sign action is disabled until they reach the end. The signature is **drawn on a canvas** (finger or stylus). **The member's name is pre-filled from their member row (`first_name + last_name`) and is not editable on that screen** — the signature is tied to the person the studio knows, not to client input. Recorded in a `waiver_signatures` row: version id, content hash (copied from the version, not recomputed client-side), the signature image path, the pre-filled name, `signed_at`, the member's `user_id`, the user agent, and — **best-effort where the request headers carry it — the request IP** (a null is fine; it is provenance, not a gate).

**The product produces the signed document.** A **server-side Next route/action, running with the member's own session** (no service-role client — that rule stands), composes the waiver content with a **signature block appended at the end** — signature image, the pre-filled name, date/time in the studio's zone, and the version id + content hash — renders it to a **PDF**, uploads it to the member's private `member-documents` folder, and records it as a `'waiver'` document so `members.waiver_signed_at` is set exactly as the paper path sets it and staff see it on the member's documents like any other. **The signature PNG is stored in the member's own `member-documents` folder beside the signed PDF; `waiver_signatures` keeps the object path, never the image bytes.** **There is no field-placement editor: the signature block is always appended at the end.** Because every current write path to `member-documents` is desk-only, Decision 34 adds (a) a **member-self storage INSERT policy** scoped to the member's own id (`foldername[2]`, the `member-avatars` owner-write shape) and (b) a `SECURITY DEFINER` self-sign function that inserts the document row and the signature row and sets `waiver_signed_at` under RLS as the owner — `record_document` stays the desk/paper path, unchanged, and records the version too.

**The gate is unchanged, plus re-sign — and re-sign lives in rule 2.1.4.** `require_waiver` still gates booking through `members.waiver_signed_at`, but the check in **`book_class` rule 2.1.4** now treats a member whose signature is on an **older required version** as unsigned: it compares the member's latest `waiver_signatures.version_id` against the studio's current required version, and a mismatch (when that current version is marked `requires_resign`) fails the gate, `waiver_signed_at` no longer satisfies it, and the Home banner reappears. **The same check goes in `enforce_guest_waiver` at check-in**, so a guest on a stale required version is turned away at the door exactly as an unsigned one is. A new version **without** `requires_resign` leaves existing signatures standing. **`book_class` is rebuilt from migration 163's file** (the free-first belt version) — and, because it has been re-issued from the wrong base once already, a **sorted grep of every migration that defines `book_class` proves 163 is the newest before the drop**.

**The guest-pass waiver (Decision 26) uses the same screen and records the same version**, and the desk/paper path (`record_document`) records the version too.

**`require_waiver` is the switch.** Off → no editor prompt, no banner, exactly as today. **On with no waiver content yet:** the setup checklist gains a waiver item, and the member booking screen must never show an empty waiver — booking is refused with a clear sentence pointing at the studio, because a blank agreement is worse than none.

**Build in two halves, each through the full gate loop.** (A) `waiver_versions` + `waiver_signatures` tables + the Settings editor (text/PDF source) + the phone-first signing screen with the drawn signature + the signed-PDF-and-PNG-via-self-sign path + the member-self storage policy + the 2.1.4 re-sign gate + tests. (B) the guest-pass door (`enforce_guest_waiver` re-sign check) and the setup-checklist item.

---

## 33 — Calendar export: an .ics on the booking email, a per-person subscribable feed, and Add-to-calendar buttons

A web app cannot write to a phone's calendar silently. "Auto-add" is therefore three things: an **.ics attachment** on the confirmation email (Gmail/Apple Mail turn it into one-tap add), a **subscribable feed** (webcal) per person that stays in sync, and an **Add to calendar** button per class. On by default — basic convenience, no trace when unused; the one opt-in is the instructor's per-booking email.

**One .ics builder, in SQL**, because the email pipeline is entirely SQL and there is no service-role client — the email attachment, the buttons and the feed all call the same builder. A VEVENT carries `UID` = booking id (member) or occurrence id (instructor), `DTSTART`/`DTEND` as UTC instants (`…Z` — exact, and a fixed single event needs no VTIMEZONE block), `SUMMARY` = class name, `LOCATION` = studio address, `DESCRIPTION` = instructor first name + a link to the class (member) or the headcount (instructor). Text fields are iCal-escaped and lines CRLF-folded. `class_moved` re-emits the same UID at a higher `SEQUENCE` so the event updates in place; the studio-cancel email (`class_cancelled`) emits `METHOD:CANCEL` so the event leaves the calendar.

**SEQUENCE has two sources, and both move with the thing the event shows.** A member event (UID = booking id) uses `epoch(bookings.updated_at)`. An instructor event (UID = occurrence id) shows the **headcount** in its DESCRIPTION, so its `SEQUENCE` and `LAST-MODIFIED` come from `epoch(class_occurrences.updated_at)` — and a booking write DOES touch it: `book_class`/`cancel_booking` do `update class_occurrences set booked_count = …`, which fires the `class_occurrences_updated` → `set_updated_at()` trigger. So a new booking on an instructor's class raises that event's SEQUENCE in the feed, which is what makes the headcount re-sync. (Verified against the live trigger, not assumed.)

**Attachment plumbing:** `send_via_resend` gains a nullable ics param (base64, `text/calendar`) by **drop-and-recreate, 6 → 7 args** — rebuilt from migration 143's file, every caller grepped before the drop (143's own 6→5 regression was caught by a suite, not by reading), every revoke re-asserted, and the migration asserts it is reachable by neither client role. `deliver_notification` builds the ics from the notification's payload for a fixed set of calendar-bearing templates and passes it — the renderer stays as-is. `booking_confirmed` gains a **Manage this booking** link to the member class-detail screen (login required; **no tokenised one-click cancel** — that would be a pre-login write anyone holding the email could fire) and the ids the ics needs. The `booking_email` preference gates the confirmation and its attachment together.

**The feed is the eleventh pre-login surface.** One token per person (member or instructor), **hashed at rest like `member_invites`**, shown once, revocable and re-mintable from `/settings` (member) and `/instructor/me` (instructor). `calendar_feed(token)` is SECURITY DEFINER granted `anon` — the token is the credential (the stripe-webhook shape) — and returns that person's own future bookings (member) or assigned classes (instructor), **scheduled only, published months only (Decision 25), nothing about anyone else, no member data in an instructor's feed beyond headcount**. A Next route serves it as `text/calendar` at a `.ics` URL (calendar apps fetch directly; PostgREST returns JSON), using the anon key against the function — no service-role client. Cached like `public_schedule`. `public_schedule_test`'s "anon surface is exactly ten" and CLAUDE.md's canonical list both become **eleven, naming `calendar_feed`, in the same commit as the function.**

**Instructor per-booking email is opt-in, off by default** (`instructors.email_each_booking`), because Reform at 21+ classes/week × 6 beds is 100+ "one person booked" emails a week. The calendar is the per-booking channel: the feed's live event carries the headcount and updates as bookings change. Members have `notification_preferences`; instructors had none, so this is their first.

**Amendment (Deanna's decision) — the per-instructor opt-in becomes a per-tenant switch, and an instructor cannot opt out.** For Reform Collective an instructor must ALWAYS know when a booking lands on or leaves their class; that is not the individual's choice to decline. So `instructors.email_each_booking` (and the `/instructor/me` toggle) is removed and replaced by `studio_settings.instructor_booking_alerts` — a per-tenant switch, **off by default product-wide** (the `all_off` canary stays at zero on defaults alone), controlled by the studio in Settings → Instructors, with no instructor opt-out. Reform turns it on. **And the alert coalesces per class, not per booking:** a booking, a cancellation, a late cancel, a waitlist promotion or a desk booking on an assigned class queues ONE notice per class per 15-minute window (deduped on `dedupe_key = instr_booking_alert:<occurrence>:<15-min bucket>`, scheduled for the window's end so a second change inside it UPDATES the pending notice rather than adding one). The email names the class, the date/time in the studio zone, the current headcount and spaces, and what changed since the last notice ("+2 booked, 1 cancelled"), with a link to the roster in the portal. It goes ONLY to the assigned instructor (their login), never for an unassigned class, and never for a class in a draft month (Decision 25). This addresses the very volume the original opt-in was hedging against — 100 one-line emails a week become at most one per class per quarter-hour — so making it mandatory is affordable. The original "the calendar is the per-booking channel" still holds for a studio that leaves the switch off; the feed's live headcount is unchanged.

**Buttons:** member class-detail and booking-confirmation screens; instructor My-week per class and a whole-month button (the feed's content as a one-off .ics). All the same SQL builder.

**Member self-cancel sends no email, and that is decided, not deferred** — `cancel_booking` queues nothing to the cancelling member today and gains nothing here. The member acted deliberately and the app confirmed; the **subscribed feed is the sync channel** that drops the event. A stale one-tap event (added from the attachment, then self-cancelled before the feed resyncs) is the member's own booking to remove — not worth an email nobody asked for. `METHOD:CANCEL` attachments are reserved for the studio-cancel and move paths, which already email the member.

### Amendment — the emailed calendar was broken: empty attachment, no Gmail card, and no year on the date

A booking confirmation arrived in Gmail with a **0-byte `studiior.ics`** and no calendar card. Read-only diagnosis found three faults, fixed together here; the in-app download routes and the webcal feed were **never** affected (they return the `.ics` as the raw response body, no base64, no Resend), so this touches only the emailed attachment and the human date.

**1. The empty attachment was Postgres MIME-wrapping the base64.** `send_via_resend` built the attachment `content` with `encode(convert_to(p_ics,'UTF8'),'base64')`, and Postgres's base64 encoder inserts a newline every 76 characters (RFC 2045). The rendered `.ics` itself was valid and 542 bytes; its base64 carried 9 embedded newlines, and Resend delivered it as 0 bytes. Fix: emit single-line base64 — `translate(encode(…,'base64'), E'\n', '')` — which is what every Resend SDK sends. `create or replace`, no signature change, ACL preserved and re-asserted-by-assertion.

**2. No Gmail card, because the calendar was METHOD:PUBLISH with no ORGANIZER/ATTENDEE.** Gmail only renders its event/RSVP card for an **invitation** — METHOD:REQUEST with an ORGANIZER and an ATTENDEE whose address matches the recipient (Apple Mail is more lenient and shows "Add to Calendar" for a valid PUBLISH attachment, so fix 1 alone restored Apple Mail). So the **emailed** calendars become invitations: `booking_confirmed`, `class_moved`, `class_cancelled` (member) and `instructor_assigned`, `booking_for_instructor` (instructor) now carry **ORGANIZER = the studio's contact email** (fallback `notifications@{from_domain}`) and **ATTENDEE = the recipient's own email** with `RSVP=TRUE;PARTSTAT=NEEDS-ACTION`, and the VCALENDAR METHOD is **REQUEST** (add/update) or **CANCEL** (`class_cancelled`, `STATUS:CANCELLED`, same UID, higher SEQUENCE). `class_moved` keeps the same UID at a higher SEQUENCE. **The download routes and the webcal feed stay METHOD:PUBLISH with no ATTENDEE** — they are a file the person adds to their own calendar, not an invitation, and they work today. The mechanism: `ics_vevent` gains optional `p_organizer`/`p_attendee` (raw `ORGANIZER:mailto:`/`ATTENDEE;…:mailto:` lines, folded not escaped, since RFC params use `;`/`,`); `ics_member_vevent`/`ics_instructor_vevent` gain optional attendee/organizer params that default null (so the unchanged route/feed callers stay PUBLISH-shaped); `notification_ics` resolves the recipient's email (member row for member templates, staff row for instructor templates) and the studio organizer, and sets REQUEST/CANCEL; `send_via_resend` derives the `content_type; method=` from the calendar's own METHOD line for REQUEST as well as CANCEL and PUBLISH. **Trade-off, accepted:** the emailed `.ics` now contains the recipient's email as ATTENDEE and reads as an invitation from the studio (RSVP replies route to the ORGANIZER address) — which is the correct semantics for a class the studio booked them into, and the only shape Gmail will card.

**3. The date carried no year.** `{when}`/`{old_when}`/`{grace_ends}` were formatted `'FMDay FMDD FMMonth, HH24:MI'` → "Monday 9 November, 07:00". The named families get `YYYY`: the booking emails (`queue_booking_notifications`, `queue_class_moved`, `queue_occurrence_cancelled`), the cover/substitution family (`request_cover`, `approve_cover_request`, `decline_cover_request`, `accept_cover`, `sweep_cover_escalations`, `queue_substitution`, `reassign_occurrence`), the shift/assignment family (`apply_for_shift`, `approve_shift_application`, `decline_shift_application`, `open_shift`, `queue_instructor_assigned`) and the platform grace warning (`queue_platform_warning`). `class_reminder` ("tomorrow") and the weekday-only brief text are left alone; `create_occurrence`/`move_occurrence` already carried the year on their availability warning. **Out of scope, found year-less and flagged for a follow-up decision** (not the named families): `queue_waitlist_offer`, `queue_waitlist_missed`, `queue_instructor_booking_alert`, `sweep_guest_waivers`, `sweep_instructor_confirmations`, and the staff previews `archive_impact`/`availability_conflicts`.

**No new anon surface — stays exactly eleven.** The feed, buttons and their PUBLISH output are unchanged.

---

## 31 — The settle date gains a second shape, and Reform's payroll contract is expressible

**Not yet built — this entry is the decision, approved before the migration.** Migration 140 (Decision 22's follow-on) gave the settle date one shape: a **weekday** rule, `pay_settle_dow`, resolving to the first such weekday strictly after the period's `ends_on` ("the Friday after close"). Reform Collective's instructor agreement pays **on the 15th and the last day of the month** — a semimonthly cycle whose pay date IS each period's own end — and no weekday rule can say that. So the settle rule gains a second shape and the weekday example in earlier notes is superseded for this tenant.

### A fixed offset in days after the period closes, beside the weekday rule

`studio_settings.pay_settle_offset_days` (nullable int) is the number of days after `ends_on` that pay lands — **0 means the close date itself**. It sits beside `pay_settle_dow`, and **exactly one may be set**: a CHECK enforces `pay_settle_dow is null OR pay_settle_offset_days is null`, and the offset is **bounded** — `pay_settle_offset_days is null OR (pay_settle_offset_days between 0 and 31)`, so a fat-fingered 300 cannot push the pay date a year out. **Both null means no date is shown**, exactly as today (the feature stays off by default, per tenant). `pay_settle_on()` gains the offset branch and stays **pure and immutable** — it takes `ends_on` plus whichever shape is set and returns a date, reading no tenant state and guarding nothing, so it can be computed anywhere a statement is rendered. Both shapes are pinned to `ends_on`, never to when a manager actually closed the period, so the promised date is stable whether the period is closed on time or late.

### "The 30th" is rendered as "the last day of the month", because that is what the period end is

The contract says "the last day of the month"; a semimonthly studio with `pay_period_second_day = 16` runs a second period of `16..month-end`, so its `ends_on` already **is** the last day — the 28th, 29th, 30th or 31st, whichever the month has. With `pay_settle_offset_days = 0` the pay date is that same last day, and February resolves to the 28th or 29th with no special case, because the date comes from the period boundary, not from a stored "30". The first period (`1..15`) ends on the 15th and pays the 15th. This is exactly "the 15th and the last day", expressed as `semimonthly + second_day 16 + settle offset 0`, not as a new rule.

### The trade-off of offset 0, and why the screen recommends a small offset

Paying **on** the close date is the tightest promise, and Decision 28 is the reason it can bite: a class that ran is written **held** until the instructor checks themselves in, and `close_pay_period()` refuses while any record is held (PT409). Only records confirmed by then are payable, so a period cannot be closed — and therefore cannot be paid — while a check-in is outstanding. With `offset 0`, an unconfirmed class on the 15th means the pay date and the close both slip until it is confirmed or a manager releases it. So the settings screen **recommends a small offset** (a day or two), which leaves room to chase or release held records before the promised pay date arrives, while `offset 0` stays available for a studio whose check-ins are always in on time. This does not contradict Decision 28; it is Decision 28's held-record rule seen from the pay-date end.

### The conversion bonus, recorded as configured (not changed)

Decision 22 already settled the mechanism: the bonus is attributed to the instructor of the member's **first ever class** (`conversion_attribution = 'first_class'`, migration 083 — attribution is **read-only** in the UI, because last-class attribution rewards whoever taught the day a card cleared, close to random), **one per member ever** (unique index), fired from the membership insert so cash and Stripe behave identically, and **clawed back as an adjustment** in the next open period on refund. What Decision 31 makes reachable is the **configuration**: `conversion_bonus_enabled` (off by default — no bonus, no trace, the `all_off` canary must stay at zero), `conversion_bonus_cents`, `conversion_window_days` (the member must buy within this many days of that first class; Reform's is 30), and **`membership_plans.counts_for_conversion`** per plan (which purchases qualify — Reform's paid plans yes, the drop-in no). None of these had a screen, so Reform's contract could not be entered at all.

### `pay_period_anchor` is weekly/fortnightly only

The period **mode** (`pay_period_mode`) already exists with four values. `monthly` uses the calendar month and `semimonthly` uses `pay_period_second_day`; neither needs an anchor. `weekly` and `fortnightly` need a reference date to know which day the cycle turns on — that is `pay_period_anchor`, and the settings screen shows it **only for those two modes**, absent for the mode Reform runs.

### Contradiction check — none

Read against Decisions 22, 28 and 140: Decision 31 **extends** 140 (a second settle shape beside the weekday one, same `ends_on` pin, same off-by-default posture) rather than replacing it; it **relies on** 28 (the held-record rule is what makes the offset-0 trade-off real) rather than working around it; and it **exposes** Decision 22's conversion mechanism as configuration without altering the attribution, the once-ever rule, or the clawback. The only thing superseded is the illustrative "fortnightly on Friday" in earlier notes, which was an example, not a commitment.

### Open — per head at the cutoff, or per attending head

Per-head pay is computed from **`booked_at_cutoff`** — the headcount snapshotted at the core cutoff — **not** from who actually attends. Verified from `compute_class_pay_run` (migration `20260831430000`): `v_heads := coalesce(o.booked_at_cutoff, 0)`, and the group ran/committed branch is `base + greatest(0, v_heads − per_head_threshold) × per_head + (v_heads ≥ capacity ? full_house_bonus : 0)` — so the **full-house bonus uses the same cutoff count**. A member who books *after* the cutoff and turns up is a real body in the room who earns the instructor **no** per-head and cannot tip the class into the full-house bonus; conversely a booked no-show still pays. This is Decision 22's "committed is terminal, never from attendance", and it cuts both ways. **Whether Reform's contract means "₱75 per head at the cutoff" or "₱75 per attending head" is UNRESOLVED, and the two diverge exactly for a late booker — it must be answered before the first period is paid.** The build only records which count is used; it does not change the behaviour.

**Where:** a new migration adding `pay_settle_offset_days` + the CHECK and the `pay_settle_on()` offset branch; UI for the settle rule, `pay_period_anchor` (weekly/fortnightly), the conversion block, and the per-plan `counts_for_conversion`. **Reuses:** migration 140 (`pay_settle_on`), 134 (period modes), 083 (conversion attribution), Decision 28 (held records). **Status:** approved as a decision; build pending. **Off by default** — asserted inert by the `all_off` canary.

---

## 30 — A new member's first class is free

**Built: migration `20260831630000` (free first class).** Optional per studio, **off by default** (`studio_settings.free_first_class_enabled`), toggleable at any time and leaving no trace when off. A stranger signs up on the studio's own subdomain, books a class, and it costs nothing — no host, no invite, no card, no credits. Reform Collective opens with no card provider (Stripe does not serve the Philippines), so this is how a first-timer gets in the door at all. A per-studio `free_first_peak_allowed` (default true) lets a studio keep free seats out of its peak hours.

**It shares Decision 26's once-ever ledger rather than adding a parallel one.** `guest_passes` is already "who has had their one free class here". A self-signup free class is recorded as a `guest_passes` row with **no host** (`host_member_id` becomes nullable) — so the free-once key spans both doors automatically, and a person is refused `already_had_free` whether they came as a guest first or a signup first. One free class per person, whichever route. The waiver-at-check-in gate, the host-cancel/attend sync and the conversion derivation are all Decision 26's, reused unchanged.

**Turning it off never charges anyone retroactively.** The seat is `payment_source = 'comp'` — nothing consumed, nothing charged, ever — so an existing free booking stands on its own after the switch flips.

### The once-ever key is a normalized email, and normalization is for the KEY ALONE

The free-once rule is keyed on email, and two addresses that reach the same inbox must count as one person. `normalize_email_key(email)` is a single **immutable** function, **shared by Decision 26 and Decision 30**. It does: lowercase, trim, **strip the `+tag`** from the local part for every provider, and **strip dots** from the local part for `gmail.com` / `googlemail.com` (folding `googlemail.com` to `gmail.com`, the same inbox). So `A.B+promo@gmail.com`, `ab@gmail.com` and `a.b@googlemail.com` are one person; `a.b@example.com` and `ab@example.com` are two.

**The key answers exactly one question — "has this person had their free class, or are they already a member here" — and it answers it in exactly these places:** the free-once unique index on `guest_passes`, and the two eligibility refusals `already_had_free` and `already_member`, in both `guest_pass_eligibility` (the guest door) and `free_first_eligibility` (the signup door). Both refusals must use it: `already_member` on raw `lower(email)` let an existing member `a@gmail.com` take a free class as `a+1@gmail.com`, because the variant matched no member row and no pass yet existed to trip the index.

**It is used for NOTHING that links or addresses a person** — not sending, not display, not login, not account claiming or member linking. The raw address the person typed lives on their `members` row and is what mail is addressed to and what claiming and login match on. `guest_passes.guest_email` is a ledger column, **stored lowercased and trimmed at both doors (`book_guest` and `book_first_free`), never plus- or dot-mangled**, and read ONLY through `normalize_email_key` — the once-ever key is **computed, never stored**, and the unique index is a *functional* index over that column. Dot- and plus-stripping decide who has already had their free class; they must never decide who receives an email or which account someone signs into.

**Where:** migration `20260831630000`; extends Decision 26's `guest_passes` ledger. **Status:** settled. **Reuses:** Decision 26 (once-ever ledger, waiver-at-check-in, conversion). **Off by default**, asserted inert by the `all_off` canary.

### AMENDMENT (free first classes are grouped) — Deanna, 2 Oct 2026

A free first class (Decision 30) must never be the only person in a room, because the instructor agreement pays the 1-pax rate for it and the studio earns nothing. Four per-studio controls, all defaulting to today's behaviour so the all_off canary is unchanged: (1) `free_first_core_only` — free seats only on core classes; (2) `class_series.free_first_allowed` — which recurring classes accept free seats (default true on every series; a studio curates by turning others off); (3) `free_first_seats_per_class` — cap on free seats in one class (null = no cap); (4) `free_first_confirm_at` — a free seat is PROVISIONAL until the class holds at least N people in total (paid or free), at which moment every provisional free seat in it is confirmed immediately and the person is told; null = confirmed on booking (today). A provisional seat still unconfirmed at the class's own cutoff (core: `core_cutoff_hours` before; flex: the flex deadline) is released: the person is told their booking wasn't confirmed, shown the next trial-friendly classes that already have people, and keeps their free class. Confirmation is a latch. Paid bookings are never provisional. The free booker's list shows only eligible classes, fullest first. The confirmed email states the no-show rule: cancel ahead or rebook, or the free class is used. Instructor pay is untouched. Free bookings made before this amendment are grandfathered: confirmed as they stand, never released. Reform: core only, curated trial-friendly classes, cap 6, confirm at 3.

**Built: migrations 206 (`20260832110000`, the enum value alone) + 207 (`20260832120000`).** `studio_settings` gains `free_first_core_only` (default false), `free_first_seats_per_class` (null, CHECK > 0), `free_first_confirm_at` (null, CHECK >= 2); `class_series.free_first_allowed` (default true); `bookings.provisional` (default false, true only for a comp seat awaiting confirmation) and `bookings.confirmed_at`; the `booking_release_reason` enum gains `trial_not_confirmed` (its own migration step — the enum trap). **Eligibility** (`free_first_eligibility` + the list) adds: Decision 48 visibility passes AND (not `core_only` or tier = core) AND `series.free_first_allowed` AND (cap null or free seats in it < cap); the list orders eligible classes by headcount desc (counting provisional seats) then start, and returns `flex_not_allowed` / `not_trial_class` / `free_seats_full` as sentences. **Provisional** (`book_first_free`): a comp seat is `provisional = (confirm_at is not null and headcount after insert < confirm_at)`; `booked_count` still counts it, and `evaluate_commitment`'s counting is NOT changed. **Immediate confirmation** (`confirm_provisional_seats_run(occurrence)`): called after every booking insert on that occurrence — when headcount >= `confirm_at`, every provisional seat is confirmed (latch, never reverts) and each member told (`free_booking_confirmed`, dedupe `free_confirmed:<booking>`). **Release at the cutoff** (`evaluate_commitment`, both paths, BEFORE counting): a still-provisional seat → `cancelled` / `trial_not_confirmed`, `booked_count` decremented, the `guest_passes` once-ever row removed (the person keeps their free class), `free_booking_not_confirmed` queued with the next three eligible trial-friendly classes that have someone in; then the existing evaluation runs on what remains. A manual `cancel_occurrence` (any cause) releases the same way. **Grandfathered:** existing comp bookings stay `provisional = false`, never released. Member-facing texts are verbatim in the build brief; instructor pay untouched. **Reform:** core only, curated series, cap 6, confirm at 3 — the owner sets these in the UI. **Status:** settled, on hosted (drift IN STEP, anon twelve, guard probe PT403). **Reuses:** Decision 21 amendment (the pending/confirmation member state and sweep), Decision 26 (once-ever ledger), Decision 48 (member visibility). **Off by default** (every new control defaults to today's behaviour), asserted inert by the `all_off` canary.

**Amendment (b), 16 Oct 2026 — per-class override.** The studio-wide core-only rule and the per-series switch can only narrow where free first classes go. A studio needs to open a specific class — a flex slot that already has enough bookings to run, a one-off, a launch-week class — without changing its tier or its series. `class_occurrences.free_first_override text null check in ('open','closed')`: null = follow the rules as today; 'open' = this class accepts free first-timers regardless of core-only and the series switch (the seat cap and peak rule still apply); 'closed' = never, regardless. Staff set it from the class's roster/edit page with one checkbox "Open to first-timers", shown checked when the class is effectively open (by rules or override), with a small note saying which; ticking a rules-closed class writes 'open', unticking a rules-open class writes 'closed', and a "Follow studio rules" link clears it. Front desk and up. Free seats booked on an 'open' flex class are provisional exactly as the amendment (a) machinery already does — the override never bypasses confirm_at. The series form keeps its existing switch, relabelled "Accepts free first classes" so the two read as rules vs. this class. No new setting, no new anon RPC. Deanna, 16 Oct 2026.

**Follow-up, 20 Oct 2026:** the control moves from the roster page to the Schedule calendar's class popup (between "Or open it as a shift" and "Open the full roster"), because the owner opens classes while looking at the week, not on the day. Removed from the roster page. A calendar block whose class is effectively open to first-timers by override shows a small "Trials" marker. Same RPC, same roles.

### Amendment (c) — "Make this their free class" from the roster (Deanna, 27 Oct 2026)

**STEP 0 found:** nine Reform members had a provisional free seat released by the three-confirmation sweep, were then wrongly told they had used their free class (pre-288), and booked unpaid drop-ins instead — each now holds a host-null `guest_passes` ledger row, no comp/attended free seat, no membership, and one unpaid drop-in on a class open to first-timers.

(c) Staff (owner or manager) can convert a live unpaid drop-in booking into the member's free first class from the roster ("Make this their free class"). Allowed only when the booking is unpaid, not cancelled and a drop-in, the member is free-first eligible judged as if this booking did not exist, and the class is open to first-timers; otherwise refused with the reason. The conversion happens in place in one transaction: the booking becomes a confirmed free first class (never provisional, so the confirmation sweep cannot release it), the once-ever guest_passes row is written or reused, and free_booking_confirmed is queued. It counts as the member's free class. No credits, payments or holding fees are touched. Recorded 2026-10-27.

### Amendment (d) — a no-show on the free first class uses it (Deanna, 27 Oct 2026)

(d) A no-show on the free first class uses it. Cancelling before the cut-off keeps it (unchanged). free_first_eligibility returns 'missed' after one no-show (replaces missed_twice). The missed-you email offers the intro plan rather than a second free class. Rationale: the studio and the instructor are paid for the seat whether or not the member comes. Recorded 2026-10-27.

### Amendment (d, continued) — a late cancel uses the free class too (Deanna, 9 Nov 2026)

A free first class is kept when the member cancels before the studio's cancellation cutoff. A cancel inside the cutoff (late_cancelled) uses the free class, the same as a no-show, with reason 'late_cancel'. Applies to cancels from the time this ships; earlier late cancels are not reassessed. The free-first pass is not reused after a late cancel. Staff can still grant another free class by hand with "Make this their free class".

**Why this is a behaviour change, not only display.** Today `free_first_eligibility_run` counts only a `comp + no_show` seat (plus an attended free seat, a live booking, or a membership) as a disqualifier, so a `late_cancelled` comp seat matches none and the member stays eligible — a late cancel of the free class leaves it usable again, which contradicts the studio and the instructor being paid for the seat. The build (own migration, re-issued from the newest definitions) makes `free_first_eligibility_run` treat a `late_cancelled` comp booking as a disqualifier with reason 'late_cancel' **only when the cancel is on or after a recorded cut-over timestamp** (a studio-independent constant in the function body), so earlier late cancels are not reassessed; `tg_guest_pass_sync` does not reuse the pass on `late_cancelled`. Staff-facing free-first readers (the `member_plan_overview` chip, the member profile line, Journey rows) read "Free class used (late cancel)". The suite proves: an on-time cancel keeps eligibility; a late cancel after the cut-over removes it with reason late_cancel; a late cancel dated before the cut-over keeps it; a no-show is unchanged; and "Make this their free class" still works after a late cancel. Recorded 2026-11-09, before code.

---

## 29 — Instructor claiming: inverting how a month gets staffed, per tenant

**Built: migrations 149–156 (`20260831540000`–`20260831610000`), on hosted.** The assigned model staffs a month top-down: staff assign a roster, publish it (Decision 25), instructors **confirm** what they were given, and carry-forward fills gaps on silence. Claiming **inverts** it, **per tenant, off by default** (`studio_settings.claiming_enabled`): the studio publishes a month of **unassigned** classes — each already marked core or flex by its series — and instructors **claim** the ones they want, with staff **approving every claim**. The tier is fixed by the series; the claim button does not ask which tier, it tells the instructor which it is and where they stand this week.

### It is Decision 17's apply-and-approve, and it does not break 17/18

The spine is Decision 17 unchanged: `apply_for_shift` flips a class `open → pending_approval` and notifies staff; `approve_shift_application` assigns via `move_occurrence` (which hard-gates the validity window and the double-booking exclusion), auto-declines every other pending application, and notifies each. **Instructors apply, staff approve every claim, and there is no self-release** — a claim is an application, approval is the studio's act, and nothing lets an instructor assign or unassign themselves. So Decision 17 (instructors apply for open shifts) and Decision 18 (cover is always granted by staff, no self-release however urgent) both still hold; claiming is those mechanics pointed at a whole published month rather than at one opened shift. What is new is only the eligibility a *claim* is held to (a cover apply is looser): published month, the instructor's stated availability for it, and the core cap below.

### Superseded, not run alongside

When claiming is on, roster confirmation (Decision 25) and carry-forward are **superseded, not additionally run**: a claim IS the confirmation, and carry-forward has no assigned baseline to carry. `publish_month` already emails nobody for unassigned classes (its inner join to `instructors`), and a claiming studio keeps `carry_forward_enabled` off, so those flows go inert without being re-issued. A studio uses **either** the assigned roster **or** claiming, never both.

### The soft core cap, and how it squares with "commitments never affect scheduling"

A per-instructor **soft ceiling** on how many **core** classes they may self-claim in a studio week (`instructors.core_weekly_cap`, null → `studio_settings.core_claim_default_cap`, default 3). Flex and `always` claims are uncapped. It is **soft**: past the cap `apply_for_shift` refuses the self-claim with the numbers and offers "ask anyway", which sets `shift_applications.over_cap` and proceeds; staff see the flag on the approval screen and approve or not. **The cap guides, never blocks.**

This does **not** contradict Decision 65's rule that *the commitment never affects scheduling*, and the reconciliation is structural rather than verbal. The commitment (`instructor_commitments.min/target_per_week`) is a **floor and a reporting measure**, and Decision 65 forbids it from touching **assignment-engine eligibility** — that is unchanged here: the engine still ignores it, and it is not read by claiming either. The cap is a **different number with the opposite job** (a ceiling on self-claiming), on its **own column**, and it is deliberately kept off the assignment engine: staff assigning through the engine are never held to it, and even in the claiming flow it is overridable. So the commitment rule holds literally, and the two never share a lever.

**The residual, recorded honestly:** the cap *is* a scheduling-adjacent lever — it softly shapes which core classes an instructor self-claims, which the commitment is explicitly not allowed to do. The distinction that keeps it clean is that the cap is (a) not the commitment, (b) soft and staff-overridable, and (c) never an input to the assignment engine — so it guides self-service without ever *deciding* the roster. If a future change makes the cap hard, or feeds it to the engine, this reconciliation breaks and Decision 65 would have to be revisited.

**Where:** migrations 149–156; `claiming_enabled`, `core_claim_default_cap`, `instructors.core_weekly_cap`, `shift_applications.over_cap`; `instructor_core_cap`, `instructor_claimable`, `claim_ranking`, claiming-aware `apply_for_shift`. **Status:** settled and on hosted. **Extends:** Decision 17 (apply/approve), Decision 25 (publication). **Coexists with:** Decision 22/65 (the commitment as a measure). **Off by default**, inert on the `all_off` canary.

---

## 28 — The instructor checks themselves in for pay, and a held record blocks the period from closing

**Built: migrations 134–137.** Decision 22 computed what a studio owes each instructor and wrote a pay record at the class's terminal transition — but nothing recorded that the instructor was actually in the room. This closes that gap without turning it into surveillance: **the instructor checks themselves in**, in the portal on their My week screen, one tap on the class, and only within a window.

**The window is the member check-in window, reused not reinvented.** Migration 007's `checkin_opens_minutes_before` / `checkin_closes_minutes_after` already define "around the class"; a class-for-pay confirmation uses the same two settings rather than a hardcoded 60/30 or a new pair of columns. Outside it, `instructor_confirm_class()` refuses (PT422).

**A ran class's pay is written HELD, and a held record cannot sit in a closed period.** `record_class_pay` stamps `confirmed_at` null on a class that ran until the instructor confirms (method `self`); a class that did NOT run is auto-confirmed (method `auto`) and needs no check-in, because Decision 22 already says what a not-running class pays and there is no room to be in. **`close_pay_period()` refuses while any class record is held, and names the count (PT409)** — closing is the studio asserting "this is what we owe", and an unconfirmed class is precisely the thing still in question. Staff release a held record on the instructor's behalf with a reason via `confirm_class_for_pay()` (manager, method `manager`, audited `pay_record.released`), so a forgotten tap never traps a period.

**Payment frequency is a setting, not a constant.** Decision 22's periods were fortnightly and days-based with no control to set them. A studio may now choose weekly, fortnightly, monthly, or twice-monthly on set days (`pay_period_mode` + `pay_period_second_day`); `ensure_pay_period()` branches on the mode in studio-local dates. Default fortnightly leaves every existing period exactly as it was.

**Proof of payment is recorded, never moved.** Studiior does not move money (Decision 22 stands). On a CLOSED period a manager records that the studio paid an instructor elsewhere — the date, the method, a reference, an optional receipt — into `instructor_pay_settlements`, so the instructor's statement reads paid and "did you pay me" stops. An OPEN period cannot be marked paid (PT409): you pay what the closed statement says. The receipt lives in a private per-studio bucket keyed so an instructor reaches only their own; managers read all, an instructor reads their own. This is the member side's `record_manual_payment` posture — Studiior records what the studio says happened and does not verify it.

**The CSV export must equal the statement.** `pay_period_export()` returns the statement's exact line shape across every instructor plus a per-instructor summary; the app only formats it. If the CSV and the statement disagreed, the CSV is what an accountant believes and the studio has a problem — so they read the same source and the suite asserts parity three ways (row count, total, each line's amount).

**An instructor no-show is THIS check-in, not a cancellation cause — and there must never be a fourth cause for it.** A `cancellation_cause` says the studio decided something about the *class*; an unconfirmed (held) pay record is a fact about whether the *instructor* turned up. They are the same real event modelled from two sides, and the check-in wins. Adding `instructor_no_show` to `cancellation_cause` (migration 079's enum: `unmet_minimum`, `studio_fault`, `force_majeure`, `closure`) would let a class read `instructor_no_show` while its pay record sits `confirmed` — the two disagreeing about the same class, with no rule saying which is true. So a no-show is represented as a held record that is never released: `close_pay_period()` refuses while it is held, and a manager either releases it (the instructor did teach — a forgotten tap) or leaves it unreleased and unpaid (they did not). The zero-pay outcome the contract wants is "held and never released", not a cancellation. **Do not add the cause.** (Cross-checked against Reform Collective's instructor agreement, September 2026.)

---

## 27 — Studio announcements, one-way, and never a feed

**Built: migrations 131 and 132.** A studio posts something and members see it on their Home — a workshop, a closure, a new instructor, a price change, an event. Title, body, an optional photo (the migration-116 focal-point treatment, since `object-fit: cover` on a phone crops a wide image to a sixth of itself), a start and end, a draft/published state, an audience (members, instructors, or both), and a pinned flag. Staff create, edit, publish and unpublish; members see published ones in range, newest first with pinned on top, and dismiss the ones they have read; a pinned one stays until it ends.

**ONE-WAY, and it must not become a feed.** Decision 13 excluded a community feed — posts, comments, likes, friend connections — from V1, and that stands. This is studio-to-members only: no replies, no reactions, no member-authored anything, no threading. It is recorded here so that nobody grows it into the very thing V1 excluded. The audience field is the only social axis, and it points one way.

**Optional per studio BY EXISTENCE — no switch.** A studio with no published, in-range announcement shows no "What's on" section on Home, absent not empty (the challenge pattern). Unlike challenges or guest passes, there is no enable toggle: announcements are a basic communication tool every studio plausibly uses (a closure, at least), so the staff admin is always in the manager's rail, and member visibility is pure existence. Turning it off is deleting or unpublishing, not a setting.

**The audience field earns its place.** "Closed for Christmas" is for both members and instructors; "new intro offer" is members only. Instructor-audience announcements surface in the portal (096/097), never on a member's Home; a members-only one never reaches an instructor.

**Notifying is opt-in, off by default.** A studio that emails every announcement trains members to ignore them; a closure is the case where they genuinely should be told. So publishing offers a "notify" checkbox, and only then are members of the audience emailed — once, keyed on the announcement, never re-sent on a re-publish. Instructors are not emailed (they see it in the portal); that is a noted gap, not a decision to keep it that way forever.

**AMENDMENT (migration 168): announcements are two TYPES, gain a link, and move down Home; the built-in free-first banner is retired in their favour.** Migration 166 added a dismissible one-line strip at the top of `/book` for *pinned* posts — but "pinned" was carrying two jobs at once (first-in-What's-on AND the strip), and a full What's-on post is the wrong shape for a one-line strip. This splits the concept cleanly.

- **`announcements.kind` is `'post'` (default) or `'banner'`.** A **post** is what exists today — title, body, optional photo, dates, audience, pinned — rendered in the "What's on" section, pinned first. A **banner** is title only (≤ ~120 chars, enforced), no photo, no body, rendered as the dismissible one-line strip at the top of Home AND Book. **The strip now shows `kind='banner'` only; pinned no longer drives it.** Every existing row becomes `'post'` by the default, so nothing already published changes.

- **An optional link on ANY announcement** — `link_url` (https only, validated in the writer and by a CHECK) and `link_label` (default "Learn more"). On a What's-on post it is a button under the body. On a banner, a link makes tapping the strip open the link (with a small arrow to signal it) instead of expanding; a banner with no link behaves as before. A same-host link (into the member app) opens in place; an external one opens in a new tab.

- **Home order changes.** Banner strips sit at the very top, above everything. Then the existing Home content (next class / hero, waiver banner, coming up), then Challenges, then **What's on LAST, below Challenges** — it is for events and longer reads, not the first thing on the screen. Book shows banners only (no What's on).

- **The banner strip is the one FILLED bar on the screen** — `accentRamp().solid` with its measured `onSolid` text (the primary-button pair), so it separates from the tinted cards on every preset and accent. No raw hex: a fixed green would be wrong on a green-accent studio and on Bold. The X and the arrow take `onSolid` too. Measured at 375 on all four presets.

- **Dismissal is the existing `dismiss_announcement`**, so one X clears a banner on Home and Book together. Multiple live banners stack; the studio should keep it to one or two, but nothing is enforced.

- **The built-in free-first banner on `/book` is REMOVED.** The studio's own banner announcement is the message now; free-first eligibility is still carried by the "Book — first class free" row buttons and the class-detail block, which stay. The `free_first_banner` dismissal key and its action are dropped; `member_dismissals` (166) stays for future per-member keys.

- Instructor audience is unchanged: a banner with audience instructors/both shows as a strip in the portal too.

---

## 26 — A member may bring a guest, and the guest's first class is free

**Built: migration 127.** Optional per studio, off by default (`guest_passes_enabled`), and a studio that never turns it on sees no "bring a guest" option in the member app and no guest column anywhere — Decision 24/25's optional-not-merely-configurable rule again.

**The mechanic is acquisition, not a discount.** A member invites a friend to the class they are booking; the friend's first class costs nothing; and a real member record exists by the time the friend wants to book again, so buying a pack is a purchase rather than a signup.

**Free once, ever, keyed on email.** One free guest class per person at a studio, enforced by a unique index on `guest_passes(studio_id, lower(email))` and a check against `members` — a returning or lapsed member is not "new". The two are distinct refusals ("already had a free class" vs "already a member here").

**The guest books the HOST's class, at the same time — a referral, not a free pass.** `book_guest()` ensures the host holds a real seat (booking them if they had none) and gives the guest a second seat in the same occurrence, so a guest never takes a seat the host didn't also take and a full class needs TWO free seats — refused as "only one seat left" when one short.

**One guest at a time.** A partial unique index on `guest_passes(studio_id, host_member_id) where status in ('invited','confirmed')` blocks a second invitation until the current guest has attended (or cancelled). This stops ten invitations on a Monday and ten unfillable free seats.

**The guest seat is free and separate.** `payment_source 'comp'`, no membership, no credit consumed, no peak allowance — two seats, one paid for.

**If the host cancels, the guest's booking STANDS** and the guest is told their friend cancelled (a trigger; the guest keeps their seat). The host's own cancellation follows the normal rules — late is late.

**The waiver is signed in the app before the class, and an unsigned waiver blocks CHECK-IN, not booking.** A guest account created by somebody else has signed nothing, and `members.waiver_signed_at` gates booking (§2.1) — so the guest is booked anyway and a trigger on `check_ins` refuses check-in until they sign (`sign_waiver()`, self-serve). A guest who has not signed by the time the class starts is turned away and the desk is told.

**The account is a real member, status 'lead'** (Decision 15 already lets a lead book a drop-in). The guest is invited to claim (the migration-073 invite path) and is an ordinary member afterwards — nothing special except that their one free class is spent. **Conversion is derived**, never stored: a guest converted iff their member row holds any membership, which is the number `guest_pass_report()` and the `dashboard_guest_kpi` surface — the figure that says whether this works at all.

**Chasing the waiver, and the paper fallback (migration 128).** An unsigned guest turned away at the door with nobody having chased them is the worst first impression of a business they were weighing. So `sweep_guest_waivers()` (every 15 minutes, a 4-hour lead) reminds the guest if their pass is still unsigned a few hours before the class AND nudges the host — the friend who invited them is who can actually make it happen — each once. And front desk records a waiver signed ON PAPER at the door through `record_document`, which confirms the pass and clears the check-in gate exactly as signing in the app: a studio hands an unsigned guest a form, it does not send them home, and the product has to be able to record that.

****Instructor guests are not built.** Guests are member-brought only; if a studio-brought guest ever arrives it is a different mechanism.

**Pricing note, recorded not enforced:** Reform Collective's Intro Offer (three classes for 1,999 PHP) is undercut by a free guest class — a pricing question for the studio, so the copy does not advertise both in the same breath.

**(b) Recorded 3 Nov 2026.** On the staff member page, when the member came in through a guest pass or a friend invite and has not claimed their account, the App account panel reads: "{first_name} was invited by {host_first_name} on {date}. Their link to set a password and sign the waiver is open until {expiry}." with the button "Resend invite", which re-sends the same guest invite (new token, old one revoked). After expiry: "{first_name}'s link expired on {expiry}." with the button "Send a new invite". Members staff added by hand keep today's wording. Once claimed, the panel shows "Signed in since {date}" as today.

**(c) Only paying members invite a guest, when the studio chooses (recorded 15 Nov 2026).** Optional per studio, off by default: Settings → Memberships & payments → Guests gains a switch "Only members with a plan can invite a guest". When it is on, a member may invite a guest only if they hold an active or trialing membership, a pack or intro with at least one credit, or an unlimited plan; otherwise the invite control on the class and checkout pages reads "Guest invites are for members with a plan. Pick a plan to bring a friend." with a "See plans" button to the plans page, and `book_guest` refuses with `invite_needs_plan`. Staff invites are unaffected: a walk-in or staff-brought guest is never gated. When the switch is off, Decision 26 is unchanged and any member (a lead included) may invite.

**Where:** `studio_settings.guest_invites_members_only`, default false, registered, at Settings → Memberships & payments → Guests; `book_guest` re-issued from newest with the active-plan check (reason `invite_needs_plan`) that fires only when the switch is on and the caller is the host (the staff path is unaffected); `member_bootstrap` carries `can_invite_guest` so the two invite surfaces (the class page `GuestInvite` and the checkout `GuestInvite`) swap the button for the "pick a plan" line without an extra round trip. **Status:** settled. **Reuses:** Decision 26 (guest passes), Decision 49 and 88 (the plan check and the See-plans link), Decision 71 (the Guests settings group). Off by default; a studio only gates guest invites when it turns the switch on. Deanna, 15 Nov 2026.

**(e) Holds visible on the roster (recorded 17 Nov 2026).** A payment hold on a class appears on the staff roster as its own row with the member's name, "Payment pending, {mm:ss} left", counting down live to zero on the same clock the member sees; at zero it reads "Hold ended, fee not received, releasing" until the sweep frees the seat within two minutes, then the row disappears and the seat count drops. The hold is counted in the seats but never in the attendee list. A Release hold button (desk-up) is available throughout and frees the seat at once, telling the member "Your hold on {class} was released by the studio." The staff booking sheet's refusal for a member with a hold reads "They have a payment hold on this class until {time}. Release it from the roster or wait." The member Journey shows "Hold released by the studio". Nothing changes in the member flow: an expired hold is released by the sweep, the seat is freed, no free class is used, and no email is sent.

**Where:** the roster reader re-issued from newest to return a payment hold (a `pending_payment` comp seat carrying `hold_until`) as its own row with the member name and the `hold_until` instant, counted in the seat total (`occurrence_seats_taken` already counts `pending_payment`) and excluded from the attendee list; the app renders the live "Payment pending, {mm:ss} left" countdown from `hold_until` (the same value the member's hold label uses), the "Hold ended, fee not received, releasing" state at zero, and drops the row when the seat frees; `release_hold(p_booking_id)` desk-up, which cancels the hold through the existing path, writes an audit row and queues the member notice `hold_released_by_studio`; the staff booking sheet refusal wording for a member who holds a `pending_payment` seat on the class; the member Journey line; the Release hold button on each hold row. The expiry release stays the existing `sweep_unpaid_dropins` (no free class used, no email). Instructors are PT403 on release. **Status:** settled, built in this gate. **Reuses:** Decision 26 (guests), Decision 103(c) and 103(e) (the reservation hold, `pending_payment` comp seat, `hold_until`, `sweep_unpaid_dropins`), Decision 83 (the Journey), Decision 100 (the staff booking sheet). Deanna, 17 Nov 2026.

---

## 25 — A month is a draft until the studio publishes it, and instructors confirm their roster when it is

**Built: migrations 112 and 113.** Optional per studio, off by default, and a studio that never turns it on sees no draft state, no publish button, no month gate and no roster email — Decision 24's optional-not-merely-configurable rule again. Reform Collective is the studio that wants this.

### The cycle, end to end

1. Instructors submit next month's availability by the due day (Decision 18)
2. Staff run "fill a month" — the engine assigns (migration 061)
3. Staff review and adjust, then **publish the month**
4. On publish, each instructor gets **their own roster** and confirms the month
5. Each week during the month they confirm the week (migration 067)

Both confirmations stay. The month is the agreement; the week is the check-in. Confirming the month confirms no week.

### Per studio per month, not a state on the occurrence

`schedule_publications` has one row per studio per published month. A month is the unit a studio thinks in, and a row per month makes the edges fall out rather than need code: a class added to a published month is published because its month is, publishing twice finds the row and sends nothing, and **unpublishing is not offered because there is no writer for it** — no UPDATE or DELETE policy, no function, and the table's other verbs are revoked from every client role.

**"Published" is one predicate, `month_published()`, read by everything**: the member and staff RLS policies on `class_occurrences`, `book_class()`, every instructor reader, the flex sweep and the notification seam. **History is published by definition** — any month before the studio's current one answers true, or the switch would rewrite an instructor's past weeks.

### Members: invisible and unbookable, and told why

The boundary is `occ_member_read`, not a screen. `book_class()` gains rule **2.1.1b, placed with the occurrence checks and BEFORE the booking window**: an unpublished class is invisible to a member, so a member reaching it by id is refused for the reason it is invisible — `month_not_published`, about the class — and `outside_booking_window` goes on meaning what it has since migration 002: a class on the timetable that this member may not book yet, about the member. When both apply, publication refuses first. The desk may override it with a reason, like the window, and the booking records the bypass.

The member app says the consequence on the screen: *"The timetable is published through 30 September. October opens for booking when the studio publishes it."*, and an empty day in a draft month says *"October's timetable is not published yet"* rather than "No classes on this day" — the closure rule in a new place.

### Turning it on publishes what it may not hide

Two kinds of month must not vanish the instant the switch goes on: the **current month**, which has already started, and any future month **members have already booked into** — "a month members have booked into cannot be withdrawn" is an edge of this decision, and a switch that withdrew three on its way on would break it by the back door. `set_publication_enabled()` publishes both automatically, marked `auto`, with no roster email, and the settings screen names them.

### Publishing

Manager-up and deliberate. The preview and the publish read the same facts (`month_publication_facts()`): classes, how many still unstaffed, which instructors and how many classes each, and who **cannot be emailed** because they have no login. Publishing with holes is allowed and warned, never blocked — an open shift is a real state and Decision 17 handles it. The roster email lists the classes **in the body**, dates and times, not a link to a calendar. One per instructor per month, ever; a class added later is told on its own. The result names anybody it could not reach — "published" must not read as "told".

### Before publication, instructors see nothing

`occ_staff_read` now lets desk-and-up read everything and an instructor read only published months; every SECURITY DEFINER instructor reader carries the same clause (056's rule). `queue_instructor_assigned()` — the seam the engine and cover approval both go through — refuses a draft month, so the engine fills a draft and tells nobody, and the roster email is the first they hear. The week-confirmation ask, `confirm_week()`, `unconfirmed_summary()` and `commitment_pending()` all skip draft months: a flex class nobody was allowed to book must not be cancelled for want of bookings.

### Confirming the month

`confirm_month_roster()` is one action for the whole month; flagging a class is `request_cover()` from migration 054 and nothing new. A pending cover request is the flag, not an obstacle. The studio may confirm on an instructor's behalf, as it may for a week. **A suspension-shaped rule was deliberately not built**: nothing stops the month if nobody confirms — an unconfirmed roster a week before the month is a Morning Brief item (`month_roster_unconfirmed`) and an action-centre row, and that is the escalation.

### The state nobody inside the studio can see

A studio with the switch on and the coming month — or the current one — unpublished has a full calendar in the staff app and an empty one in the member app. `month_unpublished` is the brief's loudest line, ranked above an unstaffed class because it is every class at once, and an urgent action-centre row. Both are absent for a studio with the switch off.

### Found on the way

`move_occurrence()` had checked an instructor's availability dates **after** the UPDATE and returned rather than raised, so a refusal for `outside_availability_dates` was words only: the class was already reassigned. Proved on the seed before 112 moved the check ahead of the write, and asserted in the publication suite.

### Not built, and said

Push does not exist; the roster arrives by email. A series created into a published month materialises its classes as published and tells nobody per class — the instructor's month screen counts them as "added since your roster", and that is the whole of it. A roster re-sent for a changed month is not offered: a class added later is told on its own, a class moved is told on its own, and the month screen is derived from the classes rather than from the email.

## 24 — Scarcity a studio can actually enforce: seat caps first

Decision 24 covers four things — peak allowance, daily booking caps, a suspension ladder, and seat caps on a plan. **All four are optional per studio, all off by default, and a studio with them off sees no trace of any of them.** They are three independent switches, not one feature: turning any on must not reveal the others.

This entry records the whole decision and marks which part is built. **Seat caps are built (migration 102). Peak allowance, daily caps and the suspension ladder are not.**

### Why any of it exists

A no-show fee is uncollectable without a card on file, and most design-partner studios take cash. The penalty that actually bites is the loss of a scarce thing: the class you did not turn up to, or the place on the plan somebody else wanted. Reform Collective's Unlimited Monthly is 12,000 PHP and was HIDDEN because its rules could not be enforced.

### The cancellation deadline is not duplicated

`studio_settings.cancellation_cutoff_minutes` already decides what counts as late. Nothing in Decision 24 adds a second window.

### Seat caps — settled and built

Three columns on `membership_plans`: `max_active_members` (null = no limit), `show_remaining_below` (null = never say), `on_limit_reached`. One switch on `studio_settings`: `seat_caps_enabled`, default false.

**Places are counted ACTIVE, never lifetime.** `plan_seats_taken()` is the one definition and counts `trialing`, `active`, `past_due` and `frozen`. `past_due` counts because a member who owes money has not left, and §7.3's grace exists for exactly that. **`frozen` counts because keeping the seat and the rate is what freezing IS** — a member who pauses for January and returns to find her place sold and the price raised has been given a cancellation with extra steps. Cancelling frees the place, and §7.1's price snapshot means the old rate leaves with her.

**A place is claimed inside `activate_purchase()`, under a row lock on the plan.** That is the only function in the product that creates a membership, so a cash sale and a Stripe sale are capped by one rule. The plan row is locked before the count, whether or not it is capped — deciding whether to lock by reading the cap first is the read-then-write the lock exists to prevent.

**A completed Stripe checkout is never refused.** The charge is already captured; raising inside the webhook would return a non-2xx, be retried for days, and leave somebody who has paid with no membership. `activate_purchase()` takes `p_enforce_seat_cap`, and the checkout handler passes false. The studio goes one over and every screen says "4 of 3 — over" rather than pretending. The desk is still refused while over, which is the point of being told.

**A renewal is not a second place.** Decision 23 makes a payment against an existing active membership advance its period rather than sell another, so it never reaches the cap at all.

**`on_limit_reached` is `hide` or `staff_only`, and NOT `waitlist`.** A waiting list for a place on a plan is a table, an offer with an expiry, a notification template, a staff screen and a promotion path — the class waitlist again against a different scarce thing. It is more than this pass, so the value is absent from the CHECK rather than accepted and ignored.

**Turning the switch off suspends the caps and keeps the numbers.** A studio that switches off, sells past a limit, and switches back on is over, and is told so in those words.

### Peak allowance, daily caps and suspension — decided, not built

- **Peak windows** are per studio, default off, multiple per day, studio-local and DST-aware. A class is peak if its **scheduled start** falls inside a window: 16:55 against a 17:00 window is off-peak.
- **Only plans with no credits get an allowance.** Unlimited Monthly gets 2 per week and a daily cap of 1. The packs, the drop-in and the 8-a-month plan leave `peak_allowance` null — unlimited — and are never checked against it. **Their penalty for a no-show is the credit, which `no_show_consumes_credit` already handles and which is worth real money. A plan with credits does not need a second penalty.**
- The allowance period is a **fixed week from `week_starts_on`**, never a rolling 168 hours.
- **Allowance restoration is LEDGER-SHAPED**, like `credit_ledger`: a reversing row keyed on the booking, never a decrement, because the sweep can re-run and must not refund twice. Class credits and peak allowance are independent.
- **The seam is `tg_stamp_booking_release()`**, the trigger from migration 079 that stamps `release_reason`, and its body has carried a comment marking the spot since it was written. There is **no `release_booking_entitlements()`** — that function has never existed. A booking is released from four places, which is why the seam is a trigger and not a function.
- `booking_release_reason` currently has three values and needs more (flex-not-running, staff-excused). **A new enum value cannot be used in the transaction that adds it**, so that is a migration of its own, as 036 and 077 were.
- **Infractions are late cancels AND no-shows** — both are the member failing to release a seat in time; they differ only in whether they told you. Rolling 30 days.
- **Marking a member present after a no-show restores the allowance, VOIDS the infraction, and recalculates any suspension it triggered.** The edge most likely to be got wrong.
- **An excused infraction is voided, not deleted** — a status with a reason and an actor — because the excuse RATE is the signal that a cap is set too tight, and deleting the rows makes that metric impossible.
- **Billing continues during a suspension**, and member-facing copy has to say so or it reads as a refund entitlement.
- **Suspension restricts ADVANCE booking only.** Same-day space-available still works, and the allowance still applies — a suspension does not hand out free peak slots.
- **A plan change mid-period** gives `max(0, new total − already consumed this period)`: never more than the new plan's total, never negative.
- **A configuration change never reclassifies history.**

### The waitlist half of §7 is copy, not code

A freed seat already creates a `waitlist_offer` with an expiry that a member accepts (§4.2); Decision 7 already releases the seat on a late cancel. Nothing books a member without asking, because that would consume their allowance and a credit without consent. What was missing is honesty in the copy: **a late cancellation gives the seat back to the studio, not to the member.**

### Reporting reads both ways

Very high allowance exhaustion means the cap is too tight and is suppressing revenue; near zero means it is not binding. Both readings get stated plainly rather than one being implied.

**Where:** Business Rules §2.1, §3.1 and §4.2; Data Model §7; migration 102 (seat caps). **Status:** seat caps settled and built; peak allowance, daily caps and suspension settled and not yet built. **Extends:** Decisions 12, 16 and 23. **Reuses:** `credit_ledger`'s shape, `tg_stamp_booking_release()`'s seam, §4.2's existing waitlist offer.

---

## 23 — A cash studio renews by being paid, and can see who owes it

Extends Decision 16. A studio may take cash for ever; until now nothing in the product could tell it who had not paid this month, and a recurring membership sold as cash had no billing period at all.

### The period is written at activation, from the plan's own interval

`activate_purchase()` wrote status, price, credits and `auto_renew` and left `current_period_start`, `current_period_end` and `renews_on` null. A recurring membership with no period is one nothing can bill, renew or expire: §7.3's grace window is measured from `current_period_end`, the member screen cannot say when it renews, and `book_class()`'s past-due allowance — `now() < coalesce(ms.current_period_end, now()) + grace` — collapses to `now() < now() + grace`, **true for ever**.

The interval is the plan's `billing_interval` × `billing_interval_count`, computed in the studio's local time and converted back so a boundary does not drift an hour across a clock change. A pack, a drop-in and a trial get no period, which is what makes the column mean something: a period present is a thing that renews.

`starts_on` and `expires_on` move to the studio's day at the same time. They were `current_date` — the SERVER's — so for a Manila studio, sixteen hours out of every twenty-four, a pack sold in the morning expired a day before it should have.

### Recording a payment against an active membership ADVANCES it

The desk taking next month's cash **is** the renewal. Creating a second membership for it would leave the member holding two, with two periods and two allowances.

**The period advances from `current_period_end`, never from today.** Paying four days early must not shorten the next month; paying four days late must not move the anniversary for ever. The billing day a member agreed to is the one they keep.

A payment so late that one interval forward is still in the past leaves the membership past due, and says so. That is correct rather than awkward: a member two months behind owes two months, the desk records the second payment, and the list goes on showing them until they are square. Rolling to today instead would forgive the arrears and drift the billing day in the same stroke.

A payment for a **different** plan is a plan change and still creates a membership. A pack is never a renewal. A frozen membership is not renewed by taking cash — §7.4 is its own decision.

### A lapsed period becomes `past_due`, nightly

`sweep_membership_periods()` at 03:20. **Scoped to memberships with no Stripe subscription**, which is the whole gap: a Connect subscription rolls its own period forward and says `past_due` through `invoice.payment_failed`, and sweeping those here would mark a member overdue for the minutes between a successful renewal and its webhook arriving. §7.3 is untouched and does the rest.

### The list of who owes

`memberships_due()` and `/due`, **front desk and up** — §9 reads their "Payments" as taking payment, and the desk is who chases and records one. Overdue first, with what they owe, how long it has been, and a button that takes the money from that row.

What each owes is the membership's own `price_cents`, never the plan's. §7.1 snapshots the price at purchase precisely so an edit cannot reprice anybody already on it, and a chase list quoting today's price would undo that at the counter.

Subscription-backed, frozen, cancelled and expired memberships are all absent. "No recurring plans at all" and "everybody is paid up" are separate states, because a screen that cannot tell them apart says "nobody owes you anything" to a studio whose memberships are all on Stripe — true, and useless.

### Why Decision 16's own test did not catch the missing period

It **does** use a recurring plan, and it compares the cash membership and the Stripe membership field for field. Both were null. The Stripe half is driven by a `checkout.session.completed`, whose object carries no `current_period_*`; those arrive in a later subscription event the test never sent. The assertion held because **neither side did the thing**.

Two implementations agreeing proves nothing when both are wrong. It is "a guard that never fires looks exactly like a guard that passes" wearing an equality check, and the comparison now has to be comparing something.

### Open, not decided here

A member may hold two active recurring memberships on different plans, and both appear on the due list owing separately. Whether selling plan B should supersede plan A is a plan-change decision nobody has made; the list reports what the data says.

**Where:** migration 095, `test/manual_payments_test.sql`, `/due`. **Status:** settled.

---
## 22 — Guarantee tiers, cutoff evaluation and instructor pay, overturning part of Decision 10

Optional per studio, off by default. A studio that never sets a tier sees no change anywhere.

**This overturns part of Decision 10**, which put anything resolving to money owed in Wave 3 and drew the boundary at *"classes taught multiplied by anything is compensation."* That test is exactly why the overturn is necessary rather than convenient: a guarantee tier creates an obligation the studio owes **whether or not the class runs**, and an obligation nobody computes is one that gets settled from memory. Decision 10 has been amended in place rather than quietly contradicted.

### Three tiers, extending Decision 21 rather than sitting beside it

`core` runs at or above its minimum and, if it does not, does not run and the instructor is paid a holding percentage. `flex` is Decision 21's existing behaviour exactly — runs at its minimum, no pay and no obligation if unmet. `always` runs unconditionally.

**Core is the default, and that is what makes "sees no change" true.** At `core_min_bookings` 1 a class with one booking commits and pays in full, which is what happens today. The `flex` boolean stays as the compatibility surface underneath the tier and is still read: a resolver that looked only at the new column would silently demote every Decision 21 row to core, turning a class that cancels for want of one booking into a class somebody is paid a holding rate for.

**Two switches, not one.** `flex_enabled` governs flex and `guarantees_enabled` governs core. A studio already running flex keeps working without opting into anything and — the half that matters more — does not silently acquire core evaluation on every other class it runs.

### Two cutoff shapes, deliberately not collapsed

Core measures backwards from the class, because it mirrors the cancellation window and the headcount is effectively final by then. Flex is a wall-clock time the evening before, so an instructor can plan a whole day at once. Both existed in Decision 21; each tier now has its own.

**`always` commits at the class's start time.** It has no minimum, but it needs a terminal transition, because that is where pay is written and locked — otherwise it would be the only tier nobody is ever paid for. Nothing in this codebase moves a class to `completed`; only the demo generator and the seed ever write that value.

### Committed is terminal

A later cancellation never un-commits and never changes what is owed. `booked_at_cutoff` is snapshotted at that moment and pay is calculated from it, never from attendance, so a no-show does not reduce what an instructor is owed for a class they turned up and taught.

#### Amendment (Decision 32) — the paid headcount is `greatest(booked_at_cutoff, booked_at_start)`

The paragraph above computes per-head pay and the full-house bonus from `booked_at_cutoff` alone — the count snapshotted when the class committed. That is amended: **per-head pay and the full-house bonus use `greatest(booked_at_cutoff, booked_at_start)`**, the booked count at the pay cutoff and the booked count snapshotted at the class's start.

**Why the cutoff count alone is wrong.** The booking cutoff sits closer to start than the 12-hour pay cutoff, so a member can book after the pay cutoff and attend, adding a body the pay record never saw; on a nearly-full class that member can take the last seat and never trigger the full-house bonus the instructor earned by teaching a full room. The cutoff snapshot was the instructor's *promise*, not the final roster.

**What it keeps.** Decision 22 stands: pay is from bookings, never attendance; a no-show keeps their seat and counts; `committed_at` is still terminal and still stamped at the cutoff. It adds two guarantees: the instructor **never earns less than the cutoff promised** (`greatest` only raises), and a **late cancellation after the cutoff cannot reduce pay** (a lower start count loses to the cutoff).

**The mechanism, because the record is written before start.** For core and flex the pay record is written at the cutoff, before start, so `booked_at_start` does not exist at write time. `sweep_commitments` — the same background pass that commits `always` classes at their start — stamps `booked_at_start` at start (counting the same statuses `evaluate_commitment` counts) and trues up the OPEN-period record from the greater-of. A **CLOSED period is never re-touched** — it is already paid; the difference is written as an adjustment in the next open period (Decision 22's correction mechanism), naming the class and "late bookings after cutoff". `always` needs no snapshot: it commits at start, so its `booked_at_cutoff` is already the start count. **This is a compute change, not a rate change** — no new rate version; the rates are unchanged and only the headcount fed to the formula moves. Existing closed-period records stay exactly as computed. The statement and the CSV carry a "2 at cutoff, 3 at start" note when the start count raised the amount. (Migration 160, `compute_class_pay_run`, `snapshot_start_headcount`, `sweep_commitments`; `test/guarantee_pay_test.sql`.)

**`not_running` is not a new status.** It is `cancelled` with `cancellation_cause = 'unmet_minimum'`. A fourth `occurrence_status` would mean teaching thirty-odd places that filter on `cancelled` about a second way for a class to be off.

**Members are never notified of `not_running`.** By definition there are fewer than the minimum and usually none at all; §3.2 tells whoever is actually booked. Instructor notifications are batched — one digest per evaluation run, deduped on the SET of classes decided, so a retry sends nothing and a genuinely later batch still sends.

### Why a cancellation was ordered matters, and lives in the data

`studio_fault` pays base, `force_majeure` pays nothing, `closure` pays nothing **by default with a per-closure override**: a Christmas closure announced in October is not something anyone should be paid for, and a brownout on the day is. The override is stamped on the occurrence rather than resolved at pay time, because reopening a period deletes the closure row and leaves the cancelled classes cancelled.

### Pay

Rates are **versioned with an effective date** and a version is immutable; changing a rate means adding the next one. The amount is written **once**, at the terminal transition, with the version used stored on the record — never recomputed on read. A **closed period is immutable** and corrections are adjustment lines in the next open one.

`full_house_bonus` is its own field rather than a steeper final rung, and keys off the class's actual capacity, which varies by room. `private`, `duo` and `trio` rates **replace** the base-plus-ladder calculation entirely and trigger on a **marked class type**, never on headcount: a group class with two people booked is an underfilled group class, not a duo.

`pay_model` is an enum carrying one value. Adding one to a payroll system that already has closed periods and live records is the expensive version.

### Conversion bonus

Attributed to the instructor of the member's **first ever class**, not their most recent — last-class attribution rewards whoever was teaching on the day a card went through, which is close to random. One per member ever, enforced by a unique index. Fired from the membership insert, which is where `activate_purchase()` puts both Stripe and manual payments, because hooking a Stripe checkout would pay nothing at a studio taking cash. A refund claws it back as an adjustment in the next open period.

### Two questions the brief asked, answered

**Peak allowance.** Credits and infractions are already correct on the studio-release path. The seam is a typed `bookings.release_reason` written by a trigger — so it catches every writer, not just `cancel_booking()` — and stamped only when still null, which is the idempotency allowance restoration will need. When allowance arrives it is added inside that trigger for `studio_released` only, and history is repaired by backfilling on the same value.

**Substitutions.** Whoever is `instructor_id` at the cutoff is on the pay record, and the record carries its own copy so a later swap cannot rewrite who was paid. If the swap is not recorded before the cutoff, the notification has gone to the wrong person and the pay record names them; neither can be undone by an edit, so the correction is an **adjustment pair in the next open period** — negative to one, positive to the other, both referencing the occurrence.

**Multi-instructor classes are out of scope.** One `instructor_id`, one pay record. No array, no join table, no "primary" flag for a later feature to reinterpret.

**Where:** migrations 079–085. **Status:** settled.

### Amendment: core classes stand out on the timetable (recorded 15 Nov 2026)

On every timetable a core class (effective tier core, or always-runs) sits on a pale accent tint (the studio accent at 0.12) with a small "Always runs" chip in the accent colour at the end of the first line. Flex and any other class keep a plain background and no chip. The tint follows the studio accent, so it is the studio's own colour rather than a fixed one. Shown only when the studio has guarantees on. Surfaces: the member Book tab (week and day), the member class page header, the staff Schedule, the instructor My schedule, and the instructor Open classes.

**Where:** a shared `lib/tier-tint.mjs` (`isCore(row)` resolving the effective tier the same coalesce way `occurrence_guarantee_run` does, occurrence tier then occurrence flex then series tier then series flex then core, returning true for core or always and false for flex; plus the tint style derived from the studio accent) with node tests, used by the five surfaces. `member_bootstrap` carries `guarantees_enabled`, and the member Book and class readers carry the occurrence and series tier fields (the staff Schedule and both instructor readers already carry the tier). The tint and chip render only when `guarantees_enabled` and `isCore`. **Status:** settled. **Reuses:** Decision 22 (tiers, effective tier), Decision 85a (tier marks on the staff and instructor surfaces), the member app accent system. Deanna, 15 Nov 2026.

---

### Amendment (b) — tint contrast (recorded 15 Nov 2026, POOLED, not yet built)

On a tinted core row the Book button and every other control keep the same solid style as on a plain row: accent background with accent_on text, or the ink outline style, never the tint colour itself. Text on the tinted row stays ink. Both are checked at 390 px before shipping.

**Status:** pooled for the next build. **Reuses:** Decision 22 amendment (a) (the core-row tint and "Always runs" chip), Decision 80e accent text (the accent_on pair). Deanna, 15 Nov 2026.

### Amendment (c) — the public timetable carries the tier (recorded 15 Nov 2026, POOLED, not yet built)

`public_schedule` carries tier (core, always, flex) per class. The Webflow timetable embed draws a core or always class on the studio accent at 0.12 opacity with the chip "Always runs" in the accent colour, matching the member Book tab, only when the studio has guarantees on. No other change to the embed. Members and instructors gain a read policy on `class_series` limited to the series tier fields so the effective tier never depends on the embed being visible.

**Where.** `public_schedule` re-issued to return the effective tier per class and whether the studio runs guarantees; the website embed draws the accent-at-0.12 tint and the accent "Always runs" chip for a core or always class under guarantees, with no other change. A member-and-instructor SELECT policy on `class_series` exposing only the series tier fields so the member Book embed of `class_series(guarantee_tier, flex)` resolves (today a member reads zero `class_series` rows, so the embed is null and the effective tier depends on the occurrence carrying its own flag). **Status:** pooled for the next build. **Reuses:** the public timetable embed (migration 147), Decision 22 amendment (a) (the tint and chip). Deanna, 15 Nov 2026.

---

## 21 — Flex classes

**Optional per studio, off by default, and invisible to members.**

A class is **guaranteed** — it runs regardless of headcount, which is every class in the product today — or **flex**: it runs only if it reaches a minimum by a deadline, and otherwise cancels. A studio that never turns it on sees no change anywhere, and no member sees anything either way.

**Reform Collective's Phase 2** runs flex slots beside core ones so the coach is already on site. Threshold 1, deadline 20:00 the night before. One booking runs as a semi-private at no extra charge.

### Configured per SERIES

Not per class type and not per time band: Phase 2 has a 07:00 flex slot beside an 08:00 core one on the same days, and SCULPT appears in both. Neither alternative can express that; the series is the thing that knows.

`class_series.flex` and `minimum_bookings`, inherited by the occurrences the generator makes. **The minimum is an integer, not a boolean** — a studio with twelve reformers may want three, Reform Collective wants one.

The deadline is per studio, in two shapes: a fixed local time the night before (Reform Collective's), or a number of hours ahead. Both are studio-local, and the night-before form is computed from the class's **local date** rather than by subtracting an interval, which would drift an hour across a clock change.

**Staff can flip a single occurrence to guaranteed.** "This one runs whatever happens" is a real decision on a quiet week, and the sweep then leaves it alone.

### Members see nothing

No "unconfirmed", no "needs one more". Telling somebody a class might not run is telling them not to bother booking it, which is the opposite of what a class one short needs. `flex` lives on `class_occurrences`, which the member app selects by name — the column is simply never asked for.

If it cancels, **Business Rules §3.2 applies**: credits back regardless of timing, fees waived, everybody booked told. At threshold 1 with nobody booked there is nobody to tell, which is the common case.

### Amendment — the member who has booked is told (Deanna, 30 Sep 2026)

Decision 21 said members see nothing about flex. That stands for the SCHEDULE LIST — no badge, no count, no "needs one more", never a minimum or a headcount shown to a member anywhere. It is amended for the member who has already booked: a booking on a flex class is shown and emailed as "waiting for confirmation by <deadline>", and at the deadline the member is told the outcome either way. Members are never told why (no minimums, no numbers, no "not enough people"); the language is always about THEIR BOOKING being confirmed or not confirmed. The member queries therefore return, for a flex class not yet decided, only "pending until <deadline>" — a deliberate, member-safe widening of "the column is never asked for". Once confirmed, the class is an ordinary class everywhere. Deanna, 30 Sep 2026.

**The deadline is a shared value.** `flex_deadline_for(occurrence)` returns `(deadline_at, mode)` — `occurrence_guarantee_run(occ).cutoff_at`/`cutoff_shape`, the exact time the sweep acts on, so the time promised is the time acted on. Member-guarded (the caller holds a booking on the occurrence, or it is bookable to them, coalesce-null-safe PT403 otherwise) with a `flex_deadline_for_run` twin for internal callers. Member reads (`member_bootstrap`, the class-detail loader, My bookings, Home's next-class card) gain `booking_pending` (flex AND `committed_at is null` AND scheduled) and `pending_until` (from the `_run` twin) — nothing else: no `flex`, no minimum, no counts, no reason.

**Member-facing copy** (the only place a member meets flex): class page before booking — *"Bookings for this class are confirmed by {time} the evening before."* / *"Bookings for this class are confirmed {hours} hours before it starts."*; the Book button becomes *"Waiting for confirmation · by {deadline_short}"* (still tappable, still cancellable); the booking email replaces `booking_confirmed`'s body for this case — *"You'll receive a confirmation of your booking by {deadline}. Nothing else to do for now."* (same .ics). At the deadline, `flex_booking_confirmed` (*"{class} on {day} is confirmed — see you at {time}."*) or `flex_booking_not_confirmed` (*"…wasn't confirmed this time. Your credit is back… Here are the next ones with space: …"*) — the latter replaces `class_cancelled` for `cancellation_cause = 'unmet_minimum'` only; the §3.2 credit-back path is unchanged. Instructor `flex_confirmed`/`flex_cancelled` unchanged. **Core/always classes: nothing changes anywhere.**

**Amendment, 20 Oct 2026 — wording.** Members read 'Waiting for confirmation' as 'the studio hasn't approved me yet' and message the owner. Every member-facing flex state now says what happens and when, in plain words, and never mentions the minimum where a member is choosing a class. Status (button, Home hero, Book list, class page, My classes): 'Booked · we'll confirm by {Day} {time}'. Post-book sheet/toast: 'You're booked for {class}, {when}. We'll email you by {Day} {time} to confirm this class is going ahead. Nothing else to do.' flex_booking_pending subject: 'You're booked for {class_name} — we'll confirm by {deadline_short}'; body as above. flex_booking_confirmed subject: 'Confirmed — {class_name}, {when}'; body: 'Your class is going ahead. See you {when} at {studio_name}.' flex_booking_not_confirmed subject: '{class_name} on {day} isn't running — your credit is back'; body plain, with the next-three list. Class page only: one grey line under the status, 'Small classes go ahead once a few people have booked. Most are confirmed well before the deadline.' Instructor-facing templates unchanged. No setting.

### The deadline

A pg_cron sweep every fifteen minutes, per studio, in studio-local time. Fifteen and not sixty for the same reason as the Morning Brief: the deadline is a local time and studios span zones, and a coach finding out at 20:59 whether to come in tomorrow is what this exists to prevent.

**Idempotency is the occurrence's own state, not the `job_runs` claim.** A decided class is confirmed or cancelled and is never pending again. That matters because the hours-before mode has a decision point at every hour of the day, and a once-a-day claim would answer only the first of them; `job_runs` records the pass and counts attempts rather than gating it.

- Confirming is **silent** — nothing changes from the member's view, because nothing about the class was ever different.
- Cancelling goes through `cancel_occurrence()`, the §3.2 path.
- **The instructor is told either way.** A coach needs to know whether to come in, and that is the whole point of a deadline.
- **Once confirmed it runs.** `flex_confirmed_at` is a latch: a cancellation afterwards drops the headcount below the minimum and changes nothing.

### Reporting

`flex_report()` gives flex fill against core fill, per series. **Fill is measured on the classes that RAN** — a cancelled class has no fill rate, and averaging its zero in would make flex look emptier than it is and argue against the very slots that are working. A flex slot filling as well as the core one beside it has earned core status; that is the number this is for.

### Amendment: "runs regardless" switch on the class sheet (recorded 15 Nov 2026)

Staff can make a single flex class run regardless of bookings, from the class sheet on the staff Schedule. A per-occurrence switch "Runs regardless of bookings", manager-up, with the helper "The class runs and the instructor is paid even if nobody books." When on, it shows as Always runs on every timetable (accent tint and chip, core rules): excluded from the flex cut-off, never cancelled for low bookings, listed under Running in the instructor digest, and pay follows core. Switching it off before the cut-off returns the class to flex. One audit row each way. The Flex pending list (the staff Schedule's Flex pending page) offers the same switch per row.

Implemented by setting the occurrence guarantee_tier to always (on) or back to null (off); the flex flag and minimum are never touched. The switch is offered only on a scheduled occurrence and is locked once the cut-off has passed (the sheet shows the state with the line "Decided at the cut-off"). The Flex pending row's "Run it anyway" button becomes this switch; set_occurrence_guaranteed stays in place, unchanged.

**Where:** `set_occurrence_always_runs(p_occurrence_id, p_on)`, manager-up, sets `class_occurrences.guarantee_tier` to `'always'` (on) or `null` (off), with one `occurrence.always_runs_set` or `occurrence.always_runs_cleared` audit row. `occurrence_guarantee_run` already resolves an occurrence `guarantee_tier = 'always'` to an at-start commit that never reaches the unmet-minimum branch, so the flex sweep needs no change; the Decision 101 digest block is re-issued only if its Running list keys on `committed_at` alone and so misses an always-runs occurrence before start (reported in the build). The class sheet (`block-panel`) and the Flex pending row gain the switch; the Schedule and member readers carry the effective tier. **Status:** settled. **Reuses:** Decision 21 (flex), Decision 22 (tiers, at-start commit, core pay), Decision 101 (instructor digest Running and Cancelled), Decision 42a (the class sheet). Deanna, 15 Nov 2026.

---

## 81 — Walk-ins and paying at the desk (2026-10-27)

Reform opens 9 Nov with no front desk: the instructor is the only staff in the room. Members cannot book a drop-in online while the unpaid cap is 0, walk-ins have no path at all, and a plan sold at the terminal has to be typed into the member's profile by an owner later. The card terminal and GCash are physical, not connected to the app.

**Ships in two parts.** **(81a)** is the floor — (b)–(f) plus the permissions changes — and ships first. **(81b)** is the online unpaid drop-in — (a) — and ships separately. **Reform's unpaid cap (Decision 73) returns to 1 when 81b ships; until then it stays 0.**

- **(b) Add a walk-in.** From the roster of a class they are teaching today, an instructor can Add walk-in: name, email, mobile. An existing member is matched by email; otherwise an unclaimed member is created and claims the account from the welcome email. The seat is the person's free first class when their email is eligible (Decision 30), else a drop-in; it is checked in at once. A full class is refused, and the instructor is shown the next classes with free seats.
- **(c) Pay at the desk.** From the same roster, an instructor can record **Paid at desk** for a drop-in (GCash, cash, card terminal — amount and optional reference) and **Sold a plan at desk**: pick a plan, method, reference; the membership starts today, paid. If the person is in today's class as an unpaid drop-in, today's class **draws from the new plan** instead of staying a drop-in (the Decision 73b apply-on-activation). Owners and managers keep doing all of this from the member profile as today.
- **(d) Attribution and reconciliation.** Instructor desk actions are limited to classes they teach that day; every desk payment is attributed to the instructor who recorded it (`recorded_by`) and appears on the member's Journey. The instructor's **My pay** screen lists the desk payments they recorded (date, member, amount, method, reference) so they can reconcile the terminal and GCash at end of day — **these are a reconciliation list, not pay.**
- **(e) One email.** A new member gets ONE email, `walk_in_welcome`: welcome, a set-your-password link, today's class, and **the amount due at the desk today, if any** — the email is sent when the walk-in is added, *before* any payment, so it states what is owed, not what was paid. An existing member gets the normal booking email — not a second email. Both in the studio frame (Decision 80a).
- **(f) Move here.** From the roster of a class they are teaching, an instructor can **Move here** a member who holds a booking for another class the same day: the booking moves to this class, keeps whatever paid for it (plan credit, drop-in payment or free first class), is checked in at once, and **no late-cancel or move fee applies**. Allowed only when this class has a free seat and the member's booking is today; otherwise refused with the reason. The vacated seat opens to the waitlist as a normal cancellation would, **without charging the member**. This is a staff action; it does **not** create a member-facing reschedule — **Decision 83 stands.**
- **(a) — for 81b.** An online unpaid drop-in is booked as status `'booked'` and held without a holding fee: an unpaid drop-in (the `pay_first` predicate) is not counted when a class's minimum is evaluated or when the instructor's headcount is snapshotted, so it never keeps a class alive and never adds to pay until it is paid. A payment at the desk (81a), a manual payment, or a plan applied to the booking (73b) makes it count from that moment. The flex latch (Decision 21) is set by paid seats only. The seat is kept until class time; an unpaid no-show owes nothing (Decision 73). The studio's unpaid cap (Decision 73) counts it. Reform's cap returns to 1 when this ships. Recorded 2026-10-27.

### How it is built

- **Methods.** Desk payments use the existing `payments.method` values **`gcash`, `cash`, `card_terminal`** — no new values, no enum migration.
- **Instructor desk actions are new SECURITY DEFINER RPCs scoped to a PUBLISHED occurrence that is theirs AND is today in studio time; `is_desk_up` is NOT widened** (widening it would give instructors desk powers in every studio, every day). They delegate to the existing internals — `activate_purchase`, the `record_manual_payment` body, `record_check_in('instructor')` — which already attribute `recorded_by = auth.uid()`. **Owners and managers keep today's member-profile pages unchanged.** A walk-in seat is booked DIRECTLY (`book_class` only admits a desk or self caller, and `book_first_free` is self-only), then checked in with `record_check_in('instructor')`.
- **Refusals, house style:** `class is full`, `that booking is not today`, `not your class`, `member already has a seat in this class`, `payment already recorded`, `plan not for sale here`.
- **Stays the instructor's ❌:** refunds, `mark_membership_paid`, the member profile, waiver disputes. The instructor never sees contact details or payment history beyond the walk-in/desk action in front of them. Permissions §7/§8/§9/§13 are amended for 81a (`docs/STUDIIOR_V1_PERMISSIONS.md`).

## 85 — Studio Guide (2026-10-28)

The instructor app and the member app carry their own walkthrough so studios do not write guidebooks. Platform-wide text, studio-neutral, with {studio_name} filled in; per-studio override is a later decision if a tenant asks. Three parts, all reading from one text file per app (lib/instructor-guide.mjs, later lib/member-guide.mjs): (1) a Studio Guide screen reachable from the Me tab and a small card on the home screen, with short sections and a Go there link to the real screen; (2) a first-open intro of five cards ending on Got it, shown once per person and remembered on their account, with Show the intro again on the Me tab; (3) one-line first-time hints on the screens that matter, dismissed once and remembered the same way. No spotlight tours. The wording below is the record; the code carries it verbatim. Instructor first; the member guide follows as 85b.

### INTRO CARDS (five)

1. "Welcome to {studio_name}" / "This app is your roster, your pay and your schedule. Five things to know, thirty seconds."
2. "Check everyone in" / "Before class starts, every person on the floor gets checked in. Scan their code or tap their name. Anyone left unchecked is marked a no-show after class."
3. "Walk-ins are one button" / "Someone at the door who is not on the roster? Add a walk-in at the bottom of the roster. The app works out whether it is their free first class, their plan, or a drop-in."
4. "Take payment at the desk" / "An unpaid seat shows Paid at desk and Sold a plan at desk. Take the money first, record it second. Every payment is tagged with your name."
5. "Can't make a class?" / "Ask for cover from the class. The class stays yours until someone else has it. Your pay is released when you tap Checked in for pay."

### HINTS (three, one line each)

roster: "Check everyone in before class starts. Walk-ins go at the bottom."
pay: "Tap Checked in for pay at every class. It is what releases your pay."
cover: "The class stays yours until someone else has it."

### SECTIONS (title / lines / go)

Before class / /instructor/schedule
- Arrive early, open My schedule, and read the roster before anyone arrives.
- Tap the class. You will see who is booked, who is checked in, and notes such as first class or waiver not signed.
- Count seats against bodies. The roster never lets a class overbook, so an extra person is in the wrong class.
- A class marked not running was cancelled. Anyone who turns up can go into the next class with a seat.

Checking in / /instructor/roster
- Every person must be checked in before class starts. It is what tells the system they came.
- Scan their code, or tap Check in on their row. Check everyone in checks in everyone still unticked, so only use it after you have counted.
- First class on us: a first-timer. Welcome them by name and show them around.
- Waiver not signed: they sign on your phone or on paper before they take the class.
- Not booked into this class: see Walk-ins.

Walk-ins / /instructor/roster
- Add a walk-in is at the bottom of the roster: name, email, mobile, then Add.
- New person: their account is created, the seat is their free first class, and they are checked in. They get one welcome email.
- Returning person: the app uses their plan if they have one, otherwise it is a drop-in to pay at the desk.
- Booked into another class today: the app offers Move them here. No fee, and they are checked in.
- Class full: the app lists the next classes with a free seat. Never add a seat beyond capacity.

Payments at the desk / /instructor/roster
- Take the money first, record it second, before class starts.
- An unpaid row shows the amount due. Tap Paid at desk, pick the method, add the reference, Record payment.
- Someone buying a plan: Sold a plan at desk, pick the plan, method, reference. Tick Use it for today's class if they are in this class as a drop-in.
- Every payment is recorded under your name. Never record a payment you did not see go through.
- Refunds and plan changes are not yours. Tell the studio.

After class / /instructor/schedule
- If everyone who came was checked in, there is nothing to do. The system closes the class for you.
- Forgot someone? Check them in before you leave. Once the class is closed, tell the studio and they will fix it.
- If a class ends with nobody checked in, you get a reminder. Open the roster and check people in while you remember.

Can't make a class / /instructor/open
- Open the class, tap Can't make it, say why, and ask a colleague or anyone who can take it.
- The class stays yours until someone else has it and the studio has approved. Do not assume.
- Open classes lists classes that need an instructor. Take this class makes it yours if it fits your availability.
- Fill in My availability each month before the studio builds the schedule.

Your pay / /instructor/pay
- Tap Checked in for pay when you arrive at every class. It releases your pay for that class.
- My pay shows each period, each class, covers, and the total.
- Desk payments you took are the studio's money, not your pay. They are listed so you can reconcile at the end of the day.
- A question on a statement goes to the studio from that screen.

Who to call / /instructor/me
- Refunds, plan changes, a wrong charge, a disputed no-show: the studio handles these. Pass it on the same day.
- Injury or anything medical: first aid, then call the studio.
- A member who cannot log in: Forgot your password on the login screen sends them a reset link.
- You see today's roster, not members' profiles or payment history. That is by design.

### Amendment (a) — the Studio Guide shows the real buttons (Deanna, 29 Oct 2026)

(a) The guide shows the thing to tap, not just its name. Three element types, drawn by the app from its own components so they always match the instructor's screen and the studio's theme: a step (one short instruction with the real tab icon or button shown inline), a screen picture (a simplified rendering of a whole screen built from the real components with made-up names, with a one-line caption), and an Important box (a bordered, tinted box for a rule that costs money or trust if missed; at most one per section). Content is platform-wide and studio-neutral; {studio_name} is the only token; no prices, no studio names, no em dashes. The content below is the record; the code carries it verbatim. Recorded 2026-10-29.

NOTATION: [tab X] = the tab-bar icon with its label; [button X] = the real button; [screen X] = a screen picture; a line starting Important: = an Important box.

INTRO CARDS
1. Welcome to {studio_name} / Your roster, your pay and your schedule are all here. These are the five things you will use most. / [tab My schedule] [tab Open classes] [tab My pay] [tab Me]
2. Check everyone in / Check in every member before class starts. Scan their code or tap their name. Anyone not checked in is marked as a no-show after class. / [button Check in]
3. Walk-ins / Someone at the door who is not on the roster? Tap Add a walk-in at the bottom of the roster. The app does the rest. / [button Add a walk-in]
4. Payments at the desk / Take the payment from the client first, then record it in the app. Every payment is saved under your name. / [button Paid at desk] [button Sold a plan at desk]
5. Can't make a class? / Ask for cover from the class. The class is still yours until someone else takes it. And tap Checked in for pay at every class. That is what releases your pay. / [button Ask for cover] [button Checked in for pay]
Last card button: Got it.

HINTS (one line, shown once, button drawn inline)
roster: Check in everyone before class starts. Walk-ins are at the bottom. [button Check in]
pay: Tap Checked in for pay at every class. It releases your pay. [button Checked in for pay]
cover: The class is still yours until someone else takes it. [button Can't make it]

SECTION 1. Before class (go: /instructor/schedule)
1. Arrive 15 minutes early. Open [tab My schedule]. Today's classes are listed with how many people are booked.
2. Tap your class to open the roster. You will see who is booked, who is already checked in, and a note on anyone who needs attention.
3. [screen Roster]
4. Notes you may see on a row: First class on us (a first-timer, welcome them and show them around), Waiver not signed (they sign before class), Unpaid (they pay at the desk before class).
5. Count the people in the room against the roster. The app never overbooks, so an extra person is in the wrong class. Check their booking time.
6. A class marked Not running is cancelled. If someone shows up for it, put them in the next class with a free seat. See Walk-ins.

SECTION 2. Checking in (go: the roster)
Important: Check in every member before class starts. Anyone not checked in is marked as a no-show, which may cost them a credit or a fee.
1. Fastest: tap [button Scan a member's code] and scan the QR code on their phone. Their row is ticked.
2. No phone? Tap [button Check in] on their row.
3. [button Check everyone in] ticks everyone at once. Use it only after you have counted the room. It also ticks people who are not there.
4. If the app says They need to sign the studio waiver first: they sign on your phone, or on paper. For paper, tap [button Paper waiver signed] on their row. No waiver, no class.
5. If the app says They aren't booked into this class: they are a walk-in. See the next section.
6. If the app says The check-in window is closed: it is too early. It opens on its own before class.

SECTION 3. Walk-ins (go: the roster)
A walk-in is anyone in the studio who is not on your roster.
1. Scroll to the bottom of the roster. Tap [button Add a walk-in].
2. [screen Add a walk-in]
3. Type their name, email and mobile. Tap [button Add]. The line under the button tells you what happened.
4. Added, free first class: a new member. Their account is created, they are booked and checked in. Nothing to pay. Give them the waiver.
5. Added, on their plan: a member with classes left. Nothing to pay.
6. Added, drop-in, amount due: a member with no plan. They pay before class and you record it. See Payments at the desk.
7. They're booked into another class today: tap [button Move them here]. Their booking moves to this class, no fee, and they are checked in.
8. This class is full: the app shows the next classes with free seats. Offer one of those. Never add a seat over capacity.

SECTION 4. Payments at the desk (go: the roster)
Important: Take the payment from the client first, then record it in the app. Only record a payment you saw go through. Every payment is saved under your name.
1. An unpaid seat shows Unpaid and the amount on its row, with two buttons.
2. [screen Paid at desk]
3. Drop-in paid: tap [button Paid at desk]. Choose GCash, Cash or Card. Keep the amount. Type the reference number if there is one. Tap [button Record payment]. The row turns paid and the member gets a receipt.
4. Buying a plan: tap [button Sold a plan at desk]. Choose the plan (the price fills in), the method, the reference. Tap [button Record sale]. The plan starts today.
5. If they are in this class as an unpaid drop-in, tick Use it for today's class before you record the sale. Today's class comes off the new plan, so they do not pay twice.
6. You can only record payments for a class you are teaching today. For any other day, they pay online or on their next visit.
7. Refunds and plan changes are done by the studio, not you. Pass it on.

SECTION 5. After class (go: /instructor/schedule)
If everyone was checked in, you are done. After the class ends, the app marks check-ins as attended and everyone else as no-shows.
1. Forgot someone? Check them in before you leave: [tab My schedule], tap the class, tap [button Check in] on their row.
2. If the class is already closed (the row is grey), message the studio with the name and the class. They will fix it.
3. If a class ends with nobody checked in, you get a notification. Open the roster and check in everyone who came.

SECTION 6. Can't make a class (go: /instructor/shifts)
Important: The class is still yours until someone else takes it and the studio approves. Asking is not the same as covered.
1. Open [tab My schedule], tap the class, tap [button Can't make it].
2. Say why, then choose a colleague or Anyone who can take it. Send.
3. You will get a notification when it is covered. Until then, you are teaching it.
4. To take someone else's class, open [tab Open classes] and tap [button Take this class]. If it fits your availability, it is yours right away. If not, the studio decides.
5. Fill in My availability under [tab Me] every month before the schedule is made.

SECTION 7. Your pay (go: /instructor/pay)
Important: Tap Checked in for pay at every class you teach, including covers. It releases your pay for that class.
1. [button Checked in for pay] is at the top of every roster. Tap it when you arrive.
2. Open [tab My pay] to see this period and past statements: each class, the rate, covers, and the total.
3. If you have any questions about your statement or your pay, send them to the studio from that screen. That keeps your question with the statement.
4. Desk payments you took is also on [tab My pay]. This is the studio's money you recorded at the desk, listed so you can balance the terminal and e-wallet at the end of the day. It is not part of your pay.

SECTION 8. Who to call (go: /instructor/me)
These are handled by the studio, not in the app. If a member asks, tell them the studio will sort it, and pass it on the same day.
1. Refunds, wrong charges, plan changes, or a no-show they say is unfair: message the studio with the name, the class and what happened.
2. Injury or anything medical: first aid first, then call the studio.
3. A member who cannot log in: they tap Forgot your password? on the login screen. Nothing for you to do.
4. A class record that is wrong after the class closed: message the studio with the name and the class.
5. Terminal or e-wallet down: let the member take the class, leave the row unpaid, and tell the studio. They pay next visit.
6. You see today's roster only, not member profiles or payment history. That is by design.

SCREEN PICTURES
Roster: class header with the Checked in for pay button, four member rows (one ticked, one with First class on us, one with Waiver not signed, one with Unpaid and its two buttons), Add a walk-in at the bottom. Caption: Your roster before class. Every row needs a tick before you start.
Add a walk-in: the Name, Email and Mobile fields, the Add button, and the result line Added, free first class. Caption: Type their details and tap Add. The line under the button tells you what happened.
Paid at desk: an unpaid row opened, with the GCash, Cash and Card chips, the amount filled in, the Reference field, and Record payment. Caption: Take the payment from the client first, then record it here.

## 86 — Dashboard cards open the list they counted (2026-10-28)

Every card on the staff home opens the list of exactly the things it counted, for the same day or window, with names and a link onward to the roster, the member or the payment. Today is the studio's local day everywhere. A card with nothing to show says so in words on the card and still opens its (empty) list. No em dashes in card text.

Definitions, targets and the list each opens:

- **Today's revenue.** Money taken today in the studio's day, all methods and sources (the sum of every succeeded or partially-refunded payment). Opens a new per-payment list for today: one row per payment (time, member, item, amount, method, recorded by), with a total. The list total and the card value are the same number, by construction (both the sum of today's payments) — not the Sales screen, whose rows are one-per-purchase by month and would not add up to the card. A payment row links to that member's payment panel.
- **Today's bookings.** Seats in today's classes (not bookings made today — the definition changes from what the card counted before). Opens Today's classes: each class in time order with its booked members, the seat kind (plan / free first / drop-in paid / drop-in unpaid / complimentary) and checked-in state; the class links to its roster, a name to the member.
- **Attendance.** Of people booked into today's classes that have already ended, the share who came. Opens the same Today's classes list restricted to ended classes (the same page, `?ended=1`), attended or no-show per row, with the day's percentage.
- **Active members.** Members who can book right now — a live plan or classes left — not merely status active. A second line reads "N came in the last 30 days". Opens Members filtered to can-book, showing plan and classes left; the second line opens Members who attended in the last 30 days; "joined this month" opens Members joined this month.
- **Members at risk.** Members in the at-risk band. Opens the Retention board at its At risk section (`/retention#at_risk`). (The old `/members?band=at_risk` href was a dead param — the members list reads `?filter=`, never `?band=` — so it had been landing unfiltered.)
- **Average class occupancy.** Seats filled over capacity across classes that ran in the last 30 days. Opens Classes, last 30 days: booked / capacity per class, emptiest first.
- **Challenge participation.** Members in the current challenge and how many finished. Opens that challenge's participants with progress — the href carries the challenge id (`/challenges/{id}`), not the challenge list.
- **The conversion card (free first).** Of members who have taken a free first class, how many then bought a plan, shown as "n of m". This is the free-first conversion (Decision 30), and it is the eighth card; its existing label "First-timers converted" stands. Opens Members who took a free class: free class date, converted yes or no, plan bought; an unconverted row links to the retention reach-out. There are eight cards, not nine: the host-brought-guest conversion (Decision 26) is dropped from the dashboard. Its number survives as one line on the free-class members page — "n brought by a member" — and nothing more.

## Decision 88: Member checkout and wallet (recorded 2 Nov 2026)

Money is never a separate place for a member: they pick a class, see what it costs, buy what covers it on the same screen, and afterwards every payment has a home. No cart. Reference: a Prague studio app reviewed 1 Nov.

Slice A, checkout:
- When a member taps Book on a class their plan does not cover (no plan, no credits left, expired, or a plan that does not include this class), the app opens /checkout/{occurrence_id} instead of the plans page.
- Screen title "Checkout". Sections top to bottom:
  1. Card "Selected class": class name, {when} via fmtClock, instructor first name, and the cost line "1 credit" (or "Included" if a listed plan would cover it).
  2. Link under the card "Add a guest" (existing guest pass flow; shown only when the member has a guest pass available). Added guest shows as a line "Guest: {name}" with a plain "Remove" link.
  3. Section "Choose how to pay": radio list of plans buyable online for this studio, in this order: the drop-in first and preselected, then the intro offer when the member is eligible, then packs, then memberships. Each row: plan name, one line of help (classes and validity as already stored on the plan), price on the right. Prices come from the plan rows, never typed.
  4. Section "Summary": chosen plan, price, and a total line. Discounts are out of scope.
  5. Buttons: primary "Continue to pay" (opens the Xendit sheet). Secondary "Pay at the desk", shown only when the drop-in is selected and member_bootstrap.desk_pay_available is true; it creates the unpaid desk booking exactly as today. When desk pay is not available the line "Pay online to book. Paying at the desk is not available on this account." shows under the primary button (Decision 73c).
- Xendit sheet: amount at the top, tabs "Card" and "GCash", the existing Xendit flow underneath, checkbox "Save this card for next time" on the Card tab only when Xendit supports it for the account; otherwise the checkbox is not shown. On success the booking is created with the seat held during payment exactly as today's Pay now path (no new hold logic), and the member lands on the class page with the existing confirmation. On failure the seat is released as today and the sheet shows "Payment did not go through. Nothing was charged. Try again or pay at the desk." (the desk clause only when desk pay is available).
- The existing Pay now path on the class page is replaced by this screen. Nothing changes for members whose plan covers the class: Book still books.

Slice B, wallet:
- Member Account gets a row "Payments" → /payments with tabs "Unpaid", "Paid", "Refunded", "Pay at the desk". Each card: what it was for (plan or class name), date via fmtClock, amount, status chip, and for Paid and Refunded a plain link "Download receipt". Unpaid = an online payment started and not completed; Pay at the desk = unpaid desk bookings still owed; Refunded = payments with a refund recorded.
- Receipt: a PDF generated on demand with studio name and logo, member name, date, item, amount, payment method (Card, GCash, Desk), and the payment id; no invoice numbers beyond the payment id. Same PDF is attached to the existing payment confirmation email when one is sent.
- Member Account gets a row "Purchases" → /purchases with tabs "Subscriptions" and "Passes". Each card: plan name, chip "Active" or "Expired", valid until date, and for passes "{used} of {total} classes used". Current plan stays on /account/plan unchanged.

Out of scope: cart, discounts and promo codes, partial refunds from the member side, changing the plan picker per studio (same rule for all tenants), instructors.

Settings: none new. Opt-in: the checkout replaces the Pay now path for every studio with online payment on; studios without online payment keep today's behaviour.

Free first class comes first. Before any coverage check, the app applies Decision 30 as today: a member eligible for a free first class who taps Book gets the free seat with no checkout. The checkout appears only when the member is not eligible or has already used the free class. The Decision 30(d) one-strike rule and the 81b unpaid cap are unchanged. The checkout never shows a free option.

Shipped 2 Nov as slice A (migration 20260833140000, commit 42335e4) with two deviations: no 'Save this card' checkbox, because Xendit hosted sessions cannot charge a saved card (Decision 67); and no Card / GCash tabs in the app, because the Xendit hosted page presents both. The pay sheet names both methods in text instead.

Shipped 3 Nov as slice B (migration 20260833160000, member_wallet). Deviation: the receipt PDF is NOT attached to the payment confirmation email. The only member payment-confirmation email (product_order_paid) is sent entirely in SQL, where the attachment slot is an inline base64 built in SQL (used for .ics) and the payload carries no payment id — attaching a Next/pdf-lib PDF would mean re-issuing the money-path sender, outside this slice. Instead the "Download receipt" link lives on every Paid and Refunded card in /payments; the receipt is generated on demand at /receipts/{payment_id}.pdf (member session, own payments only, 403 otherwise).

### (c) My purchases, and a BIR invoice when the studio is set up for one (recorded 3 Nov 2026)

One row, one list, and a real invoice where a Philippine studio needs one.

- The two Account rows "Payments" and "Purchases" merge into ONE row "My purchases" → /purchases, with two tabs: "Plans" and "Payments". /payments redirects to /purchases?tab=payments.
- Plans tab: the member's held plans exactly as slice B (subscriptions and passes). The buying screen (/account/plan) is unchanged.
- Payments tab: ONE list, newest first — no sub-tabs. Each row shows what it was for (plan or class name), the date via fmtClock, the amount, and a chip: Paid / Refunded / Owed at the desk / Not completed. Filter chips for the four sit at the top, all shown by default. A plain "Download invoice" link sits on Paid and Refunded rows only.
- The download is a BIR Service Invoice (A4, laid out per docs/invoice-reference — the seller block, the Sold-to box, a five-row items table, a VAT-inclusive 12% tax summary, the payment-method chips with the paid one selected, a PAID stamp when the payment succeeded, and the ATP / acknowledgment-certificate footer) WHEN the studio has filled Settings → Studio → Invoice details; a studio that leaves them blank issues the plain receipt as today. The panel's help line is "Leave blank to issue plain receipts."
- Invoice numbers are per studio, sequential, assigned when a payment succeeds (online or desk) and stored on the payment (payments.invoice_no, unique per studio). Existing succeeded payments are numbered once, in order of payment date. The format is "No. {7 digits}" (e.g. No. 0000147).

The blank-page fix (STEP 0 of this slice): the receipt/invoice download was a same-tab <a href> to a content-disposition: inline PDF, which the installed member PWA and iOS Safari render as a blank screen (no inline PDF viewer, no download fallback). It now serves content-disposition: attachment and opens in a new tab (target="_blank" rel="noopener"), and the studio-logo fetch carries an AbortController timeout with a clean name fallback.

Out of scope, unchanged: cart, discounts and promo codes, member-side partial refunds, a per-studio picker. SC/PWD discount and withholding tax are per-sale, not captured, and default to 0 on the invoice; client TIN and business address are not stored on members and print blank (the template supports blank client fields).

## Decision 90: Bring a friend for their free first class (recorded 3 Nov 2026)

Flow follows Mariana Tek's guest booking: a member adds a friend while booking or after, enters the friend's name and email, and the friend gets a profile and an invite. Difference: the friend's seat is their own free first class under Decision 30, not the host's credits. Only someone who has never been to the studio can be brought this way, and each member may bring one friend, once. No payment, no guest pass. Existing members are still brought with a guest pass when the host's plan has one (Decision 26); that path is unchanged.

Offered when all hold: the host holds an active membership or class pack (not the intro offer, not a drop-in, not a free first class); the studio's free first class is on; the class is under its free seats cap; at least two seats remain (the last seat is never given free); the booking cut-off has not passed; the host has never brought a friend before (a friend seat released unclaimed or cancelled by the host does not use it up).

Entry points: "Add a guest" in the checkout and on the class page before booking (the friend's seat is created with the host's booking), and "Bring a friend" under "You're booked" after booking. One sheet: title "Add a guest", fields First name, Last name, Email, Mobile (optional), button "Book their free class".

Identity check before accepting: email normalised (lower-case; for Gmail, dots and plus-tags removed) and compared with existing members and leads of this studio, and the mobile number compared when given. If the person is an existing member who is not a lead, or has already used or holds a free first class, refuse: "{first_name} has already had their free class at {studio_name}. They can book from their own account." If the host has a guest pass and the person is an existing member, offer "Use a guest pass for {first_name}" instead (existing flow).

Accepted: a member record is created as a lead (source friend_of_member, referred_by = host), a free first class booking is created exactly as the existing free first path does (same provisional seat, same seats cap), and the friend receives the existing free first invite to set a password and sign the waiver. The seat is provisional until the waiver is signed; unclaimed at the booking cut-off, it is released and the host is told. Friend seats never count toward a flex class's minimum. Success line: "{first_name} is booked. We've emailed them a link to set up their account. Their seat is confirmed once they sign the waiver."

Cancellations: if the host cancels in time, the friend's seat is cancelled and the friend is emailed: "{host_first_name} can't make {class_name} on {when}, so your free class is open again. Book it from your own account whenever you like." A host no-show is one strike for the host only. Decision 30(d) one strike applies to the friend as a member from their first class on.

One free first class per person for life at that studio. One brought friend per host for life at that studio.

Staff: roster shows the friend with the free first chip and "Brought by {host first name}". Member page facts line shows "Referred by {host}" and, on the host, "Brought a friend: {friend first name}". Settings: none new; limits above are platform rules.

Not in scope: paid friend seats, rewards for the host, instructor side.

## Decision 91: Hide a class from members (recorded 3 Nov 2026)

Staff can take a single class off the member side without cancelling it. On the Schedule, the class sheet gets a switch "Visible to members", on by default. Off means: the class does not appear on the member Book tab, the public timetable, the {upcoming_classes} and {next_three} tokens, the free-first nudge or any member-facing list, and members cannot book it by link. Members who already hold a booking keep it and still see it in their bookings and reminders. Instructors see no change: the class stays on their schedule, roster and pay exactly as before, and no email is sent when a class is hidden or shown again. Staff see a chip "Hidden" on the Schedule and the roster. Flex rules are unchanged: a hidden flex class with too few confirmed seats cancels at its cut-off through the normal path. Switching off a core class shows the line "This class is core. It will still run and pay the instructor even if nobody books." before confirming. Hidden classes do not count as available seats anywhere. Audited. Not a setting; per class only; series stay as they are.

## Decision 92: Rebook a member from the roster (recorded 6 Nov 2026)

Staff can move a member's booking from one class to another from the roster. Every staff role; instructors keep the existing "Move them here" on their own class only.

Flow: roster → tap the member's row → the member sheet gets a button "Rebook". A popup opens with the date strip and month view the member app uses, showing only days with classes; tapping a day lists that day's classes with class name, time via fmtClock, instructor first name, seats left and the Core or Flex tag; hidden classes are listed with the Hidden chip (staff may rebook into them). Tapping a class shows a confirmation card: the new class, date and time, instructor, seats left, and two lines "Their credit or free class moves with the booking." and "{first_name} will get an email with the new details." Button "Rebook {first_name}". Secondary link "Back". On success the popup closes and the roster shows "Rebooked to {class_name}, {when}" for a few seconds; the member's row leaves this roster.

Rules: same studio only; the new class must be scheduled, in the future and have a seat; staff are not bound by the booking cut-off or the peak allowance, but the member's plan must cover the new class type, otherwise refuse with "Their plan does not cover {class_name}."; a free first class seat moves as a free first class seat (provisional rules apply in the new class); an unpaid desk seat moves as an unpaid desk seat; a paid drop-in moves with its payment; a comp seat moves as comp; a guest's seat moves with the guest. The old seat is released the normal way (waitlist promoted). No late-cancel or no-show strike is recorded for the member. If the new class is the same occurrence, refuse with "They are already in this class." Audited with from and to.

Email: new member template booking_rebooked, on the per-email switch. Default subject "Rebooked: {class_name}, {when} ({studio_name})". Default body: "Hi {first_name}, we've moved your booking. You're now in {class_name} on {when} with {instructor_first_name}. Your credit (or free class) moved with it, nothing to do. Can't make it? {manage_link}" with button "See my bookings" to {bookings_url} and the member sign-off. Tokens: first_name, class_name, when, instructor_first_name, old_class_name, old_when, manage_link, bookings_url, studio_name.

Instructor: no email; the two rosters update.

Not in scope: rebooking into a different studio, rebooking several members at once, rebooking from the member page (later), member-side self-rebook (members cancel and rebook as today).

Amendment, 7 Nov 2026. Rows carry the button "Rebook to this class"; the selected day uses the staff selection style. The booking_rebooked email carries a calendar file for the new class that updates the member's existing calendar event in place: same UID as the original booking's invite with SEQUENCE increased, so the old time disappears and the new one appears. If the original invite's UID is not per booking, the email carries two files: a CANCEL for the old class and a REQUEST for the new. The subscription feed already reflects the move.

Amendment (b), 12 Nov 2026. Remove a member from a class. Decision 92 moves a booking; this one takes it off entirely. There is no way today to take one member off a class from a roster (only the whole class cancels). Desk-up staff (owner, manager, front desk) get a "Remove from class" control on the member's roster row, opening a sheet: a tick "Return their credit or free class" (on by default), an optional note, and a "Remove" button. Tick on, the booking is cancelled through the normal member path with no penalty: `free_cancel_until` is set first, so the credit or free class is returned, the seat frees, and the waitlist is promoted. Tick off, it is a late cancel (the member keeps no credit, the seat still frees). One email, a new member template `booking_removed_by_studio` on the per-email switch, subject "{studio_name} took you off {class_name} on {day}". One audit row and one Journey row "Removed from {class_name} by {staff first name}". Refusals: the class is in the past, the booking is not live, or the member has already checked in. Instructors are not given this; they keep "Move them here" on their own class only (Decision 81a).

---

## Decision 93: Schedule posts with a learned brand kit (recorded 7 Nov 2026)

Staff can generate ready-to-post social images of the timetable, in the studio's own look, without a designer, and adjust them by telling Claude what to change. Two parts. (a) Brand kit, posts and editing, now. (b) One-click posting to Instagram and Facebook, after Meta app review.

Brand kit: Settings → Marketing → Brand kit. The studio uploads up to five reference designs (PNG, JPG or PDF, 10 MB each; private bucket brand-references, signed URLs) and taps "Learn my style". The app calls the Claude API server-side (existing AI gate and key; never from the browser) with the references and the studio's logo and name, asking for a brand spec as JSON: background, surface, ink, accent and secondary colours as hex; a display font and a body font from the vendored open-font list (Instrument Serif, Bodoni Moda, Playfair Display, Manrope, Space Grotesk, Inter, Space Mono, DM Sans, Fraunces, Cormorant); one of three layouts: list, day grid, poster; corner radius small or large; a one-line tone note; logo placement top-left, top-centre or bottom; optional background image treatment (none, soft photo with overlay, full-bleed photo). Stored in studio_brand_kits (one current kit per studio, history kept). The Brand kit page shows the spec as swatches and font samples, three sample posts rendered from it, hand overrides for each colour and font, "Learn again" (ten runs per studio per month), and "Reset to studio defaults" (studio accent, ink, paper, Space Grotesk, list layout). A studio with no kit uses the defaults.

Posts: Marketing → Schedule posts. Controls: Day, Week, Month; a date picker; switch "Core classes only" (default on while the studio's flex minimum is above 1); format Square 1080×1080 and Story 1080×1920. Rendered from the brand spec and the live timetable: visible, scheduled classes only, grouped by day, each line time via fmtClock, class name, coach first name; header with logo or studio name and the date range; a footer line the studio can edit once ("Book on the app" by default). Rendered in the staff browser (HTML to PNG) with the vendored fonts; "Download PNG" per format; "Copy caption" copies the classes as plain text plus the studio's saved hashtag line. Each generated PNG is also stored in a private bucket post-images for part (b).

Editing: under the post, a box "Tell Claude what to change" and an "Upload a photo" link. Staff type an instruction ("use this photo as the background", "move the logo to the bottom", "make the times bigger", "less pink"); the app sends the current spec, the post layout, the instruction and any uploaded photo to Claude server-side and gets back an updated spec and layout (the same JSON shape plus: background image reference, image placement top, left, right or full with overlay strength, text alignment, size scale for times, class names and header, element order). The post re-renders at once; "Undo" steps back through the edit history; "Save as my style" writes the result into the brand kit so future posts start from it; "Just this post" keeps it for this post only. Photos uploaded here go to post-images. Edits are capped at sixty per studio per month; the cap and the count show on the page. Claude never produces the image itself; it only edits the spec that our renderer draws.

Part (b), recorded now, built after Meta approval: Settings → Marketing → Connected accounts, "Connect Instagram and Facebook" via Meta login (Instagram Business or Creator account linked to a Facebook Page); Schedule posts gains "Post now" and "Schedule for" with a caption box; posts publish through the Meta Graph API from the stored PNG's signed URL; results and errors shown per post. Requires a Studiior Meta app with the publishing permissions approved.

Permissions: manager and owner manage the brand kit and connected accounts; manager, owner and front desk generate, edit and download posts; instructors and members nothing.

Not in scope: free-form AI image generation, video, per-post AI copywriting, TikTok.

Also amend docs/STUDIIOR_V1_PERMISSIONS.md accordingly.

### Amendment, 8 Nov 2026 — editorial post styles and posts per coach

Schedule posts offers four editorial styles the studio chooses between per post, each treating the timetable as an object: Guest Check (a receipt on a soft field), The Times (a newspaper front page), Invitation (a white card with an accent header bar and a button), and Lock screen (each class as a phone notification; day only). Each follows docs/post-design/<style>/ for day square and week square (story and month derived from the square in the same style), parameterised by the brand spec: the field colour from background, the card from surface, text from ink, the italic word and small accents from accent, display and body fonts from the kit, plus a handwritten accent font (Nothing You Could Do, vendored) for notes, and the studio logo in place of the RPC wordmark. Headlines read '{period}'s schedule' with the word schedule in the accent italic ('this week's schedule', 'Monday's schedule', 'November's schedule'); The Times adds 'at {studio short name}' and the date range. The last chosen style is remembered per studio (studio_settings.post_style, default 'invitation'). Schedule posts also gains a Coach picker: All classes (default) or one instructor; with a coach chosen the post shows only their classes, the headline reads '{first name}'s week' or '{first name} on Monday', the coach's photo appears where the style has room, and the caption starts with the coach's name. Hidden classes stay excluded.

### Amendment, 8 Nov 2026 — browser uploads, edit reasons, watermark, week rows

Brand references and edit photos upload from the browser straight to their bucket with the signed-in session (a new pattern via lib/supabase/client.ts; message attachments stay as they are at 1 MB). Images are shrunk in the browser first: references to a 2000 px long side, edit photos to 1600 px, JPEG quality 0.85 (PNG kept when it has transparency). PDFs are not shrunk; cap 10 MB. The edit route receives the storage path and reads the object server-side for the vision block. The request body never carries a file. Server actions only list and remove.

Reference tiles: × removes, "+ Add" appears while under five, each tile shows a thumbnail, failures show the storage error in plain words ("Could not upload that file. Try a PNG or JPG under 10 MB.").

Week mode lists every class with its exact time in all styles. Each day is a small heading ("Sat 21 November") followed by one row per class: tier icon (✦ core, ○ flex), time in mono, class name, "with {coach}" (omitted in Coach mode). The Times keeps its week grid; Guest Check and Invitation adopt per-class rows with times in Week mode. Month mode keeps per-day counts in all styles. Dense weeks use the existing auto-fit then split into parts. The "✦ = always runs" legend shows only when a flex class is on the page.

The edit route returns a specific reason: API key rejected (401/403) → "AI isn't set up on this platform yet."; image rejected by the API → "That photo is too large for the editor."; timeout → "That took too long. Try again."; unreadable reply → "Couldn't apply that. Try saying it another way." Every failure logs the status and the first 300 chars of the API body server-side (never the key).

An attached photo always applies: if the model reply cannot be read but a photo was uploaded, the route returns the current spec with background_image = the path, background_treatment "full", overlay_strength 0.85, ok true, and the note "Photo applied. The other change didn't go through." The edit still counts.

New spec field watermark_opacity (0 to 0.4, default 0). Above 0 the renderer draws the kit logo centred at 70% of the post width at that opacity behind every element, in all four styles. The model may set it when asked for a subtle, faint, or background logo. Validation clamps to the range; missing means 0. Edit box help text: "Attach a photo to use it as the background. Ask for a faint logo to watermark it."

Posts exclude classes hidden from members (Decision 91); hosted Reform had 52 hidden of 112 scheduled classes on 16–22 Nov 2026 at the time of this check. The local upload check uses docs/brand-reference/RPC Social Editorial v3-selection (10).png (9.0 MB) as the reference: upload, remove, upload again, and once as an edit photo.

### Amendment, 8 Nov 2026 — story parts and lock screen

Story 1080×1920 posts use the same fit-then-split rule as square, with a taller body budget (the square budget plus 840 px). Week splits by whole days, Day splits by classes, Month stays a single page. Part arrows and per-part Download work in both formats; the caption is the same for all parts.

Lock screen (Day only, as before) is rebuilt to read as a phone lock screen (docs/post-design/reference-lock-screen-2.png is the target).

Background: the uploaded photo when background_image is set; otherwise the kit logo is not used as the background — instead a flat gradient from the kit background colour darkened 35% to darkened 55%. Over the photo a tint of the kit ink colour at 0.55 opacity, so the photo reads at low opacity. The kit logo is a watermark centred at 80% of the width, white, 0.10 opacity, behind the cards. One white four-point sparkle sits top right, 70 px, 0.9 opacity.

Clock block: line 1 reads "{Weekday}, {first class time}" (e.g. "Monday, 7:00") in Manrope 30 px white 0.9, centred, 150 px from the top; line 2 is the first class time on the page in Instrument Serif 260 px white, centred, no AM/PM.

Cards: at most 3 per square page and 5 per story page; a day with more classes splits into parts in time order. Each card is 1740 px wide (130 px margins), 200 px tall, radius 40, white at 0.80 opacity with a 20 px backdrop blur, 40 px gap, the group vertically centred in the lower 60% of the canvas. Inside: an app icon 140×140 radius 32 at the left (core: kit accent fill with a white ✦; flex: kit surface fill with an accent ○); a title in Manrope 700 44 px kit ink — the class name in title case ("Reformer Sculpt", never all caps); a body in Manrope 400 44 px kit ink 0.9 reading "with {coach}" plus " · always runs" for core; and on the right in grey 36 px the class time with AM/PM as fmt_clock gives it.

Footer: the existing handwritten line "swipe up, book on the app ♡" in Nothing You Could Do 40 px white 0.85, centred 90 px from the bottom.

Coach mode drops "with {coach}" from the card body (the coach is in the caption). The caption is unchanged.

### Amendment, 9 Nov 2026 — clock and part totals

The lock screen clock never shows a leading zero (6:00, not 06:00), in both line 1 and the big clock. On a split Guest Check or Invitation week, the header and total count every class in the whole week, and the part is shown as "Part {n} of {parts}" in the same mono style next to the date range.

### Amendment, 9 Nov 2026 — month grid

Month mode renders a calendar grid in every style instead of a day list: 7 columns Mon to Sun, as many rows as the month needs (5 or 6), always one page in both formats. Each cell shows the day number (Instrument Serif) and the class count in small mono ("16 classes", or "1 class"); a day with no classes shows the number only in the muted colour; a day outside the month is blank. A ✦ in the kit accent marks a day with at least one core class. The month headline keeps the existing form ("December's schedule"). Guest Check puts the grid inside the receipt, The Times under the masthead, Invitation inside the card, Lock screen stays Day only. The Month caption is one line per day ("Tue 1 Dec · 16 classes"), then a blank line, then "Full schedule on the app" and the hashtags. Coach mode counts only that coach's classes.

### Amendment, 10 Nov 2026: titles, spots left, coach photo

Titles. Guest Check and Invitation carry the period as the title instead of the style name: "Wednesday's schedule", "This week's schedule", "December's schedule" (capital first letter, accent italic on "schedule" as today). The Times keeps its masthead and uses the same headline. Style names in the picker are unchanged.

Coach mode headline in every style: day = "Coach {First} today" when the date is today, otherwise "Coach {First} on {Weekday}"; week = "Coach {First} this week"; month = "Coach {First} this month" when it is the current month, otherwise "Coach {First} in {Month}". The accent italic is on the period words ("today", "this week", "on Wednesday", "this month", "in December").

Spots left. A tick box "Show spots left" next to "Core classes only", off by default. When ticked each class line ends with "{n} spots left" ("1 spot left"), or "Full" when none, in the muted colour; the caption gets the same suffix. The number is the count at the moment the post is made. schedule_post_data returns spots_left per class (capacity minus live seats, never below 0), re-issued from its newest definition, same signature.

Coach photo. When a coach is chosen and has a profile photo, the photo is the full-bleed background of the post in every style, under the kit ink tint at 0.55 so it stays visible and the text reads (same treatment as the lock screen photo). Without a photo the normal background shows. All-classes posts are unchanged. An uploaded edit photo still wins over the coach photo.

### Amendment, 10 Nov 2026 (part c): instructor posts and Share

Instructors get a "Posts" entry in the instructor app (same host as the member app, instructor area): Day / Week / Month, Square / Story, the four styles from the studio's current brand kit, "Core classes only", "Show spots left", Download PNG, Copy caption, Share. The coach is always the signed-in instructor (no picker), the headline is the Coach form ("Coach {First} this week"), their profile photo is the background. No edit box, no brand kit changes, no footer or hashtag settings (those come from the studio).

Share: on a phone that supports sharing files, the Share button opens the system share sheet with the PNG and the caption attached (Web Share API with files), so the instructor can pick Instagram, Facebook, Threads or anything else. Where file sharing is not supported, Share downloads the PNG and copies the caption, and a toast says "Image saved and caption copied. Paste it into your post." The staff Schedule posts page gets the same Share button. One-click posting into Meta stays part (b).

Readers: instructor_schedule_post_data(p_from, p_to, p_core_only) returns the caller's own classes only (resolved from auth, never a parameter), same row shape as schedule_post_data including spots_left and coach_photo; instructor_brand_kit() returns the current kit spec and the studio's footer line, hashtags and post style for the caller's studio, read-only. Both authenticated-only; anon stays THIRTEEN. post-images insert policy allows an instructor to upload the Download copy into their studio folder.

Permissions doc section 17 amended: instructors can make and share posts of their own classes; cannot see other coaches' posts, cannot edit with Claude, cannot change the brand kit.

### Amendment, 10 Nov 2026 (part c polish): Marketing card and spots pill

The instructor bottom bar goes back to five tabs; the Posts tab is removed. On the instructor Home, under the Studio guide card, a featured card titled "Marketing" in the studio accent tint (same card shape as Studio guide, accent background at 0.12, accent camera icon): line "Make a post of your classes and share it on Instagram, Facebook or Threads." and a button "Make a post" that opens the posts page. The posts page heading becomes "Marketing" and its back link returns to Home. Nothing else on the page changes.

Spots pill: when Show spots left is on, the spots sit in a pill at the right end of each class row, not in the text line: rounded full, soft accent fill (accent at 0.12) with accent text for "{n} spots left" / "1 spot left", solid accent fill with the on-accent colour for "Full". Mono font, 0.8 of the row text. Same in all four styles; Lock screen puts the pill under the time on the right. The caption keeps the text suffix.

## 120 (a) — A code can be 100% off (amendment, recorded 26 Nov 2026)

Percent off may be 1 to 100. When a code brings the price to ₱0, checkout shows Total ₱0 and the button reads Complete; no Xendit session is made; the purchase completes through the existing full-credit path (Decision 103 (f)) with a payment row of ₱0 carrying the code and the amount taken off; the code is used at once; receipt and invoice show the code line; Sales shows ₱0 received and the amount under Discount codes. Works at member checkout, /buy without an account, the private session pay step, Record a payment and Sold a plan at desk. Coach pay is unaffected (heads only).

**Status:** settled, to build in Step 13. **Amends:** Decision 120. Deanna, 26 Nov 2026.

---

## 120 (b) — Codes work on shop items (amendment, recorded 26 Nov 2026)

A discount code may also apply to shop products: the create form lists the studio's products next to its plans. The shop checkout and the staff shop sale (record_product_sale) have the same Have a code? box and rules (validity, single use or shared cap, once per person, no stacking with promotions). At 100% the order completes at ₱0 without Xendit as Paid, collect at the studio; stock is reserved and decremented exactly as for a paid order; the receipt shows the code line; Sales shows the amount under Discount codes. Codes still never apply to gift cards or the reservation fee.

**Status:** settled, to build in Step 13. **Amends:** Decision 120. Deanna, 26 Nov 2026.

---
