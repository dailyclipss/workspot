import { createClient } from "@supabase/supabase-js";
import { createStorageServices } from "../iap-verify/storage.ts";
import { handleGoogleRequest } from "./handler.ts";
import { createGoogleServices, readGoogleConfig } from "./google.ts";

const config = readGoogleConfig((name) => Deno.env.get(name));
let services: Parameters<typeof handleGoogleRequest>[1] = null;
if (config) {
  try {
    const client = createClient(config.supabaseUrl, config.serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    services = {
      ...createGoogleServices(config),
      ...createStorageServices(client),
    };
  } catch {
    console.error("IAP Google service configuration invalid");
  }
} else {
  console.error("IAP Google service configuration missing or invalid");
}

Deno.serve((request) => handleGoogleRequest(request, services));
