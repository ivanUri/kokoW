//! Optional Koko WebSocket transport adapter.
//!
//! KokoW owns socket acceptance, TLS, deadlines and application policy. The
//! dependency owns only RFC 6455 protocol state and bounded write buffering.
//! Event payloads borrow the adapter's message storage and expire on the next
//! receive call; applications must copy data they retain.
const std = @import("std");
const ws = @import("websocket");

pub const Event = ws.Event;
pub const Opcode = ws.Opcode;
pub const Peer = ws.Peer;

pub const Options = struct {
    close_timeout_ms: u64 = 1_000,

    pub fn validate(self: Options) !void {
        if (self.close_timeout_ms == 0) return error.InvalidCloseTimeout;
    }
};

/// A bounded, post-upgrade protocol driver. The caller owns the stream and
/// calls `receive`/`pending`/`written` from its serialized I/O owner.
pub const Session = struct {
    driver: ws.Nonblocking,

    pub fn init(
        peer: Peer,
        message: []u8,
        output: []u8,
        scratch: []u8,
        options: Options,
    ) !Session {
        try options.validate();
        return .{ .driver = try ws.Nonblocking.init(peer, message, output, scratch, options.close_timeout_ms) };
    }

    pub fn receive(self: *Session, input: *[]const u8, mask_key: ?[4]u8, now: u64) !?Event {
        return self.driver.receive(input, mask_key, now);
    }

    pub fn send(self: *Session, opcode: Opcode, payload: []const u8, mask_key: ?[4]u8, now: u64) !void {
        return self.driver.send(opcode, payload, mask_key, now);
    }

    pub fn pending(self: *const Session) []const u8 {
        return self.driver.pending();
    }

    pub fn written(self: *Session, count: usize) !void {
        return self.driver.written(count);
    }

    /// The serialized transport owner must call tick during idle intervals.
    pub fn enableHeartbeat(self: *Session, now_ms: u64, interval_ms: u64, timeout_ms: u64) !void {
        if (self.driver.heartbeat != null) return error.HeartbeatAlreadyEnabled;
        self.driver.heartbeat = try ws.Heartbeat.init(now_ms, interval_ms, timeout_ms);
    }

    pub fn tick(self: *Session, now: u64, nonce: [8]u8, mask_key: ?[4]u8) !void {
        return self.driver.tick(now, nonce, mask_key);
    }

    pub const OnEvent = *const fn (*anyopaque, *Session, Event, u64) anyerror!void;

    /// Drive the server side over the borrowed HTTP-upgraded reader and writer.
    /// The existing Koko WebSocket engine owns framing, masking, automatic
    /// pong/close and protocol limits. The socket owner enforces I/O budgets.
    pub fn serve(self: *Session, io: std.Io, input: *std.Io.Reader, output: *std.Io.Writer, context: *anyopaque, on_event: OnEvent) !void {
        if (self.driver.conn.peer != .client) return error.InvalidPeer;
        if (self.driver.heartbeat != null) return error.HeartbeatRequiresPolling;
        while (!self.finished()) {
            try self.flush(output);
            if (self.finished()) break;
            const available = try input.peekGreedy(1);
            var unread: []const u8 = available;
            const now: u64 = @intCast(@max(0, std.Io.Clock.awake.now(io).toMilliseconds()));
            const event = self.receive(&unread, null, now) catch |err| {
                // Protocol failures may queue a close frame. Flush it before
                // returning the terminal error to the transport owner.
                try self.flush(output);
                return err;
            };
            const consumed = available.len - unread.len;
            if (consumed == 0) return error.NoProtocolProgress;
            input.toss(consumed);
            if (event) |value| try on_event(context, self, value, now);
        }
        try self.flush(output);
    }

    fn flush(self: *Session, output: *std.Io.Writer) !void {
        const bytes = self.pending();
        if (bytes.len == 0) return;
        try output.writeAll(bytes);
        try output.flush();
        try self.written(bytes.len);
    }

    pub fn finished(self: *const Session) bool {
        return self.driver.finished();
    }
};

test "optional adapter preserves bounded event and write ownership" {
    var message: [64]u8 = undefined;
    var output: [256]u8 = undefined;
    var scratch: [256]u8 = undefined;
    // `.client` identifies the remote peer as a client, so incoming frames
    // must be masked and server replies remain unmasked.
    var session = try Session.init(.client, &message, &output, &scratch, .{});

    var wire: [64]u8 = undefined;
    const wire_len = try ws.frame.encode(&wire, .text, true, "hello", .{ 1, 2, 3, 4 });
    var input: []const u8 = wire[0..wire_len];
    const event = (try session.receive(&input, null, 1)).?;
    try @import("std").testing.expectEqual(Opcode.text, event.opcode);
    try @import("std").testing.expectEqualStrings("hello", event.payload);

    var retained: [5]u8 = undefined;
    @memcpy(&retained, event.payload);
    try @import("std").testing.expectEqualStrings("hello", &retained);

    try session.send(.text, "reply", null, 2);
    const encoded = session.pending();
    const decoded = (try ws.frame.parse(encoded, .server, 64)).?;
    try @import("std").testing.expectEqual(Opcode.text, decoded.opcode);
    try @import("std").testing.expectEqualStrings("reply", decoded.payload);
    try session.written(encoded.len);
    try @import("std").testing.expectEqual(@as(usize, 0), session.pending().len);
}

test "optional adapter rejects zero close timeout before allocation" {
    var message: [16]u8 = undefined;
    var output: [256]u8 = undefined;
    var scratch: [256]u8 = undefined;
    try @import("std").testing.expectError(error.InvalidCloseTimeout, Session.init(.client, &message, &output, &scratch, .{ .close_timeout_ms = 0 }));
}

test "poll-driven heartbeat acknowledges a matching pong and expires an unanswered ping" {
    var message: [64]u8 = undefined;
    var output: [256]u8 = undefined;
    var scratch: [256]u8 = undefined;
    var session = try Session.init(.client, &message, &output, &scratch, .{});
    try session.enableHeartbeat(100, 10, 5);
    const nonce = "12345678".*;
    try session.tick(109, nonce, null);
    try std.testing.expectEqual(@as(usize, 0), session.pending().len);
    try session.tick(110, nonce, null);
    const ping = (try ws.frame.parse(session.pending(), .server, 64)).?;
    try std.testing.expectEqual(Opcode.ping, ping.opcode);
    try std.testing.expectEqualStrings(&nonce, ping.payload);
    try session.written(session.pending().len);

    var wire: [64]u8 = undefined;
    const length = try ws.frame.encode(&wire, .pong, true, &nonce, .{ 1, 2, 3, 4 });
    var input: []const u8 = wire[0..length];
    _ = try session.receive(&input, null, 113);
    try session.tick(122, nonce, null);
    try std.testing.expectEqual(@as(usize, 0), session.pending().len);
    try session.tick(123, nonce, null);
    try session.written(session.pending().len);
    try std.testing.expectError(error.HeartbeatTimeout, session.tick(128, nonce, null));
}
