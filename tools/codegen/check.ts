/** Verify that the versioned HTTP mapping generator is reproducible. */
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const input = join(here, "../../examples/koko-api/contracts/echo.http.json");
const generator = join(here, "http-mapping.ts");
const clientGenerator = join(here, "openapi-client.ts");
const temporary = mkdtempSync(join(tmpdir(), "kokow-http-mapping-"));
const first = join(temporary, "first.zig");
const second = join(temporary, "second.zig");
const firstOpenapi = join(temporary, "first.openapi.json");
const secondOpenapi = join(temporary, "second.openapi.json");
const firstClient = join(temporary, "first.client.ts");
const secondClient = join(temporary, "second.client.ts");

function assertEqual(left: string, right: string, message: string): void {
  if (readFileSync(left, "utf8") !== readFileSync(right, "utf8")) throw new Error(message);
}

try {
  for (const output of [first, second]) {
    execFileSync(process.execPath, [generator, "--input", input, "--output", output], { stdio: "inherit" });
  }
  assertEqual(first, second, "HTTP mapping generator output is not deterministic");
  execFileSync(process.execPath, [clientGenerator, "--input", input, "--openapi", firstOpenapi, "--client", firstClient], { stdio: "inherit" });
  execFileSync(process.execPath, [clientGenerator, "--input", input, "--openapi", secondOpenapi, "--client", secondClient], { stdio: "inherit" });
  assertEqual(firstOpenapi, secondOpenapi, "OpenAPI generator output is not deterministic");
  assertEqual(firstClient, secondClient, "TypeScript client generator output is not deterministic");
  const packageRoot = join(here, "../../packages/client-ts");
  for (const [generated, committed] of [[firstOpenapi, join(packageRoot, "openapi.json")], [firstClient, join(packageRoot, "generated/echo.ts")]] as const) {
    if (!existsSync(committed)) throw new Error(`Missing generated artifact: ${committed}`);
    assertEqual(generated, committed, `Generated artifact is out of date: ${committed}`);
  }
  console.log("HTTP/OpenAPI/TypeScript generator drift check: PASS");
} finally {
  rmSync(temporary, { recursive: true, force: true });
}
