const w = @import("kokow");

const specification = @embedFile("openapi_document");

pub fn handle(_: *w.Context) !w.Response {
    return .{ .content_type = "application/json", .body = specification };
}
