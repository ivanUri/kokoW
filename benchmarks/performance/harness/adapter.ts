import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, statSync, unlinkSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(fileURLToPath(new URL("../../../", import.meta.url)));
export const adapterRoot = join(root, "benchmarks", "performance", "adapters");

export type AdapterManifest = {
  schemaVersion: 1;
  id: string;
  displayName?: string;
  status: "IMPLEMENTED" | "IMPLEMENTED_PENDING_VERIFICATION" | "BLOCKED" | "NOT_SUPPORTED";
  upstream: { repository: string; ref: string; commit: string; archived?: boolean };
  toolchain: { zig: string; platforms: string[]; optimization: string; notes?: string };
  artifacts?: { buildFile?: string | null; sourceFile?: string | null; binary?: string | null };
  commands: { build: string; run: string; verify: string };
  contract: { workloadContractVersion: number; routes: string[]; unsupportedWorkloads: string[]; notes?: string };
  evidence: { state: "VERIFIED" | "NOT_RUN" | "BLOCKED"; command: string; result: string; platform?: string; verifiedAt?: string | null; notes?: string };
  execution?: AdapterExecutionSpec | null;
};

export type AdapterCommand = {
  program: string;
  args: string[];
  timeoutMs?: number;
};

export type AdapterExecutionSpec = {
  workingDirectory: string;
  build: AdapterCommand;
  binary: string;
  runtimeArgs: string[];
  environment?: Record<string, string>;
  readiness: { kind: "tcp"; host: string; timeoutMs: number };
  workers: { count: number; queueCapacity?: number };
  resourceLimits: { maxRssBytes?: number; shutdownTimeoutMs: number };
  cleanup: { killTree: boolean; timeoutMs: number; portReleaseTimeoutMs: number };
};

export type BuiltAdapter = {
  manifest: AdapterManifest;
  execution: AdapterExecutionSpec;
  workingDirectory: string;
  binary: string;
  binarySha256: string;
  binaryBytes: number;
};

function commandOutput(program: string, args: readonly string[], cwd: string, environment?: Record<string, string>, timeoutMs = 10_000): string {
  return execFileSync(program, [...args], { cwd, env: environment, encoding: "utf8", timeout: timeoutMs, windowsHide: true }).trim();
}

function sha256(path: string): string {
  return createHash("sha256").update(readFileSync(path)).digest("hex");
}

function platformName(): string {
  if (process.platform === "win32") return "windows";
  if (process.platform === "darwin") return "macos";
  return process.platform;
}

export function adapterPlatformSupported(adapter: AdapterManifest): boolean {
  return adapter.toolchain.platforms.includes(platformName());
}

export function buildAdapter(rootDirectory: string, adapter: AdapterManifest, optimize: string): BuiltAdapter {
  const execution = adapter.execution;
  if (!execution) throw new Error(`Adapter ${adapter.id} has no executable execution contract`);
  const workingDirectory = resolve(rootDirectory, execution.workingDirectory);
  const args = execution.build.args.map(arg => arg.replaceAll("{optimize}", optimize));
  const binaryBase = resolve(workingDirectory, execution.binary);
  for (const stale of [binaryBase, `${binaryBase}.exe`]) if (existsSync(stale)) unlinkSync(stale);
  const environment = { ...process.env, ...(execution.environment ?? {}) } as Record<string, string>;
  commandOutput(execution.build.program, args, workingDirectory, environment, execution.build.timeoutMs ?? 300_000);
  const binary = existsSync(binaryBase) ? binaryBase : existsSync(`${binaryBase}.exe`) ? `${binaryBase}.exe` : undefined;
  if (!binary) throw new Error(`Adapter ${adapter.id} build succeeded but binary is missing: ${binaryBase}`);
  const stat = statSync(binary);
  if (!stat.isFile() || stat.size === 0) throw new Error(`Adapter ${adapter.id} binary is empty or not a file: ${binary}`);
  const zigVersion = commandOutput("zig", ["version"], workingDirectory, environment);
  if (/^\d+\.\d+\.\d+$/.test(adapter.toolchain.zig) && zigVersion !== adapter.toolchain.zig) {
    throw new Error(`Adapter ${adapter.id} requires Zig ${adapter.toolchain.zig}, found ${zigVersion}`);
  }
  return { manifest: adapter, execution, workingDirectory, binary, binarySha256: sha256(binary), binaryBytes: stat.size };
}

export function resolveRuntimeArgs(execution: AdapterExecutionSpec, port: number): string[] {
  return execution.runtimeArgs.map(arg => arg.replaceAll("{port}", String(port)));
}

export function readAdapterManifest(id: string): AdapterManifest | undefined {
  const path = join(adapterRoot, id, "adapter.json");
  if (!existsSync(path)) return undefined;
  const manifest = JSON.parse(readFileSync(path, "utf8")) as AdapterManifest;
  if (manifest.schemaVersion !== 1 || manifest.id !== id) throw new Error(`Invalid adapter manifest identity: ${path}`);
  if (!/^[0-9a-f]{40}$/.test(manifest.upstream.commit)) throw new Error(`Invalid upstream commit in ${path}`);
  if (manifest.contract.workloadContractVersion !== 4) throw new Error(`Unsupported workload contract in ${path}`);
  if ((manifest.status === "IMPLEMENTED" || manifest.status === "IMPLEMENTED_PENDING_VERIFICATION") && !manifest.execution) {
    throw new Error(`Runnable adapter ${id} is missing its execution contract: ${path}`);
  }
  if (manifest.execution) {
    if (!manifest.execution.workingDirectory || !manifest.execution.binary || !Array.isArray(manifest.execution.runtimeArgs)) throw new Error(`Invalid execution identity in ${path}`);
    if (!manifest.execution.build?.program || !Array.isArray(manifest.execution.build.args)) throw new Error(`Invalid structured build command in ${path}`);
    if (manifest.execution.readiness?.kind !== "tcp" || !manifest.execution.readiness.host) throw new Error(`Invalid readiness probe in ${path}`);
    if (!Number.isInteger(manifest.execution.workers?.count) || manifest.execution.workers.count < 1) throw new Error(`Invalid worker contract in ${path}`);
    if (typeof manifest.execution.cleanup?.killTree !== "boolean" || !Number.isInteger(manifest.execution.cleanup.timeoutMs) || !Number.isInteger(manifest.execution.cleanup.portReleaseTimeoutMs)) throw new Error(`Invalid cleanup contract in ${path}`);
  }
  return manifest;
}
