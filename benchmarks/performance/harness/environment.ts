import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { readFileSync, statSync } from "node:fs";
import { cpus, freemem, homedir, hostname, platform, release, totalmem } from "node:os";
import { resolve } from "node:path";

function command(commandName: string, args: string[]): string {
  try { return execFileSync(commandName, args, { encoding: "utf8", timeout: 5000, windowsHide: true }).trim(); }
  catch { return "NOT_MEASURED"; }
}

function sha256(path: string): string {
  try { return createHash("sha256").update(readFileSync(path)).digest("hex"); }
  catch { return "NOT_MEASURED"; }
}

function git(args: string[]): string { return command("git", args); }

export type FingerprintOptions = {
  binary?: string;
  optimize: string;
  workers: number | string;
  configuration: unknown;
};

export function fingerprint(root: string, options: FingerprintOptions) {
  const cpu = cpus()[0];
  const zig = command("zig", ["version"]);
  const compiler = command("zig", ["env"]);
  const binaryPath = options.binary ? resolve(options.binary) : undefined;
  let binarySize: number | string = "NOT_MEASURED";
  try { if (binaryPath) binarySize = statSync(binaryPath).size; } catch { /* unavailable */ }
  return {
    capturedAt: new Date().toISOString(),
    host: hostname(),
    operatingSystem: { platform: platform(), release: release(), arch: process.arch },
    cpu: { model: cpu?.model?.trim() ?? "NOT_MEASURED", logicalCores: cpus().length || "NOT_MEASURED", physicalCores: "NOT_MEASURED", speedMHz: cpu?.speed || "NOT_MEASURED" },
    memory: { totalBytes: totalmem(), freeBytesAtCapture: freemem() },
    toolchain: { node: process.version, zig, compilerEnvironment: compiler === "NOT_MEASURED" ? "NOT_MEASURED" : "captured" },
    repository: {
      frameworkSha: git(["rev-parse", "HEAD"]),
      dirty: git(["status", "--porcelain"]).length !== 0,
      dependencyManifestSha256: sha256(resolve(root, "build.zig.zon")),
    },
    binary: { path: binaryPath ?? "NOT_MEASURED", sha256: binaryPath ? sha256(binaryPath) : "NOT_MEASURED", bytes: binarySize },
    benchmark: {
      optimize: options.optimize,
      workerCount: options.workers,
      loadGenerator: `node ${process.version} built-in http client`,
      topology: "127.0.0.1 loopback; native server and load generator share this host",
      cpuAffinity: process.env.KOKOW_PERF_CPU_AFFINITY ?? "NOT_MEASURED",
      powerMode: process.env.KOKOW_PERF_POWER_MODE ?? "NOT_MEASURED",
      configuration: options.configuration,
    },
    sensitiveEnvironment: "not captured",
    homeDirectory: homedir() ? "present but not recorded" : "NOT_MEASURED",
  };
}
