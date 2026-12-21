# KokoWatch architecture

KokoWatch is a native Zig modular monolith in `koko-app`. One executable owns
HTTP, application modules, KokoB storage and lifecycle. TypeScript is limited
to generated clients and repository tooling.

```text
HTTP / Koko IDL mapping
        |
shops controller -> service -> repository -> KokoB Store
        |                                  |
Shopee URL source                  temporal revisions/history
```

`src/app.zig` is the composition root. `src/modules` owns business boundaries;
`src/infrastructure` owns KokoB, auth, logging and source adapters. KokoB is
the storage boundary for both KokoWatch observations and the reference items
CRUD, so the application has one lifecycle and one durable revision model.

The current implemented slice is shop registration/listing, product
registration/listing, and price recording/history with normalized Shopee URLs.
Variant, snapshot, discovery, scheduler, alerts and dashboard modules are not
represented as complete APIs yet.
