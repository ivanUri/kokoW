import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { validateRunEvidence, verifyChecksums } from "../harness/evidence.ts";

const hash = (value: string) => createHash("sha256").update(value).digest("hex");

function fixture(): string {
  const directory = mkdtempSync(join(tmpdir(), "kokow-evidence-"));
  mkdirSync(join(directory, "raw"));
  const files: Record<string, string> = {
    "manifest.json": JSON.stringify({
      schemaVersion: 1,
      framework: "kokow",
      status: "PASS",
      adapter: { id: "kokow", upstream: { commit: "a".repeat(40) }, contract: { workloadContractVersion: 4 } },
    }),
    "configuration.json": "{}",
    "effective-config.json": "{}",
    "environment.json": JSON.stringify({
      repository: { dirty: false },
      benchmark: { workloadContractVersion: 4 },
      binary: { path: "C:\\old-machine\\kokow-perf-server.exe", sha256: hash("captured binary") },
    }),
    "framework-versions.json": "{}",
    "raw/http.json": JSON.stringify([{ requestsAttempted: 1, successful: 1, failed: 0, cancelled: 0, pending: 0, outcomeInvariant: true }]),
    "raw/resource-samples.csv": "at,rss\n",
    "validation.json": "{}",
    "summary.json": JSON.stringify({ status: "PASS" }),
    "commands.json": "{}",
    "comparison.json": "{}",
  };
  for (const [name, content] of Object.entries(files)) {
    const path = join(directory, name);
    writeFileSync(path, content);
  }
  const checksums = Object.entries(files).map(([name, content]) => `${hash(content)}  ${name}`).join("\n") + "\n";
  writeFileSync(join(directory, "checksums.sha256"), checksums);
  return directory;
}

test("historical evidence does not depend on the original absolute binary path", () => {
  const directory = fixture();
  try {
    const result = validateRunEvidence(directory, 1);
    assert.equal(result.ok, true, result.errors.join("; "));
    assert.equal(result.checksumVerified, true);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

test("checksum verification rejects duplicates, traversal and unlisted artifacts", () => {
  const directory = fixture();
  try {
    const checksumsPath = join(directory, "checksums.sha256");
    const original = readFileSync(checksumsPath, "utf8");

    writeFileSync(checksumsPath, original + original.split(/\r?\n/)[0] + "\n");
    assert.equal(verifyChecksums(directory).ok, false);

    writeFileSync(checksumsPath, original + `${"0".repeat(64)}  ../outside.json\n`);
    assert.equal(verifyChecksums(directory).ok, false);

    writeFileSync(checksumsPath, original);
    writeFileSync(join(directory, "unlisted.json"), "changed");
    assert.equal(verifyChecksums(directory).ok, false);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});
