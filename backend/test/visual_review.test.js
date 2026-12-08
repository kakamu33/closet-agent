'use strict';
const {test}=require('node:test');const assert=require('node:assert/strict');
const {createVisualReview}=require('../src/agent/visual_review');
test('visual review sends bounded candidate photos with user corrected colors',async()=>{
 let images=0;
 const review=createVisualReview({env:{LLM_PROVIDER:'deepseek',VISION_LLM_API_KEY:'fake',VISION_LLM_MODEL:'deepseek-flash'},owner:'owner',
  wardrobe:{image:async()=>{images++;return 'https://trusted/thumbnail';}},fetchImpl:async(url,options)=>{
   const body=JSON.parse(options.body);
   const content=body.input[0].content;
   assert.equal(content.filter(c=>c.type==='input_image').length,8);
   assert.ok(content.some(c=>c.text?.includes('实物蓝色')));
   return {ok:true,json:async()=>({status:'completed',output:[{type:'message',content:[{type:'output_text',text:'{"adjust":false,"feedback":"可以"}'}]}]})};
  }});
 const result=await review({proposals:[{title:'通勤',items:Array.from({length:20},(_,i)=>({id:String(i),name:'短裙',color:'实物蓝色'}))}],preferences:{},message:'通勤'});
 assert.equal(images,8);assert.equal(result.adjust,false);
});
