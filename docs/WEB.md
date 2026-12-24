# Native web assets and multipart forms

## Embedded public assets

Use a compile-time manifest with `web.assets.handler` and register its handler
on explicit GET routes or a wildcard GET mount:

```zig
const serve = w.web.assets.handler(&.{
    .{ .path = "/assets/app.js", .content_type = "text/javascript; charset=utf-8", .bytes = @embedFile("app.js"), .cache = .revalidate },
});
try builder.addRoute(.{ .method = .GET, .pattern = "/assets/*path", .handler = serve });
```

Paths are exact, normalized absolute URLs with unreserved ASCII segments.
Duplicate paths, dot segments, noncanonical paths and invalid content-type
headers are rejected at manifest construction. Unknown paths return 404;
the manifest never reads files from a client-supplied filesystem path.
GET and HEAD use the same representation. Cache policy defaults to no-store;
`.revalidate` sends a strong SHA-256 ETag and processes If-None-Match (including
weak tags and lists) with a bodyless 304. Use `.immutable` only for versioned
public URLs. All served assets include nosniff. Applications own CSP and
access policy; credential-protected responses are forced to no-store by the
credential middleware. An optional `.gzip = @embedFile("app.js.gz")` adds a
prebuilt representation. The server selects it according to Accept-Encoding
and sends Vary plus a representation-specific validator. Identity remains
available to clients that omit compression support.

## Files prepared at startup

`web.assets.Store.init(allocator, files)` copies the files once, computes their
ETags and adds gzip for text, JSON, XML and JavaScript of 1 KiB or more. Use it
for embedded assets or for pages rendered at startup that do not change while
the process runs. `store.respond(allocator, request)` serves them without
hashing again. A request with `?v=` set to `web.assets.version(bytes)` is
cached as immutable; any other value keeps the file's own cache policy.

## Multipart forms and file uploads

The transport already enforces the maximum request body size. Once a complete
bounded body reaches a handler, parse browser multipart/form-data into
caller-owned slots without copying file payloads:

```zig
fn upload(ctx: *w.Context) !w.Response {
    var slots: [8]w.http.multipart.Part = undefined;
    const parts = w.http.multipart.parse(ctx.request, &slots, .{
        .max_part_bytes = 128 * 1024,
        .max_header_bytes = 4096,
        .max_headers = 8,
    }) catch return w.Response.text("Invalid upload").withStatus(.bad_request);
    // Inspect names, duplicate-field policy, size, content and authorization.
    return w.Response.json(ctx.allocator, .{ .parts = parts.len });
}
```

The parser accepts quoted/unquoted legal boundaries, binary data, repeated
field names, and form-data Content-Disposition with an optional filename.
It checks the closing delimiter, limits each part and its headers, preserves
false boundary prefixes inside data, and fails on duplicate ambiguous fields
or truncated bodies. Unsupported nested MIME, transfer encoding, escaped
quoted parameters, extended filename encoding and MIME preambles/epilogues
fail explicitly; they are not silently interpreted. This is the browser-style
buffered form subset, not a general MIME parser or streaming file writer.

Part slices are borrowed until dispatch finishes; never retain them without
copying. On parse failure ignore all caller slots. Filenames and claimed MIME
types are untrusted metadata, not storage paths or verified content types.
Generate storage keys independently, validate content and quota/authorization
before persistence, and handle parser limit errors as appropriate (e.g. 413).

For local disk persistence, `web.uploads.Store` borrows a private directory
and I/O handle. Call `store.persist(part.data)` after application validation
and quota checks. The store enforces its per-file cap, writes before
publication, and returns an opaque key. Configure aggregate quotas,
authorization and retention where the application's data policy lives.

## File downloads without buffering the whole file

Open a trusted regular file as application-owned state; do not construct
a filesystem path from a request parameter. Register a
`web.files.Download{ .io = io, .file = file, .max_bytes = 64 * 1024 * 1024 }`
and call its `respond(ctx.allocator, ctx.request)` from an authorized route.
Keep the file handle open and immutable until all responses drain; close it
in application shutdown. The default is attachment/no-store/nosniff. The
response uses a known Content-Length and fixed-size positional reads, with
HEAD, one byte range (206), invalid/unsupported ranges (416), and conservative
full-content fallback for If-Range. No filesystem traversal, multipart range
responses or file mutation synchronization is implied.

## WebSocket upgrade

Return `Response.websocket` with an explicit exact allowed Origin (or
`.absent` for non-browser clients), optional offered subprotocol and a
callback that borrows raw I/O only during upgrade. Require authentication
middleware before the route; do not make GET upgrades a cookie-authenticated
cross-origin exception. The server checks the HTTP handshake, rejects
duplicates and unsupported versions, then sends 101 once. Use the pinned
optional adapter for frames. Run `zig build -Dwith-websocket=true
websocket-check` and `node scripts/websocket-smoke.ts` for the actual TCP
demo (fixture bearer token is not a real credential). Koko WebSocket
handles RFC6455 data and control frames; the native blocking adapter uses
one worker per session with finite I/O budgets. Poll-driven transport owners
can call `Session.enableHeartbeat` and advance `tick` even while idle. A
matching pong clears the pending heartbeat, and a missed pong reports
`HeartbeatTimeout`. The application owns reconnect and resubscription policy.
