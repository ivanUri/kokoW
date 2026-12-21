const std = @import("std");
const storage = @import("client.zig");

pub fn retentionDays(raw: []const u8) !u16 {
    if (raw.len == 0 or raw.len > 4) return error.InvalidRetentionDays;
    for (raw) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidRetentionDays;
    const days = std.fmt.parseInt(u16, raw, 10) catch return error.InvalidRetentionDays;
    if (days < 1 or days > 3650) return error.InvalidRetentionDays;
    return days;
}

/// Item revisions carry action and actor metadata, making KokoB history the
/// durable audit trail. This command intentionally does not rewrite immutable
/// history; retention is reported as a bounded inspection until a
/// deployment-specific KokoB compaction policy is chosen.
pub fn prune(client: *storage.Client, days: u16) !u64 {
    if (days == 0) return error.InvalidRetentionDays;
    var request: @import("kokob").query.Request = .{ .limit = 1024 };
    var audit_rows: u64 = 0;
    while (true) {
        var page = try client.objects(request);
        defer page.deinit(client.allocator);
        for (page.items) |object| {
            if (std.mem.startsWith(u8, object.name.slice(), "item-")) audit_rows += 1;
        }
        if (page.next) |cursor| request.cursor = cursor else break;
    }
    std.debug.print("KokoB audit retention inspection: {d} item objects, window={d} days\n", .{ audit_rows, days });
    return 0;
}

test "audit retention rejects an unbounded zero-day request" {
    var client: storage.Client = undefined;
    try client.configure(std.testing.allocator, std.testing.io, null);
    defer client.deinit();
    try std.testing.expectError(error.InvalidRetentionDays, prune(&client, 0));
}
