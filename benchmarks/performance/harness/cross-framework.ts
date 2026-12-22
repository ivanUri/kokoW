import { readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { verifyChecksums, validateRunEvidence } from "./evidence.ts";
import { summarize } from "./statistics.ts";

type Numeric = number | null;
export type CrossFrameworkResult = {
  status: "PASS" | "DESCRIPTIVE" | "INVALID" | "NOT_RUN";
  frameworks: Array<{ id: string; commit: string; binarySha256: string }>;
  rows: unknown[];
  reason?: string;
};

const numeric = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value);
const same = (left: unknown, right: unknown) => JSON.stringify(left) === JSON.stringify(right);

function json(path: string): any {
  return JSON.parse(readFileSync(path, "utf8"));
}

function errorRate(row: any): Numeric {
  if (numeric(row.errorRate)) return row.errorRate;
  if (numeric(row.requestsAttempted) && row.requestsAttempted > 0) {
    return ((row.failed ?? 0) + (row.cancelled ?? 0) + (row.pending ?? 0)) / row.requestsAttempted;
  }
  return null;
}

function observationKey(row: any): string {
  return `${row.workload}|${row.workloadVariant ?? "default"}|${row.requestedConcurrency}|${row.payloadBytes}`;
}

function metric(rows: any[], selector: (row: any) => unknown): { median: Numeric; mad: Numeric; cv: Numeric; count: number } {
  const values = rows.map(selector).filter(numeric);
  const summary = summarize(values);
  return { median: summary.median, mad: summary.medianAbsoluteDeviation, cv: summary.coefficientOfVariation, count: values.length };
}

function contract(manifest: any): unknown {
  const environment = manifest.environment ?? {};
  const benchmark = environment.benchmark ?? {};
  return {
    operatingSystem: environment.operatingSystem,
    cpu: environment.cpu,
    toolchain: environment.toolchain,
    dependencyManifestSha256: environment.repository?.dependencyManifestSha256,
    optimize: benchmark.optimize,
    loadGenerator: benchmark.loadGenerator,
    topology: benchmark.topology,
    cpuAffinity: benchmark.cpuAffinity,
    powerMode: benchmark.powerMode,
    workloadContractVersion: benchmark.workloadContractVersion,
    configuration: benchmark.configuration,
  };
}

export function measuredFrameworkCommit(manifest: any): string {
  const measured = manifest.environment?.repository?.frameworkSha;
  if (manifest.framework === "kokow" && typeof measured === "string" && /^[0-9a-f]{40}$/.test(measured)) return measured;
  return manifest.adapter?.upstream?.commit ?? "NOT_MEASURED";
}

function loadRun(runDir: string): { manifest: any; summary: any } | { error: string } {
  try {
    const manifest = json(join(runDir, "manifest.json"));
    const summary = json(join(runDir, "summary.json"));
    const evidence = validateRunEvidence(runDir, manifest.expectedScenarioCount ?? summary.observations?.length ?? 0);
    const checksums = verifyChecksums(runDir);
    if (!evidence.ok || !checksums.ok) return { error: `invalid evidence in ${runDir}: ${[...evidence.errors, ...checksums.errors].join("; ")}` };
    if (manifest.status !== "PASS" || summary.status !== "PASS") return { error: `run ${runDir} is not PASS` };
    if (!Array.isArray(summary.observations) || summary.observations.length === 0) return { error: `run ${runDir} has no observations` };
    return { manifest, summary };
  } catch (error) {
    return { error: `cannot read ${runDir}: ${error instanceof Error ? error.message : String(error)}` };
  }
}

export function compareCrossFramework(runDirectories: readonly string[]): CrossFrameworkResult {
  if (runDirectories.length < 2) return { status: "NOT_RUN", frameworks: [], rows: [], reason: "at least two verified run directories are required" };
  const loaded = runDirectories.map(path => loadRun(resolve(path)));
  const failure = loaded.find((value): value is { error: string } => "error" in value);
  if (failure) return { status: "INVALID", frameworks: [], rows: [], reason: failure.error };
  const runs = loaded as Array<{ manifest: any; summary: any }>;
  if (!runs.every((run, index) => runs.findIndex(candidate => candidate.manifest.framework === run.manifest.framework) === index)) {
    return { status: "INVALID", frameworks: [], rows: [], reason: "cross-framework comparison requires distinct framework identities" };
  }
  const firstContract = contract(runs[0].manifest);
  if (!runs.every(run => same(contract(run.manifest), firstContract))) {
    return { status: "INVALID", frameworks: [], rows: [], reason: "hardware, toolchain, load generator or effective workload contract differs" };
  }
  const keys = runs.map(run => [...new Set(run.summary.observations.map(observationKey))].sort());
  if (!keys.every(keySet => same(keySet, keys[0]))) {
    return { status: "INVALID", frameworks: [], rows: [], reason: "workload, variant, concurrency or payload matrix is asymmetric" };
  }
  const workers = runs.map(run => String(run.manifest.environment?.benchmark?.workerCount ?? "NOT_MEASURED"));
  const workerParity = workers.every(value => value === workers[0]);
  const rows = keys[0].map(key => {
    const [workload, workloadVariant, requestedConcurrency, payloadBytes] = key.split("|");
    return {
      workload,
      workloadVariant,
      requestedConcurrency: Number(requestedConcurrency),
      payloadBytes: Number(payloadBytes),
      frameworks: runs.map(run => {
        const observations = run.summary.observations.filter((row: any) => observationKey(row) === key);
        return {
          framework: run.manifest.framework,
          commit: measuredFrameworkCommit(run.manifest),
          binarySha256: run.manifest.environment?.binary?.sha256 ?? "NOT_MEASURED",
          repetitions: observations.length,
          throughputPerSecond: metric(observations, row => row.throughputPerSecond),
          p50Ms: metric(observations, row => row.latencyMs?.p50),
          p95Ms: metric(observations, row => row.latencyMs?.p95),
          p99Ms: metric(observations, row => row.latencyMs?.p99),
          errorRate: metric(observations, errorRate),
          peakRssBytes: numeric(run.summary.resourceSummary?.peakRssBytes) ? run.summary.resourceSummary.peakRssBytes : null,
          validationStatus: observations.every((row: any) => row.outcomeInvariant === true && row.failed === 0) ? "PASS" : "FAIL",
        };
      }),
    };
  });
  const enoughRepetitions = rows.every((row: any) => row.frameworks.every((framework: any) => framework.repetitions >= 3));
  const completeMetrics = rows.every((row: any) => row.frameworks.every((framework: any) =>
    framework.throughputPerSecond.count === framework.repetitions &&
    framework.p50Ms.count === framework.repetitions &&
    framework.p95Ms.count === framework.repetitions &&
    framework.p99Ms.count === framework.repetitions &&
    numeric(framework.peakRssBytes)));
  return {
    status: workerParity && enoughRepetitions && completeMetrics ? "PASS" : "DESCRIPTIVE",
    frameworks: runs.map(run => ({ id: run.manifest.framework, commit: measuredFrameworkCommit(run.manifest), binarySha256: run.manifest.environment?.binary?.sha256 ?? "NOT_MEASURED" })),
    rows,
    reason: workerParity && enoughRepetitions && completeMetrics ? "verified comparison with equivalent host/toolchain/configuration and at least three repetitions" : !workerParity ? "worker budgets differ; numbers are descriptive and are not a ranking" : !enoughRepetitions ? "fewer than three repetitions; numbers are descriptive and are not a ranking" : "required latency/throughput/RSS metrics are missing; numbers are descriptive and are not a ranking",
  };
}

if (process.argv[1]?.endsWith("cross-framework.ts")) {
  const args = process.argv.slice(2);
  const outputIndex = process.argv.indexOf("--output");
  const output = outputIndex >= 0 ? process.argv[outputIndex + 1] : undefined;
  const runs: string[] = [];
  for (let index = 0; index < args.length; index++) {
    if (args[index] === "--output") { index++; continue; }
    if (!args[index].startsWith("--")) runs.push(args[index]);
  }
  const result = compareCrossFramework(runs);
  if (output) writeFileSync(resolve(output), JSON.stringify(result, null, 2) + "\n", { flag: "wx" });
  console.log(JSON.stringify(result, null, 2));
  if (result.status === "INVALID") process.exitCode = 1;
}
