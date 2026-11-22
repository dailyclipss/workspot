import { strict as assert } from "node:assert";
import { listingPrice, validatedListingPrice } from "./listing_prices.ts";

Deno.test("listing prices are fixed on the server", () => {
  assert.equal(listingPrice("standard_listing"), 10);
  assert.equal(listingPrice("premium_listing"), 20);
});

Deno.test("unknown, inherited and malformed package IDs receive HTTP 400", async () => {
  for (const id of ["other", "", "__proto__", "constructor", null, 10, {}]) {
    assert.equal(listingPrice(id), undefined);
    const result = validatedListingPrice(id, {});
    assert.ok(result instanceof Response);
    assert.equal(result.status, 400);
    assert.deepEqual(await result.json(), { error: "unknown package_id" });
  }
});
