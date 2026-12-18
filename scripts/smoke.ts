import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { executable, withServer } from "./loopback.ts";

const binary = executable(fileURLToPath(new URL("..", import.meta.url)), "kokow-demo");

await withServer(binary, async request => {
  const health = await request("GET", "/health");
  assert.equal(health.status, 200);
  assert.deepEqual(JSON.parse(health.body), { status: "ok" });
  const hello = await request("GET", "/hello/Zig");
  assert.equal(hello.status, 200);
  assert.deepEqual(JSON.parse(hello.body), { hello: "Zig" });
  const echo = await request("POST", "/echo", JSON.stringify({ message: "hello" }), { "content-type": "application/json" });
  assert.equal(echo.status, 200);
  assert.deepEqual(JSON.parse(echo.body), { message: "hello" });
  assert.equal((await request("POST", "/echo", "{}")).status, 400);
  const head = await request("HEAD", "/health");
  assert.equal(head.status, 200);
  assert.equal(head.body, "");
  const wrongMethod = await request("POST", "/health");
  assert.equal(wrongMethod.status, 405);
  const allow = String(wrongMethod.headers.allow).split(",").map(method => method.trim());
  assert(allow.includes("GET") && allow.includes("HEAD"));
  assert.equal((await request("GET", "/absent")).status, 404);
  console.log("Loopback HTTP smoke: 7/7 checks passed");
});
