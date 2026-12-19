/** Exercise the installed CLI from outside the framework checkout. */
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { executable, withServer } from "./loopback.ts";

const framework = fileURLToPath(new URL("../", import.meta.url));
const cli = executable(framework, "kokow");
const workspace = mkdtempSync(join(process.env.RUNNER_TEMP ?? tmpdir(), "kokow cli "));
function run(args: string[], cwd: string) {
  execFileSync(cli, args, { cwd, stdio: "inherit" });
}

const templates = [["minimal", false], ["api", false], ["fullstack", false]] as const;
const cases = process.platform === "linux" && !process.argv.includes("--local-only")
  ? [...templates, ["fullstack", true] as const]
  : templates;

try {
  for (const [template, remote] of cases) {
    const name = template + (remote ? "-remote" : "-local");
    // Exercise the unqualified default template as spelled in the quickstart.
    run(["new", name, ...(template === "minimal" ? [] : ["--template", template]),
      ...(remote ? [] : ["--framework-path", framework])], workspace);
    const project = join(workspace, name);
    for (const file of ["README.md", ".gitignore", "src/main.zig", "src/app.zig",
      "src/config.zig", "src/routes/health.zig", "src/tests/routes.zig",
      "contracts/health.idl", "contracts/health.http.json"]) {
      assert.ok(existsSync(join(project, file)), `${name}: missing ${file}`);
    }
    assert.equal(existsSync(join(project, "frontend")), template === "fullstack");

    // Build and test BEFORE explicit generation, just as a new developer does.
    run(["build"], project);
    run(["test", "--summary", "all"], project);
    const binary = executable(project, template === "minimal" ? "app" : template);
    await withServer(binary, async request => {
      const response = await request("GET", "/health");
      assert.equal(response.status, 200);
      assert.deepEqual(JSON.parse(response.body), { status: "ok" });
    }, { cwd: project });

    if (template === "minimal") {
      // Follow the documented first edit and verify it through real HTTP.
      const file = join(project, "src/app.zig");
      const source = readFileSync(file, "utf8");
      writeFileSync(file, source.replace("    return app;", '    try app.get("/ready", health.handle);\n    return app;'));
      run(["build"], project);
      run(["test"], project);
      await withServer(binary, async request => {
        const response = await request("GET", "/ready");
        assert.equal(response.status, 200);
        assert.deepEqual(JSON.parse(response.body), { status: "ok" });
      }, { cwd: project });
    }

    run(["generate"], project);
    for (const file of ["health.contract.zig", "health.generated.zig", "health.openapi.json", "health.ts"])
      assert.ok(existsSync(join(project, "generated", file)), `${name}: missing ${file}`);
    if (template === "fullstack") {
      const { health } = await import(pathToFileURL(join(project, "frontend/src/client.ts")).href);
      await withServer(binary, async (_request, port) => {
        assert.equal((await health(`http://127.0.0.1:${port}`)).status, "ok");
      }, { cwd: project });
    }
    console.log(`CLI project smoke: ${name} PASS`);
  }
} finally {
  rmSync(workspace, { recursive: true, force: true });
}
