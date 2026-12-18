/** Exercise the generated TypeScript client against a deterministic fake fetch. */
import { EchoServiceClient } from "../../packages/client-ts/generated/echo.ts";

const calls: Array<{ path: string; method: string; body: string }> = [];
const client = new EchoServiceClient({
  baseUrl: "https://example.test",
  fetch: async (input, init) => {
    const url = new URL(String(input));
    calls.push({ path: url.pathname, method: String(init?.method), body: String(init?.body) });
    return new Response(JSON.stringify({ message: "ok", greeting: "hello", nickname: null }), {
      status: 200,
      headers: { "content-type": "application/json" },
    });
  },
});

await client.echo({ message: "hello" });
await client.mirror({ message: "hello" });
if (calls.length !== 2 || calls[0].path !== "/echo" || calls[1].path !== "/mirror" || calls.some(call => call.method !== "POST"))
  throw new Error("Generated TypeScript client did not preserve mapped operations");
console.log("Generated TypeScript client compatibility check: PASS");
