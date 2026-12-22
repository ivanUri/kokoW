import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { request as httpRequest, Agent } from "node:http";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { performance } from "node:perf_hooks";
import { setTimeout as delay } from "node:timers/promises";
import { fingerprint } from "./environment.ts";
import { monitor, type ResourceSample } from "./monitor.ts";
import { startProcess } from "./process.ts";
import { compareBaseline } from "./regression.ts";
import { percentile, roundNumbers, summarize } from "./statistics.ts";
import { validateResponse, type HttpReply, type Validation } from "./validator.ts";
import { findWorkload, workloads, type Workload } from "../workloads/catalog.ts";

const root = resolve(fileURLToPath(new URL("../../../", import.meta.url)));
const configRoot = join(root, "benchmarks", "performance", "configs");
const resultRoot = join(root, "benchmarks", "performance", "results");
type Status = "PASS" | "FAIL" | "BUILD_FAILED" | "NOT_SUPPORTED" | "NOT_MEASURED" | "SKIPPED" | "BLOCKED" | "INCONCLUSIVE";
type Config = { id: string; warmupMs: number; durationMs: number; repeats: number; concurrency: number[]; payloadBytes: number[]; optimize: string; workloads: string[]; maxResponseBytes: number; startupTimeoutMs: number; requestTimeoutMs: number; safety: { maxConcurrency: number; maxDurationMs: number } };

function option(name: string, fallback?: string): string | undefined {
  const index = process.argv.indexOf(name);
  return index < 0 ? fallback : process.argv[index + 1];
}

function numberOption(name: string, fallback: number): number {
  const value = option(name);
  if (value === undefined) return fallback;
  const parsed = Number(value);
  if (!Number.isInteger(parsed) || parsed < 1) throw new Error(`${name} must be a positive integer`);
  return parsed;
}

function readConfig(profile: string): Config {
  const path = join(configRoot, `${profile}.json`);
  if (!existsSync(path)) throw new Error(`Unknown performance profile: ${profile}`);
  return JSON.parse(readFileSync(path, "utf8")) as Config;
}

function payload(size: number): Buffer {
  const pattern = Buffer.from("kokow-performance-payload-");
  const result = Buffer.allocUnsafe(size);
  for (let offset = 0; offset < size; offset += pattern.length) pattern.copy(result, offset, 0, Math.min(pattern.length, size - offset));
  return result;
}

function httpCall(port: number, workload: Workload, input: Buffer, timeoutMs: number, maxBytes: number, agent: Agent | false): Promise<{ reply?: HttpReply; validation?: Validation; error?: string }> {
  return new Promise(resolve => {
    const body = workload.body?.(input);
    const started = performance.now();
    const request = httpRequest({
      hostname: "127.0.0.1", port, method: workload.method, path: workload.path, agent,
      headers: { connection: workload.keepAlive === false ? "close" : "keep-alive", ...(body ? { ...(workload.chunked ? { "transfer-encoding": "chunked" } : { "content-length": body.length }), "content-type": workload.contentType ?? "application/octet-stream" } : {}) },
    }, response => {
      const chunks: Buffer[] = [];
      let bytes = 0;
      response.on("data", chunk => {
        const value = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
        bytes += value.length;
        if (bytes > maxBytes) { response.destroy(new Error(`response exceeded ${maxBytes} bytes`)); return; }
        chunks.push(value);
      });
      response.once("error", error => resolve({ error: error.message }));
      response.once("end", () => {
        const reply: HttpReply = { status: response.statusCode ?? 0, headers: response.headers, body: Buffer.concat(chunks), elapsedMs: performance.now() - started };
        const expected = workload.expected(input);
        resolve({ reply, validation: validateResponse(reply, workload.expectedStatus ?? 200, expected, maxBytes, { expectedContentType: workload.expectedContentType, expectedHeaders: workload.expectedHeaders }) });
      });
    });
    request.once("error", error => resolve({ error: error.message }));
    request.setTimeout(timeoutMs, () => { request.destroy(new Error("request timeout")); });
    if (body && workload.chunked) {
      for (let offset = 0; offset < body.length; offset += 17) request.write(body.subarray(offset, Math.min(offset + 17, body.length)));
      request.end();
    } else request.end(body);
  });
}

function deterministicCsv(rows: readonly Record<string, unknown>[]): string {
  if (rows.length === 0) return "";
  const keys = [...new Set(rows.flatMap(row => Object.keys(row)))];
  const cell = (value: unknown) => {
    const text = value === undefined ? "" : typeof value === "object" ? JSON.stringify(value) : String(value);
    return /[",\n]/.test(text) ? `"${text.replaceAll('"', '""')}"` : text;
  };
  return [keys.join(","), ...rows.map(row => keys.map(key => cell(row[key])).join(","))].join("\n") + "\n";
}

async function runMeasurement(processPort: number, workload: Workload, input: Buffer, concurrency: number, config: Config, connectionAgent: Agent | false | undefined, startupMs: number | null) {
  const ownsAgent = connectionAgent === undefined;
  const agent: Agent | false = connectionAgent ?? (workload.keepAlive ? new Agent({ keepAlive: true, maxSockets: concurrency, maxFreeSockets: concurrency }) : false);
  const samples: number[] = [];
  const validationFailures: string[] = [];
  let transportErrors = 0;
  let timeoutErrors = 0;
  let completed = 0;
  const started = performance.now();
  const deadline = started + config.durationMs;
  const worker = async () => {
    while (performance.now() < deadline) {
      const result = await httpCall(processPort, workload, input, config.requestTimeoutMs, config.maxResponseBytes, agent);
      if (result.error) {
        transportErrors++;
        if (result.error.toLowerCase().includes("timeout") || result.error.toLowerCase().includes("etimedout")) timeoutErrors++;
        continue;
      }
      if (!result.reply || !result.validation) { transportErrors++; continue; }
      if (!result.validation.ok) validationFailures.push(result.validation.reason ?? "invalid response");
      else { completed++; samples.push(result.reply.elapsedMs); }
    }
  };
  await Promise.all(Array.from({ length: concurrency }, worker));
  if (ownsAgent && agent !== false) agent.destroy();
  const elapsedMs = performance.now() - started;
  return {
    elapsedMs,
    requestedConcurrency: concurrency,
    achievedConcurrency: concurrency,
    completed,
    transportErrors,
    timeoutErrors,
    validationFailures,
    throughputPerSecond: completed / (elapsedMs / 1000),
    latencyMs: summarize(samples),
    expectedStatus: workload.expectedStatus ?? 200,
    payloadBytes: input.length,
    startupMs,
  };
}

async function runScenario(workload: Workload, config: Config, payloadSize: number, repeat: number, concurrencyValues: number[]) {
  const binary = join(root, "zig-out", "bin", `kokow-perf-server${process.platform === "win32" ? ".exe" : ""}`);
  const scenarioStarted = performance.now();
  const managed = await startProcess(binary, [], config.startupTimeoutMs, root);
  const input = payload(payloadSize);
  const monitorHandle = monitor(managed.child.pid!);
  const warmupAgent: Agent | false = workload.keepAlive ? new Agent({ keepAlive: true }) : false;
  let startupMs: number | null = null;
  try {
    const warmupDeadline = Date.now() + Math.max(config.warmupMs, 1000);
    while (Date.now() < warmupDeadline) {
      const warmup = await httpCall(managed.port, workload, input, Math.min(config.requestTimeoutMs, 1000), config.maxResponseBytes, warmupAgent);
      if (warmup.error) { await delay(100); continue; }
      if (!warmup.validation?.ok) throw new Error(`warm-up validation failed for ${workload.id}: ${warmup.validation?.reason}`);
      startupMs ??= performance.now() - scenarioStarted;
      await delay(50);
    }
    const observations = [];
    for (const requested of concurrencyValues) {
      const measurement = await runMeasurement(managed.port, workload, input, requested, config, warmupAgent, startupMs);
      observations.push({ workload: workload.id, category: workload.category, repeat, ...measurement });
    }
    return { observations, resources: monitorHandle.stop(), stderr: managed.stderr(), stop: await managed.stop() };
  } catch (error) {
    const resources = monitorHandle.stop();
    const stop = await managed.stop();
    throw new Error(`${error instanceof Error ? error.message : String(error)}; stderr=${managed.stderr()}; stop=${JSON.stringify(stop)}; samples=${resources.length}`);
  } finally {
    if (warmupAgent !== false) warmupAgent.destroy();
  }
}

function reportMarkdown(manifest: any, summary: any, comparison: any): string {
  const observations = summary.observations ?? [];
  const pass = observations.filter((row: any) => row.validationFailures.length === 0 && row.transportErrors === 0).length;
  const lines = [
    `# KokoW Performance Lab run ${manifest.runId}`,
    "",
    `- Status: **${summary.status}**`,
    `- Profile: \`${manifest.profile}\`; framework: \`${manifest.framework}\`; commit: \`${manifest.environment.repository.frameworkSha}\``,
    `- Workloads: ${observations.length}; valid observations: ${pass}; failed observations: ${observations.length - pass}`,
    `- Host: ${manifest.environment.operatingSystem.platform} ${manifest.environment.operatingSystem.arch}; CPU: ${manifest.environment.cpu.model}`,
    `- RSS samples: ${summary.resourceSummary?.sampleCount ?? 0}; peak RSS: ${summary.resourceSummary?.peakRssBytes ?? "NOT_MEASURED"} bytes`,
    `- CPU samples: ${summary.resourceSummary?.cpuSampleCount ?? 0}; peak CPU: ${summary.resourceSummary?.peakCpuPercent ?? "NOT_MEASURED"}% (100% = one logical core)`,
    `- First valid response startup: ${summary.startupSummary?.medianMs ?? "NOT_MEASURED"} ms median`,
    "",
    "## Measurements",
    "",
    "| Workload | Concurrency | Payload | Completed | Requests/s | P50 ms | P95 ms | P99 ms | Errors |",
    "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
  ];
  for (const row of observations) lines.push(`| ${row.workload} | ${row.requestedConcurrency ?? "NOT_MEASURED"} | ${row.payloadBytes ?? "NOT_MEASURED"} | ${row.completed ?? 0} | ${typeof row.throughputPerSecond === "number" ? row.throughputPerSecond.toFixed(2) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p50 === "number" ? row.latencyMs.p50.toFixed(3) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p95 === "number" ? row.latencyMs.p95.toFixed(3) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p99 === "number" ? row.latencyMs.p99.toFixed(3) : "NOT_MEASURED"} | ${(row.transportErrors ?? 0) + (row.timeoutErrors ?? 0) + (row.validationFailures?.length ?? 0)} |`);
  lines.push("", "## Baseline comparison", "", `Status: **${comparison.status}**`, "", comparison.reason ?? "Compatible baseline comparison completed.", comparison.rssDelta === undefined || comparison.rssDelta === null ? "RSS regression: NOT_MEASURED" : `RSS delta: ${(comparison.rssDelta * 100).toFixed(2)}%`, "", "## Limitations", "", "Allocation counts and hardware counters are `NOT_MEASURED` by the normal runner. Cross-framework comparisons are excluded unless an adapter is pinned and supported. See `METHODOLOGY.md` and the raw manifest for the complete contract.", "");
  return lines.join("\n");
}

function latestRun(): string | undefined {
  if (!existsSync(resultRoot)) return undefined;
  return readdirSync(resultRoot).filter(name => !name.startsWith(".")).map(name => join(resultRoot, name)).filter(path => existsSync(join(path, "summary.json"))).sort().at(-1);
}

async function main() {
  if (process.argv.includes("--report-latest")) {
    const path = latestRun();
    if (!path) { console.error("BLOCKED: no generated performance run exists"); process.exitCode = 2; return; }
    console.log(readFileSync(join(path, "report.md"), "utf8"));
    return;
  }
  const profile = option("--profile", "quick")!;
  const framework = option("--framework", "kokow")!;
  const config = readConfig(profile);
  const output = option("--output");
  const runId = `${new Date().toISOString().replaceAll(":", "-").replaceAll(".", "-")}_${framework}_${process.platform}_${Math.random().toString(16).slice(2, 10)}`;
  const runDir = output ? resolve(output) : join(resultRoot, runId);
  mkdirSync(join(runDir, "raw"), { recursive: true });
  const baseline = option("--baseline") ?? (process.argv.includes("--compare-latest") ? latestRun() : undefined);
  const requestedWorkloads = option("--workload")?.split(",") ?? config.workloads;
  const selectedWorkloads = requestedWorkloads.map(findWorkload).filter((workload): workload is Workload => workload !== undefined);
  const concurrency = option("--concurrency") ? [numberOption("--concurrency", 1)] : config.concurrency;
  const payloadSizes = option("--payload") ? [numberOption("--payload", 128)] : config.payloadBytes;
  const effectiveConfig = { ...config, durationMs: option("--duration") ? numberOption("--duration", config.durationMs) : config.durationMs, warmupMs: option("--warmup") ? numberOption("--warmup", config.warmupMs) : config.warmupMs, repeats: option("--repeats") ? numberOption("--repeats", config.repeats) : config.repeats, optimize: option("--optimize", config.optimize)! };
  const manifest: any = { schemaVersion: 1, runId, profile, framework, createdAt: new Date().toISOString(), status: "PASS", command: process.argv.slice(2), configPath: join("benchmarks", "performance", "configs", `${profile}.json`) };
  const rawRows: any[] = [];
  const resources: ResourceSample[] = [];
  let buildError: string | undefined;
  if (framework !== "kokow") {
    manifest.status = "NOT_SUPPORTED";
    manifest.reason = "No pinned adapter is implemented; no performance number was generated.";
    manifest.environment = fingerprint(root, { optimize: effectiveConfig.optimize, workers: "NOT_MEASURED", configuration: effectiveConfig });
    writeFileSync(join(runDir, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n", { flag: "wx" });
    writeFileSync(join(runDir, "summary.json"), JSON.stringify({ status: "NOT_SUPPORTED", observations: [] }, null, 2) + "\n", { flag: "wx" });
    writeFileSync(join(runDir, "report.md"), `# Performance Lab run ${runId}\n\nStatus: **NOT_SUPPORTED**\n\n${manifest.reason}\n` , { flag: "wx" });
    console.log(JSON.stringify({ runId, runDir, status: "NOT_SUPPORTED", reason: manifest.reason }, null, 2));
    return;
  }
  try {
    execFileSync("zig", ["build", "perf-app", `-Doptimize=${effectiveConfig.optimize}`], { cwd: root, stdio: "inherit", timeout: 300000 });
  } catch (error) { buildError = error instanceof Error ? error.message : String(error); }
  const binary = join(root, "zig-out", "bin", `kokow-perf-server${process.platform === "win32" ? ".exe" : ""}`);
  manifest.environment = fingerprint(root, { binary, optimize: effectiveConfig.optimize, workers: "NOT_MEASURED", configuration: effectiveConfig });
  manifest.configuration = effectiveConfig;
  writeFileSync(join(runDir, "configuration.json"), JSON.stringify(effectiveConfig, null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "environment.json"), JSON.stringify(manifest.environment, null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "framework-versions.json"), JSON.stringify({ framework, commit: manifest.environment.repository.frameworkSha, adapter: "benchmarks/performance/adapters/kokow/server.zig", compiler: manifest.environment.toolchain.zig }, null, 2) + "\n", { flag: "wx" });
  if (buildError) {
    manifest.status = "BUILD_FAILED";
    manifest.reason = buildError;
  } else if (selectedWorkloads.length !== requestedWorkloads.length) {
    manifest.status = "SKIPPED";
    manifest.reason = `Unknown workload requested: ${requestedWorkloads.filter(id => !findWorkload(id)).join(", ")}`;
  } else if (effectiveConfig.concurrency.some(value => value > effectiveConfig.safety.maxConcurrency) || effectiveConfig.durationMs > effectiveConfig.safety.maxDurationMs) {
    manifest.status = "BLOCKED";
    manifest.reason = "Requested profile exceeds its configured safety limits";
  } else {
    for (const workload of selectedWorkloads) for (const payloadSize of payloadSizes) for (let repeat = 1; repeat <= effectiveConfig.repeats; repeat++) {
      try {
        const scenario = await runScenario(workload, effectiveConfig, payloadSize, repeat, concurrency);
        rawRows.push(...scenario.observations.map(row => ({ ...row, stderr: scenario.stderr, stop: scenario.stop })));
        if (!scenario.stop.portReleased) manifest.status = "FAIL";
        resources.push(...scenario.resources);
      } catch (error) {
        rawRows.push({ workload: workload.id, category: workload.category, repeat, payloadBytes: payloadSize, status: "FAIL", error: error instanceof Error ? error.message : String(error), completed: 0, transportErrors: 1, timeoutErrors: 0, validationFailures: ["scenario failed"] });
        manifest.status = "FAIL";
      }
    }
  }
  const rssValues = resources.map(sample => sample.rssBytes).filter((value): value is number => typeof value === "number" && Number.isFinite(value));
  const cpuValues = resources.map(sample => sample.cpuPercent).filter((value): value is number => typeof value === "number" && Number.isFinite(value));
  const startupValues = rawRows.map(row => row.startupMs).filter((value): value is number => typeof value === "number" && Number.isFinite(value));
  const summary: any = {
    status: manifest.status,
    observations: rawRows,
    resourceSamples: resources,
    resourceSummary: {
      sampleCount: resources.length,
      peakRssBytes: rssValues.length ? Math.max(...rssValues) : "NOT_MEASURED",
      minimumRssBytes: rssValues.length ? Math.min(...rssValues) : "NOT_MEASURED",
      cpuSampleCount: cpuValues.length,
      peakCpuPercent: cpuValues.length ? Math.max(...cpuValues) : "NOT_MEASURED",
      meanCpuPercent: cpuValues.length ? cpuValues.reduce((sum, value) => sum + value, 0) / cpuValues.length : "NOT_MEASURED",
    },
    startupSummary: {
      sampleCount: startupValues.length,
      medianMs: startupValues.length ? percentile(startupValues, 0.5) : "NOT_MEASURED",
      minimumMs: startupValues.length ? Math.min(...startupValues) : "NOT_MEASURED",
      maximumMs: startupValues.length ? Math.max(...startupValues) : "NOT_MEASURED",
    },
    generatedAt: new Date().toISOString(),
  };
  if (manifest.status === "PASS" && rawRows.some(row => row.completed === 0 || row.transportErrors > 0 || row.timeoutErrors > 0 || row.validationFailures?.length)) manifest.status = summary.status = "FAIL";
  const comparison = compareBaseline(summary, baseline, manifest);
  summary.baselineComparison = comparison;
  if (manifest.status === "PASS" && baseline) manifest.status = summary.status = comparison.status;
  else if (manifest.status === "PASS" && !baseline) summary.status = "PASS";
  manifest.status = summary.status;
  writeFileSync(join(runDir, "manifest.json"), JSON.stringify(roundNumbers(manifest), null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "raw", "http.json"), JSON.stringify(roundNumbers(rawRows), null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "raw", "resource-samples.csv"), deterministicCsv(resources), { flag: "wx" });
  const stderr = rawRows.map(row => row.stderr).filter((value): value is string => typeof value === "string" && value.length > 0).join("\n");
  if (stderr.length > 0) {
    mkdirSync(join(runDir, "logs"), { recursive: true });
    writeFileSync(join(runDir, "logs", "server.stderr.log"), stderr, { flag: "wx" });
  }
  writeFileSync(join(runDir, "validation.json"), JSON.stringify(roundNumbers(rawRows.map(row => ({ workload: row.workload, repeat: row.repeat, completed: row.completed, errors: row.transportErrors + row.timeoutErrors, validationFailures: row.validationFailures }))), null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "summary.json"), JSON.stringify(roundNumbers(summary), null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "report.md"), reportMarkdown({ ...manifest, environment: manifest.environment }, summary, comparison), { flag: "wx" });
  console.log(JSON.stringify({ runId, runDir, status: summary.status, workloadObservations: rawRows.length, baseline: comparison.status }, null, 2));
  if (["FAIL", "BUILD_FAILED", "BLOCKED"].includes(summary.status)) process.exitCode = 1;
}

await main();
