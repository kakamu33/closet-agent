-- Run after creating a PRIVATE PG storage bucket named closet-private.
-- Change the bucket literal here and CLOUDBASE_MEDIA_BUCKET together if needed.
BEGIN;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['wardrobe_items','wardrobe_tags','outfits','outfit_tags','user_profiles'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('DROP POLICY IF EXISTS closet_owner_guard ON public.%I', t);
    EXECUTE format('CREATE POLICY closet_owner_guard ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
      USING (user_id::text = auth.uid()::text) WITH CHECK (user_id::text = auth.uid()::text)', t);
    EXECUTE format('DROP POLICY IF EXISTS closet_owner_access ON public.%I', t);
    EXECUTE format('CREATE POLICY closet_owner_access ON public.%I FOR ALL TO authenticated
      USING (user_id::text = auth.uid()::text) WITH CHECK (user_id::text = auth.uid()::text)', t);
    EXECUTE format('DROP POLICY IF EXISTS closet_no_anonymous ON public.%I', t);
    EXECUTE format('CREATE POLICY closet_no_anonymous ON public.%I AS RESTRICTIVE FOR ALL TO anon
      USING (false) WITH CHECK (false)', t);
  END LOOP;
END $$;

DROP POLICY IF EXISTS closet_media_owner ON storage.objects;
CREATE POLICY closet_media_owner ON storage.objects FOR ALL TO authenticated
USING (bucket_id = 'closet-private' AND owner_id::text = auth.uid()::text
       AND split_part(name, '/', 1) = auth.uid()::text)
WITH CHECK (bucket_id = 'closet-private' AND owner_id::text = auth.uid()::text
       AND split_part(name, '/', 1) = auth.uid()::text);
-- A broad pre-existing permissive policy must not defeat private ownership.
DROP POLICY IF EXISTS closet_media_guard ON storage.objects;
CREATE POLICY closet_media_guard ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated
USING (bucket_id <> 'closet-private' OR (owner_id::text = auth.uid()::text
       AND split_part(name, '/', 1) = auth.uid()::text))
WITH CHECK (bucket_id <> 'closet-private' OR (owner_id::text = auth.uid()::text
       AND split_part(name, '/', 1) = auth.uid()::text));
DROP POLICY IF EXISTS closet_media_no_anonymous ON storage.objects;
CREATE POLICY closet_media_no_anonymous ON storage.objects AS RESTRICTIVE FOR ALL TO anon
USING (bucket_id <> 'closet-private') WITH CHECK (bucket_id <> 'closet-private');
COMMIT;
