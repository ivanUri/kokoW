/** Isolated edge release drill: verified TLS, negotiated h1/h2/h3, switch and rollback. */
import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { executable, withServer } from "./loopback.ts";

const exec = promisify(execFile);
const root = fileURLToPath(new URL("..", import.meta.url));
const binary = executable(root, "kokow-demo");
const caddy = process.env.CADDY_BIN ?? "caddy";
const curl = process.env.CURL_BIN ?? "curl";
assert.match((await exec(curl, ["--version"])).stdout, /^Features: .*\bHTTP3\b/m,
  "HTTP/3-capable curl is required; this gate never falls back to HTTP/2");

async function freePort() {
  const probe = createServer();
  return new Promise<number>((resolve, reject) => {
    probe.once("error", reject);
    probe.listen(0, "127.0.0.1", () => {
      const address = probe.address();
      assert(address && typeof address !== "string");
      probe.close(error => error ? reject(error) : resolve(address.port));
    });
  });
}

await withServer(binary, async (_blueRequest, blue) => {
  await withServer(binary, async (_greenRequest, green) => {
    const edge = await freePort();
    let admin = await freePort();
    while (admin === edge) admin = await freePort();
    const dir = mkdtempSync(join(tmpdir(), "kokow-edge-"));
    const config = join(dir, "Caddyfile");
    const data = join(dir, "data");
    const env = { ...process.env, XDG_CONFIG_HOME: join(dir, "config"), XDG_DATA_HOME: data };
    const ca = join(data, "caddy", "pki", "authorities", "local", "root.crt");
    // Use the shipped proxy configuration with local-only addresses, CA and
    // admin API. A slot response header makes the selected route observable.
    const template = readFileSync(join(root, "examples/koko-api/deploy/Caddyfile"), "utf8");
    const render = (port: number, slot: string) => writeFileSync(config, template
      .replace("{\n    servers", `{\n    admin 127.0.0.1:${admin}\n    skip_install_trust\n    auto_https disable_redirects\n    servers`)
      .replace("{$KOKOW_SITE} {", `https://localhost:${edge} {\n    bind 127.0.0.1\n    tls internal\n    header X-Deploy-Slot ${slot}`)
      .replace("{$KOKOW_UPSTREAM:127.0.0.1:8090}", `127.0.0.1:${port}`)
      .replace("handle /health {", slot === "green" ? "@testRoutes path /health /echo\n    handle @testRoutes {" : "handle /health {"));
    const invoke = (args: string[]) => exec(caddy, args, { cwd: dir, env, timeout: 10_000 });
    const query = (protocol: string, path: string, trusted = true, payload?: string) => exec(curl, [
      "--silent", "--show-error", "--fail-with-body", "--noproxy", "*", "--max-time", "4",
      "--resolve", `localhost:${edge}:127.0.0.1`,
      ...(trusted ? ["--cacert", ca] : []), protocol,
      ...(payload === undefined ? [] : ["-H", "content-type: application/json", "--data-raw", payload]),
      "--write-out", "\n%{http_version}\n%header{x-deploy-slot}",
      `https://localhost:${edge}${path}`,
    ], { timeout: 6000, maxBuffer: 64 * 1024, env: {
      ...env, CURL_CA_BUNDLE: "", SSL_CERT_FILE: "", SSL_CERT_DIR: "",
    } });
    async function verify(protocol: string, version: string, slot: string, path = "/health", payload?: string) {
      const { stdout } = await query(protocol, path, true, payload);
      const [body, negotiated, actualSlot] = stdout.trim().split("\n");
      assert.equal(negotiated, version);
      assert.equal(actualSlot, slot);
      assert.deepEqual(JSON.parse(body), payload ? JSON.parse(payload) : { status: "ok" });
    }

    let child: ReturnType<typeof spawn> | undefined;
    let exit: Promise<void> | undefined;
    let stderr = "";
    try {
      render(blue, "blue");
      await invoke(["validate", "--config", config, "--adapter", "caddyfile"]);
      child = spawn(caddy, ["run", "--config", config, "--adapter", "caddyfile"], {
        cwd: dir, env, stdio: ["ignore", "ignore", "pipe"],
      });
      exit = new Promise(resolve => {
        child!.once("close", () => resolve());
        child!.once("error", err => { stderr += err.message; });
      });
      child.stderr?.on("data", chunk => { stderr = (stderr + chunk).slice(-8192); });
      const startupDeadline = Date.now() + 15_000;
      for (;;) {
        try {
          if (existsSync(ca)) {
            await verify("--http1.1", "1.1", "blue");
            break;
          }
        } catch { /* proxy still starting */ }
        if (Date.now() > startupDeadline || child.exitCode !== null) throw new Error(`Caddy startup failed: ${stderr}`);
        await delay(100);
      }
      await assert.rejects(query("--http1.1", "/health", false), { code: 60 });
      await verify("--http2", "2", "blue");
      await verify("--http3-only", "3", "blue");
      await assert.rejects(query("--http3-only", "/echo", true, '{"message":"private"}'), { code: 22 });
      render(green, "green");
      await invoke(["reload", "--config", config, "--adapter", "caddyfile", "--address", `127.0.0.1:${admin}`]);
      await verify("--http3-only", "3", "green", "/echo", '{"message":"candidate"}');
      render(blue, "blue");
      await invoke(["reload", "--config", config, "--adapter", "caddyfile", "--address", `127.0.0.1:${admin}`]);
      await verify("--http3-only", "3", "blue");
      console.log("PASS verified TLS (untrusted CA rejected), HTTP/1.1, HTTP/2, HTTP/3-only, candidate switch and rollback");
    } finally {
      if (child && exit) {
        child.kill("SIGTERM");
        if (!(await Promise.race([exit.then(() => true), delay(5000, false, { ref: false })]))) {
          child.kill("SIGKILL");
          await exit;
        }
      }
      rmSync(dir, { recursive: true, force: true });
    }
  }, { cwd: root });
}, { cwd: root });
