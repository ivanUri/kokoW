-- Run in the deployment database using an authorized maintenance role.
-- Repeat/schedule this bounded batch and monitor the expiry backlog.
WITH expired AS (
    SELECT owner_id, request_key
    FROM kokow_item_create_keys
    WHERE expires_at <= CURRENT_TIMESTAMP
    ORDER BY expires_at
    LIMIT 1000
    FOR UPDATE SKIP LOCKED
)
DELETE FROM kokow_item_create_keys AS receipts
USING expired
WHERE receipts.owner_id = expired.owner_id
  AND receipts.request_key = expired.request_key;
