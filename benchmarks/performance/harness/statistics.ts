export type Summary = {
  count: number;
  min: number | null;
  median: number | null;
  mean: number | null;
  max: number | null;
  p50: number | null;
  p90: number | null;
  p95: number | null;
  p99: number | null;
  p99_9: number | null;
  standardDeviation: number | null;
  medianAbsoluteDeviation: number | null;
  coefficientOfVariation: number | null;
  approximate?: boolean;
  histogramBins?: number;
};

/**
 * Bounded-memory latency accumulator. Values are placed in a logarithmic
 * histogram instead of retaining one array entry per request. The exported
 * percentiles are intentionally marked approximate; exact small-sample
 * summaries continue to use `summarize()` for unit-test and control paths.
 */
export class StreamingSummary {
  private readonly bins: Uint32Array;
  private readonly logBase: number;
  private readonly logStep: number;
  private countValue = 0;
  private minValue = Number.POSITIVE_INFINITY;
  private maxValue = Number.NEGATIVE_INFINITY;
  private meanValue = 0;
  private m2Value = 0;

  constructor(binCount = 4096, logBase = 1.01) {
    if (!Number.isInteger(binCount) || binCount < 64) throw new Error("streaming histogram requires at least 64 bins");
    if (!Number.isFinite(logBase) || logBase <= 1) throw new Error("streaming histogram base must be greater than one");
    this.bins = new Uint32Array(binCount);
    this.logBase = logBase;
    this.logStep = Math.log(logBase);
  }

  add(value: number): void {
    if (!Number.isFinite(value) || value < 0) return;
    const index = value === 0 ? 0 : Math.min(this.bins.length - 1, Math.ceil(Math.log1p(value) / this.logStep));
    this.bins[index]++;
    this.countValue++;
    this.minValue = Math.min(this.minValue, value);
    this.maxValue = Math.max(this.maxValue, value);
    const delta = value - this.meanValue;
    this.meanValue += delta / this.countValue;
    this.m2Value += delta * (value - this.meanValue);
  }

  get count(): number { return this.countValue; }

  merge(other: StreamingSummary): void {
    if (this.bins.length !== other.bins.length || this.logBase !== other.logBase) throw new Error("incompatible streaming histograms");
    for (let index = 0; index < this.bins.length; index++) this.bins[index] += other.bins[index] ?? 0;
    if (other.countValue === 0) return;
    const combined = this.countValue + other.countValue;
    const delta = other.meanValue - this.meanValue;
    this.m2Value += other.m2Value + delta * delta * this.countValue * other.countValue / combined;
    this.meanValue = (this.meanValue * this.countValue + other.meanValue * other.countValue) / combined;
    this.countValue = combined;
    this.minValue = Math.min(this.minValue, other.minValue);
    this.maxValue = Math.max(this.maxValue, other.maxValue);
  }

  private percentileValue(fraction: number): number | null {
    if (this.countValue === 0) return null;
    const rank = Math.min(this.countValue, Math.max(1, Math.ceil(this.countValue * fraction)));
    let seen = 0;
    for (let index = 0; index < this.bins.length; index++) {
      seen += this.bins[index] ?? 0;
      if (seen >= rank) return index === 0 ? 0 : Math.expm1(index * this.logStep);
    }
    return this.maxValue;
  }

  summary(): Summary {
    if (this.countValue === 0) return { count: 0, min: null, median: null, mean: null, max: null, p50: null, p90: null, p95: null, p99: null, p99_9: null, standardDeviation: null, medianAbsoluteDeviation: null, coefficientOfVariation: null, approximate: true, histogramBins: this.bins.length };
    const median = this.percentileValue(0.5);
    const mean = this.meanValue;
    const variance = this.m2Value / this.countValue;
    return {
      count: this.countValue,
      min: this.minValue,
      median,
      mean,
      max: this.maxValue,
      p50: median,
      p90: this.percentileValue(0.90),
      p95: this.percentileValue(0.95),
      p99: this.percentileValue(0.99),
      p99_9: this.percentileValue(0.999),
      standardDeviation: Math.sqrt(Math.max(0, variance)),
      // A bounded histogram cannot reconstruct the exact MAD without a
      // second distribution. Keep the field explicit instead of guessing.
      medianAbsoluteDeviation: null,
      coefficientOfVariation: mean !== 0 ? Math.sqrt(Math.max(0, variance)) / Math.abs(mean) : null,
      approximate: true,
      histogramBins: this.bins.length,
    };
  }
}

export function percentile(values: readonly number[], fraction: number): number | null {
  if (values.length === 0) return null;
  if (!Number.isFinite(fraction) || fraction < 0 || fraction > 1) throw new Error("percentile must be between 0 and 1");
  const sorted = [...values].sort((a, b) => a - b);
  const index = Math.min(sorted.length - 1, Math.max(0, Math.ceil(sorted.length * fraction) - 1));
  return sorted[index] ?? null;
}

export function summarize(values: readonly number[]): Summary {
  if (values.length === 0) return { count: 0, min: null, median: null, mean: null, max: null, p50: null, p90: null, p95: null, p99: null, p99_9: null, standardDeviation: null, medianAbsoluteDeviation: null, coefficientOfVariation: null };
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
    p90: percentile(values, 0.90),
    p95: percentile(values, 0.95),
    p99: percentile(values, 0.99),
    p99_9: percentile(values, 0.999),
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
