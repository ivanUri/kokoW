# Deployment

Build the ReleaseSafe executable, then build the image from `koko-app`:

```sh
zig build -Doptimize=ReleaseSafe
docker build -t kokow-app .
```

The image runs as UID/GID `65532`, sets `KOKOW_STORAGE_PATH` to
`/var/lib/kokow-app`, and creates that directory with the correct ownership.
Compose persists it in the `kokow-storage` volume. PostgreSQL is not required
by this application runtime.

The local repository does not provide a real deployment target, backup store or
restore credentials. Native Windows evidence is recorded separately from
Linux/macOS and deployment verification.
