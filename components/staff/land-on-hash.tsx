"use client";

import { useEffect } from "react";

/**
 * Decision 149 (b): a link such as /retention#growth lands on its section and
 * stays there while the slower parts above it load in. It lets go as soon as
 * the person scrolls, taps or types, and after 10 seconds.
 */
export default function LandOnHash() {
  useEffect(() => {
    const el = window.location.hash ? document.getElementById(window.location.hash.slice(1)) : null;
    if (!el) return;
    const go = () => el.scrollIntoView();
    const seen = new ResizeObserver(go);
    const hands = ["wheel", "touchstart", "pointerdown", "keydown"];
    const stop = () => { seen.disconnect(); clearTimeout(t); hands.forEach((h) => window.removeEventListener(h, stop)); };
    const t = setTimeout(stop, 10_000);
    go();
    seen.observe(document.body);
    hands.forEach((h) => window.addEventListener(h, stop, { passive: true }));
    return stop;
  }, []);
  return null;
}
