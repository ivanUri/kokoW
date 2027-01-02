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

/// Deeper JSON is refused before parsing: serializing such a value again would
/// overflow the fixed nesting stack of `std.json.Stringify`.
pub const max_json_depth = 64;

pub fn nestingWithinLimit(json: []const u8) bool {
    var depth: usize = 0;
    var in_string = false;
    var index: usize = 0;
    while (index < json.len) : (index += 1) {
        const byte = json[index];
        if (in_string) {
            if (byte == '\\') index += 1 else if (byte == '"') in_string = false;
        } else switch (byte) {
            '"' => in_string = true,
            '[', '{' => {
                depth += 1;
                if (depth > max_json_depth) return false;
            },
            ']', '}' => depth -|= 1,
            else => {},
        }
    }
    return true;
}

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

/// Types that parse themselves, such as `std.json.Value`, are left alone.
fn isOpaque(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union" => @hasDecl(T, "jsonParse"),
        else => false,
    };
}

fn Leaf(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .optional => |info| Leaf(info.child),
        .array => |info| Leaf(info.child),
        .pointer => |info| Leaf(info.child),
        else => T,
    };
}

fn contains(comptime list: []const type, comptime T: type) bool {
    for (list) |item| if (item == T) return true;
    return false;
}

fn reaches(comptime From: type, comptime Target: type, comptime seen: []const type) bool {
    if (isOpaque(From)) return false;
    const field_types = switch (@typeInfo(From)) {
        .@"struct" => |info| info.field_types,
        .@"union" => |info| info.field_types,
        else => return false,
    };
    for (field_types) |Field| {
        const Next = Leaf(Field);
        if (Next == Target) return true;
        if (!contains(seen, Next) and reaches(Next, Target, seen ++ &[_]type{Next})) return true;
    }
    return false;
}

fn isRecursive(comptime T: type) bool {
    @setEvalBranchQuota(20_000);
    return reaches(T, T, &.{});
}

fn checkRuleNames(comptime T: type) void {
    if (!hasRules(T)) return;
    inline for (@typeInfo(@TypeOf(T.rules)).@"struct".field_names) |name| {
        if (!@hasField(T, name)) @compileError(@typeName(T) ++ ".rules names an unknown field: " ++ name);
        const rules = @field(T.rules, name);
        inline for (@typeInfo(@TypeOf(rules)).@"struct".field_names) |rule| {
            if (!isRule(rule)) @compileError(@typeName(T) ++ "." ++ name ++ " has an unknown rule: " ++ rule);
            if (!ruleApplies(Unwrapped(@FieldType(T, name)), rule))
                @compileError(@typeName(T) ++ "." ++ name ++ ": rule '" ++ rule ++ "' does not apply to " ++ @typeName(@FieldType(T, name)));
        }
    }
}

fn isRule(comptime rule: []const u8) bool {
    for ([_][]const u8{ "min", "max", "min_len", "max_len", "format" }) |known| {
        if (std.mem.eql(u8, rule, known)) return true;
    }
    return false;
}

fn isString(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |info| info.size == .slice and info.child == u8,
        .array => |info| info.child == u8,
        else => false,
    };
}

fn ruleApplies(comptime T: type, comptime rule: []const u8) bool {
    const numeric = @typeInfo(T) == .int or @typeInfo(T) == .float;
    if (std.mem.eql(u8, rule, "min") or std.mem.eql(u8, rule, "max")) return numeric;
    const list = switch (@typeInfo(T)) {
        .pointer => |info| info.size == .slice,
        .array => true,
        else => false,
    };
    if (std.mem.eql(u8, rule, "format")) {
        if (isString(T)) return true;
        return switch (@typeInfo(T)) {
            .pointer => |info| isString(Unwrapped(info.child)),
            .array => |info| isString(Unwrapped(info.child)),
            else => false,
        };
    }
    return list;
}

fn isEmail(value: []const u8) bool {
    const at = std.mem.findScalar(u8, value, '@') orelse return false;
    if (at == 0 or std.mem.findScalarLast(u8, value, '@').? != at) return false;
    for (value) |byte| if (byte <= 32 or byte == 127) return false;
    const domain = value[at + 1 ..];
    const dot = std.mem.findScalarLast(u8, domain, '.') orelse return false;
    return dot != 0 and dot + 1 < domain.len;
}

/// Text from a URL, header or environment variable as an integer, float,
/// bool, enum or string. `null` when it is not a `T`. Numbers are plain: no
/// `+`, no `_`, no infinity or NaN.
pub fn parseText(comptime T: type, value: []const u8) ?T {
    return switch (@typeInfo(T)) {
        .int => if (plainNumber(value)) std.fmt.parseInt(T, value, 10) catch null else null,
        .float => blk: {
            if (!plainNumber(value)) break :blk null;
            const parsed = std.fmt.parseFloat(T, value) catch break :blk null;
            break :blk if (std.math.isFinite(parsed)) parsed else null;
        },
        .bool => if (std.mem.eql(u8, value, "true")) true else if (std.mem.eql(u8, value, "false")) false else null,
        .@"enum" => std.meta.stringToEnum(T, value),
        .optional => |optional| if (parseText(optional.child, value)) |parsed| parsed else null,
        else => if (T == []const u8) value else @compileError("unsupported text type: " ++ @typeName(T)),
    };
}

fn plainNumber(value: []const u8) bool {
    return value.len != 0 and value[0] != '+' and std.mem.findScalar(u8, value, '_') == null;
}

/// The first broken rule of `value`, or `null`. Every nested value is checked,
/// and a float that is not finite breaks the rule "type".
pub fn check(comptime T: type, value: T) ?Violation {
    return checkValue(T, value, .{}, "");
}

fn checkStruct(comptime T: type, value: T, comptime prefix: []const u8) ?Violation {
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

/// `path` names the value in a violation and is empty for the whole input.
fn checkValue(comptime T: type, value: T, comptime rules: anytype, comptime path: []const u8) ?Violation {
    const Rules = @TypeOf(rules);
    if (comptime isOpaque(T)) return null;
    switch (@typeInfo(T)) {
        .optional => |info| return if (value) |inner| checkValue(info.child, inner, rules, path) else null,
        .int => |info| {
            // `std.json` panics on some very large numbers for these types.
            if (info.bits > 64) @compileError("use a string for integers wider than 64 bits");
            if (@hasField(Rules, "min")) if (value < rules.min) return .{ .field = path, .rule = "min" };
            if (@hasField(Rules, "max")) if (value > rules.max) return .{ .field = path, .rule = "max" };
        },
        .float => {
            if (!std.math.isFinite(value)) return .{ .field = path, .rule = "type" };
            if (@hasField(Rules, "min")) if (value < rules.min) return .{ .field = path, .rule = "min" };
            if (@hasField(Rules, "max")) if (value > rules.max) return .{ .field = path, .rule = "max" };
        },
        .pointer => |info| switch (info.size) {
            .slice => return checkList(info.child, value, rules, path),
            .one => return checkValue(info.child, value.*, rules, path),
            else => {},
        },
        .array => |info| return checkList(info.child, &value, rules, path),
        .@"union" => |info| if (info.tag_type != null) switch (value) {
            inline else => |payload| return checkValue(@TypeOf(payload), payload, .{}, path),
        },
        .@"struct" => {
            // A recursive type reports the field name alone: a growing path
            // would be a new type instance at every level.
            const prefix = comptime if (path.len == 0 or isRecursive(T)) "" else path ++ ".";
            return checkStruct(T, value, prefix);
        },
        else => {},
    }
    return null;
}

fn checkList(comptime Child: type, items: []const Child, comptime rules: anytype, comptime path: []const u8) ?Violation {
    const Rules = @TypeOf(rules);
    if (@hasField(Rules, "min_len")) if (items.len < rules.min_len) return .{ .field = path, .rule = "min_len" };
    if (@hasField(Rules, "max_len")) if (items.len > rules.max_len) return .{ .field = path, .rule = "max_len" };
    if (Child == u8) {
        if (@hasField(Rules, "format")) switch (@as(Format, rules.format)) {
            .email => if (!isEmail(items)) return .{ .field = path, .rule = "email" },
        };
        return null;
    }
    // A format applies to each string of a list.
    const inner = if (@hasField(Rules, "format")) .{ .format = rules.format } else .{};
    for (items) |item| if (checkValue(Child, item, inner, path)) |violation| return violation;
    return null;
}

/// JSON Schema of `T`, including its rules, as a compile-time string.
pub fn schema(comptime T: type) []const u8 {
    return comptime blk: {
        @setEvalBranchQuota(20_000);
        break :blk schemaOf(T, .{}, &.{});
    };
}

/// `stack` holds the structs being described, so a recursive type ends.
fn schemaOf(comptime T: type, comptime rules: anytype, comptime stack: []const type) []const u8 {
    if (isOpaque(T)) return "{}";
    return switch (@typeInfo(T)) {
        .bool => "{\"type\":\"boolean\"}",
        .int => "{\"type\":\"integer\"" ++ bound(rules, "min", "minimum") ++ bound(rules, "max", "maximum") ++ "}",
        .float => "{\"type\":\"number\"" ++ bound(rules, "min", "minimum") ++ bound(rules, "max", "maximum") ++ "}",
        .optional => |info| schemaOf(info.child, rules, stack),
        .@"enum" => |info| blk: {
            var values: []const u8 = "";
            for (info.field_names, 0..) |name, i| values = values ++ (if (i == 0) "\"" else ",\"") ++ name ++ "\"";
            break :blk "{\"type\":\"string\",\"enum\":[" ++ values ++ "]}";
        },
        .pointer => |info| switch (info.size) {
            .slice => listSchema(info.child, rules, stack),
            .one => schemaOf(info.child, rules, stack),
            else => "{}",
        },
        .array => |info| listSchema(info.child, rules, stack),
        .@"struct" => |info| blk: {
            checkRuleNames(T);
            if (contains(stack, T)) break :blk "{\"type\":\"object\"}";
            var properties: []const u8 = "";
            var required: []const u8 = "";
            for (info.field_names, info.field_types, info.field_attrs) |name, Field, attributes| {
                properties = properties ++ (if (properties.len == 0) "\"" else ",\"") ++ name ++ "\":" ++
                    schemaOf(Field, fieldRules(T, name), stack ++ &[_]type{T});
                // Only a default lets a JSON body leave a field out.
                if (attributes.default_value_ptr == null)
                    required = required ++ (if (required.len == 0) "\"" else ",\"") ++ name ++ "\"";
            }
            break :blk "{\"type\":\"object\",\"properties\":{" ++ properties ++ "}" ++
                (if (required.len == 0) "" else ",\"required\":[" ++ required ++ "]") ++ "}";
        },
        else => "{}",
    };
}

fn listSchema(comptime Child: type, comptime rules: anytype, comptime stack: []const type) []const u8 {
    const Rules = @TypeOf(rules);
    const format = if (@hasField(Rules, "format")) ",\"format\":\"email\"" else "";
    if (Child == u8)
        return "{\"type\":\"string\"" ++ bound(rules, "min_len", "minLength") ++ bound(rules, "max_len", "maxLength") ++ format ++ "}";
    const inner = if (@hasField(Rules, "format")) .{ .format = rules.format } else .{};
    return "{\"type\":\"array\",\"items\":" ++ schemaOf(Child, inner, stack) ++
        bound(rules, "min_len", "minItems") ++ bound(rules, "max_len", "maxItems") ++ "}";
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

test "every nested value is checked, including recursive ones" {
    const Item = struct {
        n: u8 = 0,
        pub const rules = .{ .n = .{ .max = 5 } };
    };
    const Node = struct {
        name: []const u8 = "ok",
        children: []const @This() = &.{},
        pub const rules = .{ .name = .{ .max_len = 2 } };
    };
    const Input = struct {
        optional: []const ?Item = &.{},
        fixed: [1]Item = .{.{}},
        nested: []const []const Item = &.{},
        emails: []const []const u8 = &.{},
        price: f64 = 0,
        tree: Node = .{},
        pub const rules = .{ .emails = .{ .format = .email } };
    };
    const bad: Item = .{ .n = 9 };
    try std.testing.expectEqual(null, check(Input, .{}));
    try std.testing.expectEqualStrings("optional.n", check(Input, .{ .optional = &.{bad} }).?.field);
    try std.testing.expectEqualStrings("fixed.n", check(Input, .{ .fixed = .{bad} }).?.field);
    try std.testing.expectEqualStrings("nested.n", check(Input, .{ .nested = &.{&.{bad}} }).?.field);
    try std.testing.expectEqualStrings("email", check(Input, .{ .emails = &.{"no"} }).?.rule);
    try std.testing.expectEqualStrings("type", check(Input, .{ .price = std.math.nan(f64) }).?.rule);
    try std.testing.expectEqualStrings("name", check(Input, .{ .tree = .{ .children = &.{.{ .name = "long" }} } }).?.field);
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, schema(Input), .{});
    parsed.deinit();
}

test "text numbers are plain and JSON nesting is bounded" {
    try std.testing.expectEqual(null, parseText(u32, "1_000"));
    try std.testing.expectEqual(null, parseText(u32, "+5"));
    try std.testing.expectEqual(null, parseText(f64, "nan"));
    try std.testing.expectEqual(null, parseText(f64, "inf"));
    try std.testing.expectEqual(-2, parseText(i32, "-2"));
    const deep: [max_json_depth + 1]u8 = @splat('[');
    try std.testing.expect(!nestingWithinLimit(&deep));
    try std.testing.expect(nestingWithinLimit(deep[1..]));
    try std.testing.expect(nestingWithinLimit("{\"a\":\"[[[[\\\"{{\"}"));
}
