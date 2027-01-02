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
        for (bytes) |character| {
            if (character < 0x20 or character == 0x7f or
                std.mem.indexOfScalar(u8, "\"'<>\\`", character) != null) return error.InvalidUrl;
        }
        // `//host` is protocol-relative: it leaves the site despite the slash.
        if (std.mem.startsWith(u8, bytes, "//")) return error.InvalidUrl;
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

    pub fn initComptime(comptime bytes: []const u8) SafeUrl {
        return init(bytes) catch @compileError("invalid compile-time SafeUrl");
    }
};

const OpKind = enum { text, escaped, raw, if_start, else_marker, end_if, for_start, end_for };

const Scope = struct { data: *const anyopaque };

const RenderContext = struct {
    scopes: [64]Scope = undefined,
    len: usize = 0,

    fn value(self: *const RenderContext, depth: usize) *const anyopaque {
        if (depth >= self.len) unreachable;
        return self.scopes[depth].data;
    }
};

const WriteFn = *const fn (*std.Io.Writer, *const RenderContext) anyerror!void;
const TruthFn = *const fn (*const RenderContext) bool;
const EachFn = *const fn (*std.Io.Writer, *RenderContext, []const Op, usize, usize) anyerror!void;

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

const Binding = struct { name: []const u8, T: type, depth: usize };
const Frame = struct { kind: enum { if_block, for_block }, index: usize, else_index: ?usize = null };

fn compileErrorAt(comptime source: []const u8, comptime position: usize, comptime message: []const u8) noreturn {
    var line: usize = 1;
    var column: usize = 1;
    for (source[0..@min(position, source.len)]) |character| {
        if (character == '\n') {
            line += 1;
            column = 1;
        } else {
            column += 1;
        }
    }
    @compileError(std.fmt.comptimePrint("template line {d}, column {d}: {s}", .{ line, column, message }));
}

fn isIdentifierCharacter(character: u8) bool {
    return std.ascii.isAlphanumeric(character) or character == '_' or character == '-';
}

fn parseExpression(comptime source: []const u8, comptime position: usize, raw: []const u8) []const u8 {
    if (std.mem.indexOfScalar(u8, raw, '|')) |pipe| {
        compileErrorAt(source, position + pipe, "template filters are not supported");
    }
    const expression = std.mem.trim(u8, raw, " \t\r\n");
    if (expression.len == 0) compileErrorAt(source, position, "empty template expression");
    const path = if (expression[0] == '.') expression[1..] else expression;
    if (path.len == 0) compileErrorAt(source, position, "template expression has no field");
    var segment_start: usize = 0;
    for (path, 0..) |character, index| {
        if (character == '.') {
            if (index == segment_start) compileErrorAt(source, position + index, "empty field in template path");
            segment_start = index + 1;
        } else if (!isIdentifierCharacter(character)) {
            compileErrorAt(source, position + index, "invalid character in template field path");
        }
    }
    if (segment_start == path.len) compileErrorAt(source, position + path.len - 1, "template path ends with a dot");
    return path;
}

fn stripVariable(comptime bindings: []const Binding, expression: []const u8) struct { T: type, path: []const u8, depth: usize } {
    const expr = if (expression.len != 0 and expression[0] == '.') expression[1..] else expression;
    const dot = std.mem.indexOfScalar(u8, expr, '.') orelse expr.len;
    const first = expr[0..dot];
    var i = bindings.len;
    while (i != 0) {
        i -= 1;
        if (first.len != 0 and std.mem.eql(u8, first, bindings[i].name)) {
            return .{ .T = bindings[i].T, .path = if (dot == expr.len) "" else expr[dot + 1 ..], .depth = bindings[i].depth };
        }
    }
    // Unqualified names not shadowed by a loop binding belong to the root
    // model, even while rendering a deeply nested loop.
    return .{ .T = bindings[0].T, .path = expr, .depth = 0 };
}

fn optionalChild(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .optional => |info| info.child,
        else => T,
    };
}

fn resolveType(comptime T: type, comptime path: []const u8, comptime source: []const u8, comptime position: usize) type {
    if (path.len == 0) return T;
    const base = optionalChild(T);
    if (@typeInfo(base) != .@"struct") compileErrorAt(source, position, "template path traverses a non-struct value");
    const dot = comptime (std.mem.indexOfScalar(u8, path, '.') orelse path.len);
    const field = comptime path[0..dot];
    if (field.len == 0 or !@hasField(base, field)) compileErrorAt(source, position, "template field does not exist");
    const next = @TypeOf(@field(@as(base, undefined), field));
    return resolveType(next, if (dot == path.len) "" else path[dot + 1 ..], source, position);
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

fn checkRenderable(comptime T: type, comptime raw: bool, comptime source: []const u8, comptime position: usize) void {
    const base = optionalChild(T);
    if (raw) {
        if (base != TrustedHtml) compileErrorAt(source, position, "raw HTML interpolation requires web.template.TrustedHtml");
        return;
    }
    if (isByteString(T) or base == SafeUrl or base == TrustedHtml) return;
    switch (@typeInfo(base)) {
        .bool, .int, .float, .@"enum" => {
            return;
        },
        else => compileErrorAt(source, position, "template interpolation has an unsupported type"),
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

fn eachPath(writer: *std.Io.Writer, context: *RenderContext, value: anytype, comptime path: []const u8, ops: []const Op, start: usize, end: usize, comptime child_depth: usize) anyerror!void {
    if (path.len != 0) {
        const T = @TypeOf(value);
        switch (@typeInfo(T)) {
            .optional => if (value) |inner| return eachPath(writer, context, inner, path, ops, start, end, child_depth) else return,
            else => {},
        }
        const base = optionalChild(T);
        const dot = comptime (std.mem.indexOfScalar(u8, path, '.') orelse path.len);
        const field = comptime path[0..dot];
        if (!@hasField(base, field)) @compileError("template field does not exist");
        return eachPath(writer, context, @field(value, field), if (dot == path.len) "" else path[dot + 1 ..], ops, start, end, child_depth);
    }
    switch (@typeInfo(@TypeOf(value))) {
        .optional => if (value) |inner| return eachPath(writer, context, inner, "", ops, start, end, child_depth) else return,
        else => {},
    }
    const base = optionalChild(@TypeOf(value));
    switch (@typeInfo(base)) {
        .array => {},
        .pointer => {},
        else => @compileError("for requires an array or slice"),
    }
    const previous_len = context.len;
    defer context.len = previous_len;
    if (child_depth >= context.scopes.len) return error.TemplateScopeOverflow;
    for (value) |item| {
        const copy = item;
        context.scopes[child_depth] = .{ .data = @ptrCast(&copy) };
        context.len = child_depth + 1;
        try renderProgram(writer, context, ops, start, end);
    }
}

fn makeWriteFn(comptime T: type, comptime path: []const u8, comptime depth: usize, comptime raw: bool, comptime source: []const u8, comptime position: usize) WriteFn {
    const resolved = resolveType(T, path, source, position);
    checkRenderable(resolved, raw, source, position);
    const S = struct {
        fn write(writer: *std.Io.Writer, context: *const RenderContext) anyerror!void {
            const value: *const T = @ptrCast(@alignCast(context.value(depth)));
            try writePath(writer, value.*, path, raw);
        }
    };
    return S.write;
}

fn makeTruthFn(comptime T: type, comptime path: []const u8, comptime depth: usize, comptime source: []const u8, comptime position: usize) TruthFn {
    const resolved = resolveType(T, path, source, position);
    const base = optionalChild(resolved);
    if (base != bool and @typeInfo(resolved) != .optional) compileErrorAt(source, position, "if requires a bool or optional value");
    const S = struct {
        fn truth(context: *const RenderContext) bool {
            const value: *const T = @ptrCast(@alignCast(context.value(depth)));
            return truthPath(value.*, path);
        }
    };
    return S.truth;
}

fn makeEachFn(comptime T: type, comptime path: []const u8, comptime depth: usize, comptime child_depth: usize, comptime source: []const u8, comptime position: usize) EachFn {
    const resolved = resolveType(T, path, source, position);
    const base = optionalChild(resolved);
    switch (@typeInfo(base)) {
        .array => {},
        .pointer => {},
        else => compileErrorAt(source, position, "for requires an array or slice"),
    }
    const S = struct {
        fn each(writer: *std.Io.Writer, context: *RenderContext, ops: []const Op, start: usize, end: usize) anyerror!void {
            const value: *const T = @ptrCast(@alignCast(context.value(depth)));
            try eachPath(writer, context, value.*, path, ops, start, end, child_depth);
        }
    };
    return S.each;
}

fn findFrom(source: []const u8, start: usize, needle: []const u8) ?usize {
    if (needle.len == 0 or start > source.len or needle.len > source.len - start) return null;
    return std.mem.indexOfPos(u8, source, start, needle);
}

const HtmlInterpolationContext = enum { text, quoted_attribute, url_attribute, unquoted_attribute, tag_name, attribute_name, dangerous };
const HtmlScanState = enum { text, tag_start, tag_name, before_attribute, attribute_name, after_attribute_name, before_value, quoted_value, unquoted_value, comment, raw_script, raw_style };

const HtmlScanner = struct {
    state: HtmlScanState = .text,
    closing_tag: bool = false,
    quote: u8 = 0,
    tag_name: [32]u8 = undefined,
    tag_len: usize = 0,
    attribute_name: [64]u8 = undefined,
    attribute_len: usize = 0,
    attribute_url: bool = false,
    attribute_dangerous: bool = false,
    attribute_has_static: bool = false,
    attribute_has_dynamic: bool = false,
    comment_dash_count: usize = 0,
    comment_is_comment: bool = false,
    raw_close_stage: usize = 0,
    raw_close_name: []const u8 = "",

    fn context(self: *const HtmlScanner) HtmlInterpolationContext {
        return switch (self.state) {
            .text => .text,
            .quoted_value => if (self.attribute_dangerous) .dangerous else if (self.attribute_url) .url_attribute else .quoted_attribute,
            .unquoted_value => .unquoted_attribute,
            .tag_start, .tag_name => .tag_name,
            .before_attribute, .attribute_name, .after_attribute_name, .before_value => if (self.attribute_dangerous) .dangerous else .attribute_name,
            .comment, .raw_script, .raw_style => .dangerous,
        };
    }

    fn appendTag(self: *HtmlScanner, character: u8) void {
        if (self.tag_len < self.tag_name.len) {
            self.tag_name[self.tag_len] = std.ascii.toLower(character);
            self.tag_len += 1;
        }
    }

    fn appendAttribute(self: *HtmlScanner, character: u8) void {
        if (self.attribute_len < self.attribute_name.len) {
            self.attribute_name[self.attribute_len] = std.ascii.toLower(character);
            self.attribute_len += 1;
        }
    }

    fn attributeIs(self: *const HtmlScanner, name: []const u8) bool {
        return std.mem.eql(u8, self.attribute_name[0..self.attribute_len], name);
    }

    fn finishAttributeName(self: *HtmlScanner) void {
        self.attribute_url = self.attributeIs("href") or self.attributeIs("src") or
            self.attributeIs("action") or self.attributeIs("formaction") or
            self.attributeIs("cite") or self.attributeIs("poster") or
            self.attributeIs("xlink:href");
        self.attribute_dangerous = self.attributeIs("style") or self.attributeIs("srcdoc") or
            (self.attribute_len >= 2 and std.mem.eql(u8, self.attribute_name[0..2], "on"));
        self.attribute_has_static = false;
        self.attribute_has_dynamic = false;
    }

    fn finishTag(self: *HtmlScanner) void {
        const is_script = std.mem.eql(u8, self.tag_name[0..self.tag_len], "script");
        const is_style = std.mem.eql(u8, self.tag_name[0..self.tag_len], "style");
        if (self.closing_tag and (is_script or is_style)) {
            self.state = .text;
        } else if (!self.closing_tag and is_script) {
            self.state = .raw_script;
            self.raw_close_name = "script";
        } else if (!self.closing_tag and is_style) {
            self.state = .raw_style;
            self.raw_close_name = "style";
        } else {
            self.state = .text;
        }
        self.closing_tag = false;
        self.tag_len = 0;
        self.attribute_len = 0;
        self.attribute_url = false;
        self.attribute_dangerous = false;
        self.attribute_has_static = false;
        self.attribute_has_dynamic = false;
    }

    fn feedRaw(self: *HtmlScanner, character: u8) void {
        if (self.raw_close_stage == 0) {
            if (character == '<') self.raw_close_stage = 1;
            return;
        }
        if (self.raw_close_stage == 1) {
            if (character == '/') self.raw_close_stage = 2 else self.raw_close_stage = if (character == '<') 1 else 0;
            return;
        }
        if (self.raw_close_stage == self.raw_close_name.len + 2) {
            if (character == '>') {
                self.state = .text;
                self.raw_close_stage = 0;
            } else if (character == '<') {
                self.raw_close_stage = 1;
            } else {
                self.raw_close_stage = 0;
            }
            return;
        }
        const index = self.raw_close_stage - 2;
        if (index < self.raw_close_name.len and std.ascii.toLower(character) == self.raw_close_name[index]) {
            self.raw_close_stage += 1;
        } else if (character == '<') {
            self.raw_close_stage = 1;
        } else {
            self.raw_close_stage = 0;
        }
    }

    fn feed(comptime self: *HtmlScanner, comptime source: []const u8, comptime bytes: []const u8, comptime offset: usize) void {
        for (bytes, 0..) |character, index| {
            const position = offset + index;
            switch (self.state) {
                .raw_script, .raw_style => self.feedRaw(character),
                .text => {
                    if (character == '<') self.state = .tag_start;
                },
                .tag_start => switch (character) {
                    '/' => {
                        self.closing_tag = true;
                        self.state = .tag_name;
                    },
                    '!' => {
                        self.comment_dash_count = 0;
                        self.comment_is_comment = false;
                        self.state = .comment;
                    },
                    else => {
                        self.appendTag(character);
                        self.state = .tag_name;
                    },
                },
                .tag_name => {
                    if (std.ascii.isWhitespace(character)) self.state = .before_attribute else if (character == '>') self.finishTag() else self.appendTag(character);
                },
                .before_attribute => {
                    if (character == '>') self.finishTag() else if (!std.ascii.isWhitespace(character) and character != '/') {
                        self.attribute_len = 0;
                        self.appendAttribute(character);
                        self.state = .attribute_name;
                    }
                },
                .attribute_name => if (character == '=') {
                    self.finishAttributeName();
                    self.state = .before_value;
                } else if (std.ascii.isWhitespace(character)) {
                    self.finishAttributeName();
                    self.state = .after_attribute_name;
                } else if (character == '>') {
                    self.finishAttributeName();
                    self.finishTag();
                } else {
                    self.appendAttribute(character);
                },
                .after_attribute_name => {
                    if (character == '=') self.state = .before_value else if (character == '>') self.finishTag() else if (!std.ascii.isWhitespace(character)) {
                        self.attribute_len = 0;
                        self.appendAttribute(character);
                        self.state = .attribute_name;
                    }
                },
                .before_value => if (std.ascii.isWhitespace(character)) {} else if (character == '"' or character == '\'') {
                    self.quote = character;
                    self.state = .quoted_value;
                } else if (character == '>') {
                    self.finishTag();
                } else {
                    self.state = .unquoted_value;
                    self.attribute_has_static = true;
                },
                .quoted_value => if (character == self.quote) {
                    self.state = .before_attribute;
                    self.attribute_has_dynamic = false;
                    self.attribute_has_static = false;
                } else {
                    if (self.attribute_url and self.attribute_has_dynamic) compileErrorAt(source, position, "SafeUrl must occupy the complete URL attribute value");
                    self.attribute_has_static = true;
                },
                .unquoted_value => if (std.ascii.isWhitespace(character)) {
                    self.state = .before_attribute;
                    self.attribute_has_dynamic = false;
                    self.attribute_has_static = false;
                } else if (character == '>') {
                    self.finishTag();
                } else {
                    if (self.attribute_url and self.attribute_has_dynamic) compileErrorAt(source, position, "SafeUrl must occupy the complete URL attribute value");
                    self.attribute_has_static = true;
                },
                .comment => {
                    if (!self.comment_is_comment) {
                        if (character == '-') {
                            self.comment_dash_count += 1;
                            if (self.comment_dash_count >= 2) {
                                self.comment_is_comment = true;
                                self.comment_dash_count = 0;
                            }
                        } else if (character == '>') {
                            self.state = .text;
                            self.comment_dash_count = 0;
                        } else {
                            self.comment_dash_count = 0;
                        }
                    } else if (character == '-') {
                        self.comment_dash_count += 1;
                    } else if (character == '>' and self.comment_dash_count >= 2) {
                        self.state = .text;
                        self.comment_dash_count = 0;
                    } else {
                        self.comment_dash_count = 0;
                    }
                },
            }
        }
    }

    fn noteInterpolation(comptime self: *HtmlScanner, comptime source: []const u8, comptime position: usize, comptime raw: bool) void {
        switch (self.context()) {
            .text => {},
            .quoted_attribute, .url_attribute => {
                if (raw) compileErrorAt(source, position, "raw HTML interpolation is only allowed in text context");
                if (self.attribute_url) {
                    if (self.attribute_has_static or self.attribute_has_dynamic) compileErrorAt(source, position, "SafeUrl must occupy the complete URL attribute value");
                    self.attribute_has_dynamic = true;
                }
            },
            .unquoted_attribute, .tag_name, .attribute_name, .dangerous => compileErrorAt(source, position, "interpolation is forbidden in this HTML context"),
        }
    }
};

fn compileProgram(comptime source: []const u8, comptime Model: type) Program(source.len / 2 + 8) {
    @setEvalBranchQuota(5_000_000);
    var result: Program(source.len / 2 + 8) = .{};
    var bindings: [64]Binding = undefined;
    bindings[0] = .{ .name = "", .T = Model, .depth = 0 };
    var binding_len: usize = 1;
    var frames: [64]Frame = undefined;
    var frame_len: usize = 0;
    var cursor: usize = 0;
    var scanned_to: usize = 0;
    var scanner = HtmlScanner{};

    const add = struct {
        fn op(program: *Program(source.len / 2 + 8), value: Op) usize {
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
            if (cursor < source.len) {
                scanner.feed(source, source[cursor..], cursor);
                _ = add(&result, .{ .kind = .text, .text = source[cursor..] });
            }
            cursor = source.len;
            break;
        };
        if (tag_start > cursor) {
            scanner.feed(source, source[cursor..tag_start], cursor);
            _ = add(&result, .{ .kind = .text, .text = source[cursor..tag_start] });
        }
        if (directive != null and directive.? == tag_start) {
            const end = findFrom(source, tag_start + 2, "%}") orelse compileErrorAt(source, tag_start, "unclosed template directive");
            const command = std.mem.trim(u8, source[tag_start + 2 .. end], " \t\r\n");
            if (std.mem.startsWith(u8, command, "if ")) {
                const expression = parseExpression(source, tag_start + 2 + 3, command[3..]);
                const binding = stripVariable(bindings[0..binding_len], expression);
                if (frame_len >= frames.len) compileErrorAt(source, tag_start, "template block nesting limit exceeded");
                const index = add(&result, .{ .kind = .if_start, .truth = makeTruthFn(binding.T, binding.path, binding.depth, source, tag_start) });
                frames[frame_len] = .{ .kind = .if_block, .index = index };
                frame_len += 1;
            } else if (std.mem.eql(u8, command, "else")) {
                if (frame_len == 0 or frames[frame_len - 1].kind != .if_block) compileErrorAt(source, tag_start, "else without matching if");
                const marker = add(&result, .{ .kind = .else_marker });
                if (frames[frame_len - 1].else_index != null) compileErrorAt(source, tag_start, "multiple else branches are not supported");
                frames[frame_len - 1].else_index = marker;
            } else if (std.mem.eql(u8, command, "endif")) {
                if (frame_len == 0 or frames[frame_len - 1].kind != .if_block) compileErrorAt(source, tag_start, "endif without matching if");
                const frame = frames[frame_len - 1];
                frame_len -= 1;
                const end_index = add(&result, .{ .kind = .end_if });
                result.ops[frame.index].jump = if (frame.else_index) |marker| marker + 1 else end_index + 1;
                if (frame.else_index) |marker| result.ops[marker].jump = end_index + 1;
            } else if (std.mem.startsWith(u8, command, "for ")) {
                const rest = std.mem.trim(u8, command[4..], " \t");
                const in_pos = std.mem.indexOf(u8, rest, " in ") orelse compileErrorAt(source, tag_start, "for syntax is for item in items");
                const name = std.mem.trim(u8, rest[0..in_pos], " \t");
                if (name.len == 0) compileErrorAt(source, tag_start, "invalid template loop variable");
                for (name, 0..) |character, index| {
                    if (!(std.ascii.isAlphanumeric(character) or character == '_') or (index == 0 and std.ascii.isDigit(character))) {
                        compileErrorAt(source, tag_start + 4 + index, "invalid template loop variable");
                    }
                }
                const expression = parseExpression(source, tag_start + 2 + 4 + in_pos + 4, rest[in_pos + 4 ..]);
                const binding = stripVariable(bindings[0..binding_len], expression);
                const resolved = resolveType(binding.T, binding.path, source, tag_start);
                switch (@typeInfo(optionalChild(resolved))) {
                    .array => {},
                    .pointer => {},
                    else => compileErrorAt(source, tag_start, "for requires an array or slice"),
                }
                if (frame_len >= frames.len) compileErrorAt(source, tag_start, "template block nesting limit exceeded");
                if (binding.depth + 1 >= 64) compileErrorAt(source, tag_start, "template scope nesting limit exceeded");
                const child_depth = binding.depth + 1;
                const index = add(&result, .{ .kind = .for_start, .each = makeEachFn(binding.T, binding.path, binding.depth, child_depth, source, tag_start) });
                frames[frame_len] = .{ .kind = .for_block, .index = index };
                frame_len += 1;
                const element = switch (@typeInfo(optionalChild(resolved))) {
                    .array => |info| info.child,
                    .pointer => |info| if (info.size == .slice) info.child else compileErrorAt(source, tag_start, "for requires an array or slice"),
                    else => unreachable,
                };
                if (binding_len >= bindings.len) compileErrorAt(source, tag_start, "template binding limit exceeded");
                bindings[binding_len] = .{ .name = name, .T = element, .depth = child_depth };
                binding_len += 1;
            } else if (std.mem.eql(u8, command, "endfor")) {
                if (frame_len == 0 or frames[frame_len - 1].kind != .for_block) compileErrorAt(source, tag_start, "endfor without matching for");
                const frame = frames[frame_len - 1];
                frame_len -= 1;
                if (binding_len <= 1) compileErrorAt(source, tag_start, "template loop binding underflow");
                binding_len -= 1;
                const end_index = add(&result, .{ .kind = .end_for });
                result.ops[frame.index].jump = end_index + 1;
            } else {
                compileErrorAt(source, tag_start, "unknown template directive");
            }
            cursor = end + 2;
            scanned_to = cursor;
        } else {
            if (std.mem.startsWith(u8, source[tag_start..], "{{{")) {
                const end = findFrom(source, tag_start + 3, "}}}") orelse compileErrorAt(source, tag_start, "unclosed raw template interpolation");
                const expression = parseExpression(source, tag_start + 3, source[tag_start + 3 .. end]);
                scanner.noteInterpolation(source, tag_start, true);
                const binding = stripVariable(bindings[0..binding_len], expression);
                _ = add(&result, .{ .kind = .raw, .write = makeWriteFn(binding.T, binding.path, binding.depth, true, source, tag_start) });
                cursor = end + 3;
                scanned_to = cursor;
            } else {
                const end = findFrom(source, tag_start + 2, "}}") orelse compileErrorAt(source, tag_start, "unclosed template interpolation");
                const expression = parseExpression(source, tag_start + 2, source[tag_start + 2 .. end]);
                scanner.noteInterpolation(source, tag_start, false);
                const binding = stripVariable(bindings[0..binding_len], expression);
                if (scanner.context() == .url_attribute and !isSafeUrl(resolveType(binding.T, binding.path, source, tag_start))) {
                    compileErrorAt(source, tag_start, "URL attributes require web.template.SafeUrl");
                }
                _ = add(&result, .{ .kind = .escaped, .write = makeWriteFn(binding.T, binding.path, binding.depth, false, source, tag_start) });
                cursor = end + 2;
                scanned_to = cursor;
            }
        }
    }
    if (frame_len != 0) compileErrorAt(source, source.len, "unclosed template block");
    return result;
}

fn renderProgram(writer: *std.Io.Writer, context: *RenderContext, ops: []const Op, start: usize, end: usize) anyerror!void {
    var index = start;
    while (index < end) {
        const op = ops[index];
        switch (op.kind) {
            .text => {
                try writer.writeAll(op.text);
                index += 1;
            },
            .escaped, .raw => {
                try op.write.?(writer, context);
                index += 1;
            },
            .if_start => {
                if (op.truth.?(context)) index += 1 else index = op.jump;
            },
            .else_marker => index = op.jump,
            .for_start => {
                try op.each.?(writer, context, ops, index + 1, op.jump - 1);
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
            var context = RenderContext{};
            context.scopes[0] = .{ .data = @ptrCast(data) };
            context.len = 1;
            try renderProgram(writer, &context, program.ops[0..program.len], 0, program.len);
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
            var rendered: std.Io.Writer.Allocating = .init(state.allocator);
            defer rendered.deinit();
            try render(&rendered.writer, &state.data);
            const bytes = rendered.writer.buffered();
            const chunk_size = 16;
            var offset: usize = 0;
            while (offset < bytes.len) {
                const end = @min(offset + chunk_size, bytes.len);
                try writer.writeAll(bytes[offset..end]);
                try writer.flush();
                offset = end;
            }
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
    @setEvalBranchQuota(5_000_000);
    const marker = "{{{slot}}}";
    const marker_pos = std.mem.indexOf(u8, layout_source, marker) orelse @compileError("layout is missing {{{slot}}}");
    if (findFrom(layout_source, marker_pos + marker.len, marker) != null) {
        compileErrorAt(layout_source, marker_pos, "layout must contain exactly one {{{slot}}} marker");
    }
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

pub fn Partial(comptime source: []const u8, comptime Props: type) type {
    return Template(source, Props);
}

pub fn StaticPage(comptime source: []const u8) type {
    @setEvalBranchQuota(5_000_000);
    if (findFrom(source, 0, "{{")) |position| {
        compileErrorAt(source, position, "StaticPage requires fully static HTML; interpolation is not allowed");
    }
    if (findFrom(source, 0, "{%")) |position| {
        compileErrorAt(source, position, "StaticPage requires fully static HTML; directives are not allowed");
    }
    const Empty = struct {};
    const compiled = Template(source, Empty);
    const hash = comptime blk: {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
        break :blk digest;
    };
    const hex = std.fmt.bytesToHex(hash, .lower);
    const etag = std.fmt.comptimePrint("\"{s}\"", .{hex});
    return struct {
        pub const bytes = source;
        pub const entity_tag = etag;
        pub const headers = &[_]http.Header{
            .{ .name = "cache-control", .value = "public, max-age=0, must-revalidate" },
            .{ .name = "etag", .value = entity_tag },
        };

        pub fn response() http.Response {
            return responseWithContentType("text/html; charset=utf-8");
        }

        /// Return the same immutable static response with an explicit media
        /// type. This keeps XML/text static resources on the same compile-time
        /// fail-closed and ETag path without making the template module own
        /// route or conditional-request policy.
        pub fn responseWithContentType(content_type: []const u8) http.Response {
            var result = http.Response{ .content_type = content_type, .body = compiled.template_source };
            result.headers = headers;
            return result;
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

test "nested loops keep lexical outer scopes and allow shadowing" {
    const Item = struct { name: []const u8 };
    const Group = struct { name: []const u8, items: []const Item };
    const Model = struct { groups: []const Group };
    const Page = Template("{% for group in groups %}{{ group.name }}:{% for item in group.items %}{{ group.name }}/{{ item.name }};{% endfor %}{% endfor %}", Model);
    const first_items = [_]Item{ .{ .name = "a" }, .{ .name = "b" } };
    const second_items = [_]Item{.{ .name = "c" }};
    const groups = [_]Group{
        .{ .name = "one", .items = &first_items },
        .{ .name = "two", .items = &second_items },
    };
    const model = Model{ .groups = &groups };
    const body = try Page.renderAlloc(std.testing.allocator, &model);
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("one:one/a;one/b;two:two/c;", body);
}

test "deep nested loops resolve root, outer and shadowed bindings" {
    const Tag = struct { label: []const u8 };
    const Item = struct { label: []const u8, tags: []const Tag };
    const Group = struct { label: []const u8, items: []const Item };
    const Model = struct { root_label: []const u8, groups: []const Group, note: ?struct { value: []const u8 } };
    const Page = Template(
        "{{ root_label }}|{% if note %}{{ note.value }}{% else %}none{% endif %}|{% for group in groups %}{% for item in group.items %}{% for label in item.tags %}{{ root_label }}/{{ label.label }}/{{ item.label }}/{{ group.label }}/{{ label.label }};{% endfor %}{% endfor %}{% endfor %}",
        Model,
    );
    const first_tags = [_]Tag{ .{ .label = "tag-a" }, .{ .label = "tag-b" } };
    const second_tags = [_]Tag{.{ .label = "tag-c" }};
    const first_items = [_]Item{.{ .label = "item-a", .tags = &first_tags }};
    const second_items = [_]Item{.{ .label = "item-b", .tags = &second_tags }};
    const groups = [_]Group{
        .{ .label = "group-a", .items = &first_items },
        .{ .label = "group-b", .items = &second_items },
    };
    const model = Model{ .root_label = "root", .groups = &groups, .note = .{ .value = "present" } };
    const body = try Page.renderAlloc(std.testing.allocator, &model);
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("root|present|root/tag-a/item-a/group-a/tag-a;root/tag-b/item-a/group-a/tag-b;root/tag-c/item-b/group-b/tag-c;", body);
}

test "components and partials retain typed props while layouts own the slot" {
    const Props = struct { title: []const u8 };
    const Card = Component("<article>{{ title }}</article>", Props);
    const Note = Partial("<aside>{{ title }}</aside>", Props);
    const props = Props{ .title = "typed" };
    const card = try Card.renderAlloc(std.testing.allocator, &props);
    defer std.testing.allocator.free(card);
    const note = try Note.renderAlloc(std.testing.allocator, &props);
    defer std.testing.allocator.free(note);
    try std.testing.expectEqualStrings("<article>typed</article>", card);
    try std.testing.expectEqualStrings("<aside>typed</aside>", note);
}

test "HTML scanner handles case-insensitive and single-quoted URL attributes" {
    const Model = struct { href: SafeUrl, label: []const u8 };
    const Page = Template("<A HREF='{{ href }}' title=\"{{ label }}\">{{ label }}</A>", Model);
    const model = Model{ .href = try SafeUrl.init("/docs?q=one&x=two"), .label = "<docs>" };
    const body = try Page.renderAlloc(std.testing.allocator, &model);
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("<A HREF='/docs?q=one&amp;x=two' title=\"&lt;docs&gt;\">&lt;docs&gt;</A>", body);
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
    const static_response = Static.response();
    try std.testing.expectEqualStrings("<p>static</p>", static_response.body);
    try std.testing.expectEqualStrings(Static.entity_tag, static_response.headers[1].value);
    try std.testing.expectEqualStrings("public, max-age=0, must-revalidate", static_response.headers[0].value);
    const xml_response = Static.responseWithContentType("application/xml; charset=utf-8");
    try std.testing.expectEqualStrings("application/xml; charset=utf-8", xml_response.content_type);
    try std.testing.expectEqualStrings(Static.entity_tag, xml_response.headers[1].value);
}

test "safe url rejects protocol-relative links" {
    try std.testing.expectError(error.InvalidUrl, SafeUrl.init("//evil.example/x"));
    _ = try SafeUrl.init("/local/path");
}
