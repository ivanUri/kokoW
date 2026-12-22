import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

export type ResourceSample = { at: string; rssBytes: number | string; cpuPercent: number | string; source: string };

function processSample(pid: number): ResourceSample {
  const at = new Date().toISOString();
  if (process.platform === "win32") {
    try {
      const raw = execFileSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", `(Get-Process -Id ${pid} | Select-Object WorkingSet64,CPU | ConvertTo-Json -Compress)`], { encoding: "utf8", timeout: 3000, windowsHide: true });
      const value = JSON.parse(raw) as { WorkingSet64?: number; CPU?: number };
      return { at, rssBytes: value.WorkingSet64 ?? "NOT_MEASURED", cpuPercent: "NOT_MEASURED", source: "PowerShell Get-Process" };
    } catch { return { at, rssBytes: "NOT_MEASURED", cpuPercent: "NOT_MEASURED", source: "PowerShell unavailable" }; }
  }
  if (process.platform === "linux") {
    try {
      const status = readFileSync(`/proc/${pid}/status`, "utf8");
      const rss = /^VmRSS:\s+(\d+)\s+kB/m.exec(status);
      return { at, rssBytes: rss ? Number(rss[1]) * 1024 : "NOT_MEASURED", cpuPercent: "NOT_MEASURED", source: "/proc status" };
    } catch { return { at, rssBytes: "NOT_MEASURED", cpuPercent: "NOT_MEASURED", source: "/proc unavailable" }; }
  }
  try {
    const rss = execFileSync("ps", ["-o", "rss=", "-p", String(pid)], { encoding: "utf8", timeout: 3000 }).trim();
    return { at, rssBytes: rss ? Number(rss) * 1024 : "NOT_MEASURED", cpuPercent: "NOT_MEASURED", source: "ps" };
  } catch { return { at, rssBytes: "NOT_MEASURED", cpuPercent: "NOT_MEASURED", source: "ps unavailable" }; }
}

export function monitor(pid: number, intervalMs = 250) {
  const samples: ResourceSample[] = [processSample(pid)];
  const timer = setInterval(() => samples.push(processSample(pid)), intervalMs);
  return { stop: () => { clearInterval(timer); samples.push(processSample(pid)); return samples; } };
}
