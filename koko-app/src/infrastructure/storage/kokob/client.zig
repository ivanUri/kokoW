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

    pub fn configure(self: *Client, allocator: std.mem.Allocator, io: std.Io, root: ?[]const u8) !void {
        self.* = .{ .allocator = allocator, .io = io };
        self.namespace = kb.Store.namespaceId("kokowatch");
        if (root) |value| self.root = try allocator.dupe(u8, value);
    }

    pub fn start(self: *Client) !void {
        if (self.store != null or self.root == null) return;
        self.store = try kb.Store.open(self.allocator, self.io, self.root.?, .{
            .checkpoint_every_transactions = 32,
            .reuse_wal_handle = true,
        });
        self.namespace = try self.store.?.namespace("kokowatch");
    }

    pub fn stop(self: *Client) !void {
        if (self.store) |*store| {
            try store.tryClose();
            self.store = null;
        }
    }

    pub fn ready(self: *const Client) bool {
        return self.store != null;
    }

    pub fn putRevision(self: *Client, key: []const u8, payload: []const u8, metadata: []const u8) !kb.ids.RevisionId {
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.putRevisionBytes(self.namespace, key, payload, metadata);
    }

    pub fn head(self: *const Client, key: []const u8) !kb.OwnedRevision {
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.getHead(self.namespace, key);
    }

    pub fn history(self: *const Client, key: []const u8) ![]kb.ids.RevisionId {
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.revisionHistory(self.namespace, key);
    }

    pub fn getRevision(self: *const Client, id: kb.ids.RevisionId) !kb.OwnedRevision {
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.getRevision(id);
    }

    pub fn snapshot(self: *Client, name: []const u8, metadata: []const u8) !kb.ids.SnapshotId {
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.snapshot(self.namespace, name, null, metadata);
    }

    pub fn verify(self: *Client) !kb.IntegrityReport {
        const store = if (self.store) |*value| value else return error.StorageUnavailable;
        return store.verify();
    }

    pub fn objects(self: *const Client, request: kb.query.Request) !kb.query.Page(kb.query.Object) {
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
