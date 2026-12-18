# KokoW fullstack application

Run `kokow build` and `kokow test` to compile and exercise the health route generated from `contracts/health.idl` and its HTTP mapping. Run `kokow generate` to export the IDL-derived contract, adapter, OpenAPI and TypeScript SDK in `generated/`. Node is a build-time tool, not a native runtime dependency.

The frontend imports the generated TypeScript client; run generate before importing it.
