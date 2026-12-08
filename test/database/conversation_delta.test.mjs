import test from 'node:test';import assert from 'node:assert/strict';import {readFile} from 'node:fs/promises';
const {PGlite}=await import(process.env.PGLITE_MODULE ?? '@electric-sql/pglite');
test('delta conversation snapshots return only changed bodies with account-scoped metadata',async()=>{
 const pg=new PGlite();try {
  await pg.exec(`CREATE ROLE authenticated;CREATE ROLE anon;CREATE SCHEMA auth;
   CREATE FUNCTION auth.uid() RETURNS text LANGUAGE sql AS $$ SELECT current_setting('request.jwt.claim.sub',true) $$;
   CREATE FUNCTION public.closet_account_active() RETURNS boolean LANGUAGE sql AS $$ SELECT auth.uid() IS NOT NULL $$;
   CREATE TABLE public.assistant_sessions(id uuid,user_id text,title text,content_json jsonb);
   CREATE TABLE public.closet_sync_entities(user_id text,collection text,entity_id text,version bigint,deleted boolean);
   INSERT INTO public.assistant_sessions VALUES('00000000-0000-0000-0000-000000000001','a','one','{"turns":[]}'),('00000000-0000-0000-0000-000000000002','b','private','{}');
   INSERT INTO public.closet_sync_entities VALUES('a','assistant_sessions','00000000-0000-0000-0000-000000000001',1,false),('b','assistant_sessions','00000000-0000-0000-0000-000000000002',1,false);`);
  await pg.exec(await readFile(new URL('../../database/migrations/008_conversation_delta.sql',import.meta.url),'utf8'));
  const fetch=async versions=>(await pg.query('SELECT public.closet_chat_snapshot_delta($1) AS r',[JSON.stringify(versions)])).rows[0].r;
  await pg.exec("SET ROLE authenticated;SELECT set_config('request.jwt.claim.sub','a',false)");
  const first=await fetch({});assert.equal(first.rows.length,1);assert.equal(Object.keys(first.versions).length,1);
  const unchanged=await fetch(first.versions);assert.equal(unchanged.rows.length,0);
  await pg.exec("RESET ROLE;UPDATE public.assistant_sessions SET title='updated' WHERE user_id='a';UPDATE public.closet_sync_entities SET version=2 WHERE user_id='a';SET ROLE authenticated");
  const changed=await fetch(first.versions);assert.equal(changed.rows[0].title,'updated');
  await pg.exec("RESET ROLE;UPDATE public.closet_sync_entities SET version=3,deleted=true WHERE user_id='a';SET ROLE authenticated");
  const gone=await fetch(changed.versions);assert.equal(gone.rows.length,0);assert.equal(gone.deleted.length,1);
 } finally {await pg.close();}
});
