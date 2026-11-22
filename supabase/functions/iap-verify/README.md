# Apple listing credit verification

`iap-verify` accepts `POST {"transactionId":"..."}` with an authenticated
Supabase bearer token. Only non-anonymous users may claim a verified consumable
transaction for `az.workspot.app.listing_standard`. The signed transaction ID
must match the requested ID. Production is queried first; only Apple's
`4040010` transaction-not-found response causes a sandbox retry. Duplicate
requests use the transaction ledger's uniqueness constraint and never grant a
second credit. The service-only `claim_iap_credit` RPC writes the ledger and
credit atomically. The ledger retains transaction IDs when an account is
deleted, so they cannot be reclaimed.

The ledger migration backfills existing Apple credits and refuses incomplete or
conflicting transaction metadata. Before applying it, check existing credits
and stop any older verifier that inserts credits directly; deploy this function
only after the migration. Otherwise an old verifier could bypass the ledger
during rollout.

Configure these environment variables as function secrets, not in source:

- `APPLE_IAP_KEY_ID`
- `APPLE_IAP_ISSUER_ID`
- `APPLE_IAP_PRIVATE_KEY` (complete `.p8` PEM contents)
- `APPLE_BUNDLE_ID` (the registered app bundle identifier)
- `APPLE_APP_ID` (the numeric App Store app ID)
- `APPLE_ONLINE_CHECKS` (optional; defaults to enabled, exactly `false` disables)
- `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` (Supabase Edge runtime secrets)

Missing settings fail closed. Keep gateway JWT verification enabled; the
function also resolves the supplied token through Supabase Auth. The auth user
response must contain a boolean `is_anonymous`. The private key must be a
valid Apple in-app purchase API signing key, and the product and its price must
be configured in App Store Connect.

The pinned Apple server library verifies the JWS certificate chain, signature,
Apple certificate extensions, bundle and environment. Online certificate
revocation checks are enabled by default and must be reachable from the Edge
runtime; verification fails closed if they fail. Setting `APPLE_ONLINE_CHECKS`
to exactly `false` disables online revocation checks in both environments; the
certificate chain is still validated against the embedded Apple Root CA G3.
With online checks disabled, the library checks certificate validity at the
transaction's signed date instead of the current time. This weakens revocation
protection and should not be used in production. `apple_root.ts` embeds the DER
bytes of
[Apple Root CA - G3](https://www.apple.com/certificateauthority/AppleRootCA-G3.cer)
as base64, from [Apple's public PKI](https://www.apple.com/certificateauthority/).
Its SHA-256 fingerprint is
`63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179`.

The signed `appAccountToken` is required and must match the authenticated
Supabase user UUID, case-insensitively; an absent token is rejected. Flutter
must pass the account UUID as the StoreKit 2 app account token at purchase.

Sandbox transactions currently create spendable credits in the same table as
production transactions, as required for App Review and TestFlight. Claims are
limited to three distinct sandbox transactions per account, including consumed
or revoked credits; retries of an existing transaction do not count again.
Sandbox claims require the database's normal `read committed` isolation level.
The cap limits but does not eliminate the need for an isolation or eligibility
policy before production use.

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
