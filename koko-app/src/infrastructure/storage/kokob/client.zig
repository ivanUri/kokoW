const std = @import("std");
const kb = @import("kokob");

/// Owns one embedded KokoB writer for the application process. KokoB handles
/// durable revision, snapshot and content ownership; this adapter only maps
/// KokoWatch logical keys into the application namespace.
pub const Client = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    root: ?[]u8 = null,
    store: ?kb.Store = null,
    namespace: kb.ids.NamespaceId = undefined,
    gate: std.Io.Mutex = .init,

    pub fn configure(self: *Client, allocator: std.mem.Allocator, io: std.Io, root: ?[]const u8) !void {
        self.* = .{ .allocator = allocator, .io = io };
        self.namespace = kb.Store.namespaceId("kokowatch");
        if (root) |value| self.root = try allocator.dupe(u8, value);
    }

    pub fn start(self: *Client) !void {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        if (self.store != null or self.root == null) return;
        self.store = try kb.Store.open(self.allocator, self.io, self.root.?, .{
            .checkpoint_every_transactions = 32,
            .reuse_wal_handle = true,
        });
        self.namespace = self.store.?.namespace("kokowatch") catch |err| switch (err) {
            error.NamespaceExists => kb.Store.namespaceId("kokowatch"),
            else => return err,
        };
    }

    pub fn stop(self: *Client) !void {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        if (self.store) |*store| {
            try store.tryClose();
            self.store = null;
        }
    }

    pub fn ready(self: *const Client) bool {
        return self.store != null;
    }

    pub fn putRevision(self: *Client, key: []const u8, payload: []const u8, metadata: []const u8) !kb.ids.RevisionId {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.putRevisionBytes(self.namespace, key, payload, metadata);
    }

    /// Allocate a monotonic identifier inside the same KokoB writer lock used
    /// for revisions. The sequence is itself durable, so two API workers cannot
    /// observe the same next value when they share one application process.
    pub fn allocateId(self: *Client, prefix: []const u8) !u64 {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        var key_buffer: [192]u8 = undefined;
        const key = try std.fmt.bufPrint(&key_buffer, "sequence-{s}", .{prefix});
        var current: u64 = 0;
        if (store.getHead(self.namespace, key)) |revision| {
            var owned = revision;
            defer owned.deinit(self.allocator);
            current = std.fmt.parseInt(u64, owned.metadata, 10) catch return error.InvalidSequence;
        } else |err| switch (err) {
            error.ObjectNotFound => {},
            else => return err,
        }
        const next = std.math.add(u64, current, 1) catch return error.SequenceExhausted;
        var value_buffer: [32]u8 = undefined;
        const value = try std.fmt.bufPrint(&value_buffer, "{d}", .{next});
        _ = try store.putRevisionBytes(self.namespace, key, value, value);
        return next;
    }

    pub fn head(self: *Client, key: []const u8) !kb.OwnedRevision {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.getHead(self.namespace, key);
    }

    pub fn history(self: *Client, key: []const u8) ![]kb.ids.RevisionId {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.revisionHistory(self.namespace, key);
    }

    pub fn getRevision(self: *Client, id: kb.ids.RevisionId) !kb.OwnedRevision {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.getRevision(id);
    }

    pub fn snapshot(self: *Client, name: []const u8, metadata: []const u8) !kb.ids.SnapshotId {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.snapshot(self.namespace, name, null, metadata);
    }

    pub fn verify(self: *Client) !kb.IntegrityReport {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.verify();
    }

    pub fn objects(self: *Client, request: kb.query.Request) !kb.query.Page(kb.query.Object) {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.listObjects(self.namespace, request);
    }

    pub fn deinit(self: *Client) void {
        self.stop() catch unreachable;
        if (self.root) |value| self.allocator.free(value);
        self.* = undefined;
    }
};

test "KokoB client remains disabled without a configured path" {
    var client: Client = undefined;
    try client.configure(std.testing.allocator, std.testing.io, null);
    defer client.deinit();
    try client.start();
    try std.testing.expect(!client.ready());
}

test "KokoB client persists a temporal revision" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/watch", .{tmp.sub_path});
    defer std.testing.allocator.free(root);
    var client: Client = undefined;
    try client.configure(std.testing.allocator, std.testing.io, root);
    defer client.deinit();
    try client.start();
    try std.testing.expect(client.ready());
    _ = try client.putRevision("shop-1", "shop payload", "kind=shop");
    var revision = try client.head("shop-1");
    defer revision.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("kind=shop", revision.metadata);
    try client.stop();
}
