CREATE INDEX IF NOT EXISTS koko_app_item_audit_retention
    ON koko_app_item_audit (occurred_at, id);
