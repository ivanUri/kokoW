/** Verify that the versioned HTTP mapping generator is reproducible. */
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const input = join(here, "../../examples/koko-api/contracts/echo.http.json");
const pathQueryInput = join(here, "../../examples/koko-api/contracts/path-query.http.json");
const generator = join(here, "http-mapping.ts");
const clientGenerator = join(here, "openapi-client.ts");
const temporary = mkdtempSync(join(tmpdir(), "kokow-http-mapping-"));
const first = join(temporary, "first.zig");
const second = join(temporary, "second.zig");
const firstOpenapi = join(temporary, "first.openapi.json");
const secondOpenapi = join(temporary, "second.openapi.json");
const firstClient = join(temporary, "first.client.ts");
const secondClient = join(temporary, "second.client.ts");
const pathQueryZig = join(temporary, "path-query.zig");
const pathQueryOpenapi = join(temporary, "path-query.openapi.json");
const pathQueryClient = join(temporary, "path-query.client.ts");

function assertEqual(left: string, right: string, message: string): void {
  if (readFileSync(left, "utf8") !== readFileSync(right, "utf8")) throw new Error(message);
}

try {
  for (const output of [first, second]) {
    execFileSync(process.execPath, [generator, "--input", input, "--output", output], { stdio: "inherit" });
  }
  assertEqual(first, second, "HTTP mapping generator output is not deterministic");
  execFileSync(process.execPath, [generator, "--input", pathQueryInput, "--output", pathQueryZig], { stdio: "inherit" });
  const pathQueryGenerated = readFileSync(pathQueryZig, "utf8");
  if (!pathQueryGenerated.includes('ctx.param("id")') || !pathQueryGenerated.includes('ctx.query("include")'))
    throw new Error("Generated native adapter did not bind path/query values");
  execFileSync(process.execPath, [clientGenerator, "--input", pathQueryInput, "--openapi", pathQueryOpenapi, "--client", pathQueryClient], { stdio: "inherit" });
  if (!readFileSync(pathQueryClient, "utf8").includes("lookup(id: string")) throw new Error("Generated client did not expose path parameter");
  const spec = JSON.parse(readFileSync(pathQueryOpenapi, "utf8"));
  const userPath = spec.paths["/users/{id}"];
  if (!userPath?.get || !userPath?.post || !userPath?.head || spec.paths["/users/:id"])
    throw new Error("OpenAPI lost methods or emitted non-OpenAPI parameter syntax");
  if (!pathQueryGenerated.includes("parseJsonWithTransport") || !pathQueryGenerated.includes("ctx.request.body"))
    throw new Error("Generated POST adapter did not merge transport and body");
  const { LookupServiceClient, KokoWApiError } = await import(pathToFileURL(pathQueryClient).href);
  const calls: Array<{ url: string; method: string; body: string | null }> = [];
  const lookupClient = new LookupServiceClient({ baseUrl: "https://example.test", fetch: async (url: URL, init: RequestInit) => {
    calls.push({ url: String(url), method: String(init.method), body: init.body == null ? null : String(init.body) });
    return init.method === "HEAD" ? new Response(null, { status: 404 }) : Response.json({ value: "ok" });
  } });
  await lookupClient.lookup("a/b", { include: "one two" });
  await lookupClient.update("42", { message: "hello" });
  if (calls[0].url !== "https://example.test/users/a%2Fb?include=one+two" || calls[0].body !== null ||
      calls[1].method !== "POST" || calls[1].body !== '{"message":"hello"}') throw new Error("Generated client transport drift");
  try {
    await lookupClient.probe("42");
    throw new Error("HEAD error was swallowed");
  } catch (err) {
    if (!(err instanceof KokoWApiError) || err.status !== 404) throw err;
  }
  execFileSync(process.execPath, [clientGenerator, "--input", input, "--openapi", firstOpenapi, "--client", firstClient], { stdio: "inherit" });
  execFileSync(process.execPath, [clientGenerator, "--input", input, "--openapi", secondOpenapi, "--client", secondClient], { stdio: "inherit" });
  assertEqual(firstOpenapi, secondOpenapi, "OpenAPI generator output is not deterministic");
  assertEqual(firstClient, secondClient, "TypeScript client generator output is not deterministic");
  const packageRoot = join(here, "../../packages/client-ts");
  for (const [generated, committed] of [[firstOpenapi, join(packageRoot, "openapi.json")], [firstClient, join(packageRoot, "generated/echo.ts")]] as const) {
    if (!existsSync(committed)) throw new Error(`Missing generated artifact: ${committed}`);
    assertEqual(generated, committed, `Generated artifact is out of date: ${committed}`);
  }
  const itemsRoot = join(here, "../../examples/koko-api");
  const itemsInput = join(itemsRoot, "contracts/items.http.json");
  execFileSync(process.execPath, [generator, "--input", itemsInput, "--output", pathQueryZig], { stdio: "inherit" });
  const itemsNative = readFileSync(pathQueryZig, "utf8");
  if (!itemsNative.includes("native(ctx, parsed.value)") || !itemsNative.includes("comptime on_error: anytype"))
    throw new Error("Contextual IDL route missing");
  execFileSync(process.execPath, [clientGenerator, "--input", itemsInput, "--openapi", pathQueryOpenapi, "--client", pathQueryClient], { stdio: "inherit" });
  const itemsSpec = JSON.parse(readFileSync(pathQueryOpenapi, "utf8"));
  if (itemsSpec.components.schemas.ItemList.items.$ref !== "#/components/schemas/Item" ||
      !itemsSpec.paths["/api/items"].get || !itemsSpec.paths["/api/items"].post ||
      !itemsSpec.paths["/api/items/{id}"].patch.responses["404"])
    throw new Error("CRUD schema or status mapping is incomplete");
  assertEqual(pathQueryOpenapi, join(itemsRoot, "generated/items.openapi.json"), "CRUD OpenAPI drift");
  assertEqual(pathQueryClient, join(itemsRoot, "generated/items.ts"), "CRUD SDK drift");
  console.log("HTTP/OpenAPI/TypeScript generator drift check: PASS");
} finally {
  rmSync(temporary, { recursive: true, force: true });
}
