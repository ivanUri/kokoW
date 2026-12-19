# ADR-0025: Process-only deployment configuration and isolated database restore gate

## Context
Local dotenv conveniences and a positional database URL are unsuitable for
supervised production. A successful application restart does not prove that
a PostgreSQL backup can be restored and used by a new instance.

## Decision
Add explicit process-only environment loading and bounded KEY/KEY_FILE
secrets. Reject ambiguous sources, NUL/empty/oversized values and nonregular
secret files. Wipe framework-owned secret copies on release (not a promise
to erase process environment, libpq internals or OS buffers). The PostgreSQL
example accepts KOKOW_ENV=production only from process configuration, disables
dotenv in that mode, rejects password-bearing CLI arguments, and supports
an explicit migrate-only release step with automatic migrations disabled
when requested.

CI performs pg_dump to a private temporary directory, restores into a
separately created uniquely named database, then runs the actual generated
SDK against the restored native application. It checks read and write paths;
source rows and the fresh database are cleaned up. Restrict the drill to a
loopback disposable kokow_test source and never restore over it.

## Alternatives
Automatic migration at every replica startup is convenient for development
but release controllers should coordinate schema changes. Backing up a
database without a restore exercise establishes no recovery evidence.
Do not write custom secret managers or backup formats in the framework.

## Consequences
Production supervisors inject configuration and mount secrets; rotate by
starting replacement processes with newly issued credentials and draining old
ones. TLS edge termination, encrypted off-site backups, production restore
and rollback drills, persistent identity and distributed sessions remain
deployment-specific. CI recovery tests are not evidence of the user's
production database recovery.

## Migration and rollback
Development defaults are unchanged. Set KOKOW_ENV=production, a secret source,
and KOKOW_AUTO_MIGRATE=0 for explicit release migration. To roll back the
code, restore the prior compatible binary; destructive schema rollback must
be decided separately and tested on a fresh restoration.

## Status
Accepted.
