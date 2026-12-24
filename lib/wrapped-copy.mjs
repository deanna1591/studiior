/**
 * Decision 152 — every word a member reads in Wrapped, in ONE place, so build 8
 * can make it editable per studio. Nothing else in the app types Wrapped
 * wording: the slide builder (lib/wrapped-slides.mjs) fills these lines, and the
 * Home banner and What's on card read theirs from here too.
 *
 * Tokens in braces are filled by fill(): {brand} and {season} come from the
 * season's own name ("RPC Wrapped: Season One" gives "RPC" and "Season One"),
 * the rest from the member's figures. No figure is ever typed here.
 *
 * These are Reform Collective's approved words (the sample of 23 Dec 2026).
 */
export const WRAPPED_COPY = {
  intro: {
    eyebrow: "{brand} WRAPPED",
    ribbonTop: "{season} {year}",
    ribbonBottom: "{brand} WRAPPED",
    hey: "Hey",
    full: "You made {brand}'s very first season count.",
    short: "You were part of {brand}'s very first season.",
  },
  classes: {
    eyebrow: "{season} · SINCE {start}",
    tag: "classes completed",
    topLead: "TOP",
    topTail: "of {brand} members",
    noTop: "Every one of them counted.",
  },
  minutes: {
    lead: "That's",
    label: ["minutes on", "the reformer"],
    line: "Every one of them earned.",
  },
  first: {
    eyebrow: "WHERE IT ALL BEGAN",
    withCoach: "{type} · with {coach}",
    dayOne: "DAY ONE",
    dayOneLine: "The {ordinal} person to ever train at {brand}",
    founding: "✦ FOUNDING MEMBER ✦",
  },
  favourite: {
    eyebrow: "YOUR CLASS OF THE SEASON",
    line: "of your {classes} classes were {type}.",
    // Keyed by the class type's short name, lower case. A type with no line
    // here simply shows none.
    typeLines: {
      flow: "Smooth, steady, and stronger than it looks.",
      sculpt: "Slow tempo, heavy springs, zero excuses.",
      burn: "Fast, sweaty, and over before you can quit.",
      power: "The toughest class on the schedule, and you chose it.",
    },
  },
  burn: {
    eyebrow: "TOTAL BURN RATE",
    tag: "flames burned",
    perClass: "per class",
  },
  coaches: {
    one: "Your top coach",
    many: "Your top coaches",
    classOne: "class",
    classMany: "classes",
  },
  topCoach: {
    eyebrow: "YOUR #1 COACH",
    together: "together",
    coach: "Coach {coach}",
  },
  persona: {
    eyebrow: "SO, WHAT'S YOUR {brand} PERSONA?",
    regular: "REGULAR",
    day: "Most active day:",
    time: "Time:",
    personas: {
      "The Early Riser": { emoji: "🌅", line: "First in, first done, before most inboxes are even open." },
      "The Morning Mover": { emoji: "☀️", line: "Coffee, then reformer. Your mornings have a plan." },
      "The Midday Reset": { emoji: "🌤️", line: "You trade the lunch scroll for a reformer. Best break of the day." },
      "The After-Work Stretcher": { emoji: "🌙", line: "You close the laptop and open the springs. Work stays at work." },
    },
    fallbackEmoji: "✦",
  },
  streak: {
    watermark: "WEEK STREAK",
    tag: "weeks in a row",
    alive: "And it is still alive. Keep it going in January.",
    best: "Your best run of the season.",
  },
  thanks: {
    lead: "Before we keep going…",
    body: "Thank you for trusting us with your very first season. {brand} started with a room of 6 reformers and a big dream, and you're part of that story now.",
    signoff: "See you at the reformer! 🎀",
    from: "Deanna, {brand} Studio",
  },
  outro: {
    lead: "Look at you go,",
    line: "Here's to an even stronger {nextYear}.",
    last: "See you in class.",
  },
  summary: {
    eyebrow: "{brand} WRAPPED · {season}",
    classes: "classes",
    minutes: "minutes",
    favourite: "fave class",
    flames: "flames burned",
    streak: "best streak",
    week: "wk",
    weeks: "wks",
    coach: "top coach",
    dayOne: "Day One #{number}",
    book: "Book a class",
    replay: "↺ Replay",
  },
  short: {
    coachEyebrow: "YOUR FIRST COACH",
    minutes: "{minutes} minutes on the reformer",
    flames: "{flames} flames burned",
    flamesOne: "{flames} flame burned",
    line: "The first one is the hardest. You already did it.",
    closeLead: ["Your second class", "is waiting"],
    book: "Book my second class",
    replay: "↺ Replay",
  },
  // The selling slides (build 3). Every number, date, plan name and coach in
  // them comes from the data; only these words are typed.
  spot: {
    eyebrow: "YOUR USUAL SPOT IS OPEN",
    lead: "Save your reformer",
    classLine: "{type} with {coach}",
    classLineNoCoach: "{type}",
    spotsOne: "{spaces} spot left",
    spots: "{spaces} spots left",
    exact: "Your {weekday} {time} is waiting.",
    nearest: "The closest class to your {weekday} {time}.",
    book: "Book this class",
  },
  goal: {
    eyebrow: "YOUR {nextYear} GOAL",
    lead: "What's your goal?",
    option: "{n}× a week",
    total: "classes by your next Wrapped",
    fit: "Best fit:",
    button: "See this plan",
    // Build 6c: when the plan for that goal cannot be bought online.
    buttonList: "See plans",
  },
  offer: {
    label: "WRAPPED ONLY",
    off: "{pct}% off",
    and: "and",
    endsIn: "Ends in",
    ended: "This offer has ended",
    claim: "Claim my {pct}%",
    plans: "See plans",
    startLead: "Start {nextYear} with a pack",
    startLine: "Lock in your classes before the year starts.",
    renewLead: "Your {plan} ends {date}",
    renewLine: "Keep your season going.",
  },
  bookEnd: {
    eyebrow: "YOU HAVE A {plan}",
    lead: ["Book your {month}", "before it fills"],
    line: "Only 6 reformers per class.",
    friend: "Your plan also lets you bring a friend.",
    book: "Book {month}",
  },
  // The one line and the one card on Home (shown only while a season is
  // published and only to an eligible member).
  home: {
    // Build 6c: one sentence for the member banner, the What's on card, the
    // coach banner, the coach notice and both push titles. The database
    // writes it (wrapped_title_run); this is the same sentence for a page
    // that has only the season.
    title: "Your {year} Wrapped with {brand} is here 🎀",
    bannerOpen: "Open",
    cardBody: "Your season in numbers: your classes, your coaches and your Day One number.",
    cardButton: "Open my Wrapped",
  },
  // Sharing (build 5). The image carries the studio's handle from Branding and
  // this "Book at" line. The link is Reform's own (Decision 152, point 9) and
  // sits here with the rest of Reform's wording until build 8 makes it a setting.
  share: {
    button: "Share",
    now: "Share now",
    making: "Making your image…",
    ready: "Your image is ready.",
    send: "Share",
    save: "Save image",
    close: "Close",
    saved: "Image saved. Add it to your story from your photos.",
    hold: "Press and hold the image to save it, then add it to your story.",
    failed: "We could not make the image. Please try again.",
    alt: "Your Wrapped image",
    bookAt: "Book at {link}",
    link: "https://www.reformpilatescollective.com/#book",
    // The short version's own summary card (it has no summary slide).
    shortClass: "class",
    shortFirst: "first class",
    shortCoach: "first coach",
  },
  // The coach version (build 6). Every number, date, class and name in it comes
  // from the coach's own figures; only these words are typed. Nothing here is
  // about pay, and nothing ranks one coach against another.
  coach: {
    intro: {
      eyebrow: "{brand} WRAPPED · COACH EDITION",
      ribbonTop: "{season} {year}",
      ribbonBottom: "COACH WRAPPED",
      hey: "Hey Coach",
      line: "You helped build {brand}'s very first season.",
    },
    classes: {
      eyebrow: "{season} · SINCE {start}",
      tag: "classes taught",
      tagOne: "class taught",
      coverOne: "cover picked up",
      covers: "covers picked up",
    },
    members: {
      eyebrow: "PEOPLE YOU MOVED",
      tag: "members taught",
      tagOne: "member taught",
      line: "{checkins} spots filled on your reformers.",
      lineOne: "{checkins} spot filled on your reformers.",
    },
    minutes: {
      lead: "That's",
      label: ["minutes of", "teaching"],
      line: "Every cue, every count, every \"one more\".",
    },
    first: {
      eyebrow: "YOUR FIRST CLASS AT {brand}",
      line: "{type} · {time}",
      sub: "Where your {brand} story started.",
    },
    signature: {
      eyebrow: "YOUR SIGNATURE CLASS",
      line: "of your {classes} classes were {type}.",
      lineOne: "of your {classes} class was {type}.",
    },
    flames: {
      eyebrow: "FLAMES YOU LIT",
      tag: "flames burned in your classes",
      perPerson: "per person",
    },
    biggest: {
      eyebrow: "YOUR BIGGEST CLASS",
      line: "{type} · {time}",
      filled: "of {capacity} reformers filled",
    },
    regulars: {
      lead: "Your regulars",
      classes: "{n} classes",
      note: "Only you see this slide. Names stay off anything you share.",
    },
    firstTimers: {
      eyebrow: "FIRST-TIMERS YOU WELCOMED",
      line: ["people took their very first", "{brand} class with you."],
      lineOne: ["person took their very first", "{brand} class with you."],
      returned: "came back",
      bought: "bought a pack",
    },
    persona: {
      eyebrow: "YOUR COACH PERSONA",
      regular: "REGULAR",
      day: "Busiest day:",
      time: "Time:",
    },
    streak: {
      watermark: "WEEK STREAK",
      tag: "weeks in a row teaching",
      line: "Your members knew where to find you.",
    },
    thanks: {
      lead: "Before we keep going…",
      body: "Thank you for showing up for every class, the full ones and the quiet ones. {brand}'s first season happened on your cues, and our members came back because of you.",
      signoff: "Thank you, Coach! 🎀",
      from: "Deanna, {brand} Studio",
    },
    next: {
      eyebrow: "YOUR {month} IS OPEN",
      lead: "Fill your first class",
      booked: "{n} booked so far",
      open: "{n} reformers open",
      line: "Share your Wrapped so your people know where to find you.",
      button: "Share my classes",
    },
    goal: {
      eyebrow: "YOUR {nextYear} GOAL",
      lead: "What's your goal?",
      fullHouses: "Full houses",
      firstTimers: "First-timers",
      classes: "Classes",
      fullHousesLine: "full houses in {nextYear}",
      firstTimersLine: "first-timers welcomed in {nextYear}",
      classesLine: "classes taught in {nextYear}",
      note: "We'll count it on your next Wrapped.",
      button: "Set my goal",
      saving: "Saving…",
      saved: "Goal saved",
      failed: "We could not save your goal. Please try again.",
      less: "Lower the target",
      more: "Raise the target",
      preview: "Preview: a coach goes on from here. Nothing is saved, booked or sent.",
    },
    outro: {
      lead: "Look at you go,",
      coach: "Coach {coach}",
      line: "Here's to an even bigger {nextYear}.",
    },
    summary: {
      eyebrow: "{brand} WRAPPED · COACH EDITION",
      classes: "classes taught",
      classesOne: "class taught",
      members: "members taught",
      membersOne: "member taught",
      minutes: "minutes",
      flames: "flames lit",
      signature: "signature class",
      firstTimers: "first-timers welcomed",
      firstTimersOne: "first-timer welcomed",
      book: "Book with Coach {coach}",
      replay: "↺ Replay",
    },
    // The foot of a shared image: the coach's own booking line with the link of point 9.
    share: { bookAt: "Book with Coach {coach} at {link}" },
    home: { bannerOpen: "Open" },
  },
  // Build 6d: the line above the sign-in form when the Wrapped link was tapped signed out.
  login: { line: "Sign in to open your Wrapped" },
  chrome: {
    close: "Close",
    previous: "Previous",
    next: "Next",
    previewNote: "Preview: a member goes on from here. Nothing is booked, bought or started.",
  },
};

/** Fill {tokens} in a line. An unknown token is left out, never shown raw. */
export function fill(line, tokens) {
  return String(line ?? "").replace(/\{(\w+)\}/g, (_, k) => {
    const v = tokens?.[k];
    return v == null ? "" : String(v);
  });
}
