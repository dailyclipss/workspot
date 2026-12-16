import {
  JobNotEligibleError,
  LISTING_STANDARD,
  PRODUCTS,
  SandboxLimitError,
  type Services,
  type Transaction,
} from "../iap-verify/handler.ts";
import type { GooglePurchase } from "./google.ts";

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(status: number, body: object): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
const error = (status: number, code: string) => json(status, { error: code });

type StorageServices = Pick<
  Services,
  "authenticate" | "findOwner" | "claim" | "countAvailable" | "claimProduct"
>;

export interface GoogleServices {
  lookupPurchase(
    productId: string,
    purchaseToken: string,
  ): Promise<GooglePurchase | null>;
}

/**
 * POST {productId, purchaseToken, jobId?}. Same ledger, grants and limits as
 * the Apple function; the Google orderId is the ledger transaction id.
 */
export async function handleGoogleRequest(
  request: Request,
  services: (StorageServices & GoogleServices) | null,
): Promise<Response> {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") return error(405, "method_not_allowed");
  const token = /^Bearer ([^\s]+)$/i.exec(
    request.headers.get("Authorization") ?? "",
  )?.[1];
  if (!token) return error(401, "unauthorized");
  if (!services) return error(500, "server_configuration_error");

  let user: Awaited<ReturnType<StorageServices["authenticate"]>>;
  try {
    user = await services.authenticate(token);
  } catch {
    return error(502, "auth_unavailable");
  }
  if (!user) return error(401, "unauthorized");
  if (user.isAnonymous) return error(403, "anonymous_not_allowed");

  let body: Record<string, unknown>;
  try {
    body = await request.json();
  } catch {
    return error(400, "invalid_request");
  }
  const productId = body?.productId;
  const purchaseToken = body?.purchaseToken;
  if (
    typeof productId !== "string" || !Object.hasOwn(PRODUCTS, productId)
  ) return error(400, "invalid_product_id");
  if (
    typeof purchaseToken !== "string" || purchaseToken.length < 10 ||
    purchaseToken.length > 2000
  ) return error(400, "invalid_purchase_token");
  const rawJobId = body?.jobId;
  if (
    rawJobId !== undefined && rawJobId !== null &&
    (typeof rawJobId !== "string" || !UUID_PATTERN.test(rawJobId))
  ) return error(400, "invalid_job_id");
  const jobId = typeof rawJobId === "string" ? rawJobId : null;

  let purchase: GooglePurchase | null;
  try {
    purchase = await services.lookupPurchase(productId, purchaseToken);
  } catch {
    console.error("IAP Google lookup failed");
    return error(502, "google_unavailable");
  }
  if (!purchase) return error(404, "transaction_not_found");
  if (purchase.purchaseState === 2) return error(409, "purchase_pending");
  if (purchase.purchaseState !== 0 || !purchase.orderId) {
    return error(403, "invalid_purchase");
  }
  if (
    typeof purchase.obfuscatedExternalAccountId !== "string" ||
    purchase.obfuscatedExternalAccountId.toLowerCase() !==
      user.id.toLowerCase()
  ) {
    // Same ownership semantics as Apple: a token bound to another account
    // is never granted to this one.
    try {
      const owner = await services.findOwner(purchase.orderId);
      if (owner && owner.userId?.toLowerCase() !== user.id.toLowerCase()) {
        return error(409, "transaction_already_claimed");
      }
    } catch {
      return error(500, "entitlement_error");
    }
    return error(403, "transaction_account_mismatch");
  }

  const product = PRODUCTS[productId];
  const environment = purchase.purchaseType === 0 ? "Sandbox" : "Production";
  const transaction: Transaction = {
    transactionId: purchase.orderId,
    originalTransactionId: purchase.orderId,
    productId,
    environment,
  };

  try {
    if (productId !== LISTING_STANDARD) {
      const grant = product.grant;
      if (grant.kind === "vip" && !jobId) return error(400, "job_id_required");
      if (!services.claimProduct) {
        return error(500, "server_configuration_error");
      }
      const result = await services.claimProduct(
        user.id,
        transaction,
        environment,
        grant,
        grant.kind === "vip" ? jobId : null,
      );
      if (result === "other") return error(409, "transaction_already_claimed");
      return json(200, {
        ok: true,
        kind: grant.kind,
        already_processed: result === "same",
      });
    }
    const result = await services.claim(user.id, transaction, environment);
    if (result === "other") return error(409, "transaction_already_claimed");
    return json(200, {
      ok: true,
      credits_available: await services.countAvailable(user.id),
      already_processed: result === "same",
    });
  } catch (failure) {
    if (failure instanceof SandboxLimitError) {
      return error(429, "sandbox_limit_reached");
    }
    if (failure instanceof JobNotEligibleError) {
      return error(403, "job_not_eligible");
    }
    console.error("IAP Google grant failed");
    return error(500, "entitlement_error");
  }
}
