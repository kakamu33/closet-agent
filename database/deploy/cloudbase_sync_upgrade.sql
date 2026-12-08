-- CloudBase upgrade: apply as administrator, after backup, using the current client.
-- One transaction: on SQL error, execute ROLLBACK; before retrying.
-- Creates sync metadata/functions/policies; does not delete business rows.
-- Revokes legacy direct business writes. Close old app/browser versions first.
-- Media policies reserve closet-private; this does not create a storage bucket.
BEGIN;
-- Source: 001_sync_integrity.sql
-- Apply to the existing CloudBase PostgreSQL schema before deploying the client.
-- This migration deliberately does not invent/recreate the existing business tables.

-- Every reorder is atomic. Row ownership is enforced even if an old RLS policy
-- was accidentally too broad. Concurrent reorder operations for one user serialize.
CREATE OR REPLACE FUNCTION public.reorder_closet_tags(p_table text, p_changes jsonb)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
DECLARE
  uid text := auth.uid()::text;
  requested integer;
  found_count integer;
  base_order bigint;
BEGIN
  IF uid IS NULL OR p_table NOT IN ('wardrobe_tags', 'outfit_tags') THEN
    RAISE EXCEPTION 'Invalid reorder request' USING ERRCODE = '42501';
  END IF;
  IF jsonb_typeof(p_changes) <> 'array' THEN RAISE EXCEPTION 'Expected array'; END IF;
  requested := jsonb_array_length(p_changes);
  IF requested < 1 OR requested > 200 THEN RAISE EXCEPTION 'Invalid tag count'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_changes) AS x(id uuid, sort_order integer)
             WHERE x.id IS NULL OR x.sort_order IS NULL OR x.sort_order < 0) OR
     (SELECT count(DISTINCT id) FROM jsonb_to_recordset(p_changes) AS x(id uuid)) <> requested OR
     (SELECT count(DISTINCT sort_order) FROM jsonb_to_recordset(p_changes) AS x(sort_order integer)) <> requested THEN
    RAISE EXCEPTION 'Invalid tag positions';
  END IF;
  PERFORM 1 FROM public.user_profiles WHERE user_id::text = uid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Missing profile'; END IF;
  EXECUTE format('SELECT count(*) FROM public.%I t JOIN jsonb_to_recordset($1) AS x(id uuid) ON t.id=x.id WHERE t.user_id::text=$2', p_table)
    INTO found_count USING p_changes, uid;
  IF found_count <> requested THEN RAISE EXCEPTION 'Tag ownership mismatch' USING ERRCODE = '42501'; END IF;
  EXECUTE format('SELECT coalesce(max(sort_order),0)::bigint + 1 FROM public.%I WHERE user_id::text=$1', p_table)
    INTO base_order USING uid;
  IF base_order + requested > 2147483647 THEN RAISE EXCEPTION 'Tag order overflow'; END IF;
  EXECUTE format('UPDATE public.%I t SET sort_order=($3+x.position)::integer FROM
    (SELECT id, row_number() OVER (ORDER BY id) AS position FROM jsonb_to_recordset($1) AS v(id uuid)) x
    WHERE t.id=x.id AND t.user_id::text=$2', p_table) USING p_changes, uid, base_order;
  EXECUTE format('UPDATE public.%I t SET sort_order=x.sort_order FROM
    jsonb_to_recordset($1) AS x(id uuid, sort_order integer)
    WHERE t.id=x.id AND t.user_id::text=$2', p_table) USING p_changes, uid;
END $$;
REVOKE ALL ON FUNCTION public.reorder_closet_tags(text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reorder_closet_tags(text,jsonb) TO authenticated;

-- JSON fields in this project include both JSONB arrays and serialized TEXT.
-- jsonb_populate_record converts back to the column's actual deployed type.
CREATE OR REPLACE FUNCTION public.closet_clean_deleted_references()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_TABLE_NAME = 'wardrobe_tags' THEN
    UPDATE public.wardrobe_items w SET tag_ids_json =
      (jsonb_populate_record(NULL::public.wardrobe_items, jsonb_build_object('tag_ids_json',
        (SELECT coalesce(jsonb_agg(v), '[]'::jsonb)
         FROM jsonb_array_elements(coalesce(w.tag_ids_json::jsonb, '[]'::jsonb)) v
         WHERE v #>> '{}' <> OLD.id::text)))).tag_ids_json
      WHERE w.user_id = OLD.user_id AND w.tag_ids_json::jsonb ? OLD.id::text;
  ELSIF TG_TABLE_NAME = 'outfit_tags' THEN
    UPDATE public.outfits o SET tags_json =
      (jsonb_populate_record(NULL::public.outfits, jsonb_build_object('tags_json',
        (SELECT coalesce(jsonb_agg(v), '[]'::jsonb)
         FROM jsonb_array_elements(coalesce(o.tags_json::jsonb, '[]'::jsonb)) v
         WHERE v #>> '{}' <> OLD.id::text)))).tags_json
      WHERE o.user_id = OLD.user_id AND o.tags_json::jsonb ? OLD.id::text;
  ELSIF TG_TABLE_NAME = 'wardrobe_items' THEN
    UPDATE public.outfits o SET entries_json =
      (jsonb_populate_record(NULL::public.outfits, jsonb_build_object('entries_json',
        (SELECT coalesce(jsonb_agg(CASE WHEN v->>'item_id' = OLD.id::text
            THEN jsonb_set(v, '{item_id}', 'null'::jsonb) ELSE v END), '[]'::jsonb)
         FROM jsonb_array_elements(coalesce(o.entries_json::jsonb, '[]'::jsonb)) v)))).entries_json
      WHERE o.user_id = OLD.user_id AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(coalesce(o.entries_json::jsonb, '[]'::jsonb)) v
        WHERE v->>'item_id' = OLD.id::text);
  END IF;
  RETURN OLD;
END $$;

DROP TRIGGER IF EXISTS closet_cleanup_reference ON public.wardrobe_items;
CREATE TRIGGER closet_cleanup_reference AFTER DELETE ON public.wardrobe_items
FOR EACH ROW EXECUTE FUNCTION public.closet_clean_deleted_references();
DROP TRIGGER IF EXISTS closet_cleanup_reference ON public.wardrobe_tags;
CREATE TRIGGER closet_cleanup_reference AFTER DELETE ON public.wardrobe_tags
FOR EACH ROW EXECUTE FUNCTION public.closet_clean_deleted_references();
DROP TRIGGER IF EXISTS closet_cleanup_reference ON public.outfit_tags;
CREATE TRIGGER closet_cleanup_reference AFTER DELETE ON public.outfit_tags
FOR EACH ROW EXECUTE FUNCTION public.closet_clean_deleted_references();

-- Source: 002_owner_policies.sql
-- Run after creating a PRIVATE PG storage bucket named closet-private.
-- Change the bucket literal here and CLOUDBASE_MEDIA_BUCKET together if needed.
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

-- Source: 003_versioned_sync.sql
-- Deploy after 001 and 002, BEFORE the new client. Back up the existing schema.
-- No business rows are dropped. Old direct-write clients must be retired.
-- A signed but not-yet-expired JWT must not revive a deleted Auth account.
CREATE OR REPLACE FUNCTION public.closet_account_active()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS(SELECT 1 FROM auth.users WHERE id::text=auth.uid()::text)
$$;
REVOKE ALL ON FUNCTION public.closet_account_active() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.closet_account_active() TO authenticated;
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['wardrobe_items','outfits','wardrobe_tags','outfit_tags','user_profiles'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS closet_active_account ON public.%I',t);
    EXECUTE format('CREATE POLICY closet_active_account ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
      USING (public.closet_account_active()) WITH CHECK (public.closet_account_active())',t);
  END LOOP;
END $$;
DROP POLICY IF EXISTS closet_active_account ON storage.objects;
CREATE POLICY closet_active_account ON storage.objects AS RESTRICTIVE FOR ALL TO authenticated
  USING (bucket_id <> 'closet-private' OR public.closet_account_active())
  WITH CHECK (bucket_id <> 'closet-private' OR public.closet_account_active());
CREATE TABLE IF NOT EXISTS public.closet_sync_entities (
  user_id text NOT NULL, collection text NOT NULL, entity_id text NOT NULL,
  version bigint NOT NULL DEFAULT 1 CHECK (version > 0), deleted boolean NOT NULL DEFAULT false,
  PRIMARY KEY(user_id,collection,entity_id)
);
CREATE TABLE IF NOT EXISTS public.closet_sync_receipts (
  user_id text NOT NULL, mutation_id text NOT NULL, result jsonb NOT NULL,
  PRIMARY KEY(user_id,mutation_id)
);
ALTER TABLE public.closet_sync_entities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.closet_sync_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.closet_sync_entities, public.closet_sync_receipts FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.closet_track_version()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE r jsonb; c text;
BEGIN
  r := CASE WHEN TG_OP='DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END;
  c := CASE TG_TABLE_NAME WHEN 'wardrobe_items' THEN 'items' ELSE TG_TABLE_NAME END;
  INSERT INTO public.closet_sync_entities(user_id,collection,entity_id,deleted)
    VALUES(r->>'user_id',c,r->>'id',TG_OP='DELETE' OR (r->>'deleted_at') IS NOT NULL)
    ON CONFLICT(user_id,collection,entity_id) DO UPDATE
      SET version=closet_sync_entities.version+1, deleted=EXCLUDED.deleted;
  RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END $$;
REVOKE ALL ON FUNCTION public.closet_track_version() FROM PUBLIC;

DO $$ DECLARE t text; c text; BEGIN
  FOREACH t IN ARRAY ARRAY['wardrobe_items','outfits','wardrobe_tags','outfit_tags'] LOOP
    c := CASE t WHEN 'wardrobe_items' THEN 'items' ELSE t END;
    EXECUTE format('INSERT INTO public.closet_sync_entities(user_id,collection,entity_id,deleted)
      SELECT user_id::text,$1,id::text,(to_jsonb(t)->>''deleted_at'') IS NOT NULL FROM public.%I t
      ON CONFLICT DO NOTHING',t) USING c;
    EXECUTE format('DROP TRIGGER IF EXISTS closet_track_version ON public.%I',t);
    EXECUTE format('CREATE TRIGGER closet_track_version AFTER INSERT OR UPDATE OR DELETE ON public.%I
      FOR EACH ROW EXECUTE FUNCTION public.closet_track_version()',t);
    -- The authenticated client must use the CAS RPC. RLS alone cannot reject stale upserts.
    EXECUTE format('REVOKE INSERT,UPDATE,DELETE ON public.%I FROM PUBLIC,anon,authenticated',t);
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.closet_sync_snapshot(p_collection text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE uid text := auth.uid()::text; t text; result jsonb;
BEGIN
  IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
  t := CASE p_collection WHEN 'items' THEN 'wardrobe_items' WHEN 'outfits' THEN 'outfits'
    WHEN 'wardrobe_tags' THEN 'wardrobe_tags' WHEN 'outfit_tags' THEN 'outfit_tags' END;
  IF t IS NULL THEN RAISE EXCEPTION 'Invalid collection'; END IF;
  -- One SQL statement / one MVCC snapshot; no offset pagination of live rows.
  EXECUTE format('SELECT jsonb_build_object(
    ''rows'',coalesce((SELECT jsonb_agg(to_jsonb(t)||jsonb_build_object(''sync_version'',m.version))
      FROM public.%I t JOIN public.closet_sync_entities m
        ON m.user_id=t.user_id::text AND m.entity_id=t.id::text AND m.collection=$2
      WHERE t.user_id::text=$1 AND NOT m.deleted),''[]''::jsonb),
    ''versions'',coalesce((SELECT jsonb_object_agg(entity_id,version) FROM public.closet_sync_entities WHERE user_id=$1 AND collection=$2),''{}''::jsonb),
    ''deleted'',coalesce((SELECT jsonb_agg(entity_id) FROM public.closet_sync_entities WHERE user_id=$1 AND collection=$2 AND deleted),''[]''::jsonb))',t)
    INTO result USING uid,p_collection;
  RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.closet_sync_snapshot(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.closet_sync_snapshot(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.closet_sync_apply(p_collection text,p_command jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE
  uid text := auth.uid()::text; t text; op text := p_command->>'op'; mutation text := p_command->>'_mutation';
  changes jsonb; v jsonb; payload jsonb; base jsonb:=coalesce(p_command->'_base','{}');
  eid text; version_now bigint; expected bigint; gone boolean; exists_now boolean;
  result jsonb; versions jsonb:='{}'; cols text; assignments text; affected integer;
BEGIN
  IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
  t := CASE p_collection WHEN 'items' THEN 'wardrobe_items' WHEN 'outfits' THEN 'outfits'
    WHEN 'wardrobe_tags' THEN 'wardrobe_tags' WHEN 'outfit_tags' THEN 'outfit_tags' END;
  IF t IS NULL OR op NOT IN ('save','delete','reorder') OR mutation IS NULL OR length(mutation)>100 THEN
    RAISE EXCEPTION 'Invalid sync request';
  END IF;
  -- Serialize all account mutations, including cascaded reference cleanup and receipts.
  PERFORM pg_advisory_xact_lock(hashtextextended('closet-sync/'||uid,0));
  SELECT r.result INTO result FROM public.closet_sync_receipts r WHERE user_id=uid AND mutation_id=mutation;
  IF FOUND THEN RETURN result; END IF;
  IF op='delete' THEN
    changes := CASE WHEN p_command ? 'ids' THEN p_command->'ids' ELSE jsonb_build_array(p_command->>'id') END;
  ELSIF p_command ? 'values' THEN changes:=p_command->'values';
  ELSE changes:=jsonb_build_array(p_command->'value'); END IF;
  IF jsonb_typeof(changes)<>'array' OR jsonb_array_length(changes) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'Invalid changes'; END IF;
  IF op='reorder' AND p_collection NOT IN ('wardrobe_tags','outfit_tags') THEN RAISE EXCEPTION 'Invalid reorder'; END IF;

  -- Check every version before changing any row; a multi-tag command is atomic.
  FOR v IN SELECT value FROM jsonb_array_elements(changes) LOOP
    eid:=CASE WHEN op='delete' THEN v#>>'{}' ELSE v->>'id' END;
    IF eid IS NULL OR eid='' THEN RAISE EXCEPTION 'Missing entity id'; END IF;
    PERFORM eid::uuid;
    expected:=coalesce((base->>eid)::bigint,0);
    SELECT version,deleted INTO version_now,gone FROM public.closet_sync_entities
      WHERE user_id=uid AND collection=p_collection AND entity_id=eid;
    exists_now:=FOUND;
    IF NOT(op='delete' AND exists_now AND gone) AND
       ((exists_now AND (gone OR version_now<>expected)) OR (NOT exists_now AND expected<>0)) THEN
      RETURN jsonb_build_object('status','conflict','id',eid,'deleted',coalesce(gone,false),'version',coalesce(version_now,0));
    END IF;
  END LOOP;

  -- Check same-owner live references, not merely a row's own user_id.
  IF op='save' THEN FOR v IN SELECT value FROM jsonb_array_elements(changes) LOOP
    IF p_collection IN ('wardrobe_tags','outfit_tags') THEN
      IF length(btrim(coalesce(v->>'name',''))) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Invalid tag name'; END IF;
      IF nullif(v->>'parent_id','') IS NOT NULL THEN
        IF v->>'parent_id'=v->>'id' THEN RAISE EXCEPTION 'Tag cannot parent itself'; END IF;
        EXECUTE format('SELECT count(*) FROM public.%I WHERE id::text=$1 AND user_id::text=$2 AND parent_id IS NULL',t)
          INTO affected USING v->>'parent_id',uid;
        IF affected<>1 THEN RAISE EXCEPTION 'Parent tag is unavailable'; END IF;
      END IF;
    ELSIF p_collection='items' THEN
      payload:=coalesce(v->'image_paths_json','[]');
      IF jsonb_typeof(payload)='string' THEN payload:=(payload#>>'{}')::jsonb; END IF;
      IF jsonb_typeof(payload)<>'array' OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(payload) path
        WHERE path !~ ('^storage://[^/]+/'||uid||'/[^/]+$')) THEN RAISE EXCEPTION 'Image ownership mismatch'; END IF;
      payload:=coalesce(v->'tag_ids_json','[]');
      IF jsonb_typeof(payload)='string' THEN payload:=(payload#>>'{}')::jsonb; END IF;
      IF jsonb_typeof(payload)<>'array' THEN RAISE EXCEPTION 'Invalid tags'; END IF;
      IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(payload) x WHERE NOT EXISTS(
        SELECT 1 FROM public.wardrobe_tags tag WHERE tag.id::text=x AND tag.user_id::text=uid)) THEN RAISE EXCEPTION 'Tag is unavailable'; END IF;
    ELSE
      IF EXISTS(SELECT 1 FROM (
        SELECT path FROM jsonb_array_elements_text(coalesce(v->'photos','[]')) path
        UNION ALL SELECT e->>'image_path' FROM jsonb_array_elements(coalesce(v->'entries','[]')) e WHERE e->>'image_path' IS NOT NULL
      ) images WHERE path !~ ('^storage://[^/]+/'||uid||'/[^/]+$')) THEN RAISE EXCEPTION 'Image ownership mismatch'; END IF;
      IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(coalesce(v->'tags','[]')) x WHERE NOT EXISTS(
        SELECT 1 FROM public.outfit_tags tag WHERE tag.id::text=x AND tag.user_id::text=uid)) THEN RAISE EXCEPTION 'Tag is unavailable'; END IF;
      IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v->'entries','[]')) e WHERE nullif(e->>'item_id','') IS NOT NULL AND NOT EXISTS(
        SELECT 1 FROM public.wardrobe_items w JOIN public.closet_sync_entities m ON m.user_id=uid AND m.collection='items' AND m.entity_id=w.id::text AND NOT m.deleted
        WHERE w.id::text=e->>'item_id' AND w.user_id::text=uid)) THEN RAISE EXCEPTION 'Outfit item is unavailable'; END IF;
    END IF;
  END LOOP; END IF;

  FOR v IN SELECT value FROM jsonb_array_elements(changes) LOOP
    eid:=CASE WHEN op='delete' THEN v#>>'{}' ELSE v->>'id' END;
    IF op='delete' THEN
      IF p_collection IN ('wardrobe_tags','outfit_tags') THEN
        EXECUTE format('DELETE FROM public.%I WHERE user_id::text=$1 AND (id::text=$2 OR parent_id::text=$2)',t) USING uid,eid;
      ELSE
        EXECUTE format('DELETE FROM public.%I WHERE user_id::text=$1 AND id::text=$2',t) USING uid,eid;
      END IF;
      -- Deleting an absent id still leaves a tombstone, so a delayed create cannot resurrect it.
      INSERT INTO public.closet_sync_entities(user_id,collection,entity_id,deleted) VALUES(uid,p_collection,eid,true)
        ON CONFLICT(user_id,collection,entity_id) DO NOTHING;
    ELSIF op='reorder' THEN
      IF (v->>'sort_order')::bigint NOT BETWEEN 0 AND 2147483647 THEN RAISE EXCEPTION 'Invalid order'; END IF;
      -- Use the existing two-phase reorder RPC for unique position constraints below.
    ELSE
      payload:=v||jsonb_build_object('user_id',uid,'deleted_at',null);
      IF p_collection='items' THEN
        payload:=jsonb_set(payload,'{image_paths_json}',CASE WHEN jsonb_typeof(v->'image_paths_json')='string' THEN (v->>'image_paths_json')::jsonb ELSE coalesce(v->'image_paths_json','[]') END);
        payload:=jsonb_set(payload,'{tag_ids_json}',CASE WHEN jsonb_typeof(v->'tag_ids_json')='string' THEN (v->>'tag_ids_json')::jsonb ELSE coalesce(v->'tag_ids_json','[]') END);
        cols:='id,user_id,name,image_paths_json,tag_ids_json,brand,color,notes,currency,price,created_at,updated_at,deleted_at';
      ELSIF p_collection='outfits' THEN
        payload:=payload||jsonb_build_object('tags_json',coalesce(v->'tags','[]'),'cover_paths_json',coalesce(v->'photos','[]'),'entries_json',coalesce(v->'entries','[]'));
        cols:='id,user_id,name,tags_json,cover_paths_json,entries_json,notes,created_at,updated_at,deleted_at';
      ELSE
        -- Two devices can independently choose the same next position. Allocate
        -- new tag positions under the account lock; explicit reorders stay CAS.
        IF NOT EXISTS(SELECT 1 FROM public.closet_sync_entities WHERE user_id=uid AND collection=p_collection AND entity_id=eid) THEN
          EXECUTE format('SELECT coalesce(max(sort_order),-1)+1 FROM public.%I WHERE user_id::text=$1 AND parent_id::text IS NOT DISTINCT FROM $2',t)
            INTO affected USING uid,nullif(v->>'parent_id','');
          payload:=payload||jsonb_build_object('sort_order',affected);
        ELSE
          EXECUTE format('SELECT sort_order FROM public.%I WHERE id::text=$1 AND user_id::text=$2',t) INTO affected USING eid,uid;
          payload:=payload||jsonb_build_object('sort_order',affected);
        END IF;
        cols:='id,user_id,name,parent_id,sort_order';
      END IF;
      SELECT string_agg(format('%I=EXCLUDED.%I',col,col),',') INTO assignments
        FROM unnest(string_to_array(cols,',')) col WHERE col NOT IN ('id','user_id','created_at');
      EXECUTE format('INSERT INTO public.%1$I (%2$s) SELECT %2$s FROM jsonb_populate_record(NULL::public.%1$I,$1)
        ON CONFLICT(id) DO UPDATE SET %3$s WHERE %1$I.user_id::text=$2',t,cols,assignments) USING payload,uid;
      GET DIAGNOSTICS affected=ROW_COUNT;
      IF affected<>1 THEN RAISE EXCEPTION 'Entity ownership mismatch' USING ERRCODE='42501'; END IF;
    END IF;
  END LOOP;
  IF op='reorder' THEN PERFORM public.reorder_closet_tags(t,changes); END IF;
  FOR v IN SELECT value FROM jsonb_array_elements(changes) LOOP
    eid:=CASE WHEN op='delete' THEN v#>>'{}' ELSE v->>'id' END;
    SELECT version INTO version_now FROM public.closet_sync_entities WHERE user_id=uid AND collection=p_collection AND entity_id=eid;
    versions:=versions||jsonb_build_object(eid,version_now);
  END LOOP;
  result:=jsonb_build_object('status','ok','versions',versions);
  INSERT INTO public.closet_sync_receipts VALUES(uid,mutation,result);
  RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.closet_sync_apply(text,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.closet_sync_apply(text,jsonb) TO authenticated;
-- Do not allow old clients to bypass version checks through the old reorder RPC.
REVOKE EXECUTE ON FUNCTION public.reorder_closet_tags(text,jsonb) FROM authenticated;
COMMIT;
SELECT
  to_regprocedure('public.closet_sync_snapshot(text)') IS NOT NULL AS snapshot_ready,
  to_regprocedure('public.closet_sync_apply(text,jsonb)') IS NOT NULL AS apply_ready,
  to_regclass('public.closet_sync_entities') IS NOT NULL AS versions_ready,
  to_regclass('public.closet_sync_receipts') IS NOT NULL AS receipts_ready;
