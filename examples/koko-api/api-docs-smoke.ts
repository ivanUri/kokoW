/** Browser and wire tests for the opt-in, PostgreSQL-backed documentation site. */
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";
import { executable, withServer } from "../../scripts/loopback.ts";

const db = process.env.KOKOW_TEST_DATABASE_URL;
if (!db) throw new Error("KOKOW_TEST_DATABASE_URL must point to a disposable local database");
const address = new URL(db);
assert(["127.0.0.1", "localhost", "[::1]"].includes(address.hostname));
assert(/^\/kokow_test(?:_[a-zA-Z0-9_]+)?$/.test(address.pathname));
const project = fileURLToPath(new URL(".", import.meta.url));
const binary = executable(project, "koko-api");
const environment = {
  ...process.env,
  KOKOW_ENV: "development",
  KOKOW_AUTO_MIGRATE: "1",
  KOKOW_MIGRATE_ONLY: "0",
  API_HOST: "127.0.0.1",
  DATABASE_URL: db,
  DATABASE_URL_FILE: undefined,
  KOKOW_API_DOCS: "1",
};

for (const env of [
  { ...environment, KOKOW_API_DOCS: "0" },
  { ...environment, KOKOW_ENV: "production", KOKOW_AUTO_MIGRATE: "0" },
]) {
  await withServer(binary, async request => {
    for (const path of ["/docs", "/openapi.json", "/docs/swagger-ui-bundle.js", "/docs/init.js", "/docs/third-party.txt"])
      assert.equal((await request("GET", path)).status, 404, path);
  }, { cwd: project, env });
}

await withServer(binary, async (request, port) => {
  const doc = await request("GET", "/docs");
  assert.equal(doc.status, 200);
  assert.match(String(doc.headers["content-security-policy"]), /connect-src 'self'/);
  assert.equal(doc.headers["cache-control"], "no-store");
  assert.equal(doc.headers["x-content-type-options"], "nosniff");
  assert.equal((await request("HEAD", "/docs")).body, "");
  assert.equal((await request("POST", "/docs")).status, 405);

  const spec = await request("GET", "/openapi.json");
  assert.equal(spec.status, 200);
  assert.equal(spec.body, readFileSync(new URL("generated/items.openapi.json", import.meta.url), "utf8"));
  assert.equal(JSON.parse(spec.body).paths["/health"].get.operationId, "health");
  assert.match((await request("GET", "/docs/third-party.txt")).body, /Apache License/);

  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH });
  try {
    const page = await browser.newPage();
    const origin = `http://127.0.0.1:${port}`;
    const external: string[] = [];
    const errors: string[] = [];
    await page.route("**/*", route => {
      if (new URL(route.request().url()).origin === origin) return route.continue();
      external.push(route.request().url());
      return route.abort();
    });
    page.on("pageerror", err => errors.push(err.message));
    await page.goto(origin + "/docs");
    const operation = page.locator(".opblock-get").filter({ has: page.getByText("/health", { exact: true }) });
    await operation.locator(".opblock-summary").click();
    await operation.getByRole("button", { name: "Try it out", exact: true }).click();
    const response = page.waitForResponse(r => r.url() === origin + "/health" && r.request().method() === "GET");
    await operation.getByRole("button", { name: "Execute", exact: true }).click();
    const result = await response;
    assert.equal(result.status(), 200);
    assert.deepEqual(await result.json(), { status: "ok", database: "ok" });

    const write = page.locator(".opblock-post").filter({ has: page.getByText("/api/items", { exact: true }) });
    await write.locator(".opblock-summary").click();
    assert.equal(await write.getByRole("button", { name: "Try it out", exact: true }).count(), 0);
    assert.deepEqual(external, []);
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}, { cwd: project, env: environment });
console.log("PASS Swagger UI uses generated OpenAPI, calls native PostgreSQL /health, never fetches externally, blocks write try-out and stays off in production");
