const LISTING_PACKAGES: Readonly<Record<string, number>> = {
  standard_listing: 10,
  premium_listing: 20,
};

export function listingPrice(packageId: unknown): number | undefined {
  if (typeof packageId !== 'string' || !Object.hasOwn(LISTING_PACKAGES, packageId)) {
    return undefined;
  }
  return LISTING_PACKAGES[packageId];
}

export function validatedListingPrice(packageId: unknown, corsHeaders: Record<string, string>): number | Response {
  const amount = listingPrice(packageId);
  if (amount === undefined) {
    return new Response(JSON.stringify({ error: 'unknown package_id' }), {
      status: 400,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
  return amount;
}
