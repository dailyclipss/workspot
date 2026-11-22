# Apple listing credit verification

`iap-verify` accepts `POST {"transactionId":"..."}` with an authenticated
Supabase bearer token. Only non-anonymous users may claim a verified consumable
transaction for `az.workspot.app.listing_standard`. The signed transaction ID
must match the requested ID. Production is queried first; only Apple's
`4040010` transaction-not-found response causes a sandbox retry. Duplicate
requests use the transaction ID's database uniqueness constraint and never
grant a second credit.

Configure these environment variables as function secrets, not in source:

- `APPLE_IAP_KEY_ID`
- `APPLE_IAP_ISSUER_ID`
- `APPLE_IAP_PRIVATE_KEY` (complete `.p8` PEM contents)
- `APPLE_BUNDLE_ID` (the registered app bundle identifier)
- `APPLE_APP_ID` (the numeric App Store app ID)
- `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` (Supabase Edge runtime secrets)

Missing settings fail closed. Keep gateway JWT verification enabled; the
function also resolves the supplied token through Supabase Auth. The auth user
response must contain a boolean `is_anonymous`. The private key must be a
valid Apple in-app purchase API signing key, and the product and its price must
be configured in App Store Connect.

The pinned Apple server library verifies the JWS certificate chain, signature,
Apple certificate extensions, bundle and environment. Online certificate
revocation checks are enabled and must be reachable from the Edge runtime;
verification fails closed if they fail. `apple_root.ts` embeds the DER bytes of
[Apple Root CA - G3](https://www.apple.com/certificateauthority/AppleRootCA-G3.cer)
as base64, from [Apple's public PKI](https://www.apple.com/certificateauthority/).
Its SHA-256 fingerprint is
`63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179`.

When Apple supplies `appAccountToken`, it must match the Supabase user UUID,
case-insensitively. If it is absent, the first account to submit the transaction
can claim it; a warning is logged. This does not establish purchase ownership.
The entitlement schema cascades on account deletion, so an unbound transaction
could also be claimed again after its owning account is deleted. Address both
risks before relying on this flow for production.

Sandbox transactions currently create spendable credits in the same table as
production transactions, as required for App Review and TestFlight. Establish
an appropriate isolation or eligibility policy before production use.

Refunds and later revocations are not handled here. A future App Store Server
Notifications V2 endpoint must verify signed notifications, deduplicate events,
retain revocation records even if a notification arrives before a claim, and
revoke unused credits. Reconciliation of already-consumed credits and published
listings requires an explicit refund policy; verification and event handling
must remain safe under retries and out-of-order delivery.

Offline tests from this directory (after dependencies are cached):

```sh
deno test --node-modules-dir=none --frozen --cached-only --deny-net
```
