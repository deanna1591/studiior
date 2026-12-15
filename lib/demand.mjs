// Decision 137: the words, tints and strip lines of the Demand layer on the
// staff Schedule. Pure, so node can test them (test/demand.test.mjs). The rules
// themselves live in SQL (demand_rollup_run); this only says them in words.

export const DOW = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
export const DOW_LONG = ["", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];

export const RULES = ["make_core", "promote", "flex_it", "consolidate"];
export const RULE_LABEL = {
  make_core: "Make core",
  promote: "Promote",
  flex_it: "Flex it",
  consolidate: "Consolidate",
};

/**
 * Decision 147: the core and flex suggestions now come from the class plan on
 * the Growth page, so only Promote is still badged here. Every slot stays, with
 * the same actions by hand.
 */
export function promoteOnly(layer) {
  return {
    ...layer,
    slots: (layer.slots ?? []).map((s) => (s.rule && s.rule !== "promote" ? { ...s, rule: null } : s)),
    actions: (layer.actions ?? []).filter((a) => a.rule === "promote"),
  };
}

/** "7 AM" / "07:00" for a local start hour. */
export function hourLabel(hr, format = "12h") {
  const h = Number(hr);
  if (format === "24h") return `${String(h).padStart(2, "0")}:00`;
  const suffix = h < 12 ? "AM" : "PM";
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12} ${suffix}`;
}

/** "Mon 7 AM Reformer". */
export function slotLabel(slot, format = "12h") {
  return `${DOW[slot.dow] ?? ""} ${hourLabel(slot.hr, format)} ${slot.type_name ?? ""}`.trim();
}

/** The tint of a slot by its average booked over the last 4 weeks with data. */
export function tintLevel(avg) {
  if (avg === null || avg === undefined || Number.isNaN(Number(avg))) return "none";
  const a = Number(avg);
  if (a <= 0) return "empty";
  if (a < 2) return "low";
  if (a < 3) return "mid";
  if (a < 6) return "fills";
  return "high";
}

export const TINT_LABEL = {
  none: "No weeks yet",
  empty: "Nobody booked",
  low: "Under 2 a class",
  mid: "2 to 3 a class",
  fills: "3 to 6 a class",
  high: "6 or more a class",
};

function plural(n, one, many) {
  return `${n} ${n === 1 ? one : many}`;
}

/**
 * The recommendation in plain words. `money` formats cents in the studio's
 * currency; `format` is the studio's clock.
 */
export function ruleSentence(rule, ev, { money = (c) => String(c), format = "12h" } = {}) {
  const e = ev ?? {};
  const n = Number(e.n_weeks ?? 0);
  switch (rule) {
    case "make_core":
      return `Reached 3 or more in ${e.flex3} of the last ${plural(n, "week", "weeks")} as flex. Make it core so it always runs.`;
    case "promote": {
      const parts = [];
      const by = e.wanted_by ?? {};
      if (by.waitlist) parts.push(`${by.waitlist} joined the waitlist`);
      if (by.checkout) parts.push(`${by.checkout} left a checkout`);
      if (by.open) parts.push(`${by.open} opened the class and did not book`);
      if (by.refused) parts.push(`${by.refused} tapped Book and could not`);
      const how = parts.length ? ` (${parts.join(", ")})` : "";
      return `${plural(Number(e.wanted ?? 0), "member", "members")} wanted this class and did not get in${how}, and ${plural(Number(e.free_seats ?? 0), "seat is", "seats are")} free next time. Send a push.`;
    }
    case "flex_it": {
      const fee = e.holding_week_cents ? ` the ${money(e.holding_week_cents)}` : " the";
      return `Paid${fee} holding fee with nobody booked in ${e.core_empty_paid} of the last ${plural(n, "week", "weeks")}. Switch it to flex, so it runs only when it fills.`;
    }
    case "consolidate": {
      let s = `Nobody booked in the last ${plural(n, "week", "weeks")}.`;
      if (e.merge_into) {
        s += ` ${hourLabel(e.merge_into.hr, format)} next door averages ${e.merge_into.avg_booked}; fold it into that hour, or hide this slot.`;
      } else {
        s += " Hide this slot.";
      }
      // Decision 147 (b): Hide never saves a holding fee, so it never says so.
      if (e.holding_week_cents) s += ` Hiding does not save the ${money(e.holding_week_cents)} holding fee; switching it to flex does.`;
      return s;
    }
    default:
      return "";
  }
}

/** The bite-size strip, last complete week. */
export function stripItems(strip, { signalsReady = false, money = (c) => String(c), format = "12h" } = {}) {
  const s = strip ?? {};
  const items = [];
  const b = Number(s.bookings ?? 0);
  const prev = Number(s.bookings_prev ?? 0);
  let change = null;
  if (s.has_prev && !s.prev_is_launch) {
    const d = b - prev;
    change = d === 0 ? "same as the week before" : `${d > 0 ? "+" : "−"}${Math.abs(d)} on the week before`;
  } else if (s.has_prev && s.prev_is_launch) {
    change = "the week before was launch week";
  }
  items.push({ key: "bookings", label: "Bookings", value: String(b), sub: change });
  const wanted = Number(s.wanted ?? 0) + (signalsReady ? Number(s.wanted_signals ?? 0) : 0);
  items.push({
    key: "wanted", label: "Wanted but could not book", value: String(wanted),
    sub: signalsReady ? "waitlist, checkouts, page opens and refused taps"
                      : "waitlist and checkouts; page opens and refused taps not yet recorded",
  });
  items.push({ key: "flex_lost_1", label: "Flex lost with 1 booked", value: String(Number(s.flex_lost_1 ?? 0)), sub: null });
  items.push({
    key: "holding", label: "Holding fees on empty cores", value: money(Number(s.holding_cents ?? 0)),
    sub: Number(s.holding_classes ?? 0) ? plural(Number(s.holding_classes), "class", "classes") : null,
  });
  items.push({
    key: "ran", label: "Classes ran", value: `${Number(s.ran ?? 0)} of ${Number(s.scheduled ?? 0)}`, sub: null,
  });
  items.push({
    key: "busiest", label: "Busiest window",
    value: s.busiest ? `${DOW[s.busiest.dow]} ${hourLabel(s.busiest.hr, format)}` : "None yet",
    sub: s.busiest ? plural(Number(s.busiest.booked), "booking", "bookings") : null,
  });
  return items;
}

export const ACTION_LABEL = {
  make_core: "Made core",
  switch_flex: "Switched to flex",
  hide: "Hid the slot",
  unhide: "Unhid the slot",
  push: "Sent a push",
};

/** "Made core: 6 booked in the 4 weeks before, 11 in the 4 weeks after." */
export function outcomeLine(o) {
  const what = o?.count ? appliedPhrase(o.action, o.count, o.first, o.last) : (ACTION_LABEL[o?.action] ?? "Acted");
  if (!o?.ready) return `${what}. The outcome shows four weeks after.`;
  const before = Number(o.before ?? 0);
  const after = Number(o.after ?? 0);
  return `${what}: ${plural(before, "booking", "bookings")} in the 4 weeks before, ${after} in the 4 weeks after.`;
}

/** The one-tap actions offered for a rule, first one the recommended. */
export function actionsFor(rule, nextTier) {
  switch (rule) {
    case "make_core": return ["make_core"];
    case "promote": return ["push"];
    case "flex_it": return ["switch_flex"];
    case "consolidate": return nextTier === "core" ? ["hide", "switch_flex"] : ["hide"];
    default: return nextTier === "flex" ? ["make_core", "hide"] : nextTier === "core" ? ["switch_flex", "hide"] : ["hide"];
  }
}

/** The push prefill for Promote: a title and body the owner edits before sending. */
export function pushPrefill(slot, { format = "12h", freeSeats = null } = {}) {
  const when = `${DOW_LONG[slot.dow] ?? ""} ${hourLabel(slot.hr, format)}`.trim();
  const title = `${slot.type_name ?? "Class"} ${when}`.slice(0, 50);
  const seats = freeSeats && freeSeats > 0 ? `${plural(freeSeats, "spot is", "spots are")} open` : "Spots are open";
  const body = `${seats} in ${slot.type_name ?? "class"} this ${when}. Tap to book yours.`.slice(0, 150);
  return { title, body, link: "book" };
}

// --- Decision 137 (a): done once a week --------------------------------------------

/** "7 Dec" in the studio's timezone, the way the Demand layer writes dates. */
export function shortDate(at, tz = "UTC") {
  return new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: tz }).format(new Date(at));
}

/** The pressed button: "Done 7 Dec". */
export function doneLabel(at, tz = "UTC") {
  return `Done ${shortDate(at, tz)}`;
}

/** The closing line of This week's actions: "3 done this week", or null for none. */
export function doneSummary(n) {
  const k = Number(n) || 0;
  return k > 0 ? `${k} done this week` : null;
}

/** One expanded done line: "Sat 2 PM Reformer Flow: Made core, 7 Dec, Olive". */
export function doneLine(d, { format = "12h", tz = "UTC" } = {}) {
  const what = d?.count ? appliedPhrase(d.action, d.count, d.first, d.last) : (ACTION_LABEL[d?.action] ?? "Acted");
  const who = d?.who ? `, ${d.who}` : "";
  return `${slotLabel(d.slot, format)}: ${what}, ${shortDate(d.at, tz)}${who}`;
}

/** The actions already done on a slot this week (done_all, else the one done). */
export function doneActions(slot) {
  if (Array.isArray(slot?.done_all) && slot.done_all.length) return slot.done_all;
  return slot?.done ? [slot.done] : [];
}

/**
 * Part 5: what a series-scope tier change touches, said on the sheet when the
 * series also runs on another weekday. Null for a one-weekday series.
 */
export function seriesScopeNote(slot, seriesDays, format = "12h") {
  const others = (Array.isArray(seriesDays) ? seriesDays : []).filter((d) => Number(d) !== Number(slot.dow));
  if (!others.length) return null;
  const names = others.map((d) => DOW_LONG[d] ?? "").filter(Boolean);
  const list = names.length > 1 ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}` : names[0];
  const day = DOW_LONG[slot.dow] ?? "";
  return `This series also runs on ${list}. Only its ${day} ${hourLabel(slot.hr, format)} classes change, and ${day}s added to the timetable later take the series' own tier.`;
}

// --- Decision 137 (b): an action shows the classes it will change -------------------

/** 137 (b) 10: the Growth list opens the Demand layer on this slot's sheet. */
export function slotHref(s) {
  return `/schedule?layer=demand&slot=${encodeURIComponent(`${s.dow}-${s.hr}-${s.type_key}`)}`;
}

/** A class already at the action's target: listed greyed, never ticked. */
export function atTarget(c, action) {
  if (!c) return false;
  if (action === "make_core") return c.tier === "core" || c.tier === "always";
  if (action === "switch_flex") return c.tier === "flex";
  if (action === "hide") return !!c.hidden;
  // 137 (c): Unhide greys the classes already visible.
  if (action === "unhide") return !c.hidden;
  return false;
}

/** Already applied by this action this week (137 (a)): greyed too. */
export function appliedThisWeek(c, action, applied) {
  const ids = applied?.[action];
  return Array.isArray(ids) && ids.includes(c.occurrence_id);
}

/** Can this row be ticked at all. */
export function tickable(c, action, applied) {
  return !atTarget(c, action) && !appliedThisWeek(c, action, applied);
}

/** The pre-ticked set: the slot's own weekday-and-hour classes that can change. */
export function initialTicks(classes, action, applied) {
  return (classes ?? []).filter((c) => c.own && tickable(c, action, applied)).map((c) => c.occurrence_id);
}

/**
 * The sheet's three groups: the slot's own classes in the next 8 weeks (main),
 * the slot's own later ones (behind Show more), and the series' other weekdays
 * (Also in this series, collapsed).
 */
export function splitClasses(classes, { today, weeks = 8 } = {}) {
  const own = (classes ?? []).filter((c) => c.own);
  const also = (classes ?? []).filter((c) => !c.own);
  const limit = today ? addDays(today, weeks * 7) : null;
  const main = limit ? own.filter((c) => String(c.date) < limit) : own;
  const more = limit ? own.filter((c) => String(c.date) >= limit) : [];
  return { main, more, also };
}

function addDays(iso, n) {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** "12 more classes on Fri", "5 more classes on Mon and Fri", "1 more class on Fri". */
export function alsoLabel(also) {
  const list = also ?? [];
  if (!list.length) return null;
  const days = Array.from(new Set(list.map((c) => Number(c.dow)))).sort((a, b) => a - b).map((d) => DOW[d]);
  const dayList = days.length > 1 ? `${days.slice(0, -1).join(", ")} and ${days[days.length - 1]}` : days[0];
  return `${plural(list.length, "more class", "more classes")} on ${dayList}`;
}

/** The button: "Make core for 3 classes", "Switch 1 to flex", "Hide 2 classes". */
export function actionButtonLabel(action, n) {
  const k = Number(n) || 0;
  if (action === "make_core") return `Make core for ${plural(k, "class", "classes")}`;
  if (action === "switch_flex") return `Switch ${k} to flex`;
  if (action === "hide") return `Hide ${plural(k, "class", "classes")}`;
  if (action === "unhide") return `Unhide ${plural(k, "class", "classes")}`;
  return "Send a push";
}

/** Under the list on a series that runs on other weekdays. */
export const SERIES_NOTE =
  "New classes in this series keep the series' current setting. Change it in Series if you want every future class to follow.";

/** The one-weekday tick. */
export function seriesTickLabel(seriesFrom, tz = "UTC") {
  return `Also set the series from ${shortDate(`${seriesFrom}T12:00:00Z`, "UTC")} so future classes follow`;
}

/** The 21 (h) line for a class past its cut-off and under the minimum. */
export function lateFlexLine(booked, money = (c) => `₱${c / 100}`) {
  return `This class has ${Number(booked) || 0} booked and its cut-off has passed. Switching to Flex cancels it now and pays the coach ${money(0)}.`;
}

/** "Made core for 4 classes (12 Dec to 2 Jan)"; without a count, the 137 (a) words. */
export function appliedPhrase(action, count, first, last) {
  const base = ACTION_LABEL[action] ?? "Acted";
  const k = Number(count) || 0;
  if (!k) return base;
  const what = action === "make_core" ? `Made core for ${plural(k, "class", "classes")}`
    : action === "switch_flex" ? `Switched ${k} to flex`
    : action === "hide" ? `Hid ${plural(k, "class", "classes")}`
    : action === "unhide" ? `Unhid ${plural(k, "class", "classes")}` : base;
  const d = (x) => shortDate(`${x}T12:00:00Z`, "UTC");
  const range = first && last ? (first === last ? ` (${d(first)})` : ` (${d(first)} to ${d(last)})`) : "";
  return `${what}${range}`;
}

// --- Decision 137 (c): a hidden slot stays reachable, and can be unhidden ------------

/** "Hidden until 1 Feb": the slot's last hidden class, or null when none is hidden. */
export function hiddenUntilLine(next, tz = "UTC") {
  if (!next?.hidden || !next?.hidden_until) return null;
  return `Hidden until ${shortDate(next.hidden_until, tz)}`;
}

/** Unhide is offered whenever the slot has a hidden class in its list. */
export function withUnhide(actions, classes) {
  const list = Array.isArray(actions) ? actions.filter((a) => a !== "unhide") : [];
  return (classes ?? []).some((c) => c.hidden) ? [...list, "unhide"] : list;
}

/**
 * Audit wording fixes, 7 Dec (7): the word for a class's tier. The "always" tier
 * is "always runs"; with guarantees off every non-flex class resolves to it, so
 * "core" is never shown there.
 */
export function tierWord(tier, guaranteesOn) {
  if (tier === "flex") return "flex";
  if (tier === "always" || !guaranteesOn) return "always runs";
  return "core";
}

/** "Ada has 6 always-run classes the week of the next class." (guarantees off) */
export function alwaysRunLine(coach, n) {
  return `${coach} has ${n} always-run ${n === 1 ? "class" : "classes"} the week of the next class.`;
}
