// Step 44: Decision 136, a location has an address.
// Runs with zero deps:  node --test test/location-address.test.mjs
//
//  - the address line (street, landmark if any, city) matches the SQL helper;
//  - the panel's save keeps line1, landmark and city and every other key
//    (postal_code included);
//  - the directions link from coordinates, from the address, and none, with the
//    same strings test/location_address_test.sql expects from SQL;
//  - the wiring: the panel, the action, the composer preview, the migration.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { addressLine, mergeAddress, directionsUrl, encodeComponent } from "../lib/location-address.mjs";

const FULL = { line1: "12 Acacia St", landmark: "2nd floor, beside the pharmacy", city: "Las Piñas",
               line2: "Unit 4", postal_code: "1740", country: "PH" };

test("136: the address line is street, landmark if any, city", () => {
  assert.equal(addressLine(FULL), "12 Acacia St, 2nd floor, beside the pharmacy, Las Piñas");
  assert.equal(addressLine({ line1: "12 Acacia St", city: "Las Piñas" }), "12 Acacia St, Las Piñas");
  assert.equal(addressLine({ line1: "  ", landmark: "", city: " " }), "");
  assert.equal(addressLine(null), "");
  assert.equal(addressLine(undefined), "");
});

test("136: saving merges the three keys and keeps the rest", () => {
  const old = { line1: "Old St", postal_code: "1740", country: "PH" };
  assert.deepEqual(mergeAddress(old, { line1: " 12 Acacia St ", landmark: "", city: "Las Piñas" }),
    { line1: "12 Acacia St", postal_code: "1740", country: "PH", city: "Las Piñas" });
  assert.deepEqual(mergeAddress({ landmark: "x" }, { line1: "", landmark: "", city: "" }), null);
  assert.deepEqual(mergeAddress(null, { line1: "A", landmark: "B", city: "C" }), { line1: "A", landmark: "B", city: "C" });
  // The panel reads postal_code (the old postcode key is gone from the panel).
  assert.ok(!readFileSync("app/staff/settings/location-panel.tsx", "utf8").includes("postcode"));
});

test("136: the directions link, as SQL builds it", () => {
  const base = "https://www.google.com/maps/search/?api=1&query=";
  assert.equal(directionsUrl({ address: FULL }),
    base + "12%20Acacia%20St%2C%202nd%20floor%2C%20beside%20the%20pharmacy%2C%20Las%20Pi%C3%B1as");
  assert.equal(directionsUrl({ latitude: 14.4405176879716, longitude: 120.999832973604, address: FULL }),
    base + "14.4405176879716%2C120.999832973604");
  assert.equal(directionsUrl({ latitude: 14.5, longitude: 121 }), base + "14.5%2C121");
  assert.equal(directionsUrl({ address: { line1: "7 Mango Ave", city: "Taguig" } }), base + "7%20Mango%20Ave%2C%20Taguig");
  assert.equal(directionsUrl({ latitude: null, longitude: null, address: null }), null);
  assert.equal(directionsUrl(null), null);
  assert.equal(encodeComponent("it's (A)!*"), "it%27s%20%28A%29%21%2A");
});

test("136: wiring", () => {
  const panel = readFileSync("app/staff/settings/location-panel.tsx", "utf8");
  for (const s of ["saveLocationAddress", 'name="line1"', 'name="landmark"', 'name="city"', "Landmark (optional)",
                   "2nd floor, beside the pharmacy"]) assert.ok(panel.includes(s), s);
  // The Address block sits above the map fields.
  assert.ok(panel.indexOf("<AddressForm") < panel.indexOf('name="latitude"'));
  const actions = readFileSync("app/staff/settings/actions.ts", "utf8");
  assert.match(actions, /export async function saveLocationAddress/);
  assert.match(actions, /Nothing was saved\. Owners and managers only\./);
  assert.ok(readFileSync("app/staff/email-image-actions.ts", "utf8").includes("addressLine("));
  const mig = readFileSync("supabase/migrations/20260834110000_decision136_location_address.sql", "utf8");
  for (const s of ["location_address_line", "location_directions_url", "{directions_link}", "{directions_url}",
                   "'landmark'", "anchor missing or not unique", "reformcollective"]) assert.ok(mig.includes(s), s);
  // {where_line} is still the room: the migration never redefines it.
  assert.ok(!/'where_line',\s*location_address_line/.test(mig));
});
