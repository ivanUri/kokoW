//! Configuration owned by the application builder.
const std = @import("std");

/// Default bound for socket I/O so a silent peer cannot hold a worker forever.
pub const default_io_timeout_ms: u64 = 10_000;

/// Default number of handlers running at once. Handlers block their thread, so
/// one waiting on a database must not stall the rest.
pub const default_max_workers: usize = 64;

/// Default number of connections a server reads and writes at the same time.
pub const default_connection_threads: usize = 128;

pub const Config = struct {
    max_routes: usize = 512,
    max_middleware: usize = 32,
    max_modules: usize = 64,
    max_services: usize = 128,
    max_headers: usize = 64,
    max_response_headers: usize = 32,
    max_body_bytes: usize = 1024 * 1024,
    max_connections: ?usize = null,
    max_workers: usize = default_max_workers,
    connection_threads: usize = default_connection_threads,
    queue_capacity: usize = 64,
    read_timeout_ms: ?u64 = default_io_timeout_ms,
    write_timeout_ms: ?u64 = default_io_timeout_ms,
    shutdown_timeout_ms: ?u64 = default_io_timeout_ms,

    pub fn validate(self: Config) !void {
        if (self.max_routes == 0) return error.InvalidRouteLimit;
        if (self.max_middleware == 0) return error.InvalidMiddlewareLimit;
        if (self.max_modules == 0) return error.InvalidModuleLimit;
        if (self.max_services == 0) return error.InvalidServiceLimit;
        if (self.max_headers == 0 or self.max_headers > 64) return error.InvalidHeaderLimit;
        if (self.max_response_headers == 0 or self.max_response_headers > 32) return error.InvalidResponseHeaderLimit;
        // The HTTP chunked reader allocates one sentinel byte to distinguish
        // an exactly-at-limit body from an oversized body. Keep that addition
        // representable before any allocation is attempted.
        if (self.max_body_bytes == 0 or self.max_body_bytes == std.math.maxInt(usize)) return error.InvalidBodyLimit;
        if (self.max_connections) |limit| if (limit == 0) return error.InvalidConnectionLimit;
        if (self.max_workers == 0) return error.InvalidWorkerLimit;
        if (self.connection_threads == 0) return error.InvalidConnectionThreadLimit;
        if (self.queue_capacity == 0) return error.InvalidQueueLimit;
        const max_ms = std.math.maxInt(u64) / std.time.ns_per_ms;
        if (self.read_timeout_ms) |timeout| if (timeout == 0 or timeout > max_ms) return error.InvalidReadTimeout;
        if (self.write_timeout_ms) |timeout| if (timeout == 0 or timeout > max_ms) return error.InvalidWriteTimeout;
        if (self.shutdown_timeout_ms) |timeout| if (timeout == 0 or timeout > max_ms) return error.InvalidShutdownTimeout;
    }
};

test "default configuration is valid" {
    const settings = Config{};
    try settings.validate();
}

test "configuration rejects unsafe or unsupported zero limits" {
    try std.testing.expectError(error.InvalidHeaderLimit, (Config{ .max_headers = 65 }).validate());
    try std.testing.expectError(error.InvalidResponseHeaderLimit, (Config{ .max_response_headers = 33 }).validate());
    try std.testing.expectError(error.InvalidConnectionLimit, (Config{ .max_connections = 0 }).validate());
    try std.testing.expectError(error.InvalidWorkerLimit, (Config{ .max_workers = 0 }).validate());
    try std.testing.expectError(error.InvalidQueueLimit, (Config{ .queue_capacity = 0 }).validate());
    try std.testing.expectError(error.InvalidBodyLimit, (Config{ .max_body_bytes = std.math.maxInt(usize) }).validate());
    try std.testing.expectError(error.InvalidReadTimeout, (Config{ .read_timeout_ms = 0 }).validate());
}
