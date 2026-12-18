/** Benchmark the native koko-api hot paths with a real Zig HTTP server. */
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { join } from "node:path";
import { executable, withServer, type Call } from "../scripts/loopback.ts";

type Options = { iterations: number; concurrency: number; warmup: number };

function option(name: string, fallback: number): number {
  const index = process.argv.indexOf(name);
  if (index < 0) return fallback;
  const value = Number(process.argv[index + 1]);
  if (!Number.isInteger(value) || value <= 0) throw new Error(`${name} must be a positive integer`);
  return value;
}

const options: Options = {
  iterations: option("--iterations", 1000),
  concurrency: option("--concurrency", 32),
  warmup: option("--warmup", 200),
};

const root = fileURLToPath(new URL("..", import.meta.url));
const project = join(root, "examples", "koko-api");
const binary = executable(project, "koko-api");
const workloads = [
  { name: "plain", path: "/bench/plain" },
  { name: "json", path: "/bench/json" },
  { name: "cpu", path: "/bench/cpu/1000" },
  { name: "bulk", path: "/bench/bulk/100" },
  ...(process.argv.includes("--database") ? [{ name: "database", path: "/bench/database" }] : []),
];

type Sample = { name: string; path: string; requests_per_second: number; latency_ms: { p50: number; p95: number; p99: number }; body_bytes: number };

async function benchmark(request: Call, name: string, path: string): Promise<Sample> {
  for (let i = 0; i < options.warmup; i++) {
    const reply = await request("GET", path);
    if (reply.status !== 200) throw new Error(`${path} warmup failed with ${reply.status}: ${reply.body}`);
  }
  const samples: number[] = [];
  let bodyBytes = 0;
  let completed = 0;
  const started = performance.now();
  while (completed < options.iterations) {
    const batch = Math.min(options.concurrency, options.iterations - completed);
    const results = await Promise.all(Array.from({ length: batch }, async () => {
      const at = performance.now();
      const reply = await request("GET", path);
      if (reply.status !== 200) throw new Error(`${path} failed with ${reply.status}: ${reply.body}`);
      bodyBytes = Buffer.byteLength(reply.body);
      return performance.now() - at;
    }));
    samples.push(...results);
    completed += batch;
  }
  const elapsedMs = performance.now() - started;
  samples.sort((a, b) => a - b);
  const percentile = (p: number): number => samples[Math.min(samples.length - 1, Math.ceil(samples.length * p) - 1)];
  return {
    name,
    path,
    requests_per_second: Number((options.iterations / (elapsedMs / 1000)).toFixed(3)),
    latency_ms: {
      p50: Number(percentile(0.50).toFixed(3)),
      p95: Number(percentile(0.95).toFixed(3)),
      p99: Number(percentile(0.99).toFixed(3)),
    },
    body_bytes: bodyBytes,
  };
}

await withServer(binary, async request => {
  const info = await request("GET", "/bench/info");
  if (info.status !== 200) throw new Error(`benchmark info failed with ${info.status}`);
  const results: Sample[] = [];
  for (const workload of workloads) results.push(await benchmark(request, workload.name, workload.path));
  console.log(JSON.stringify({
    server: "koko-api",
    protocol: "HTTP/1.1 loopback",
    iterations: options.iterations,
    concurrency: options.concurrency,
    warmup: options.warmup,
    info: JSON.parse(info.body),
    workloads: results,
    platform: process.platform,
    arch: process.arch,
    node: process.version,
  }, null, 2));
}, { cwd: project, quiet: true });
