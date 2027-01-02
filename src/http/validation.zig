//! Comptime-checked input rules and the JSON Schema derived from them.
//!
//! A request type states its rules next to its fields:
//!
//!     const CreateUser = struct {
//!         name: []const u8,
//!         age: ?u8 = null,
//!         pub const rules = .{ .name = .{ .min_len = 1, .max_len = 64 } };
//!     };
//!
//! `min`/`max` apply to numbers, `min_len`/`max_len` to strings and slices,
//! `format = .email` to strings. Cross-field checks go in
//! `pub fn validate(self: @This()) ?Violation`. A rule that names no field is a
//! compile error.
const std = @import("std");

/// Which input was wrong and which rule it broke. Both are static strings.
pub const Violation = struct { field: []const u8, rule: []const u8 };

pub const Format = enum { email };

fn Unwrapped(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .optional => |info| info.child,
        else => T,
    };
}

fn hasRules(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "rules");
}

/// `rules.<name>` of `T`, or an empty tuple.
fn fieldRules(comptime T: type, comptime name: []const u8) if (hasRules(T) and @hasField(@TypeOf(T.rules), name)) @TypeOf(@field(T.rules, name)) else @TypeOf(.{}) {
    return if (hasRules(T) and @hasField(@TypeOf(T.rules), name)) @field(T.rules, name) else .{};
}

fn checkRuleNames(comptime T: type) void {
    if (!hasRules(T)) return;
    inline for (@typeInfo(@TypeOf(T.rules)).@"struct".field_names) |name| {
        if (!@hasField(T, name)) @compileError(@typeName(T) ++ ".rules names an unknown field: " ++ name);
        const rules = @field(T.rules, name);
        inline for (@typeInfo(@TypeOf(rules)).@"struct".field_names) |rule| {
            if (!isRule(rule)) @compileError(@typeName(T) ++ "." ++ name ++ " has an unknown rule: " ++ rule);
        }
    }
}

fn isRule(comptime rule: []const u8) bool {
    for ([_][]const u8{ "min", "max", "min_len", "max_len", "format" }) |known| {
        if (std.mem.eql(u8, rule, known)) return true;
    }
    return false;
}

fn isEmail(value: []const u8) bool {
    const at = std.mem.findScalar(u8, value, '@') orelse return false;
    if (at == 0 or std.mem.findScalarLast(u8, value, '@').? != at) return false;
    for (value) |byte| if (byte <= 32 or byte == 127) return false;
    const domain = value[at + 1 ..];
    const dot = std.mem.findScalarLast(u8, domain, '.') orelse return false;
    return dot != 0 and dot + 1 < domain.len;
}

/// The first broken rule of `value`, or `null`.
pub fn check(comptime T: type, value: T) ?Violation {
    return checkStruct(T, value, "");
}

fn checkStruct(comptime T: type, value: T, comptime prefix: []const u8) ?Violation {
    if (@typeInfo(T) != .@"struct") return null;
    comptime checkRuleNames(T);
    const info = @typeInfo(T).@"struct";
    inline for (info.field_names, info.field_types) |name, Field| {
        const path = prefix ++ name;
        if (checkValue(Field, @field(value, name), fieldRules(T, name), path)) |violation| return violation;
    }
    if (@hasDecl(T, "validate")) {
        if (value.validate()) |violation| return violation;
    }
    return null;
}

fn checkValue(comptime T: type, value: T, comptime rules: anytype, comptime path: []const u8) ?Violation {
    const Rules = @TypeOf(rules);
    switch (@typeInfo(T)) {
        .optional => |info| return if (value) |inner| checkValue(info.child, inner, rules, path) else null,
        .int, .float => {
            if (@hasField(Rules, "min")) if (value < rules.min) return .{ .field = path, .rule = "min" };
            if (@hasField(Rules, "max")) if (value > rules.max) return .{ .field = path, .rule = "max" };
        },
        .pointer => |info| if (info.size == .slice) {
            if (@hasField(Rules, "min_len")) if (value.len < rules.min_len) return .{ .field = path, .rule = "min_len" };
            if (@hasField(Rules, "max_len")) if (value.len > rules.max_len) return .{ .field = path, .rule = "max_len" };
            if (info.child == u8) {
                if (@hasField(Rules, "format")) switch (@as(Format, rules.format)) {
                    .email => if (!isEmail(value)) return .{ .field = path, .rule = "email" },
                };
            } else if (@typeInfo(info.child) == .@"struct") {
                for (value) |item| if (checkStruct(info.child, item, path ++ ".")) |violation| return violation;
            }
        },
        .@"struct" => return checkStruct(T, value, path ++ "."),
        else => {},
    }
    return null;
}

/// JSON Schema of `T`, including its rules, as a compile-time string.
pub fn schema(comptime T: type) []const u8 {
    comptime {
        @setEvalBranchQuota(20_000);
        return schemaOf(T, .{});
    }
}

fn schemaOf(comptime T: type, comptime rules: anytype) []const u8 {
    const Rules = @TypeOf(rules);
    return switch (@typeInfo(T)) {
        .bool => "{\"type\":\"boolean\"}",
        .int => "{\"type\":\"integer\"" ++ bound(rules, "min", "minimum") ++ bound(rules, "max", "maximum") ++ "}",
        .float => "{\"type\":\"number\"" ++ bound(rules, "min", "minimum") ++ bound(rules, "max", "maximum") ++ "}",
        .optional => |info| schemaOf(info.child, rules),
        .@"enum" => |info| blk: {
            var values: []const u8 = "";
            for (info.field_names, 0..) |name, i| values = values ++ (if (i == 0) "\"" else ",\"") ++ name ++ "\"";
            break :blk "{\"type\":\"string\",\"enum\":[" ++ values ++ "]}";
        },
        .pointer => |info| if (info.size != .slice)
            "{}"
        else if (info.child == u8)
            "{\"type\":\"string\"" ++ bound(rules, "min_len", "minLength") ++ bound(rules, "max_len", "maxLength") ++
                (if (@hasField(Rules, "format")) ",\"format\":\"email\"" else "") ++ "}"
        else
            "{\"type\":\"array\",\"items\":" ++ schemaOf(info.child, .{}) ++
                bound(rules, "min_len", "minItems") ++ bound(rules, "max_len", "maxItems") ++ "}",
        .@"struct" => |info| blk: {
            checkRuleNames(T);
            var properties: []const u8 = "";
            var required: []const u8 = "";
            for (info.field_names, info.field_types, info.field_attrs) |name, Field, attributes| {
                properties = properties ++ (if (properties.len == 0) "\"" else ",\"") ++ name ++ "\":" ++ schemaOf(Field, fieldRules(T, name));
                if (attributes.default_value_ptr == null and @typeInfo(Field) != .optional)
                    required = required ++ (if (required.len == 0) "\"" else ",\"") ++ name ++ "\"";
            }
            break :blk "{\"type\":\"object\",\"properties\":{" ++ properties ++ "}" ++
                (if (required.len == 0) "" else ",\"required\":[" ++ required ++ "]") ++ "}";
        },
        else => "{}",
    };
}

fn bound(comptime rules: anytype, comptime rule: []const u8, comptime keyword: []const u8) []const u8 {
    if (!@hasField(@TypeOf(rules), rule)) return "";
    return ",\"" ++ keyword ++ "\":" ++ std.fmt.comptimePrint("{d}", .{@field(rules, rule)});
}

const Sample = struct {
    name: []const u8,
    email: ?[]const u8 = null,
    age: u8 = 0,
    tags: []const Tag = &.{},

    const Tag = struct {
        label: []const u8,
        pub const rules = .{ .label = .{ .min_len = 1 } };
    };

    pub const rules = .{ .name = .{ .min_len = 1, .max_len = 4 }, .email = .{ .format = .email }, .age = .{ .max = 120 } };
};

test "rules report the first broken field" {
    try std.testing.expectEqual(null, check(Sample, .{ .name = "An", .email = "a@b.co" }));
    try std.testing.expectEqualStrings("min_len", check(Sample, .{ .name = "" }).?.rule);
    try std.testing.expectEqualStrings("max_len", check(Sample, .{ .name = "abcde" }).?.rule);
    try std.testing.expectEqualStrings("email", check(Sample, .{ .name = "a", .email = "a@b" }).?.rule);
    try std.testing.expectEqualStrings("age", check(Sample, .{ .name = "a", .age = 121 }).?.field);
    try std.testing.expectEqualStrings("tags.label", check(Sample, .{ .name = "a", .tags = &.{.{ .label = "" }} }).?.field);
}

test "schema carries types, rules and required fields" {
    const text = comptime schema(Sample);
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, text, .{});
    defer parsed.deinit();
    const root = parsed.value.object;
    try std.testing.expectEqual(1, root.get("required").?.array.items.len);
    const name = root.get("properties").?.object.get("name").?.object;
    try std.testing.expectEqual(4, name.get("maxLength").?.integer);
}
