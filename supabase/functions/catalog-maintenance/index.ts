import { createMaintenance } from "./handler.ts";
import { postgrest } from "../_catalog/import.ts";

const url = Deno.env.get("SUPABASE_URL");
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

Deno.serve(createMaintenance({
  fetch,
  token: Deno.env.get("TMDB_READ_TOKEN"),
  secret: Deno.env.get("CATALOG_MAINTENANCE_SECRET"),
  rpc: url && key ? postgrest(url, key, fetch) : undefined,
}));
