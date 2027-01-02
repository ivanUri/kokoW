# KokoW application

```sh
kokow dev                          # run and rebuild on every change
kokow test                         # run the tests
kokow generate resource products   # add a feature at /products
kokow generate middleware logger
```

Without the CLI: `zig build run`, `zig build test`.

The server listens on <http://127.0.0.1:8080>. Change the port with
`KOKOW_PORT` (environment or `.env`) or `zig build run -- 9000`.

## Layout

| Path | Role |
| --- | --- |
| `src/main.zig` | starts the process |
| `src/app.zig` | the list of modules |
| `src/modules/<name>/module.zig` | creates the service, registers the controller, tests |
| `src/modules/<name>/controller.zig` | routes, input checks, responses |
| `src/modules/<name>/service.zig` | business logic, no HTTP |

The generated services keep data in memory. Replace them with your storage.
