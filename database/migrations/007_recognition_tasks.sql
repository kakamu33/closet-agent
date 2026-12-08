-- Durable image recognition jobs. Run after 003; no user tokens or image bytes stored.
BEGIN;
CREATE TABLE IF NOT EXISTS public.closet_recognition_jobs (
 id uuid PRIMARY KEY, user_id text NOT NULL, draft_id text NOT NULL, revision text NOT NULL,
 payload jsonb NOT NULL, status text NOT NULL DEFAULT 'queued',
 result jsonb, error text, lease_id uuid, lease_until timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(status IN ('queued','running','succeeded','failed','cancelled'))
);
CREATE INDEX IF NOT EXISTS closet_recognition_queue ON public.closet_recognition_jobs(status,created_at);
CREATE INDEX IF NOT EXISTS closet_recognition_owner ON public.closet_recognition_jobs(user_id,id);
ALTER TABLE public.closet_recognition_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.closet_recognition_jobs FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.closet_recognition_tasks(p_action text,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE uid text:=auth.uid()::text; ids uuid[];
BEGIN
 IF uid IS NULL OR NOT public.closet_account_active() THEN RAISE EXCEPTION 'Active account required' USING ERRCODE='42501'; END IF;
 IF p_action NOT IN ('status','cancel') OR jsonb_typeof(p_payload->'ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p_payload->'ids')>100 THEN RAISE EXCEPTION 'Invalid request'; END IF;
 SELECT array_agg(value::uuid) INTO ids FROM jsonb_array_elements_text(p_payload->'ids');
 IF p_action='cancel' THEN
   UPDATE public.closet_recognition_jobs SET status='cancelled',result=NULL,payload='{}',lease_id=NULL,lease_until=NULL,updated_at=now()
   WHERE user_id=uid AND id=ANY(ids) AND status<>'cancelled';
 END IF;
 RETURN jsonb_build_object('tasks',coalesce((SELECT jsonb_agg(jsonb_build_object(
  'id',id,'draft_id',draft_id,'revision',revision,'status',status,'result',result,'error',error))
  FROM public.closet_recognition_jobs WHERE user_id=uid AND id=ANY(ids)),'[]'::jsonb));
END $$;

-- Only the server-side service_role may enqueue, claim and finish jobs.
CREATE OR REPLACE FUNCTION public.closet_recognition_admin(p_action text,p_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE job public.closet_recognition_jobs; uid text:=p_payload->>'user_id'; count_running integer;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('closet-recognition-queue',0));
 IF p_action='enqueue' THEN
  IF NOT EXISTS(SELECT 1 FROM auth.users WHERE id::text=uid) THEN RAISE EXCEPTION 'Inactive account'; END IF;
  SELECT * INTO job FROM public.closet_recognition_jobs WHERE id=(p_payload->>'id')::uuid;
  IF FOUND THEN
   IF job.user_id<>uid OR job.revision<>p_payload->>'revision' OR job.draft_id<>p_payload->>'draft_id' THEN RAISE EXCEPTION 'Idempotency mismatch'; END IF;
   RETURN jsonb_build_object('id',job.id,'status',job.status);
  END IF;
  IF (SELECT count(*) FROM public.closet_recognition_jobs WHERE user_id=uid AND status IN ('queued','running'))>=100 THEN RAISE EXCEPTION 'Queue full'; END IF;
  INSERT INTO public.closet_recognition_jobs(id,user_id,draft_id,revision,payload)
   VALUES((p_payload->>'id')::uuid,uid,p_payload->>'draft_id',p_payload->>'revision',p_payload->'input') RETURNING * INTO job;
  RETURN jsonb_build_object('id',job.id,'status',job.status);
 ELSIF p_action='claim' THEN
  -- Expired execution is failed, never automatically retried (avoid duplicate paid requests).
  UPDATE public.closet_recognition_jobs SET status='failed',error='识别中断，请手动重试',payload='{}',lease_id=NULL,lease_until=NULL,updated_at=now()
   WHERE status='running' AND lease_until<now();
  UPDATE public.closet_recognition_jobs SET status='failed',error='任务已过期，请重试',payload='{}',updated_at=now()
   WHERE status='queued' AND created_at<now()-interval '1 day';
  -- Retain results briefly for devices that were offline, then delete automatically.
  DELETE FROM public.closet_recognition_jobs WHERE status NOT IN ('queued','running') AND updated_at<now()-interval '7 days';
  SELECT count(*) INTO count_running FROM public.closet_recognition_jobs WHERE status='running';
  IF count_running>=2 THEN RETURN 'null'::jsonb; END IF;
  SELECT * INTO job FROM public.closet_recognition_jobs WHERE status='queued' AND (uid IS NULL OR user_id=uid)
   ORDER BY created_at LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN 'null'::jsonb; END IF;
  UPDATE public.closet_recognition_jobs SET status='running',lease_id=(p_payload->>'lease_id')::uuid,
   lease_until=now()+interval '120 seconds',updated_at=now() WHERE id=job.id RETURNING * INTO job;
  RETURN to_jsonb(job);
 ELSIF p_action='active' THEN
  RETURN to_jsonb(EXISTS(SELECT 1 FROM public.closet_recognition_jobs j WHERE j.id=(p_payload->>'id')::uuid AND j.status='running' AND j.lease_id=(p_payload->>'lease_id')::uuid AND EXISTS(SELECT 1 FROM auth.users u WHERE u.id::text=j.user_id)));
 ELSIF p_action='finish' THEN
  UPDATE public.closet_recognition_jobs SET status=CASE WHEN p_payload->>'error' IS NULL THEN 'succeeded' ELSE 'failed' END,
   result=CASE WHEN p_payload->>'error' IS NULL THEN p_payload->'result' ELSE NULL END,
   error=left(p_payload->>'error',200),payload='{}',lease_id=NULL,lease_until=NULL,updated_at=now()
   WHERE id=(p_payload->>'id')::uuid AND status='running' AND lease_id=(p_payload->>'lease_id')::uuid;
  RETURN jsonb_build_object('accepted',FOUND);
 ELSE RAISE EXCEPTION 'Invalid action'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.closet_recognition_tasks(text,jsonb),public.closet_recognition_admin(text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.closet_recognition_tasks(text,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.closet_recognition_admin(text,jsonb) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
