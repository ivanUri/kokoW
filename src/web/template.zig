//! Compile-time HTML templates with typed data and direct Writer rendering.
//!
//! The compiler accepts a deliberately small language. Static fragments are
//! borrowed from the source embedded in the binary; dynamic values are resolved
//! through comptime-checked Zig field paths. Rendering never parses template
//! source on the request path.
const std = @import("std");
const http = @import("../http/root.zig");

pub const TrustedHtml = struct {
    bytes: []const u8,
};

/// Explicit opt-in for already validated markup. The trusted function must
/// only receive application-owned or separately sanitized bytes; ordinary
/// strings are always escaped by the renderer.
pub fn trusted(bytes: []const u8) TrustedHtml {
    return .{ .bytes = bytes };
}

/// A URL that has passed the framework's conservative scheme check. Templates
/// require this type when interpolating into href/src/action attributes.
pub const SafeUrl = struct {
    bytes: []const u8,

    pub fn init(bytes: []const u8) !SafeUrl {
        if (bytes.len == 0 or bytes.len > 2048) return error.InvalidUrl;
        if (std.mem.indexOfAny(u8, bytes, "\r\n\t \"'<>") != null) return error.InvalidUrl;
        if (std.mem.startsWith(u8, bytes, "/") or std.mem.startsWith(u8, bytes, "#")) return .{ .bytes = bytes };
        const scheme_end = std.mem.indexOfScalar(u8, bytes, ':') orelse return error.InvalidUrl;
        if (scheme_end == 0) return error.InvalidUrl;
        for (bytes[0..scheme_end], 0..) |c, i| {
            if (i == 0 and !std.ascii.isAlphabetic(c)) return error.InvalidUrl;
            if (i != 0 and !(std.ascii.isAlphanumeric(c) or c == '+' or c == '-' or c == '.')) return error.InvalidUrl;
        }
        if (!std.ascii.eqlIgnoreCase(bytes[0..scheme_end], "http") and
            !std.ascii.eqlIgnoreCase(bytes[0..scheme_end], "https")) return error.InvalidUrl;
        return .{ .bytes = bytes };
    }
};

const OpKind = enum { text, escaped, raw, if_start, else_marker, end_if, for_start, end_for };
const WriteFn = *const fn (*std.Io.Writer, *const anyopaque) anyerror!void;
const TruthFn = *const fn (*const anyopaque) bool;
const EachFn = *const fn (*std.Io.Writer, *const anyopaque, []const Op, usize, usize) anyerror!void;

const Op = struct {
    kind: OpKind,
    text: []const u8 = "",
    write: ?WriteFn = null,
    truth: ?TruthFn = null,
    each: ?EachFn = null,
    jump: usize = 0,
};

fn Program(comptime max_ops: usize) type {
    return struct {
        ops: [max_ops]Op = undefined,
        len: usize = 0,
    };
}

const Binding = struct { name: []const u8, T: type };
const Frame = struct { kind: enum { if_block, for_block }, index: usize, else_index: ?usize = null };

fn trimExpression(raw: []const u8) []const u8 {
    const pipe = std.mem.indexOfScalar(u8, raw, '|') orelse raw.len;
    return std.mem.trim(u8, raw[0..pipe], " \t\r\n");
}

fn stripVariable(comptime bindings: []const Binding, expression: []const u8) struct { T: type, path: []const u8 } {
    const expr = if (expression.len != 0 and expression[0] == '.') expression[1..] else expression;
    const dot = std.mem.indexOfScalar(u8, expr, '.') orelse expr.len;
    const first = expr[0..dot];
    var i = bindings.len;
    while (i != 0) {
        i -= 1;
        if (first.len != 0 and std.mem.eql(u8, first, bindings[i].name)) {
            return .{ .T = bindings[i].T, .path = if (dot == expr.len) "" else expr[dot + 1 ..] };
        }
    }
    return .{ .T = bindings[bindings.len - 1].T, .path = expr };
}

fn optionalChild(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .optional => |info| info.child,
        else => T,
    };
}

fn resolveType(comptime T: type, comptime path: []const u8) type {
    if (path.len == 0) return T;
    const base = optionalChild(T);
    if (@typeInfo(base) != .@"struct") @compileError("template path traverses a non-struct value");
    const dot = comptime (std.mem.indexOfScalar(u8, path, '.') orelse path.len);
    const field = comptime path[0..dot];
    if (field.len == 0 or !@hasField(base, field)) @compileError("template field does not exist");
    const next = @TypeOf(@field(@as(base, undefined), field));
    return resolveType(next, if (dot == path.len) "" else path[dot + 1 ..]);
}

fn isByteString(comptime T: type) bool {
    const base = optionalChild(T);
    return switch (@typeInfo(base)) {
        .pointer => |info| info.size == .slice and info.child == u8,
        .array => |info| info.child == u8,
        else => false,
    };
}

fn isSafeUrl(comptime T: type) bool {
    return optionalChild(T) == SafeUrl;
}

fn checkRenderable(comptime T: type, comptime raw: bool) void {
    const base = optionalChild(T);
    if (raw) {
        if (base != TrustedHtml) @compileError("raw HTML interpolation requires web.template.TrustedHtml");
        return;
    }
    if (isByteString(T) or base == SafeUrl or base == TrustedHtml) return;
    switch (@typeInfo(base)) {
        .bool, .int, .float, .@"enum" => {
            return;
        },
        else => @compileError("template interpolation has an unsupported type"),
    }
}

fn writeEscaped(writer: *std.Io.Writer, bytes: []const u8) !void {
    var start: usize = 0;
    for (bytes, 0..) |c, i| {
        const replacement: []const u8 = switch (c) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            '"' => "&quot;",
            '\'' => "&#39;",
            else => continue,
        };
        if (i != start) try writer.writeAll(bytes[start..i]);
        try writer.writeAll(replacement);
        start = i + 1;
    }
    if (start != bytes.len) try writer.writeAll(bytes[start..]);
}

fn writeValue(writer: *std.Io.Writer, value: anytype, comptime raw: bool) anyerror!void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .optional => if (value) |inner| try writeValue(writer, inner, raw),
        .pointer => |info| if (info.size == .slice and info.child == u8) {
            if (raw) try writer.writeAll(value) else try writeEscaped(writer, value);
        } else @compileError("template pointer value is not a byte string"),
        .array => |info| if (info.child == u8) {
            if (raw) try writer.writeAll(&value) else try writeEscaped(writer, &value);
        } else @compileError("template array value is not a byte string"),
        .bool => try writer.writeAll(if (value) "true" else "false"),
        .int => try writer.print("{d}", .{value}),
        .float => try writer.print("{d}", .{value}),
        .@"enum" => try writer.writeAll(@tagName(value)),
        .@"struct" => if (T == TrustedHtml) {
            try writer.writeAll(value.bytes);
        } else if (T == SafeUrl) {
            try writeEscaped(writer, value.bytes);
        } else @compileError("template struct value is not renderable"),
        else => @compileError("template value is not renderable"),
    }
}

fn writePath(writer: *std.Io.Writer, value: anytype, comptime path: []const u8, comptime raw: bool) anyerror!void {
    if (path.len == 0) return writeValue(writer, value, raw);
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .optional => if (value) |inner| return writePath(writer, inner, path, raw) else return,
        else => {},
    }
    const base = optionalChild(T);
    if (@typeInfo(base) != .@"struct") @compileError("template path traverses a non-struct value");
    const dot = comptime (std.mem.indexOfScalar(u8, path, '.') orelse path.len);
    const field = comptime path[0..dot];
    if (!@hasField(base, field)) @compileError("template field does not exist");
    const next = @field(value, field);
    return writePath(writer, next, if (dot == path.len) "" else path[dot + 1 ..], raw);
}

fn truthPath(value: anytype, comptime path: []const u8) bool {
    if (path.len == 0) {
        return switch (@typeInfo(@TypeOf(value))) {
            .optional => if (value) |inner| truthPath(inner, "") else false,
            .bool => value,
            else => true,
        };
    }
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .optional => if (value) |inner| return truthPath(inner, path) else return false,
        else => {},
    }
    const base = optionalChild(T);
    const dot = comptime (std.mem.indexOfScalar(u8, path, '.') orelse path.len);
    const field = comptime path[0..dot];
    if (!@hasField(base, field)) @compileError("template field does not exist");
    return truthPath(@field(value, field), if (dot == path.len) "" else path[dot + 1 ..]);
}

fn eachPath(writer: *std.Io.Writer, value: anytype, comptime path: []const u8, ops: []const Op, start: usize, end: usize) anyerror!void {
    if (path.len != 0) {
        const T = @TypeOf(value);
        switch (@typeInfo(T)) {
            .optional => if (value) |inner| return eachPath(writer, inner, path, ops, start, end) else return,
            else => {},
        }
        const base = optionalChild(T);
        const dot = comptime (std.mem.indexOfScalar(u8, path, '.') orelse path.len);
        const field = comptime path[0..dot];
        if (!@hasField(base, field)) @compileError("template field does not exist");
        return eachPath(writer, @field(value, field), if (dot == path.len) "" else path[dot + 1 ..], ops, start, end);
    }
    switch (@typeInfo(@TypeOf(value))) {
        .optional => if (value) |inner| return eachPath(writer, inner, "", ops, start, end) else return,
        else => {},
    }
    const base = optionalChild(@TypeOf(value));
    switch (@typeInfo(base)) {
        .array => {},
        .pointer => {},
        else => @compileError("for requires an array or slice"),
    }
    for (value) |item| {
        const copy = item;
        try renderProgram(writer, @ptrCast(&copy), ops, start, end);
    }
}

fn makeWriteFn(comptime T: type, comptime path: []const u8, comptime raw: bool) WriteFn {
    const resolved = resolveType(T, path);
    checkRenderable(resolved, raw);
    const S = struct {
        fn write(writer: *std.Io.Writer, data: *const anyopaque) anyerror!void {
            const value: *const T = @ptrCast(@alignCast(data));
            try writePath(writer, value.*, path, raw);
        }
    };
    return S.write;
}

fn makeTruthFn(comptime T: type, comptime path: []const u8) TruthFn {
    const resolved = resolveType(T, path);
    const base = optionalChild(resolved);
    if (base != bool and @typeInfo(resolved) != .optional) @compileError("if requires a bool or optional value");
    const S = struct {
        fn truth(data: *const anyopaque) bool {
            const value: *const T = @ptrCast(@alignCast(data));
            return truthPath(value.*, path);
        }
    };
    return S.truth;
}

fn makeEachFn(comptime T: type, comptime path: []const u8) EachFn {
    const resolved = resolveType(T, path);
    const base = optionalChild(resolved);
    switch (@typeInfo(base)) {
        .array => {},
        .pointer => {},
        else => @compileError("for requires an array or slice"),
    }
    const S = struct {
        fn each(writer: *std.Io.Writer, data: *const anyopaque, ops: []const Op, start: usize, end: usize) anyerror!void {
            const value: *const T = @ptrCast(@alignCast(data));
            try eachPath(writer, value.*, path, ops, start, end);
        }
    };
    return S.each;
}

fn findFrom(source: []const u8, start: usize, needle: []const u8) ?usize {
    if (start >= source.len) return null;
    const found = std.mem.indexOf(u8, source[start..], needle) orelse return null;
    return start + found;
}

fn lastIndex(source: []const u8, needle: []const u8) ?usize {
    if (source.len < needle.len) return null;
    var i = source.len - needle.len;
    while (true) : (i -= 1) {
        if (std.mem.eql(u8, source[i .. i + needle.len], needle)) return i;
        if (i == 0) break;
    }
    return null;
}

fn inUnsafeContext(source: []const u8, position: usize) bool {
    const before = source[0..position];
    const open_script = lastIndex(before, "<script") orelse 0;
    const close_script = lastIndex(before, "</script>") orelse 0;
    const open_style = lastIndex(before, "<style") orelse 0;
    const close_style = lastIndex(before, "</style>") orelse 0;
    return open_script > close_script or open_style > close_style;
}

fn inUrlAttribute(source: []const u8, position: usize) bool {
    const tag = lastIndex(source[0..position], "<") orelse return false;
    if (lastIndex(source[0..position], ">")) |close| if (close > tag) return false;
    const fragment = source[tag..position];
    for ([_][]const u8{ "href=\"", "src=\"", "action=\"" }) |attribute| {
        const start = lastIndex(fragment, attribute) orelse continue;
        const after = fragment[start + attribute.len ..];
        if (std.mem.indexOfScalar(u8, after, '"') == null) return true;
    }
    return false;
}

fn compileProgram(comptime source: []const u8, comptime Model: type) Program(source.len + 1) {
    @setEvalBranchQuota(5_000_000);
    var result: Program(source.len + 1) = .{};
    var bindings: [64]Binding = undefined;
    bindings[0] = .{ .name = "", .T = Model };
    var binding_len: usize = 1;
    var frames: [64]Frame = undefined;
    var frame_len: usize = 0;
    var cursor: usize = 0;

    const add = struct {
        fn op(program: *Program(source.len + 1), value: Op) usize {
            if (program.len >= program.ops.len) @compileError("template operation limit exceeded");
            const index = program.len;
            program.ops[index] = value;
            program.len += 1;
            return index;
        }
    }.op;

    while (cursor < source.len) {
        const directive = findFrom(source, cursor, "{%");
        const interpolation = findFrom(source, cursor, "{{");
        const next: ?usize = if (directive == null) interpolation else if (interpolation == null) directive else @min(directive.?, interpolation.?);
        const tag_start = next orelse {
            _ = add(&result, .{ .kind = .text, .text = source[cursor..] });
            cursor = source.len;
            break;
        };
        if (tag_start > cursor) _ = add(&result, .{ .kind = .text, .text = source[cursor..tag_start] });
        if (directive != null and directive.? == tag_start) {
            const end = findFrom(source, tag_start + 2, "%}") orelse @compileError("unclosed template directive");
            const command = std.mem.trim(u8, source[tag_start + 2 .. end], " \t\r\n");
            if (std.mem.startsWith(u8, command, "if ")) {
                const expression = std.mem.trim(u8, command[3..], " \t");
                const binding = stripVariable(bindings[0..binding_len], expression);
                const index = add(&result, .{ .kind = .if_start, .truth = makeTruthFn(binding.T, binding.path) });
                frames[frame_len] = .{ .kind = .if_block, .index = index };
                frame_len += 1;
            } else if (std.mem.eql(u8, command, "else")) {
                if (frame_len == 0 or frames[frame_len - 1].kind != .if_block) @compileError("else without matching if");
                const marker = add(&result, .{ .kind = .else_marker });
                if (frames[frame_len - 1].else_index != null) @compileError("multiple else branches are not supported");
                frames[frame_len - 1].else_index = marker;
            } else if (std.mem.eql(u8, command, "endif")) {
                if (frame_len == 0 or frames[frame_len - 1].kind != .if_block) @compileError("endif without matching if");
                const frame = frames[frame_len - 1];
                frame_len -= 1;
                const end_index = add(&result, .{ .kind = .end_if });
                result.ops[frame.index].jump = if (frame.else_index) |marker| marker + 1 else end_index + 1;
                if (frame.else_index) |marker| result.ops[marker].jump = end_index + 1;
            } else if (std.mem.startsWith(u8, command, "for ")) {
                const rest = std.mem.trim(u8, command[4..], " \t");
                const in_pos = std.mem.indexOf(u8, rest, " in ") orelse @compileError("for syntax is for item in items");
                const name = std.mem.trim(u8, rest[0..in_pos], " \t");
                if (name.len == 0 or std.mem.indexOfAny(u8, name, " .") != null) @compileError("invalid template loop variable");
                const expression = std.mem.trim(u8, rest[in_pos + 4 ..], " \t");
                const binding = stripVariable(bindings[0..binding_len], expression);
                const resolved = resolveType(binding.T, binding.path);
                switch (@typeInfo(optionalChild(resolved))) {
                    .array => {},
                    .pointer => {},
                    else => @compileError("for requires an array or slice"),
                }
                const index = add(&result, .{ .kind = .for_start, .each = makeEachFn(binding.T, binding.path) });
                frames[frame_len] = .{ .kind = .for_block, .index = index };
                frame_len += 1;
                const element = switch (@typeInfo(optionalChild(resolved))) {
                    .array => |info| info.child,
                    .pointer => |info| if (info.size == .slice) info.child else @compileError("for requires an array or slice"),
                    else => unreachable,
                };
                if (binding_len >= bindings.len) @compileError("template nesting limit exceeded");
                bindings[binding_len] = .{ .name = name, .T = element };
                binding_len += 1;
            } else if (std.mem.eql(u8, command, "endfor")) {
                if (frame_len == 0 or frames[frame_len - 1].kind != .for_block) @compileError("endfor without matching for");
                const frame = frames[frame_len - 1];
                frame_len -= 1;
                if (binding_len <= 1) @compileError("template loop binding underflow");
                binding_len -= 1;
                const end_index = add(&result, .{ .kind = .end_for });
                result.ops[frame.index].jump = end_index + 1;
            } else {
                @compileError("unknown template directive");
            }
            cursor = end + 2;
        } else {
            if (std.mem.startsWith(u8, source[tag_start..], "{{{")) {
                const end = findFrom(source, tag_start + 3, "}}}") orelse @compileError("unclosed raw template interpolation");
                const expression = std.mem.trim(u8, source[tag_start + 3 .. end], " \t\r\n");
                const binding = stripVariable(bindings[0..binding_len], trimExpression(expression));
                if (inUnsafeContext(source, tag_start)) @compileError("template interpolation is forbidden in script/style context");
                _ = add(&result, .{ .kind = .raw, .write = makeWriteFn(binding.T, binding.path, true) });
                cursor = end + 3;
            } else {
                const end = findFrom(source, tag_start + 2, "}}") orelse @compileError("unclosed template interpolation");
                const expression = std.mem.trim(u8, source[tag_start + 2 .. end], " \t\r\n");
                const binding = stripVariable(bindings[0..binding_len], trimExpression(expression));
                if (inUnsafeContext(source, tag_start)) @compileError("template interpolation is forbidden in script/style context");
                if (inUrlAttribute(source, tag_start) and !isSafeUrl(resolveType(binding.T, binding.path))) @compileError("URL attributes require web.template.SafeUrl");
                _ = add(&result, .{ .kind = .escaped, .write = makeWriteFn(binding.T, binding.path, false) });
                cursor = end + 2;
            }
        }
    }
    if (frame_len != 0) @compileError("unclosed template block");
    return result;
}

fn renderProgram(writer: *std.Io.Writer, data: *const anyopaque, ops: []const Op, start: usize, end: usize) anyerror!void {
    var index = start;
    while (index < end) {
        const op = ops[index];
        switch (op.kind) {
            .text => {
                try writer.writeAll(op.text);
                index += 1;
            },
            .escaped, .raw => {
                try op.write.?(writer, data);
                index += 1;
            },
            .if_start => {
                if (op.truth.?(data)) index += 1 else index = op.jump;
            },
            .else_marker => index = op.jump,
            .for_start => {
                try op.each.?(writer, data, ops, index + 1, op.jump - 1);
                index = op.jump;
            },
            .end_if, .end_for => index += 1,
        }
    }
}

pub fn Template(comptime source: []const u8, comptime Model: type) type {
    const program = comptime compileProgram(source, Model);
    return struct {
        pub const model = Model;
        pub const template_source = source;

        pub fn render(writer: *std.Io.Writer, data: *const Model) !void {
            try renderProgram(writer, @ptrCast(data), program.ops[0..program.len], 0, program.len);
        }

        pub fn renderAlloc(allocator: std.mem.Allocator, data: *const Model) ![]u8 {
            var output: std.Io.Writer.Allocating = .init(allocator);
            errdefer output.deinit();
            try render(&output.writer, data);
            return output.toOwnedSlice();
        }

        pub fn response(allocator: std.mem.Allocator, data: *const Model) !http.Response {
            return http.Response.html(try renderAlloc(allocator, data));
        }

        const StreamState = struct { allocator: std.mem.Allocator, data: Model };

        fn streamWrite(context: *anyopaque, writer: *std.Io.Writer) anyerror!void {
            const state: *StreamState = @ptrCast(@alignCast(context));
            try render(writer, &state.data);
        }

        fn streamDeinit(context: *anyopaque) void {
            const state: *StreamState = @ptrCast(@alignCast(context));
            state.allocator.destroy(state);
        }

        /// Copies the typed view value into request-owned state so the stream
        /// remains valid after the route handler returns. Slice fields remain
        /// borrowed from their application-owned or request-owned owners.
        pub fn streaming(allocator: std.mem.Allocator, data: Model) !http.Response {
            const state = try allocator.create(StreamState);
            state.* = .{ .allocator = allocator, .data = data };
            return http.Response.streaming("text/html; charset=utf-8", .{
                .context = state,
                .write = streamWrite,
                .deinit = streamDeinit,
            });
        }
    };
}

/// Compose a layout and body at build time by replacing the literal slot
/// marker. The body is compiled as part of the resulting program.
pub fn Layout(comptime layout_source: []const u8, comptime body_source: []const u8, comptime Model: type) type {
    const marker = "{{{slot}}}";
    const marker_pos = std.mem.indexOf(u8, layout_source, marker) orelse @compileError("layout is missing {{{slot}}}");
    const Joined = struct {
        const bytes: [layout_source.len + body_source.len - marker.len]u8 = blk: {
            var result: [layout_source.len + body_source.len - marker.len]u8 = undefined;
            @memcpy(result[0..marker_pos], layout_source[0..marker_pos]);
            @memcpy(result[marker_pos .. marker_pos + body_source.len], body_source);
            const tail = layout_source[marker_pos + marker.len ..];
            @memcpy(result[marker_pos + body_source.len ..], tail);
            break :blk result;
        };
    };
    return Template(Joined.bytes[0..], Model);
}

pub fn Component(comptime source: []const u8, comptime Props: type) type {
    return Template(source, Props);
}

pub fn StaticPage(comptime source: []const u8) type {
    const Empty = struct {};
    const compiled = Template(source, Empty);
    return struct {
        pub const bytes = source;
        pub fn response() http.Response {
            return http.Response.html(compiled.template_source);
        }
    };
}

test "typed templates escape text and render optional values" {
    const Model = struct { title: []const u8, note: ?[]const u8 };
    const Page = Template("<h1>{{ title }}</h1>{% if note %}<p>{{ note }}</p>{% endif %}", Model);
    const model = Model{ .title = "<unsafe>", .note = "a & b" };
    const body = try Page.renderAlloc(std.testing.allocator, &model);
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("<h1>&lt;unsafe&gt;</h1><p>a &amp; b</p>", body);
}

test "typed templates render loops and trusted raw fragments" {
    const Item = struct { name: []const u8 };
    const Model = struct { items: []const Item, body: TrustedHtml };
    const Page = Template("{% for item in items %}<li>{{ item.name }}</li>{% endfor %}{{{ body }}}", Model);
    const items = [_]Item{ .{ .name = "one" }, .{ .name = "two" } };
    const model = Model{ .items = &items, .body = trusted("<strong>ok</strong>") };
    const body = try Page.renderAlloc(std.testing.allocator, &model);
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("<li>one</li><li>two</li><strong>ok</strong>", body);
}

test "safe URLs are required in URL attributes" {
    try std.testing.expectError(error.InvalidUrl, SafeUrl.init("javascript:alert(1)"));
    try std.testing.expectEqualStrings("/docs", (try SafeUrl.init("/docs")).bytes);
    const Model = struct { href: SafeUrl };
    const Page = Template("<a href=\"{{ href }}\">docs</a>", Model);
    const model = Model{ .href = try SafeUrl.init("/docs") };
    const body = try Page.renderAlloc(std.testing.allocator, &model);
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("<a href=\"/docs\">docs</a>", body);
}

test "layout composition and static pages are compile-time operations" {
    const Model = struct { title: []const u8, body: TrustedHtml };
    const Page = Layout("<title>{{ title }}</title><main>{{{slot}}}</main>", "{{{ body }}}", Model);
    const model = Model{ .title = "Home", .body = trusted("<p>ok</p>") };
    const body = try Page.renderAlloc(std.testing.allocator, &model);
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("<title>Home</title><main><p>ok</p></main>", body);
    const Static = StaticPage("<p>static</p>");
    try std.testing.expectEqualStrings("<p>static</p>", Static.response().body);
}
