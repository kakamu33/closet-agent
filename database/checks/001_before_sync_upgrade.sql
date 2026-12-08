-- Read-only deployment inspection. No business rows, tokens, or keys are read.
SELECT 'tables' AS section, coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) AS result
FROM (
  SELECT table_schema, table_name
  FROM information_schema.tables
  WHERE (table_schema = 'public' AND table_name IN
    ('user_profiles','wardrobe_items','wardrobe_tags','outfits','outfit_tags',
     'closet_sync_entities','closet_sync_receipts'))
    OR (table_schema = 'auth' AND table_name = 'users')
    OR (table_schema = 'storage' AND table_name IN ('objects','buckets'))
  ORDER BY table_schema, table_name
) t
UNION ALL
SELECT 'columns', coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
FROM (
  SELECT table_schema, table_name, column_name, data_type, udt_name, is_nullable, column_default
  FROM information_schema.columns
  WHERE (table_schema = 'public' AND table_name IN
    ('user_profiles','wardrobe_items','wardrobe_tags','outfits','outfit_tags'))
    OR (table_schema = 'auth' AND table_name = 'users' AND column_name = 'id')
    OR (table_schema = 'storage' AND table_name = 'objects' AND column_name IN
      ('bucket_id','owner_id','name'))
  ORDER BY table_schema, table_name, ordinal_position
) t
UNION ALL
SELECT 'functions', coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
FROM (
  SELECT n.nspname AS schema_name, p.proname AS function_name,
    pg_get_function_identity_arguments(p.oid) AS arguments
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE (n.nspname = 'auth' AND p.proname = 'uid')
    OR (n.nspname = 'public' AND p.proname IN
      ('reorder_closet_tags','closet_clean_deleted_references','closet_account_active',
       'closet_track_version','closet_sync_snapshot','closet_sync_apply'))
  ORDER BY n.nspname, p.proname
) t
UNION ALL
SELECT 'roles', coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
FROM (SELECT rolname FROM pg_roles WHERE rolname IN ('authenticated','anon') ORDER BY rolname) t
UNION ALL
SELECT 'policies', coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
FROM (
  SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
  FROM pg_policies WHERE (schemaname = 'public' AND tablename IN
    ('user_profiles','wardrobe_items','wardrobe_tags','outfits','outfit_tags'))
    OR (schemaname = 'storage' AND tablename = 'objects')
  ORDER BY schemaname, tablename, policyname
) t;
