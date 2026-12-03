import type { SupabaseClient } from "@supabase/supabase-js";
import {
  type AppleEnvironment,
  JobNotEligibleError,
  type ProductGrant,
  SandboxLimitError,
  type Transaction,
} from "./handler.ts";

export function createStorageServices(client: SupabaseClient) {
  async function findOwner(
    transactionId: string,
  ): Promise<{ userId: string | null } | null> {
    const { data, error } = await client.from("iap_transactions")
      .select("user_id")
      .eq("transaction_id", transactionId)
      .maybeSingle();
    if (error) throw new Error("Credit lookup failed");
    return data ? { userId: data.user_id } : null;
  }
  return {
    findOwner,
    async authenticate(token: string) {
      const { data, error } = await client.auth.getUser(token);
      if (error) {
        if (
          error.status === 400 || error.status === 401 || error.status === 403
        ) return null;
        throw new Error("Auth service unavailable");
      }
      if (!data.user) return null;
      if (typeof data.user.is_anonymous !== "boolean") {
        throw new Error("Missing anonymous account status");
      }
      return { id: data.user.id, isAnonymous: data.user.is_anonymous };
    },
    async claim(
      userId: string,
      transaction: Transaction,
      environment: AppleEnvironment,
    ) {
      const { data, error } = await client.rpc("claim_iap_credit", {
        p_user_id: userId,
        p_transaction_id: transaction.transactionId,
        p_original_transaction_id: transaction.originalTransactionId ?? null,
        p_product_id: transaction.productId,
        p_environment: environment,
      });
      if (error) {
        if (
          error.code === "P0001" && error.message === "sandbox_limit_reached"
        ) {
          throw new SandboxLimitError();
        }
        throw new Error("Credit claim failed");
      }
      if (data !== "new" && data !== "same" && data !== "other") {
        throw new Error("Unexpected credit claim result");
      }
      return data;
    },
    async claimProduct(
      userId: string,
      transaction: Transaction,
      environment: AppleEnvironment,
      grant: ProductGrant,
      jobId: string | null,
    ) {
      const { data, error } = await client.rpc("claim_iap_product", {
        p_user_id: userId,
        p_transaction_id: transaction.transactionId,
        p_original_transaction_id: transaction.originalTransactionId ?? null,
        p_product_id: transaction.productId,
        p_environment: environment,
        p_credits: grant.kind === "credits" ? grant.credits : 0,
        p_vip_days: grant.kind === "vip" ? grant.days : 0,
        p_no_ads: grant.kind === "no_ads",
        p_job_id: jobId,
      });
      if (error) {
        if (error.code === "P0001" && error.message === "sandbox_limit_reached") {
          throw new SandboxLimitError();
        }
        if (error.code === "P0001" && error.message === "job_not_eligible") {
          throw new JobNotEligibleError();
        }
        throw new Error("Product claim failed");
      }
      if (data !== "new" && data !== "same" && data !== "other") {
        throw new Error("Unexpected product claim result");
      }
      return data;
    },
    async countAvailable(userId: string) {
      const { count, error } = await client.from("listing_entitlements")
        .select("id", { count: "exact", head: true })
        .eq("user_id", userId)
        .eq("status", "available");
      if (error || count === null) throw new Error("Credit count failed");
      return count;
    },
  };
}
