"use client";

import { useEffect } from "react";
import { BESTIE_FLYER_TAG, BESTIE_TAG_COOKIE, BESTIE_TAG_COOKIE_DAYS } from "@/lib/bestie";

/**
 * Decision 151, 7 (f): the backup for the flyer tag. A first-party cookie on the
 * member site holding only the word "flyer", for 30 days, so the tag survives a
 * sign-up finished later. Nothing about the person is in it.
 */
export default function FlyerTag() {
  useEffect(() => {
    const secure = window.location.protocol === "https:" ? "; Secure" : "";
    document.cookie =
      `${BESTIE_TAG_COOKIE}=${BESTIE_FLYER_TAG}; Max-Age=${BESTIE_TAG_COOKIE_DAYS * 86400}; Path=/; SameSite=Lax${secure}`;
  }, []);
  return null;
}
