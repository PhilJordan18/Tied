import { createHandler } from "./handler.ts";
import { postgrest } from "../_catalog/import.ts";

const url = Deno.env.get("SUPABASE_URL");
const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

Deno.serve(createHandler({
  // One line for each TMDB call, without its address or the words searched:
  // the logs count the calls (#11).
  fetch: (input, init) => {
    console.log("catalog tmdb call");
    return fetch(input, init);
  },
  token: Deno.env.get("TMDB_READ_TOKEN"),
  rpc: url && key ? postgrest(url, key, fetch) : undefined,
}));
