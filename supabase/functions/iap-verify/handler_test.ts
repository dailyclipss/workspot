import {
  type AppleEnvironment,
  type Config,
  handleRequest,
  JobNotEligibleError,
  readConfig,
  SandboxLimitError,
  type Services,
  type Transaction,
} from "./handler.ts";

function assertEquals(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(
      `Expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`,
    );
  }
}

const userId = "01234567-89ab-4cde-8123-456789abcdef";
const config: Config = {
  keyId: "test-key-id",
  issuerId: "test-issuer",
  privateKey: "test-key",
  bundleId: "az.workspot.app",
  appId: 6825255578,
  supabaseUrl: "https://example.invalid",
  serviceRoleKey: "test-service-role",
  onlineChecks: true,
};

function setup() {
  const owners = new Map<string, string>();
  const calls: AppleEnvironment[] = [];
  const transaction: Transaction = {
    transactionId: "12345",
    originalTransactionId: "12345",
    bundleId: config.bundleId,
    productId: "az.workspot.app.listing_standard",
    type: "Consumable",
    environment: "Production",
    appAccountToken: userId.toUpperCase(),
  };
  let user = { id: userId, isAnonymous: false };
  let productionNotFound = false;
  let sandboxNotFound = false;
  const services: Services = {
    authenticate: (token) => Promise.resolve(token === "valid" ? user : null),
    lookup: (_id, environment) => {
      calls.push(environment);
      return Promise.resolve(
        (environment === "Production" && productionNotFound) ||
          (environment === "Sandbox" && sandboxNotFound)
          ? null
          : "signed",
      );
    },
    verify: () => Promise.resolve(transaction),
    findOwner: (id) =>
      Promise.resolve(owners.has(id) ? { userId: owners.get(id)! } : null),
    claim: (id, purchase) => {
      const owner = owners.get(purchase.transactionId!);
      if (owner) return Promise.resolve(owner === id ? "same" : "other");
      owners.set(purchase.transactionId!, id);
      return Promise.resolve("new");
    },
    countAvailable: (id) =>
      Promise.resolve(
        [...owners.values()].filter((owner) => owner === id).length,
      ),
  };
  return {
    services,
    transaction,
    owners,
    calls,
    setUser: (next: typeof user) => user = next,
    setNotFound: (production: boolean, sandbox = false) => {
      productionNotFound = production;
      sandboxNotFound = sandbox;
    },
  };
}

function request(body: unknown = { transactionId: "12345" }, token = "valid") {
  return new Request("https://example.invalid/iap-verify", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  });
}

async function expectError(response: Response, status: number, code: string) {
  assertEquals(response.status, status);
  assertEquals(await response.json(), { error: code });
}

Deno.test("valid purchase and same-user duplicate yield one credit", async () => {
  const { services, owners } = setup();
  const first = await handleRequest(request(), config, services);
  assertEquals(first.status, 200);
  assertEquals(await first.json(), {
    ok: true,
    credits_available: 1,
    already_processed: false,
  });
  const second = await handleRequest(request(), config, services);
  assertEquals(await second.json(), {
    ok: true,
    credits_available: 1,
    already_processed: true,
  });
  assertEquals(owners.size, 1);
});

Deno.test("concurrent duplicates grant exactly one credit", async () => {
  const { services, owners } = setup();
  const results = await Promise.all([
    handleRequest(request(), config, services),
    handleRequest(request(), config, services),
  ]);
  const bodies = await Promise.all(results.map((result) => result.json()));
  assertEquals(bodies.map((body) => body.already_processed).sort(), [
    false,
    true,
  ]);
  assertEquals(owners.size, 1);
});

Deno.test("duplicate claimed by another user returns conflict", async () => {
  const { services, owners, setUser } = setup();
  await handleRequest(request(), config, services);
  setUser({ id: "abcdef01-2345-4678-9abc-def012345678", isAnonymous: false });
  await expectError(
    await handleRequest(request(), config, services),
    409,
    "transaction_already_claimed",
  );
  assertEquals(owners.get("12345"), userId);
});

Deno.test("purchase policy rejects wrong bundle, product, type, environment, and revocation", async () => {
  for (
    const change of [
      { bundleId: "other.bundle" },
      { productId: "other.product" },
      { type: "Non-Consumable" },
      { environment: "Sandbox" },
      { revocationDate: 1 },
    ]
  ) {
    const { services, transaction, owners } = setup();
    Object.assign(transaction, change);
    await expectError(
      await handleRequest(request(), config, services),
      403,
      "invalid_purchase",
    );
    assertEquals(owners.size, 0);
  }
});

Deno.test("account token is required and mismatches are forbidden", async () => {
  const { services, transaction, owners } = setup();
  transaction.appAccountToken = "abcdef01-2345-4678-9abc-def012345678";
  await expectError(
    await handleRequest(request(), config, services),
    403,
    "transaction_account_mismatch",
  );
  transaction.appAccountToken = undefined;
  await expectError(
    await handleRequest(request(), config, services),
    403,
    "account_token_required",
  );
  assertEquals(owners.size, 0);
  owners.set("12345", "abcdef01-2345-4678-9abc-def012345678");
  await expectError(
    await handleRequest(request(), config, services),
    403,
    "account_token_required",
  );
});

Deno.test("a deleted owner's ledger entry is still a conflict for a mismatched account token", async () => {
  const { services, transaction } = setup();
  transaction.appAccountToken = "abcdef01-2345-4678-9abc-def012345678";
  services.findOwner = () => Promise.resolve({ userId: null });
  await expectError(
    await handleRequest(request(), config, services),
    409,
    "transaction_already_claimed",
  );
});

Deno.test("sandbox fallback only follows transaction not found", async () => {
  const { services, transaction, calls, setNotFound } = setup();
  setNotFound(true);
  transaction.environment = "Sandbox";
  assertEquals((await handleRequest(request(), config, services)).status, 200);
  assertEquals(calls, ["Production", "Sandbox"]);
  setNotFound(true, true);
  await expectError(
    await handleRequest(request(), config, services),
    404,
    "transaction_not_found",
  );

  const other = setup();
  other.services.lookup = () =>
    Promise.reject(new Error("not found-like network error"));
  await expectError(
    await handleRequest(request(), config, other.services),
    502,
    "apple_unavailable",
  );
});

Deno.test("invalid JWS and transaction ID mismatch cannot grant credits", async () => {
  const { services, transaction, owners } = setup();
  transaction.transactionId = "99999";
  await expectError(
    await handleRequest(request(), config, services),
    502,
    "invalid_apple_response",
  );
  services.verify = () => Promise.reject(new Error("invalid JWS"));
  await expectError(
    await handleRequest(request(), config, services),
    502,
    "invalid_apple_response",
  );
  assertEquals(owners.size, 0);
});

Deno.test("missing secrets fail closed", async () => {
  const values: Record<string, string> = {
    APPLE_IAP_KEY_ID: config.keyId,
    APPLE_IAP_ISSUER_ID: config.issuerId,
    APPLE_IAP_PRIVATE_KEY: config.privateKey,
    APPLE_BUNDLE_ID: config.bundleId,
    APPLE_APP_ID: String(config.appId),
    SUPABASE_URL: config.supabaseUrl,
    SUPABASE_SERVICE_ROLE_KEY: config.serviceRoleKey,
  };
  for (const name of Object.keys(values)) {
    assertEquals(
      readConfig((key) => key === name ? undefined : values[key]),
      null,
    );
  }
  assertEquals(readConfig((key) => values[key]), config);
  assertEquals(
    readConfig((key) => key === "APPLE_ONLINE_CHECKS" ? "false" : values[key])
      ?.onlineChecks,
    false,
  );
  assertEquals(
    readConfig((key) => key === "APPLE_ONLINE_CHECKS" ? "FALSE" : values[key])
      ?.onlineChecks,
    true,
  );
  await expectError(
    await handleRequest(request(), null, null),
    500,
    "server_configuration_error",
  );
});

Deno.test("sandbox limit is returned without leaking database errors", async () => {
  const { services } = setup();
  services.claim = () => Promise.reject(new SandboxLimitError());
  await expectError(
    await handleRequest(request(), config, services),
    429,
    "sandbox_limit_reached",
  );
});

Deno.test("authentication rejects anonymous and invalid tokens", async () => {
  const { services, setUser } = setup();
  await expectError(
    await handleRequest(request(undefined, "invalid"), config, services),
    401,
    "unauthorized",
  );
  await expectError(
    await handleRequest(
      new Request("https://example.invalid", { method: "POST" }),
      config,
      services,
    ),
    401,
    "unauthorized",
  );
  setUser({ id: userId, isAnonymous: true });
  await expectError(
    await handleRequest(request(), config, services),
    403,
    "anonymous_not_allowed",
  );
});

Deno.test("transaction ID must be numeric and at most 64 characters", async () => {
  const { services, calls } = setup();
  for (
    const body of [{}, { transactionId: 123 }, { transactionId: "" }, {
      transactionId: "12/3",
    }, { transactionId: "1".repeat(65) }]
  ) {
    await expectError(
      await handleRequest(request(body), config, services),
      400,
      "invalid_transaction_id",
    );
  }
  assertEquals(calls, []);
});

Deno.test("persistence failures fail closed without leaking details", async () => {
  const { services } = setup();
  services.claim = () => Promise.reject(new Error("private diagnostic"));
  await expectError(
    await handleRequest(request(), config, services),
    500,
    "entitlement_error",
  );
});

Deno.test("a failed count can be retried without granting another credit", async () => {
  const { services, owners } = setup();
  const count = services.countAvailable;
  services.countAvailable = () => Promise.reject(new Error("count failed"));
  await expectError(
    await handleRequest(
      request({ transactionId: "12345", user_id: "attacker" }),
      config,
      services,
    ),
    500,
    "entitlement_error",
  );
  assertEquals(owners.get("12345"), userId);
  services.countAvailable = count;
  const retry = await handleRequest(request(), config, services);
  assertEquals(await retry.json(), {
    ok: true,
    credits_available: 1,
    already_processed: true,
  });
  assertEquals(owners.size, 1);
});

const jobId = "11111111-2222-4333-8444-555555555555";

Deno.test("catalog products are granted through claimProduct", async () => {
  const ctx = setup();
  const grants: unknown[] = [];
  const services: Services = {
    ...ctx.services,
    claimProduct: (_user, _tx, _env, grant, job) => {
      grants.push([grant, job]);
      return Promise.resolve("new");
    },
  };

  ctx.transaction.productId = "az.workspot.app.listing_pack_3";
  let response = await handleRequest(request({ transactionId: "12345", jobId }), config, services);
  assertEquals(await response.json(), { ok: true, kind: "credits", already_processed: false });

  ctx.transaction.productId = "az.workspot.app.listing_pack_10";
  await handleRequest(request(), config, services);

  ctx.transaction.productId = "az.workspot.app.vip_30d";
  response = await handleRequest(request({ transactionId: "12345", jobId }), config, services);
  assertEquals(await response.json(), { ok: true, kind: "vip", already_processed: false });

  ctx.transaction.productId = "az.workspot.app.remove_ads";
  ctx.transaction.type = "Non-Consumable";
  response = await handleRequest(request(), config, services);
  assertEquals(await response.json(), { ok: true, kind: "no_ads", already_processed: false });

  assertEquals(grants, [
    [{ kind: "credits", credits: 3 }, null],
    [{ kind: "credits", credits: 10 }, null],
    [{ kind: "vip", days: 30 }, jobId],
    [{ kind: "no_ads" }, null],
  ]);
});

Deno.test("VIP needs a valid job id and the right product type", async () => {
  const ctx = setup();
  const services: Services = {
    ...ctx.services,
    claimProduct: () => Promise.resolve("new"),
  };
  ctx.transaction.productId = "az.workspot.app.vip_30d";
  await expectError(await handleRequest(request(), config, services), 400, "job_id_required");
  await expectError(
    await handleRequest(request({ transactionId: "12345", jobId: "nope" }), config, services),
    400,
    "invalid_job_id",
  );

  ctx.transaction.productId = "az.workspot.app.remove_ads";
  await expectError(await handleRequest(request(), config, services), 403, "invalid_purchase");
});

Deno.test("catalog purchases keep the account, duplicate and error rules", async () => {
  const ctx = setup();
  ctx.transaction.productId = "az.workspot.app.vip_30d";
  const body = { transactionId: "12345", jobId };
  const base: Services = { ...ctx.services };

  await expectError(
    await handleRequest(request(body), config, { ...base, claimProduct: () => Promise.resolve("other") }),
    409,
    "transaction_already_claimed",
  );
  await expectError(
    await handleRequest(request(body), config, {
      ...base,
      claimProduct: () => Promise.reject(new JobNotEligibleError()),
    }),
    403,
    "job_not_eligible",
  );
  await expectError(
    await handleRequest(request(body), config, {
      ...base,
      claimProduct: () => Promise.reject(new SandboxLimitError()),
    }),
    429,
    "sandbox_limit_reached",
  );
  await expectError(
    await handleRequest(request(body), config, {
      ...base,
      claimProduct: () => Promise.reject(new Error("db down")),
    }),
    500,
    "entitlement_error",
  );

  ctx.transaction.appAccountToken = "99999999-89ab-4cde-8123-456789abcdef";
  await expectError(
    await handleRequest(request(body), config, { ...base, claimProduct: () => Promise.resolve("new") }),
    403,
    "transaction_account_mismatch",
  );
});
