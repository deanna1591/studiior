"use client";

import { useEffect } from "react";
import { isSigningFor, takeSigning } from "@/lib/waiver-return";

/** On the signed card: go back, when the signature was given just now (Decision 144 (2)). */
export default function WaiverReturn({ nextPath }: { nextPath: string }) {
  useEffect(() => {
    if (!isSigningFor(nextPath)) return;
    const t = setTimeout(() => { takeSigning(); window.location.assign(nextPath); }, 700);
    return () => clearTimeout(t);
  }, [nextPath]);
  return null;
}
