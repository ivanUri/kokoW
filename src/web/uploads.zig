//! Bounded storage for a single already-validated upload.
const std = @import("std");
const builtin = @import("builtin");

pub const Key = [32]u8;

/// Borrows a private directory and its I/O owner. The application authorizes
/// each write and owns aggregate quotas, metadata and retention.
pub const Store = struct {
    io: std.Io,
    directory: std.Io.Dir,
    max_bytes: usize,

    /// Stores one blob under an opaque key. Client filenames and content types
    /// never reach this boundary. The file becomes visible after the full
    /// write and is never substituted for an existing key.
    pub fn persist(self: Store, bytes: []const u8) !Key {
        if (self.max_bytes == 0) return error.InvalidUploadLimit;
        if (bytes.len > self.max_bytes) return error.UploadTooLarge;
        var random: [16]u8 = undefined;
        try self.io.randomSecure(&random);
        const key = std.fmt.bytesToHex(random, .lower);
        var staging = try self.directory.createFileAtomic(self.io, &key, .{
            .permissions = if (builtin.os.tag == .windows) .default_file else @fromBackingInt(@intCast(0o600)),
        });
        defer staging.deinit(self.io);
        try staging.file.writeStreamingAll(self.io, bytes);
        try staging.link(self.io);
        return key;
    }
};

test "upload store enforces the byte cap and persists binary data under an opaque key" {
    const io = std.testing.io;
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    const store: Store = .{ .io = io, .directory = directory.dir, .max_bytes = 4 };
    try std.testing.expectError(error.UploadTooLarge, store.persist("12345"));
    const bytes = "\x00\xffab";
    const key = try store.persist(bytes);
    for (key) |byte| try std.testing.expect(std.ascii.isHex(byte));
    const second = try store.persist(bytes);
    try std.testing.expect(!std.mem.eql(u8, &key, &second));
    var buffer: [8]u8 = undefined;
    const stored = try directory.dir.readFile(io, &key, &buffer);
    try std.testing.expectEqualStrings(bytes, stored);
}
