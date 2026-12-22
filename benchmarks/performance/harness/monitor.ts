import { spawn } from "node:child_process";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";

export type ResourceSample = { at: string; monotonicMs: number; rssBytes: number | string; cpuPercent: number | string; source: string };
export type MonitorResult = { samples: ResourceSample[]; stopOverheadMs: number; workerStatus: "disabled" | "running" | "stopped" | "timeout" | "failed"; malformedLines: number; limitExceeded: boolean };

export function monitor(pid: number, intervalMs = 250, enabled = true, maxRssBytes?: number, onLimitExceeded?: () => void) {
  if (!enabled) return { stop: async (): Promise<MonitorResult> => ({ samples: [], stopOverheadMs: 0, workerStatus: "disabled", malformedLines: 0, limitExceeded: false }) };
  const workerPath = fileURLToPath(new URL("./monitor-worker.ts", import.meta.url));
  const stripTypes = process.execArgv.filter(argument => argument === "--experimental-strip-types" || argument === "--no-warnings");
  const worker = spawn(process.execPath, [...stripTypes, workerPath, String(pid), String(intervalMs), String(maxRssBytes ?? 0)], { stdio: ["pipe", "pipe", "ignore"], windowsHide: true });
  const samples: ResourceSample[] = [];
  let buffer = "";
  let malformedLines = 0;
  let limitExceeded = false;
  let workerStatus: MonitorResult["workerStatus"] = "running";
  worker.stdout?.setEncoding("utf8").on("data", chunk => {
    buffer += String(chunk);
    while (true) {
      const newline = buffer.indexOf("\n");
      if (newline < 0) break;
      const line = buffer.slice(0, newline).trim();
      buffer = buffer.slice(newline + 1);
      if (!line) continue;
      try {
        const parsed = JSON.parse(line) as ResourceSample & { kind?: string; limitExceeded?: boolean };
        if (parsed.kind === "rss-limit") {
          limitExceeded = true;
          onLimitExceeded?.();
        } else if (parsed.at) {
          samples.push(parsed);
          if (parsed.limitExceeded) {
            limitExceeded = true;
            onLimitExceeded?.();
          }
        }
      } catch { malformedLines++; }
    }
  });
  const closed = new Promise<void>(resolve => worker.once("close", (code, signal) => {
    workerStatus = code === 0 || signal === "SIGTERM" ? "stopped" : "failed";
    resolve();
  }));
  return {
    stop: async (): Promise<MonitorResult> => {
      const started = performance.now();
      if (worker.exitCode === null) {
        worker.stdin?.write("stop\n");
        worker.stdin?.end();
        await Promise.race([closed, new Promise(resolve => setTimeout(resolve, 3000))]);
        if (worker.exitCode === null) {
          workerStatus = "timeout";
          worker.kill();
        }
      }
      if (buffer.trim()) {
        try {
          const parsed = JSON.parse(buffer.trim()) as ResourceSample;
          if (parsed.at) samples.push(parsed);
        } catch { malformedLines++; }
      }
      return { samples, stopOverheadMs: performance.now() - started, workerStatus, malformedLines, limitExceeded };
    },
  };
}
