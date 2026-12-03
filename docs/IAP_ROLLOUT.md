# Apple IAP rollout checklist

1. Apply `supabase/migrations/20261122010000_iap_ledger.sql` (stop any older verifier first).
2. Set function secrets: APPLE_IAP_KEY_ID, APPLE_IAP_ISSUER_ID, APPLE_IAP_PRIVATE_KEY, APPLE_BUNDLE_ID, APPLE_APP_ID.
3. Deploy `iap-verify`.
4. App Store Connect: consumable `az.workspot.app.listing_standard`, price, localization, review screenshot; Paid Apps agreement active.
5. `flutter pub get && flutter analyze && flutter test`.
6. Sandbox test on a real iPhone (TestFlight), then set `kIapListingsRollout = true` and wire the purchase button to `IapService.instance.buyListingCredit(userId)`.
7. Later: App Store Server Notifications V2 (refunds), Android billing.
