import { Buffer } from "node:buffer";
import { createHash, X509Certificate } from "node:crypto";
import {
  APIException,
  AppStoreServerAPIClient,
  Environment,
  SignedDataVerifier,
} from "@apple/app-store-server-library";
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
  const verifier = new SignedDataVerifier(
    [root],
    true,
    Environment.PRODUCTION,
    "az.workspot.app",
    6825255578,
  );
  let rejected = false;
  try {
    await verifier.verifyAndDecodeTransaction("not.a.valid.jws");
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("Malformed JWS was accepted");
});

Deno.test("Apple adapter falls back only for Apple's transaction-not-found error", async () => {
  const original = AppStoreServerAPIClient.prototype.getTransactionInfo;
  const adapter = createAppleServices({
    keyId: "test",
    issuerId: "test",
    privateKey: "test",
    bundleId: "az.workspot.app",
    appId: 6825255578,
    supabaseUrl: "https://example.invalid",
    serviceRoleKey: "test",
  });
  try {
    AppStoreServerAPIClient.prototype.getTransactionInfo = () =>
      Promise.reject(new APIException(404, 4040010));
    if (await adapter.lookup("123", "Production") !== null) {
      throw new Error("Not-found not recognized");
    }
    for (
      const failure of [
        new APIException(404, 4040000),
        new APIException(500, 4040010),
      ]
    ) {
      AppStoreServerAPIClient.prototype.getTransactionInfo = () =>
        Promise.reject(failure);
      let rejected = false;
      try {
        await adapter.lookup("123", "Production");
      } catch {
        rejected = true;
      }
      if (!rejected) throw new Error("Unexpected fallback for Apple error");
    }
    AppStoreServerAPIClient.prototype.getTransactionInfo = () =>
      Promise.resolve({});
    let rejected = false;
    try {
      await adapter.lookup("123", "Production");
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error("Missing signed data was accepted");
  } finally {
    AppStoreServerAPIClient.prototype.getTransactionInfo = original;
  }
});
