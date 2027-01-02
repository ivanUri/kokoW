//! A small API explorer for the generated OpenAPI document. It is embedded, so
//! there is nothing to download and no third party is contacted.
const std = @import("std");
const http = @import("../http/root.zig");
const context = @import("../middleware/context.zig");
const chain = @import("../middleware/chain.zig");

const page =
    \\<!doctype html>
    \\<html lang="en">
    \\<head>
    \\<meta charset="utf-8">
    \\<meta name="viewport" content="width=device-width, initial-scale=1">
    \\<title>API explorer</title>
    \\<style>
    \\:root{color-scheme:light dark}
    \\body{font:15px/1.5 system-ui,sans-serif;max-width:860px;margin:0 auto;padding:16px}
    \\details{border:1px solid #8886;border-radius:8px;margin:8px 0;padding:8px 12px}
    \\summary{cursor:pointer;overflow-wrap:anywhere}
    \\.m{display:inline-block;min-width:64px;font-weight:700}
    \\input,textarea{font:13px ui-monospace,monospace;width:100%;box-sizing:border-box;padding:6px;margin:2px 0 8px}
    \\textarea{min-height:110px}
    \\button{padding:6px 18px}
    \\pre{overflow:auto;background:#8882;padding:8px;border-radius:6px;white-space:pre-wrap}
    \\</style>
    \\<script src="?app.js" defer></script>
    \\</head>
    \\<body>
    \\<h1 id="title">API explorer</h1>
    \\<label>Bearer token (kept only in this page)<input id="token" type="password" autocomplete="off"></label>
    \\<div id="routes">Loading /openapi.json</div>
    \\</body>
    \\</html>
;

// Everything from the document and from responses is set as text, never HTML.
const script =
    \\"use strict";
    \\const el = (tag, text) => { const node = document.createElement(tag); if (text !== undefined) node.textContent = text; return node; };
    \\const sample = (schema) => {
    \\  if (!schema) return null;
    \\  if (schema.enum) return schema.enum[0];
    \\  const type = Array.isArray(schema.type) ? schema.type[0] : schema.type;
    \\  if (type === "object") return Object.fromEntries(Object.entries(schema.properties || {}).map(([k, v]) => [k, sample(v)]));
    \\  if (type === "array") return [sample(schema.items)];
    \\  if (type === "integer" || type === "number") return schema.minimum || 0;
    \\  if (type === "boolean") return false;
    \\  if (type === "string") return schema.format === "email" ? "user@example.com" : "string";
    \\  return null;
    \\};
    \\const field = (box, label, control) => { const wrap = el("label", label); wrap.append(control); box.append(wrap); return control; };
    \\function operation(path, method, op) {
    \\  const box = el("details"), head = el("summary"), verb = el("span", method.toUpperCase());
    \\  verb.className = "m";
    \\  head.append(verb, " " + path + (op.summary ? "  -  " + op.summary : ""));
    \\  box.append(head);
    \\  const params = (op.parameters || []).map((p) => [p.name, field(box, p.name, el("input"))]);
    \\  const query = field(box, "Query string", el("input"));
    \\  query.placeholder = "page=1&limit=20";
    \\  const schema = op.requestBody?.content?.["application/json"]?.schema;
    \\  let body;
    \\  if (schema) { body = field(box, "JSON body", el("textarea")); body.value = JSON.stringify(sample(schema), null, 2); }
    \\  const send = el("button", "Send"), out = el("pre");
    \\  out.hidden = true;
    \\  send.onclick = async () => {
    \\    let url = path;
    \\    for (const [name, input] of params) url = url.replace("{" + name + "}", encodeURIComponent(input.value));
    \\    if (query.value) url += "?" + query.value.replace(/^\?/, "");
    \\    const headers = {}, token = document.getElementById("token").value;
    \\    if (token) headers.authorization = "Bearer " + token;
    \\    if (body) headers["content-type"] = "application/json";
    \\    out.hidden = false;
    \\    out.textContent = "...";
    \\    try {
    \\      const started = performance.now();
    \\      const response = await fetch(url, { method: method.toUpperCase(), headers, body: body?.value });
    \\      let text = await response.text();
    \\      try { text = JSON.stringify(JSON.parse(text), null, 2); } catch {}
    \\      out.textContent = response.status + "  " + Math.round(performance.now() - started) + " ms\n\n" + text;
    \\    } catch (error) { out.textContent = String(error); }
    \\  };
    \\  box.append(send, out);
    \\  return box;
    \\}
    \\fetch("/openapi.json").then((r) => r.json()).then((spec) => {
    \\  document.getElementById("title").textContent = spec.info.title + " " + spec.info.version;
    \\  const routes = document.getElementById("routes");
    \\  routes.textContent = "";
    \\  for (const [path, methods] of Object.entries(spec.paths))
    \\    for (const [method, op] of Object.entries(methods)) routes.append(operation(path, method, op));
    \\}).catch(() => { document.getElementById("routes").textContent = "Cannot load /openapi.json. Call app.serveOpenApi."; });
;

const headers = [_]http.Header{
    .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'" },
    .{ .name = "x-content-type-options", .value = "nosniff" },
    .{ .name = "referrer-policy", .value = "no-referrer" },
};

/// Register on one exact GET path. The script is the same path with `?app.js`.
pub const handler: chain.Handler = serve;

fn serve(ctx: *context.Context) !http.Response {
    const wants_script = std.mem.endsWith(u8, ctx.request.target, "?app.js");
    return .{
        .content_type = if (wants_script) "text/javascript; charset=utf-8" else "text/html; charset=utf-8",
        .headers = &headers,
        .body = if (wants_script) script else page,
    };
}
