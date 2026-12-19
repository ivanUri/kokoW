# ADR-0035: In-memory TestClient

Status: Accepted

## Context

Framework consumers had to assemble raw HTTP/1 readers and writers for every
integration test. That verifies the transport adapter, but it is verbose and
does not provide the simple request/response workflow expected from FastAPI or
NestJS testing tools.

## Decision

Add `testing.TestClient` and expose it as `kokow.TestClient`. It sends bounded
in-memory HTTP/1 requests through the existing `runtime.server.handleOne`
dispatcher, parses the real wire response, and returns an owned `TestResponse`.
The client does not open sockets, create a second router, or bypass runtime
validation.

## Alternatives

- Test handlers directly: rejected because it misses HTTP parsing/framing.
- Start a TCP listener for every test: rejected because it adds nondeterminism
  and platform resource cost.
- Add a second request dispatcher for tests: rejected because it would diverge
  from production runtime behavior.

## Consequences

Integration tests can use `get`/`post` and inspect status, headers and body
while preserving the production HTTP boundary. Response raw bytes and parsed
headers have one explicit owner and release path.

## Migration / rollback

Existing test APIs remain unchanged. Consumers can adopt `TestClient`
incrementally; rollback removes only the testing helper and its exports.
