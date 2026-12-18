# Frontend integration package

This framework-agnostic package contains only a typed JSON transport. It is
usable from React, Vue, Svelte, a browser module, or a test double and never
enters the native KokoW runtime.

```ts
import { JsonClient } from "@kokow/frontend-integration";

const api = new JsonClient({ baseUrl: "http://127.0.0.1:8080" });
const health = await api.request<{ status: string }>("/health");
```

Generated clients remain the source of operation and schema types; this
package supplies only transport, URL and typed error behavior.
