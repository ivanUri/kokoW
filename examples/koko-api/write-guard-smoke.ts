/** Real PostgreSQL isolation, durable replay and per-owner quota tests. */
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import { executable, withServer } from "../../scripts/loopback.ts";
import { ItemsServiceClient, KokoWApiError } from "./generated/items.ts";
import { testIdentities } from "./test-identities.ts";

const connection = process.env.KOKOW_TEST_DATABASE_URL;
if (!connection) throw new Error("KOKOW_TEST_DATABASE_URL must name a disposable loopback database");
const db = new URL(connection);
assert(["127.0.0.1", "localhost", "[::1]"].includes(db.hostname));
assert(/^\/kokow_test(?:_[a-zA-Z0-9_]+)?$/.test(db.pathname));
const cwd = fileURLToPath(new URL(".", import.meta.url));
const binary = executable(cwd, "koko-api");
const identities = testIdentities();
const env = {
  ...process.env, API_HOST: "127.0.0.1", DATABASE_URL: connection, DATABASE_URL_FILE: undefined,
  KOKOW_API_IDENTITIES: identities.file, KOKOW_API_IDENTITIES_FILE: undefined,
  KOKOW_ENV: "development", KOKOW_MIGRATE_ONLY: "0", KOKOW_AUTO_MIGRATE: "1",
  KOKOW_API_DOCS: "0", KOKOW_WRITE_RATE_LIMIT: "120",
};
const legacy = "legacy-" + randomUUID();
const key = randomUUID();
const input = { name: "create-" + key };
let expected: Awaited<ReturnType<ItemsServiceClient["createItem"]>> | undefined;
const auth = { "content-type": "application/json", authorization: "Bearer " + identities.alice };
function client(port: number, bearerToken = identities.alice) {
  return new ItemsServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken });
}
async function fails(fn: () => Promise<unknown>, status: number, code: string) {
  await assert.rejects(fn, err => err instanceof KokoWApiError && err.status === status && err.body.error.code === code);
}
function fixture(sql: string) {
  return execFileSync("psql", ["-XAt", "-v", "ON_ERROR_STOP=1", "-v", `one=${identities.ownerA}`,
    "-v", `two=${identities.ownerB}`, "-v", `legacy=${legacy}`, "-v", `key=${key}`], {
    input: sql, encoding: "utf8", timeout: 10_000,
    env: { ...process.env, PGHOST: db.hostname.replace(/^\[|\]$/g, ""), PGPORT: db.port || "5432",
      PGUSER: decodeURIComponent(db.username), PGPASSWORD: decodeURIComponent(db.password),
      PGDATABASE: decodeURIComponent(db.pathname.slice(1)) },
  }).trim();
}

try {
  await withServer(binary, async (request, primary) => {
    const original = client(primary);
    const missing = await request("POST", "/api/items", JSON.stringify(input), auth);
    assert.equal(missing.status, 400);
    assert.equal(JSON.parse(missing.body).error.code, "invalid_idempotency_key");

    const invalid = client(primary, "0".repeat(64));
    await fails(() => invalid.listItems(), 401, "unauthorized");

    const legacyResult = fixture("INSERT INTO kokow_items (name) VALUES (:'legacy') RETURNING id;\n");
    const legacyId = legacyResult.split("\n")[0]!.trim();
    assert.match(legacyId, /^\d+$/);
    await fails(() => original.getItem(legacyId), 404, "not_found");

    await withServer(binary, async (_, replica) => {
      const peer = client(replica);
      const results = await Promise.all(Array.from({ length: 8 }, (_, i) =>
        (i % 2 ? peer : original).createItem(input, key)));
      expected = results[0]!;
      for (const item of results) assert.deepEqual(item, expected);
      assert.equal((await original.listItems()).filter(row => row.name === input.name).length, 1);
      await fails(() => peer.createItem({ name: "different-" + key }, key), 409, "idempotency_conflict");

      const bob = client(replica, identities.bob);
      const separateOwner = await bob.createItem(input, key);
      assert.notEqual(separateOwner.id, expected.id);
      await fails(() => bob.getItem(String(expected!.id)), 404, "not_found");
      await original.updateItem(String(expected.id), { name: "renamed-" + key });
      assert.deepEqual(await peer.createItem(input, key), expected);
    }, { cwd, env });
  }, { cwd, env });

  await withServer(binary, async (_, restarted) => {
    assert.ok(expected);
    assert.deepEqual(await client(restarted).createItem(input, key), expected);
    fixture("UPDATE kokow_item_create_keys SET expires_at = CURRENT_TIMESTAMP - INTERVAL '1 second' WHERE owner_id = :'one' AND request_key = :'key';\n");
    const fresh = await client(restarted).createItem({ name: "after-expiry-" + key }, key);
    assert.notEqual(fresh.id, expected.id);
    assert.equal((await client(restarted).getItem(String(expected.id))).name, "renamed-" + key);
  }, { cwd, env });

  await withServer(binary, async (request, port) => {
    const alice = client(port);
    const item = await alice.createItem({ name: "quota" });
    await alice.updateItem(String(item.id), { name: "quota-update" });
    await alice.deleteItem(String(item.id));
    const denied = await request("POST", "/api/items", '{"name":"too-many"}',
      { ...auth, "idempotency-key": randomUUID() });
    assert.equal(denied.status, 429);
    assert.equal(JSON.parse(denied.body).error.code, "rate_limited");
    assert.ok(Number(denied.headers["retry-after"]) > 0);
    assert.equal(denied.headers["cache-control"], "no-store");
    assert.equal((await request("GET", "/api/items", undefined, auth)).status, 200);
    assert.ok((await client(port, identities.bob).createItem({ name: "other-account" })).id > 0);
  }, { cwd, env: { ...env, KOKOW_WRITE_RATE_LIMIT: "3" } });

  console.log("PASS owner isolation, old unowned data quarantine, multi-process replay, restart, conflict, expiry and isolated write quota");
} finally {
  fixture("DELETE FROM kokow_item_create_keys WHERE owner_id IN (:'one', :'two');\n" +
    "DELETE FROM kokow_items WHERE owner_id IN (:'one', :'two') OR (owner_id IS NULL AND name = :'legacy');\n");
}
