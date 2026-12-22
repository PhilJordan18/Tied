import { assertEquals } from "@std/assert";
import { answer } from "./handler.ts";

Deno.test("answer", () => assertEquals(answer(), 41));
