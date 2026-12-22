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
};

const exact = (body: string) => (_: Buffer) => body;

export const workloads: Workload[] = [
  { id: "http.plaintext", category: "http", method: "GET", path: "/plaintext", expected: exact("hello from kokow"), keepAlive: true },
  { id: "http.keepalive", category: "http", method: "GET", path: "/plaintext", expected: exact("hello from kokow"), keepAlive: true },
  { id: "http.json", category: "json", method: "GET", path: "/json", expected: exact('{"status":"ok"}'), keepAlive: true },
  { id: "http.empty", category: "http", method: "GET", path: "/empty", expected: exact(""), keepAlive: true },
  { id: "http.headers", category: "http", method: "GET", path: "/headers", expected: exact("headers-ok"), keepAlive: true },
  { id: "http.echo", category: "http", method: "POST", path: "/echo", body: payload => payload, contentType: "application/octet-stream", expected: payload => `{"size":${payload.length}}`, keepAlive: true },
  { id: "routing.parameter", category: "routing", method: "GET", path: "/route/benchmark-id", expected: exact("benchmark-id"), keepAlive: true },
  { id: "routing.wildcard", category: "routing", method: "GET", path: "/wild/a/b/c", expected: exact("a/b/c"), keepAlive: true },
  { id: "render.template", category: "rendering", method: "GET", path: "/render", expected: exact('<main><h1>KokoW</h1><p>benchmark</p></main>'), keepAlive: true },
  { id: "render.static", category: "rendering", method: "GET", path: "/static", expected: exact("<!doctype html><title>KokoW static</title>"), keepAlive: true },
  { id: "streaming.template", category: "streaming", method: "GET", path: "/stream", expected: exact('<main><h1>KokoW</h1><p>benchmark</p></main>'), keepAlive: true },
];

export function findWorkload(id: string): Workload | undefined { return workloads.find(workload => workload.id === id); }
