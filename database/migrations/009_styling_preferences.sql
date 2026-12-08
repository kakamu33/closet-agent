-- Run after 004. Preferences share the authenticated, versioned profile protocol.
BEGIN;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS styling_preferences_json jsonb NOT NULL DEFAULT '{}'::jsonb;
CREATE OR REPLACE FUNCTION public.closet_track_profile_version()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
BEGIN
  IF TG_OP='UPDATE' AND NEW.nickname IS NOT DISTINCT FROM OLD.nickname
    AND NEW.signature IS NOT DISTINCT FROM OLD.signature
    AND NEW.avatar_object_key IS NOT DISTINCT FROM OLD.avatar_object_key
    AND NEW.styling_preferences_json IS NOT DISTINCT FROM OLD.styling_preferences_json THEN RETURN NEW; END IF;
  INSERT INTO public.closet_sync_entities(user_id,collection,entity_id,deleted)
    VALUES(NEW.user_id::text,'profile',NEW.user_id::text,false)
    ON CONFLICT(user_id,collection,entity_id) DO UPDATE SET version=closet_sync_entities.version+1,deleted=false;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.closet_track_profile_version() FROM PUBLIC,anon,authenticated;
INSERT INTO public.closet_sync_entities(user_id,collection,entity_id,deleted)
  SELECT user_id::text,'profile',user_id::text,false FROM public.user_profiles ON CONFLICT DO NOTHING;
DROP TRIGGER IF EXISTS closet_profile_version ON public.user_profiles;
CREATE TRIGGER closet_profile_version AFTER INSERT OR UPDATE ON public.user_profiles
  FOR EACH ROW EXECUTE FUNCTION public.closet_track_profile_version();
REVOKE UPDATE,DELETE ON public.user_profiles FROM PUBLIC,anon,authenticated;
REVOKE UPDATE(nickname,signature,avatar_object_key,updated_at) ON public.user_profiles FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.closet_profile_snapshot()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE uid text:=auth.uid()::text; result jsonb;
BEGIN
  IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
  SELECT jsonb_build_object('rows',coalesce(jsonb_agg(jsonb_build_object(
    'id',p.user_id::text,'nickname',p.nickname,'signature',p.signature,'avatar_path',p.avatar_object_key,'styling_preferences_json',p.styling_preferences_json,'sync_version',m.version)),'[]'::jsonb),
    'preferences_ready',true,'versions',coalesce(jsonb_object_agg(p.user_id::text,m.version),'{}'::jsonb),'deleted','[]'::jsonb)
    INTO result FROM public.user_profiles p JOIN public.closet_sync_entities m
      ON m.user_id=p.user_id::text AND m.collection='profile' AND m.entity_id=p.user_id::text
      WHERE p.user_id::text=uid;
  RETURN result;
END $$;

CREATE OR REPLACE FUNCTION public.closet_profile_apply(p_command jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE uid text:=auth.uid()::text; mutation text:=p_command->>'_mutation'; v jsonb:=p_command->'value';
  version_now bigint; expected bigint; result jsonb; avatar text; affected integer; prefs jsonb;
BEGIN
  IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
  IF p_command->>'op' IS DISTINCT FROM 'save' OR v->>'id' IS DISTINCT FROM uid OR mutation IS NULL THEN RAISE EXCEPTION 'Invalid profile command' USING ERRCODE='42501'; END IF;
  PERFORM mutation::uuid;
  PERFORM pg_advisory_xact_lock(hashtextextended('closet-sync/'||uid,0));
  SELECT r.result INTO result FROM public.closet_sync_receipts r WHERE user_id=uid AND mutation_id='profile/'||mutation;
  IF FOUND THEN RETURN result; END IF;
  expected:=(p_command->'_base'->>uid)::bigint;
  SELECT version INTO version_now FROM public.closet_sync_entities WHERE user_id=uid AND collection='profile' AND entity_id=uid;
  -- First upgrade may recover a local profile identical to the cloud. This is
  -- a no-op acknowledgement only; differing legacy values still conflict.
  IF expected=0 AND version_now IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles p
    WHERE p.user_id::text=uid AND p.nickname IS NOT DISTINCT FROM v->>'nickname'
      AND p.signature IS NOT DISTINCT FROM v->>'signature'
      AND p.avatar_object_key IS NOT DISTINCT FROM nullif(v->>'avatar_path','')
      AND (NOT(v ? 'styling_preferences_json') OR p.styling_preferences_json = CASE WHEN jsonb_typeof(v->'styling_preferences_json')='string' THEN (v->>'styling_preferences_json')::jsonb ELSE v->'styling_preferences_json' END)) THEN
    result:=jsonb_build_object('status','ok','versions',jsonb_build_object(uid,version_now));
    INSERT INTO public.closet_sync_receipts(user_id,mutation_id,result) VALUES(uid,'profile/'||mutation,result);
    RETURN result;
  END IF;
  IF expected IS NULL OR version_now IS NULL OR expected<>version_now THEN
    RETURN jsonb_build_object('status','conflict','version',coalesce(version_now,0),'deleted',false);
  END IF;
  IF length(btrim(coalesce(v->>'nickname',''))) NOT BETWEEN 1 AND 20 OR length(coalesce(v->>'signature',''))>60 THEN RAISE EXCEPTION 'Invalid profile fields'; END IF;
  prefs:=CASE WHEN NOT(v ? 'styling_preferences_json') THEN NULL
    WHEN jsonb_typeof(v->'styling_preferences_json')='string' THEN (v->>'styling_preferences_json')::jsonb
    ELSE v->'styling_preferences_json' END;
  IF prefs IS NOT NULL AND (jsonb_typeof(prefs)<>'object' OR octet_length(prefs::text)>16000) THEN RAISE EXCEPTION 'Invalid styling preferences'; END IF;
  avatar:=nullif(v->>'avatar_path','');
  IF avatar IS NOT NULL AND avatar !~ ('^storage://[^/]+/'||uid||'/[^/]+$') THEN RAISE EXCEPTION 'Avatar ownership mismatch' USING ERRCODE='42501'; END IF;
  UPDATE public.user_profiles SET nickname=btrim(v->>'nickname'),signature=coalesce(v->>'signature',''),avatar_object_key=avatar,
    styling_preferences_json=coalesce(prefs,styling_preferences_json),
    updated_at=(extract(epoch FROM clock_timestamp())*1000)::bigint WHERE user_id::text=uid;
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Missing profile'; END IF;
  SELECT version INTO version_now FROM public.closet_sync_entities WHERE user_id=uid AND collection='profile' AND entity_id=uid;
  result:=jsonb_build_object('status','ok','versions',jsonb_build_object(uid,version_now));
  INSERT INTO public.closet_sync_receipts(user_id,mutation_id,result) VALUES(uid,'profile/'||mutation,result);
  RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.closet_profile_snapshot(),public.closet_profile_apply(jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.closet_profile_snapshot(),public.closet_profile_apply(jsonb) TO authenticated;
COMMIT;
SELECT to_regprocedure('public.closet_profile_snapshot()') IS NOT NULL AS profile_read_ready,
       to_regprocedure('public.closet_profile_apply(jsonb)') IS NOT NULL AS profile_write_ready;
