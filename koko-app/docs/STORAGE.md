# Storage

Set `KOKOW_STORAGE_PATH` to the directory owned by KokoB. The default is
`data/kokowatch`. KokoB is opened during application startup and closed during
graceful shutdown. Its namespace is `kokowatch`; repository keys are bounded
single components such as `shop-123` and `price-456`.

KokoB revision payloads contain the serialized record while metadata contains
queryable source and identity information. A head read returns the latest
revision and history remains available through the client boundary. The client
uses KokoB's own allocator for returned pages and revisions; request allocators
own only response copies.

Production still needs an environment-specific backup/restore drill, retention
policy and filesystem durability decision. Those are not claimed by the local
build.
