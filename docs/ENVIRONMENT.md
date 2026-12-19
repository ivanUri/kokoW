# Environment configuration

KokoW exposes a small dependency-free dotenv loader at
`w.env.Environment`. It is intended for local development and application
startup configuration; it does not mutate the process environment.

```zig
var environment = try w.env.Environment.loadDefault(
    init.gpa,
    init.io,
    init.minimal.environ,
);
defer environment.deinit();

const database_url = try environment.require("DATABASE_URL");
```

The loader reads `.env` from the current working directory when the file is
present. Process environment variables are loaded first, so deployment or
shell-provided values always win over `.env`. It supports blank lines,
comments, `export KEY=value`, unquoted values and matching single/double
quotes. Files are bounded to 64 KiB and malformed assignments fail startup.

Applications should commit `.env.example`, keep `.env` ignored, and provide
secret rotation/redaction through their deployment system. The loader does not
implement secret storage, encryption or rotation.

## Production and mounted secrets

`Environment.loadProcess` loads only process variables. The PostgreSQL
example uses it when KOKOW_ENV=production is injected by the supervisor.
`Environment.secret(allocator, io, key, max_bytes)` returns an owned Secret
from KEY or KEY_FILE, rejects both being present, bounds the value, strips
one file-ending newline, and rejects NUL/empty values. Call Secret.deinit
to wipe its copy. The file path must be deployment-controlled, never request
input. Keep the dotenv loader for development only; see [deployment](DEPLOYMENT.md).
