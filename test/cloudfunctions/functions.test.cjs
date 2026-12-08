const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { EventEmitter } = require('node:events');

function loadDeletion({fail = false} = {}) {
  const statements = [], logs = [];
  const context = {
    exports: {}, Buffer,
    process: {env: {TCB_ENV: 'test'}},
    console: {log: (...args) => logs.push(args.join(' ')), error: (...args) => logs.push(args.join(' '))},
    require: (name) => {
      if (name === 'tencentcloud-sdk-nodejs-tcb') return {tcb: {v20180608: {Client: class {
        async ExecutePGSql({Sql}) { statements.push(Sql); if (fail) throw new Error('private db error'); return {}; }
      }}}};
      if (name === 'https') return {request: (_, callback) => {
        const req = new EventEmitter(); req.destroy = () => {};
        req.end = () => {
          const res = new EventEmitter(); res.statusCode = 200;
          callback(res); res.emit('data', '[]'); res.emit('end');
        };
        return req;
      }};
      throw new Error(name);
    },
  };
  vm.runInNewContext(fs.readFileSync('cloudfunctions/deleteAccount/index.js', 'utf8'), context);
  return {main: context.exports.main, statements, logs};
}
const token = `header.${Buffer.from(JSON.stringify({sub:'00000000-0000-4000-8000-000000000001'})).toString('base64url')}.secret-signature`;

test('deleteAccount uses one transaction statement and never logs bearer token', async () => {
  const fn = loadDeletion();
  const result = await fn.main({accessToken: token});
  assert.equal(result.statusCode, 200);
  assert.equal(fn.statements.length, 1);
  assert.match(fn.statements[0], /^DO \$delete_account\$ BEGIN/);
  assert.match(fn.statements[0], /DELETE FROM auth.users/);
  assert.match(fn.statements[0], /DELETE FROM public.closet_sync_receipts/);
  assert.match(fn.statements[0], /DELETE FROM public.closet_sync_entities/);
  assert.ok(fn.statements[0].indexOf('DELETE FROM public.outfits') < fn.statements[0].indexOf('DELETE FROM public.closet_sync_entities'));
  assert.ok(fn.logs.every(line => !line.includes(token) && !line.includes('secret-signature')));
});

test('deleteAccount failure is reported without leaking database details', async () => {
  const fn = loadDeletion({fail: true});
  const result = await fn.main({accessToken: token});
  assert.equal(result.statusCode, 500);
  assert.equal(fn.statements.length, 1);
  assert.ok(!result.body.includes('private db error'));
});

test('missing credentials cannot trigger deletion', async () => {
  const fn = loadDeletion();
  assert.equal((await fn.main({})).statusCode, 401);
  assert.equal(fn.statements.length, 0);
});

function loadCutout(fetch, env = {TCB_ENV:'test', POOF_BG_API_KEY:'server-secret'}) {
  const context = {exports: {}, process: {env},
    Buffer, Blob, FormData, AbortSignal, fetch};
  vm.runInNewContext(fs.readFileSync('cloudfunctions/removeBackground/index.js','utf8'),context);
  return context.exports.main;
}

test('cutout does not contact Poof when authentication fails', async () => {
  const requests = [];
  const main = loadCutout(async (url) => { requests.push(url); return {ok:false,status:401}; });
  assert.equal((await main({accessToken:'invalid',image:Buffer.from('image').toString('base64')})).statusCode,401);
  assert.equal(requests.length,1);
});

test('cutout rejects oversized input before authentication or billing', async () => {
  const main = loadCutout(async () => { throw new Error('must not run'); });
  assert.equal((await main({accessToken:'test',image:'A'.repeat(6*1024*1024)})).statusCode,400);
});

test('cutout reports missing server key without contacting provider', async()=>{
  const main=loadCutout(async()=>{throw Error('must not run')},{CLOUDBASE_ENV_ID:'test'});
  const result=await main({accessToken:'token',image:'aW1hZ2U='});
  assert.equal(result.statusCode,503);
  assert.match(JSON.parse(result.body).error,/POOF_BG_API_KEY/);
});
for (const [status,hint] of [[401,'API Key'],[402,'额度'],[403,'权限'],[429,'频繁']]) {
  test(`cutout separates upstream ${status} from authentication and configuration`,async()=>{
    const main=loadCutout(async(url, options)=>{
      if(url.includes('/auth/')) return {ok:true};
      assert.equal(options.headers['x-api-key'],'server-secret');
      assert.ok(options.body.has('file'));
      return {ok:false,status};
    },{CLOUDBASE_ENV_ID:'test',POOF_BG_API_KEY:'server-secret'});
    const result=await main({accessToken:'token',image:'aW1hZ2U='});
    assert.match(JSON.parse(result.body).error,new RegExp(hint));
    assert.ok(!result.body.includes('server-secret'));
  });
}
test('cutout sends only server key and returns image bytes', async()=>{
  const image=Buffer.from([137,80,78,71]);
  const main=loadCutout(async(url,options)=> url.includes('/auth/') ? {ok:true} : {
    ok:true,headers:{get:()=> 'image/png'},arrayBuffer:async()=>image,
  });
  const result=await main({accessToken:'token',image:'aW1hZ2U=',POOF_BG_API_KEY:'client-key'});
  assert.equal(result.statusCode,200);
  assert.equal(JSON.parse(result.body).image,image.toString('base64'));
});
