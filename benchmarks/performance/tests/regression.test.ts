import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import test from "node:test";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { compareBaseline } from "../harness/regression.ts";

const manifest = {
  framework: "kokow",
  environment: {
    operatingSystem: { platform: "win32", release: "test-release", arch: "x64" },
    cpu: { model: "test-cpu", logicalCores: 8, physicalCores: "NOT_MEASURED" },
    toolchain: { node: "v24.0.0", zig: "0.17.1" },
    repository: { dependencyManifestSha256: "dependency-sha" },
    benchmark: { optimize: "ReleaseFast", workerCount: "1", topology: "loopback", workloadContractVersion: 3, configuration: { workloads: ["http.plaintext"], concurrency: [1], payloadBytes: [128], repeats: 3, monitoring: "on", mode: "closed" } },
  },
};

function observations(throughput: number, p95 = 1) {
  return [1, 2, 3].map(repeat => ({ workload: "http.plaintext", requestedConcurrency: 1, payloadBytes: 128, repeat, throughputPerSecond: throughput, latencyMs: { p95, p99: p95 * 1.2 }, requestsAttempted: 100, errorRate: 0, transportErrors: 0, timeoutErrors: 0, validationFailures: [] }));
}

function withBaseline(run: (path: string) => void, baselineObservations = observations(100), peakRssBytes = 100) {
  const path = mkdtempSync(join(tmpdir(), "kokow-regression-"));
  try {
    writeFileSync(join(path, "summary.json"), JSON.stringify({ observations: baselineObservations, resourceSummary: { peakRssBytes } }));
    writeFileSync(join(path, "manifest.json"), JSON.stringify(manifest));
    run(path);
  } finally {
    rmSync(path, { recursive: true, force: true });
  }
}

function summary(throughput: number, peakRssBytes = 100) {
  return { observations: observations(throughput), resourceSummary: { peakRssBytes } };
}

test("regression comparison passes a stable compatible run", () => {
  withBaseline(path => assert.equal(compareBaseline(summary(100), path, manifest).status, "PASS"));
});

test("regression comparison fails a throughput or RSS regression", () => {
  withBaseline(path => {
    const result = compareBaseline(summary(90, 106), path, manifest);
    assert.equal(result.status, "REGRESSION");
    assert.equal(result.rssRegression, true);
  });
});

test("regression comparison rejects an asymmetric workload set", () => {
  withBaseline(path => {
    const result = compareBaseline({ observations: [...observations(100), { ...observations(100)[0], workload: "http.json" }], resourceSummary: { peakRssBytes: 100 } }, path, manifest);
    assert.equal(result.status, "INVALID");
  });
});

test("regression comparison rejects a changed effective contract", () => {
  withBaseline(path => {
    const changed = { ...manifest, environment: { ...manifest.environment, benchmark: { ...manifest.environment.benchmark, configuration: { ...manifest.environment.benchmark.configuration, monitoring: "off" } } } };
    const result = compareBaseline(summary(100), path, changed);
    assert.equal(result.status, "INVALID");
  });
});

test("regression comparison marks noisy repetitions inconclusive", () => {
  withBaseline(path => {
    const result = compareBaseline({ observations: observations(100).map((row, index) => ({ ...row, throughputPerSecond: index === 1 ? 140 : 100 })), resourceSummary: { peakRssBytes: 100 } }, path, manifest);
    assert.equal(result.status, "INCONCLUSIVE");
  });
});

test("regression comparison does not pass without enough evidence", () => {
  withBaseline(path => {
    const result = compareBaseline({ observations: observations(100).slice(0, 1), resourceSummary: { peakRssBytes: 100 } }, path, manifest);
    assert.equal(result.status, "INCONCLUSIVE");
  });
});
