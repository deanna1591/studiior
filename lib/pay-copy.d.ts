/** Decision 35 FIX C — the "How you pay" card copy, online vs desk. */
export function howYouPayCopy(input?: { providerConnected?: boolean; studioName?: string; deskPayAvailable?: boolean }): {
  title: string;
  body: string;
};
