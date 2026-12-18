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
