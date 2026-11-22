import { createClient } from "@supabase/supabase-js";
import { createAppleServices } from "./apple.ts";
import { handleRequest, readConfig, type Services } from "./handler.ts";
import { createStorageServices } from "./storage.ts";

const config = readConfig((name) => Deno.env.get(name));
let services: Services | null = null;
if (config) {
  try {
    const client = createClient(config.supabaseUrl, config.serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    services = {
      ...createAppleServices(config),
      ...createStorageServices(client),
    };
  } catch {
    console.error("IAP service configuration invalid");
  }
} else {
  console.error("IAP service configuration missing or invalid");
}

Deno.serve((request) => handleRequest(request, config, services));
