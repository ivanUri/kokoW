import assert from "node:assert/strict";
import test from "node:test";
import { compareCrossFramework } from "../harness/cross-framework.ts";

test("cross-framework comparison requires at least two verified runs", () => {
  assert.equal(compareCrossFramework(["one"]).status, "NOT_RUN");
});
