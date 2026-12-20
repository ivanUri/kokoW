# Security boundary

The shop routes use the application bearer middleware. URL parsing rejects
unsupported hosts before persistence. KokoB storage paths are configured, not
derived from request input, and logical keys are restricted to bounded
single-component identifiers.

Before production collection, add source-specific authorization, rate limits,
audit events, secret rotation and an explicit data-retention policy. Do not
deploy live Shopee collection without permission and a compliant source path.
