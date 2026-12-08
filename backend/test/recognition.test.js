'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {inputPayload,suggestions}=require('../src/recognition/schema');
const {createHandler}=require('../src/adapters/cloudbase/recognition');
const {createHandler:createWorker}=require('../src/adapters/cloudbase/recognition_worker');
const {runJobs}=require('../src/recognition/worker');
const {recognize}=require('../src/recognition/vision');
const env={LLM_PROVIDER:'deepseek',LLM_MODEL:'deepseek-flash',LLM_API_KEY:'test',RECOGNITION_MEDIA_BUCKET:'private',AGENT_ALLOWED_USERNAMES:'owner'};
const input=()=>({id:randomUUID(),draft_id:'batch/draft',revision:'a'.repeat(64),image_refs:[`storage://private/123/${'b'.repeat(64)}`],requested_fields:['name','color'],known_attributes:{size:'M'}});

test('recognition validates image ownership, bucket, fields, ID and bounded metadata',()=>{
 assert.equal(inputPayload(input(),'123','private').image_refs.length,1);
 for(const image_refs of [[`storage://private/456/${'b'.repeat(64)}`],['https://localhost/secret'],[`storage://other/123/${'b'.repeat(64)}`]]) {
  assert.throws(()=>inputPayload({...input(),image_refs},'123','private'));
 }
 assert.throws(()=>inputPayload({...input(),requested_fields:['price']},'123','private'));
 assert.equal(inputPayload(input(),'123','private').known_attributes.size,undefined);
 const category=randomUUID();
 const result=suggestions({suggestions:{name:{value:'衬衫',confidence:'high'},size:{value:'M',confidence:'high'},garment_role:{value:'madeup',confidence:'high'},category_ids:{value:[category,'foreign'],confidence:'high'}}},['name','garment_role','category_ids'],[{id:category}]);
 assert.equal(result.suggestions.size,undefined);
 assert.equal(result.suggestions.garment_role,undefined);
 assert.deepEqual(result.suggestions.category_ids.value,[category]);
});
test('create authenticates and checks allowlist before enqueue; status never trusts client owner',async()=>{
 const calls=[];
 const gateway={user:async()=>({id:'123',username:'owner'}),admin:async(a,p)=>{calls.push(p);return {id:p.id,status:'queued'};},own:async(a,p,t)=>{assert.equal(p.user_id,undefined);assert.equal(t,'jwt');return {tasks:[]};}};
 const handler=createHandler({env,gatewayFactory:()=>gateway});
 assert.equal((await handler({action:'create',...input()})).statusCode,401);
 assert.equal((await handler({accessToken:'jwt',action:'create',...input(),user_id:'456'})).statusCode,200);
 assert.equal(calls[0].user_id,'123');
 gateway.user=async()=>({id:'123',username:'intruder'});
 assert.equal((await handler({accessToken:'jwt',action:'create',...input()})).statusCode,403);
 assert.equal(calls.length,1);
 assert.equal((await handler({accessToken:'jwt',action:'status',ids:[],user_id:'456'})).statusCode,200);
});
test('worker requires secret even if event claims Timer',async()=>{
 let touched=false;
 const worker=createWorker({env:{RECOGNITION_WORKER_SECRET:'secret'},gatewayFactory:()=>{touched=true;throw Error();}});
 assert.equal((await worker({Type:'Timer'})).statusCode,403);
 assert.equal(touched,false);
});
test('cancelled in-flight work is checked before paid call, and cancelled completion is ignored',async()=>{
 let claims=0,modelCalls=0,active=false,finished;
 const job={id:randomUUID(),user_id:'123',payload:{image_refs:['ref'],requested_fields:['name']}};
 const gateway={imageUrl:async()=> 'https://trusted/image',admin:async(a,p)=>{
  if(a==='claim') return claims++===0?job:null;
  if(a==='active') return active;
  if(a==='finish') {finished=p;return {accepted:false};}
 }};
 const fetchImpl=async()=>{modelCalls++;return {ok:true,json:async()=>({status:'completed',usage:{input_tokens:25,output_tokens:8},output:[{type:'message',content:[{type:'output_text',text:'{"suggestions":{"name":{"value":"衬衫","confidence":"high"}}}'}]}]})};};
 await runJobs({gateway,env,fetchImpl});assert.equal(modelCalls,0);
 claims=0;active=true;
 assert.deepEqual(await runJobs({gateway,env,fetchImpl}),[false,false]);
 assert.equal(modelCalls,1);assert.equal(finished.result.suggestions.name.value,'衬衫');
});
test('vision sends actual images with compact JSON output and rejects malformed responses',async()=>{
 const settings={provider:'deepseek',model:'deepseek-flash',key:'secret',endpoint:'https://model'};
 await recognize({settings,input:{requested_fields:['name'],known_attributes:{}},urls:['https://signed/image'],fetchImpl:async(url,options)=>{
  const body=JSON.parse(options.body);
  assert.equal(body.reasoning.effort,'none');assert.equal(body.store,false);
  assert.equal(body.input[0].content[1].type,'input_image');
  assert.equal(body.input[0].content[1].image_url,'https://signed/image');
  return {ok:true,json:async()=>({status:'completed',output:[{type:'message',content:[{type:'output_text',text:'{"suggestions":{}}'}]}]})};
 }});
 await assert.rejects(recognize({settings,input:{requested_fields:['name']},urls:[],fetchImpl:async()=>({ok:true,json:async()=>({status:'completed',output:[]})})}));
});
