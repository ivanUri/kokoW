-- Run in the deployment database with the restricted maintenance role.
-- Schedule/repeat this bounded batch and monitor the expiry backlog.
BEGIN;
SET LOCAL lock_timeout = '2s';
WITH expired AS (
    SELECT owner_id, request_key
    FROM public.kokow_item_create_keys
    WHERE expires_at <= CURRENT_TIMESTAMP
    ORDER BY expires_at
    LIMIT 1000
)
DELETE FROM public.kokow_item_create_keys AS receipts
USING expired
WHERE receipts.owner_id = expired.owner_id
  AND receipts.request_key = expired.request_key
  AND receipts.expires_at <= CURRENT_TIMESTAMP;
COMMIT;
