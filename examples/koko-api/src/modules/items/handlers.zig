const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");
const model = @import("model.zig");
const repository = @import("repository.zig");
const writes = @import("../../security/write_policy.zig");

fn databaseFrom(ctx: *w.Context) !repository.Repository {
    try ctx.check();
    const database = ctx.service(w.database.Database) orelse return error.DatabaseUnavailable;
    return .{ .database = database };
}

fn principal(ctx: *w.Context) ![]const u8 {
    return ctx.principal orelse error.AuthenticationRequired;
}

fn parseId(id: []const u8) !i64 {
    const value = std.fmt.parseInt(i64, id, 10) catch return error.InvalidId;
    if (value <= 0 or value > 9007199254740991) return error.InvalidId;
    return value;
}

fn validateName(name: []const u8) !void {
    if (name.len == 0 or name.len > 200 or std.mem.indexOfScalar(u8, name, 0) != null or !std.unicode.utf8ValidateSlice(name))
        return error.InvalidName;
}

pub fn health(ctx: *w.Context, _: contract.EmptyInput) !contract.HealthOutput {
    const items = try databaseFrom(ctx);
    var result = items.database.queryWithOptions(repository.acquireOptions(ctx, 1000), ctx.allocator, .{ .sql = "SELECT i.id, i.name, i.created_at, i.owner_id, k.request_key FROM kokow_items i CROSS JOIN kokow_item_create_keys k LIMIT 0" }) catch return error.DatabaseUnavailable;
    defer result.deinit();
    return .{ .status = "ok", .database = "ok" };
}

pub fn list(ctx: *w.Context, _: contract.EmptyInput) !contract.ItemList {
    const owner = try principal(ctx);
    const items = try databaseFrom(ctx);
    var result = items.list(ctx, owner) catch return error.DatabaseQueryFailed;
    defer result.deinit();
    var values: std.ArrayList(contract.Item) = .empty;
    errdefer values.deinit(ctx.allocator);
    for (result.rows.items) |row| try values.append(ctx.allocator, try model.fromRow(ctx.allocator, row));
    return values.toOwnedSlice(ctx.allocator);
}

pub fn get(ctx: *w.Context, input: contract.ItemId) !contract.Item {
    const id = try parseId(input.id);
    const owner = try principal(ctx);
    const items = try databaseFrom(ctx);
    var result = items.get(ctx, owner, id) catch return error.DatabaseQueryFailed;
    defer result.deinit();
    return model.fromRow(ctx.allocator, result.row(0) orelse return error.ItemNotFound);
}

pub fn create(ctx: *w.Context, input: contract.CreateItemInput) !contract.Item {
    try validateName(input.name);
    const owner = try principal(ctx);
    const items = try databaseFrom(ctx);
    const key = try writes.idempotencyKey(ctx.request);
    return items.create(ctx, owner, key, input.name) catch |err| switch (err) {
        error.IdempotencyConflict => error.IdempotencyConflict,
        else => error.DatabaseQueryFailed,
    };
}

pub fn update(ctx: *w.Context, input: contract.UpdateItemInput) !contract.Item {
    const id = try parseId(input.id);
    try validateName(input.name);
    const owner = try principal(ctx);
    const items = try databaseFrom(ctx);
    var result = items.update(ctx, owner, id, input.name) catch return error.DatabaseQueryFailed;
    defer result.deinit();
    return model.fromRow(ctx.allocator, result.row(0) orelse return error.ItemNotFound);
}

pub fn delete(ctx: *w.Context, input: contract.ItemId) !contract.EmptyOutput {
    const id = try parseId(input.id);
    const owner = try principal(ctx);
    const items = try databaseFrom(ctx);
    const result = items.delete(ctx, owner, id) catch return error.DatabaseQueryFailed;
    if (result.affected_rows == 0) return error.ItemNotFound;
    return .{};
}

test "item input validation rejects invalid identifiers and names" {
    try std.testing.expectError(error.InvalidId, parseId("0"));
    try std.testing.expectError(error.InvalidId, parseId("9007199254740992"));
    try std.testing.expectError(error.InvalidName, validateName(""));
    try std.testing.expectError(error.InvalidName, validateName("a\x00b"));
    try validateName("valid");
}
