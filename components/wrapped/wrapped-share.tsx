"use client";

import { useCallback, useEffect, useRef, useState, type RefObject } from "react";
import type { WrappedCopy } from "@/lib/wrapped-copy";
import { pickWrappedShareMode, shadowAsFilter } from "@/lib/wrapped-share";
import { isNativeShell } from "@/lib/native-shell";

/**
 * Decision 152, build 5 — the share sheet.
 *
 * The player has already drawn the slide to share in a frame of its own
 * (ShareFrame, 432 by 768, off screen). This turns that frame into a 1080 by
 * 1920 PNG and hands it to the phone:
 *   - where the phone can share a file, the system share sheet opens with the
 *     image attached, straight away; if the phone refuses because the tap is
 *     too old, the Share button here is one more tap;
 *   - where it cannot, the image is downloaded and the member is told to add
 *     it to their story;
 *   - inside the store app's own browser view, where neither works today, the
 *     image is shown to press and hold.
 * The image is always shown here first, so it can be checked (the staff
 * preview uses this same sheet).
 */

const W = 1080, H = 1920;

/** A picture as a data: link, so the image is made without a second download. */
async function inlineImages(node: HTMLElement) {
  const imgs = Array.from(node.querySelectorAll("img"));
  await Promise.all(imgs.map(async (img) => {
    const src = img.getAttribute("src") ?? "";
    if (!src || src.startsWith("data:")) return;
    try {
      const r = await fetch(src, { mode: "cors" });
      if (!r.ok) return;
      const blob = await r.blob();
      const data = await new Promise<string>((ok, no) => {
        const fr = new FileReader();
        fr.onload = () => ok(String(fr.result)); fr.onerror = () => no(fr.error);
        fr.readAsDataURL(blob);
      });
      img.src = data;
      await img.decode().catch(() => undefined);
    } catch { /* the picture stays as it is; the image is still made */ }
  }));
}

const frames = (n: number) => new Promise<void>((ok) => {
  const step = (k: number) => (k <= 0 ? ok() : requestAnimationFrame(() => step(k - 1)));
  step(n);
});

async function makeImage(node: HTMLElement): Promise<Blob> {
  if (document.fonts?.ready) await document.fonts.ready;
  await inlineImages(node);
  await frames(2);
  const { toBlob } = await import("html-to-image");
  const opts = {
    width: node.offsetWidth, height: node.offsetHeight, canvasWidth: W, canvasHeight: H, pixelRatio: 1,
    style: { margin: "0" },
  };
  // Safari draws pictures and fonts late the first time: the first pass warms
  // them and the next one is kept.
  const webkit = /AppleWebKit/.test(navigator.userAgent) && !/Chrome|Chromium|Android/.test(navigator.userAgent);
  // Safari also draws every box shadow in the wrong place in such an image, so
  // there each one becomes the same shadow as a filter, and is put back after.
  const undo = webkit ? shadowsAsFilters(node) : () => undefined;
  let blob: Blob | null = null;
  try {
    for (let pass = 0; pass < (webkit ? 3 : 1); pass += 1) blob = await toBlob(node, opts);
  } finally { undo(); }
  if (!blob) throw new Error("no image");
  return blob;
}

function shadowsAsFilters(root: HTMLElement): () => void {
  const undo: Array<[HTMLElement, string, string]> = [];
  for (const el of [root, ...Array.from(root.querySelectorAll<HTMLElement>("*"))]) {
    if (!(el instanceof HTMLElement)) continue;
    const cs = getComputedStyle(el);
    if (!cs.boxShadow || cs.boxShadow === "none") continue;
    const drop = shadowAsFilter(cs.boxShadow);
    const own = cs.filter && cs.filter !== "none" ? `${cs.filter} ` : "";
    undo.push([el, el.style.boxShadow, el.style.filter]);
    el.style.boxShadow = "none";
    if (drop) el.style.filter = own + drop;
  }
  return () => { for (const [el, shadow, filter] of undo) { el.style.boxShadow = shadow; el.style.filter = filter; } };
}

function download(blob: Blob, fileName: string) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url; a.download = fileName;
  document.body.appendChild(a); a.click(); a.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 1500);
}

export default function WrappedShareSheet({ frameRef, labels, fileName, onClose }: {
  frameRef: RefObject<HTMLDivElement>;
  labels: WrappedCopy["share"];
  fileName: string;
  onClose: () => void;
}) {
  const [phase, setPhase] = useState<"making" | "ready" | "failed">("making");
  const [url, setUrl] = useState<string | null>(null);
  const [mode, setMode] = useState<"share" | "download" | "show">("download");
  const [note, setNote] = useState<string | null>(null);
  const file = useRef<File | null>(null);
  const blobRef = useRef<Blob | null>(null);

  /** Open the phone's share sheet. True when it took the image. */
  const send = useCallback(async (): Promise<"shared" | "cancelled" | "refused"> => {
    if (!file.current) return "refused";
    try {
      await navigator.share({ files: [file.current] });
      return "shared";
    } catch (e) {
      return (e as { name?: string } | null)?.name === "AbortError" ? "cancelled" : "refused";
    }
  }, []);

  useEffect(() => {
    let live = true, made: string | null = null;
    (async () => {
      try {
        const node = frameRef.current;
        if (!node) throw new Error("no frame");
        const blob = await makeImage(node);
        if (!live) return;
        blobRef.current = blob;
        file.current = new File([blob], fileName, { type: "image/png" });
        made = URL.createObjectURL(blob);
        const how = pickWrappedShareMode({ nav: navigator, file: file.current, native: isNativeShell(window) });
        setUrl(made); setMode(how); setPhase("ready");
        if (how === "share") {
          const r = await send();
          if (!live) return;
          if (r === "shared") onClose();
          // cancelled or refused: the image and the Share button stay
        } else if (how === "download") {
          download(blob, fileName);
          setNote(labels.saved);
        } else {
          setNote(labels.hold);
        }
      } catch {
        if (live) setPhase("failed");
      }
    })();
    return () => { live = false; if (made) URL.revokeObjectURL(made); };
    // Made once for the slide the sheet was opened on.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const again = async () => {
    const r = await send();
    if (r === "shared") onClose();
    else if (r === "refused" && blobRef.current) { download(blobRef.current, fileName); setNote(labels.saved); }
  };
  const save = () => {
    if (!blobRef.current) return;
    download(blobRef.current, fileName);
    setNote(labels.saved);
  };
  const stop = (e: { stopPropagation: () => void }) => e.stopPropagation();

  return (
    <div className="wr-sheet" role="dialog" aria-modal="true" aria-label={labels.button} data-testid="wrapped-share-sheet"
         data-phase={phase} data-mode={mode} onPointerDown={stop} onClick={stop}>
      <p className="wr-sheet-say" role="status">
        {phase === "making" ? labels.making : phase === "failed" ? labels.failed : note ?? labels.ready}
      </p>
      {url && (
        // eslint-disable-next-line @next/next/no-img-element
        <img className="wr-sheet-img" src={url} alt={labels.alt} data-testid="wrapped-share-image" />
      )}
      {phase === "making" && <i className="wr-sheet-wait" aria-hidden />}
      <div className="wr-sheet-btns">
        {phase === "ready" && mode === "share" && (
          <button type="button" className="wr-cta" style={{ background: "var(--wr-pk)", color: "#fff" }}
                  onClick={again} data-testid="wrapped-share-send">{labels.send}</button>
        )}
        {phase === "ready" && mode !== "show" && (
          <button type="button" className="wr-cta" style={{ background: "#fff", color: "var(--wr-pl)" }}
                  onClick={save} data-testid="wrapped-share-save">{labels.save}</button>
        )}
        <button type="button" className="wr-cta" style={{ background: "transparent", color: "#fff", borderColor: "#fff", boxShadow: "none" }}
                onClick={onClose} data-testid="wrapped-share-close">{labels.close}</button>
      </div>
    </div>
  );
}
