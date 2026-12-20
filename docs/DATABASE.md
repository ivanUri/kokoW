# Database engine

KokoW now has a vendor-neutral database engine, but it intentionally does not
bundle a PostgreSQL, MySQL, SQLite or Mongo client. This keeps the native
framework dependency-light and lets each adapter own wire protocol,
authentication, dialect and driver-specific retry behavior.

The framework owns:

- bounded connection pool admission and lease lifetime;
- acquire timeout and cancellation callbacks;
- query parameter/value and result ownership contracts;
- transaction begin/commit/rollback semantics;
- ordered, idempotent migration orchestration;
- typed-service registration and Runtime start/stop lifecycle.

## Application setup

An application provides a `database.Driver`, then installs the database before
building the application:

```zig
const kokow = @import("kokow");

var database = try kokow.database.Database.init(allocator, driver, 1, 8);
defer database.deinit() catch unreachable;

var builder = try kokow.ApplicationBuilder.init(allocator, .{});
defer builder.deinit();
try database.install(&builder);

var runtime = try builder.build();
try runtime.start();
defer {
    runtime.shutdown() catch {};
    runtime.deinit() catch {};
}
```

Handlers resolve the database through the existing typed service registry:

```zig
const database = ctx.service(kokow.database.Database) orelse return error.DatabaseUnavailable;
const result = try database.queryWithOptions(.{
    .timeout_ms = 500,
    .io = ctx.io,
}, ctx.allocator, .{
    .sql = "SELECT id, name FROM users WHERE id = $1",
    .params = &.{.{ .integer = 42 }},
});
defer result.deinit();
```

Drivers should translate their native errors into the framework boundary by
returning success for handled operations and any error for failure; KokoW maps
non-allocation driver errors to stable operation errors such as
`ConnectionFailed`, `QueryFailed`, `ExecuteFailed` and transaction/migration
failures. Driver implementations must copy result data through `Result` so
network buffers can be reused after the callback returns.

## High-level setup

The stable root can compose the same database engine without exposing the
builder wiring in an ordinary application. The application owns the database,
migration slice and optional seed callback; KokoW borrows them until runtime
shutdown:

```zig
var app = try kokow.Application.init(allocator);
var database = try kokow.database.Database.init(allocator, driver, 1, 8);
defer database.deinit() catch unreachable;
var setup = kokow.DatabaseSetup{
    .database = &database,
    .migrations = migrations,
    .seed = seed,
    .migrate_on_start = true,
};
try kokow.installDatabase(&app, &setup);

var health = kokow.HealthState{};
try kokow.mountHealthProbes(&app, &health);
var runtime = try app.build();
```

The database connects first, then ordered migrations and seed run as lifecycle
hooks. A preparation failure rolls back started resources. `/live` and `/ready`
are explicit routes backed by the runtime health state; no probe endpoint is
exposed unless `mountHealthProbes` is called.

For production, run migrations as a release action and disable preparation in
the serving process:

```zig
setup.migrate_on_start = false;
```

`koko-app` exposes the corresponding command as `api migrate` (or
`KOKOW_MIGRATE_ONLY=1`). The command starts a bounded pool, applies the ordered
migrations, closes the pool and exits; the serving process can then run with
`KOKOW_AUTO_MIGRATE=0`.

Concrete drivers are intentionally a separate integration package. A driver
must implement `connect`, `close`, `execute` and `query`; transaction and
migration callbacks are required when those features are advertised.

## Pool recovery and time budgets

Pool growth reserves an empty slot, releases the lock and establishes the
connection. Existing leases remain usable; stop refuses while a lease or
connection reservation is active. A null acquire timeout is fail-fast even
when IO is supplied. Cancellation is checked before lease acquisition and
after connection establishment. A driver may opt in to `is_healthy` to
retire an unhealthy idle handle; an SQL failure is never automatically
retried. Detection may occur on the failed request, then recovery on the
next lease.

`postgres.Postgres.initWithOptions` supports optional connect, statement and
lock timeout budgets. PostgreSQL checks connection/transaction health between
leases. Synchronous libpq does not support hard request cancellation or a
guaranteed network-read deadline through these options. Use a supervisor,
server-side timeouts and explicit retry/idempotency policies as appropriate.
