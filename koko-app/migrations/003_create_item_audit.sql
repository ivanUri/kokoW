CREATE TABLE IF NOT EXISTS koko_app_item_audit (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    item_id BIGINT NOT NULL,
    actor TEXT NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('created', 'updated', 'deleted')),
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
