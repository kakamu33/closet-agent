-- Optional network optimization after006. Keeps the existing snapshot API intact.
BEGIN;
CREATE OR REPLACE FUNCTION public.closet_chat_snapshot_delta(p_versions jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE uid text:=auth.uid()::text;
BEGIN
 IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
 IF jsonb_typeof(p_versions) IS DISTINCT FROM 'object' OR octet_length(p_versions::text)>1048576 THEN RAISE EXCEPTION 'Invalid versions'; END IF;
 RETURN jsonb_build_object(
  'rows',coalesce((SELECT jsonb_agg(to_jsonb(s)||jsonb_build_object('sync_version',m.version))
    FROM public.assistant_sessions s JOIN public.closet_sync_entities m ON m.user_id=uid AND m.collection='assistant_sessions' AND m.entity_id=s.id::text
    WHERE s.user_id=uid AND NOT m.deleted AND (p_versions->>s.id::text) IS DISTINCT FROM m.version::text),'[]'::jsonb),
  'versions',coalesce((SELECT jsonb_object_agg(entity_id,version) FROM public.closet_sync_entities WHERE user_id=uid AND collection='assistant_sessions'),'{}'::jsonb),
  'deleted',coalesce((SELECT jsonb_agg(entity_id) FROM public.closet_sync_entities WHERE user_id=uid AND collection='assistant_sessions' AND deleted),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.closet_chat_snapshot_delta(jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.closet_chat_snapshot_delta(jsonb) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
