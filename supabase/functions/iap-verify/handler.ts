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

// Secrets pasted into a dashboard often lose their line breaks or gain
// literal "\\n" sequences; rebuild a canonical PEM from the base64 body.
export function normalizePem(raw: string): string {
  const body = raw
    .replace(/\\n/g, "\n")
    .replace(/-----[A-Z ]+-----/g, "")
    .replace(/[^A-Za-z0-9+/=]/g, "");
  if (!body) return raw;
  const lines = body.match(/.{1,64}/g) ?? [];
  return `-----BEGIN PRIVATE KEY-----\n${lines.join("\n")}\n-----END PRIVATE KEY-----\n`;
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
    keyId: keyId.trim(),
    issuerId: issuerId.trim(),
    privateKey: normalizePem(privateKey),
    bundleId,
    appId: Number(rawAppId),
    supabaseUrl,
    serviceRoleKey,
    onlineChecks: get("APPLE_ONLINE_CHECKS") !== "false",
  };
}

export class SandboxLimitError extends Error {}
export class JobNotEligibleError extends Error {}

export type ProductGrant =
  | { kind: "credits"; credits: number }
  | { kind: "vip"; days: number }
  | { kind: "no_ads" };

export interface Product {
  type: "Consumable" | "Non-Consumable";
  grant: ProductGrant;
}

const APP = "az.workspot.app.";
export const LISTING_STANDARD = APP + "listing_standard";

/** Server-side source of truth: what each Apple product grants. */
export const PRODUCTS: Record<string, Product> = {
  [LISTING_STANDARD]: {
    type: "Consumable",
    grant: { kind: "credits", credits: 1 },
  },
  [APP + "listing_pack_3"]: {
    type: "Consumable",
    grant: { kind: "credits", credits: 3 },
  },
  [APP + "listing_pack_10"]: {
    type: "Consumable",
    grant: { kind: "credits", credits: 10 },
  },
  [APP + "vip_30d"]: { type: "Consumable", grant: { kind: "vip", days: 30 } },
  [APP + "remove_ads"]: { type: "Non-Consumable", grant: { kind: "no_ads" } },
};

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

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
  /** Grants a catalog product other than the single listing credit. */
  claimProduct?(
    userId: string,
    transaction: Transaction,
    environment: AppleEnvironment,
    grant: ProductGrant,
    jobId: string | null,
  ): Promise<"new" | "same" | "other">;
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
  const rawJobId = (body as { jobId?: unknown }).jobId;
  if (
    rawJobId !== undefined && rawJobId !== null &&
    (typeof rawJobId !== "string" || !UUID_PATTERN.test(rawJobId))
  ) return error(400, "invalid_job_id");
  const jobId = typeof rawJobId === "string" ? rawJobId : null;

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
  } catch (cause) {
    console.error(
      "IAP Apple signed transaction verification failed",
      (cause as Error)?.message?.slice(0, 120),
    );
    return error(502, "invalid_apple_response");
  }
  if (transaction.transactionId !== transactionId) {
    return error(502, "invalid_apple_response");
  }
  const product = typeof transaction.productId === "string" &&
      Object.hasOwn(PRODUCTS, transaction.productId)
    ? PRODUCTS[transaction.productId]
    : undefined;
  if (
    transaction.bundleId !== config.bundleId ||
    !product || transaction.type !== product.type ||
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

  if (transaction.productId !== LISTING_STANDARD) {
    const grant = product!.grant;
    if (grant.kind === "vip" && !jobId) return error(400, "job_id_required");
    if (!services.claimProduct) return error(500, "server_configuration_error");
    try {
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
    } catch (failure) {
      if (failure instanceof SandboxLimitError) {
        return error(429, "sandbox_limit_reached");
      }
      if (failure instanceof JobNotEligibleError) {
        return error(403, "job_not_eligible");
      }
      console.error("IAP product grant failed");
      return error(500, "entitlement_error");
    }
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
