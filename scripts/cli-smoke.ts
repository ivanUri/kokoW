/** Exercise the installed CLI, including contract generation from a package. */
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { executable, withServer } from "./loopback.ts";

const framework = fileURLToPath(new URL("../", import.meta.url));
const cli = join(framework, "zig-out", "bin", process.platform === "win32" ? "kokow.exe" : "kokow");
const workspace = mkdtempSync(join(tmpdir(), "kokow-cli-"));
function run(args: string[], cwd: string) {
  execFileSync(cli, args, { cwd, stdio: "inherit" });
}
try {
  for (const [template, remote] of [["minimal", false], ["api", false], ["fullstack", false], ["fullstack", true]] as const) {
    const name = template + (remote ? "-remote" : "-local");
    run(["new", name, "--template", template, ...(remote ? [] : ["--framework-path", framework])], workspace);
    const project = join(workspace, name);
    run(["generate"], project);
    run(["build"], project);
    run(["test"], project);
    for (const file of ["health.contract.zig", "health.generated.zig", "health.openapi.json", "health.ts"])
      if (!existsSync(join(project, "generated", file))) throw new Error(`${name}: missing ${file}`);
    if (template === "fullstack") {
      if (!readFileSync(join(project, "frontend/src/client.ts"), "utf8").includes("generated/health.ts"))
        throw new Error("Fullstack frontend is not using the generated SDK");
      const { health } = await import(pathToFileURL(join(project, "frontend/src/client.ts")).href);
      await withServer(executable(project, "fullstack"), async (_request, port) => {
        const result = await health(`http://127.0.0.1:${port}`);
        if (result.status !== "ok") throw new Error("Generated SDK did not receive the native IDL response");
      }, { cwd: project });
    }
    console.log(`CLI project smoke: ${name} PASS`);
  }
} finally {
  rmSync(workspace, { recursive: true, force: true });
}
