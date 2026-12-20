import { cpSync, existsSync, mkdirSync } from "node:fs";
import { spawn } from "node:child_process";

const staticSource = ".next/static";
const staticTarget = ".next/standalone/.next/static";
if (!existsSync(staticSource)) throw new Error("Missing .next/static; run npm run build first");
mkdirSync(".next/standalone/.next", { recursive: true });
cpSync(staticSource, staticTarget, { recursive: true, force: true });
if (existsSync("public")) cpSync("public", ".next/standalone/public", { recursive: true, force: true });

const child = spawn(process.execPath, [".next/standalone/server.js"], { stdio: "inherit", env: process.env });
child.on("exit", (code, signal) => {
  if (signal) process.kill(process.pid, signal);
  else process.exit(code ?? 1);
});
