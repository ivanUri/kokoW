/** Repeated matched HTTP/1 workloads. JSON output is suitable for CI artifacts. */
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { cpus, release } from "node:os";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { executable, withServer } from "../scripts/loopback.ts";

const { values } = parseArgs({ options: {
  iterations: { type: "string", default: "400" },
  concurrency: { type: "string", default: "16" },
  warmup: { type: "string", default: "48" },
  repeats: { type: "string", default: "4" },
  optimize: { type: "string", default: "ReleaseFast" },
  output: { type: "string" },
} });
function integer(value: string, low: number, high: number) {
  const parsed = Number(value);
  if (!Number.isInteger(parsed) || parsed < low || parsed > high)
    throw new Error(`Expected an integer in [${low}, ${high}]`);
  return parsed;
}
const iterations = integer(values.iterations, 1, 50_000);
const concurrency = integer(values.concurrency, 1, 64);
const warmup = integer(values.warmup, 1, 5000);
const repeats = integer(values.repeats, 2, 20);
const binary = executable(fileURLToPath(new URL("../", import.meta.url)), "kokow-facade-bench");
const payload = "x".repeat(256);

function memory(pid: number) {
  if (process.platform === "win32") {
    const bytes = Number(execFileSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
      `(Get-Process -Id ${pid}).PeakWorkingSet64`], { encoding: "utf8", timeout: 5000, windowsHide: true }).trim());
    return { metric: "peak_working_set", bytes };
  }
  if (process.platform === "linux") {
    const kb = /^VmHWM:\s+(\d+)/m.exec(readFileSync(`/proc/${pid}/status`, "utf8"));
    if (kb) return { metric: "peak_rss", bytes: Number(kb[1]) * 1024 };
  }
  const kb = Number(execFileSync("ps", ["-o", "rss=", "-p", String(pid)], { encoding: "utf8", timeout: 5000 }).trim());
  return { metric: "post_load_rss", bytes: kb * 1024 };
}

const runs = [];
let passed = true;
for (let repeat = 0; repeat < repeats; repeat++) {
  const order = repeat % 2 === 0 ? ["high", "low"] : ["low", "high"];
  for (const mode of order) {
    runs.push(await withServer(binary, async (request, port, pid) => {
      for (let i = 0; i < warmup; i++) {
        const reply = await request("POST", "/echo", payload);
        assert.deepEqual(JSON.parse(reply.body), { size: payload.length });
      }
      const rejection = await request("POST", "/echo", "x".repeat(1025));
      assert.equal(rejection.status, 413);
      const samples: number[] = [];
      const statuses: Record<number, number> = {};
      let timeout = 0;
      let transportErrors = 0;
      let startedCount = 0;
      const started = performance.now();
      await Promise.all(Array.from({ length: concurrency }, async () => {
        while (startedCount++ < iterations) {
          const at = performance.now();
          try {
            const reply = await request("POST", "/echo", payload);
            statuses[reply.status] = (statuses[reply.status] ?? 0) + 1;
            if (reply.status === 200) {
              assert.equal(reply.body, '{"size":256}');
              samples.push(performance.now() - at);
            }
          } catch (error) {
            if (error instanceof Error && error.message === "HTTP test timed out") timeout++;
            else transportErrors++;
          }
        }
      }));
      const elapsedMs = performance.now() - started;
      samples.sort((left, right) => left - right);
      const percentile = (p: number) => samples[Math.ceil(samples.length * p) - 1] ?? null;
      const footprint = memory(pid);
      await assert.rejects(() => fetch(`http://127.0.0.1:${port}/slow`, { signal: AbortSignal.timeout(50) }),
        { name: "TimeoutError" });
      if (samples.length !== iterations || !Number.isFinite(footprint.bytes) || footprint.bytes <= 0)
        passed = false;
      return { repeat: repeat + 1, mode, elapsedMs, requestsPerSecond: samples.length * 1000 / elapsedMs,
        latencyMs: { p50: percentile(.50), p95: percentile(.95), p99: percentile(.99) },
        memory: footprint, statuses, timeout, transportErrors, oversizeStatus: rejection.status, clientTimeoutProbe: true };
    }, { args: [mode] }));
  }
}
const report = JSON.stringify({
  passed, platform: process.platform, arch: process.arch, release: release(), cpu: cpus()[0]?.model,
  node: process.version, zig: execFileSync("zig", ["version"], { encoding: "utf8" }).trim(), optimize: values.optimize,
  workload: { protocol: "HTTP/1.1 loopback", method: "POST", path: "/echo", payloadBytes: 256,
    iterations, concurrency, warmup, repeats }, runs,
}, null, 2);
if (values.output) writeFileSync(values.output, report + "\n", { flag: "wx" });
console.log(report);
if (!passed) process.exitCode = 1;
