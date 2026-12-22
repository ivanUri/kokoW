import { createHash } from "node:crypto";

export type Validation = { ok: boolean; reason?: string; expectedStatus: number; actualStatus: number; expectedBytes?: number; actualBytes: number };

export type HttpReply = { status: number; headers: Record<string, string | string[] | undefined>; body: Buffer; elapsedMs: number; firstByteMs?: number | null; chunkCount?: number; transferEncoding?: string };

export type ResponseContract = {
  expectedContentType?: string;
  expectedHeaders?: Record<string, string>;
  expectedJson?: Record<string, unknown>;
  expectedSha256?: string;
  streaming?: { requireChunked: boolean; minChunks: number };
};

function headerValue(reply: HttpReply, name: string): string | undefined {
  const value = reply.headers[name.toLowerCase()];
  if (Array.isArray(value)) return value.join(", ");
  return value;
}

function mediaType(value: string): string {
  return value.split(";", 1)[0].trim().toLowerCase();
}

export function validateResponse(
  reply: HttpReply,
  expectedStatus: number,
  expectedBody: string | Buffer | ((body: Buffer) => boolean),
  maxBytes: number,
  contract: ResponseContract = {},
): Validation {
  const expected = Buffer.isBuffer(expectedBody) ? expectedBody : typeof expectedBody === "string" ? Buffer.from(expectedBody) : undefined;
  if (reply.body.length > maxBytes) return { ok: false, reason: `response exceeded ${maxBytes} bytes`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length };
  if (reply.status !== expectedStatus) return { ok: false, reason: `expected status ${expectedStatus}, got ${reply.status}`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
  if (contract.expectedContentType) {
    const actual = headerValue(reply, "content-type");
    if (!actual || mediaType(actual) !== mediaType(contract.expectedContentType)) {
      return { ok: false, reason: `expected content-type ${contract.expectedContentType}, got ${actual ?? "missing"}`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
    }
  }
  const contentLength = headerValue(reply, "content-length");
  if (contentLength !== undefined && (!/^\d+$/.test(contentLength) || Number(contentLength) !== reply.body.length)) {
    return { ok: false, reason: `content-length ${contentLength} did not match received body length ${reply.body.length}`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
  }
  for (const [name, expectedValue] of Object.entries(contract.expectedHeaders ?? {})) {
    const actual = headerValue(reply, name);
    if (actual?.toLowerCase() !== expectedValue.toLowerCase()) {
      return { ok: false, reason: `expected header ${name}: ${expectedValue}, got ${actual ?? "missing"}`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
    }
  }
  if (contract.expectedJson) {
    let actual: unknown;
    try { actual = JSON.parse(reply.body.toString("utf8")); } catch { actual = undefined; }
    if (JSON.stringify(actual) !== JSON.stringify(contract.expectedJson)) {
      return { ok: false, reason: "JSON response semantics did not match the workload contract", expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
    }
  }
  if (contract.expectedSha256) {
    const actual = createHash("sha256").update(reply.body).digest("hex");
    if (actual !== contract.expectedSha256) return { ok: false, reason: `response SHA-256 ${actual} did not match expected ${contract.expectedSha256}`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
  }
  if (contract.streaming) {
    if (contract.streaming.requireChunked && !reply.transferEncoding?.toLowerCase().includes("chunked")) {
      return { ok: false, reason: "streaming response did not use chunked transfer encoding", expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
    }
    if ((reply.chunkCount ?? 0) < contract.streaming.minChunks) {
      return { ok: false, reason: `streaming response delivered ${reply.chunkCount ?? 0} chunk(s), expected at least ${contract.streaming.minChunks}`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
    }
    if (reply.firstByteMs === null) {
      return { ok: false, reason: "streaming response did not deliver a first byte", expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
    }
  }
  const bodyOk = expected ? reply.body.equals(expected) : (expectedBody as (body: Buffer) => boolean)(reply.body);
  if (!bodyOk) return { ok: false, reason: "complete response body did not match the workload contract", expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
  return { ok: true, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
}

export function validateJsonBody(reply: HttpReply, expectedStatus: number, expected: Record<string, unknown>): Validation {
  const base = validateResponse(reply, expectedStatus, body => {
    try {
      return JSON.stringify(JSON.parse(body.toString("utf8"))) === JSON.stringify(expected);
    } catch {
      return false;
    }
  }, 2 * 1024 * 1024);
  return base;
}
