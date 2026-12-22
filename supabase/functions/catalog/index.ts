import { createHandler } from "./handler.ts";

Deno.serve(createHandler({ fetch, token: Deno.env.get("TMDB_READ_TOKEN") }));
