//! Structured observability entry point. Formatting lives beside the event
//! contract so Hooks can emit without creating an import cycle.
const events = @import("events.zig");

pub const Writer = events.StructuredWriter;
pub const formatRequest = events.formatRequestJson;
pub const formatEvent = events.formatEventJson;

/// Emits a request record through an application-owned writer. Formatting is
/// bounded and failures are dropped so observability cannot fail a request.
pub fn emitRequest(writer: ?Writer, request: events.RequestRecord) void {
    const destination = writer orelse return;
    var buffer: [2048]u8 = undefined;
    const line = formatRequest(&buffer, request) catch return;
    destination.emit(line);
}
