import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { percentile } from "./statistics.ts";

export type RegressionStatus = "PASS" | "FAIL" | "INCONCLUSIVE";
export type RegressionComparison = { status: RegressionStatus; rows: unknown[]; reason?: string; rssDelta?: number | null; rssRegression?: boolean };

const numeric = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value);

function medianMetric(rows: any[], selector: (row: any) => unknown): number | null {
  return percentile(rows.map(selector).filter(numeric), 0.5);
}

function spread(values: number[]): number | null {
  const middle = percentile(values, 0.5);
  return middle !== null && middle > 0 ? (Math.max(...values) - Math.min(...values)) / middle : null;
}

function errors(row: any): number {
  return (row.transportErrors ?? 0) + (row.timeoutErrors ?? 0) + (row.validationFailures?.length ?? 0);
}

export function compareBaseline(summary: any, baselinePath: string | undefined, currentManifest: any): RegressionComparison {
  if (!baselinePath) return { status: "INCONCLUSIVE", rows: [], reason: "no verified baseline was supplied" };
  try {
    const baselineDirectory = resolve(baselinePath);
    const baseline = JSON.parse(readFileSync(join(baselineDirectory, "summary.json"), "utf8"));
    const baselineManifest = JSON.parse(readFileSync(join(baselineDirectory, "manifest.json"), "utf8"));
    const currentEnvironment = currentManifest.environment?.operatingSystem;
    const baselineEnvironment = baselineManifest.environment?.operatingSystem;
    if (baselineManifest.framework !== currentManifest.framework || baselineEnvironment?.platform !== currentEnvironment?.platform || baselineEnvironment?.arch !== currentEnvironment?.arch || baselineManifest.environment?.cpu?.model !== currentManifest.environment?.cpu?.model || baselineManifest.environment?.benchmark?.optimize !== currentManifest.environment?.benchmark?.optimize) {
      return { status: "INCONCLUSIVE", rows: [], reason: "baseline environment or framework configuration is incompatible" };
    }
    const currentObservations = summary.observations ?? [];
    const baselineObservations = baseline.observations ?? [];
    if (currentObservations.length === 0 || baselineObservations.length === 0) return { status: "INCONCLUSIVE", rows: [], reason: "baseline or current run has no observations" };

    const rows: any[] = [];
    let inconclusive = false;
    let incomplete = false;
    let regression = false;
    const seen = new Set<string>();
    for (const current of currentObservations) {
      const key = `${current.workload}|${current.requestedConcurrency}|${current.payloadBytes}`;
      if (seen.has(key)) continue;
      seen.add(key);
      const currentMatches = currentObservations.filter((row: any) => row.workload === current.workload && row.requestedConcurrency === current.requestedConcurrency && row.payloadBytes === current.payloadBytes);
      const baselineMatches = baselineObservations.filter((row: any) => row.workload === current.workload && row.requestedConcurrency === current.requestedConcurrency && row.payloadBytes === current.payloadBytes);
      if (currentMatches.length < 3 || baselineMatches.length < 3) { inconclusive = true; incomplete = true; continue; }
      const currentThroughput = medianMetric(currentMatches, row => row.throughputPerSecond);
      const baselineThroughput = medianMetric(baselineMatches, row => row.throughputPerSecond);
      const currentP95 = medianMetric(currentMatches, row => row.latencyMs?.p95);
      const baselineP95 = medianMetric(baselineMatches, row => row.latencyMs?.p95);
      const currentP99 = medianMetric(currentMatches, row => row.latencyMs?.p99);
      const baselineP99 = medianMetric(baselineMatches, row => row.latencyMs?.p99);
      if (currentThroughput === null || baselineThroughput === null || currentP95 === null || baselineP95 === null || baselineThroughput <= 0 || baselineP95 <= 0) { inconclusive = true; incomplete = true; continue; }
      const throughputDelta = (currentThroughput - baselineThroughput) / baselineThroughput;
      const p95Delta = (currentP95 - baselineP95) / baselineP95;
      const p99Delta = currentP99 !== null && baselineP99 !== null && baselineP99 > 0 ? (currentP99 - baselineP99) / baselineP99 : null;
      const failed = currentMatches.reduce((sum: number, row: any) => sum + errors(row), 0) > baselineMatches.reduce((sum: number, row: any) => sum + errors(row), 0);
      const noisy = [
        spread(currentMatches.map((row: any) => row.throughputPerSecond).filter(numeric)),
        spread(baselineMatches.map((row: any) => row.throughputPerSecond).filter(numeric)),
        spread(currentMatches.map((row: any) => row.latencyMs?.p95).filter(numeric)),
        spread(baselineMatches.map((row: any) => row.latencyMs?.p95).filter(numeric)),
      ].some(value => value !== null && value > 0.10);
      if (noisy) inconclusive = true;
      const row = { workload: current.workload, requestedConcurrency: current.requestedConcurrency, payloadBytes: current.payloadBytes, repetitions: currentMatches.length, throughputDelta, p95Delta, p99Delta, noisy, regression: !noisy && (throughputDelta < -0.05 || p95Delta > 0.05 || (p99Delta !== null && p99Delta > 0.10) || failed) };
      rows.push(row);
      if (row.regression) regression = true;
    }

    const currentPeakRss = summary.resourceSummary?.peakRssBytes;
    const baselinePeakRss = baseline.resourceSummary?.peakRssBytes;
    const rssDelta = numeric(currentPeakRss) && numeric(baselinePeakRss) && baselinePeakRss > 0 ? (currentPeakRss - baselinePeakRss) / baselinePeakRss : null;
    const rssRegression = rssDelta !== null && rssDelta > 0.05;
    if (rssDelta === null) { inconclusive = true; incomplete = true; }
    if (rssRegression) regression = true;
    return {
      status: inconclusive ? "INCONCLUSIVE" : regression ? "FAIL" : "PASS",
      rows,
      rssDelta,
      rssRegression,
      reason: incomplete ? "baseline or current run lacked compatible repetitions or RSS samples" : inconclusive ? "repetition dispersion exceeded the configured noise tolerance" : undefined,
    };
  } catch (error) {
    return { status: "INCONCLUSIVE", rows: [], reason: `baseline unavailable: ${error instanceof Error ? error.message : String(error)}` };
  }
}
