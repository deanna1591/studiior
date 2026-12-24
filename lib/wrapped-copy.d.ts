export const WRAPPED_COPY: {
  intro: { eyebrow: string; ribbonTop: string; ribbonBottom: string; hey: string; full: string; short: string };
  classes: { eyebrow: string; tag: string; topLead: string; topTail: string; noTop: string };
  minutes: { lead: string; label: string[]; line: string };
  first: { eyebrow: string; withCoach: string; dayOne: string; dayOneLine: string; founding: string };
  favourite: { eyebrow: string; line: string; typeLines: Record<string, string> };
  burn: { eyebrow: string; tag: string; perClass: string };
  coaches: { one: string; many: string; classOne: string; classMany: string };
  topCoach: { eyebrow: string; together: string; coach: string };
  persona: {
    eyebrow: string; regular: string; day: string; time: string;
    personas: Record<string, { emoji: string; line: string }>; fallbackEmoji: string;
  };
  streak: { watermark: string; tag: string; alive: string; best: string };
  thanks: { lead: string; body: string; signoff: string; from: string };
  outro: { lead: string; line: string; last: string };
  summary: {
    eyebrow: string; classes: string; minutes: string; favourite: string; flames: string; streak: string;
    week: string; weeks: string; coach: string; dayOne: string; book: string; replay: string;
  };
  short: {
    coachEyebrow: string; minutes: string; flames: string; flamesOne: string; line: string;
    closeLead: string[]; book: string; replay: string;
  };
  spot: {
    eyebrow: string; lead: string; classLine: string; classLineNoCoach: string; spotsOne: string; spots: string;
    exact: string; nearest: string; book: string;
  };
  goal: { eyebrow: string; lead: string; option: string; total: string; fit: string; button: string; buttonList: string };
  offer: {
    label: string; off: string; and: string; endsIn: string; ended: string; claim: string; plans: string;
    startLead: string; startLine: string; renewLead: string; renewLine: string;
  };
  bookEnd: { eyebrow: string; lead: string[]; line: string; friend: string; book: string };
  home: { title: string; bannerOpen: string; cardBody: string; cardButton: string };
  share: {
    button: string; now: string; making: string; ready: string; send: string; save: string; close: string;
    saved: string; hold: string; failed: string; alt: string; bookAt: string; link: string;
    shortClass: string; shortFirst: string; shortCoach: string;
  };
  coach: {
    intro: { eyebrow: string; ribbonTop: string; ribbonBottom: string; hey: string; line: string };
    classes: { eyebrow: string; tag: string; tagOne: string; coverOne: string; covers: string };
    members: { eyebrow: string; tag: string; tagOne: string; line: string; lineOne: string };
    minutes: { lead: string; label: string[]; line: string };
    first: { eyebrow: string; line: string; sub: string };
    signature: { eyebrow: string; line: string; lineOne: string };
    flames: { eyebrow: string; tag: string; perPerson: string };
    biggest: { eyebrow: string; line: string; filled: string };
    regulars: { lead: string; classes: string; note: string };
    firstTimers: { eyebrow: string; line: string[]; lineOne: string[]; returned: string; bought: string };
    persona: { eyebrow: string; regular: string; day: string; time: string };
    streak: { watermark: string; tag: string; line: string };
    thanks: { lead: string; body: string; signoff: string; from: string };
    next: { eyebrow: string; lead: string; booked: string; open: string; line: string; button: string };
    goal: {
      eyebrow: string; lead: string; fullHouses: string; firstTimers: string; classes: string;
      fullHousesLine: string; firstTimersLine: string; classesLine: string; note: string;
      button: string; saving: string; saved: string; failed: string; less: string; more: string; preview: string;
    };
    outro: { lead: string; coach: string; line: string };
    summary: {
      eyebrow: string; classes: string; classesOne: string; members: string; membersOne: string; minutes: string;
      flames: string; signature: string; firstTimers: string; firstTimersOne: string; book: string; replay: string;
    };
    share: { bookAt: string };
    home: { bannerOpen: string };
  };
  login: { line: string };
  chrome: { close: string; previous: string; next: string; previewNote: string };
};
export type WrappedCopy = typeof WRAPPED_COPY;
export function fill(line: string, tokens?: Record<string, string | number | null | undefined>): string;
