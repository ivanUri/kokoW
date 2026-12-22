import { spawn, type ChildProcess } from "node:child_process";
import { createConnection } from "node:net";
import { setTimeout as delay } from "node:timers/promises";
import { freePort } from "../../../scripts/loopback.ts";

export type ManagedProcess = { child: ChildProcess; port: number; stderr: () => string; stop: () => Promise<{ code: number | null; signal: NodeJS.Signals | null; portReleased: boolean }> };

function listening(port: number): Promise<boolean> {
  return new Promise(resolve => {
    const socket = createConnection({ host: "127.0.0.1", port });
    socket.once("connect", () => { socket.destroy(); resolve(true); });
    socket.once("error", () => { socket.destroy(); resolve(false); });
    socket.setTimeout(250, () => { socket.destroy(); resolve(false); });
  });
}

async function portReleased(port: number): Promise<boolean> {
  for (let attempt = 0; attempt < 5; attempt++) {
    if (!(await listening(port))) return true;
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
    try { spawn("taskkill.exe", ["/PID", String(child.pid), "/T", "/F"], { windowsHide: true, stdio: "ignore" }); } catch { child.kill(); }
  } else {
    try { process.kill(-child.pid!, "SIGTERM"); } catch { child.kill("SIGTERM"); }
  }
}

export async function startProcess(binary: string, args: readonly string[], startupTimeoutMs: number, cwd: string): Promise<ManagedProcess> {
  const port = await freePort();
  const child = spawn(binary, [String(port), ...args], { cwd, stdio: ["ignore", "ignore", "pipe"], windowsHide: true, detached: process.platform !== "win32" });
  let errorText = "";
  child.stderr?.setEncoding("utf8").on("data", chunk => { errorText = (errorText + String(chunk)).slice(-16384); });
  const exit = exited(child);
  const deadline = Date.now() + startupTimeoutMs;
  try {
    // Do not probe with a disposable TCP/HTTP connection here. The native
    // Windows threaded transport keeps the first keep-alive connection in its
    // worker lifecycle; the scenario warm-up is the real protocol readiness
    // check and validates the expected route body.
    const startupGate = Date.now() + 500;
    while (Date.now() < deadline && Date.now() < startupGate) {
      if (child.exitCode !== null) throw new Error(`benchmark server exited during startup: ${errorText}`);
      await delay(100);
    }
    if (Date.now() >= deadline || child.exitCode !== null) throw new Error(`benchmark server process readiness timeout: ${errorText}`);
    return {
      child,
      port,
      stderr: () => errorText,
      stop: async () => {
        await killTree(child);
        const status = await Promise.race([exit, delay(5000, { code: null, signal: null } as { code: null; signal: null }, { ref: false })]);
        return { ...status, portReleased: await portReleased(port) };
      },
    };
  } catch (error) {
    await killTree(child);
    await Promise.race([exit, delay(2000, undefined, { ref: false })]);
    throw error;
  }
}
