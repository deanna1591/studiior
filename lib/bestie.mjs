// Decision 151, build 1. Pure helpers for the Bestie Pass screens.
//
// No Next imports on purpose: this runs under `node --test`
// (test/bestie.test.mjs) and inside the member pages. The database fixes every
// amount (bestie_begin); these only show the member what it will be.

export const BESTIE_MIN = 2;
export const BESTIE_MAX = 6;

/** The price each for a group of this size, or null for a size that is not sold. */
export function bestiePriceEach(size, offer) {
  if (!Number.isInteger(size) || size < BESTIE_MIN || size > BESTIE_MAX) return null;
  const cents = size === 2 ? offer?.price_pair_cents : offer?.price_group_cents;
  return Number.isInteger(cents) && cents > 0 ? cents : null;
}

/** What the host pays for the whole group, or null. */
export function bestieTotal(size, offer) {
  const each = bestiePriceEach(size, offer);
  return each === null ? null : each * size;
}

/** The group sizes a class has room for: 2 up to 6, never more than its free seats. */
export function bestieSizes(free) {
  const top = Math.min(BESTIE_MAX, Number.isFinite(free) ? Math.floor(free) : 0);
  const out = [];
  for (let n = BESTIE_MIN; n <= top; n++) out.push(n);
  return out;
}

/** What each student saves against the regular price, or null when there is none to compare. */
export function bestieSaving(size, offer) {
  const each = bestiePriceEach(size, offer);
  const regular = offer?.regular_cents;
  if (each === null || !Number.isInteger(regular) || regular <= each) return null;
  return regular - each;
}

/** The share link path for a group. */
export function bestieJoinPath(token) {
  return `/bestie/join/${encodeURIComponent(String(token ?? ""))}`;
}

/** The sentence shown when a claim is refused. */
export function bestieClaimMessage(reason) {
  switch (reason) {
    case "waiver": return "Please sign the waiver first, then come back to claim your seat.";
    case "no_member": return "Finish creating your account first, then open the link again.";
    case "no_seats": return "Every seat in this group has been claimed.";
    case "already_booked": return "You are already booked on this class.";
    case "class_closed": return "This class has already started or is no longer running.";
    case "not_found": return "This link is not working. Ask your host to send it again.";
    default: return "We could not claim your seat. Please try again.";
  }
}

/** The sentence about a free first class a claim would cancel, or "" (Decision 151, 3 (i)). */
export function bestieFreeFirstNote(count, feeText) {
  if (!count) return "";
  const base = "Your free first class will be cancelled at no charge, because Bestie Pass takes its place.";
  return feeText
    ? `${base} The ${feeText} reservation fee you paid stays on your account as reservation credit.`
    : base;
}

/**
 * Decision 151, build 3: what the host reads about the group's money, in one
 * or two plain sentences. `money` is one row of bestie_group_money; `fmt`
 * formats cents in the group's currency.
 */
export function bestieMoneyLines(money, fmt) {
  if (!money) return [];
  if (!money.settled) {
    return [
      `The price is settled on ${money.cutoff_when}, on the students who have claimed a seat by then.`,
      "Seats nobody has claimed by then go back to the class, and what you paid for them returns as studio credit.",
    ];
  }
  const lines = [`Your group's price is settled at ${fmt(money.settled_cents ?? 0)}.`];
  if ((money.released_seats ?? 0) > 0) {
    lines.push(money.released_seats === 1
      ? "1 seat nobody claimed went back to the class."
      : `${money.released_seats} seats nobody claimed went back to the class.`);
  }
  if ((money.owed_cents ?? 0) > 0) {
    lines.push(`${fmt(money.owed_cents)} is still to pay. Everyone keeps their seat. You can pay here, or at the front desk before class.`);
    // Build 6 (9 (l)): the host's studio credit, shown before paying.
    const credit = bestiePayCreditLine(money, fmt);
    if (credit) lines.push(credit);
  } else if ((money.credited_cents ?? 0) > 0) {
    lines.push(`${fmt(money.credited_cents)} is on your account as studio credit.`);
  } else {
    lines.push("Everything is paid.");
  }
  return lines;
}

// ---- Decision 151, build 6: studio credit at checkout and on the difference ----

/** The processor minimum that still goes through Xendit on a part payment (Decision 103). */
export const BESTIE_CREDIT_FLOOR_CENTS = 2000;

/**
 * How studio credit splits an amount, by the rule of plan checkout. The database
 * (bestie_credit_split_run) decides the real figures; this only shows them first.
 * Credit that covers it all pays it all. Otherwise it is applied up to the
 * amount less the minimum.
 */
export function bestieCreditSplit(availCents, amountCents) {
  const amount = Number.isInteger(amountCents) && amountCents > 0 ? amountCents : 0;
  const avail = Number.isInteger(availCents) && availCents > 0 ? availCents : 0;
  if (amount === 0) return { applied: 0, due: 0 };
  if (avail >= amount) return { applied: amount, due: 0 };
  const applied = Math.min(avail, Math.max(amount - BESTIE_CREDIT_FLOOR_CENTS, 0));
  return { applied, due: amount - applied };
}

/** What the checkout shows about credit before the host pays, or [] with no credit. */
export function bestieCheckoutCreditLines(availCents, totalCents, fmt) {
  const { applied, due } = bestieCreditSplit(availCents, totalCents);
  if (applied <= 0) return [];
  if (due === 0) {
    return [
      { label: "Studio credit", value: `-${fmt(applied)}` },
      { label: "To pay now", value: fmt(0) },
    ];
  }
  return [
    { label: "Studio credit", value: `-${fmt(applied)}` },
    { label: "To pay now", value: fmt(due) },
  ];
}

/** The checkout button: what will really be charged, or that credit pays it all. */
export function bestieCheckoutButton(availCents, totalCents, fmt) {
  if (!Number.isInteger(totalCents)) return "Pay";
  const { applied, due } = bestieCreditSplit(availCents, totalCents);
  if (applied > 0 && due === 0) return "Book with my studio credit";
  return `Pay ${fmt(due)}`;
}

/** The sentence under "still to pay" when the host has credit, or "". */
export function bestiePayCreditLine(money, fmt) {
  const applied = money?.pay_credit_cents ?? 0;
  const due = money?.pay_due_cents ?? 0;
  if (!(applied > 0)) return "";
  return due === 0
    ? "Your studio credit covers it. Confirm below and there is nothing more to pay."
    : `${fmt(applied)} of your studio credit is used first, which leaves ${fmt(due)} to pay.`;
}

/** The "Pay the difference" button: the amount after credit, or that credit pays it all. */
export function bestiePayButton(money, fmt) {
  const applied = money?.pay_credit_cents ?? 0;
  const due = money?.pay_due_cents ?? 0;
  if (applied > 0 && due === 0) return `Use my studio credit ${fmt(applied)}`;
  if (applied > 0) return `Pay the difference ${fmt(due)}`;
  return `Pay the difference ${fmt(money?.owed_cents ?? 0)}`;
}

/** The heads-up notice on the host's page (9 (e)): its lines, or [] when it does not apply. */
export function bestieHeadsupLines(money) {
  const lines = money?.headsup?.lines;
  return Array.isArray(lines) ? lines.filter((l) => typeof l === "string" && l.trim() !== "") : [];
}

/** The hours the heads-up may be set to, with how each reads (9 (g)). */
export function bestieHourLabel(hour) {
  const h = Number.isInteger(hour) && hour >= 0 && hour <= 23 ? hour : 12;
  if (h === 0) return "12 midnight";
  if (h === 12) return "12 noon";
  return h < 12 ? `${h} AM` : `${h - 12} PM`;
}

/** The heads-up hour from a form value: 0 to 23, else 12 (noon). */
export function bestieHeadsupHour(value) {
  const n = Number(String(value ?? "").trim());
  return String(value ?? "").trim() !== "" && Number.isInteger(n) && n >= 0 && n <= 23 ? n : 12;
}

/** The desk's chip on the host: "Owes ₱430", or "" when nothing is owed. */
export function bestieOwesLabel(owedCents, fmt) {
  return Number.isInteger(owedCents) && owedCents > 0 ? `Owes ${fmt(owedCents)}` : "";
}

/** How the desk may record a collected difference. The database holds the same list. */
export const BESTIE_COLLECT_METHODS = [
  { value: "cash", label: "Cash" },
  { value: "gcash", label: "GCash" },
  { value: "bank_transfer", label: "Bank transfer" },
  { value: "card_terminal", label: "Card terminal" },
  { value: "other", label: "Other" },
];

// ---- Decision 151, build 4: the flyer link and the Sales card ------------------

/** The one tag the flyer QR carries, and the backup cookie that keeps it. */
export const BESTIE_FLYER_TAG = "flyer";
export const BESTIE_TAG_COOKIE = "bestie_from";
export const BESTIE_TAG_COOKIE_DAYS = 30;

/** "flyer" when the value is exactly that, else null. Nothing else is ever kept. */
export function bestieTag(value) {
  const v = Array.isArray(value) ? value[0] : value;
  return v === BESTIE_FLYER_TAG ? BESTIE_FLYER_TAG : null;
}

/** The Bestie Pass page path, with the tag when there is one. */
export function bestiePath(tag) {
  return bestieTag(tag) ? `/bestie?from=${BESTIE_FLYER_TAG}` : "/bestie";
}

/** The full link for the flyer QR on a member site origin. */
export function bestieFlyerLink(origin) {
  return `${String(origin ?? "").replace(/\/+$/, "")}${bestiePath(BESTIE_FLYER_TAG)}`;
}

/** Where the signed-out page's two buttons go: back to this page, tag kept (7 (f)). */
export function bestieAuthLinks(tag) {
  const next = encodeURIComponent(bestiePath(tag));
  return { signup: `/signup?next=${next}`, login: `/login?next=${next}` };
}

/** What a signed-out visitor reads (7 (g)). No prices: those are shown after sign-in. */
export const BESTIE_SIGNED_OUT = {
  title: "Bestie Pass",
  lead: "For students. Book one class together, 2 to 6 of you, and each of you pays less.",
  points: [
    "One of you books and pays for the group, then shares a link so each bestie claims a seat.",
    "Everyone brings a valid student ID. We check it at the front desk.",
    "Create a free account or sign in to see the student prices and pick a class.",
  ],
  signup: "Create an account",
  login: "Sign in",
};

/** What a signed-in person reads when Bestie Pass is not on (7 (h)). */
export const BESTIE_NOT_ON = {
  title: "Bestie Pass is not on right now",
  body: "You can still book any class on the schedule.",
  button: "Book a class",
  href: "/book",
};

/** The Sales card's rows, in order. `fmt` formats cents in the studio's currency. */
export function bestieCardRows(stats, fmt) {
  if (!stats || !stats.shown) return [];
  const people = stats.people ?? 0;
  const returned = stats.returned ?? 0;
  return [
    { label: "Groups sold", value: String(stats.groups ?? 0) },
    { label: "Students", value: String(stats.students ?? 0) },
    { label: "Income", value: fmt(stats.income_cents ?? 0) },
    // Build 6 (9 (p)): credit spent is its own line, never income.
    { label: "Credit used", value: fmt(stats.credit_used_cents ?? 0) },
    { label: "Credit given back", value: fmt(stats.credit_cents ?? 0) },
    { label: "Owed, not yet collected", value: fmt(stats.owed_cents ?? 0) },
    { label: "Returned within 60 days", value: `${returned} of ${people}` },
    { label: "Groups from the flyer", value: String(stats.flyer_groups ?? 0) },
    { label: "Sign-ups from the flyer", value: String(stats.flyer_signups ?? 0) },
    { label: "Groups cancelled", value: String(stats.cancelled ?? 0) },
  ];
}

/**
 * Decision 151, build 5 (8 (f)): "Top schools" on the Sales card. Up to 5, in
 * the order the database gives (most students first, then by name). Anything
 * that is not a named school with a count above zero is dropped.
 */
export function bestieTopSchools(list) {
  if (!Array.isArray(list)) return [];
  return list
    .filter((r) => r && typeof r.school === "string" && r.school.trim() !== "" && Number(r.students) > 0)
    .slice(0, 5)
    .map((r) => ({ school: r.school.trim(), students: Number(r.students) }));
}
