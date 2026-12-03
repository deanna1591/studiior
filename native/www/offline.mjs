// Decision 127 part 5: the offline page. Shows the public timetable the
// launcher last saved (no personal data), labelled with when it was saved, and
// a Try again button. It goes back to the member app on its own once the phone
// is online again.

import { resolveDeepLink } from "./shell.mjs";

const cfg = window.STUDIIOR;
const studio = { slug: cfg.slug };

function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

function readSaved() {
  try {
    const v = JSON.parse(localStorage.getItem(cfg.scheduleKey) || "null");
    return v && v.data && Array.isArray(v.data.classes) ? v : null;
  } catch (e) {
    return null;
  }
}

function clock(hhmm, format) {
  if (format !== "12h") return hhmm;
  const [h, m] = String(hhmm).split(":").map(Number);
  // The member app's own 12-hour face (fmt_clock): "1:00 PM".
  const ap = h >= 12 ? "PM" : "AM";
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12}:${String(m).padStart(2, "0")} ${ap}`;
}

function dayLabel(iso) {
  // date is the studio's own calendar date (YYYY-MM-DD); format it without a zone shift.
  const [y, mo, d] = iso.split("-").map(Number);
  const dt = new Date(Date.UTC(y, mo - 1, d));
  return dt.toLocaleDateString("en-GB", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" });
}

function savedAtLabel(at) {
  const d = new Date(at);
  return d.toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
}

function render() {
  const box = document.getElementById("timetable");
  const saved = readSaved();
  if (!saved) {
    box.innerHTML = "";
    return;
  }
  const now = Date.now();
  const fmt = saved.data.studio && saved.data.studio.time_format;
  const upcoming = saved.data.classes.filter((c) => Date.parse(c.starts_at) > now);
  document.getElementById("lead").textContent =
    `This is the timetable as of ${savedAtLabel(saved.at)}. Booking opens again when you're connected.`;
  if (upcoming.length === 0) {
    box.innerHTML = '<p class="empty">No upcoming classes in the copy we saved.</p>';
    return;
  }
  const byDay = new Map();
  for (const c of upcoming) {
    if (!byDay.has(c.date)) byDay.set(c.date, []);
    byDay.get(c.date).push(c);
  }
  let html = "";
  for (const [date, list] of byDay) {
    html += `<h2>${esc(dayLabel(date))}</h2><ul>`;
    for (const c of list) {
      const coach = c.instructor_first_name ? ` with ${esc(c.instructor_first_name)}` : "";
      const left = c.full ? "Full" : c.spaces_left != null ? `${esc(c.spaces_left)} left` : "";
      html +=
        `<li><span class="t">${esc(clock(c.time, fmt))}</span>` +
        `<span class="n">${esc(c.class_name)}${coach}</span>` +
        `<span class="s">${left}</span></li>`;
    }
    html += "</ul>";
  }
  box.innerHTML = html;
}

function retry() {
  window.location.replace("index.html");
}

document.getElementById("retry").addEventListener("click", retry);
window.addEventListener("online", retry);

// A link tapped while this page is showing (an email link, the payment return).
const app = window.Capacitor && window.Capacitor.Plugins && window.Capacitor.Plugins.App;
if (app) {
  try {
    app.addListener("appUrlOpen", (e) => {
      const to = resolveDeepLink(e && e.url, studio);
      if (to) window.location.replace(to);
    });
  } catch (e) { /* ignore */ }
}

render();
