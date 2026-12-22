import assert from "node:assert/strict";
import test from "node:test";
import { validateResponse } from "../harness/validator.ts";

const reply = (body: string, status = 200, headers: Record<string, string> = {}) => ({ status, headers, body: Buffer.from(body), elapsedMs: 1 });

test("validator requires the complete response body", () => {
  assert.equal(validateResponse(reply("ok"), 200, "ok", 10).ok, true);
  assert.equal(validateResponse(reply("okay"), 200, "ok", 10).ok, false);
  assert.equal(validateResponse(reply("ok", 500), 200, "ok", 10).ok, false);
});

test("validator rejects an unbounded response", () => {
  const result = validateResponse(reply("0123456789"), 200, "0123456789", 4);
  assert.equal(result.ok, false);
  assert.match(result.reason!, /exceeded/);
});

test("validator enforces media type and declared headers", () => {
  const result = validateResponse(reply("ok", 200, { "content-type": "text/plain; charset=utf-8", "x-contract": "present" }), 200, "ok", 10, {
    expectedContentType: "text/plain",
    expectedHeaders: { "x-contract": "present" },
  });
  assert.equal(result.ok, true);
  assert.equal(validateResponse(reply("ok", 200, { "content-type": "application/json" }), 200, "ok", 10, { expectedContentType: "text/plain" }).ok, false);
  assert.equal(validateResponse(reply("ok", 200, { "content-type": "text/plain" }), 200, "ok", 10, { expectedHeaders: { "x-contract": "present" } }).ok, false);
});

test("validator checks content length and JSON semantics", () => {
  const valid = { status: 200, headers: { "content-length": "7", "content-type": "application/json" }, body: Buffer.from('{"ok":1}'), elapsedMs: 1 };
  assert.equal(validateResponse(valid, 200, '{"ok":1}', 32, { expectedContentType: "application/json", expectedJson: { ok: 1 } }).ok, false);
  const corrected = { ...valid, headers: { ...valid.headers, "content-length": "8" } };
  assert.equal(validateResponse(corrected, 200, '{"ok":1}', 32, { expectedContentType: "application/json", expectedJson: { ok: 1 } }).ok, true);
  assert.equal(validateResponse({ ...corrected, body: Buffer.from('{"ok":2}') }, 200, '{"ok":2}', 32, { expectedContentType: "application/json", expectedJson: { ok: 1 } }).ok, false);
});
