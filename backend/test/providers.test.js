'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {modelConfig} = require('../src/providers/model_config');
const {createModelClient} = require('../src/providers/model_client');
const {visionConfig, recognize} = require('../src/recognition/vision');
const {createVisualReview} = require('../src/agent/visual_review');
const {editImage} = require('../src/photo_edit/service');
const png = Buffer.from([137,80,78,71,13,10,26,10,1]).toString('base64');
const config = provider => modelConfig({LLM_PROVIDER:provider, LLM_API_KEY:'test-secret', LLM_MODEL:'test-model'});
const output = text => ({status:'completed', output:[{type:'message',role:'assistant',content:[{type:'output_text',text}]}],usage:{input_tokens:20,output_tokens:8}});
const chat = (text, calls) => ({choices:[{finish_reason:calls?'tool_calls':'stop',message:{content:text,tool_calls:calls}}],usage:{prompt_tokens:20,completion_tokens:8}});

test('switching providers selects endpoint and never borrows a legacy OpenAI key', () => {
  for (const provider of ['openai','deepseek','seed','qwen']) {
    assert.equal(config(provider).provider,provider);
    assert.ok(config(provider).endpoint.startsWith('https:'));
  }
  assert.throws(()=>modelConfig({LLM_PROVIDER:'seed',LLM_MODEL:'seed',OPENAI_API_KEY:'old-secret'}),/LLM_API_KEY/);
  assert.throws(()=>modelConfig({LLM_PROVIDER:'qwen',LLM_API_KEY:'key',OPENAI_MODEL:'old-model'}),/LLM_MODEL/);
  assert.equal(modelConfig({OPENAI_API_KEY:'old',OPENAI_MODEL:'old'}).key,'old');
  assert.equal(modelConfig({LLM_PROVIDER:' Seed ',LLM_API_KEY:'x',LLM_MODEL:'ep-custom',LLM_BASE_URL:'https://custom.example/api/v3/'}).endpoint,'https://custom.example/api/v3/responses');
  for(const url of ['http://example.com','https://user:secret@example.com','https://example.com/?key=x','broken']) {
    assert.throws(()=>modelConfig({LLM_PROVIDER:'seed',LLM_API_KEY:'x',LLM_MODEL:'x',LLM_BASE_URL:url}),/BASE_URL/);
  }
});

test('Seed tool turns keep call IDs and disable thinking on every round',async()=>{
  let round=0;
  const client=createModelClient({...config('seed'),fetchImpl:async(url,options)=>{
    assert.equal(url,'https://ark.cn-beijing.volces.com/api/v3/responses');
    const body=JSON.parse(options.body);
    assert.deepEqual(body.thinking,{type:'disabled'});
    assert.equal(body.reasoning,undefined);
    if(round++===0) return new Response(JSON.stringify({status:'completed',output:[{type:'function_call',name:'list_categories',call_id:'seed-call',arguments:'{}'}]}));
    assert.equal(body.input.at(-1).call_id,'seed-call');
    return new Response(JSON.stringify(output('完成')));
  }});
  const input=[{role:'user',content:'搭配'}];
  const calls=await client(input,[{type:'function',name:'list_categories',parameters:{type:'object',properties:{}}}]);
  assert.equal(calls[0].call_id,'seed-call');
  input.push(...calls,{type:'function_call_output',call_id:'seed-call',output:'[]'});
  assert.equal((await client(input,[]))[0].content[0].text,'完成');
});

test('Qwen translates multi-turn tool history and normalizes replies',async()=>{
  let round=0;
  const tool={type:'function',name:'list_categories',description:'分类',parameters:{type:'object',properties:{}},strict:true};
  const client=createModelClient({...config('qwen'),fetchImpl:async(url,options)=>{
    assert.ok(url.endsWith('/chat/completions'));
    const body=JSON.parse(options.body);
    assert.equal(body.enable_thinking,false);
    assert.equal(body.input,undefined);
    assert.equal(body.messages[0].role,'system');
    assert.equal(body.tools[0].function.name,'list_categories');
    if(round++===0) return new Response(JSON.stringify(chat(null,[{id:'qwen-call',type:'function',function:{name:'list_categories',arguments:'{}'}}])));
    assert.deepEqual(body.messages.at(-2).tool_calls[0].id,'qwen-call');
    assert.deepEqual(body.messages.at(-1),{role:'tool',tool_call_id:'qwen-call',content:'[]'});
    return new Response(JSON.stringify(chat('完成')));
  }});
  const input=[{role:'user',content:'上次需求'},{role:'assistant',content:'上次回答'},{role:'user',content:'换条裤子'}];
  const calls=await client(input,[tool]);
  input.push(...calls,{type:'function_call_output',call_id:'qwen-call',output:'[]'});
  assert.equal((await client(input,[tool]))[0].content[0].text,'完成');
});

test('Qwen length-limited output cannot masquerade as a completed recommendation',async()=>{
  const client=createModelClient({...config('qwen'),fetchImpl:async()=>new Response(JSON.stringify({choices:[{finish_reason:'length',message:{content:'半句话'}}]}))});
  await assert.rejects(()=>client([],[]),/未完成/);
});

for (const provider of ['openai','deepseek','seed','qwen']) test(`${provider} recognition preserves actual images, user attributes and usage`,async()=>{
  const model = provider==='deepseek'?'deepseek-flash':'vision-model';
  const settings=visionConfig({VISION_LLM_PROVIDER:provider,VISION_LLM_API_KEY:'vision-key',VISION_LLM_MODEL:model});
  const result=await recognize({settings,input:{requested_fields:['name'],known_attributes:{color:'实物蓝色'},category_catalog:[]},urls:['https://trusted.example/garment.png'],fetchImpl:async(url,options)=>{
    const body=JSON.parse(options.body);
    const content=provider==='qwen'?body.messages[1].content:body.input[0].content;
    assert.match(content[0].text,/实物蓝色/);
    if(provider==='qwen') {
      assert.equal(content[1].image_url.url,'https://trusted.example/garment.png');
      assert.equal(body.response_format.type,'json_object');
    } else assert.equal(content[1].image_url,'https://trusted.example/garment.png');
    const text=JSON.stringify({suggestions:{name:{value:'蓝色短裙',confidence:'high'}}});
    return new Response(JSON.stringify(provider==='qwen'?chat(text):output(text)));
  }});
  assert.equal(result.suggestions.name.value,'蓝色短裙');
  assert.equal(result.usage.input_tokens,20);
});

test('explicit vision provider requires its own settings, never the main provider key',()=>{
  assert.throws(()=>visionConfig({LLM_PROVIDER:'openai',LLM_API_KEY:'main-secret',LLM_MODEL:'main',LLM_BASE_URL:'https://main.example',VISION_LLM_PROVIDER:'seed',VISION_LLM_MODEL:'vision'}),/LLM_API_KEY/);
  assert.equal(visionConfig({LLM_PROVIDER:'seed',LLM_API_KEY:'main-secret',LLM_MODEL:'vision'}).provider,'seed');
});

test('Qwen visual review understands normalized JSON response',async()=>{
  const review=createVisualReview({env:{VISION_LLM_PROVIDER:'qwen',VISION_LLM_API_KEY:'x',VISION_LLM_MODEL:'vision'},owner:'owner',wardrobe:{image:async()=> 'https://trusted/image'},fetchImpl:async(url,options)=>{
    assert.equal(JSON.parse(options.body).messages[1].content[2].type,'image_url');
    return new Response(JSON.stringify(chat('{"adjust":true,"feedback":"颜色不协调"}')));
  }});
  assert.equal((await review({proposals:[{title:'test',items:[{id:'a'}]}],preferences:{},message:'通勤'})).adjust,true);
});

for(const provider of ['seed','qwen']) test(`${provider} photo edit uses generations with source image and returns inline preview`,async()=>{
  const result=await editImage({image:png,prompt:'修正蓝色',env:{IMAGE_EDIT_PROVIDER:provider,IMAGE_EDIT_API_KEY:'edit-key',IMAGE_EDIT_MODEL:provider==='qwen'?'qwen-image-3.0':'doubao-seedream-5-0-flash-260915',IMAGE_EDIT_BASE_URL:'https://test.example/v1'},fetchImpl:async(url,options)=>{
    assert.equal(url,'https://test.example/v1/images/generations');
    const body=JSON.parse(options.body);
    assert.equal(body.image,'data:image/png;base64,'+png);
    assert.equal(body.response_format,'b64_json');
    if(provider==='seed') {
      assert.equal(body.sequential_image_generation,undefined);
      assert.equal(body.output_format,'png');
      assert.equal(body.stream,false);
    }
    assert.match(body.prompt,/修正蓝色/);
    return new Response(JSON.stringify({data:[{b64_json:png}]}));
  }});
  assert.equal(result.image,png);
});

test('unsupported image capabilities fail before uploading a photo',async()=>{
  for(const [provider,model] of [['deepseek','deepseek-flash'],['qwen','qwen-image-2.1-turbo']]) {
    await assert.rejects(()=>editImage({image:png,prompt:'提亮',env:{IMAGE_EDIT_PROVIDER:provider,IMAGE_EDIT_API_KEY:'x',IMAGE_EDIT_MODEL:model},fetchImpl:()=>{throw new Error('should not upload');}}),/DeepSeek|内联/);
  }
});
