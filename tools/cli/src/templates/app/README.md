# KokoW application

```sh
kokow dev                          # run and rebuild on every change
kokow test                         # run the tests
kokow generate resource products   # add a feature at /products
kokow generate middleware logger
kokow generate database            # PostgreSQL pool and migrations
kokow migrate                      # apply pending migrations
kokow migrate down 0               # undo back to a version
```

Without the CLI: `zig build run`, `zig build test`.

The server listens on <http://127.0.0.1:8080>. Change the port with
`KOKOW_PORT` (environment or `.env`) or `zig build run -- 9000`.

Try the API at <http://127.0.0.1:8080/docs>. The document behind it is generated
from the routes at <http://127.0.0.1:8080/openapi.json>. Neither asks for
authentication; remove them in `src/app.zig` where that matters.

## Typed input and errors

- `ctx.body(T)` parses JSON and checks `T.rules`; `ctx.paramAs` and
  `ctx.queryAs` convert route and query values. Bad input is a 400.
- Returning `error.NotFound`, `error.Unauthorized`, `error.Conflict` and
  similar gives the matching status as JSON. Other errors are logged and
  answered with 500.

## Layout

| Path | Role |
| --- | --- |
| `src/main.zig` | starts the process |
| `src/app.zig` | the list of modules |
| `src/modules/<name>/module.zig` | creates the service, registers the controller, tests |
| `src/modules/<name>/controller.zig` | routes, input checks, responses |
| `src/modules/<name>/service.zig` | business logic, no HTTP |

The generated services keep data in memory. Replace them with your storage.

## PostgreSQL

After `kokow generate database`, set `DATABASE_URL`. The build needs libpq:
install `libpq-dev` on Linux, or set `POSTGRES_PREFIX` to the PostgreSQL
directory on Windows and macOS. On Windows its `bin` must also be on `PATH`.
Migrations in `src/modules/database/module.zig` run when the server starts.
