-- CloudBase PG bucket creation, supported by the official Bucket management API.
-- Run after cloudbase_sync_upgrade.sql; its owner RLS policies protect this bucket.
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('closet-private', 'closet-private', false, 20971520,
        ARRAY['image/jpeg','image/png','image/webp','image/heic','image/heif','image/gif'])
ON CONFLICT (id) DO NOTHING;

SELECT id, name, public, file_size_limit
FROM storage.buckets WHERE id = 'closet-private';
