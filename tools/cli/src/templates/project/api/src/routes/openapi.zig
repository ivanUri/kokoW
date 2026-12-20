const w = @import("kokow");

const specification = @embedFile("openapi_document");

/// Exposes the generated OpenAPI document. Protect this route with middleware
/// when the deployment does not want public API metadata.
pub fn handle(_: *w.Context) !w.Response {
    return .{ .content_type = "application/json", .body = specification };
}
