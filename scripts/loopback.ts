/** Shared real HTTP test harness. Node is tooling only; the server is native Zig. */
import { spawn } from "node:child_process";
import { request as httpRequest, type IncomingHttpHeaders, type OutgoingHttpHeaders } from "node:http";
import { createServer } from "node:net";
import { setTimeout as delay } from "node:timers/promises";
import { join } from "node:path";

export type Reply = { status: number; headers: IncomingHttpHeaders; body: string };
export type Call = (method: string, path: string, body?: string, headers?: OutgoingHttpHeaders) => Promise<Reply>;
export type ServerOptions = { cwd?: string; quiet?: boolean; readyStatus?: number; env?: NodeJS.ProcessEnv; requireCleanExit?: boolean; args?: readonly string[] };

export function executable(project: string, name: string): string {
  return join(project, "zig-out", "bin", name + (process.platform === "win32" ? ".exe" : ""));
}

export async function freePort(): Promise<number> {
  const probe = createServer();
  return new Promise((resolve, reject) => {
    probe.once("error", reject);
    probe.listen(0, "127.0.0.1", () => {
      const address = probe.address();
      if (!address || typeof address === "string") {
        probe.close();
        reject(new Error("Unable to allocate an HTTP test port"));
        return;
      }
      probe.close(error => error ? reject(error) : resolve(address.port));
    });
  });
}

function call(port: number): Call {
  return (method, path, body, headers = {}) => new Promise((resolve, reject) => {
    const req = httpRequest({
      hostname: "127.0.0.1", port, method, path, agent: false,
      headers: { ...(body === undefined ? {} : { "content-length": Buffer.byteLength(body) }), ...headers },
    }, res => {
      const chunks: Buffer[] = [];
      let size = 0;
      res.on("data", (chunk: Buffer) => {
        size += chunk.length;
        if (size > 1024 * 1024) {
          res.destroy(new Error("Unexpectedly large test response"));
          return;
        }
        chunks.push(chunk);
      });
      res.on("error", reject);
      res.on("end", () => resolve({ status: res.statusCode ?? 0, headers: res.headers, body: Buffer.concat(chunks).toString("utf8") }));
    });
    req.on("error", reject);
    req.setTimeout(3000, () => req.destroy(new Error("HTTP test timed out")));
    req.end(body);
  });
}

export async function withServer<T>(binary: string, run: (request: Call, port: number, pid: number) => Promise<T>, options: ServerOptions = {}): Promise<T> {
  const port = await freePort();
  const request = call(port);
  let failed: Error | undefined;
  const child = spawn(binary, [String(port), ...options.args ?? []], {
    stdio: options.quiet ? "ignore" : ["ignore", "ignore", "pipe"],
    cwd: options.cwd,
    env: options.env,
  });
  let stderr = "";
  child.stderr?.setEncoding("utf8").on("data", (chunk: string) => { stderr = (stderr + chunk).slice(-8192); });
  let closed = false;
  let passed = false;
  const exit = new Promise<{ code: number | null; signal: NodeJS.Signals | null }>(resolve => {
    child.once("error", error => { failed = error; });
    child.once("close", (code, signal) => { closed = true; resolve({ code, signal }); });
  });
  try {
    const deadline = Date.now() + 15000;
    for (;;) {
      if (failed) throw failed;
      if (closed) throw new Error(`Server exited before readiness: ${stderr}`);
      try {
        if ((await request("GET", "/health")).status === (options.readyStatus ?? 200)) break;
      } catch {
        // A server still starting may refuse the connection.
      }
      if (Date.now() >= deadline) throw new Error(`Server readiness timeout: ${stderr}`);
      await delay(100);
    }
    const result = await run(request, port, child.pid!);
    passed = true;
    return result;
  } finally {
    if (!closed) child.kill();
    // Unref the bounded timer so successful tests do not wait 5 seconds.
    const grace = options.requireCleanExit ? 20_000 : 5000;
    const terminated = await Promise.race([exit.then(() => true), delay(grace, false, { ref: false })]);
    if (!terminated) {
      // Windows does not implement POSIX signal semantics; kill() still
      // terminates the child process there. Unix keeps SIGKILL for a stuck
      // native server so the CI job cannot leak a listener.
      child.kill(process.platform === "win32" ? undefined : "SIGKILL");
      await exit;
    }
    if (passed && options.requireCleanExit) {
      const status = await exit;
      if (!terminated || status.code !== 0 || status.signal !== null)
        throw new Error(`Server did not exit gracefully: ${JSON.stringify(status)}`);
    }
  }
}
