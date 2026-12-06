// Decision 136: a location has an address.
//
// locations.address is jsonb. The studio enters three keys, line1 (street),
// landmark (optional, "2nd floor, beside the pharmacy") and city; any other key
// already in the jsonb (postal_code, country) is kept as it is. The SQL helper
// location_address_line() joins the same three keys the same way, and
// location_directions_url() builds the same link, so the panel and the emails
// agree. test/location-address.test.mjs pins both.

/** The three keys the panel edits, in print order. */
export const ADDRESS_KEYS = ["line1", "landmark", "city"];

const clean = (v) => (typeof v === "string" ? v.trim() : "");

/**
 * Street, landmark if any, city, joined with ", ". Empty string when none.
 * @param {Record<string, unknown> | null | undefined} addr
 */
export function addressLine(addr) {
  const a = addr && typeof addr === "object" ? addr : {};
  return ADDRESS_KEYS.map((k) => clean(a[k])).filter(Boolean).join(", ");
}

/**
 * The address to save: the old jsonb with the three keys replaced. A blank
 * field removes its key; every other key stays. Null when nothing is left.
 * @param {Record<string, unknown> | null | undefined} old
 * @param {{line1?: string, landmark?: string, city?: string}} fields
 */
export function mergeAddress(old, fields) {
  const next = { ...(old && typeof old === "object" ? old : {}) };
  for (const k of ADDRESS_KEYS) {
    const v = clean(fields?.[k]);
    if (v) next[k] = v;
    else delete next[k];
  }
  return Object.keys(next).length ? next : null;
}

/** encodeURIComponent, also escaping !'()*, as the SQL url_component_encode does. */
export function encodeComponent(s) {
  return encodeURIComponent(s).replace(/[!'()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase());
}

/**
 * The Google Maps search link: from latitude and longitude when both are set,
 * else from the address line, else null.
 * @param {{latitude?: number|null, longitude?: number|null, address?: unknown}} loc
 */
export function directionsUrl(loc) {
  const lat = loc?.latitude, lng = loc?.longitude;
  const q = lat != null && lng != null
    ? `${lat},${lng}`
    : addressLine(/** @type {Record<string, unknown>} */ (loc?.address));
  return q ? `https://www.google.com/maps/search/?api=1&query=${encodeComponent(q)}` : null;
}
