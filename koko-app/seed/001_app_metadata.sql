INSERT INTO kokow_app_metadata (key, value)
VALUES ('schema_owner', 'koko-app')
ON CONFLICT (key) DO NOTHING;
