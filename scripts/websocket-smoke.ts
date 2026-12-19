import assert from "node:assert/strict";
import { createConnection } from "node:net";
import { executable, withServer } from "./loopback.ts";

const binary = executable(process.cwd(), "kokow-ws-demo");
const handshake = "GET /socket HTTP/1.1\r\nHost: localhost\r\nConnection: keep-alive, Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: koko.echo\r\nOrigin: https://example.test\r\nAuthorization: Bearer websocket-demo-fixture\r\n\r\n";
function masked(op: number, payload: Buffer) {
  const key = Buffer.from([1, 2, 3, 4]);
  return Buffer.concat([Buffer.from([0x80 | op, 0x80 | payload.length]), key, Buffer.from(payload.map((byte, i) => byte ^ key[i % 4]))]);
}
function wire(port: number, bytes: Buffer | string): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const socket = createConnection({ host: "127.0.0.1", port });
    const chunks: Buffer[] = [];
    socket.on("connect", () => socket.write(bytes));
    socket.on("data", chunk => chunks.push(chunk));
    socket.on("end", () => resolve(Buffer.concat(chunks)));
    socket.on("error", reject);
    socket.setTimeout(4000, () => socket.destroy(new Error("WebSocket wire timeout")));
  });
}
await withServer(binary, async (_, port) => {
  const cases = [
    [handshake.replace("Authorization: Bearer websocket-demo-fixture\r\n", ""), "401 Unauthorized"],
    [handshake.replace("https://example.test", "https://evil.test"), "403 Forbidden"],
    [handshake.replace("koko.echo", "unknown"), "400 Bad Request"],
    [handshake.replace("Version: 13", "Version: 12"), "426 Upgrade Required"],
    [handshake.replace("Connection: keep-alive, Upgrade", "Connection: keep-alive"), "400 Bad Request"],
    [handshake.replace("Sec-WebSocket-Key:", "Sec-WebSocket-Key: invalid\r\nSec-WebSocket-Key:"), "400 Bad Request"],
  ] as const;
  for (const [request, status] of cases) { const observed = (await wire(port, request)).toString(); assert(observed.includes(status), status + ": " + observed); console.log("PASS " + status); }
  const reply = await wire(port, Buffer.concat([
    Buffer.from(handshake),
    masked(9, Buffer.from("p")),
    masked(1, Buffer.from("hello")),
    masked(8, Buffer.from([3, 232])),
  ]));
  const index = reply.indexOf("\r\n\r\n");
  assert(index >= 0);
  const header = reply.subarray(0, index).toString().toLowerCase();
  assert(header.includes("101 switching protocols"));
  assert(header.includes("sec-websocket-accept: s3pplmbitxaq9kygzzhzrbk+xoo=".toLowerCase()));
  assert(header.includes("sec-websocket-protocol: koko.echo"));
  assert.deepEqual(reply.subarray(index + 4), Buffer.from([0x8a, 1, 0x70, 0x81, 5, 104, 101, 108, 108, 111, 0x88, 2, 3, 232]));
  console.log("PASS: 6 rejected upgrades; real TCP 101, masked ping/text/close and buffered frame handoff");
});
