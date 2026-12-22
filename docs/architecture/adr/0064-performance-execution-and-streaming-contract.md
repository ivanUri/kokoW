# ADR-0064: Use one executable adapter pipeline and make streaming observable

## Status

Accepted

## Context

The Performance Lab had adapter manifests, but the measurement path still
treated KokoW as a special executable. Other source packs could be compiled or
described without proving that the same build, lifecycle, validation, load and
evidence path worked. The workload contract also allowed a buffered body to be
labelled as streaming, and fixed fixture strings could hide hardcoded routing,
Unicode or echo implementations.

## Decision

Every runnable adapter declares an execution contract containing its working
directory, structured build command, binary path, runtime arguments, readiness
probe, worker/resource limits and cleanup policy. The runner resolves and
fingerprints the built binary, starts it only with argument arrays, validates
the common request/response contract, measures it with the common load
generator and writes the same immutable evidence artifacts. The port is an
explicit `{port}` runtime argument; no adapter receives an implicit hidden
argument or shell command.

The runtime worker pool requeues an eligible keep-alive connection after one
request instead of pinning that connection to one worker through an idle read.
The pool owns the requeued task and releases the connection exactly once when
the connection closes, is rejected or shutdown cancels it. This preserves
serial HTTP/1 request semantics while preventing idle keep-alive starvation.

Workload contract version 4 uses request-derived variants for parameters,
wildcards, query values, dynamic models and request bodies. Echo validates body
size plus SHA-256. Streaming requires chunked transfer, a minimum observed
chunk count and first-byte evidence. KokoW's template streaming implementation
renders through an allocator-owned bounded chunk buffer and flushes each chunk
to the caller-owned writer; it remains a runtime rendering primitive and does
not own dispatch or benchmark policy.

Unsupported template or streaming capabilities remain explicit in the adapter
manifest. A source pack, cross-target compile or buffered response does not
produce a comparable performance observation.

## Alternatives

- Keep a KokoW-only runner branch: rejected because it cannot validate adapter
  lifecycle or evidence equivalence.
- Pass the port implicitly as the first process argument: rejected because it
  hides an adapter-specific ABI in the process supervisor.
- Treat a complete buffered body as streaming: rejected because it fabricates
  incremental-delivery evidence.
- Compare one fixed fixture input: rejected because hardcoded handlers can pass
  without implementing request-dependent semantics.

## Consequences

The harness and adapter packs carry more explicit metadata, and old v3 runs
cannot be compared as if they used the v4 semantics. A third-party adapter may
be built and contract-tested without being ranked if its unsupported workload
set is not equivalent. Streaming responses have a small bounded buffering
overhead in the runtime template helper, while ownership and cleanup remain
explicit at the response boundary. Connection-churn failures that report
client connect timeouts remain visible as OS/load-generator evidence; they are
not relabelled as server success.

## Migration / rollback

The old result directories remain immutable historical evidence. New runs use
contract v4 and the generic executable pipeline. Rolling back the adapter
selection code must not remove the manifests, v4 contract, regression tests or
the recorded distinction between verified, blocked and unsupported adapters.
