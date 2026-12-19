// Actual process signal plus idle keep-alive channel; no production service touched.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createConnection, createServer } from "node:net";
import { setTimeout as delay } from "node:timers/promises";
import { executable } from "./loopback.ts";

if (process.platform === "win32") {
  console.log("SKIP POSIX supervisor signal smoke on Windows; native bridge and controller tests run separately");
  process.exit(0);
}
const probe = createServer();
const port = await new Promise<number>((resolve, reject) => {
  probe.once("error", reject);
  probe.listen(0, "127.0.0.1", () => {
    const address = probe.address();
    assert(address && typeof address !== "string");
    probe.close(error => error ? reject(error) : resolve(address.port));
  });
});
const processHandle = spawn(executable(process.cwd(), "kokow-demo"), [String(port)], { stdio: ["ignore", "ignore", "pipe"] });
let closed = false;
let diagnostic = "";
processHandle.stderr?.on("data", chunk => { diagnostic = (diagnostic + chunk).slice(-8192); });
const exit = new Promise<{ code: number | null, signal: string | null }>((resolve, reject) => {
  processHandle.once("error", reject);
  processHandle.once("close", (code, signal) => { closed = true; resolve({ code, signal }); });
});
let socket: ReturnType<typeof createConnection> | undefined;
try {
  for (let i = 0; i < 150; i++) {
    try {
      const response = await fetch(`http://127.0.0.1:${port}/health`);
      if (response.ok) break;
    } catch { /* startup */ }
    if (closed || i === 149) throw new Error(`Server did not start: ${diagnostic}`);
    await delay(50);
  }
  socket = createConnection({ host: "127.0.0.1", port });
  await new Promise<void>((resolve, reject) => {
    let data = "";
    socket!.on("error", reject);
    socket!.on("data", chunk => {
      data += chunk.toString();
      if (data.includes('{"status":"ok"}')) resolve();
    });
    socket!.setTimeout(3000, () => reject(new Error("Keep-alive request timeout")));
    socket!.on("connect", () => socket!.write("GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n"));
  });
  assert(processHandle.kill("SIGTERM"));
  const result = await Promise.race([exit, delay(5000, null, { ref: false })]);
  assert.deepEqual(result, { code: 0, signal: null }, diagnostic);
  console.log("PASS SIGTERM: idle keep-alive interrupted by drain budget, process returned normally");
} finally {
  socket?.destroy();
  if (!closed) processHandle.kill("SIGKILL");
  await exit;
}
