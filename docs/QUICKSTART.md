# KokoW Quick Start

Install Git and Zig **0.17.1**. Install Node.js **22.18 or newer**
(CI uses 24) if you want the contract-first API/fullstack templates or want to
run code generation. `kokow doctor` checks both tools.

## Create and run a minimal app

Start in a directory where you keep projects. Build the CLI once. Run the CLI
from that directory, so the new app is a sibling of the framework checkout.

**Linux/macOS:**

```sh
git clone https://github.com/ivanUri/kokoW.git
(cd kokoW && zig build -Doptimize=ReleaseFast)
./kokoW/zig-out/bin/kokow new my-app
cd my-app
zig build run
```

**Windows PowerShell:**

```powershell
git clone https://github.com/ivanUri/kokoW.git
Push-Location kokoW
zig build -Doptimize=ReleaseFast
Pop-Location
.\kokoW\zig-out\bin\kokow.exe new my-app
Set-Location my-app
zig build run
```

Open <http://127.0.0.1:8080/health>. You should see `{"status":"ok"}`.
If the port is in use, run `zig build run -- 9000` and open port 9000.
The starter listens on loopback only. Run `zig build test` from the
app directory to check the starter.

## Add a route and check it

In `src/app.zig`, add this just before `return app;`:

```zig
try app.get("/ready", health.handle);
```

Stop the old server and run `zig build run` again. Open
<http://127.0.0.1:8080/ready> and run `zig build test`. To use the CLI
watcher, put the CLI's bin directory on PATH and run `kokow dev`.

## Choose a project template

- **minimal:** handwritten health route. Starts without Node.js.
- **api:** health route generated from IDL, plus handwritten GET/JSON POST examples.
- **fullstack:** IDL-backed API and a TypeScript SDK example; not a bundled UI.

Replace `kokow new my-app` with `kokow new my-app --template api` or
`--template fullstack` to choose a different template. The CLI fetches the
latest framework by default and records that revision in `build.zig.zon`. To
update a project later, run `zig fetch --save=kokow
git+https://github.com/ivanUri/kokoW` inside it. Use `--framework-path ./kokoW`
(from the parent directory) to develop against your checkout.

```text
my-app/
├── build.zig / build.zig.zon
├── src/
│   ├── main.zig         # startup
│   ├── app.zig          # route registration and application composition
│   ├── config.zig       # local settings
│   ├── routes/          # HTTP handlers
│   └── tests/           # request/response tests
├── contracts/          # IDL and HTTP mapping inputs
├── generated/          # exports after generation; fullstack ships its starter SDK
└── frontend/           # fullstack only: TypeScript SDK example
```

In a contract-first app, edit IDL signatures in `contracts/*.idl` and
HTTP-only metadata in `contracts/*.http.json`. Run `zig build generate` or
`kokow generate` to export Zig bindings, OpenAPI and the TypeScript SDK.
The compiler is a build-time dependency, not part of the native runtime.

See the [CLI reference](CLI.md) for command details.
