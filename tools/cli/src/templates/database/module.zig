//! PostgreSQL pool and schema migrations. Handlers reach the pool with
//! `ctx.service(w.database.Database).?`:
//!
//!     var rows = try db.query(ctx.allocator, .{
//!         .sql = "SELECT body FROM notes WHERE id = $1",
//!         .params = &.{.{ .integer = id }},
//!     });
//!     defer rows.deinit();
//!
//! Always pass input through `params`, never by building the SQL text.
const std = @import("std");
const w = @import("kokow");
const Postgres = @import("kokow_postgres").Postgres;

/// Applied in order at startup, each one once. Never edit a migration that has
/// been deployed: add the next version.
const migrations = [_]w.database.Migration{
    .{
        .version = 1,
        .name = "create_notes",
        .up_sql = "CREATE TABLE notes (id SERIAL PRIMARY KEY, body TEXT NOT NULL)",
        // Used by `kokow migrate down`.
        .down_sql = "DROP TABLE notes",
    },
};

const Services = struct {
    postgres: Postgres,
    database: w.database.Database,
    setup: w.DatabaseSetup,
};

/// `allocator` lives as long as the application.
pub fn register(app: *w.Application, allocator: std.mem.Allocator) !void {
    const url = if (std.c.getenv("DATABASE_URL")) |value| std.mem.span(value) else "postgresql://127.0.0.1:5432/postgres";
    const services = try allocator.create(Services);
    services.postgres = try Postgres.initWithOptions(allocator, url, .{ .connect_timeout_seconds = 5, .statement_timeout_ms = 10_000 });
    // Up to one connection per handler running at once (`max_workers`, 64), so
    // a handler using one at a time never finds the pool empty. Connections
    // open on demand; keep the total under the server's `max_connections`.
    services.database = try .init(allocator, services.postgres.driver(), 1, 64);
    services.setup = .{ .database = &services.database, .migrations = &migrations };
    try w.installDatabase(app, &services.setup);
}
