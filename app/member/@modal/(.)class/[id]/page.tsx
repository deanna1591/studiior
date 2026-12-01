import OpenClassSheet from "@/components/member/open-class-sheet";

/**
 * A class tapped from inside the app, shown as a bottom sheet rather than a new
 * page. This route INTERCEPTS `/class/[id]` — the (.) means "same segment
 * level" — so the tap changes the URL while the page behind it stays put. A
 * refresh or a shared link does not match the interceptor and falls through to
 * the full page.
 *
 * Decision 126: it reads nothing on the server. The sheet is drawn by the
 * member layout's ClassSheetHost the moment the card is tapped, from the list's
 * own data, and fills in from ONE call (member_class_sheet) made from the
 * browser. Same ClassDetailBody, same props builder (lib/class-sheet-data.ts),
 * as the full page.
 */
export default function ClassSheet({ params }: { params: { id: string } }) {
  return <OpenClassSheet id={params.id} />;
}
