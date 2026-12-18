/** Repeatable loopback benchmark; emits raw JSON for later comparison. */
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { executable, withServer } from "../scripts/loopback.ts";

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
  concurrency: option("--concurrency", 16),
  warmup: option("--warmup", 100),
};
const binary = executable(fileURLToPath(new URL("..", import.meta.url)), "kokow-demo");

await withServer(binary, async request => {
  for (let i = 0; i < options.warmup; i++) {
    const reply = await request("GET", "/health");
    if (reply.status !== 200) throw new Error(`warmup failed with ${reply.status}`);
  }

  const samples: number[] = [];
  let completed = 0;
  const started = performance.now();
  while (completed < options.iterations) {
    const batch = Math.min(options.concurrency, options.iterations - completed);
    const results = await Promise.all(Array.from({ length: batch }, async () => {
      const at = performance.now();
      const reply = await request("GET", "/health");
      if (reply.status !== 200) throw new Error(`request failed with ${reply.status}`);
      return performance.now() - at;
    }));
    samples.push(...results);
    completed += batch;
  }
  const elapsedMs = performance.now() - started;
  samples.sort((a, b) => a - b);
  const percentile = (p: number): number => samples[Math.min(samples.length - 1, Math.ceil(samples.length * p) - 1)];
  const report = {
    protocol: "HTTP/1.1 loopback",
    endpoint: "/health",
    iterations: options.iterations,
    concurrency: options.concurrency,
    warmup: options.warmup,
    elapsed_ms: Number(elapsedMs.toFixed(3)),
    requests_per_second: Number((options.iterations / (elapsedMs / 1000)).toFixed(3)),
    latency_ms: {
      p50: Number(percentile(0.50).toFixed(3)),
      p95: Number(percentile(0.95).toFixed(3)),
      p99: Number(percentile(0.99).toFixed(3)),
    },
    platform: process.platform,
    arch: process.arch,
    node: process.version,
  };
  console.log(JSON.stringify(report, null, 2));
});
