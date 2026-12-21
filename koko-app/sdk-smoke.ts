/** Run against a disposable KokoB directory with no product data. */
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { executable, withServer } from "../scripts/loopback.ts";
import { KokoAppServiceClient, KokoWApiError } from "./generated/health.ts";

const bearer = randomBytes(32).toString("hex");
const project = fileURLToPath(new URL("./", import.meta.url));
const binary = executable(project, "api");
const storagePath = mkdtempSync(join(tmpdir(), "kokow-app-smoke-"));
const env: NodeJS.ProcessEnv = {
  ...process.env,
  KOKOW_HOST: "127.0.0.1",
  KOKOW_APP_BEARER: bearer,
  KOKOW_ENV: "development",
  KOKOW_STORAGE_PATH: storagePath,
};
delete env.KOKOW_APP_BEARER_FILE;
const options = { cwd: project, env };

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
      JSON.parse(readFileSync(new URL("generated/api.openapi.json", import.meta.url), "utf8")));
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
    assert.equal((await client.getItem(createdId)).name, "Updated smoke");
    assert.equal(await client.deleteItem(createdId), undefined);
    fixtures.delete(createdId);
    await assert.rejects(() => client.getItem(createdId), status(404, "not_found"));
    assert.equal((await request("GET", "/ready")).status, 200);
  }, options);
  execFileSync(binary, ["audit-prune", "30"], { cwd: project, env, stdio: "inherit", timeout: 8000 });
} finally {
  if (fixtures.size !== 0) {
    await withServer(binary, async (_request, port) => {
      const client = new KokoAppServiceClient({ baseUrl: `http://127.0.0.1:${port}`, bearerToken: bearer });
      for (const id of fixtures)
        await client.deleteItem(id).catch(error => { if (!status(404)(error)) throw error; });
    }, options);
  }
  rmSync(storagePath, { recursive: true, force: true });
}
console.log("koko-app generated SDK CRUD, pagination, auth, validation, HEAD/204, restart and KokoB audit inspection PASS");
