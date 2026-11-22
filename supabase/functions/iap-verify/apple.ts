import { Buffer } from "node:buffer";
import {
  APIException,
  AppStoreServerAPIClient,
  Environment,
  SignedDataVerifier,
} from "@apple/app-store-server-library";
import { APPLE_ROOT_CA_G3_BASE64 } from "./apple_root.ts";
import type { AppleEnvironment, Config, Transaction } from "./handler.ts";

export function createAppleServices(config: Config) {
  const root = Buffer.from(APPLE_ROOT_CA_G3_BASE64, "base64");
  const clients = {
    Production: new AppStoreServerAPIClient(
      config.privateKey,
      config.keyId,
      config.issuerId,
      config.bundleId,
      Environment.PRODUCTION,
    ),
    Sandbox: new AppStoreServerAPIClient(
      config.privateKey,
      config.keyId,
      config.issuerId,
      config.bundleId,
      Environment.SANDBOX,
    ),
  };
  const verifiers = {
    Production: new SignedDataVerifier(
      [root],
      config.onlineChecks,
      Environment.PRODUCTION,
      config.bundleId,
      config.appId,
    ),
    Sandbox: new SignedDataVerifier(
      [root],
      config.onlineChecks,
      Environment.SANDBOX,
      config.bundleId,
    ),
  };

  return {
    async lookup(
      transactionId: string,
      environment: AppleEnvironment,
    ): Promise<string | null> {
      try {
        const response = await clients[environment].getTransactionInfo(
          transactionId,
        );
        if (
          typeof response.signedTransactionInfo !== "string" ||
          !response.signedTransactionInfo
        ) {
          throw new Error("Missing signed transaction");
        }
        return response.signedTransactionInfo;
      } catch (error) {
        if (
          error instanceof APIException && error.httpStatusCode === 404 &&
          error.apiError === 4040010
        ) {
          return null;
        }
        throw error;
      }
    },
    verify(
      signed: string,
      environment: AppleEnvironment,
    ): Promise<Transaction> {
      return verifiers[environment].verifyAndDecodeTransaction(signed);
    },
  };
}
