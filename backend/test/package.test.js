'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {mkdtempSync, rmSync} = require('node:fs');
const {tmpdir} = require('node:os');
const {join, resolve} = require('node:path');

test('deployment archive runs independently with authenticated wardrobe and model tools', async () => {
  const root = resolve(__dirname, '..');
  execFileSync(process.execPath, [join(root, 'scripts/package-cloudbase.js')]);
  const archive = resolve(root, '../build/wardrobeAgent.zip');
  const entries = execFileSync('unzip', ['-Z1', archive], {encoding:'utf8'}).trim().split('\n');
  assert.ok(entries.includes('index.js'));
  assert.ok(entries.every(path => path === 'index.js' || path === 'package.json' || path.startsWith('src/')));
  const directory = mkdtempSync(join(tmpdir(), 'closet-agent-smoke-'));
  try {
    execFileSync('unzip', ['-q', archive, '-d', directory]);
    const {createHandler, main} = require(join(directory, 'index.js'));
    assert.equal(typeof main, 'function');
    let modelCalls = 0;
    const handler = createHandler({env: {
      CLOUDBASE_ENV_ID:'test-env', LLM_PROVIDER:'deepseek', LLM_MODEL:'deepseek-flash',
      LLM_API_KEY:'test-only', AGENT_ALLOWED_USERNAMES:'owner',
    }, fetchImpl: async (url, options) => {
      const reply = value => ({ok:true, json:async () => value});
      if (url.endsWith('closet_profile_snapshot')) return reply({rows:[{styling_preferences_json:{}}]});
      if (url.endsWith('/user/me')) return reply({sub:'123', username:'owner'});
      if (url.endsWith('closet_sync_snapshot')) {
        assert.equal(options.headers.Authorization, 'Bearer user-token');
        return reply({rows:JSON.parse(options.body).p_collection === 'items' ? [{id:'a',name:'衬衫'}] : []});
      }
      assert.equal(options.headers.Authorization, 'Bearer test-only');
      const outputs = [
        [{type:'function_call',name:'search_wardrobe',arguments:'{"query":""}',call_id:'1'}],
        [{type:'function_call',name:'propose_outfit',arguments:'{"title":"通勤","reason":"简洁","item_ids":["a"]}',call_id:'2'}],
        [{type:'message',content:[{type:'output_text',text:'请确认搭配'}]}],
      ];
      return reply({status:'completed',output:outputs[modelCalls++]});
    }});
    const response = await handler({accessToken:'user-token',message:'帮我搭配'});
    assert.equal(response.statusCode, 200);
    const body = JSON.parse(response.body);
    assert.equal(body.protocol, 2);
    assert.equal(body.proposals[0].items[0].id, 'a');
    assert.equal(modelCalls, 2);
  } finally {
    rmSync(directory, {recursive:true,force:true});
  }
});
