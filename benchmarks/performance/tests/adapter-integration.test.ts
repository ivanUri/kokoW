import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";

const root = resolve(fileURLToPath(new URL("../../../", import.meta.url)));

test("httpz adapter executes the shared build/serve/measure/evidence pipeline", () => {
  const parent = mkdtempSync(join(tmpdir(), "kokow-adapter-integration-"));
  const output = join(parent, "run");
  try {
    const raw = execFileSync(process.execPath, [
      "--experimental-strip-types",
      join(root, "benchmarks", "performance", "harness", "runner.ts"),
      "--framework", "httpz",
      "--profile", "quick",
      "--workload", "http.plaintext",
      "--duration", "150",
      "--warmup", "100",
      "--repeats", "1",
      "--concurrency", "1",
      "--monitoring", "off",
      "--max-load-cpu", "500",
      "--output", output,
    ], { cwd: root, encoding: "utf8", timeout: 120_000, windowsHide: true });
    const result = JSON.parse(raw) as { status: string; runDir: string };
    assert.equal(result.status, "PASS", raw);
    assert.equal(result.runDir, output);
    for (const file of ["manifest.json", "configuration.json", "environment.json", "framework-versions.json", "raw/http.json", "raw/resource-samples.csv", "validation.json", "evidence-validation.json", "summary.json", "commands.json", "comparison.json", "checksums.sha256"]) {
      assert.ok(existsSync(join(output, file)), `missing adapter artifact ${file}`);
    }
    const evidence = JSON.parse(readFileSync(join(output, "evidence-validation.json"), "utf8")) as { ok: boolean; checksumVerified: boolean };
    assert.equal(evidence.ok, true);
    assert.equal(evidence.checksumVerified, true);
    const summary = JSON.parse(readFileSync(join(output, "summary.json"), "utf8")) as { status: string; observations: Array<{ successful: number; failed: number; outcomeInvariant: boolean }> };
    assert.equal(summary.status, "PASS");
    assert.ok(summary.observations.length > 0);
    assert.ok(summary.observations.every(row => row.successful > 0 && row.failed === 0 && row.outcomeInvariant));
  } finally {
    rmSync(parent, { recursive: true, force: true });
  }
});
