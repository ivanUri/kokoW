# Framework adapter support

| Adapter | Status | Reason |
|---|---|---|
| `kokow` | IMPLEMENTED | Native Zig benchmark server and correctness contract in this repository |
| `jetzig` | NOT_SUPPORTED | No pinned official checkout/configuration is part of this repository |
| `tokamak` | NOT_SUPPORTED | No pinned official checkout/configuration is part of this repository |
| `httpz` | NOT_SUPPORTED | No pinned official checkout/configuration is part of this repository |
| `zzz` | NOT_SUPPORTED | No pinned official checkout/configuration is part of this repository |
| `zap` | NOT_SUPPORTED | Archive/version compatibility and official configuration are not verified |
| `zinc` | NOT_SUPPORTED | No pinned official checkout/configuration is part of this repository |

The runner accepts these names so a matrix can report an explicit status, but it
does not build or fabricate observations for them. Adding an adapter requires a
pinned commit, compiler/dependency lock, official recommended configuration,
equivalent routes and response validators, and an actual build/run result.
