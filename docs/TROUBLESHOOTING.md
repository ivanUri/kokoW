# Troubleshooting

Start with `kokow doctor`. It checks the project files, Zig and Node versions
and the default port.

## `cannot listen on 127.0.0.1:8080`

Another process uses the port, or the system reserves it. Run with a different
one: `zig build run -- 9000`. On Windows, list reserved ranges with:

```powershell
netsh interface ipv4 show excludedportrange protocol=tcp
```

## The response is `500 Internal server error`

Read the server output. The line `handler failed with error.X: GET /path` names
the error your handler returned.

## Requests are cut off after 10 seconds

The whole request must arrive within the read timeout. Raise
`read_timeout_ms` if you accept slow or large uploads.

## Connections are reset under load

More connections are open than the connection threads and queue can hold. See
the limits table in the [guide](GUIDE.md#limits-to-know).

## `--framework-path must be on the same drive`

Zig path dependencies cannot cross Windows drives. Create the project on the
drive that holds the KokoW checkout, or omit `--framework-path`.

## Code generation fails with a Node error

The generators are TypeScript files run directly by Node, which needs 22.18 or
newer. Check `node --version`.
