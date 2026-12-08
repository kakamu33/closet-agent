-- Apply to the existing CloudBase PostgreSQL schema before deploying the client.
-- This migration deliberately does not invent/recreate the existing business tables.
BEGIN;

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
COMMIT;
