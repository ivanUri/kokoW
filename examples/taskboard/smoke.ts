import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { executable, withServer, type Call } from "../../scripts/loopback.ts";

export const binary = executable(fileURLToPath(new URL(".", import.meta.url)), "taskboard");
const json = (request: Call, method: string, path: string, value: unknown) =>
  request(method, path, JSON.stringify(value), { "content-type": "application/json" });

await withServer(binary, async request => {
  let checks = 0;
  function check(condition: unknown, name: string): void {
    assert(condition, name);
    checks++;
    console.log(`PASS ${name}`);
  }
  const page = await request("GET", "/");
  check(page.status === 200 && page.body.includes("Taskboard") && page.headers["content-security-policy"], "HTML and security headers");
  const css = await request("GET", "/style.css");
  check(css.status === 200 && css.headers["content-type"]?.startsWith("text/css") && css.body.includes(".board"), "CSS asset");
  const cached = await request("GET", "/style.css", undefined, { "if-none-match": css.headers["etag"]! });
  check(Boolean(css.headers["etag"]) && cached.status === 304 && cached.body === "", "conditional CSS cache validation");
  const head = await request("HEAD", "/style.css");
  check(head.status === 200 && head.body === "" && head.headers["etag"] === css.headers["etag"], "HEAD static asset");
  const js = await request("GET", "/app.js");
  check(js.status === 200 && js.headers["content-type"]?.startsWith("text/javascript") && js.body.includes("/api/tasks"), "compiled TypeScript asset");
  // Parse the emitted JavaScript as a script: no TS annotations may remain.
  new Function(js.body);
  const health = await request("GET", "/health");
  check(health.status === 200 && JSON.parse(health.body).framework === "KokoW" && JSON.parse(health.body).status === "ok", "framework health");
  const initial = await request("GET", "/api/tasks");
  check(initial.status === 200 && initial.body === "[]", "initial empty state");
  const created = await json(request, "POST", "/api/tasks", { title: "  Test KokoW  " });
  const first = JSON.parse(created.body);
  check(created.status === 201 && first.id === 1 && first.title === "Test KokoW" && first.done === false, "create task");
  const utf8 = await json(request, "POST", "/api/tasks", { title: "Tối ưu Zig" });
  const second = JSON.parse(utf8.body);
  check(utf8.status === 201 && second.title === "Tối ưu Zig" && second.id !== first.id, "UTF-8 task");
  const list = await request("GET", "/api/tasks");
  check(list.status === 200 && JSON.parse(list.body).length === 2, "list tasks");
  const completed = await json(request, "PATCH", "/api/tasks/1", { done: true });
  check(completed.status === 200 && JSON.parse(completed.body).done === true, "complete task");
  const reopened = await json(request, "PATCH", "/api/tasks/1", { done: false });
  check(reopened.status === 200 && JSON.parse(reopened.body).done === false, "reopen task");
  check((await json(request, "POST", "/api/tasks", { title: " " })).status === 400, "reject blank title");
  check((await json(request, "POST", "/api/tasks", { title: "x".repeat(201) })).status === 400, "reject oversized title");
  check((await request("POST", "/api/tasks", "{", { "content-type": "application/json" })).status === 400, "reject malformed JSON");
  check((await request("POST", "/api/tasks", "{}")).status === 415, "reject wrong media type");
  check((await request("POST", "/api/tasks", "x".repeat(4097), { "content-type": "application/json" })).status === 413, "reject oversized HTTP body");
  check((await json(request, "PATCH", "/api/tasks/999", { done: true })).status === 404, "missing task");
  check((await json(request, "PATCH", "/api/tasks/not-id", { done: true })).status === 400, "invalid ID");
  const removed = await request("DELETE", "/api/tasks/1");
  check(removed.status === 204 && removed.body === "", "delete task");
  const remaining = await request("GET", "/api/tasks");
  assert.deepEqual(JSON.parse(remaining.body), [second]);
  check(remaining.status === 200, "state retained across separate requests");
  check((await request("PUT", "/api/tasks")).status === 405, "framework method matching");
  check((await request("GET", "/missing")).status === 404, "framework unknown path");
  console.log(`Taskboard HTTP smoke: ${checks}/23 passed`);
});
await withServer(binary, async request => {
  assert.equal((await request("GET", "/api/tasks")).body, "[]");
  console.log("PASS: documented in-memory reset after restart");
});
