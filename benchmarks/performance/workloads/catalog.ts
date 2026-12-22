import { createHash } from "node:crypto";

export type WorkloadVariant = {
  id: string;
  path?: string;
  body?: (payload: Buffer) => Buffer | undefined;
  expected: (payload: Buffer) => string | Buffer | ((body: Buffer) => boolean);
  expectedJson?: (payload: Buffer) => Record<string, unknown>;
  expectedSha256?: (payload: Buffer) => string;
};

export type Workload = {
  id: string;
  category: string;
  method: "GET" | "POST";
  path: string;
  body?: (payload: Buffer) => Buffer | undefined;
  expected: (payload: Buffer) => string | Buffer | ((body: Buffer) => boolean);
  expectedStatus?: number;
  contentType?: string;
  keepAlive?: boolean;
  chunked?: boolean;
  expectedContentType?: string;
  expectedHeaders?: Record<string, string>;
  expectedJson?: (payload: Buffer) => Record<string, unknown>;
  expectedSha256?: (payload: Buffer) => string;
  streaming?: { requireChunked: boolean; minChunks: number };
  variants?: readonly WorkloadVariant[];
  variantId?: string;
};

export const WORKLOAD_CONTRACT_VERSION = 4;

const exact = (body: string) => (_: Buffer) => body;
const sized = (size: number) => (body: Buffer) => body.length === size;
const repeatedSha256 = (size: number) => createHash("sha256").update(Buffer.alloc(size, "x")).digest("hex");
const echoJson = (payload: Buffer) => ({ size: payload.length, sha256: createHash("sha256").update(payload).digest("hex") });
const echoBody = (payload: Buffer) => JSON.stringify(echoJson(payload));
const htmlEscape = (value: string) => value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;").replaceAll("'", "&#39;");
const dynamicHtml = (title: string, note: string, items: readonly string[], footer: boolean) => `<main><h1>${htmlEscape(title)}</h1><p>${htmlEscape(note)}</p><ul>${items.map(item => `<li>${htmlEscape(item)}</li>`).join("")}</ul>${footer ? "<footer>ok</footer>" : ""}</main>`;
const dynamicAlpha = dynamicHtml("Koko <performance>", "A & B", ["<alpha>", "βeta & gamma"], true);
const dynamicOmega = dynamicHtml("Koko Ω", "C < D", ["ωmega & delta"], false);

const dynamicVariants: readonly WorkloadVariant[] = [
  { id: "omega", path: "/render/dynamic?variant=omega", expected: () => dynamicOmega },
];
const streamingDynamicVariants: readonly WorkloadVariant[] = [
  { id: "omega", path: "/stream/dynamic?variant=omega", expected: () => dynamicOmega },
];

export const workloads: Workload[] = [
  { id: "http.plaintext", category: "http", method: "GET", path: "/plaintext", expected: exact("hello from kokow"), expectedContentType: "text/plain", keepAlive: true },
  { id: "http.keepalive", category: "http", method: "GET", path: "/plaintext", expected: exact("hello from kokow"), expectedContentType: "text/plain", keepAlive: true },
  { id: "http.connection-churn", category: "http", method: "GET", path: "/plaintext", expected: exact("hello from kokow"), expectedContentType: "text/plain", keepAlive: false },
  { id: "http.json", category: "json", method: "GET", path: "/json", expected: exact('{"status":"ok"}'), expectedContentType: "application/json", expectedJson: () => ({ status: "ok" }), keepAlive: true },
  { id: "http.empty", category: "http", method: "GET", path: "/empty", expected: exact(""), expectedContentType: "text/plain", keepAlive: true },
  { id: "http.headers", category: "http", method: "GET", path: "/headers", expected: exact("headers-ok"), expectedContentType: "text/plain", expectedHeaders: { "x-kokow-perf": "present" }, keepAlive: true },
  { id: "http.echo", category: "http", method: "POST", path: "/echo", body: payload => payload, contentType: "application/octet-stream", expected: echoBody, expectedContentType: "application/json", expectedJson: echoJson, keepAlive: true },
  { id: "http.echo.chunked", category: "http", method: "POST", path: "/echo", body: payload => payload, contentType: "application/octet-stream", expected: echoBody, expectedContentType: "application/json", expectedJson: echoJson, keepAlive: true, chunked: true },
  { id: "http.not-found", category: "http", method: "GET", path: "/does-not-exist", expected: exact("Not found"), expectedStatus: 404, expectedContentType: "text/plain", keepAlive: true },
  { id: "routing.parameter", category: "routing", method: "GET", path: "/route/benchmark-id", expected: exact("benchmark-id"), expectedContentType: "text/plain", keepAlive: true, variants: [{ id: "alternate", path: "/route/alternate-id", expected: exact("alternate-id") }] },
  { id: "routing.wildcard", category: "routing", method: "GET", path: "/wild/a/b/c", expected: exact("a/b/c"), expectedContentType: "text/plain", keepAlive: true, variants: [{ id: "alternate", path: "/wild/x/y/z", expected: exact("x/y/z") }] },
  { id: "routing.query", category: "routing", method: "GET", path: "/query?value=benchmark-query", expected: exact("benchmark-query"), expectedContentType: "text/plain", keepAlive: true, variants: [{ id: "alternate", path: "/query?value=alternate-query", expected: exact("alternate-query") }] },
  { id: "render.template", category: "rendering", method: "GET", path: "/render", expected: exact('<main><h1>KokoW</h1><p>benchmark</p></main>'), expectedContentType: "text/html", keepAlive: true },
  { id: "render.dynamic", category: "rendering", method: "GET", path: "/render/dynamic?variant=alpha", expected: () => dynamicAlpha, expectedContentType: "text/html", keepAlive: true, variants: dynamicVariants },
  { id: "render.static", category: "rendering", method: "GET", path: "/static", expected: exact("<!doctype html><title>KokoW static</title>"), expectedContentType: "text/html", keepAlive: true },
  { id: "render.buffered.1k", category: "rendering", method: "GET", path: "/render/size/1024", expected: () => sized(1024), expectedSha256: () => repeatedSha256(1024), expectedContentType: "text/html", keepAlive: true },
  { id: "render.buffered.100k", category: "rendering", method: "GET", path: "/render/size/102400", expected: () => sized(102400), expectedSha256: () => repeatedSha256(102400), expectedContentType: "text/html", keepAlive: true },
  { id: "streaming.template", category: "streaming", method: "GET", path: "/stream", expected: exact('<main><h1>KokoW</h1><p>benchmark</p></main>'), expectedContentType: "text/html", keepAlive: true, streaming: { requireChunked: true, minChunks: 2 } },
  { id: "streaming.dynamic", category: "streaming", method: "GET", path: "/stream/dynamic?variant=alpha", expected: () => dynamicAlpha, expectedContentType: "text/html", keepAlive: true, streaming: { requireChunked: true, minChunks: 2 }, variants: streamingDynamicVariants },
];

export function findWorkload(id: string): Workload | undefined { return workloads.find(workload => workload.id === id); }

export function workloadVariants(workload: Workload): Workload[] {
  const variants: Workload[] = [{ ...workload, variants: undefined, variantId: "default" }];
  for (const variant of workload.variants ?? []) {
    variants.push({
      ...workload,
      path: variant.path ?? workload.path,
      body: variant.body ?? workload.body,
      expected: variant.expected,
      expectedJson: variant.expectedJson ?? workload.expectedJson,
      expectedSha256: variant.expectedSha256 ?? workload.expectedSha256,
      variants: undefined,
      variantId: variant.id,
    });
  }
  return variants;
}
