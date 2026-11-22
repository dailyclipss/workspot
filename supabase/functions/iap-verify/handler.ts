export type AppleEnvironment = "Production" | "Sandbox";

export interface Config {
  keyId: string;
  issuerId: string;
  privateKey: string;
  bundleId: string;
  appId: number;
  supabaseUrl: string;
  serviceRoleKey: string;
  onlineChecks: boolean;
}

export function readConfig(
  get: (name: string) => string | undefined,
): Config | null {
  const keyId = get("APPLE_IAP_KEY_ID");
  const issuerId = get("APPLE_IAP_ISSUER_ID");
  const privateKey = get("APPLE_IAP_PRIVATE_KEY");
  const bundleId = get("APPLE_BUNDLE_ID");
  const rawAppId = get("APPLE_APP_ID");
  const supabaseUrl = get("SUPABASE_URL");
  const serviceRoleKey = get("SUPABASE_SERVICE_ROLE_KEY");
  if (
    !keyId?.trim() || !issuerId?.trim() || !privateKey?.trim() ||
    !bundleId?.trim() || !rawAppId || !/^[0-9]+$/.test(rawAppId) ||
    !Number.isSafeInteger(Number(rawAppId)) || Number(rawAppId) <= 0 ||
    !supabaseUrl?.trim() || !serviceRoleKey?.trim()
  ) return null;
  return {
    keyId,
    issuerId,
    privateKey,
    bundleId,
    appId: Number(rawAppId),
    supabaseUrl,
    serviceRoleKey,
    onlineChecks: get("APPLE_ONLINE_CHECKS") !== "false",
  };
}

export class SandboxLimitError extends Error {}

export interface Transaction {
  transactionId?: string;
  originalTransactionId?: string;
  bundleId?: string;
  productId?: string;
  type?: string;
  revocationDate?: number;
  environment?: string;
  appAccountToken?: string;
}

export interface Services {
  authenticate(
    token: string,
  ): Promise<{ id: string; isAnonymous: boolean } | null>;
  lookup(
    transactionId: string,
    environment: AppleEnvironment,
  ): Promise<string | null>;
  verify(signed: string, environment: AppleEnvironment): Promise<Transaction>;
  findOwner(transactionId: string): Promise<{ userId: string | null } | null>;
  claim(
    userId: string,
    transaction: Transaction,
    environment: AppleEnvironment,
  ): Promise<"new" | "same" | "other">;
  countAvailable(userId: string): Promise<number>;
}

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

function error(status: number, code: string): Response {
  return json(status, { error: code });
}

export async function handleRequest(
  request: Request,
  config: Config | null,
  services: Services | null,
): Promise<Response> {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") return error(405, "method_not_allowed");
  const token = /^Bearer ([^\s]+)$/i.exec(
    request.headers.get("Authorization") ?? "",
  )?.[1];
  if (!token) return error(401, "unauthorized");
  if (!config || !services) return error(500, "server_configuration_error");

  let user: Awaited<ReturnType<Services["authenticate"]>>;
  try {
    user = await services.authenticate(token);
  } catch {
    console.error("IAP authentication service unavailable");
    return error(502, "auth_unavailable");
  }
  if (!user) return error(401, "unauthorized");
  if (user.isAnonymous) return error(403, "anonymous_not_allowed");

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return error(400, "invalid_request");
  }
  if (!body || typeof body !== "object" || !("transactionId" in body)) {
    return error(400, "invalid_transaction_id");
  }
  const transactionId = body.transactionId;
  if (
    typeof transactionId !== "string" ||
    !/^[0-9]{1,64}$/.test(transactionId)
  ) return error(400, "invalid_transaction_id");

  let environment: AppleEnvironment = "Production";
  let signed: string | null;
  try {
    signed = await services.lookup(transactionId, environment);
    if (signed === null) {
      environment = "Sandbox";
      signed = await services.lookup(transactionId, environment);
    }
  } catch {
    console.error("IAP Apple transaction lookup failed");
    return error(502, "apple_unavailable");
  }
  if (signed === null) return error(404, "transaction_not_found");

  let transaction: Transaction;
  try {
    transaction = await services.verify(signed, environment);
  } catch {
    console.error("IAP Apple signed transaction verification failed");
    return error(502, "invalid_apple_response");
  }
  if (transaction.transactionId !== transactionId) {
    return error(502, "invalid_apple_response");
  }
  if (
    transaction.bundleId !== config.bundleId ||
    transaction.productId !== "az.workspot.app.listing_standard" ||
    transaction.type !== "Consumable" ||
    transaction.environment !== environment ||
    transaction.revocationDate !== undefined
  ) return error(403, "invalid_purchase");
  if (
    transaction.appAccountToken === undefined ||
    transaction.appAccountToken === null
  ) {
    return error(403, "account_token_required");
  }
  if (
    typeof transaction.appAccountToken !== "string" ||
    transaction.appAccountToken.toLowerCase() !== user.id.toLowerCase()
  ) {
    try {
      const owner = await services.findOwner(transactionId);
      if (owner && owner.userId?.toLowerCase() !== user.id.toLowerCase()) {
        return error(409, "transaction_already_claimed");
      }
    } catch {
      console.error("IAP entitlement ownership lookup failed");
      return error(500, "entitlement_error");
    }
    return error(403, "transaction_account_mismatch");
  }

  try {
    const result = await services.claim(user.id, transaction, environment);
    if (result === "other") return error(409, "transaction_already_claimed");
    const count = await services.countAvailable(user.id);
    return json(200, {
      ok: true,
      credits_available: count,
      already_processed: result === "same",
    });
  } catch (failure) {
    if (failure instanceof SandboxLimitError) {
      return error(429, "sandbox_limit_reached");
    }
    console.error("IAP entitlement persistence failed");
    return error(500, "entitlement_error");
  }
}
