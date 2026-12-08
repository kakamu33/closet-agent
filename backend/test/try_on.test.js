'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createHandler } = require('../src/adapters/cloudbase/try_on');

const env = {
  CLOUDBASE_ENV_ID: 'test-env',
  CLOUDBASE_MEDIA_BUCKET: 'media',
  AGENT_ALLOWED_USERNAMES: 'tester',
  API_KEY: 'test-credential',
  TRY_ON_AVATARS: JSON.stringify([
    { id: 'default', name: '正面', url: 'https://example.test/model.png' },
  ]),
};

test('multi-item request signs owned files and uses the Aidge RPC contract', async () => {
  const signatures = [];
  const handle = createHandler({ env, fetchImpl: async (url, options) => {
    url = new URL(url);
    if (url.pathname.endsWith('/user/me')) return Response.json({ id: 'owner', username: 'tester' });
    if (url.pathname.startsWith('/v1/storages/object/sign/')) {
      assert.equal(options.headers.Authorization, 'Bearer session');
      signatures.push(url.pathname);
      return Response.json({ signedURL: '/object/sign/media/test?token=temporary' });
    }
    assert.equal(url.host, 'aidge.cn-beijing.aliyuncs.com');
    assert.equal(options.headers['x-acs-action'], 'AiTryOn');
    assert.equal(options.headers.Authorization, 'Bearer test-credential');
    assert.equal(options.headers['x-acs-bearer-token'], undefined);
    assert.equal(url.searchParams.has('SignatureType'), false);
    assert.equal(url.searchParams.get('Format'), 'JSON');
    assert.equal(url.searchParams.get('TryonType'), 'multitryon');
    assert.equal(url.searchParams.get('Resolution'), '1K');
    assert.equal(url.searchParams.get('ClothImageUrl').split(',').length, 2);
    return Response.json({ Success: true, Data: { ImageUrl: 'https://example.test/result.png' } });
  } });
  const result = await handle({
    action: 'generate', accessToken: 'session', modelId: 'default', garmentCount: 2,
    images: ['a', 'b'].map(char => 'storage://media/owner/' + char.repeat(64)),
  });
  assert.equal(result.statusCode, 200);
  assert.deepEqual(JSON.parse(result.body), { imageUrl: 'https://example.test/result.png' });
  assert.equal(signatures.length, 2);
});

test('foreign storage paths are rejected before signing or invoking Aidge', async () => {
  const handle = createHandler({ env, fetchImpl: async url => {
    assert.match(String(url), /auth\/v1\/user\/me$/);
    return Response.json({ id: 'owner', username: 'tester' });
  } });
  const result = await handle({
    action: 'generate', accessToken: 'session', modelId: 'default', garmentCount: 1,
    images: ['storage://media/other/' + 'a'.repeat(64)],
  });
  assert.equal(result.statusCode, 400);
});

test('Seedream selects the Ark provider and sends all individual reference images', async () => {
  const seedEnv = {
    ...env,
    TRY_ON_PROVIDER: 'seed',
    API_KEY: 'ark-test-key',
    SEEDREAM_MODEL_ID: 'doubao-seedream-5-0-flash-260915',
  };
  const calls = [];
  const handle = createHandler({ env: seedEnv, fetchImpl: async (url, options) => {
    url = new URL(url);
    if (url.pathname.endsWith('/user/me')) return Response.json({ id: 'owner', username: 'tester' });
    if (url.pathname.startsWith('/v1/storages/object/sign/')) {
      assert.equal(options.headers.Authorization, 'Bearer session');
      return Response.json({ signedURL: '/object/sign/media/' + url.pathname.split('/').at(-1) });
    }
    assert.equal(url.href, 'https://ark.cn-beijing.volces.com/api/v3/images/generations');
    assert.equal(options.headers.Authorization, 'Bearer ark-test-key');
    assert.equal(options.redirect, 'error');
    const body = JSON.parse(options.body);
    assert.equal(body.model, seedEnv.SEEDREAM_MODEL_ID);
    if (body.prompt.includes('正面全身试衣模特参考照')) {
      assert.equal(body.image.length, 2);
      assert.match(body.image[0], new RegExp('e{64}'));
      assert.match(body.image[1], new RegExp('f{64}'));
      assert.match(body.prompt, /图2及后续/);
      assert.match(body.prompt, /换为干净的纯白底/);
      assert.match(body.prompt, /不透的素色贴身短袖/);
      assert.match(body.prompt, /165 cm/);
      return Response.json({ data: [{ url: 'https://example.test/edited-avatar.jpg' }] });
    }
    if (!body.image) {
      assert.match(body.prompt, /正面平视站立/);
      assert.match(body.prompt, /短发/);
      assert.match(body.prompt, /暖白室内/);
      return Response.json({ data: [{ url: 'https://example.test/avatar.jpg' }] });
    }
    assert.match(body.prompt, /衬衫袖子不要卷起/);
    assert.equal(body.response_format, 'url');
    assert.equal(body.size, '1024x1536');
    calls.push(body);
    return Response.json({ data: [{ url: 'https://example.test/seed-result.jpg' }] });
  } });
  const models = await handle({ action: 'models', accessToken: 'session' });
  assert.equal(models.statusCode, 200);
  assert.equal(JSON.parse(models.body).maxReferenceImages, 6);
  assert.equal(JSON.parse(models.body).supportsPrompt, true);
  assert.equal(JSON.parse(models.body).supportsCustomAvatar, true);
  assert.equal(JSON.parse(models.body).supportsAdjustment, true);
  assert.match(JSON.parse(models.body).renderVersion, /^seed:[0-9a-f]{64}$/);

  const request = {
    action: 'generate', accessToken: 'session', modelId: 'default', garmentCount: 3,
    prompt: '衬衫袖子不要卷起',
    images: ['a', 'b', 'c'].map(char => 'storage://media/owner/' + char.repeat(64)),
  };
  const result = await handle(request);
  assert.equal(result.statusCode, 200);
  assert.deepEqual(JSON.parse(result.body), { imageUrl: 'https://example.test/seed-result.jpg' });
  const signed = char => 'https://test-env.api.tcloudbasegateway.com/v1/storages/object/sign/media/' + char.repeat(64);
  const references = ['https://example.test/model.png', ...['a', 'b', 'c'].map(signed)];
  assert.deepEqual(calls[0].image, references);
  const adjusted = await handle({ ...request, previousImage: 'storage://media/owner/' + 'd'.repeat(64) });
  assert.equal(adjusted.statusCode, 200);
  assert.deepEqual(calls[1].image, [signed('d'), ...references]);
  assert.match(calls[1].prompt, /编辑图1/);
  const forbidden = await handle({ ...request, previousImage: 'storage://media/other/' + 'd'.repeat(64) });
  assert.equal(forbidden.statusCode, 400);
  assert.equal(calls.length, 2);
  const custom = await handle({ ...request, modelId: 'personal',
    avatarImage: 'storage://media/owner/' + 'e'.repeat(64) });
  assert.equal(custom.statusCode, 200);
  assert.equal(calls[2].image[0], signed('e'));
  const denied = await handle({ ...request, modelId: 'personal',
    avatarImage: 'storage://media/other/' + 'e'.repeat(64) });
  assert.equal(denied.statusCode, 400);
  assert.equal(calls.length, 3);

  const avatar = await handle({ action: 'createAvatar', accessToken: 'session',
    description: '短发成年模特', background: '暖白室内' });
  assert.equal(avatar.statusCode, 200);
  assert.deepEqual(JSON.parse(avatar.body), { imageUrl: 'https://example.test/avatar.jpg' });
  const editRequest = {
    action: 'editAvatar', accessToken: 'session', backgroundMode: 'remove',
    clothing: 'base', description: '身高 165 cm',
  };
  const mainPhoto = 'storage://media/owner/' + 'e'.repeat(64);
  const reference = 'storage://media/owner/' + 'f'.repeat(64);
  const editedAvatar = await handle({ ...editRequest,
    avatarImage: mainPhoto, referenceImages: [reference] });
  assert.equal(editedAvatar.statusCode, 200);
  assert.deepEqual(JSON.parse(editedAvatar.body), { imageUrl: 'https://example.test/edited-avatar.jpg' });
  const rejectedAvatar = await handle({ ...editRequest,
    avatarImage: mainPhoto, referenceImages: ['storage://media/other/' + 'e'.repeat(64)] });
  assert.equal(rejectedAvatar.statusCode, 400);
  const tooManyReferences = await handle({ ...editRequest,
    avatarImage: mainPhoto, referenceImages: Array(4).fill(reference) });
  assert.equal(tooManyReferences.statusCode, 400);
});

test('try-on requires API_KEY for either provider', async () => {
  for (const provider of ['aidge', 'seed']) {
    const handle = createHandler({
      env: { ...env, TRY_ON_PROVIDER: provider, API_KEY: '',
        SEED_API_KEY: 'old-seed', AIDGE_API_KEY: 'old-aidge', TRY_ON_API_KEY: 'old-try-on' },
      fetchImpl: async () => Response.json({ id: 'owner', username: 'tester' }),
    });
    const result = await handle({ action: 'models', accessToken: 'session' });
    assert.equal(result.statusCode, 503);
    assert.match(JSON.parse(result.body).error, /API_KEY/);
  }
});
