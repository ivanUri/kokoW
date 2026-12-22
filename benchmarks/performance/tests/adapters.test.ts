import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import test from "node:test";

const root = process.cwd();
const adapterRoot = join(root, "benchmarks", "performance", "adapters");
const contract = JSON.parse(readFileSync(join(adapterRoot, "workload-contract.json"), "utf8")) as { version: number; routes: { path: string }[] };
const expectedRoutes = new Set(contract.routes.map(route => route.path));

test("adapter manifests are pinned and contract-shaped", () => {
  assert.equal(contract.version, 4);
  const directories = readdirSync(adapterRoot, { withFileTypes: true }).filter(entry => entry.isDirectory()).map(entry => entry.name).sort();
  assert.deepEqual(directories, ["httpz", "jetzig", "kokow", "tokamak", "zap", "zinc", "zzz"]);
  for (const id of directories) {
    const path = join(adapterRoot, id, "adapter.json");
    assert.ok(existsSync(path), `${id} must have adapter.json`);
    const manifest = JSON.parse(readFileSync(path, "utf8"));
    assert.equal(manifest.schemaVersion, 1, id);
    assert.equal(manifest.id, id, id);
    assert.match(manifest.upstream.commit, /^[0-9a-f]{40}$/, id);
    assert.equal(manifest.contract.workloadContractVersion, 4, id);
    assert.ok(Array.isArray(manifest.contract.routes), id);
    assert.ok(Array.isArray(manifest.contract.unsupportedWorkloads), id);
    if (manifest.status === "IMPLEMENTED" || manifest.status === "IMPLEMENTED_PENDING_VERIFICATION" || manifest.status === "BLOCKED") {
      assert.deepEqual(new Set(manifest.contract.routes), expectedRoutes, `${id} route contract`);
    }
    assert.ok(["IMPLEMENTED", "IMPLEMENTED_PENDING_VERIFICATION", "BLOCKED", "NOT_SUPPORTED"].includes(manifest.status), id);
    assert.ok(["VERIFIED", "NOT_RUN", "BLOCKED"].includes(manifest.evidence.state), id);
    assert.equal(typeof manifest.commands.build, "string", id);
    assert.equal(typeof manifest.commands.run, "string", id);
    assert.equal(typeof manifest.commands.verify, "string", id);
  }
});
