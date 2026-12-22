/** Exercise the installed CLI from clean project directories. */
import assert from "node:assert/strict";
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { setTimeout as delay } from "node:timers/promises";
import { executable, freePort, withServer } from "./loopback.ts";

const framework = fileURLToPath(new URL("../", import.meta.url));
const cli = executable(framework, "kokow");
// Zig path dependencies need a relative path on Windows. Keep the temporary
// clean projects on the checkout volume even if TEMP is on another drive.
const temporaryRoot = process.platform === "win32" ? join(framework, ".zig-cache") : (process.env.RUNNER_TEMP ?? tmpdir());
mkdirSync(temporaryRoot, { recursive: true });
const workspace = mkdtempSync(join(temporaryRoot, "kokow cli "));
function run(args: string[], cwd: string) {
  execFileSync(cli, args, { cwd, stdio: "inherit", timeout: 120_000 });
}

// A mistake must end with a readable explanation, never an error trace.
function fails(args: string[], cwd: string, message: RegExp) {
  const result = spawnSync(cli, args, { cwd, encoding: "utf8", timeout: 120_000 });
  assert.equal(result.status, 1, `${args.join(" ")}: ${result.stderr}`);
  assert.match(result.stderr, message);
  assert.doesNotMatch(result.stderr, /main\.zig:\d+/);
}

function mistakes() {
  fails(["new", "bad name"], workspace, /invalid project name/);
  fails(["new", "x", "--template", "nope"], workspace, /unknown template/);
  fails(["new", "x", "--framework-path", "missing"], workspace, /does not point to a KokoW checkout/);
  fails(["new", "minimal-local"], workspace, /already exists/);
  fails(["test"], workspace, /kokow new <name>/);
  const project = join(workspace, "minimal-local");
  run(["generate", "route", "users"], project);
  fails(["generate", "route", "users"], project, /already exists/);
  fails(["generate", "route", "user-list"], project, /letters, digits and _/);
  console.log("CLI mistakes are explained PASS");
}

async function devSmoke(project: string) {
  const port = await freePort();
  const fetchAt = (path: string) => fetch(`http://127.0.0.1:${port}${path}`, {
    signal: AbortSignal.timeout(1500), headers: { connection: "close" },
  });
  const child = spawn(cli, ["dev", "--", String(port)], { cwd: project, stdio: ["ignore", "ignore", "pipe"] });
  let log = "";
  child.stderr.setEncoding("utf8").on("data", chunk => { log = (log + chunk).slice(-12000); });
  let failure: Error | undefined;
  const exit = new Promise<number | null>(resolve => {
    child.once("error", err => { failure = err; resolve(null); });
    child.once("exit", resolve);
  });
  async function until(label: string, ready: () => Promise<boolean>) {
    const deadline = Date.now() + 60_000;
    while (Date.now() < deadline) {
      if (failure || child.exitCode !== null || child.signalCode !== null)
        throw new Error(`dev exited during ${label}\n${log}`, { cause: failure });
      if (await ready().catch(() => false)) return;
      await delay(150);
    }
    throw new Error(`dev timeout during ${label}\n${log}`);
  }
  try {
    await until("initial health", async () => (await fetchAt("/health")).ok);
    const greeting = join(project, "src/routes/greeting.zig");
    const updated = readFileSync(greeting, "utf8").replace("hello from KokoW", "updated by dev");
    writeFileSync(greeting, updated);
    await until("Zig reload", async () => (await (await fetchAt("/hello")).json()).message === "updated by dev");
    writeFileSync(greeting, updated + "\nconst invalid = ;\n");
    await until("Zig build failure", async () => /zig build run exited with code [1-9]/.test(log));
    await assert.rejects(() => fetchAt("/health"));
    writeFileSync(greeting, updated);
    await until("Zig build recovery", async () => (await fetchAt("/health")).ok);

    const idl = join(project, "contracts/health.idl");
    const original = readFileSync(idl, "utf8");
    writeFileSync(idl, "not a valid IDL contract");
    await until("generation failure", async () => /zig build generate exited with code [1-9]/.test(log));
    await assert.rejects(() => fetchAt("/health"));
    writeFileSync(idl, original);
    await until("IDL recovery", async () => (await fetchAt("/health")).ok);

    const mapping = join(project, "contracts/health.http.json");
    writeFileSync(mapping, readFileSync(mapping, "utf8").replace('"/health"', '"/updated-health"'));
    await until("mapping reload", async () => (await fetchAt("/updated-health")).ok);
    assert.equal((await fetchAt("/health")).status, 404);
    const openapi = await (await fetchAt("/openapi.json")).text();
    assert.deepEqual(JSON.parse(openapi), JSON.parse(readFileSync(join(project, "generated/health.openapi.json"), "utf8")));
    assert.match(readFileSync(join(project, "generated/health.ts"), "utf8"), /updated-health/);
  } finally {
    child.kill();
    const outcome = await Promise.race([exit, delay(8000, "timeout", { ref: false })]);
    if (outcome === "timeout") {
      child.kill("SIGKILL");
      throw new Error(`dev failed to stop\n${log}`);
    }
  }
  // Windows kills the parent directly here. The Job Object still owns the server.
  for (let attempt = 0; attempt < 40; attempt++) {
    try {
      await fetchAt("/updated-health");
    } catch {
      console.log("CLI dev watch, recovery and process cleanup PASS");
      return;
    }
    await delay(100);
  }
  assert.fail("dev left a listening server after exit");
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
    if (template === "api") await devSmoke(project);
    console.log(`CLI project smoke: ${name} PASS`);
  }
  mistakes();
} finally {
  rmSync(workspace, { recursive: true, force: true });
}
