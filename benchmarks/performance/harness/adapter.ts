import { existsSync, readFileSync } from "node:fs";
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
};

export function readAdapterManifest(id: string): AdapterManifest | undefined {
  const path = join(adapterRoot, id, "adapter.json");
  if (!existsSync(path)) return undefined;
  const manifest = JSON.parse(readFileSync(path, "utf8")) as AdapterManifest;
  if (manifest.schemaVersion !== 1 || manifest.id !== id) throw new Error(`Invalid adapter manifest identity: ${path}`);
  if (!/^[0-9a-f]{40}$/.test(manifest.upstream.commit)) throw new Error(`Invalid upstream commit in ${path}`);
  if (manifest.contract.workloadContractVersion !== 3) throw new Error(`Unsupported workload contract in ${path}`);
  return manifest;
}
