// Decision 35 FIX C — the member "How you pay" copy, driven by whether the
// studio has a live online payment provider (the SAME flag the Buy pages use to
// decide whether online checkout is offered). Pure, node-tested.
// Audit wording fixes, 7 Dec (10): the desk sentence only when the member can
// pay at the desk (never when the studio's desk payment is staff only).
export function howYouPayCopy({ providerConnected = false, studioName = "the studio", deskPayAvailable = true } = {}) {
  if (providerConnected) {
    return {
      title: `Paying ${studioName}`,
      body: "Pay in the app with GCash, Maya or a card. Plans and drop-ins you buy here are confirmed straight away."
        + (deskPayAvailable ? " You can also pay at the desk." : ""),
    };
  }
  return {
    title: `Paying ${studioName}`,
    body: `${studioName} takes payment at the desk: cash, bank transfer, or a card in person. Book your class or reserve your plan in the app, then settle up when you come in.`,
  };
}
