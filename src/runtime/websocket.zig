//! Optional Koko WebSocket transport adapter.
//!
//! KokoW owns socket acceptance, TLS, deadlines and application policy. The
//! dependency owns only RFC 6455 protocol state and bounded write buffering.
//! Event payloads borrow the adapter's message storage and expire on the next
//! receive call; applications must copy data they retain.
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

    pub fn tick(self: *Session, now: u64, nonce: [8]u8, mask_key: ?[4]u8) !void {
        return self.driver.tick(now, nonce, mask_key);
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
