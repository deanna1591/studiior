import CachedBook from "@/components/member/cached-book";

/**
 * Decision 126 (b): a tap on Book paints the list this phone last showed at
 * once; the page replaces it when the fresh list arrives.
 */
export default function Loading() {
  return <CachedBook />;
}
