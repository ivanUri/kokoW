/** Run against a dedicated test database with no product data. */
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { executable, withServer } from "../scripts/loopback.ts";
import { KokoAppServiceClient, KokoWApiError } from "./generated/health.ts";

const database = process.env.KOKOW_APP_TEST_DATABASE_URL;
if (!database) throw new Error("KOKOW_APP_TEST_DATABASE_URL must name a dedicated test database");
const pg = new URL(database);
assert.ok(pg.protocol === "postgres:" || pg.protocol === "postgresql:");
assert.ok(["127.0.0.1", "localhost", "[::1]"].includes(pg.hostname), "Smoke requires loopback PostgreSQL");
assert.equal(pg.pathname, "/koko_app_test", "Smoke requires the dedicated koko_app_test database");
const bearer = randomBytes(32).toString("hex");
const project = fileURLToPath(new URL("./", import.meta.url));
const binary = executable(project, "api");
const env: NodeJS.ProcessEnv = { ...process.env, DATABASE_URL: database, KOKOW_HOST: "127.0.0.1", KOKOW_APP_BEARER: bearer, KOKOW_ENV: "development", KOKOW_SEED: "1" };
delete env.KOKOW_APP_BEARER_FILE;
const options = { cwd: project, env };

function sql(statement: string) {
  return execFileSync("psql", ["-X", "-w", "-At", "-v", "ON_ERROR_STOP=1", "-c", statement], {
    env: {
      ...process.env, PGHOST: pg.hostname.replace(/^\[|\]$/g, ""), PGPORT: pg.port || "5432",
      PGUSER: decodeURIComponent(pg.username), PGPASSWORD: decodeURIComponent(pg.password),
      PGDATABASE: decodeURIComponent(pg.pathname.slice(1)), PGCONNECT_TIMEOUT: "5",
    },
    encoding: "utf8", timeout: 8000, windowsHide: true,
  }).trim();
}

function status(code: number, errorCode?: string) {
  return (error: unknown) => error instanceof KokoWApiError && error.status === code &&
    (errorCode === undefined || error.body.error.code === errorCode);
}

const fixtures = new Set<string>();
let createdId: string;
try {
  await withServer(binary, async (request, port) => {
    const baseUrl = `http://127.0.0.1:${port}`;
    const client = new KokoAppServiceClient({ baseUrl, bearerToken: bearer });
    const anonymous = new KokoAppServiceClient({ baseUrl });
    const wrong = new KokoAppServiceClient({ baseUrl, bearerToken: randomBytes(32).toString("hex") });
    assert.deepEqual(await client.health(), { status: "ok" });
    assert.equal((await request("GET", "/ready")).status, 200);
    assert.equal((await request("HEAD", "/health")).body, "");
    assert.deepEqual(JSON.parse((await request("GET", "/openapi.json")).body),
      JSON.parse(readFileSync(new URL("generated/health.openapi.json", import.meta.url), "utf8")));
    await assert.rejects(() => anonymous.listItems(), status(401, "unauthorized"));
    await assert.rejects(() => wrong.listItems(), status(401, "unauthorized"));
    const malformed = new KokoAppServiceClient({
      baseUrl, bearerToken: bearer,
      fetch: (input, init) => fetch(input, { ...init, body: "{" }),
    });
    await assert.rejects(() => malformed.createItem({ name: "fixture" }), status(400));
    await assert.rejects(() => client.createItem({ name: "" }), status(400, "invalid_field"));
    await assert.rejects(() => client.getItem("0"), status(400, "invalid_field"));
    const filter = `Koko + café ${randomBytes(6).toString("hex")}`;
    const item = await client.createItem({ name: `${filter} A` });
    createdId = String(item.id);
    fixtures.add(createdId);
    const other = await client.createItem({ name: `${filter} Z` });
    const otherId = String(other.id);
    fixtures.add(otherId);
    assert.deepEqual(await client.getItem(createdId), item);
    assert.deepEqual(await client.listItems({ filter, sort: "name_desc", limit: "1" }), [other]);
    assert.deepEqual(await client.listItems({ filter, sort: "name_desc", limit: "1", offset: "1" }), [item]);
    await assert.rejects(() => client.listItems({ limit: "101" }), status(400, "invalid_field"));
    await assert.rejects(() => client.listItems({ sort: "unrecognized" }), status(400, "invalid_field"));
    assert.equal((await request("GET", "/items", undefined, { authorization: `Bearer ${bearer}` })).status, 200);
    await client.deleteItem(otherId);
    fixtures.delete(otherId);
    const updated = await client.updateItem(createdId, { name: "Updated smoke" });
    assert.deepEqual(updated, { ...item, name: "Updated smoke" });
    const head = await request("HEAD", `/v1/items/${createdId}`, undefined, { authorization: `Bearer ${bearer}` });
    assert.equal(head.status, 200);
    assert.equal(head.body, "");
  }, options);
  await withServer(binary, async (request, port) => {
    const client = new KokoAppServiceClient({
      baseUrl: `http://127.0.0.1:${port}`, bearerToken: bearer,
      fetch: async (input, init) => {
        const reply = await fetch(input, init);
        if (init?.method === "DELETE") assert.equal(reply.status, 204);
        return reply;
      },
    });
    const id = createdId;
    assert.equal((await client.getItem(id)).name, "Updated smoke");
    assert.equal(await client.deleteItem(id), undefined);
    fixtures.delete(id);
    await assert.rejects(() => client.getItem(id), status(404, "not_found"));
    assert.equal((await request("GET", "/ready")).status, 200);
  }, options);
  assert.match(createdId!, /^[1-9][0-9]*$/);
  const events = `SELECT action || ':' || actor FROM koko_app_item_audit WHERE item_id = ${createdId!} ORDER BY id`;
  assert.deepEqual(sql(events).split(/\r?\n/), ["created:operator", "updated:operator", "deleted:operator"]);
  assert.equal(sql("SELECT count(*) FROM koko_app_item_audit WHERE occurred_at < NOW() - INTERVAL '30 days'"), "0");
  sql(`UPDATE koko_app_item_audit SET occurred_at = NOW() - INTERVAL '31 days' WHERE item_id = ${createdId!} AND action = 'created'`);
  execFileSync(binary, ["audit-prune", "30"], { cwd: project, env, stdio: "inherit", timeout: 8000 });
  assert.deepEqual(sql(events).split(/\r?\n/), ["updated:operator", "deleted:operator"]);
} finally {
  if (fixtures.size !== 0) {
    await withServer(binary, async (_request, port) => {
      const client = new KokoAppServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken: bearer });
      for (const id of fixtures)
        await client.deleteItem(id).catch(error => { if (!status(404)(error)) throw error; });
    }, options);
  }
}
console.log("koko-app generated SDK CRUD, pagination, auth, validation, HEAD/204, restart and audit retention PASS");
