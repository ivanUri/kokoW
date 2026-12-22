import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";

type ProcessReading = { rssBytes: number | string; cpuTimeMs?: number; directCpuPercent?: number; source: string };
type WorkerSample = { at: string; monotonicMs: number; rssBytes: number | string; cpuPercent: number | string; source: string };

const pid = Number(process.argv[2]);
const intervalMs = Math.max(10, Number(process.argv[3]) || 250);
const maxRssBytes = Number(process.argv[4]) || 0;
const workerStarted = performance.now();
let linuxClockTicks = 100;

if (process.platform === "linux") {
  try {
    const value = Number(execFileSync("getconf", ["CLK_TCK"], { encoding: "utf8", timeout: 3000 }).trim());
    if (Number.isFinite(value) && value > 0) linuxClockTicks = value;
  } catch { /* Keep the documented Linux fallback when getconf is unavailable. */ }
}

function readProcess(): ProcessReading {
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
      const ticks = userTicks + systemTicks;
      const cpuTimeMs = Number.isFinite(ticks) ? ticks * 1000 / linuxClockTicks : undefined;
      return { rssBytes: rss ? Number(rss[1]) * 1024 : "NOT_MEASURED", cpuTimeMs, source: `/proc status+stat CPU delta (${linuxClockTicks} ticks/s)` };
    } catch { return { rssBytes: "NOT_MEASURED", source: "/proc unavailable" }; }
  }
  try {
    const raw = execFileSync("ps", ["-o", "rss=,%cpu=", "-p", String(pid)], { encoding: "utf8", timeout: 3000 }).trim();
    const match = /^(\d+)\s+([\d.]+)$/.exec(raw);
    return { rssBytes: match ? Number(match[1]) * 1024 : "NOT_MEASURED", directCpuPercent: match ? Number(match[2]) : undefined, source: "ps RSS+CPU" };
  } catch { return { rssBytes: "NOT_MEASURED", source: "ps unavailable" }; }
}

const samples: WorkerSample[] = [];
let previous = readProcess();
let previousAt = performance.now();

function emit() {
  const current = readProcess();
  const now = performance.now();
  const wallMs = now - previousAt;
  const cpuPercent = current.directCpuPercent ?? (current.cpuTimeMs !== undefined && previous.cpuTimeMs !== undefined && wallMs > 0
    ? Math.max(0, (current.cpuTimeMs - previous.cpuTimeMs) / wallMs * 100)
    : "NOT_MEASURED");
  const limitExceeded = maxRssBytes > 0 && typeof current.rssBytes === "number" && current.rssBytes > maxRssBytes;
  const sample: WorkerSample & { limitExceeded?: boolean } = { at: new Date().toISOString(), monotonicMs: now - workerStarted, rssBytes: current.rssBytes, cpuPercent, source: current.source, ...(limitExceeded ? { limitExceeded: true } : {}) };
  samples.push(sample);
  process.stdout.write(JSON.stringify(sample) + "\n");
  if (limitExceeded) process.stdout.write(JSON.stringify({ kind: "rss-limit", rssBytes: current.rssBytes, limit: maxRssBytes }) + "\n");
  previous = current;
  previousAt = now;
}

const initial = { at: new Date().toISOString(), monotonicMs: 0, rssBytes: previous.rssBytes, cpuPercent: "NOT_MEASURED" as const, source: previous.source };
process.stdout.write(JSON.stringify(initial) + "\n");
const timer = setInterval(emit, intervalMs);
let stopped = false;
function stop() {
  if (stopped) return;
  stopped = true;
  clearInterval(timer);
  emit();
}
process.stdin.setEncoding("utf8").on("data", chunk => { if (String(chunk).includes("stop")) stop(); });
process.once("SIGTERM", stop);
