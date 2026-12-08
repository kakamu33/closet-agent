'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {createUsageTrace,tokenUsage}=require('../src/observability/model_usage');
const {createModelClient}=require('../src/providers/model_client');
const {createVisualReview}=require('../src/agent/visual_review');
const logger=()=>({events:[],info(...args){this.events.push(args);},warn(...args){this.events.push(args);}});
const env={CLOUDBASE_ENV_ID:'test-env',MODEL_USAGE_SERVICE_KEY:'private-service-key'};

test('token dimensions preserve unknowns and never add cached/reasoning subsets twice',()=>{
 assert.deepEqual(tokenUsage({input_tokens:100,output_tokens:30,total_tokens:130,input_tokens_details:{cached_tokens:80},output_tokens_details:{reasoning_tokens:20}}),{input_tokens:100,output_tokens:30,total_tokens:130,cached_input_tokens:80,reasoning_tokens:20});
 assert.equal(tokenUsage({prompt_tokens:20,completion_tokens:5,prompt_tokens_details:{cached_tokens:10}}).total_tokens,25);
 assert.equal(tokenUsage(undefined).total_tokens,null);
 assert.equal(tokenUsage({input_tokens:-1,output_tokens:NaN}).input_tokens,null);
});
test('operation groups model rounds, failed calls and image work; writes use server key only',async()=>{
 let body;
 const log=logger();
 const trace=createUsageTrace({env,userId:'real-user',sessionId:'session-a',jobId:'job-a',logger:log,fetchImpl:async(url,options)=>{
  assert.ok(url.endsWith('/closet_model_usage_append'));
  assert.equal(options.headers.Authorization,'Bearer private-service-key');
  body=JSON.parse(options.body);return new Response('{}');
 }});
 const meta={feature:'styling',stage:'agent',provider:'seed',model:'seed-test'};
 await trace.call(meta,async report=>{report({usage:{input_tokens:100,output_tokens:10},requestId:'req-1',httpStatus:200});return 'ok';});
 await assert.rejects(trace.call(meta,async()=>{throw new Error('secret-prompt-or-key');}));
 await trace.call({feature:'photo_edit',stage:'edit',provider:'seed',model:'seedream',inputImages:1},async report=>report({outputImages:1}));
 await trace.flush();
 assert.equal(body.p_rows.length,3);
 assert.equal(new Set(body.p_rows.map(r=>r.operation_id)).size,1);
 assert.equal(new Set(body.p_rows.map(r=>r.id)).size,3);
 assert.deepEqual(body.p_rows.map(r=>r.sequence),[1,2,3]);
 assert.equal(body.p_rows[1].total_tokens,null);
 assert.equal(body.p_rows[1].status,'failed');
 assert.equal(body.p_rows[2].output_images,1);
 assert.ok(body.p_rows.every(r=>r.user_id==='real-user'));
 assert.doesNotMatch(JSON.stringify(log.events)+JSON.stringify(body),/private-service-key|secret-prompt-or-key/);
});
test('provider usage is captured even when a response is incomplete',async()=>{
 const log=logger();
 const trace=createUsageTrace({env:{},userId:'a',logger:log});
 const model=createModelClient({provider:'qwen',model:'qwen',key:'secret',trace,fetchImpl:async()=>new Response(JSON.stringify({id:'upstream-id',usage:{prompt_tokens:12,completion_tokens:4},choices:[{finish_reason:'length',message:{content:'partial'}}]}))});
 await assert.rejects(model([],[]),/未完成/);
 await trace.flush();
 const row=log.events.find(e=>e[0]==='[model_call_finished]')[1];
 assert.equal(row.input_tokens,12);assert.equal(row.status,'failed');assert.equal(row.provider_request_id,'upstream-id');
});
test('optional visual failure is recorded as failed without invalidating the recommendation',async()=>{
 const log=logger();const trace=createUsageTrace({env:{},userId:'a',logger:log});
 const review=createVisualReview({env:{VISION_LLM_PROVIDER:'seed',VISION_LLM_API_KEY:'x',VISION_LLM_MODEL:'m'},owner:'a',trace,wardrobe:{image:async()=> 'https://trusted/img'},fetchImpl:async()=>new Response('{}',{status:429})});
 assert.equal(await review({proposals:[{title:'x',items:[{id:'a'}]}],preferences:{},message:'通勤'}),null);
 const row=log.events.find(e=>e[0]==='[model_call_finished]')[1];
 assert.equal(row.stage,'visual_review');assert.equal(row.status,'failed');assert.equal(row.http_status,429);assert.equal(row.input_tokens,null);
});
test('usage persistence failure never replaces a successful model result or leaks backend errors',async()=>{
 const log=logger();const trace=createUsageTrace({env,userId:'a',logger:log,fetchImpl:async()=>{throw new Error('private-db-error');}});
 assert.equal(await trace.call({feature:'recognition',stage:'extract',provider:'seed',model:'m'},async()=>42),42);
 await trace.flush();
 assert.ok(log.events.some(e=>e[0]==='[model_usage_not_persisted]'));
 assert.doesNotMatch(JSON.stringify(log.events),/private-db-error/);
});

test('Agent ledger binds authenticated owner and separates model credentials from log credentials',async()=>{
 const {createHandler}=require('../src/adapters/cloudbase/handler');
 let persisted;
 const handler=createHandler({env:{...env,LLM_PROVIDER:'seed',LLM_API_KEY:'model-key',LLM_MODEL:'seed-test',AGENT_ALLOWED_USERNAMES:'owner'},fetchImpl:async(url,options)=>{
  if(url.endsWith('/user/me')) return new Response(JSON.stringify({id:'real-owner',username:'owner'}));
  if(url.endsWith('/closet_sync_snapshot')) return new Response(JSON.stringify({rows:JSON.parse(options.body).p_collection==='items'?[{id:'shirt',name:'白衬衫'}]:[]}));
  if(url.endsWith('/closet_profile_snapshot')) return new Response(JSON.stringify({rows:[]}));
  if(url.endsWith('/closet_model_usage_append')) {
   assert.equal(options.headers.Authorization,'Bearer private-service-key');
   persisted=JSON.parse(options.body).p_rows;return new Response('{}');
  }
  assert.equal(options.headers.Authorization,'Bearer model-key');
  return new Response(JSON.stringify({id:'model-response',status:'completed',usage:{input_tokens:13,output_tokens:7},output:[{type:'function_call',name:'respond_without_outfit',call_id:'c',arguments:JSON.stringify({kind:'question',message:'想在什么场合穿？'})}]}));
 }});
 const result=await handler({accessToken:'user-jwt',user_id:'forged-owner',sessionId:'session-1',message:'通勤'});
 assert.equal(result.statusCode,200);
 assert.equal(persisted[0].user_id,'real-owner');
 assert.equal(persisted[0].operation_status,'succeeded');
 assert.equal(persisted[0].operation_id,JSON.parse(result.body).requestId);
 assert.equal(persisted[0].input_tokens,13);
});
