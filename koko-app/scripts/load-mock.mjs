import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";

function option(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 && process.argv[index + 1] ? process.argv[index + 1] : fallback;
}

const input = option("input", "mock/kokowatch-100-shops-90d.ndjson");
const baseUrl = option("base-url", "http://127.0.0.1:8080").replace(/\/$/, "");
const token = option("token", process.env.KOKOW_APP_BEARER ?? "");
const concurrency = Number(option("concurrency", "8"));
if (!token) throw new Error("Set KOKOW_APP_BEARER or pass --token");
if (!Number.isInteger(concurrency) || concurrency < 1 || concurrency > 64) throw new Error("--concurrency must be between 1 and 64");

const operations = readFileSync(input, "utf8").trim().split(/\r?\n/).filter(Boolean).map((line) => JSON.parse(line));
const phases = [
  operations.filter((operation) => operation.path === "/api/v1/shops"),
  operations.filter((operation) => operation.path === "/api/v1/products"),
  operations.filter((operation) => operation.path === "/api/v1/prices"),
];
let completed = 0;
const started = performance.now();
async function runPhase(phase) {
  let next = 0;
  async function worker() {
  while (true) {
    const index = next++;
    if (index >= phase.length) return;
    const operation = phase[index];
    const response = await fetch(baseUrl + operation.path, {
      method: operation.method,
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify(operation.body),
    });
    if (!response.ok) {
      const detail = await response.text();
      throw new Error(`mock operation failed in phase at index ${index + 1}/${phase.length}: ${response.status} ${detail}`);
    }
    completed++;
    if (completed % 500 === 0 || completed === operations.length) {
      const seconds = (performance.now() - started) / 1000;
      console.log(`Loaded ${completed}/${operations.length} (${(completed / seconds).toFixed(1)} req/s)`);
    }
  }
  }
  await Promise.all(Array.from({ length: Math.min(concurrency, phase.length) }, worker));
}

for (const phase of phases) await runPhase(phase);
const seconds = (performance.now() - started) / 1000;
console.log(`Mock load complete: ${completed} requests in ${seconds.toFixed(2)}s (${(completed / seconds).toFixed(1)} req/s), concurrency=${concurrency}`);
