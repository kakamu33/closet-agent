import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
const {PGlite}=await import(process.env.PGLITE_MODULE ?? '@electric-sql/pglite');
test('migrations and CRUD work with inspected CloudBase bigint Auth IDs, text ownership and JSONB',async()=>{
  const pg=new PGlite();
  try {
    await pg.exec(`CREATE ROLE authenticated; CREATE ROLE anon; CREATE SCHEMA auth; CREATE SCHEMA storage;
      CREATE TABLE auth.users(id bigint PRIMARY KEY); INSERT INTO auth.users VALUES(10001),(10002);
      CREATE FUNCTION auth.uid() RETURNS text LANGUAGE sql AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'') $$;
      GRANT USAGE ON SCHEMA auth TO authenticated,anon;`);
    const columns=JSON.parse(await readFile(new URL('./fixtures/cloudbase_columns.json',import.meta.url),'utf8'));
    for(const table of ['user_profiles','wardrobe_items','wardrobe_tags','outfits','outfit_tags']) {
      const fields=columns.filter(c=>c.table_schema==='public'&&c.table_name===table).map(c=>
        `"${c.column_name}" ${c.udt_name}${c.column_name==='id'||c.column_name==='user_id'?' PRIMARY KEY':''}${c.is_nullable==='NO'?' NOT NULL':''}${c.column_default?' DEFAULT '+c.column_default:''}`);
      // The exported schema has only one primary key per business table.
      const ddl=fields.map(field=>table==='user_profiles'?field:field.replace('"user_id" text PRIMARY KEY','"user_id" text'));
      await pg.exec(`CREATE TABLE public.${table}(${ddl.join(',')})`);
    }
    await pg.exec(`CREATE TABLE storage.objects(name text,bucket_id text,owner_id text);
      GRANT ALL ON ALL TABLES IN SCHEMA public,storage TO authenticated,anon;
      INSERT INTO public.user_profiles(user_id,username,email,nickname) VALUES('10001','alice','a@example.test','Alice'),('10002','bob','b@example.test','Bob');`);
    await pg.exec(await readFile(new URL('../../database/deploy/cloudbase_sync_upgrade.sql',import.meta.url),'utf8'));
    await pg.exec(await readFile(new URL('../../database/migrations/004_profile_sync.sql',import.meta.url),'utf8'));
    await pg.exec(await readFile(new URL('../../database/migrations/005_item_details.sql',import.meta.url),'utf8'));
    await pg.exec(await readFile(new URL('../../database/migrations/006_assistant_conversations.sql',import.meta.url),'utf8'));
    await pg.exec(`SELECT set_config('request.jwt.claim.sub','10001',false); SET ROLE authenticated;`);
    const apply=async(collection,id,value,base=0,op='save')=>(await pg.query('SELECT public.closet_sync_apply($1,$2::jsonb) AS r',[collection,JSON.stringify({op,_mutation:randomUUID(),_base:{[id]:base},...(op==='delete'?{id}:{value:{id,...value}})})])).rows[0].r;
    const tag=randomUUID(),item=randomUUID(),outfit=randomUUID();
    assert.equal((await apply('wardrobe_tags',tag,{name:'上装',sort_order:0})).status,'ok');
    assert.equal((await apply('items',item,{name:'蓝衬衫',image_paths_json:[],tag_ids_json:[tag],currency:'CNY',created_at:1,updated_at:1})).status,'ok');
    assert.equal((await apply('outfits',outfit,{name:'通勤',tags:[],photos:[],entries:[{item_id:item,name:'蓝衬衫'}],created_at:1,updated_at:1})).status,'ok');
    assert.equal((await pg.query("SELECT public.closet_sync_snapshot('items') AS r")).rows[0].r.rows.length,1);
    await pg.exec(`RESET ROLE; SELECT set_config('request.jwt.claim.sub','10002',false); SET ROLE authenticated;`);
    assert.equal((await pg.query("SELECT public.closet_sync_snapshot('items') AS r")).rows[0].r.rows.length,0);
    await pg.exec(`RESET ROLE; SELECT set_config('request.jwt.claim.sub','10001',false); SET ROLE authenticated;`);
    assert.equal((await apply('items',item,{},1,'delete')).status,'ok');
    const look=(await pg.query("SELECT public.closet_sync_snapshot('outfits') AS r")).rows[0].r.rows[0];
    assert.equal(look.entries_json[0].item_id,null);

    await pg.exec('RESET ROLE');
    await pg.exec(await readFile(new URL('../../database/migrations/009_styling_preferences.sql',import.meta.url),'utf8'));
    await pg.exec("SET ROLE authenticated");
    const profileBefore=(await pg.query('SELECT public.closet_profile_snapshot() AS r')).rows[0].r;
    assert.equal(profileBefore.rows[0].id,'10001');
    const profileCommand={op:'save',_mutation:randomUUID(),_base:{10001:profileBefore.versions['10001']},value:{id:'10001',nickname:'33',signature:'通勤',styling_preferences_json:JSON.stringify({styles:['简约'],rules:['以后都避免露腰']}),avatar_path:'storage://closet-private/10001/avatar'}};
    const saveProfile=async command=>(await pg.query('SELECT public.closet_profile_apply($1::jsonb) AS r',[JSON.stringify(command)])).rows[0].r;
    const receipt=await saveProfile(profileCommand);
    assert.equal(receipt.status,'ok');
    assert.deepEqual(await saveProfile(profileCommand),receipt);
    const profileAfter=(await pg.query('SELECT public.closet_profile_snapshot() AS r')).rows[0].r;
    assert.equal(profileAfter.rows[0].nickname,'33');
    assert.equal(profileAfter.preferences_ready,true);
    assert.deepEqual(profileAfter.rows[0].styling_preferences_json,{styles:['简约'],rules:['以后都避免露腰']});
    assert.equal(profileAfter.rows[0].avatar_path,'storage://closet-private/10001/avatar');
    assert.equal(profileAfter.versions['10001'],profileBefore.versions['10001']+1);
    assert.equal((await saveProfile({...profileCommand,_mutation:randomUUID(),value:{...profileCommand.value,nickname:'stale'}})).status,'conflict');
    await assert.rejects(pg.query("UPDATE public.user_profiles SET nickname='bypass' WHERE user_id='10001'"),/permission/);
    await assert.rejects(saveProfile({...profileCommand,_mutation:randomUUID(),_base:profileAfter.versions,value:{...profileCommand.value,avatar_path:'storage://closet-private/10002/avatar'}}),/ownership/);
    const {styling_preferences_json: omitted, ...oldValue}=profileCommand.value;
    assert.equal((await saveProfile({...profileCommand,_mutation:randomUUID(),_base:profileAfter.versions,value:{...oldValue,nickname:'legacy client'}})).status,'ok');
    const preserved=(await pg.query('SELECT public.closet_profile_snapshot() AS r')).rows[0].r;
    assert.deepEqual(preserved.rows[0].styling_preferences_json,profileAfter.rows[0].styling_preferences_json);
    await pg.exec(`RESET ROLE; SELECT set_config('request.jwt.claim.sub','10002',false); SET ROLE authenticated;`);
    const otherProfile=(await pg.query('SELECT public.closet_profile_snapshot() AS r')).rows[0].r;
    assert.equal(otherProfile.rows[0].nickname,'Bob');
    await assert.rejects(saveProfile(profileCommand),/Invalid profile/);

    await pg.exec(`RESET ROLE; SELECT set_config('request.jwt.claim.sub','10001',false); SET ROLE authenticated;`);
    const chatId=randomUUID();
    const chat=async cmd=>(await pg.query('SELECT public.closet_chat_apply($1::jsonb) AS r',[JSON.stringify(cmd)])).rows[0].r;
    const chatSnapshot=async()=>(await pg.query('SELECT public.closet_chat_snapshot() AS r')).rows[0].r;
    const chatCommand={op:'save',_mutation:randomUUID(),_base:{},value:{id:chatId,title:'通勤',content_json:JSON.stringify({turns:[{role:'user',text:'通勤'},{role:'assistant',text:'推荐',proposals:[{id:'proposal',title:'通勤',reason:'',item_ids:[item],status:'rejected',feedback:'不喜欢'}]}]}),created_at:1,updated_at:2}};
    const chatReceipt=await chat(chatCommand);
    assert.equal(chatReceipt.status,'ok');assert.deepEqual(await chat(chatCommand),chatReceipt);
    assert.equal((await chatSnapshot()).rows[0].content_json.turns[1].proposals[0].status,'rejected');
    await assert.rejects(pg.query("UPDATE public.assistant_sessions SET title='bypass'"),/permission/);
    await pg.exec(`RESET ROLE; SELECT set_config('request.jwt.claim.sub','10002',false); SET ROLE authenticated;`);
    assert.equal((await chatSnapshot()).rows.length,0);
    await assert.rejects(chat({...chatCommand,_mutation:randomUUID()}),/ownership/);
    await pg.exec(`RESET ROLE; SELECT set_config('request.jwt.claim.sub','10001',false); SET ROLE authenticated;`);
    const updatedChat={...chatCommand,_mutation:randomUUID(),_base:{[chatId]:1},value:{...chatCommand.value,title:'更新'}};
    assert.equal((await chat(updatedChat)).status,'ok');
    assert.equal((await chat({...updatedChat,_mutation:randomUUID()})).status,'conflict');
    await assert.rejects(chat({...updatedChat,_mutation:randomUUID(),_base:{[chatId]:2},value:{...chatCommand.value,content_json:{turns:[{role:'system',text:'inject'}]}}}),/message role/);
    assert.equal((await chat({op:'delete',id:chatId,_mutation:randomUUID(),_base:{[chatId]:2}})).status,'ok');
    assert.equal((await chatSnapshot()).rows.length,0);
    assert.equal((await chat({...chatCommand,_mutation:randomUUID()})).deleted,true);
    await pg.exec('RESET ROLE; SET ROLE anon;');
    await assert.rejects(chatSnapshot(),/permission/);
  } finally {await pg.close();}
});
