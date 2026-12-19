/** Real disposable PostgreSQL backup -> fresh DB -> generated SDK verification.
 * Refuses non-loopback and non-test source databases. Never restores over
 * source. All command secrets travel through the isolated child environment.
 */
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { executable, withServer } from "../../scripts/loopback.ts";
import { testIdentities } from "./test-identities.ts";
import { ItemsServiceClient } from "./generated/items.ts";

const config = process.env.KOKOW_TEST_DATABASE_URL;
if (!config) throw new Error("Set KOKOW_TEST_DATABASE_URL to a disposable local test database");
const source = new URL(config);
assert(["127.0.0.1", "localhost", "[::1]"].includes(source.hostname), "Backup smoke requires loopback");
assert(/^\/kokow_test(?:_[a-zA-Z0-9_]+)?$/.test(source.pathname), "Backup smoke requires a disposable kokow_test database");
const restoreName = "kokow_restore_" + randomUUID().replaceAll("-", "");
const restore = new URL(source);
restore.pathname = "/" + restoreName;
const project = fileURLToPath(new URL(".", import.meta.url));
const binary = executable(project, "koko-api");
const temporary = mkdtempSync(join(tmpdir(), "kokow-restore-"));
const backup = join(temporary, "backup.dump");
const secretPath = join(temporary, "connection");
const identityPath = join(temporary, "identities");
const identities = testIdentities();
const nonce = "restore-" + randomUUID();
const pgEnv = {
  ...process.env,
  PGHOST: source.hostname.replace(/^\[|\]$/g, ""),
  PGPORT: source.port || "5432",
  PGUSER: decodeURIComponent(source.username),
  PGPASSWORD: decodeURIComponent(source.password),
  PGDATABASE: decodeURIComponent(source.pathname.slice(1)),
};
function pg(command: string, args: string[], database = pgEnv.PGDATABASE) {
  return execFileSync(command, args, { env: { ...pgEnv, PGDATABASE: database }, timeout: 30000, encoding: "utf8" });
}
const originalUrl = process.env.DATABASE_URL;
const originalFile = process.env.DATABASE_URL_FILE;
const originalMode = process.env.KOKOW_ENV;
const originalAuto = process.env.KOKOW_AUTO_MIGRATE;
const originalOnly = process.env.KOKOW_MIGRATE_ONLY;
delete process.env.DATABASE_URL;
process.env.DATABASE_URL_FILE = secretPath;
process.env.KOKOW_ENV = "production";
delete process.env.KOKOW_AUTO_MIGRATE;
delete process.env.KOKOW_MIGRATE_ONLY;
process.env.API_HOST = "127.0.0.1";
let created = false;
let sourceId: number | undefined;
try {
  writeFileSync(secretPath, source.toString() + "\n", { mode: 0o600 });
  writeFileSync(identityPath, identities.file, { mode: 0o600 });
  const serverEnv = { ...process.env, KOKOW_API_IDENTITIES: undefined, KOKOW_API_IDENTITIES_FILE: identityPath };
  // Run the explicit release migration twice, without opening a listener.
  for (let i = 0; i < 2; i++) execFileSync(binary, [], { env: { ...process.env, KOKOW_MIGRATE_ONLY: "1" }, timeout: 30000 });
  await withServer(binary, async (request, port) => {
    assert.equal((await request("GET", "/bench/json")).status, 404);
    const client = new ItemsServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken: identities.alice });
    const row = await client.createItem({ name: nonce });
    sourceId = row.id;
    pg("pg_dump", ["--format=custom", "--no-owner", "--no-acl", "--file", backup]);
    assert.deepEqual(await client.getItem(String(row.id)), row);
  }, { env: serverEnv });
  pg("createdb", [restoreName]);
  created = true;
  writeFileSync(secretPath, restore.toString() + "\n", { mode: 0o600 });
  await withServer(binary, async request => {
    const response = await request("GET", "/health");
    assert.equal(response.status, 503, "readiness must fail before schema creation");
    assert.match(response.body, /database_unavailable/);
  }, { readyStatus: 503, env: serverEnv });
  assert.equal(pg("psql", ["-XAt", "-c", "SELECT to_regclass('kokow_items') IS NULL"], restoreName).trim(), "t");
  pg("pg_restore", ["--exit-on-error", "--no-owner", "--no-acl", "--dbname", restoreName, backup]);
  await withServer(binary, async (_, port) => {
    const client = new ItemsServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken: identities.alice });
    assert.deepEqual(await client.health(), { status: "ok", database: "ok" });
    const restored = await client.getItem(String(sourceId));
    assert.equal(restored.name, nonce);
    assert.ok((await client.listItems()).some(item => item.id === sourceId && item.name === nonce));
    // Prove restored sequence and write paths work, not just SQL readback.
    const next = await client.createItem({ name: nonce + "-new" });
    assert.notEqual(next.id, sourceId);
    await client.deleteItem(String(next.id));
  }, { env: serverEnv });
  console.log("PASS: pg_dump -> fresh database restore -> generated SDK read/write; production file-secret mode; unmigrated database not ready");
} finally {
  try {
    if (sourceId !== undefined) {
      // Only the fixture row created by this run, with both id and name.
      execFileSync("psql", ["-X", "-v", "ON_ERROR_STOP=1", "-v", `fixture_id=${sourceId}`, "-v", `fixture_name=${nonce}`, "-v", `fixture_owner=${identities.ownerA}`], {
        env: pgEnv, timeout: 30000, input: "DELETE FROM kokow_items WHERE id=:'fixture_id'::bigint AND name=:'fixture_name' AND owner_id=:'fixture_owner';\nDELETE FROM kokow_item_create_keys WHERE owner_id=:'fixture_owner';\n",
      });
    }
  } finally {
    try {
      if (created) pg("dropdb", [restoreName]);
    } finally {
      rmSync(temporary, { recursive: true, force: true });
      if (originalUrl === undefined) delete process.env.DATABASE_URL; else process.env.DATABASE_URL = originalUrl;
      if (originalFile === undefined) delete process.env.DATABASE_URL_FILE; else process.env.DATABASE_URL_FILE = originalFile;
      if (originalMode === undefined) delete process.env.KOKOW_ENV; else process.env.KOKOW_ENV = originalMode;
      if (originalAuto === undefined) delete process.env.KOKOW_AUTO_MIGRATE; else process.env.KOKOW_AUTO_MIGRATE = originalAuto;
      if (originalOnly === undefined) delete process.env.KOKOW_MIGRATE_ONLY; else process.env.KOKOW_MIGRATE_ONLY = originalOnly;
    }
  }
}
