import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, unlinkSync, writeFileSync } from "node:fs";
import { request as httpRequest, Agent } from "node:http";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { monitorEventLoopDelay, performance } from "node:perf_hooks";
import { setTimeout as delay } from "node:timers/promises";
import { fingerprint } from "./environment.ts";
import { adapterPlatformSupported, buildAdapter, readAdapterManifest, type BuiltAdapter } from "./adapter.ts";
import { monitor, type ResourceSample } from "./monitor.ts";
import { startProcess } from "./process.ts";
import { compareBaseline } from "./regression.ts";
import { validateRunEvidence } from "./evidence.ts";
import { percentile, roundNumbers, StreamingSummary } from "./statistics.ts";
import { validateResponse, type HttpReply, type Validation } from "./validator.ts";
import { findWorkload, workloads, workloadVariants, WORKLOAD_CONTRACT_VERSION, type Workload } from "../workloads/catalog.ts";

const root = resolve(fileURLToPath(new URL("../../../", import.meta.url)));
const configRoot = join(root, "benchmarks", "performance", "configs");
const resultRoot = join(root, "benchmarks", "performance", "results");
type Status = "PASS" | "FAIL" | "REGRESSION" | "INVALID" | "NOT_RUN" | "BUILD_FAILED" | "NOT_SUPPORTED" | "NOT_MEASURED" | "SKIPPED" | "BLOCKED" | "INCONCLUSIVE";
type Config = { id: string; warmupMs: number; durationMs: number; repeats: number; concurrency: number[]; payloadBytes: number[]; optimize: string; workloads: string[]; maxResponseBytes: number; maxProcessRssBytes?: number; startupTimeoutMs: number; requestTimeoutMs: number; monitoring?: "on" | "off"; maxSockets?: number; drainMs?: number; cooldownMs?: number; mode?: "closed" | "open"; offeredRatePerSecond?: number; maxLoadGeneratorCpuPercent?: number; safety: { maxConcurrency: number; maxDurationMs: number; maxScenarioMs?: number } };
type ConnectionStats = {
  sockets: WeakSet<object>;
  phase: "warmup" | "measurement";
  warmupCreated: number;
  warmupReused: number;
  warmupPeakActive: number;
  created: number;
  reused: number;
  active: number;
  peakActive: number;
};

function noteSocket(connections: ConnectionStats, socket: object): void {
  const measurement = connections.phase === "measurement";
  if (connections.sockets.has(socket)) {
    if (measurement) connections.reused++;
    else connections.warmupReused++;
    return;
  }
  connections.sockets.add(socket);
  if (measurement) {
    connections.created++;
    connections.active++;
    connections.peakActive = Math.max(connections.peakActive, connections.active);
  } else {
    connections.warmupCreated++;
    connections.active++;
    connections.warmupPeakActive = Math.max(connections.warmupPeakActive, connections.active);
  }
}

function resetMeasurementConnections(connections: ConnectionStats): void {
  connections.created = 0;
  connections.reused = 0;
  connections.peakActive = connections.active;
}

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

function decimalOption(name: string, fallback?: number): number | undefined {
  const value = option(name);
  if (value === undefined) return fallback;
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed <= 0) throw new Error(`${name} must be a positive number`);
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

function httpCall(port: number, workload: Workload, input: Buffer, timeoutMs: number, maxBytes: number, agent: Agent | false, connections: ConnectionStats, absoluteDeadline: number): Promise<{ reply?: HttpReply; validation?: Validation; error?: string; timedOut?: boolean }> {
  return new Promise(resolve => {
    const body = workload.body?.(input);
    const started = performance.now();
    let settled = false;
    let firstByteMs: number | null = null;
    let chunkCount = 0;
    let deadlineTimer: ReturnType<typeof setTimeout> | undefined;
    const finish = (result: { reply?: HttpReply; validation?: Validation; error?: string; timedOut?: boolean }) => {
      if (settled) return;
      settled = true;
      if (deadlineTimer) clearTimeout(deadlineTimer);
      resolve(result);
    };
    const request = httpRequest({
      hostname: "127.0.0.1", port, method: workload.method, path: workload.path, agent,
      headers: { connection: workload.keepAlive === false ? "close" : "keep-alive", ...(body ? { ...(workload.chunked ? { "transfer-encoding": "chunked" } : { "content-length": body.length }), "content-type": workload.contentType ?? "application/octet-stream" } : {}) },
    }, response => {
      const chunks: Buffer[] = [];
      let bytes = 0;
      response.on("data", chunk => {
        if (firstByteMs === null) firstByteMs = performance.now() - started;
        chunkCount++;
        const value = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
        bytes += value.length;
        if (bytes > maxBytes) { response.destroy(new Error(`response exceeded ${maxBytes} bytes`)); return; }
        chunks.push(value);
      });
      response.once("error", error => finish({ error: error.message }));
      response.once("end", () => {
        const reply: HttpReply = { status: response.statusCode ?? 0, headers: response.headers, body: Buffer.concat(chunks), elapsedMs: performance.now() - started, firstByteMs, chunkCount, transferEncoding: typeof response.headers["transfer-encoding"] === "string" ? response.headers["transfer-encoding"] : undefined };
        const expected = workload.expected(input);
        finish({ reply, validation: validateResponse(reply, workload.expectedStatus ?? 200, expected, maxBytes, {
          expectedContentType: workload.expectedContentType,
          expectedHeaders: workload.expectedHeaders,
          expectedJson: workload.expectedJson?.(input),
          expectedSha256: workload.expectedSha256?.(input),
          streaming: workload.streaming,
        }) });
      });
    });
    request.once("socket", socket => {
      if (connections.sockets.has(socket)) {
        connections.reused++;
      } else {
        noteSocket(connections, socket);
        socket.once("close", () => { connections.active = Math.max(0, connections.active - 1); });
      }
    });
    request.once("error", error => {
      const message = error.message;
      finish({ error: message, timedOut: message.toLowerCase().includes("timeout") || message.toLowerCase().includes("etimedout") || message.toLowerCase().includes("deadline") });
    });
    const requestDeadline = Math.min(started + timeoutMs, absoluteDeadline);
    deadlineTimer = setTimeout(() => { request.destroy(new Error("request deadline exceeded")); }, Math.max(1, requestDeadline - performance.now()));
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

function allFiles(directory: string, prefix = ""): string[] {
  const files: string[] = [];
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const relative = prefix ? join(prefix, entry.name) : entry.name;
    const path = join(directory, entry.name);
    if (entry.isDirectory()) files.push(...allFiles(path, relative));
    else files.push(relative);
  }
  return files;
}

function writeChecksums(runDir: string) {
  const files = allFiles(runDir).filter(file => file !== "checksums.sha256" && file !== "evidence-validation.json").sort();
  const lines = files.map(file => `${createHash("sha256").update(readFileSync(join(runDir, file))).digest("hex")}  ${file.replaceAll("\\", "/")}`);
  writeFileSync(join(runDir, "checksums.sha256"), lines.join("\n") + "\n", { flag: "wx" });
}

async function runMeasurement(processPort: number, workload: Workload, input: Buffer, concurrency: number, config: Config, connectionAgent: Agent | false | undefined, startupMs: number | null, connections: ConnectionStats, scenarioDeadline: number) {
  const ownsAgent = connectionAgent === undefined;
  const maxSockets = Math.min(concurrency, config.maxSockets ?? concurrency);
  const agent: Agent | false = connectionAgent ?? (workload.keepAlive ? new Agent({ keepAlive: true, maxSockets, maxFreeSockets: maxSockets }) : false);
  const latency = new StreamingSummary();
  const firstByteLatency = new StreamingSummary();
  const chunkCount = new StreamingSummary();
  const validationFailures: string[] = [];
  const errorMessages: string[] = [];
  let requestsAttempted = 0;
  let requestsCompleted = 0;
  let successful = 0;
  let failed = 0;
  let cancelled = 0;
  let httpErrors = 0;
  let unexpectedHttpErrors = 0;
  let transportErrors = 0;
  let timeoutErrors = 0;
  let scheduledArrivals = 0;
  let actualArrivals = 0;
  let dispatchedRequests = 0;
  let droppedArrivals = 0;
  let schedulingDelayMs = 0;
  let queueWaitingTimeMs = 0;
  let inFlight = 0;
  let maxInFlight = 0;
  let inFlightArea = 0;
  let inFlightChangedAt = performance.now();
  const setInFlight = (value: number) => {
    const now = performance.now();
    inFlightArea += inFlight * (now - inFlightChangedAt);
    inFlightChangedAt = now;
    inFlight = value;
    maxInFlight = Math.max(maxInFlight, inFlight);
  };
  const started = performance.now();
  inFlightChangedAt = started;
  const deadline = Math.min(started + config.durationMs, scenarioDeadline);
  const generatorCpuStart = process.cpuUsage();
  const generatorMemoryStart = process.memoryUsage();
  const eventLoopDelay = monitorEventLoopDelay({ resolution: 10 });
  eventLoopDelay.enable();
  const record = (result: Awaited<ReturnType<typeof httpCall>>) => {
    if (result.error) {
      failed++;
      errorMessages.push(result.error);
      if (errorMessages.length > 256) errorMessages.shift();
      if (result.timedOut) timeoutErrors++;
      else transportErrors++;
      return;
    }
    if (!result.reply || !result.validation) { failed++; transportErrors++; return; }
    requestsCompleted++;
    if (result.reply.status >= 400) {
      httpErrors++;
      if ((workload.expectedStatus ?? 200) < 400) unexpectedHttpErrors++;
    }
    if (!result.validation.ok) {
      failed++;
      validationFailures.push(result.validation.reason ?? "invalid response");
      if (validationFailures.length > 256) validationFailures.shift();
    } else {
      successful++;
      latency.add(result.reply.elapsedMs);
      if (result.reply.firstByteMs !== null) firstByteLatency.add(result.reply.firstByteMs);
      chunkCount.add(result.reply.chunkCount);
    }
  };
  const send = async (scheduledAt: number) => {
    requestsAttempted++;
    dispatchedRequests++;
    schedulingDelayMs += Math.max(0, performance.now() - scheduledAt);
    setInFlight(inFlight + 1);
    try {
      record(await httpCall(processPort, workload, input, config.requestTimeoutMs, config.maxResponseBytes, agent, connections, scenarioDeadline));
    } finally {
      setInFlight(inFlight - 1);
    }
  };
  if ((config.mode ?? "closed") === "open") {
    const rate = config.offeredRatePerSecond ?? concurrency * 100;
    if (rate <= 0) throw new Error("open-loop offered rate must be positive");
    const intervalMs = 1000 / rate;
    const active = new Set<Promise<void>>();
    let nextAt = performance.now();
    while (performance.now() < deadline) {
      const scheduledAt = nextAt;
      const waitMs = scheduledAt - performance.now();
      if (waitMs > 0) await delay(waitMs);
      if (performance.now() >= deadline) break;
      scheduledArrivals++;
      const arrivedAt = performance.now();
      if (active.size >= concurrency) {
        droppedArrivals++;
        queueWaitingTimeMs += arrivedAt - scheduledAt;
        nextAt += intervalMs;
        if (nextAt <= arrivedAt) nextAt = arrivedAt + intervalMs;
        continue;
      }
      actualArrivals++;
      const task = send(scheduledAt);
      active.add(task);
      void task.then(() => active.delete(task), () => active.delete(task));
      nextAt += intervalMs;
      if (nextAt < performance.now()) nextAt = performance.now() + intervalMs;
    }
    await Promise.all(active);
  } else {
    const worker = async () => {
      while (performance.now() < deadline) {
        scheduledArrivals++;
        actualArrivals++;
        await send(performance.now());
      }
    };
    await Promise.all(Array.from({ length: concurrency }, worker));
  }
  if (ownsAgent && agent !== false) agent.destroy();
  const elapsedMs = performance.now() - started;
  setInFlight(0);
  const cpu = process.cpuUsage(generatorCpuStart);
  eventLoopDelay.disable();
  const generatorMemoryEnd = process.memoryUsage();
  const loadGeneratorCpuPercent = (cpu.user + cpu.system) / 1000 / Math.max(1, elapsedMs) * 100;
  const pending = inFlight;
  const requestsForRate = Math.max(1, requestsAttempted);
  return {
    elapsedMs,
    requestedConcurrency: concurrency,
    achievedConcurrency: maxInFlight,
    maxInFlight,
    averageInFlight: inFlightArea / Math.max(1, elapsedMs),
    requestsAttempted,
    requestsCompleted,
    successful,
    failed,
    cancelled,
    pending,
    completed: successful,
    httpErrors,
    unexpectedHttpErrors,
    transportErrors,
    timeoutErrors,
    validationFailures,
    errorMessages,
    errorRate: failed / requestsForRate,
    throughputPerSecond: successful / (elapsedMs / 1000),
    latencyMs: latency.summary(),
    firstByteLatencyMs: firstByteLatency.summary(),
    averageResponseChunks: chunkCount.summary().mean,
    expectedStatus: workload.expectedStatus ?? 200,
    payloadBytes: input.length,
    startupMs,
    connectionCreated: connections.created,
    connectionReused: connections.reused,
    warmupConnectionCreated: connections.warmupCreated,
    warmupConnectionReused: connections.warmupReused,
    peakActiveConnections: connections.peakActive,
    connectionMode: workload.keepAlive === false ? "connection-per-request" : "keep-alive",
    configuredMaxSockets: workload.keepAlive === false ? 0 : (config.maxSockets ?? concurrency),
    loadGeneratorCpuPercent,
    loadGeneratorCpuSaturated: loadGeneratorCpuPercent > (config.maxLoadGeneratorCpuPercent ?? 90),
    eventLoopDelayMs: {
      mean: Number.isFinite(eventLoopDelay.mean) ? eventLoopDelay.mean / 1_000_000 : "NOT_MEASURED",
      p99: Number.isFinite(eventLoopDelay.percentile(99)) ? eventLoopDelay.percentile(99) / 1_000_000 : "NOT_MEASURED",
      maximum: Number.isFinite(eventLoopDelay.max) ? eventLoopDelay.max / 1_000_000 : "NOT_MEASURED",
    },
    loadGeneratorMemory: {
      rssBytesAtStart: generatorMemoryStart.rss,
      rssBytesAtEnd: generatorMemoryEnd.rss,
      heapUsedBytesAtStart: generatorMemoryStart.heapUsed,
      heapUsedBytesAtEnd: generatorMemoryEnd.heapUsed,
    },
    scheduledArrivals,
    actualArrivals,
    dispatchedRequests,
    droppedArrivals,
    schedulingDelayMs,
    queueWaitingTimeMs,
    outcomeInvariant: requestsAttempted === successful + failed + cancelled + pending,
    offeredRatePerSecond: scheduledArrivals / Math.max(0.001, elapsedMs / 1000),
    actualArrivalRatePerSecond: actualArrivals / Math.max(0.001, elapsedMs / 1000),
    mode: config.mode ?? "closed",
  };
}

async function runScenario(workload: Workload, config: Config, payloadSize: number, repeat: number, concurrencyValues: number[], adapter: BuiltAdapter) {
  const scenarioStarted = performance.now();
  const scenarioDeadline = scenarioStarted + (config.safety.maxScenarioMs ?? config.startupTimeoutMs + config.warmupMs + config.durationMs + config.requestTimeoutMs + 10_000);
  const managed = await startProcess(adapter.binary, adapter.execution.runtimeArgs, Math.min(config.startupTimeoutMs, adapter.execution.readiness.timeoutMs), adapter.workingDirectory, {
    environment: adapter.execution.environment,
    readinessHost: adapter.execution.readiness.host,
    cleanup: { ...adapter.execution.cleanup, timeoutMs: Math.min(adapter.execution.cleanup.timeoutMs, adapter.execution.resourceLimits.shutdownTimeoutMs) },
  });
  const input = payload(payloadSize);
  const monitorHandle = monitor(managed.child.pid!, 250, config.monitoring !== "off", adapter.execution.resourceLimits.maxRssBytes ?? config.maxProcessRssBytes, () => { void managed.forceStop(); });
  const configuredSockets = Math.min(Math.max(...concurrencyValues), config.maxSockets ?? Math.max(...concurrencyValues));
  const warmupAgent: Agent | false = workload.keepAlive ? new Agent({ keepAlive: true, maxSockets: configuredSockets, maxFreeSockets: configuredSockets }) : false;
  const connections: ConnectionStats = { sockets: new WeakSet(), phase: "warmup", warmupCreated: 0, warmupReused: 0, warmupPeakActive: 0, created: 0, reused: 0, active: 0, peakActive: 0 };
  let startupMs: number | null = null;
  let firstRequestLatencyMs: number | null = null;
  let warmupDurationMs = 0;
  let lastWarmupError: string | undefined;
  const warmupStarted = performance.now();
  try {
    const warmupDeadline = warmupStarted + config.warmupMs;
    while (performance.now() < warmupDeadline && performance.now() < scenarioDeadline) {
      const warmup = await httpCall(managed.port, workload, input, Math.min(config.requestTimeoutMs, 1000), config.maxResponseBytes, warmupAgent, connections, Math.min(warmupDeadline, scenarioDeadline));
      if (warmup.error) { lastWarmupError = warmup.error; await delay(100); continue; }
      if (!warmup.validation?.ok) throw new Error(`warm-up validation failed for ${workload.id}: ${warmup.validation?.reason}`);
      if (startupMs === null) {
        startupMs = performance.now() - scenarioStarted;
        firstRequestLatencyMs = warmup.reply?.elapsedMs ?? null;
      }
      await delay(50);
    }
    if (startupMs === null) throw new Error(`warm-up did not produce a valid response for ${workload.id} within ${config.warmupMs}ms; lastError=${lastWarmupError ?? "NOT_MEASURED"}`);
    warmupDurationMs = performance.now() - warmupStarted;
    connections.phase = "measurement";
    const observations = [];
    for (const requested of concurrencyValues) {
      resetMeasurementConnections(connections);
      const measurement = await runMeasurement(managed.port, workload, input, requested, config, warmupAgent, startupMs, connections, scenarioDeadline);
      observations.push({ workload: workload.id, workloadVariant: workload.variantId ?? "default", category: workload.category, repeat, ...measurement });
    }
    const drainMs = config.drainMs ?? 0;
    if (drainMs > 0) await delay(drainMs);
    const monitorResult = await monitorHandle.stop();
    const stop = await managed.stop();
    const lifecycle = {
      processSpawnMs: managed.spawnMs,
      timeToListenMs: managed.listenMs,
      timeToFirstSuccessfulResponseMs: startupMs,
      warmupDurationMs,
      firstRequestLatencyMs,
      drainMs,
      cooldownMs: config.cooldownMs ?? 0,
      timeToListenReason: "TCP connect probe records listener availability; first valid workload response records protocol readiness separately.",
    };
    return { observations: observations.map(row => ({ ...row, ...lifecycle, monitorOverheadMs: monitorResult.stopOverheadMs, monitorWorkerStatus: monitorResult.workerStatus, monitorMalformedLines: monitorResult.malformedLines, monitorLimitExceeded: monitorResult.limitExceeded, cleanupTimedOut: stop.cleanupTimedOut })), resources: monitorResult.samples, monitorOverheadMs: monitorResult.stopOverheadMs, monitorResult, stderr: managed.stderr(), stop };
  } catch (error) {
    const monitorResult = await monitorHandle.stop();
    const stop = await managed.stop();
    throw new Error(`${error instanceof Error ? error.message : String(error)}; stderr=${managed.stderr()}; stop=${JSON.stringify(stop)}; monitor=${JSON.stringify({ status: monitorResult.workerStatus, malformedLines: monitorResult.malformedLines, limitExceeded: monitorResult.limitExceeded })}; samples=${monitorResult.samples.length}`);
  } finally {
    if (warmupAgent !== false) warmupAgent.destroy();
  }
}

function reportMarkdown(manifest: any, summary: any, comparison: any): string {
  const observations = summary.observations ?? [];
  const pass = observations.filter((row: any) => (row.validationFailures?.length ?? 0) === 0 && row.transportErrors === 0 && row.timeoutErrors === 0 && (row.unexpectedHttpErrors ?? 0) === 0).length;
  const lines = [
    `# KokoW Performance Lab run ${manifest.runId}`,
    "",
    `- Status: **${summary.status}**`,
    `- Profile: \`${manifest.profile}\`; framework: \`${manifest.framework}\`; commit: \`${manifest.environment.repository.frameworkSha}\``,
    `- Workloads: ${observations.length}; valid observations: ${pass}; failed observations: ${observations.length - pass}`,
    `- Host: ${manifest.environment.operatingSystem.platform} ${manifest.environment.operatingSystem.arch}; CPU: ${manifest.environment.cpu.model}`,
    `- RSS samples: ${summary.resourceSummary?.sampleCount ?? 0}; peak RSS: ${summary.resourceSummary?.peakRssBytes ?? "NOT_MEASURED"} bytes`,
    `- CPU samples: ${summary.resourceSummary?.cpuSampleCount ?? 0}; peak CPU: ${summary.resourceSummary?.peakCpuPercent ?? "NOT_MEASURED"}% (100% = one logical core)`,
    `- Load generator: peak CPU ${observations.length ? Math.max(...observations.map((row: any) => typeof row.loadGeneratorCpuPercent === "number" ? row.loadGeneratorCpuPercent : 0)).toFixed(2) : "NOT_MEASURED"}%; event-loop p99 is recorded per observation`,
    `- First valid response startup: ${summary.startupSummary?.medianMs ?? "NOT_MEASURED"} ms median`,
    `- Monitoring: ${manifest.configuration?.monitoring ?? "NOT_MEASURED"}; monitor stop overhead: ${summary.resourceSummary?.monitorStopOverheadMs ?? "NOT_MEASURED"} ms`,
    "",
    "## Measurements",
    "",
    "| Workload | Concurrency | Avg in-flight | Payload | Attempted | Completed | Successful | Requests/s | P50 ms | P90 ms | P95 ms | P99 ms | P99.9 ms | Error rate | Connections | Reused |",
    "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
  ];
  for (const row of observations) lines.push(`| ${row.workload} | ${row.requestedConcurrency ?? "NOT_MEASURED"} | ${typeof row.averageInFlight === "number" ? row.averageInFlight.toFixed(3) : "NOT_MEASURED"} | ${row.payloadBytes ?? "NOT_MEASURED"} | ${row.requestsAttempted ?? "NOT_MEASURED"} | ${row.requestsCompleted ?? row.completed ?? 0} | ${row.successful ?? row.completed ?? 0} | ${typeof row.throughputPerSecond === "number" ? row.throughputPerSecond.toFixed(2) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p50 === "number" ? row.latencyMs.p50.toFixed(3) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p90 === "number" ? row.latencyMs.p90.toFixed(3) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p95 === "number" ? row.latencyMs.p95.toFixed(3) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p99 === "number" ? row.latencyMs.p99.toFixed(3) : "NOT_MEASURED"} | ${typeof row.latencyMs?.p99_9 === "number" ? row.latencyMs.p99_9.toFixed(3) : "NOT_MEASURED"} | ${typeof row.errorRate === "number" ? (row.errorRate * 100).toFixed(3) + "%" : "NOT_MEASURED"} | ${row.connectionCreated ?? "NOT_MEASURED"} | ${row.connectionReused ?? "NOT_MEASURED"} |`);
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
  if (existsSync(runDir)) {
    console.error(`BLOCKED: output directory already exists and will not be overwritten: ${runDir}`);
    process.exitCode = 2;
    return;
  }
  mkdirSync(join(runDir, "raw"), { recursive: true });
  const baseline = option("--baseline") ?? (process.argv.includes("--compare-latest") ? latestRun() : undefined);
  const requestedWorkloads = option("--workload")?.split(",") ?? config.workloads;
  const selectedWorkloads = requestedWorkloads.map(findWorkload).filter((workload): workload is Workload => workload !== undefined);
  const concurrency = option("--concurrency") ? [numberOption("--concurrency", 1)] : config.concurrency;
  const payloadSizes = option("--payload") ? [numberOption("--payload", 128)] : config.payloadBytes;
  const effectiveConfig: Config = {
    ...config,
    workloads: requestedWorkloads,
    concurrency,
    payloadBytes: payloadSizes,
    durationMs: option("--duration") ? numberOption("--duration", config.durationMs) : config.durationMs,
    warmupMs: option("--warmup") ? numberOption("--warmup", config.warmupMs) : config.warmupMs,
    repeats: option("--repeats") ? numberOption("--repeats", config.repeats) : config.repeats,
    optimize: option("--optimize", config.optimize)!,
    monitoring: option("--monitoring", config.monitoring ?? "on") as "on" | "off",
    mode: option("--mode", config.mode ?? "closed") as "closed" | "open",
    offeredRatePerSecond: decimalOption("--rate", config.offeredRatePerSecond),
    maxLoadGeneratorCpuPercent: decimalOption("--max-load-cpu", config.maxLoadGeneratorCpuPercent ?? 90),
  };
  const expectedScenarioCount = selectedWorkloads.reduce((count, workload) => count + workloadVariants(workload).length, 0) * payloadSizes.length * effectiveConfig.repeats * concurrency.length;
  const manifest: any = { schemaVersion: 1, runId, profile, framework, createdAt: new Date().toISOString(), status: "PASS", command: process.argv.slice(2), configPath: join("benchmarks", "performance", "configs", `${profile}.json`), expectedScenarioCount };
  const rawRows: any[] = [];
  const resources: ResourceSample[] = [];
  let buildError: string | undefined;
  const adapterManifest = readAdapterManifest(framework);
  const adapter = adapterManifest && adapterManifest.execution && adapterPlatformSupported(adapterManifest) && !["BLOCKED", "NOT_SUPPORTED"].includes(adapterManifest.status)
    ? (() => { try { return buildAdapter(root, adapterManifest, effectiveConfig.optimize); } catch (error) { buildError = error instanceof Error ? error.message : String(error); return undefined; } })()
    : undefined;
  manifest.adapter = adapterManifest ? { id: adapterManifest.id, displayName: adapterManifest.displayName, status: adapterManifest.status, upstream: adapterManifest.upstream, toolchain: adapterManifest.toolchain, artifacts: adapterManifest.artifacts, execution: adapterManifest.execution, contract: adapterManifest.contract, evidence: adapterManifest.evidence } : undefined;
  if (!adapterManifest) {
    manifest.status = "INVALID";
    manifest.reason = `Unknown adapter '${framework}': no adapter.json exists.`;
  } else if (["BLOCKED", "NOT_SUPPORTED"].includes(adapterManifest.status)) {
    manifest.status = adapterManifest.status;
    manifest.reason = `${adapterManifest.status}: ${adapterManifest.evidence.result}; no performance number was generated.`;
  } else if (!adapterPlatformSupported(adapterManifest)) {
    manifest.status = "NOT_RUN";
    manifest.reason = `Adapter ${framework} is not supported on ${process.platform}; declared platforms: ${adapterManifest.toolchain.platforms.join(", ")}.`;
  } else if (buildError) {
    manifest.status = "BUILD_FAILED";
    manifest.reason = buildError;
  }
  const binary = adapter?.binary;
  manifest.environment = fingerprint(root, { binary, optimize: effectiveConfig.optimize, workers: adapterManifest?.execution?.workers.count ?? effectiveConfig.concurrency.join(","), configuration: effectiveConfig });
  manifest.environment.benchmark.workloadContractVersion = WORKLOAD_CONTRACT_VERSION;
  manifest.environment.benchmark.monitoring = effectiveConfig.monitoring;
  manifest.environment.benchmark.mode = effectiveConfig.mode;
  manifest.configuration = effectiveConfig;
  writeFileSync(join(runDir, "configuration.json"), JSON.stringify(effectiveConfig, null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "effective-config.json"), JSON.stringify(effectiveConfig, null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "environment.json"), JSON.stringify(manifest.environment, null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "framework-versions.json"), JSON.stringify({ framework, commit: adapterManifest?.upstream.commit, adapter: adapterManifest ? `benchmarks/performance/adapters/${framework}/adapter.json` : "UNKNOWN", binarySha256: adapter?.binarySha256, compiler: manifest.environment.toolchain.zig }, null, 2) + "\n", { flag: "wx" });
  if (buildError) {
    manifest.status = "BUILD_FAILED";
    manifest.reason = buildError;
  } else if (!adapter) {
    // The adapter was intentionally classified as NOT_RUN/blocked above.
  } else if (selectedWorkloads.length !== requestedWorkloads.length) {
    manifest.status = "INVALID";
    manifest.reason = `Unknown workload requested: ${requestedWorkloads.filter(id => !findWorkload(id)).join(", ")}`;
  } else if (effectiveConfig.concurrency.some(value => value > effectiveConfig.safety.maxConcurrency) || effectiveConfig.durationMs > effectiveConfig.safety.maxDurationMs) {
    manifest.status = "BLOCKED";
    manifest.reason = "Requested profile exceeds its configured safety limits";
  } else {
    for (const baseWorkload of selectedWorkloads) for (const workload of workloadVariants(baseWorkload)) for (const payloadSize of payloadSizes) for (let repeat = 1; repeat <= effectiveConfig.repeats; repeat++) {
      try {
        const scenario = await runScenario(workload, effectiveConfig, payloadSize, repeat, concurrency, adapter);
        rawRows.push(...scenario.observations.map(row => ({ ...row, stderr: scenario.stderr, stop: scenario.stop })));
        if (!scenario.stop.portReleased) manifest.status = "FAIL";
        resources.push(...scenario.resources);
        if (typeof effectiveConfig.maxProcessRssBytes === "number") {
          const rss = scenario.resources.map(sample => sample.rssBytes).filter((value): value is number => typeof value === "number" && Number.isFinite(value));
          const peak = rss.length ? Math.max(...rss) : 0;
          if (peak > effectiveConfig.maxProcessRssBytes) {
            manifest.status = "FAIL";
            manifest.reason = `process RSS ${peak} exceeded configured limit ${effectiveConfig.maxProcessRssBytes}`;
          }
        }
        if ((effectiveConfig.cooldownMs ?? 0) > 0) await delay(effectiveConfig.cooldownMs);
      } catch (error) {
        rawRows.push({ workload: workload.id, workloadVariant: workload.variantId ?? "default", category: workload.category, repeat, payloadBytes: payloadSize, status: "FAIL", error: error instanceof Error ? error.message : String(error), completed: 0, failed: 1, cancelled: 0, pending: 0, transportErrors: 1, timeoutErrors: 0, validationFailures: ["scenario failed"] });
        manifest.status = "FAIL";
      }
    }
  }
  if (manifest.status === "PASS" && rawRows.length === 0) {
    manifest.status = "NOT_RUN";
    manifest.reason = "No scenario produced an observation";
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
      monitorStopOverheadMs: rawRows.length ? Math.max(...rawRows.map(row => row.monitorOverheadMs).filter((value): value is number => typeof value === "number" && Number.isFinite(value)), 0) : "NOT_MEASURED",
    },
    startupSummary: {
      sampleCount: startupValues.length,
      medianMs: startupValues.length ? percentile(startupValues, 0.5) : "NOT_MEASURED",
      minimumMs: startupValues.length ? Math.min(...startupValues) : "NOT_MEASURED",
      maximumMs: startupValues.length ? Math.max(...startupValues) : "NOT_MEASURED",
    },
    generatedAt: new Date().toISOString(),
  };
  const hasRequestFailure = rawRows.some(row => (row.successful ?? row.completed ?? 0) === 0 || row.transportErrors > 0 || row.timeoutErrors > 0 || row.unexpectedHttpErrors > 0 || row.validationFailures?.length);
  if (["PASS", "INCONCLUSIVE"].includes(manifest.status) && hasRequestFailure) manifest.status = summary.status = "FAIL";
  else if (manifest.status === "PASS" && rawRows.some(row => row.loadGeneratorCpuSaturated)) {
    manifest.status = summary.status = "INCONCLUSIVE";
    manifest.reason = "Load generator CPU saturation exceeded the configured measurement budget";
  }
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
  writeFileSync(join(runDir, "validation.json"), JSON.stringify(roundNumbers(rawRows.map(row => ({ workload: row.workload, repeat: row.repeat, attempted: row.requestsAttempted, completed: row.requestsCompleted ?? row.completed, successful: row.successful ?? row.completed, httpErrors: row.httpErrors, transportErrors: row.transportErrors, timeoutErrors: row.timeoutErrors, errorRate: row.errorRate, validationFailures: row.validationFailures }))), null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "summary.json"), JSON.stringify(roundNumbers(summary), null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "commands.json"), JSON.stringify({
    command: process.argv,
    build: adapter?.execution ? { cwd: adapter.workingDirectory, program: adapter.execution.build.program, args: adapter.execution.build.args.map(arg => arg.replaceAll("{optimize}", effectiveConfig.optimize)) } : "NOT_RUN",
    run: adapter?.execution ? { cwd: adapter.workingDirectory, program: adapter.binary, args: adapter.execution.runtimeArgs } : "NOT_RUN",
  }, null, 2) + "\n", { flag: "wx" });
  writeFileSync(join(runDir, "comparison.json"), JSON.stringify(roundNumbers(comparison), null, 2) + "\n", { flag: "wx" });
  const preEvidence = validateRunEvidence(runDir, adapter ? expectedScenarioCount : 0);
  if (!preEvidence.ok && manifest.status === "PASS") {
    manifest.status = summary.status = "INVALID";
    manifest.reason = `Evidence validation failed: ${preEvidence.errors.join("; ")}`;
    writeFileSync(join(runDir, "manifest.json"), JSON.stringify(roundNumbers(manifest), null, 2) + "\n");
    writeFileSync(join(runDir, "summary.json"), JSON.stringify(roundNumbers(summary), null, 2) + "\n");
  }
  writeFileSync(join(runDir, "report.md"), reportMarkdown({ ...manifest, environment: manifest.environment }, summary, comparison), { flag: "wx" });
  writeChecksums(runDir);
  const evidence = validateRunEvidence(runDir, adapter ? expectedScenarioCount : 0);
  writeFileSync(join(runDir, "evidence-validation.json"), JSON.stringify(roundNumbers(evidence), null, 2) + "\n", { flag: "wx" });
  if (!evidence.ok && manifest.status === "PASS") {
    manifest.status = summary.status = "INVALID";
    manifest.reason = `Evidence validation failed: ${evidence.errors.join("; ")}`;
    writeFileSync(join(runDir, "manifest.json"), JSON.stringify(roundNumbers(manifest), null, 2) + "\n");
    writeFileSync(join(runDir, "summary.json"), JSON.stringify(roundNumbers(summary), null, 2) + "\n");
    writeFileSync(join(runDir, "report.md"), reportMarkdown({ ...manifest, environment: manifest.environment }, summary, comparison));
    unlinkSync(join(runDir, "checksums.sha256"));
    writeChecksums(runDir);
  }
  console.log(JSON.stringify({ runId, runDir, status: summary.status, workloadObservations: rawRows.length, baseline: comparison.status }, null, 2));
  if (["FAIL", "REGRESSION", "INVALID", "BUILD_FAILED", "BLOCKED"].includes(summary.status)) process.exitCode = 1;
}

await main();
