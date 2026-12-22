import { answer } from "./handler.ts";

Deno.serve(() => new Response(String(answer())));
