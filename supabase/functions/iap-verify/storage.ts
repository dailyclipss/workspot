import type { SupabaseClient } from "@supabase/supabase-js";
import type { AppleEnvironment, Transaction } from "./handler.ts";

export function createStorageServices(client: SupabaseClient) {
  async function findOwner(transactionId: string): Promise<string | null> {
    const { data, error } = await client.from("listing_entitlements")
      .select("user_id")
      .eq("apple_transaction_id", transactionId)
      .maybeSingle();
    if (error) throw new Error("Credit lookup failed");
    return data?.user_id ?? null;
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
      const { error } = await client.from("listing_entitlements").insert({
        user_id: userId,
        source: "apple_iap",
        product_id: transaction.productId,
        apple_transaction_id: transaction.transactionId,
        apple_original_transaction_id: transaction.originalTransactionId ??
          null,
        environment,
        status: "available",
      });
      if (!error) return "new" as const;
      if (error.code !== "23505") throw new Error("Credit insert failed");
      if (!transaction.transactionId) throw new Error("Missing transaction ID");
      const owner = await findOwner(transaction.transactionId);
      if (!owner) throw new Error("Credit lookup failed");
      return owner.toLowerCase() === userId.toLowerCase()
        ? "same" as const
        : "other" as const;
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
