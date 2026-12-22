import { spawn, type ChildProcess } from "node:child_process";
import { createConnection } from "node:net";
import { performance } from "node:perf_hooks";
import { setTimeout as delay } from "node:timers/promises";
import { freePort } from "../../../scripts/loopback.ts";

export type ManagedProcess = {
  child: ChildProcess;
  port: number;
  spawnMs: number;
  listenMs: number;
  stderr: () => string;
  forceStop: () => Promise<void>;
  stop: () => Promise<{ code: number | null; signal: NodeJS.Signals | null; portReleased: boolean; cleanupTimedOut: boolean }>;
};

export type StartProcessOptions = {
  environment?: Record<string, string>;
  readinessHost?: string;
  cleanup?: { killTree?: boolean; timeoutMs?: number; portReleaseTimeoutMs?: number };
};

function listening(host: string, port: number): Promise<boolean> {
  return new Promise(resolve => {
    const socket = createConnection({ host, port });
    socket.once("connect", () => { socket.destroy(); resolve(true); });
    socket.once("error", () => { socket.destroy(); resolve(false); });
    socket.setTimeout(250, () => { socket.destroy(); resolve(false); });
  });
}

async function portReleased(port: number, timeoutMs: number, host = "127.0.0.1"): Promise<boolean> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (!(await listening(host, port))) return true;
    await delay(100);
  }
  return false;
}

function exited(child: ChildProcess): Promise<{ code: number | null; signal: NodeJS.Signals | null }> {
  return new Promise(resolve => child.once("close", (code, signal) => resolve({ code, signal })));
}

async function killTree(child: ChildProcess): Promise<void> {
  if (child.exitCode !== null || child.signalCode !== null) return;
  if (process.platform === "win32" && child.pid) {
    try {
      await new Promise<void>(resolve => {
        const killer = spawn("taskkill.exe", ["/PID", String(child.pid), "/T", "/F"], { windowsHide: true, stdio: "ignore" });
        killer.once("close", () => resolve());
        killer.once("error", () => resolve());
      });
    } catch { child.kill(); }
  } else {
    try { process.kill(-child.pid!, "SIGTERM"); } catch { child.kill("SIGTERM"); }
  }
}

export async function startProcess(binary: string, args: readonly string[], startupTimeoutMs: number, cwd: string, options: StartProcessOptions = {}): Promise<ManagedProcess> {
  const port = await freePort();
  const spawnStarted = performance.now();
  const runtimeArgs = args.map(arg => arg.replaceAll("{port}", String(port)));
  const child = spawn(binary, runtimeArgs, { cwd, env: { ...process.env, ...(options.environment ?? {}) }, stdio: ["ignore", "ignore", "pipe"], windowsHide: true, detached: process.platform !== "win32" });
  let errorText = "";
  child.stderr?.setEncoding("utf8").on("data", chunk => { errorText = (errorText + String(chunk)).slice(-16384); });
  const exit = exited(child);
  const deadline = Date.now() + startupTimeoutMs;
  let spawnMs: number | null = null;
  try {
    await new Promise<void>((resolve, reject) => {
      child.once("spawn", () => { spawnMs = performance.now() - spawnStarted; resolve(); });
      child.once("error", reject);
    });
    let listenMs: number | null = null;
    while (Date.now() < deadline) {
      if (child.exitCode !== null) throw new Error(`benchmark server exited during startup: ${errorText}`);
      if (await listening(options.readinessHost ?? "127.0.0.1", port)) {
        listenMs = performance.now() - spawnStarted;
        break;
      }
      await delay(100);
    }
    if (listenMs === null || child.exitCode !== null) throw new Error(`benchmark server listen timeout: ${errorText}`);
    let stopPromise: Promise<{ code: number | null; signal: NodeJS.Signals | null; portReleased: boolean; cleanupTimedOut: boolean }> | undefined;
    const forceStop = async () => {
      if (options.cleanup?.killTree !== false) await killTree(child);
      else if (child.exitCode === null && child.signalCode === null) child.kill("SIGTERM");
    };
    const stop = async () => {
      if (stopPromise) return stopPromise;
      stopPromise = (async () => {
        await forceStop();
        const status = await Promise.race([
          exit.then(value => ({ ...value, cleanupTimedOut: false })),
          delay(options.cleanup?.timeoutMs ?? 5000, { code: null, signal: null, cleanupTimedOut: true } as { code: null; signal: null; cleanupTimedOut: true }, { ref: false }),
        ]);
        return { ...status, portReleased: await portReleased(port, options.cleanup?.portReleaseTimeoutMs ?? 5000, options.readinessHost ?? "127.0.0.1") };
      })();
      return stopPromise;
    };
    return {
      child,
      port,
      spawnMs: spawnMs ?? performance.now() - spawnStarted,
      listenMs,
      stderr: () => errorText,
      forceStop,
      stop,
    };
  } catch (error) {
    await killTree(child);
    await Promise.race([exit, delay(2000, undefined, { ref: false })]);
    throw error;
  }
}
