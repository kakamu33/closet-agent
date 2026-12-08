import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import vm from 'node:vm';
import { EventEmitter } from 'node:events';
const { PGlite } = await import(process.env.PGLITE_MODULE ?? '@electric-sql/pglite');
const A='00000000-0000-4000-8000-000000000001', B='00000000-0000-4000-8000-000000000002';
for (const jsonType of ['jsonb','text']) {
  test(`versioned sync, isolation and integrity (${jsonType} columns)`, async t => {
    const pg=new PGlite();
    try {
      await pg.exec(`
        CREATE ROLE authenticated; CREATE ROLE anon;
        CREATE SCHEMA auth; CREATE SCHEMA storage;
        CREATE TABLE auth.users(id uuid PRIMARY KEY);
        INSERT INTO auth.users VALUES ('${A}'),('${B}');
        CREATE FUNCTION auth.uid() RETURNS text LANGUAGE sql AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'') $$;
        GRANT USAGE ON SCHEMA auth TO authenticated,anon;
        CREATE TABLE public.user_profiles(user_id uuid PRIMARY KEY,username text,email text,nickname text,email_verified boolean);
        CREATE TABLE public.wardrobe_items(id uuid PRIMARY KEY,user_id uuid NOT NULL,name text NOT NULL,image_paths_json ${jsonType},tag_ids_json ${jsonType},brand text,color text,notes text,currency text,price numeric,created_at bigint,updated_at bigint,deleted_at bigint);
        CREATE TABLE public.outfits(id uuid PRIMARY KEY,user_id uuid NOT NULL,name text NOT NULL,tags_json ${jsonType},cover_paths_json ${jsonType},entries_json ${jsonType},notes text,created_at bigint,updated_at bigint,deleted_at bigint);
        CREATE TABLE public.wardrobe_tags(id uuid PRIMARY KEY,user_id uuid NOT NULL,name text NOT NULL,parent_id uuid REFERENCES public.wardrobe_tags(id) ON DELETE CASCADE,sort_order integer);
        CREATE TABLE public.outfit_tags(id uuid PRIMARY KEY,user_id uuid NOT NULL,name text NOT NULL,parent_id uuid REFERENCES public.outfit_tags(id) ON DELETE CASCADE,sort_order integer);
        CREATE UNIQUE INDEX wardrobe_tag_position ON public.wardrobe_tags(user_id,coalesce(parent_id,'00000000-0000-0000-0000-000000000000'::uuid),sort_order);
        CREATE TABLE storage.objects(id uuid,owner_id text,bucket_id text,name text);
        GRANT ALL ON ALL TABLES IN SCHEMA public,storage TO authenticated,anon;
        INSERT INTO public.user_profiles(user_id) VALUES ('${A}'),('${B}');
      `);
      for(const name of ['001_sync_integrity.sql','002_owner_policies.sql','003_versioned_sync.sql','005_item_details.sql','006_assistant_conversations.sql']) {
        await pg.exec(await readFile(new URL(`../../database/migrations/${name}`,import.meta.url),'utf8'));
      }
      async function owner(id=A) {
        await pg.exec('RESET ROLE');
        await pg.query("SELECT set_config('request.jwt.claim.sub',$1,false)",[id]);
        await pg.exec('SET ROLE authenticated');
      }
      async function apply(collection,command) {
        return (await pg.query('SELECT public.closet_sync_apply($1,$2::jsonb) AS r',[collection,JSON.stringify(command)])).rows[0].r;
      }
      async function snapshot(collection) {return (await pg.query('SELECT public.closet_sync_snapshot($1) AS r',[collection])).rows[0].r;}
      function command(op,id,value={},base=0) {return {op,_mutation:randomUUID(),_base:{[id]:base},...(op==='delete'?{id}:{value:{id,...value}})};}
      const item=randomUUID(); let initialCommand;
      const shirt={name:'shirt',image_paths_json:'[]',tag_ids_json:'[]',currency:'CNY',price:123,created_at:1,updated_at:1};
      await owner();
      await t.test('create and repeat acknowledgement are idempotent', async()=>{
        const cmd=command('save',item,shirt); initialCommand=cmd;
        const result=await apply('items',cmd);
        assert.equal(result.status,'ok'); assert.equal(result.versions[item],1);
        assert.deepEqual(await apply('items',cmd),result);
        const s=await snapshot('items'); assert.equal(s.rows.length,1); assert.equal(s.rows[0].sync_version,1);
      });
      await t.test('owner isolation and cross-owner id collision',async()=>{
        await owner(B); assert.equal((await snapshot('items')).rows.length,0);
        await assert.rejects(apply('items',command('save',item,{...shirt,name:'intruder'})),/ownership/i);
        await owner(); assert.equal((await snapshot('items')).rows[0].name,'shirt');
      });
      await t.test('stale updates conflict instead of overwriting a different edited field',async()=>{
        assert.equal((await apply('items',command('save',item,{...shirt,name:'new name'},1))).status,'ok');
        assert.equal((await apply('items',command('save',item,{...shirt,notes:'offline notes'},1))).status,'conflict');
        assert.equal((await snapshot('items')).rows[0].name,'new name');
        assert.equal((await apply('items',initialCommand)).versions[item],1);
        assert.equal((await snapshot('items')).rows[0].name,'new name');
      });
      await t.test('direct legacy mutations cannot bypass CAS',async()=>{
        await assert.rejects(pg.query('DELETE FROM public.wardrobe_items WHERE id=$1',[item]),/permission/i);
        await assert.rejects(pg.query('SELECT public.reorder_closet_tags($1,$2::jsonb)',['wardrobe_tags','[]']),/permission/i);
      });
      const look=randomUUID();
      const lookValue={name:'look',tags:[],photos:[],entries:[{item_id:item,name:'shirt',image_path:null}],created_at:1,updated_at:1};
      await apply('outfits',command('save',look,lookValue));
      await t.test('deletion cleans references and advances dependent versions',async()=>{
        const before=(await snapshot('items')).versions[item];
        await apply('items',command('delete',item,{},before));
        const s=await snapshot('items'); assert.ok(s.deleted.includes(item)); assert.equal(s.rows.length,0);
        const o=await snapshot('outfits');
        const entries=typeof o.rows[0].entries_json==='string'?JSON.parse(o.rows[0].entries_json):o.rows[0].entries_json;
        assert.equal(entries[0].item_id,null); assert.equal(o.versions[look],2);
        assert.equal((await apply('outfits',command('save',look,lookValue,1))).status,'conflict');
      });
      await t.test('tombstones reject both stale edits and delayed creates',async()=>{
        for(const base of [0,1]) {const r=await apply('items',command('save',item,shirt,base)); assert.equal(r.status,'conflict'); assert.equal(r.deleted,true);}
        assert.equal((await snapshot('items')).rows.length,0);
      });
      await t.test('live same-owner references are required',async()=>{
        await owner(B);
        const bItem=randomUUID(); await apply('items',command('save',bItem,shirt));
        await owner();
        await assert.rejects(apply('outfits',command('save',randomUUID(),{...lookValue,entries:[{item_id:bItem,name:'foreign'}]})),/unavailable/i);
      });
      await t.test('versioned reorder is atomic and respects unique positions',async()=>{
        const x=randomUUID(),y=randomUUID();
        await apply('wardrobe_tags',{op:'save',_mutation:randomUUID(),_base:{},values:[{id:x,name:'x',sort_order:0},{id:y,name:'y',sort_order:1}]});
        const result=await apply('wardrobe_tags',{op:'reorder',_mutation:randomUUID(),_base:{[x]:1,[y]:1},values:[{id:x,sort_order:1},{id:y,sort_order:0}]});
        assert.equal(result.status,'ok');
        let s=await snapshot('wardrobe_tags'); assert.equal(s.rows.find(r=>r.id===x).sort_order,1);
        const rejected=await apply('wardrobe_tags',{op:'reorder',_mutation:randomUUID(),_base:{[x]:1,[y]:1},values:[{id:x,sort_order:0},{id:y,sort_order:1}]});
        assert.equal(rejected.status,'conflict');
        s=await snapshot('wardrobe_tags'); assert.equal(s.rows.find(r=>r.id===x).sort_order,1);
      });
      await t.test('cross-owner media and cyclic tags are rejected',async()=>{
        await assert.rejects(apply('items',command('save',randomUUID(),{...shirt,image_paths_json:JSON.stringify([`storage://closet-private/${B}/photo`])})),/ownership/i);
        const id=randomUUID();
        await apply('wardrobe_tags',{op:'save',_mutation:randomUUID(),_base:{},values:[{id,name:'root',sort_order:10}]});
        await assert.rejects(apply('wardrobe_tags',{op:'save',_mutation:randomUUID(),_base:{[id]:1},values:[{id,name:'root',parent_id:id,sort_order:10}]}),/itself/i);
      });
      await t.test('snapshot contains more than 200 records without live pagination',async()=>{
        await pg.exec('RESET ROLE');
        for(let i=0;i<205;i++) await pg.query(`INSERT INTO public.wardrobe_items(id,user_id,name,image_paths_json,tag_ids_json) VALUES($1,$2,$3,'[]','[]')`,[randomUUID(),A,`item ${i}`]);
        await owner(); assert.equal((await snapshot('items')).rows.length,205);
      });
      await t.test('item facts and original photos round-trip, preserve legacy omitted fields and enforce ownership',async()=>{
        const id=randomUUID();
        const details={size:'M',material:'棉',warmth:'轻薄',status:'laundry',seasons:['夏季'],originals:{[`storage://closet-private/${A}/edited`]:`storage://closet-private/${A}/original`}};
        await apply('items',command('save',id,{...shirt,details_json:JSON.stringify(details)}));
        let snap=await snapshot('items');
        assert.equal(snap.item_details,1);
        assert.deepEqual(snap.rows.find(r=>r.id===id).details_json,details);
        await apply('items',command('save',id,{...shirt,name:'legacy edit'},1));
        snap=await snapshot('items');
        assert.deepEqual(snap.rows.find(r=>r.id===id).details_json,details);
        assert.equal((await apply('items',command('save',id,{...shirt,details_json:{}},1))).status,'conflict');
        await assert.rejects(apply('items',command('save',id,{...shirt,details_json:{originals:{[`storage://closet-private/${A}/edited`]:`storage://closet-private/${B}/private`}}},2)),/Original image/);
        await apply('items',command('delete',id,{},2));
      });
      await t.test('a deleted Auth account cannot use a still-valid subject claim',async()=>{
        const chatA=randomUUID(),chatB=randomUUID();
        const saveChat=async(id)=>pg.query('SELECT public.closet_chat_apply($1::jsonb)',[JSON.stringify({op:'save',_mutation:randomUUID(),_base:{},value:{id,title:'history',content_json:{turns:[]},created_at:1,updated_at:1}})]);
        await owner(A);await saveChat(chatA);await owner(B);await saveChat(chatB);await owner(A);
        await pg.exec('RESET ROLE');
        const context={exports:{},Buffer,process:{env:{TCB_ENV:'test'}},console:{log(){},error(){}},require(name){
          if(name==='tencentcloud-sdk-nodejs-tcb')return {tcb:{v20180608:{Client:class {async ExecutePGSql({Sql}){await pg.exec(Sql);return {};}}}}};
          if(name==='https')return {request(_options,callback){const req=new EventEmitter();req.destroy=()=>{};req.end=()=>{const res=new EventEmitter();res.statusCode=200;callback(res);res.emit('data','[]');res.emit('end');};return req;}};
          throw new Error(name);
        }};
        vm.runInNewContext(await readFile(new URL('../../cloudfunctions/deleteAccount/index.js',import.meta.url),'utf8'),context);
        const token=`header.${Buffer.from(JSON.stringify({sub:A})).toString('base64url')}.test-signature`;
        const deleted=await context.exports.main({accessToken:token});assert.equal(deleted.statusCode,200);
        assert.equal((await pg.query('SELECT * FROM public.closet_sync_entities WHERE user_id=$1',[A])).rows.length,0);
        assert.equal((await pg.query('SELECT * FROM public.closet_sync_receipts WHERE user_id=$1',[A])).rows.length,0);
        assert.equal((await pg.query('SELECT * FROM auth.users WHERE id=$1',[B])).rows.length,1);
        assert.equal((await pg.query('SELECT * FROM public.assistant_sessions WHERE user_id=$1',[A])).rows.length,0);
        assert.equal((await pg.query('SELECT * FROM public.assistant_sessions WHERE user_id=$1',[B])).rows.length,1);
        await owner();
        await assert.rejects(snapshot('items'),/Active account/i);
        await assert.rejects(apply('items',command('save',randomUUID(),shirt)),/Active account/i);
        assert.equal((await pg.query('SELECT * FROM public.wardrobe_items')).rows.length,0);
      });
      await t.test('anonymous cannot invoke privileged synchronization',async()=>{
        await pg.exec('RESET ROLE; SET ROLE anon');
        await assert.rejects(snapshot('items'),/permission/i);
      });
    } finally {await pg.close();}
  });
}
