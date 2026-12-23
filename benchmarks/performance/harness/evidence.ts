import { createHash } from "node:crypto";
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { isAbsolute, join, relative, resolve, sep } from "node:path";

const requiredArtifacts = [
  "manifest.json",
  "configuration.json",
  "effective-config.json",
  "environment.json",
  "framework-versions.json",
  "raw/http.json",
  "raw/resource-samples.csv",
  "validation.json",
  "summary.json",
  "commands.json",
  "comparison.json",
];

export type EvidenceValidation = {
  ok: boolean;
  errors: string[];
  expectedObservationCount: number;
  actualObservationCount: number;
  checksumVerified: boolean;
};

function json(path: string): any {
  return JSON.parse(readFileSync(path, "utf8"));
}

function filesUnder(directory: string, prefix = ""): string[] {
  const files: string[] = [];
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const name = prefix ? `${prefix}/${entry.name}` : entry.name;
    const path = join(directory, entry.name);
    if (entry.isDirectory()) files.push(...filesUnder(path, name));
    else files.push(name.replaceAll("\\", "/"));
  }
  return files;
}

function artifactPath(runDir: string, artifact: string): string | undefined {
  if (!artifact || artifact.includes("\\")) return undefined;
  const root = resolve(runDir);
  const candidate = resolve(root, ...artifact.split("/"));
  const rel = relative(root, candidate);
  if (!rel || rel === ".." || rel.startsWith(`..${sep}`) || isAbsolute(rel)) return undefined;
  return candidate;
}

function checkCounters(row: any, errors: string[], label: string): void {
  if (!["requestsAttempted", "successful", "failed", "cancelled", "pending"].every(key => Number.isInteger(row[key]) && row[key] >= 0)) return;
  if (row.requestsAttempted !== row.successful + row.failed + row.cancelled + row.pending) {
    errors.push(`${label}: attempted != successful + failed + cancelled + pending`);
  }
  if (row.outcomeInvariant !== true) errors.push(`${label}: outcomeInvariant is not true`);
}

export function validateRunEvidence(runDir: string, expectedObservationCount: number, requireCleanSource = false): EvidenceValidation {
  const errors: string[] = [];
  for (const artifact of requiredArtifacts) if (!existsSync(join(runDir, artifact))) errors.push(`missing artifact: ${artifact}`);
  if (errors.length > 0) return { ok: false, errors, expectedObservationCount, actualObservationCount: 0, checksumVerified: false };

  let manifest: any;
  let environment: any;
  let summary: any;
  let rows: any[];
  try {
    manifest = json(join(runDir, "manifest.json"));
    environment = json(join(runDir, "environment.json"));
    summary = json(join(runDir, "summary.json"));
    rows = json(join(runDir, "raw/http.json"));
  } catch (error) {
    errors.push(`malformed JSON artifact: ${error instanceof Error ? error.message : String(error)}`);
    return { ok: false, errors, expectedObservationCount, actualObservationCount: 0, checksumVerified: false };
  }
  if (!Array.isArray(rows)) errors.push("raw/http.json is not an array");
  const actualObservationCount = Array.isArray(rows) ? rows.length : 0;
  if (actualObservationCount !== expectedObservationCount) errors.push(`scenario matrix incomplete: expected ${expectedObservationCount}, found ${actualObservationCount}`);
  if (manifest.schemaVersion !== 1) errors.push("manifest schemaVersion is invalid");
  if (typeof manifest.framework !== "string" || manifest.framework.length === 0) errors.push("manifest framework identity is missing");
  if (!/^[0-9a-f]{40}$/.test(manifest.adapter?.upstream?.commit ?? "")) errors.push("manifest upstream commit is missing or malformed");
  if (manifest.adapter?.contract?.workloadContractVersion !== 4 || environment.benchmark?.workloadContractVersion !== 4) errors.push("workload contract version is not v4");
  if (manifest.adapter?.id !== manifest.framework) errors.push("manifest adapter identity does not match framework");
  if (summary.status !== manifest.status) errors.push("summary and manifest statuses differ");
  if (requireCleanSource && environment.repository?.dirty === true) errors.push("verified evidence was produced from a dirty source tree");
  if (manifest.status === "PASS" && environment.binary?.sha256 === "NOT_MEASURED") errors.push("PASS run has no binary SHA-256");
  if (manifest.status === "PASS") {
    const binarySha = environment.binary?.sha256;
    if (typeof binarySha !== "string" || !/^[0-9a-f]{64}$/.test(binarySha)) errors.push("PASS run binary SHA-256 is missing or malformed");
    const capturedBinaryArtifact = environment.binary?.artifactPath;
    if (capturedBinaryArtifact !== undefined) {
      const binaryPath = artifactPath(runDir, capturedBinaryArtifact);
      if (!binaryPath) errors.push("PASS run binary artifact path escapes the run directory");
      else if (!existsSync(binaryPath) || !statSync(binaryPath).isFile()) errors.push("PASS run binary artifact is missing");
      else if (createHash("sha256").update(readFileSync(binaryPath)).digest("hex") !== binarySha) errors.push("PASS run binary artifact SHA-256 does not match the captured fingerprint");
    }
  }
  if (Array.isArray(rows)) rows.forEach((row, index) => checkCounters(row, errors, `observation[${index}]`));
  const checksums = existsSync(join(runDir, "checksums.sha256")) ? verifyChecksums(runDir) : undefined;
  if (checksums && !checksums.ok) errors.push(...checksums.errors);
  return { ok: errors.length === 0, errors, expectedObservationCount, actualObservationCount, checksumVerified: checksums?.checksumVerified ?? false };
}

export function verifyChecksums(runDir: string): EvidenceValidation {
  const errors: string[] = [];
  const path = join(runDir, "checksums.sha256");
  if (!existsSync(path)) return { ok: false, errors: ["missing checksums.sha256"], expectedObservationCount: 0, actualObservationCount: 0, checksumVerified: false };
  const listed = new Set<string>();
  for (const line of readFileSync(path, "utf8").split(/\r?\n/).filter(Boolean)) {
    const match = /^([0-9a-f]{64})  (.+)$/.exec(line);
    if (!match) { errors.push(`malformed checksum line: ${line}`); continue; }
    const name = match[2];
    if (listed.has(name)) errors.push(`duplicate checksum entry: ${name}`);
    listed.add(name);
    const artifact = artifactPath(runDir, name);
    if (!artifact) { errors.push(`checksum path escapes run directory or is not canonical: ${name}`); continue; }
    if (!existsSync(artifact) || !statSync(artifact).isFile()) { errors.push(`checksum target missing: ${name}`); continue; }
    const actual = createHash("sha256").update(readFileSync(artifact)).digest("hex");
    if (actual !== match[1]) errors.push(`checksum mismatch: ${name}`);
  }
  const actualFiles = filesUnder(runDir).filter(name => name !== "checksums.sha256" && name !== "evidence-validation.json");
  for (const name of actualFiles) if (!listed.has(name)) errors.push(`artifact is not covered by checksums: ${name}`);
  return { ok: errors.length === 0, errors, expectedObservationCount: 0, actualObservationCount: 0, checksumVerified: errors.length === 0 };
}
