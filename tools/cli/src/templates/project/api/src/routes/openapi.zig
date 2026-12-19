const w = @import("kokow");

// Keep a small starter copy in the native source package. `zig build
// generate` also exports the canonical document under generated/ for tooling.
const specification =
    \\{"openapi":"3.1.0","info":{"title":"HealthService API","version":"mapping-1"},"paths":{"/health":{"get":{"operationId":"health","responses":{"200":{"description":"Successful response"},"500":{"description":"Request error"}}}}},"components":{"schemas":{"HealthInput":{"type":"object","properties":{},"additionalProperties":false},"HealthOutput":{"type":"object","properties":{"status":{"type":"string"}},"required":["status"],"additionalProperties":false},"ErrorEnvelope":{"type":"object","properties":{"error":{"type":"object","properties":{"code":{"type":"string"},"message":{"type":"string"}},"required":["code","message"],"additionalProperties":false}},"required":["error"],"additionalProperties":false}}}}
;

/// Exposes the generated OpenAPI document. Protect this route with middleware
/// when the deployment does not want public API metadata.
pub fn handle(_: *w.Context) !w.Response {
    return .{ .content_type = "application/json", .body = specification };
}
