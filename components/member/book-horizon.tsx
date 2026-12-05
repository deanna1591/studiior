/**
 * Decision 25: the published-horizon banner on Book. Its words are worked out
 * on the server (never reformatted on the phone); Decision 126 (b) keeps them
 * with the cached list, so the cached paint draws the same banner.
 */
export type HorizonText = { publishedThrough: string | null; nextUnpublished: string | null } | null;

export default function BookHorizon({ text }: { text: HorizonText }) {
  if (!text) return null;
  return (
    <p className="m-meta mb-3 rounded-xl bg-accent-chip px-3 py-2 text-ink">
      {text.publishedThrough
        ? <>The timetable is published through{" "}
            {text.publishedThrough}.
            {text.nextUnpublished && <> {text.nextUnpublished} opens for booking when the studio publishes it.</>}</>
        : <>This month&rsquo;s timetable has not been published yet. Classes appear here as soon as the studio publishes it.</>}
    </p>
  );
}
