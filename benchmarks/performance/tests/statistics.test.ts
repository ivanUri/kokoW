import assert from "node:assert/strict";
import test from "node:test";
import { percentile, summarize } from "../harness/statistics.ts";

test("percentile uses nearest-rank semantics and preserves empty state", () => {
  assert.equal(percentile([], 0.95), null);
  assert.equal(percentile([1, 4, 2, 8], 0.5), 2);
  assert.equal(percentile([1, 4, 2, 8], 0.95), 8);
});

test("summary retains dispersion and all sample boundaries", () => {
  const result = summarize([1, 2, 3, 4]);
  assert.equal(result.count, 4);
  assert.equal(result.min, 1);
  assert.equal(result.max, 4);
  assert.equal(result.mean, 2.5);
  assert.equal(result.p95, 4);
  assert.ok(result.standardDeviation! > 1.11 && result.standardDeviation! < 1.12);
});
