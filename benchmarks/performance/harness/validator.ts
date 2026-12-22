export type Validation = { ok: boolean; reason?: string; expectedStatus: number; actualStatus: number; expectedBytes?: number; actualBytes: number };

export type HttpReply = { status: number; headers: Record<string, string | string[] | undefined>; body: Buffer; elapsedMs: number };

export function validateResponse(reply: HttpReply, expectedStatus: number, expectedBody: string | Buffer | ((body: Buffer) => boolean), maxBytes: number): Validation {
  const expected = Buffer.isBuffer(expectedBody) ? expectedBody : typeof expectedBody === "string" ? Buffer.from(expectedBody) : undefined;
  if (reply.body.length > maxBytes) return { ok: false, reason: `response exceeded ${maxBytes} bytes`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length };
  if (reply.status !== expectedStatus) return { ok: false, reason: `expected status ${expectedStatus}, got ${reply.status}`, expectedStatus, actualStatus: reply.status, actualBytes: reply.body.length, expectedBytes: expected?.length };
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
