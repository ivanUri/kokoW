//! Middleware subsystem entry point.
//!
//! This boundary intentionally has no socket/runtime dependency. It exports the
//! canonical context and continuation implementation for future root wiring.
pub const context = @import("context.zig");
pub const chain = @import("chain.zig");
pub const logger = @import("logger.zig");

pub const Context = context.Context;
pub const Handler = chain.Handler;
pub const Middleware = chain.Middleware;
pub const Next = chain.Next;
