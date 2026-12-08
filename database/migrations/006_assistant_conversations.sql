-- Additive: run after 003. Conversation text and IDs only; no image duplication.
BEGIN;
CREATE TABLE IF NOT EXISTS public.assistant_sessions (
  id uuid PRIMARY KEY,user_id text NOT NULL,title text NOT NULL,
  content_json jsonb NOT NULL DEFAULT '{"turns":[]}'::jsonb,
  created_at bigint NOT NULL,updated_at bigint NOT NULL
);
CREATE INDEX IF NOT EXISTS assistant_sessions_owner_updated ON public.assistant_sessions(user_id,updated_at DESC);
ALTER TABLE public.assistant_sessions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS assistant_sessions_owner ON public.assistant_sessions;
CREATE POLICY assistant_sessions_owner ON public.assistant_sessions FOR SELECT TO authenticated
  USING(user_id=auth.uid()::text AND public.closet_account_active());
REVOKE ALL ON public.assistant_sessions FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.assistant_sessions TO authenticated;
DROP TRIGGER IF EXISTS closet_track_version ON public.assistant_sessions;
CREATE TRIGGER closet_track_version AFTER INSERT OR UPDATE OR DELETE ON public.assistant_sessions
  FOR EACH ROW EXECUTE FUNCTION public.closet_track_version();
CREATE OR REPLACE FUNCTION public.closet_chat_snapshot()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE uid text:=auth.uid()::text; result jsonb;
BEGIN
  IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
  SELECT jsonb_build_object(
    'rows',coalesce((SELECT jsonb_agg(to_jsonb(s)||jsonb_build_object('sync_version',m.version))
      FROM public.assistant_sessions s JOIN public.closet_sync_entities m ON m.user_id=uid AND m.collection='assistant_sessions' AND m.entity_id=s.id::text
      WHERE s.user_id=uid AND NOT m.deleted),'[]'::jsonb),
    'versions',coalesce((SELECT jsonb_object_agg(entity_id,version) FROM public.closet_sync_entities WHERE user_id=uid AND collection='assistant_sessions'),'{}'::jsonb),
    'deleted',coalesce((SELECT jsonb_agg(entity_id) FROM public.closet_sync_entities WHERE user_id=uid AND collection='assistant_sessions' AND deleted),'[]'::jsonb)) INTO result;
  RETURN result;
END $$;
CREATE OR REPLACE FUNCTION public.closet_chat_apply(p_command jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE uid text:=auth.uid()::text; op text:=p_command->>'op'; mutation text:=p_command->>'_mutation';
  v jsonb:=p_command->'value'; content jsonb; eid uuid; expected bigint; current_version bigint; gone boolean;
  existing_owner text; result jsonb; versions jsonb;
BEGIN
  IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
  IF op IS NULL OR op NOT IN ('save','delete') OR mutation IS NULL OR length(mutation)>100 THEN RAISE EXCEPTION 'Invalid chat mutation'; END IF;
  eid:=(CASE WHEN op='delete' THEN p_command->>'id' ELSE v->>'id' END)::uuid;
  IF eid IS NULL THEN RAISE EXCEPTION 'Missing conversation id'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('closet-sync/'||uid,0));
  SELECT r.result INTO result FROM public.closet_sync_receipts r WHERE r.user_id=uid AND r.mutation_id=mutation;
  IF FOUND THEN RETURN result; END IF;
  SELECT user_id INTO existing_owner FROM public.assistant_sessions WHERE id=eid;
  IF FOUND AND existing_owner<>uid THEN RAISE EXCEPTION 'Conversation ownership mismatch' USING ERRCODE='42501'; END IF;
  expected:=coalesce((p_command->'_base'->>eid::text)::bigint,0);
  SELECT version,deleted INTO current_version,gone FROM public.closet_sync_entities WHERE user_id=uid AND collection='assistant_sessions' AND entity_id=eid::text;
  IF FOUND THEN
    IF NOT(op='delete' AND gone) AND (gone OR current_version<>expected) THEN
      RETURN jsonb_build_object('status','conflict','deleted',gone,'version',current_version);
    END IF;
  ELSIF expected<>0 THEN RETURN jsonb_build_object('status','conflict','deleted',false,'version',0);
  END IF;
  IF op='delete' THEN
    DELETE FROM public.assistant_sessions WHERE id=eid AND user_id=uid;
    INSERT INTO public.closet_sync_entities(user_id,collection,entity_id,deleted) VALUES(uid,'assistant_sessions',eid::text,true) ON CONFLICT DO NOTHING;
  ELSE
    content:=CASE WHEN jsonb_typeof(v->'content_json')='string' THEN (v->>'content_json')::jsonb ELSE v->'content_json' END;
    IF content IS NULL OR jsonb_typeof(content) IS DISTINCT FROM 'object' OR jsonb_typeof(content->'turns') IS DISTINCT FROM 'array' OR jsonb_array_length(content->'turns')>400 OR octet_length(content::text)>1048576 THEN RAISE EXCEPTION 'Invalid or oversized conversation'; END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(content->'turns') t WHERE coalesce(t->>'role','') NOT IN ('user','assistant') OR jsonb_typeof(t->'text') IS DISTINCT FROM 'string') THEN RAISE EXCEPTION 'Invalid message role'; END IF;
    IF length(btrim(coalesce(v->>'title',''))) NOT BETWEEN 1 AND 120 THEN RAISE EXCEPTION 'Invalid conversation title'; END IF;
    INSERT INTO public.assistant_sessions(id,user_id,title,content_json,created_at,updated_at)
      VALUES(eid,uid,v->>'title',content,(v->>'created_at')::bigint,(v->>'updated_at')::bigint)
      ON CONFLICT(id) DO UPDATE SET title=EXCLUDED.title,content_json=EXCLUDED.content_json,updated_at=EXCLUDED.updated_at;
  END IF;
  SELECT jsonb_build_object(eid::text,version) INTO versions FROM public.closet_sync_entities WHERE user_id=uid AND collection='assistant_sessions' AND entity_id=eid::text;
  result:=jsonb_build_object('status','ok','versions',versions);
  INSERT INTO public.closet_sync_receipts(user_id,mutation_id,result) VALUES(uid,mutation,result);
  RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.closet_chat_snapshot(),public.closet_chat_apply(jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.closet_chat_snapshot(),public.closet_chat_apply(jsonb) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
