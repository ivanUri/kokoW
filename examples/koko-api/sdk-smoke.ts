/** Real contract-first CRUD against a dedicated disposable PostgreSQL DB. */
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { executable, withServer } from "../../scripts/loopback.ts";
import { testIdentities } from "./test-identities.ts";
import { ItemsServiceClient, KokoWApiError } from "./generated/items.ts";

const connection = process.env.KOKOW_TEST_DATABASE_URL;
if (!connection) throw new Error("Set KOKOW_TEST_DATABASE_URL to a disposable PostgreSQL database");
process.env.API_HOST = "127.0.0.1";
const project = fileURLToPath(new URL(".", import.meta.url));
const binary = executable(project, "koko-api");
const prefix = `kokow-test-${randomUUID()}`;
const recovery = process.env.KOKOW_TEST_RECOVERY === "1";
const databaseUrl = new URL(connection);
databaseUrl.searchParams.set("application_name", prefix);
process.env.DATABASE_URL = databaseUrl.toString();
assert(["127.0.0.1", "localhost", "[::1]"].includes(databaseUrl.hostname));
assert(/^\/kokow_test(?:_[a-zA-Z0-9_]+)?$/.test(databaseUrl.pathname));
const identities = testIdentities();
const env = { ...process.env, KOKOW_ENV: "development", KOKOW_AUTO_MIGRATE: "1",
  KOKOW_MIGRATE_ONLY: "0", KOKOW_API_IDENTITIES: identities.file, KOKOW_API_IDENTITIES_FILE: undefined };
const headers = { "content-type": "application/json", authorization: "Bearer " + identities.alice };
const created = new Set<number>();
let deletedId: number | undefined;
async function fails(call: () => Promise<unknown>, status: number, code: string) {
  await assert.rejects(call, (error: unknown) => error instanceof KokoWApiError &&
    error.status === status && error.body.error.code === code);
}

async function runSmoke() {
  await withServer(binary, async (request, port) => {
    const client = new ItemsServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken: identities.alice });
    const bob = new ItemsServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken: identities.bob });
    const anonymous = new ItemsServiceClient({ baseUrl: `http://127.0.0.1:${port}` });
    try {
      const denied = await request("GET", "/api/items");
      assert.equal(denied.status, 401);
      assert.equal(denied.headers["www-authenticate"], "Bearer");
      await fails(() => anonymous.listItems(), 401, "unauthorized");
      assert.deepEqual(await client.health(), { status: "ok", database: "ok" });
      const name = prefix + "'; SELECT 1; --";
      const item = await client.createItem({ name });
      created.add(item.id);
      assert.equal(item.name, name);
      assert.equal((await request("GET", `/api/items/${item.id}`, undefined, headers)).headers["cache-control"], "no-store");
      assert.ok(!(await bob.listItems()).some(value => value.id === item.id));
      await fails(() => bob.getItem(String(item.id)), 404, "not_found");
      await fails(() => bob.updateItem(String(item.id), { name: "cross-owner" }), 404, "not_found");
      await fails(() => bob.deleteItem(String(item.id)), 404, "not_found");
      assert.ok(Number.isSafeInteger(item.id) && item.id > 0 && item.created_at.length > 0);
      assert.deepEqual(await client.getItem(String(item.id)), item);
      assert.ok((await client.listItems()).some(value => value.id === item.id));
      const updated = await client.updateItem(String(item.id), { name: prefix + "-updated" });
      assert.equal(updated.id, item.id);
      assert.equal(updated.name, prefix + "-updated");
      assert.deepEqual(await client.getItem(String(item.id)), updated);
      await fails(() => client.getItem("0"), 400, "invalid_id");
      await fails(() => client.createItem({ name: "" }), 400, "invalid_name");
      await fails(() => client.createItem({ name: "a".repeat(201) }), 400, "invalid_name");
      const spoof = await request("PATCH", `/api/items/${item.id}`, JSON.stringify({ id: "1", name: "spoof" }), headers);
      assert.equal(spoof.status, 400);
      assert.equal(JSON.parse(spoof.body).error.code, "invalid_field");
      assert.equal((await client.getItem(String(item.id))).name, updated.name);
      const malformed = await request("POST", "/api/items", "{", headers);
      assert.equal(malformed.status, 400);
      assert.equal(JSON.parse(malformed.body).error.code, "invalid_json");
      const batch = await Promise.allSettled(Array.from({ length: 8 }, async (_, index) => {
        const child = await client.createItem({ name: `${prefix}-parallel-${index}` });
        created.add(child.id);
        return child;
      }));
      assert.ok(batch.every(result => result.status === "fulfilled"), "concurrent CRUD failed");
      assert.equal(created.size, 9);
      const items = await client.listItems();
      assert.ok([...created].every(id => items.some(value => value.id === id)));
      await client.deleteItem(String(item.id));
      deletedId = item.id;
      created.delete(item.id);
      await fails(() => client.getItem(String(item.id)), 404, "not_found");
      await fails(() => client.updateItem(String(item.id), { name: prefix }), 404, "not_found");
      await fails(() => client.deleteItem(String(item.id)), 404, "not_found");
      if (recovery) {
        // Only this disposable database's uniquely tagged API connections.
        // Credentials travel in the child environment, never its arguments.
        const terminated = execFileSync("psql", ["-X", "-At", "-v", "ON_ERROR_STOP=1", "-v", `appname=${prefix}`], {
          encoding: "utf8",
          timeout: 10000,
          input: "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname=current_database() AND application_name=:'appname' AND pid<>pg_backend_pid();\n",
          env: { ...process.env, PGHOST: databaseUrl.hostname, PGPORT: databaseUrl.port || "5432",
            PGUSER: decodeURIComponent(databaseUrl.username), PGPASSWORD: decodeURIComponent(databaseUrl.password),
            PGDATABASE: decodeURIComponent(databaseUrl.pathname.slice(1)) },
        });
        assert.ok(terminated.split(/\r?\n/).some(line => line === "t"), "no tagged backend terminated");
        let recovered = false;
        for (let attempt = 0; attempt < 10; attempt++) {
          try {
            assert.equal((await client.health()).database, "ok");
            recovered = true;
            break;
          } catch (error) {
            if (!(error instanceof KokoWApiError) || error.status !== 503) throw error;
          }
        }
        assert.ok(recovered, "pool did not replace disconnected handles");
      }
    } finally {
      const cleanup = await Promise.allSettled([...created].map(id => client.deleteItem(String(id))));
      assert.ok(cleanup.every(result => result.status === "fulfilled"), "test item cleanup failed");
    }
  }, { cwd: project, env });
  // Restart against the same isolated DB to exercise idempotent migrations.
  await withServer(binary, async (_request, port) => {
    const client = new ItemsServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken: identities.alice });
    assert.equal((await client.health()).database, "ok");
    assert.ok(!(await client.listItems()).some(item => item.name.startsWith(prefix)));
    assert.ok(deletedId !== undefined);
    await fails(() => client.getItem(String(deletedId)), 404, "not_found");
  }, { cwd: project, env });
}
try {
  await runSmoke();
} finally {
  // Persisted create receipts are legitimate after normal client deletes;
  // test fixtures own distinct principals, so their receipts can be removed.
  execFileSync("psql", ["-X", "-v", "ON_ERROR_STOP=1", "-v", `owner=${identities.ownerA}`], {
    input: "DELETE FROM kokow_item_create_keys WHERE owner_id=:'owner';\n",
    env: { ...process.env, PGHOST: databaseUrl.hostname.replace(/^\[|\]$/g, ""), PGPORT: databaseUrl.port || "5432",
      PGUSER: decodeURIComponent(databaseUrl.username), PGPASSWORD: decodeURIComponent(databaseUrl.password),
      PGDATABASE: decodeURIComponent(databaseUrl.pathname.slice(1)) }, timeout: 10000,
  });
}
console.log("PostgreSQL IDL / generated TypeScript SDK CRUD + concurrent/failure/restart smoke: PASS");
