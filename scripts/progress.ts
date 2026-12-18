/** Report the locked initial P0 ledger, keeping configuration separate from proof. */
import { readFileSync } from "node:fs";
import { parseArgs } from "node:util";

const allowed = ["MISSING", "IMPLEMENTED", "CONFIGURED", "BLOCKED", "FAILED", "VERIFIED"] as const;
type Status = typeof allowed[number];
type Requirement = { title: string; status: Status; evidence: string };

const rows: Record<string, Requirement> = {};
for (const line of readFileSync(new URL("../docs/PROGRESS.md", import.meta.url), "utf8").split(/\r?\n/)) {
  if (!/^\| (?:BASE|P[0-9])-\d+ \|/.test(line)) continue;
  const fields = line.replace(/^\||\|$/g, "").split("|").map(value => value.trim());
  if (fields.length !== 4) throw new Error(`Invalid ledger row: ${line}`);
  const [id, title, status, evidence] = fields;
  if (Object.hasOwn(rows, id) || !allowed.includes(status as Status) || !evidence)
    throw new Error(`Invalid or duplicate requirement: ${id}`);
  rows[id] = { title, status: status as Status, evidence };
}
const items = Object.entries(rows);
if (!items.length) throw new Error("Empty progress ledger");

const { values } = parseArgs({ options: { json: { type: "boolean" } } });
const counts: Partial<Record<Status, number>> = {};
for (const status of [...allowed].sort()) {
  const count = items.filter(([, row]) => row.status === status).length;
  if (count) counts[status] = count;
}
const report = { scope: "initial P0 ledger only", total: items.length, verified: counts.VERIFIED ?? 0, counts, requirements: rows };
const matrix = JSON.parse(readFileSync(new URL("../docs/FEATURE_MATRIX.json", import.meta.url), "utf8")) as {
  schema_version: number;
  statuses: string[];
  features: Array<{
    id: string;
    scope: string;
    dependencies: string[];
    public_api: string;
    implementation_status: string;
    test_status: string;
    acceptance_criteria: string;
    evidence: string[];
    platform: string | null;
    blocker: string | null;
    commit: string | null;
  }>;
};
if (matrix.schema_version !== 1 || !matrix.features.length) throw new Error("Invalid feature matrix schema");
const featureIds = new Set<string>();
for (const feature of matrix.features) {
  if (featureIds.has(feature.id) || !matrix.statuses.includes(feature.implementation_status))
    throw new Error(`Invalid or duplicate feature: ${feature.id}`);
  if (!feature.scope || !feature.public_api || !feature.acceptance_criteria || !feature.evidence.length)
    throw new Error(`Incomplete feature record: ${feature.id}`);
  featureIds.add(feature.id);
}
for (const feature of matrix.features) {
  for (const dependency of feature.dependencies) {
    if (!featureIds.has(dependency) || dependency === feature.id)
      throw new Error(`Invalid dependency ${dependency} for ${feature.id}`);
  }
}
const featureCounts: Record<string, number> = {};
for (const feature of matrix.features) featureCounts[feature.implementation_status] = (featureCounts[feature.implementation_status] ?? 0) + 1;
const featureReport = {
  total: matrix.features.length,
  counts: featureCounts,
  features: matrix.features,
};
if (values.json) console.log(JSON.stringify({ ...report, feature_matrix: featureReport }, null, 2));
else {
  console.log(`Verified: ${report.verified}/${report.total} (${report.scope})`);
  for (const [status, count] of Object.entries(counts)) console.log(`${status}: ${count}`);
  for (const [id, row] of items) if (row.status !== "VERIFIED") console.log(`${id}: ${row.status} — ${row.title}`);
  console.log(`Feature matrix: ${featureReport.total} records`);
  for (const [status, count] of Object.entries(featureCounts)) console.log(`  ${status}: ${count}`);
}
