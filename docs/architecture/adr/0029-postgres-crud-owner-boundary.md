# ADR 0029: Bind PostgreSQL CRUD to the authenticated owner

The sample previously exposed unscoped routes on the native listener even
though the production proxy hid them. Use the framework's existing bearer
middleware with provisioned high-entropy tokens and explicit expiration.
The service owner loads a bounded secret file, and handler SQL takes the
principal from authenticated request context, never from a supplied owner
field or forwarded header. The framework does not own product identities
or add a new authentication dependency.

This works without shipping a login or an identity server. Deployments
needing public signup, federation, or dynamic account management must
supply their own identity provider and authorization policy. This example's
credentials are operator-provisioned, not user passwords.

Migration 3 adds nullable ownership and migration 4 indexes it. Existing
unowned data is retained but invisible until deliberately mapped to a
verified owner; do not assign all rows to one account as a migration trick.
Rollback to a binary preceding this authorization boundary is not safe on
a public edge. Keep routes private if needing that rollback.
