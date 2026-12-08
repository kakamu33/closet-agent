-- Server-written model invocation ledger. No prompts, images, credentials or raw errors.
BEGIN;
CREATE TABLE IF NOT EXISTS public.closet_model_usage (
 id uuid PRIMARY KEY, operation_id uuid NOT NULL, user_id text NOT NULL,
 session_id text, job_id text, feature text NOT NULL, stage text NOT NULL,
 provider text NOT NULL, model text NOT NULL, meter text NOT NULL CHECK(meter IN ('tokens','images')), sequence integer NOT NULL CHECK(sequence>0),
 started_at timestamptz NOT NULL, duration_ms bigint NOT NULL CHECK(duration_ms>=0),
 operation_status text NOT NULL DEFAULT 'succeeded' CHECK(operation_status IN ('succeeded','failed','discarded')),
 status text NOT NULL CHECK(status IN ('succeeded','failed','cancelled')),
 http_status integer, error_code text, provider_request_id text,
 input_tokens bigint CHECK(input_tokens>=0), output_tokens bigint CHECK(output_tokens>=0),
 cached_input_tokens bigint CHECK(cached_input_tokens>=0), reasoning_tokens bigint CHECK(reasoning_tokens>=0),
 total_tokens bigint CHECK(total_tokens>=0), input_images integer CHECK(input_images>=0), output_images integer CHECK(output_images>=0),
 CHECK(feature IN ('styling','recognition','photo_edit')),
 CHECK(length(user_id)<=200 AND length(model)<=200 AND length(provider)<=30 AND length(stage)<=60)
);
CREATE INDEX IF NOT EXISTS closet_model_usage_time ON public.closet_model_usage(started_at);
CREATE INDEX IF NOT EXISTS closet_model_usage_owner ON public.closet_model_usage(user_id,started_at);
CREATE INDEX IF NOT EXISTS closet_model_usage_operation ON public.closet_model_usage(operation_id);
CREATE INDEX IF NOT EXISTS closet_model_usage_session ON public.closet_model_usage(user_id,session_id);
ALTER TABLE public.closet_model_usage ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.closet_model_usage FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.closet_model_usage TO service_role;

CREATE OR REPLACE FUNCTION public.closet_model_usage_append(p_rows jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE affected integer;
BEGIN
 IF jsonb_typeof(p_rows) IS DISTINCT FROM 'array' OR jsonb_array_length(p_rows)>100 THEN RAISE EXCEPTION 'Invalid usage batch'; END IF;
 INSERT INTO public.closet_model_usage
 SELECT r.* FROM jsonb_populate_recordset(NULL::public.closet_model_usage,p_rows) r
 WHERE EXISTS(SELECT 1 FROM auth.users u WHERE u.id::text=r.user_id)
 ON CONFLICT(id) DO NOTHING;
 GET DIAGNOSTICS affected=ROW_COUNT;
 RETURN jsonb_build_object('inserted',affected);
END $$;

-- Multiple dimensions may be combined. Date buckets use Asia/Shanghai;
-- null usage remains unknown rather than being reported as zero paid tokens.
CREATE OR REPLACE FUNCTION public.closet_model_usage_report(
 p_from timestamptz,p_to timestamptz,p_dimensions text[] DEFAULT ARRAY['day','feature','model'],p_user_id text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE result jsonb;
BEGIN
 IF p_from IS NULL OR p_to IS NULL OR p_to<=p_from OR p_to-p_from>interval '93 days'
   OR p_dimensions IS NULL OR cardinality(p_dimensions)>8 OR EXISTS(SELECT 1 FROM unnest(p_dimensions) d
   WHERE d IS NULL OR d NOT IN ('day','week','month','user','session','operation','job','feature','stage','provider','model','status','outcome'))
 THEN RAISE EXCEPTION 'Invalid report dimensions or period'; END IF;
 WITH source AS (
  SELECT r.*, (SELECT coalesce(jsonb_object_agg(d,CASE d
   WHEN 'day' THEN to_jsonb(to_char(r.started_at AT TIME ZONE 'Asia/Shanghai','YYYY-MM-DD'))
   WHEN 'week' THEN to_jsonb(to_char(date_trunc('week',r.started_at AT TIME ZONE 'Asia/Shanghai'),'YYYY-MM-DD'))
   WHEN 'month' THEN to_jsonb(to_char(r.started_at AT TIME ZONE 'Asia/Shanghai','YYYY-MM'))
   WHEN 'user' THEN to_jsonb(r.user_id) WHEN 'session' THEN to_jsonb(r.session_id)
   WHEN 'operation' THEN to_jsonb(r.operation_id) WHEN 'job' THEN to_jsonb(r.job_id)
   WHEN 'feature' THEN to_jsonb(r.feature) WHEN 'stage' THEN to_jsonb(r.stage)
   WHEN 'provider' THEN to_jsonb(r.provider) WHEN 'model' THEN to_jsonb(r.model) WHEN 'status' THEN to_jsonb(r.status) WHEN 'outcome' THEN to_jsonb(r.operation_status)
   END),'{}'::jsonb) FROM unnest(p_dimensions) d) AS dimensions
  FROM public.closet_model_usage r WHERE started_at>=p_from AND started_at<p_to AND (p_user_id IS NULL OR user_id=p_user_id)
 ), totals AS (
  SELECT dimensions,count(*) AS calls,count(DISTINCT operation_id) AS operations,
   count(*) FILTER(WHERE status='succeeded') AS succeeded_calls,
   count(*) FILTER(WHERE status='failed') AS failed_calls,count(*) FILTER(WHERE status='cancelled') AS cancelled_calls,
   count(*) FILTER(WHERE (meter='tokens' AND (input_tokens IS NULL OR output_tokens IS NULL)) OR (meter='images' AND output_images IS NULL)) AS unknown_usage_calls,
   count(*) FILTER(WHERE meter='tokens' AND (input_tokens IS NULL OR output_tokens IS NULL)) AS unknown_token_usage_calls,
   count(*) FILTER(WHERE meter='images' AND output_images IS NULL) AS unknown_image_usage_calls,
   sum(input_tokens) AS known_input_tokens,sum(output_tokens) AS known_output_tokens,
   sum(cached_input_tokens) AS known_cached_input_tokens,sum(reasoning_tokens) AS known_reasoning_tokens,
   sum(total_tokens) AS known_total_tokens,sum(input_images) AS input_images,sum(output_images) AS output_images,
   round(avg(duration_ms)) AS avg_call_ms,max(duration_ms) AS max_call_ms
  FROM source GROUP BY dimensions
 ) SELECT coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) INTO result FROM (SELECT * FROM totals ORDER BY dimensions LIMIT 1001) t;
 RETURN jsonb_build_object('rows',result,'truncated',jsonb_array_length(result)>1000,'timezone','Asia/Shanghai');
END $$;

CREATE OR REPLACE FUNCTION public.closet_model_usage_purge(p_before timestamptz)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE affected bigint;
BEGIN
 IF p_before IS NULL OR p_before>now()-interval '7 days' THEN RAISE EXCEPTION 'Retain at least seven days'; END IF;
 DELETE FROM public.closet_model_usage WHERE started_at<p_before;
 GET DIAGNOSTICS affected=ROW_COUNT; RETURN affected;
END $$;
CREATE OR REPLACE FUNCTION public.closet_delete_model_usage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
BEGIN DELETE FROM public.closet_model_usage WHERE user_id=OLD.id::text; RETURN OLD; END $$;
DROP TRIGGER IF EXISTS closet_delete_model_usage ON auth.users;
CREATE TRIGGER closet_delete_model_usage AFTER DELETE ON auth.users FOR EACH ROW EXECUTE FUNCTION public.closet_delete_model_usage();
REVOKE ALL ON FUNCTION public.closet_model_usage_append(jsonb),public.closet_model_usage_report(timestamptz,timestamptz,text[],text),public.closet_model_usage_purge(timestamptz),public.closet_delete_model_usage() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.closet_model_usage_append(jsonb),public.closet_model_usage_report(timestamptz,timestamptz,text[],text),public.closet_model_usage_purge(timestamptz) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
