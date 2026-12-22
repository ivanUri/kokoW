import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import test from "node:test";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { compareBaseline } from "../harness/regression.ts";

const manifest = {
  framework: "kokow",
  environment: {
    operatingSystem: { platform: "win32", arch: "x64" },
    cpu: { model: "test-cpu" },
    benchmark: { optimize: "ReleaseFast" },
  },
};

function observations(throughput: number, p95 = 1) {
  return [1, 2, 3].map(repeat => ({ workload: "http.plaintext", requestedConcurrency: 1, payloadBytes: 128, repeat, throughputPerSecond: throughput, latencyMs: { p95, p99: p95 * 1.2 }, transportErrors: 0, timeoutErrors: 0, validationFailures: [] }));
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
    assert.equal(result.status, "FAIL");
    assert.equal(result.rssRegression, true);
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
