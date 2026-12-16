// Google Play Developer API access for one-time product verification.
// Signs the service-account JWT with WebCrypto (same approach as Apple).

function b64url(data: Uint8Array | string): string {
  const bytes = typeof data === "string"
    ? new TextEncoder().encode(data)
    : data;
  let bin = "";
  for (const byte of bytes) bin += String.fromCharCode(byte);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export interface GoogleConfig {
  packageName: string;
  clientEmail: string;
  privateKey: string; // PKCS#8 PEM from the service-account JSON
  supabaseUrl: string;
  serviceRoleKey: string;
}

export function readGoogleConfig(
  get: (name: string) => string | undefined,
): GoogleConfig | null {
  const packageName = get("GOOGLE_PLAY_PACKAGE_NAME");
  const raw = get("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON");
  const supabaseUrl = get("SUPABASE_URL");
  const serviceRoleKey = get("SUPABASE_SERVICE_ROLE_KEY");
  if (!packageName?.trim() || !raw?.trim() || !supabaseUrl || !serviceRoleKey) {
    return null;
  }
  try {
    const json = JSON.parse(raw);
    if (!json.client_email || !json.private_key) return null;
    return {
      packageName: packageName.trim(),
      clientEmail: json.client_email,
      privateKey: String(json.private_key).replace(/\\n/g, "\n"),
      supabaseUrl,
      serviceRoleKey,
    };
  } catch {
    return null;
  }
}

async function accessToken(config: GoogleConfig): Promise<string> {
  const der = Uint8Array.from(
    atob(config.privateKey.replace(/-----[A-Z ]+-----|\s/g, "")),
    (c) => c.charCodeAt(0),
  );
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const now = Math.floor(Date.now() / 1000);
  const input = `${b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }))}.${
    b64url(JSON.stringify({
      iss: config.clientEmail,
      scope: "https://www.googleapis.com/auth/androidpublisher",
      aud: "https://oauth2.googleapis.com/token",
      iat: now,
      exp: now + 3000,
    }))
  }`;
  const sig = new Uint8Array(
    await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      key,
      new TextEncoder().encode(input),
    ),
  );
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${input}.${b64url(sig)}`,
    }),
  });
  if (!response.ok) throw new Error(`google_token_${response.status}`);
  return (await response.json()).access_token as string;
}

export interface GooglePurchase {
  orderId?: string;
  purchaseState?: number; // 0 purchased, 1 canceled, 2 pending
  consumptionState?: number; // 0 yet to be consumed
  acknowledgementState?: number; // 0 not acknowledged
  purchaseType?: number; // 0 = test purchase (license tester)
  obfuscatedExternalAccountId?: string;
}

export function createGoogleServices(config: GoogleConfig) {
  return {
    /** Returns null when Google says the token does not exist (400/404/410). */
    async lookupPurchase(
      productId: string,
      purchaseToken: string,
    ): Promise<GooglePurchase | null> {
      const token = await accessToken(config);
      const url =
        `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${
          encodeURIComponent(config.packageName)
        }/purchases/products/${encodeURIComponent(productId)}/tokens/${
          encodeURIComponent(purchaseToken)
        }`;
      const response = await fetch(url, {
        headers: { Authorization: `Bearer ${token}` },
      });
      if (response.status === 400 || response.status === 404 ||
        response.status === 410) {
        return null;
      }
      if (!response.ok) throw new Error(`google_lookup_${response.status}`);
      return await response.json() as GooglePurchase;
    },
  };
}
