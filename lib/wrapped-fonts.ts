import { Instrument_Sans, Instrument_Serif } from "next/font/google";
import { GeistMono } from "geist/font/mono";

/**
 * Decision 152 (11): the Wrapped fonts, all under the SIL Open Font Licence.
 * Instrument Sans and Instrument Serif are fetched at build time and served by
 * the app itself; Geist Mono ships in the `geist` package. They load only on
 * the Wrapped routes that import this file, so no other screen pays for them.
 *
 * LT Superior Serif is NOT here and is never committed: it is the studio's own
 * upload (a later build). Until a studio has one, headings fall back to
 * Instrument Serif (components/wrapped/wrapped.css).
 */
const sans = Instrument_Sans({
  subsets: ["latin"], weight: ["500", "600", "700"], style: ["normal", "italic"],
  variable: "--font-wr-sans", display: "swap",
});
const serif = Instrument_Serif({
  subsets: ["latin"], weight: "400", style: ["normal", "italic"],
  variable: "--font-wr-serif", display: "swap",
});

/** Put this on an element around the player: it defines the three font variables. */
export const wrappedFontClass = `${sans.variable} ${serif.variable} ${GeistMono.variable}`;
