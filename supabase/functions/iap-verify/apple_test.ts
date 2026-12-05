import { Buffer } from "node:buffer";
import { createHash, X509Certificate } from "node:crypto";
import { verifyAppleJws } from "./apple.ts";
import { createAppleServices } from "./apple.ts";
import { APPLE_ROOT_CA_G3_BASE64 } from "./apple_root.ts";

Deno.test("embedded Apple G3 root is authentic and usable by the real verifier", async () => {
  const root = Buffer.from(APPLE_ROOT_CA_G3_BASE64, "base64");
  const fingerprint = createHash("sha256").update(root).digest("hex");
  if (
    fingerprint !==
      "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179"
  ) {
    throw new Error("Unexpected root certificate fingerprint");
  }
  const certificate = new X509Certificate(root);
  if (!certificate.verify(certificate.publicKey)) {
    throw new Error("Invalid root signature");
  }
  let rejected = false;
  try {
    await verifyAppleJws("not.a.valid.jws", root, {
      environment: "Production",
      bundleId: "az.workspot.app",
      appId: 6825255578,
    });
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("Malformed JWS was accepted");
});

Deno.test("Apple adapter falls back only for Apple's transaction-not-found error", async () => {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pem = btoa(String.fromCharCode(...pkcs8));
  const adapter = createAppleServices({
    keyId: "KEYID",
    issuerId: "issuer",
    privateKey: pem,
    bundleId: "az.workspot.app",
    appId: 6825255578,
    supabaseUrl: "https://example.invalid",
    serviceRoleKey: "test",
    onlineChecks: true,
  });
  const original = globalThis.fetch;
  const reply = (status: number, body: unknown) => () =>
    Promise.resolve(new Response(JSON.stringify(body), { status }));
  try {
    globalThis.fetch = reply(404, { errorCode: 4040010 });
    if (await adapter.lookup("123", "Production") !== null) {
      throw new Error("Not-found not recognized");
    }
    for (
      const [status, code] of [[404, 4040000], [500, 4040010], [401, 4010001]]
    ) {
      globalThis.fetch = reply(status, { errorCode: code });
      let rejected = false;
      try {
        await adapter.lookup("123", "Production");
      } catch {
        rejected = true;
      }
      if (!rejected) throw new Error("Unexpected fallback for Apple error");
    }
    globalThis.fetch = reply(200, {});
    let rejected = false;
    try {
      await adapter.lookup("123", "Production");
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error("Missing signed data was accepted");
    globalThis.fetch = reply(200, { signedTransactionInfo: "jws" });
    if (await adapter.lookup("123", "Sandbox") !== "jws") {
      throw new Error("Signed transaction not returned");
    }
  } finally {
    globalThis.fetch = original;
  }
});
