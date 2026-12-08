'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {createHandler}=require('../src/adapters/cloudbase/photo_edit');
const {editImage}=require('../src/photo_edit/service');
const png=Buffer.from([137,80,78,71,13,10,26,10,1]).toString('base64');
const env={CLOUDBASE_ENV_ID:'test-env',AGENT_ALLOWED_USERNAMES:'owner',IMAGE_EDIT_MODEL:'test-image-editor',IMAGE_EDIT_API_KEY:'secret'};
test('photo editing authenticates username, uses server credentials and returns inline preview only',async()=>{
 let calls=0;
 const handler=createHandler({env,fetchImpl:async(url,options)=>{
  calls++;
  if(url.endsWith('/user/me'))return new Response(JSON.stringify({username:'owner',id:'a'}));
  assert.equal(url,'https://api.openai.com/v1/images/edits');
  assert.equal(options.headers.Authorization,'Bearer secret');
  assert.equal(options.body.get('model'),'test-image-editor');
  assert.match(options.body.get('prompt'),/天蓝色/);
  assert.ok(options.body.get('image') instanceof Blob);
  return new Response(JSON.stringify({data:[{b64_json:png}]}));
 }});
 const r=await handler({accessToken:'session',image:png,prompt:'实物是天蓝色'});
 assert.equal(r.statusCode,200);assert.equal(JSON.parse(r.body).image,png);assert.equal(calls,2);
});
test('client cannot grant itself photo edit access',async()=>{
 let calls=0;
 const h=createHandler({env,fetchImpl:async()=>{calls++;return new Response(JSON.stringify({username:'other'}));}});
 assert.equal((await h({accessToken:'x',username:'owner',image:png,prompt:'提亮'})).statusCode,403);assert.equal(calls,1);
});
test('invalid input, missing configuration and remote URL output are rejected',async()=>{
 await assert.rejects(()=>editImage({image:png,prompt:'',env}),/修图要求/);
 await assert.rejects(()=>editImage({image:'eA==',prompt:'提亮',env}),/PNG/);
 await assert.rejects(()=>editImage({image:png,prompt:'提亮',env:{}}),/IMAGE_EDIT_API_KEY/);
 await assert.rejects(()=>editImage({image:png,prompt:'提亮',env,fetchImpl:async()=>new Response(JSON.stringify({data:[{url:'http://internal'}]}))}),/b64_json/);
});
test('provider errors never expose credentials or provider bodies',async()=>{
 const h=createHandler({env,fetchImpl:async url=>url.endsWith('/user/me')?new Response(JSON.stringify({username:'owner',id:'a'})):new Response('secret-private-details',{status:401})});
 const r=await h({accessToken:'x',image:png,prompt:'提亮'});
 assert.equal(r.statusCode,502);assert.doesNotMatch(r.body,/secret-private/);
});
