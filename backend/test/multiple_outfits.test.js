'use strict';
const {test}=require('node:test');const assert=require('node:assert/strict');
const {outfitCount}=require('../src/agent/outfit_count');
const {runAgent}=require('../src/agent/orchestrator');
const {createTools}=require('../src/agent/tools');
const items=[{id:'shirt',name:'白色T恤',details_json:{garment_role:'top'}},...['a','b','c'].map(id=>({id,name:id+'裤子',details_json:{garment_role:'bottom'}}))];
const outfit=id=>({title:'方案'+id,reason:'不同裤子',item_ids:['shirt',id]});
const call=(name,args,id='call')=>({type:'function_call',name,arguments:JSON.stringify(args),call_id:id});
test('count uses explicit selector or bounded natural language without mistaking an ordinal for count',()=>{
 for(const [message,count] of [['通勤',1],['给我两套',2],['3 套',3],['先两套，算了只要一套',1],['换第二套',1],['修改第12套',1],['几套搭配',3]]) assert.equal(outfitCount(message),count);
 assert.equal(outfitCount('给我三套',2),2);
 for(const explicit of [0,4,'2',1.5]) assert.throws(()=>outfitCount('通勤',explicit),/1～3/);
 assert.throws(()=>outfitCount('给我四套'),/最多/);
});
test('three distinct proposals share one search and return independent IDs',async()=>{
 let rounds=0;
 const result=await runAgent({message:'给我三套通勤',items,categories:[],requiredItemId:'shirt',model:async(input)=>{
  rounds++;
  if(rounds===1) return [call('search_wardrobe',{query:''})];
  assert.match(input.at(-1).output,/shirt/);
  return [call('propose_outfits',{outfits:['a','b','c'].map(outfit)})];
 }});
 assert.equal(rounds,2);assert.equal(result.proposals.length,3);
 assert.equal(new Set(result.proposals.map(p=>p.id)).size,3);
 assert.ok(result.proposals.every(p=>p.items.some(i=>i.id==='shirt')));
});
test('batch proposal validates atomically and cannot return duplicate or foreign combinations',async()=>{
 const box=createTools({items,categories:[],maxProposals:3,requiredItemId:'shirt'});
 await box.execute('search_wardrobe',{query:''});
 for(const values of [[outfit('a'),outfit('a')],[outfit('a'),outfit('foreign')],[outfit('a'),{title:'wrong',reason:'',item_ids:['b']}]]) {
  assert.ok((await box.execute('propose_outfits',{outfits:values})).error);
  assert.equal(box.proposals.length,0);
 }
 assert.equal((await box.execute('propose_outfits',{outfits:[outfit('a'),outfit('b')]})).status,'draft');
});
test('insufficient valid combinations return an explicit partial result, never repeat to fill slots',async()=>{
 let rounds=0;
 const result=await runAgent({message:'三套',items,categories:[],model:async()=>{
  rounds++;
  if(rounds===1) return [call('search_wardrobe',{query:''})];
  if(rounds===2) return [call('propose_outfit',outfit('a'))];
  return [{type:'message',content:[{type:'output_text',text:'只有一套'}]}];
 }});
 assert.equal(result.proposals.length,1);assert.match(result.message,/未凑满3套/);
});
test('individual proposal path also enforces the requested count',async()=>{
 const box=createTools({items,categories:[],maxProposals:1});await box.execute('search_wardrobe',{query:''});
 assert.equal((await box.execute('propose_outfit',outfit('a'))).status,'draft');
 assert.ok((await box.execute('propose_outfit',outfit('b'))).error);assert.equal(box.proposals.length,1);
});
