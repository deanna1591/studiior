"use client";

import { useEffect } from "react";
import { sendDemandSignal } from "@/lib/demand-beacon";

/**
 * Decision 137: records that the member opened this class, AFTER the sheet has
 * rendered (an effect runs after paint). Renders nothing.
 */
export default function DemandOpenBeacon({ occurrenceId }: { occurrenceId: string }) {
  useEffect(() => {
    sendDemandSignal("open", occurrenceId);
  }, [occurrenceId]);
  return null;
}
