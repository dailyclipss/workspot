import { createClient } from "@supabase/supabase-js";
import { createStorageServices } from "./storage.ts";
import type { Transaction } from "./handler.ts";

Deno.test("Supabase adapter uses unique constraint for concurrent claims and counts available credits", async () => {
  const owners = new Map<string, string>();
  const seen: Array<{ method: string; url: string; body: unknown }> = [];
  const mockFetch: typeof fetch = (input, init) => {
    const url = new URL(String(input));
    const method = init?.method ?? "GET";
    const body = typeof init?.body === "string" ? JSON.parse(init.body) : null;
    seen.push({ method, url: url.pathname, body });
    const headers = { "Content-Type": "application/json" };
    if (url.pathname === "/auth/v1/user") {
      return Promise.resolve(
        new Response(JSON.stringify({ id: "user-a", is_anonymous: false }), {
          headers,
        }),
      );
    }
    if (url.pathname !== "/rest/v1/listing_entitlements") {
      throw new Error("Unexpected request");
    }
    if (method === "POST") {
      if (owners.has(body.apple_transaction_id)) {
        return Promise.resolve(
          new Response(
            JSON.stringify({ code: "23505", message: "duplicate" }),
            { status: 409, headers },
          ),
        );
      }
      owners.set(body.apple_transaction_id, body.user_id);
      return Promise.resolve(new Response(null, { status: 201 }));
    }
    if (method === "HEAD") {
      return Promise.resolve(
        new Response(null, { headers: { "content-range": "0-0/1" } }),
      );
    }
    const id = url.searchParams.get("apple_transaction_id")?.replace(
      /^eq\./,
      "",
    );
    const owner = id ? owners.get(id) : undefined;
    return Promise.resolve(
      new Response(JSON.stringify(owner ? { user_id: owner } : null), {
        headers,
      }),
    );
  };
  const client = createClient("https://example.invalid", "test-service-role", {
    global: { fetch: mockFetch },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const storage = createStorageServices(client);
  const user = await storage.authenticate("valid-token");
  if (user?.id !== "user-a" || user.isAnonymous) {
    throw new Error("Incorrect authenticated user");
  }
  const transaction: Transaction = {
    transactionId: "123",
    originalTransactionId: "122",
    productId: "az.workspot.app.listing_standard",
  };
  const results = await Promise.all([
    storage.claim("user-a", transaction, "Production"),
    storage.claim("user-a", transaction, "Production"),
  ]);
  if (results.sort().join(",") !== "new,same") {
    throw new Error("Duplicate handling failed");
  }
  if (await storage.claim("user-b", transaction, "Production") !== "other") {
    throw new Error("Ownership not protected");
  }
  if (await storage.countAvailable("user-a") !== 1) {
    throw new Error("Incorrect credit count");
  }
  if (owners.size !== 1) throw new Error("Duplicate credit inserted");
  const inserted = seen.find((call) => call.method === "POST")?.body;
  if (
    JSON.stringify(inserted) !== JSON.stringify({
      user_id: "user-a",
      source: "apple_iap",
      product_id: "az.workspot.app.listing_standard",
      apple_transaction_id: "123",
      apple_original_transaction_id: "122",
      environment: "Production",
      status: "available",
    })
  ) throw new Error("Unexpected entitlement fields");
});

Deno.test("Supabase adapter refuses users without an anonymous status", async () => {
  const client = createClient("https://example.invalid", "test-service-role", {
    global: {
      fetch: () =>
        Promise.resolve(
          new Response(JSON.stringify({ id: "user-a" }), {
            headers: { "Content-Type": "application/json" },
          }),
        ),
    },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  let rejected = false;
  try {
    await createStorageServices(client).authenticate("valid-token");
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("Unknown anonymous status was accepted");
});

Deno.test("Supabase adapter distinguishes invalid tokens from service errors", async () => {
  let status = 401;
  const client = createClient("https://example.invalid", "test-service-role", {
    global: {
      fetch: () =>
        Promise.resolve(
          new Response(JSON.stringify({ message: "Auth error" }), {
            status,
            headers: { "Content-Type": "application/json" },
          }),
        ),
    },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const storage = createStorageServices(client);
  if (await storage.authenticate("invalid") !== null) {
    throw new Error("Invalid token was accepted");
  }
  status = 429;
  let rejected = false;
  try {
    await storage.authenticate("valid");
  } catch {
    rejected = true;
  }
  if (!rejected) {
    throw new Error("Auth service failure was treated as invalid token");
  }
});
