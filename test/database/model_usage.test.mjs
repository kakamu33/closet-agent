import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
const {PGlite}=await import(process.env.PGLITE_MODULE ?? '@electric-sql/pglite');
test('model usage ledger is server-only, idempotent, multi-dimensional and deletes account data',async()=>{
 const pg=new PGlite();
 try {
  await pg.exec('CREATE ROLE authenticated; CREATE ROLE anon; CREATE ROLE service_role BYPASSRLS; CREATE SCHEMA auth; CREATE TABLE auth.users(id text PRIMARY KEY); INSERT INTO auth.users VALUES (\'a\'),(\'b\'); GRANT USAGE ON SCHEMA auth TO service_role;');
  const migration=await readFile(new URL('../../database/migrations/010_model_usage.sql',import.meta.url),'utf8');
  await pg.exec(migration);await pg.exec(migration);
  const operation=randomUUID();
  const row=(owner='a',overrides={})=>({id:randomUUID(),user_id:owner,operation_id:operation,session_id:'session',feature:'styling',stage:'agent',provider:'seed',model:'lite',meter:'tokens',sequence:1,started_at:'2026-11-25T10:00:00Z',duration_ms:50,operation_status:'succeeded',status:'succeeded',input_tokens:100,output_tokens:20,total_tokens:120,cached_input_tokens:60,reasoning_tokens:10,input_images:0,...overrides});
  const rows=[row(),row('a',{status:'failed',input_tokens:null,output_tokens:null,total_tokens:null}),row('b',{feature:'recognition',stage:'extract',input_images:1})];
  await pg.exec('SET ROLE service_role');
  const append=async values=>(await pg.query('SELECT closet_model_usage_append($1) AS r',[JSON.stringify(values)])).rows[0].r;
  assert.equal((await append(rows)).inserted,3);assert.equal((await append(rows)).inserted,0);
  assert.equal((await append([row('deleted-user')])).inserted,0);
  const report=async(dimensions,user=null)=>(await pg.query('SELECT closet_model_usage_report($1,$2,$3,$4) AS r',['2026-11-25T00:00:00Z','2026-11-26T00:00:00Z',dimensions,user])).rows[0].r;
  const all=await report([]);
  assert.equal(all.rows[0].calls,3);assert.equal(all.rows[0].unknown_usage_calls,1);
  assert.equal(all.rows[0].known_total_tokens,240);assert.equal(all.rows[0].known_cached_input_tokens,180);
  assert.equal((await report(['user','feature'])).rows.length,2);
  assert.equal((await report(['day','session','stage','model'],'a')).rows[0].calls,2);
  assert.equal((await report(['status'])).rows.length,2);
  await assert.rejects(report(['secret_sql']),/Invalid/);
  await pg.exec('RESET ROLE; SET ROLE authenticated');
  for(const query of ['SELECT * FROM closet_model_usage',"SELECT closet_model_usage_append('[]')","SELECT closet_model_usage_report(now()-interval '1 day',now())","SELECT closet_model_usage_purge(now()-interval '90 days')"]) await assert.rejects(pg.query(query),/permission/);
  await pg.exec("RESET ROLE; DELETE FROM auth.users WHERE id='a'; SET ROLE service_role;");
  assert.equal((await report([])).rows[0].calls,1);
 } finally {await pg.close();}
});
