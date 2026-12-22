import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";

export type ResourceSample = { at: string; rssBytes: number | string; cpuPercent: number | string; source: string };
type ProcessReading = { rssBytes: number | string; cpuTimeMs?: number; directCpuPercent?: number; source: string };

function processSample(pid: number): ProcessReading {
  if (process.platform === "win32") {
    try {
      const raw = execFileSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", `(Get-Process -Id ${pid} | Select-Object WorkingSet64,CPU | ConvertTo-Json -Compress)`], { encoding: "utf8", timeout: 3000, windowsHide: true });
      const value = JSON.parse(raw) as { WorkingSet64?: number; CPU?: number };
      return { rssBytes: value.WorkingSet64 ?? "NOT_MEASURED", cpuTimeMs: typeof value.CPU === "number" ? value.CPU * 1000 : undefined, source: "PowerShell Get-Process CPU delta" };
    } catch { return { rssBytes: "NOT_MEASURED", source: "PowerShell unavailable" }; }
  }
  if (process.platform === "linux") {
    try {
      const status = readFileSync(`/proc/${pid}/status`, "utf8");
      const stat = readFileSync(`/proc/${pid}/stat`, "utf8");
      const rss = /^VmRSS:\s+(\d+)\s+kB/m.exec(status);
      const endOfName = stat.lastIndexOf(") ");
      const fields = endOfName >= 0 ? stat.slice(endOfName + 2).split(/\s+/) : [];
      const userTicks = Number(fields[11]);
      const systemTicks = Number(fields[12]);
      const cpuTimeMs = Number.isFinite(userTicks) && Number.isFinite(systemTicks) ? (userTicks + systemTicks) * 10 : undefined;
      return { rssBytes: rss ? Number(rss[1]) * 1024 : "NOT_MEASURED", cpuTimeMs, source: "/proc status+stat CPU delta" };
    } catch { return { rssBytes: "NOT_MEASURED", source: "/proc unavailable" }; }
  }
  try {
    const raw = execFileSync("ps", ["-o", "rss=,%cpu=", "-p", String(pid)], { encoding: "utf8", timeout: 3000 }).trim();
    const match = /^(\d+)\s+([\d.]+)$/.exec(raw);
    return { rssBytes: match ? Number(match[1]) * 1024 : "NOT_MEASURED", directCpuPercent: match ? Number(match[2]) : undefined, source: "ps RSS+CPU" };
  } catch { return { rssBytes: "NOT_MEASURED", source: "ps unavailable" }; }
}

export function monitor(pid: number, intervalMs = 250) {
  const samples: ResourceSample[] = [];
  let previous = processSample(pid);
  let previousAt = performance.now();
  const append = () => {
    const current = processSample(pid);
    const now = performance.now();
    const wallMs = now - previousAt;
    const cpuPercent = current.directCpuPercent ?? (current.cpuTimeMs !== undefined && previous.cpuTimeMs !== undefined && wallMs > 0
      ? Math.max(0, (current.cpuTimeMs - previous.cpuTimeMs) / wallMs * 100)
      : "NOT_MEASURED");
    samples.push({ at: new Date().toISOString(), rssBytes: current.rssBytes, cpuPercent, source: current.source });
    previous = current;
    previousAt = now;
  };
  samples.push({ at: new Date().toISOString(), rssBytes: previous.rssBytes, cpuPercent: "NOT_MEASURED", source: previous.source });
  const timer = setInterval(append, intervalMs);
  return { stop: () => { clearInterval(timer); append(); return samples; } };
}
