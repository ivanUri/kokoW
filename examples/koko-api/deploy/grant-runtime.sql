-- Run as the migration/schema owner after migration, never as the API.
-- Supply existing role names via -v runtime_role=... -v maintenance_role=...
-- Both roles require CONNECT on the selected database separately.
\set ON_ERROR_STOP on
BEGIN;
GRANT USAGE ON SCHEMA public TO :"runtime_role", :"maintenance_role";
GRANT SELECT, INSERT, UPDATE, DELETE ON public.kokow_items, public.kokow_item_create_keys TO :"runtime_role";
GRANT USAGE ON SEQUENCE public.kokow_items_id_seq TO :"runtime_role";
GRANT SELECT (owner_id, request_key, expires_at), DELETE ON public.kokow_item_create_keys TO :"maintenance_role";
COMMIT;
