import { assertEquals } from "@std/assert";
import { answer } from "./handler.ts";

Deno.test("answer", () => assertEquals(answer(), 42));

Deno.test("network", async () => {
  await fetch("https://example.com");
});
