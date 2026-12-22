import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { summarize } from "./statistics.ts";

export type RegressionStatus = "PASS" | "REGRESSION" | "INVALID" | "INCONCLUSIVE" | "NOT_SUPPORTED" | "NOT_RUN";
export type RegressionComparison = { status: RegressionStatus; rows: unknown[]; reason?: string; rssDelta?: number | null; rssRegression?: boolean };

const numeric = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value);
const same = (left: unknown, right: unknown) => JSON.stringify(left) === JSON.stringify(right);

function comparableContract(manifest: any) {
  const environment = manifest?.environment ?? {};
  const benchmark = environment.benchmark ?? {};
  return {
    framework: manifest?.framework,
    operatingSystem: {
      platform: environment.operatingSystem?.platform,
      release: environment.operatingSystem?.release,
      arch: environment.operatingSystem?.arch,
    },
    cpu: {
      model: environment.cpu?.model,
      logicalCores: environment.cpu?.logicalCores,
      physicalCores: environment.cpu?.physicalCores,
    },
    toolchain: {
      node: environment.toolchain?.node,
      zig: environment.toolchain?.zig,
    },
    dependencyManifestSha256: environment.repository?.dependencyManifestSha256,
    optimize: benchmark.optimize,
    workerCount: benchmark.workerCount,
    topology: benchmark.topology,
    workloadContractVersion: benchmark.workloadContractVersion,
    configuration: benchmark.configuration,
  };
}

function metricStats(rows: any[], selector: (row: any) => unknown) {
  const values = rows.map(selector).filter(numeric);
  const summary = summarize(values);
  return { median: summary.median, mad: summary.medianAbsoluteDeviation, cv: summary.coefficientOfVariation, count: values.length };
}

function errorRate(row: any): number | null {
  if (numeric(row.errorRate)) return row.errorRate;
  const attempted = row.requestsAttempted;
  const errors = (row.unexpectedHttpErrors ?? 0) + (row.transportErrors ?? 0) + (row.timeoutErrors ?? 0) + (row.validationFailures?.length ?? 0);
  return numeric(attempted) && attempted > 0 ? errors / attempted : null;
}

function observationKey(row: any): string {
  return `${row.workload}|${row.workloadVariant ?? "default"}|${row.requestedConcurrency}|${row.payloadBytes}`;
}

function keys(rows: any[]): string[] {
  return [...new Set(rows.map(observationKey))].sort();
}

function noisy(stats: { median: number | null; mad: number | null; cv: number | null }): boolean {
  const madRatio = numeric(stats.mad) && numeric(stats.median) && stats.median !== 0 ? Math.abs(stats.mad / stats.median) : 0;
  return (numeric(stats.cv) && stats.cv > 0.15) || madRatio > 0.10;
}

export function compareBaseline(summary: any, baselinePath: string | undefined, currentManifest: any): RegressionComparison {
  if (!baselinePath) return { status: "INCONCLUSIVE", rows: [], reason: "no verified baseline was supplied" };
  try {
    const baselineDirectory = resolve(baselinePath);
    const baseline = JSON.parse(readFileSync(join(baselineDirectory, "summary.json"), "utf8"));
    const baselineManifest = JSON.parse(readFileSync(join(baselineDirectory, "manifest.json"), "utf8"));
    if (!same(comparableContract(baselineManifest), comparableContract(currentManifest))) {
      return { status: "INVALID", rows: [], reason: "baseline environment, toolchain, workload contract or effective configuration is incompatible" };
    }

    const currentObservations = summary.observations ?? [];
    const baselineObservations = baseline.observations ?? [];
    if (!Array.isArray(currentObservations) || !Array.isArray(baselineObservations) || currentObservations.length === 0 || baselineObservations.length === 0) {
      return { status: "NOT_RUN", rows: [], reason: "baseline or current run has no observations" };
    }
    const currentKeys = keys(currentObservations);
    const baselineKeys = keys(baselineObservations);
    if (!same(currentKeys, baselineKeys)) {
      return { status: "INVALID", rows: [], reason: "baseline and current workload/concurrency/payload sets are not symmetric" };
    }

    const rows: any[] = [];
    let inconclusive = false;
    let regression = false;
    for (const key of currentKeys) {
      const currentMatches = currentObservations.filter((row: any) => observationKey(row) === key);
      const baselineMatches = baselineObservations.filter((row: any) => observationKey(row) === key);
      if (currentMatches.length !== baselineMatches.length || currentMatches.length < 3) {
        inconclusive = true;
        rows.push({ key, repetitions: { current: currentMatches.length, baseline: baselineMatches.length }, status: "INCONCLUSIVE" });
        continue;
      }
      const currentThroughput = metricStats(currentMatches, row => row.throughputPerSecond);
      const baselineThroughput = metricStats(baselineMatches, row => row.throughputPerSecond);
      const currentP95 = metricStats(currentMatches, row => row.latencyMs?.p95);
      const baselineP95 = metricStats(baselineMatches, row => row.latencyMs?.p95);
      const currentP99 = metricStats(currentMatches, row => row.latencyMs?.p99);
      const baselineP99 = metricStats(baselineMatches, row => row.latencyMs?.p99);
      const currentErrors = metricStats(currentMatches, errorRate);
      const baselineErrors = metricStats(baselineMatches, errorRate);
      if (!numeric(currentThroughput.median) || !numeric(baselineThroughput.median) || !numeric(currentP95.median) || !numeric(baselineP95.median) || !numeric(currentErrors.median) || !numeric(baselineErrors.median) || baselineThroughput.median <= 0 || baselineP95.median <= 0) {
        inconclusive = true;
        rows.push({ key, status: "INCONCLUSIVE", reason: "required throughput, latency or error-rate evidence is missing" });
        continue;
      }
      const throughputDelta = (currentThroughput.median - baselineThroughput.median) / baselineThroughput.median;
      const p95Delta = (currentP95.median - baselineP95.median) / baselineP95.median;
      const p99Delta = numeric(currentP99.median) && numeric(baselineP99.median) && baselineP99.median > 0 ? (currentP99.median - baselineP99.median) / baselineP99.median : null;
      const errorRateDelta = currentErrors.median - baselineErrors.median;
      const rowNoisy = noisy(currentThroughput) || noisy(baselineThroughput) || noisy(currentP95) || noisy(baselineP95) || noisy(currentErrors) || noisy(baselineErrors);
      if (rowNoisy) inconclusive = true;
      const rowRegression = !rowNoisy && (throughputDelta < -0.05 || p95Delta > 0.05 || (p99Delta !== null && p99Delta > 0.10) || errorRateDelta > 0);
      const [workload, workloadVariant, requestedConcurrency, payloadBytes] = key.split("|");
      rows.push({
        workload,
        workloadVariant,
        requestedConcurrency: Number(requestedConcurrency),
        payloadBytes: Number(payloadBytes),
        repetitions: currentMatches.length,
        throughput: { current: currentThroughput, baseline: baselineThroughput },
        p95: { current: currentP95, baseline: baselineP95 },
        p99: { current: currentP99, baseline: baselineP99 },
        errorRate: { current: currentErrors, baseline: baselineErrors },
        throughputDelta,
        p95Delta,
        p99Delta,
        errorRateDelta,
        noisy: rowNoisy,
        regression: rowRegression,
      });
      if (rowRegression) regression = true;
    }

    const currentPeakRss = summary.resourceSummary?.peakRssBytes;
    const baselinePeakRss = baseline.resourceSummary?.peakRssBytes;
    const rssDelta = numeric(currentPeakRss) && numeric(baselinePeakRss) && baselinePeakRss > 0 ? (currentPeakRss - baselinePeakRss) / baselinePeakRss : null;
    const rssRegression = rssDelta !== null && rssDelta > 0.05;
    if (rssDelta === null) inconclusive = true;
    if (rssRegression) regression = true;
    return {
      status: regression ? "REGRESSION" : inconclusive ? "INCONCLUSIVE" : "PASS",
      rows,
      rssDelta,
      rssRegression,
      reason: rssDelta === null ? "RSS evidence is missing; comparison cannot be a verified pass" : inconclusive ? "repetition dispersion or evidence completeness exceeded the comparison tolerance" : undefined,
    };
  } catch (error) {
    return { status: "INVALID", rows: [], reason: `baseline unavailable or malformed: ${error instanceof Error ? error.message : String(error)}` };
  }
}
