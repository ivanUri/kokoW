# ADR 0032: Separate release roles and operational probes

Schema ownership is broader than runtime access. The PostgreSQL example
ships explicit grants for a runtime role and a receipt-maintenance role.
A schema owner runs migrations before startup; the runtime has only its
tables and insert sequence, and the expiry job does not need item data
or receipt bodies. Admin/role provisioning remains outside the application.

The example mounts the existing runtime liveness state at loopback
`/live`. The probe needs no database once the process is serving.
`/health` remains database/schema readiness. Conflating them would
restart replicas whenever a database or migration was temporarily not
ready. The sample public proxy still only exposes readiness.

The probes do not change the generated product API contract or database
shape. Rollback to the preceding compatible binary loses `/live`; use
the previous probe configuration if the supervisor depends on it.
