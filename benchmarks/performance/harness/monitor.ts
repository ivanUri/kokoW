import { spawn } from "node:child_process";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";

export type ResourceSample = { at: string; monotonicMs: number; rssBytes: number | string; cpuPercent: number | string; source: string };
export type MonitorResult = { samples: ResourceSample[]; stopOverheadMs: number };

export function monitor(pid: number, intervalMs = 250, enabled = true) {
  if (!enabled) return { stop: async (): Promise<MonitorResult> => ({ samples: [], stopOverheadMs: 0 }) };
  const workerPath = fileURLToPath(new URL("./monitor-worker.ts", import.meta.url));
  const stripTypes = process.execArgv.filter(argument => argument === "--experimental-strip-types" || argument === "--no-warnings");
  const worker = spawn(process.execPath, [...stripTypes, workerPath, String(pid), String(intervalMs)], { stdio: ["pipe", "pipe", "ignore"], windowsHide: true });
  const samples: ResourceSample[] = [];
  let buffer = "";
  worker.stdout?.setEncoding("utf8").on("data", chunk => {
    buffer += String(chunk);
    while (true) {
      const newline = buffer.indexOf("\n");
      if (newline < 0) break;
      const line = buffer.slice(0, newline).trim();
      buffer = buffer.slice(newline + 1);
      if (!line) continue;
      try { samples.push(JSON.parse(line) as ResourceSample); } catch { /* malformed worker output is excluded from evidence */ }
    }
  });
  const closed = new Promise<void>(resolve => worker.once("close", () => resolve()));
  return {
    stop: async (): Promise<MonitorResult> => {
      const started = performance.now();
      if (worker.exitCode === null) {
        worker.stdin?.write("stop\n");
        worker.stdin?.end();
        await Promise.race([closed, new Promise(resolve => setTimeout(resolve, 3000))]);
        if (worker.exitCode === null) worker.kill();
      }
      if (buffer.trim()) {
        try { samples.push(JSON.parse(buffer.trim()) as ResourceSample); } catch { /* ignore incomplete line */ }
      }
      return { samples, stopOverheadMs: performance.now() - started };
    },
  };
}
