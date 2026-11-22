import { createClient } from "@supabase/supabase-js";
import { createStorageServices } from "./storage.ts";
import { SandboxLimitError, type Transaction } from "./handler.ts";

Deno.test("Supabase adapter uses the atomic RPC for claims and reads ledger ownership", async () => {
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
    if (url.pathname === "/rest/v1/rpc/claim_iap_credit" && method === "POST") {
      const owner = owners.get(body.p_transaction_id);
      if (owner) {
        return Promise.resolve(
          new Response(
            JSON.stringify(owner === body.p_user_id ? "same" : "other"),
            { headers },
          ),
        );
      }
      owners.set(body.p_transaction_id, body.p_user_id);
      return Promise.resolve(new Response(JSON.stringify("new"), { headers }));
    }
    if (url.pathname === "/rest/v1/listing_entitlements" && method === "HEAD") {
      return Promise.resolve(
        new Response(null, { headers: { "content-range": "0-0/1" } }),
      );
    }
    if (url.pathname !== "/rest/v1/iap_transactions" || method !== "GET") {
      throw new Error("Unexpected request");
    }
    const id = url.searchParams.get("transaction_id")?.replace(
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
  if ((await storage.findOwner("123"))?.userId !== "user-a") {
    throw new Error("Ledger ownership was not read");
  }
  if (await storage.findOwner("999") !== null) {
    throw new Error("Unknown transaction has an owner");
  }
  if (await storage.countAvailable("user-a") !== 1) {
    throw new Error("Incorrect credit count");
  }
  if (owners.size !== 1) throw new Error("Duplicate credit inserted");
  const inserted = seen.find((call) =>
    call.url === "/rest/v1/rpc/claim_iap_credit"
  )?.body;
  if (
    JSON.stringify(inserted) !== JSON.stringify({
      p_user_id: "user-a",
      p_transaction_id: "123",
      p_original_transaction_id: "122",
      p_product_id: "az.workspot.app.listing_standard",
      p_environment: "Production",
    })
  ) throw new Error("Unexpected entitlement fields");
});

Deno.test("Supabase adapter recognizes only the specific sandbox limit error", async () => {
  let code = "P0001";
  let message = "sandbox_limit_reached";
  const client = createClient("https://example.invalid", "test-service-role", {
    global: {
      fetch: () =>
        Promise.resolve(
          new Response(JSON.stringify({ code, message }), {
            status: 400,
            headers: { "Content-Type": "application/json" },
          }),
        ),
    },
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const storage = createStorageServices(client);
  const transaction: Transaction = {
    transactionId: "123",
    productId: "az.workspot.app.listing_standard",
  };
  for (
    const [nextCode, nextMessage, expected] of [
      ["P0001", "sandbox_limit_reached", true],
      ["23505", "sandbox_limit_reached", false],
      ["P0001", "other database error", false],
    ] as const
  ) {
    code = nextCode;
    message = nextMessage;
    let caught: unknown;
    try {
      await storage.claim("user-a", transaction, "Sandbox");
    } catch (error) {
      caught = error;
    }
    if (
      !(caught instanceof Error) ||
      (caught instanceof SandboxLimitError) !== expected
    ) {
      throw new Error("Incorrect error mapping");
    }
  }
});

Deno.test("Supabase adapter preserves a deleted owner's ledger entry", async () => {
  const client = createClient("https://example.invalid", "test-service-role", {
    global: {
      fetch: () =>
        Promise.resolve(
          new Response(JSON.stringify({ user_id: null }), {
            headers: { "Content-Type": "application/json" },
          }),
        ),
    },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const result = await createStorageServices(client).findOwner("123");
  if (!result || result.userId !== null) {
    throw new Error("Deleted owner was not retained");
  }
});

Deno.test("Supabase adapter rejects unexpected RPC responses", async () => {
  const client = createClient("https://example.invalid", "test-service-role", {
    global: {
      fetch: () =>
        Promise.resolve(
          new Response(JSON.stringify("unexpected"), {
            headers: { "Content-Type": "application/json" },
          }),
        ),
    },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  let rejected = false;
  try {
    await createStorageServices(client).claim(
      "user-a",
      { transactionId: "123", productId: "az.workspot.app.listing_standard" },
      "Production",
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("Unexpected RPC response was accepted");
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
