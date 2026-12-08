'use strict';

const { createHash, randomUUID } = require('node:crypto');
const { createWardrobeGateway } = require('../../infrastructure/wardrobe_gateway');
const { requireAgentAccess } = require('../../access/access_policy');
const { ServiceError } = require('../../shared/service_error');
const { seedTryOn, seedTryOnConfig, createSeedAvatar, editSeedAvatar } = require('../../providers/seed_try_on');

const respond = (statusCode, data) => ({
  statusCode,
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify(data),
});

function createHandler({ env = process.env, fetchImpl = fetch } = {}) {
  return async event => {
    let stage = 'configuration';
    try {
      const environmentId = env.CLOUDBASE_ENV_ID;
      const mediaBucket = env.CLOUDBASE_MEDIA_BUCKET;
      if (!/^[a-zA-Z0-9-]+$/.test(environmentId ?? '') || !mediaBucket) {
        throw new ServiceError(503, '试衣间尚未配置云环境或媒体桶');
      }
      const token = event?.accessToken;
      if (typeof token !== 'string' || !token || token.length > 8192) {
        throw new ServiceError(401, '请登录后试穿');
      }
      const signal = AbortSignal.timeout(100000);
      const gateway = createWardrobeGateway({ environmentId, token, signal, fetchImpl });
      stage = 'authentication';
      const data = await gateway.currentUser();
      const user = data.user || data.data?.user || data.data || data;
      requireAgentAccess(user, env.AGENT_ALLOWED_USERNAMES);
      const owner = user.sub || user.id || user.user_id;
      if (typeof owner !== 'string' || !owner) throw new ServiceError(401, '无法验证当前账号');

      stage = 'configuration';
      const provider = env.TRY_ON_PROVIDER?.trim().toLowerCase() || 'aidge';
      if (provider !== 'aidge' && provider !== 'seed') {
        throw new ServiceError(503, 'TRY_ON_PROVIDER 只支持 aidge 或 seed');
      }
      const key = env.API_KEY?.trim();
      if (!key) throw new ServiceError(503, '请在试穿云函数配置当前模型来源的 API_KEY');
      const seed = provider === 'seed' ? seedTryOnConfig(env, key) : null;

      const isOwnedImage = path => typeof path === 'string' &&
        path.startsWith(`storage://${mediaBucket}/${owner}/`) &&
        /^[a-f0-9]{64}$/.test(path.split('/').at(-1)) &&
        path.split('/').length === 5;

      const base = `https://${environmentId}.api.tcloudbasegateway.com`;
      const signImage = async reference => {
        const uri = new URL(reference);
        const path = [uri.host, ...uri.pathname.slice(1).split('/')].map(encodeURIComponent).join('/');
        const response = await fetchImpl(`${base}/v1/storages/object/sign/${path}`, {
          method: 'POST', signal,
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
          body: JSON.stringify({ expiresIn: 300 }),
        });
        if (!response.ok) throw new ServiceError(502, '衣物照片暂时无法读取，请检查同步后重试');
        const { signedURL } = await response.json();
        if (typeof signedURL !== 'string' || !signedURL) throw new ServiceError(502, '衣物照片链接生成失败');
        const url = new URL(signedURL.startsWith('/object/') ? '/v1/storages' + signedURL : signedURL, base);
        if (url.protocol !== 'https:') throw new ServiceError(502, '衣物照片链接无效');
        return url.href;
      };
      if (event.action === 'createAvatar') {
        if (!seed) throw new ServiceError(400, '生成虚拟模特需要使用 Seedream');
        const { description } = event;
        const background = event.background ?? '浅灰棚拍';
        if (typeof description !== 'string' || !description.trim() || description.length > 200 ||
            typeof background !== 'string' || !background.trim() || background.length > 80) {
          throw new ServiceError(400, '请填写模特外观和背景');
        }
        stage = 'seed-avatar';
        const imageUrl = await createSeedAvatar({
          settings: seed, description: description.trim(), background: background.trim(), signal, fetchImpl,
        });
        return respond(200, { imageUrl });
      }

      if (event.action === 'editAvatar') {
        if (!seed) throw new ServiceError(400, '处理全身照需要使用 Seedream');
        const { avatarImage, backgroundMode, background, clothing, description } = event;
        const references = event.referenceImages ?? [];
        if (!isOwnedImage(avatarImage) ||
            !Array.isArray(references) || references.length > 3 ||
            references.some(path => !isOwnedImage(path)) ||
            !['keep', 'remove', 'replace'].includes(backgroundMode) ||
            !['base', 'underwear', 'keep'].includes(clothing) ||
            typeof description !== 'string' || description.length > 500 ||
            (backgroundMode === 'replace' &&
              (typeof background !== 'string' || !background.trim() || background.length > 80))) {
          throw new ServiceError(400, '请检查全身照、背景和调整要求');
        }
        stage = 'storage';
        const images = await Promise.all([avatarImage, ...references].map(signImage));
        stage = 'seed-avatar-edit';
        const imageUrl = await editSeedAvatar({
          settings: seed, images, backgroundMode, background: backgroundMode === 'replace' ? background : '', clothing,
          description: description.trim(), signal, fetchImpl,
        });
        return respond(200, { imageUrl });
      }

      stage = 'models';
      let models;
      try {
        models = JSON.parse(env.TRY_ON_AVATARS || '[]');
      } catch {
        throw new ServiceError(503, '模特配置格式错误，请检查 TRY_ON_AVATARS 是否为有效的 JSON 数组');
      }
      if (!Array.isArray(models) || models.length === 0 || models.some(model =>
        !model || typeof model.id !== 'string' || typeof model.name !== 'string' ||
        typeof model.url !== 'string' || !model.url.startsWith('https://'))) {
        throw new ServiceError(503, '请在云函数配置可用的模特照片');
      }
      if (event.action === 'models') {
        return respond(200, {
          supportsCustomAvatar: true,
          models: models.map(({ id, name, url }) => ({ id, name, url })),
          ...(seed ? {
            maxReferenceImages: 6,
            supportsPrompt: true,
            supportsAvatarEditing: true,
            supportsAdjustment: true,
            renderVersion: 'seed:' + createHash('sha256')
              .update(JSON.stringify([seed.endpoint, seed.model])).digest('hex'),
          } : {}),
        });
      }
      if (event.action !== 'generate') throw new ServiceError(400, '未知试穿操作');
      const model = models.find(item => item.id === event.modelId);
      const avatarImage = event.avatarImage;
      if (!model && avatarImage == null) throw new ServiceError(400, '请选择试穿模特');

      const prompt = event.prompt ?? '';
      if (typeof prompt !== 'string' || prompt.length > 500) {
        throw new ServiceError(400, '试穿要求最多 500 字');
      }
      if (!seed && prompt.trim()) {
        throw new ServiceError(400, '当前试穿来源不支持文字要求，请重新加载模特后再试');
      }

      const previousImage = event.previousImage;
      if (previousImage != null && (!seed || !prompt.trim())) {
        throw new ServiceError(400, '调整试穿图需要 Seedream 和具体的调整要求');
      }
      const images = event.images;
      const count = event.garmentCount;
      if (!Number.isInteger(count) || count < 1 || count > 6 ||
          !Array.isArray(images) || images.length < 1 ||
          images.length > Math.min(count, seed ? 6 : 2) ||
          images.some(path => !isOwnedImage(path)) ||
          (previousImage != null && !isOwnedImage(previousImage)) ||
          (avatarImage != null && !isOwnedImage(avatarImage))) {
        throw new ServiceError(400, '试穿图片无效，请重新选择这套搭配');
      }
      stage = 'storage';
      const [urls, previousUrl, avatarUrl] = await Promise.all([
        Promise.all(images.map(signImage)),
        previousImage == null ? null : signImage(previousImage),
        avatarImage == null ? null : signImage(avatarImage),
      ]);

      const modelUrl = avatarUrl ?? model.url;
      if (seed) {
        stage = 'seed';
        const imageUrl = await seedTryOn({
          settings: seed, modelUrl, garmentUrls: urls,
          previousUrl, prompt: prompt.trim(), signal, fetchImpl,
        });
        return respond(200, { imageUrl });
      }

      stage = 'aidge';
      const request = new URL('https://aidge.cn-beijing.aliyuncs.com/');
      request.search = new URLSearchParams({
        Format: 'JSON',
        ModelImageUrl: modelUrl,
        ClothImageUrl: urls.join(','),
        Resolution: '1K',
        TryonType: count > 1 ? 'multitryon' : 'singletryon',
      });
      const response = await fetchImpl(request, {
        method: 'POST', signal, redirect: 'error',
        headers: {
          accept: 'application/json',
          'x-acs-action': 'AiTryOn',
          'x-acs-version': '2026-04-28',
          'x-acs-date': new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),
          'x-acs-signature-nonce': randomUUID(),
          'x-acs-content-sha256': createHash('sha256').update('').digest('hex'),
          Authorization: `Bearer ${key}`,
        },
      });
      const result = await response.json();
      const imageUrl = result.Data?.ImageUrl;
      if (!response.ok || result.Success === false || typeof imageUrl !== 'string' || !imageUrl.startsWith('https://')) {
        // Keep provider details in a form that cannot echo credentials or signed URLs.
        const code = /^[\w.-]{1,80}$/.test(result.Code ?? '') ? result.Code : response.status;
        throw new ServiceError(502, `阿里云试穿失败（${code}）`);
      }
      return respond(200, { imageUrl });
    } catch (error) {
      if (!(error instanceof ServiceError)) console.error('[wardrobeTryOn] request failed', { stage });
      return respond(error instanceof ServiceError ? error.status : 503, {
        error: error instanceof ServiceError ? error.message : '试穿暂时不可用，请稍后重试',
      });
    }
  };
}

exports.createHandler = createHandler;
exports.main = createHandler();
