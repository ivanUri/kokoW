# Architecture references

This document records principles used for comparison, not copied
implementations.

| Reference | Useful principle | KokoW adaptation |
|---|---|---|
| [NestJS modules](https://docs.nestjs.com/modules) and [lifecycle events](https://docs.nestjs.com/fundamentals/lifecycle-events) | Explicit module graph, providers and startup/shutdown phases | Zig module definitions, dependency validation and typed non-owning services; no decorators or reflection |
| [Fastify plugins](https://fastify.dev/docs/latest/Guides/Plugins-Guide/) and [hooks](https://fastify.dev/docs/latest/Reference/Hooks/) | Encapsulation, scoped hooks and ordered close behavior | Compile-time route groups and deterministic middleware scopes; no mutable plugin context |
| [Axum README](https://github.com/tokio-rs/axum/blob/main/axum/README.md), [extractors](https://github.com/tokio-rs/axum/blob/main/axum/src/docs/extract.md) | Handler composition, extractors and reuse of a lower-level middleware ecosystem | Future typed contract bindings; current Zig handlers keep explicit request parsing and ownership |
| [FastAPI dependencies](https://fastapi.tiangolo.com/tutorial/dependencies/) | Dependency graph can express reusable request/application dependencies | Compile-time `T` service lookup and application-owned lifetimes; no Python runtime or generated OpenAPI claim |
| [http.zig](https://github.com/karlseguin/http.zig) | Separate server/router concerns, bounded buffers and explicit response lifetimes | KokoW keeps transport separate and currently uses `std.http.Server`; benchmark before replacing it |
| [Koko IDL](https://github.com/ivanUri/koko-idl) | Canonical IDL parser, semantic analysis and code generation | KokoW consumes generated declarations and owns only HTTP mapping metadata |
| [Koko WebSocket](https://github.com/ivanUri/koko-websocket) | Handshake, frame, connection and nonblocking transport boundaries | Future upgrade adapter; no mandatory dependency in core |

## Result of the comparison

The common architectural signal is an explicit composition graph and a clear
request lifecycle. The designs differ in their runtime model: NestJS and
FastAPI rely on runtime metadata, Fastify relies on plugin encapsulation, and
Axum delegates middleware to Tower. KokoW selects a smaller Zig-native model:
comptime route composition, static function pointers, explicit allocators and
an immutable runtime after startup.
