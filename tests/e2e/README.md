# End-to-end tests

Run `node scripts/smoke.ts` for the native demo and
`node scripts/cli-smoke.ts --local-only` for generated starters and the
dev watcher. Run `node koko-app/sdk-smoke.ts` against a dedicated PostgreSQL
test database as described in the application README. The PostgreSQL example
has separate SDK, restore and optional browser smoke suites.
