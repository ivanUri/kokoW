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
credential middleware. Taskboard now consumes this public API directly.
This is a registered asset manifest, not directory browsing, range downloads,
or runtime file streaming.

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
