// Decision 54 and 130 (b): the QR codes on /install, drawn on the server as SVG.
// One set of options for the page QR and the store QRs, so they look the same.
import QRCode from "qrcode";

export const QR_OPTIONS = {
  type: "svg", margin: 1, errorCorrectionLevel: "M",
  color: { dark: "#1A1512", light: "#FFFFFF" },
};

/** An SVG QR code encoding exactly `text`. */
export function qrSvg(text) {
  return QRCode.toString(String(text), QR_OPTIONS);
}

/** One QR per store button, encoding that store link exactly (no redirect, no tracking). */
export async function storeQrs(stores) {
  return Promise.all((stores ?? []).map(async (s) => ({ store: s.store, url: s.url, svg: await qrSvg(s.url) })));
}
