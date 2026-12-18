# KokoW engineering rules

Read the relevant source, tests and docs before editing. Keep the framework
native Zig and the default runtime dependency-light. Pin external build tools;
Koko IDL owns IDL semantics and code-generation primitives, KokoW owns HTTP
mapping and dispatch. Do not duplicate the IDL compiler.

Keep business logic outside the runtime. Bound untrusted input and allocation,
document ownership/lifetime rules, do not bypass protocol validation, and
prefer deterministic tests. Keep production and performance claims grounded in
real runtime evidence.

Maintain docs/PROGRESS.md after each batch: source paths, commands, test
results, gaps, and next actionable tasks. Use short coherent commits; never
promote untested code to verified. Preserve named exported module "kokow" and
manifest fingerprint.

Use TypeScript for the demo frontend and repository test/progress automation.
Keep Node and optional npm tools out of the native KokoW runtime.
