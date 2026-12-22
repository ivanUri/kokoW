export type Summary = {
  count: number;
  min: number | null;
  median: number | null;
  mean: number | null;
  max: number | null;
  p50: number | null;
  p95: number | null;
  p99: number | null;
  standardDeviation: number | null;
  medianAbsoluteDeviation: number | null;
  coefficientOfVariation: number | null;
};

export function percentile(values: readonly number[], fraction: number): number | null {
  if (values.length === 0) return null;
  if (!Number.isFinite(fraction) || fraction < 0 || fraction > 1) throw new Error("percentile must be between 0 and 1");
  const sorted = [...values].sort((a, b) => a - b);
  const index = Math.min(sorted.length - 1, Math.max(0, Math.ceil(sorted.length * fraction) - 1));
  return sorted[index] ?? null;
}

export function summarize(values: readonly number[]): Summary {
  if (values.length === 0) return { count: 0, min: null, median: null, mean: null, max: null, p50: null, p95: null, p99: null, standardDeviation: null, medianAbsoluteDeviation: null, coefficientOfVariation: null };
  const mean = values.reduce((sum, value) => sum + value, 0) / values.length;
  const variance = values.reduce((sum, value) => sum + ((value - mean) ** 2), 0) / values.length;
  const median = percentile(values, 0.5);
  const medianAbsoluteDeviation = median === null ? null : percentile(values.map(value => Math.abs(value - median)), 0.5);
  return {
    count: values.length,
    min: Math.min(...values),
    median,
    mean,
    max: Math.max(...values),
    p50: percentile(values, 0.5),
    p95: percentile(values, 0.95),
    p99: percentile(values, 0.99),
    standardDeviation: Math.sqrt(variance),
    medianAbsoluteDeviation,
    coefficientOfVariation: mean !== 0 ? Math.sqrt(variance) / Math.abs(mean) : null,
  };
}

export function roundNumbers(value: unknown): unknown {
  if (typeof value === "number" && Number.isFinite(value)) return Number(value.toFixed(4));
  if (Array.isArray(value)) return value.map(roundNumbers);
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, roundNumbers(item)]));
  return value;
}
