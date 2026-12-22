import assert from "node:assert/strict";
import test from "node:test";
import { compareCrossFramework, measuredFrameworkCommit } from "../harness/cross-framework.ts";

test("cross-framework comparison requires at least two verified runs", () => {
  assert.equal(compareCrossFramework(["one"]).status, "NOT_RUN");
});

test("cross-framework evidence uses the measured KokoW source commit", () => {
  assert.equal(measuredFrameworkCommit({
    framework: "kokow",
    environment: { repository: { frameworkSha: "a".repeat(40) } },
    adapter: { upstream: { commit: "b".repeat(40) } },
  }), "a".repeat(40));
  assert.equal(measuredFrameworkCommit({
    framework: "httpz",
    environment: { repository: { frameworkSha: "a".repeat(40) } },
    adapter: { upstream: { commit: "b".repeat(40) } },
  }), "b".repeat(40));
});
