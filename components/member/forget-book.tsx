"use client";

import { useEffect } from "react";
import { forgetBook } from "@/lib/book-store";

/** Decision 126 (b): on the sign-in page nobody is signed in, so no cached Book list stays. */
export default function ForgetBook() {
  useEffect(() => { forgetBook(); }, []);
  return null;
}
