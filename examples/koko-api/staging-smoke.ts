/** Disposable staged release: two binaries, three DB roles, TLS/HTTP3, rotation and rollback. */
import assert from "node:assert/strict";
import { execFile, execFileSync, spawn } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { withServer } from "../../scripts/loopback.ts";

assert.equal(process.platform, "linux", "The release drill verifies Linux SIGTERM");
assert.equal(process.env.KOKOW_STAGING_ALLOW_CREATE, "1", "Explicitly enable isolated DB and role creation");
const required = (key: string) => {
  const value = process.env[key];
  if (!value) throw new Error(`Set ${key} for the isolated staging drill`);
  return value;
};
const admin = new URL(required("KOKOW_TEST_DATABASE_URL"));
assert.equal(admin.protocol, "postgresql:");
assert.equal(admin.hostname, "127.0.0.1", "Only a literal loopback PostgreSQL instance is allowed");
assert.match(admin.pathname, /^\/kokow_test(?:_[A-Za-z0-9_]+)?$/);
assert.equal(admin.search + admin.hash, "", "Connection overrides are not permitted");
const previous = realpathSync(required("KOKOW_PREVIOUS_API_BIN"));
const candidate = realpathSync(required("KOKOW_CANDIDATE_API_BIN"));
const digest = (file: string) => createHash("sha256").update(readFileSync(file)).digest("hex");
const artifacts = { previous: digest(previous), candidate: digest(candidate) };
assert.notEqual(artifacts.previous, artifacts.candidate, "Two distinct release artifacts are required");
const prefix = "kokow_stage_" + randomBytes(8).toString("hex");
const source = prefix + "_data";
const restored = prefix + "_restore";
const roles = { release: prefix + "_owner", runtime: prefix + "_api", maintenance: prefix + "_purge" };
const passwords = { release: pass(), runtime: pass(), maintenance: pass() };
const oldToken = pass(), newToken = pass(), stranger = pass();
const expires = Math.floor(Date.now() / 1000) + 3600;
const exec = promisify(execFile);
const directory = fileURLToPath(new URL(".", import.meta.url));
const grants = join(directory, "deploy", "grant-runtime.sql");
const purge = join(directory, "deploy", "purge-expired-create-keys.sql");
const caddy = process.env.CADDY_BIN ?? "caddy";
const curl = process.env.CURL_BIN ?? "curl";
assert.match((await exec(curl, ["--version"], { timeout: 5000 })).stdout, /^Features: .*\bHTTP3\b/m);
const temporary = mkdtempSync(join(tmpdir(), "kokow-release-"));
const backup = join(temporary, "snapshot.dump");
const steps: string[] = [];
const pgPort = admin.port || "5432";
const adminDb = admin.pathname.slice(1);
const adminRole = decodeURIComponent(admin.username);
const adminPassword = decodeURIComponent(admin.password);
const createdDbs: string[] = [];
const createdRoles: string[] = [];
const baseEnv = { PATH: process.env.PATH, LD_LIBRARY_PATH: process.env.LD_LIBRARY_PATH };
const config = join(temporary, "Caddyfile");
const caddyData = join(temporary, "caddy-data");
const ca = join(caddyData, "caddy", "pki", "authorities", "local", "root.crt");
const caddyEnv = { ...baseEnv, HOME: temporary, XDG_DATA_HOME: caddyData, XDG_CONFIG_HOME: join(temporary, "caddy-config") };

function pass() { return randomBytes(32).toString("hex"); }
function pg(command: string, args: string[], db: string, user: string, password: string, input?: string) {
  return execFileSync(command, args, {
    encoding: "utf8", input, timeout: 45_000,
    env: { ...baseEnv, PGHOST: "127.0.0.1", PGPORT: pgPort, PGDATABASE: db,
      PGUSER: user, PGPASSWORD: password, PGCONNECT_TIMEOUT: "5" },
  }).trim();
}
function adminSql(sql: string, db = adminDb) {
  return pg("psql", ["-XAtq", "-v", "ON_ERROR_STOP=1"], db, adminRole, adminPassword, sql);
}
function businessGrant(db: string) {
  pg("psql", ["-Xq", "-f", grants, "-v", `runtime_role=${roles.runtime}`, "-v",
    `maintenance_role=${roles.maintenance}`], db, roles.release, passwords.release);
}
function makeDatabase(name: string) {
  adminSql(`CREATE DATABASE ${name} OWNER ${roles.release} TEMPLATE template0;\n`);
  createdDbs.push(name);
  adminSql(`REVOKE ALL ON DATABASE ${name} FROM PUBLIC;\nGRANT CONNECT ON DATABASE ${name} TO ${roles.runtime}, ${roles.maintenance};\n`);
  adminSql("REVOKE CREATE ON SCHEMA public FROM PUBLIC;\n", name);
}
function mount(name: string, content: string) {
  const file = join(temporary, name);
  writeFileSync(file, content + "\n", { mode: 0o600, flag: "wx" });
  return file;
}
function dbSecret(name: string, db: string, role: keyof typeof roles) {
  return mount(name, `postgresql://${roles[role]}:${passwords[role]}@127.0.0.1:${pgPort}/${db}`);
}
function apiEnv(dbFile: string, identityFile?: string) {
  return { ...baseEnv, KOKOW_ENV: "production", KOKOW_AUTO_MIGRATE: "0",
    API_HOST: "127.0.0.1", DATABASE_URL_FILE: dbFile, KOKOW_API_IDENTITIES_FILE: identityFile };
}
function launch<T>(binary: string, dbFile: string, identityFile: string,
  run: Parameters<typeof withServer<T>>[1], readyStatus = 200) {
  return withServer(binary, run, { cwd: temporary, env: apiEnv(dbFile, identityFile), readyStatus, requireCleanExit: true });
}
function freePort() {
  const socket = createServer();
  return new Promise<number>((resolve, reject) => {
    socket.once("error", reject);
    socket.listen(0, "127.0.0.1", () => {
      const address = socket.address();
      assert(address && typeof address !== "string");
      socket.close(error => error ? reject(error) : resolve(address.port));
    });
  });
}

try {
  for (const key of ["release", "runtime", "maintenance"] as const) {
    adminSql(`CREATE ROLE ${roles[key]} LOGIN PASSWORD '${passwords[key]}' NOSUPERUSER NOCREATEDB NOCREATEROLE;\n`);
    createdRoles.push(roles[key]);
  }
  makeDatabase(source);
  const sourceRun = dbSecret("source-runtime", source, "runtime");
  const sourceRelease = dbSecret("source-schema", source, "release");
  const first = mount("identities-old", `alice ${oldToken} ${expires}\nbob ${stranger} ${expires}`);
  const overlap = mount("identities-overlap", `alice ${oldToken} ${expires}\nalice ${newToken} ${expires}\nbob ${stranger} ${expires}`);
  const rotated = mount("identities-new", `alice ${newToken} ${expires}\nbob ${stranger} ${expires}`);
  const oldAuth = mount("http-old", `Authorization: Bearer ${oldToken}`);
  const newAuth = mount("http-new", `Authorization: Bearer ${newToken}`);
  const strangerAuth = mount("http-stranger", `Authorization: Bearer ${stranger}`);
  const secretMount = (token: string) => ({ authorization: "Bearer " + token });
  // Confirm a live process is not ready on an empty schema, and no runtime
  // migration can run with the least-privilege credential.
  await launch(candidate, sourceRun, first, async request => {
    assert.equal((await request("GET", "/live")).status, 200);
    assert.equal((await request("GET", "/health")).status, 503);
  }, 503);
  assert.throws(() => execFileSync(candidate, [], { cwd: temporary, timeout: 15_000,
    env: { ...apiEnv(sourceRun), KOKOW_MIGRATE_ONLY: "1" }, stdio: "ignore" }), { status: 1 });
  execFileSync(candidate, [], { cwd: temporary, timeout: 15_000,
    env: { ...apiEnv(sourceRelease), KOKOW_MIGRATE_ONLY: "1" }, stdio: "ignore" });
  businessGrant(source);
  assert.equal(adminSql(`SELECT has_schema_privilege('${roles.runtime}', 'public', 'CREATE'), has_table_privilege('${roles.runtime}', 'kokow_schema_migrations', 'SELECT');\n`, source), "f|f");
  assert.equal(adminSql(`SELECT has_column_privilege('${roles.maintenance}', 'kokow_item_create_keys', 'response_name', 'SELECT');\n`, source), "f");
  steps.push("readiness, explicit migration and separated database grants");

  const edge = await freePort();
  const control = await freePort();
  assert.notEqual(edge, control);
  const invoke = (args: string[]) => exec(caddy, args, { cwd: temporary, env: caddyEnv, timeout: 8000 });
  const render = (target: number) => writeFileSync(config, `{
    admin 127.0.0.1:${control}
    skip_install_trust
    auto_https disable_redirects
    servers {
        protocols h1 h2 h3
    }
}
https://localhost:${edge} {
    bind 127.0.0.1
    tls internal
    @drill path /health /live /api/items /api/items/*
    handle @drill {
        reverse_proxy 127.0.0.1:${target}
    }
    handle {
        respond 404
    }
}
`);
  async function edgeRequest(method: string, path: string, expected: number, headers?: string, payload?: string) {
    const [version, status, ...body] = (await exec(curl, [
      "--noproxy", "*", "--silent", "--show-error", "--max-time", "5",
      "--resolve", `localhost:${edge}:127.0.0.1`, "--cacert", ca, "--http3-only",
      "--request", method, "--write-out", "%{stderr}%{http_version} %{http_code}\n",
      ...(headers ? ["--header", "@" + headers] : []),
      ...(payload ? ["--header", "Content-Type: application/json", "--header", "Idempotency-Key: staged-create", "--data-raw", payload] : []),
      `https://localhost:${edge}${path}`,
    ], { timeout: 7000, env: baseEnv })).stderr.trim().split(/\s+/, 3);
    // Kept out of the process arguments apart from synthetic fixture data;
    // no bearer or password appears in a command line.
    assert.equal(version, "3");
    assert.equal(Number(status), expected);
    assert.equal(body.length, 0);
  }

  const fixture = JSON.stringify({ name: "staging rollout fixture" });
  let itemId = "";
  const getId = () => {
    const id = adminSql("SELECT id FROM kokow_items WHERE owner_id = 'alice' AND name = 'staging rollout fixture';\n", source);
    assert.match(id, /^\d+$/, "exactly one source row despite retry and rollback");
    return id;
  };
  await launch(previous, sourceRun, first, async (_, oldPort) => {
    render(oldPort);
    const front = spawn(caddy, ["run", "--config", config, "--adapter", "caddyfile"],
      { cwd: temporary, env: caddyEnv, stdio: "ignore" });
    const closed = new Promise<void>(resolve => front.once("close", () => resolve()));
    let failure: Error | undefined;
    front.once("error", error => { failure = error; });
    async function cutover(port: number) {
      render(port);
      await invoke(["reload", "--config", config, "--adapter", "caddyfile", "--address", `127.0.0.1:${control}`]);
    }
    try {
      const until = Date.now() + 15_000;
      for (;;) {
        if (failure || front.exitCode !== null || Date.now() > until) throw failure ?? new Error("staging edge not ready");
        try {
          if (existsSync(ca)) { await edgeRequest("GET", "/health", 200); break; }
        } catch { /* CA and UDP listener start asynchronously */ }
        await delay(100);
      }
      await edgeRequest("GET", "/live", 404); // old artifact, not another copy of candidate
      await edgeRequest("POST", "/api/items", 201, oldAuth, fixture);
      itemId = getId();
      await edgeRequest("GET", `/api/items/${itemId}`, 404, strangerAuth);
      await launch(candidate, sourceRun, overlap, async (_candidateRequest, overlapPort) => {
        await cutover(overlapPort);
        await edgeRequest("GET", "/live", 200);
        await edgeRequest("GET", `/api/items/${itemId}`, 200, oldAuth);
        await edgeRequest("GET", `/api/items/${itemId}`, 200, newAuth);
        await launch(candidate, sourceRun, rotated, async (request, rotatedPort) => {
          await cutover(rotatedPort);
          await edgeRequest("GET", `/api/items/${itemId}`, 401, oldAuth);
          await edgeRequest("GET", `/api/items/${itemId}`, 200, newAuth);
          const role = roles.runtime;
          adminSql(`REVOKE SELECT ON kokow_items FROM ${role};\n`, source);
          try {
            assert.equal((await request("GET", "/live")).status, 200);
            assert.equal((await request("GET", "/health")).status, 503);
          } finally {
            businessGrant(source);
          }
          assert.equal((await request("GET", "/health")).status, 200);
          await launch(previous, sourceRun, rotated, async (_, rollbackPort) => {
            await cutover(rollbackPort);
            await edgeRequest("GET", "/live", 404);
            await edgeRequest("GET", `/api/items/${itemId}`, 401, oldAuth);
            await edgeRequest("POST", "/api/items", 201, newAuth, fixture);
            assert.equal(getId(), itemId);
          });
        });
      });
    } finally {
      front.kill("SIGTERM");
      if (!(await Promise.race([closed.then(() => true), delay(5000, false, { ref: false })]))) {
        front.kill("SIGKILL");
        await closed;
      }
    }
  });
  steps.push("TLS and HTTP/3-only, dual-token cutover, old key revoked, rollback without reviving old key, clean SIGTERM");

  const maintenanceSql = "SELECT count(*) FROM kokow_item_create_keys WHERE expires_at <= CURRENT_TIMESTAMP;\n";
  // The denied probe cannot view the fixture payload. In a disposable DB we
  // deliberately age one unrelated receipt and use the restricted purge role.
  adminSql("INSERT INTO kokow_item_create_keys (owner_id, request_key, request_name, expires_at) VALUES ('alice','expired-fixture','old',CURRENT_TIMESTAMP - INTERVAL '1 minute');\n", source);
  assert.equal(pg("psql", ["-XAtq"], source, roles.maintenance, passwords.maintenance, maintenanceSql), "1");
  pg("psql", ["-Xq", "-f", purge], source, roles.maintenance, passwords.maintenance);
  assert.equal(pg("psql", ["-XAtq"], source, roles.maintenance, passwords.maintenance, maintenanceSql), "0");
  assert.equal(adminSql("SELECT count(*) FROM kokow_item_create_keys WHERE request_key='staged-create';\n", source), "1");

  pg("pg_dump", ["--format=custom", "--no-owner", "--no-acl", "--file", backup], source, roles.release, passwords.release);
  makeDatabase(restored);
  pg("pg_restore", ["--exit-on-error", "--no-owner", "--no-acl", "--dbname", restored, backup],
    restored, roles.release, passwords.release);
  businessGrant(restored);
  const restoredRun = dbSecret("restore-runtime", restored, "runtime");
  await launch(candidate, restoredRun, rotated, async request => {
    const response = await request("GET", `/api/items/${itemId}`, undefined, secretMount(newToken));
    assert.equal(response.status, 200);
    assert.equal(JSON.parse(response.body).name, "staging rollout fixture");
    const replay = await request("POST", "/api/items", fixture, { ...secretMount(newToken),
      "content-type": "application/json", "idempotency-key": "staged-create" });
    assert.equal(replay.status, 201);
    assert.equal(String(JSON.parse(replay.body).id), itemId);
    const created = await request("POST", "/api/items", '{"name":"restore-write"}', { ...secretMount(newToken),
      "content-type": "application/json", "idempotency-key": "restored-write" });
    assert.equal(created.status, 201);
    assert.notEqual(String(JSON.parse(created.body).id), itemId);
  });
  steps.push("restricted maintenance purge, fresh DB backup restore, idempotent replay and next write");
} finally {
  const failures: unknown[] = [];
  for (const db of createdDbs.reverse()) {
    try { adminSql(`DROP DATABASE ${db};\n`); } catch (error) { failures.push(error); }
  }
  for (const role of createdRoles.reverse()) {
    try { adminSql(`DROP ROLE ${role};\n`); } catch (error) { failures.push(error); }
  }
  rmSync(temporary, { recursive: true, force: true });
  if (failures.length > 0) throw new AggregateError(failures, "Staging cleanup failed");
}
assert.equal(adminSql(`SELECT (SELECT count(*) FROM pg_database WHERE strpos(datname, '${prefix}')=1), (SELECT count(*) FROM pg_roles WHERE strpos(rolname, '${prefix}')=1);\n`), "0|0");
steps.push("no disposable databases, roles or secret files remain");
console.log(JSON.stringify({ scope: "isolated-loopback-staging", artifacts, checks: steps }, null, 2));
