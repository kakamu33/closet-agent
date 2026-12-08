'use strict';
const {providerConfig, providerApiKey} = require('./model_config');
const {ServiceError} = require('../shared/service_error');

function imageRequest(env, bytes, prompt) {
  const settings = providerConfig(env.IMAGE_EDIT_PROVIDER || 'openai', env.IMAGE_EDIT_BASE_URL);
  if (settings.provider === 'deepseek') throw new ServiceError(503, 'DeepSeek 不提供编辑后图片输出，请将 IMAGE_EDIT_PROVIDER 配置为 openai、seed 或 qwen');
  const model = env.IMAGE_EDIT_MODEL.trim();
  const key = providerApiKey(settings.provider, env, env.IMAGE_EDIT_API_KEY);
  if (!key) throw new ServiceError(503, '请配置 IMAGE_EDIT_API_KEY，Seed 可使用 SEED_API_KEY');
  const headers = {Authorization: `Bearer ${key}`};
  if (settings.provider === 'openai') {
    const form = new FormData();
    form.set('model', model);
    form.set('image', new Blob([bytes], {type: 'image/png'}), 'clothing.png');
    form.set('prompt', prompt);
    return {endpoint: settings.baseUrl + '/images/edits', headers, body: form};
  }
  // Current Qwen 2.1 / legacy Edit APIs return URLs only. Do not fetch arbitrary
  // model-returned URLs; use the official inline-output generation API instead.
  if (settings.provider === 'qwen' && !/^qwen-image-3\.0(?:-pro)?(?:$|-)/.test(model)) {
    throw new ServiceError(503, '当前千问修图适配使用内联图片输出，请配置 qwen-image-3.0 或 qwen-image-3.0-pro');
  }
  headers['Content-Type'] = 'application/json';
  return {endpoint: settings.baseUrl + '/images/generations', headers,
    body: JSON.stringify({model, prompt, image: `data:image/png;base64,${bytes.toString('base64')}`,
      response_format: 'b64_json', size: '1024x1024',
      ...(settings.provider === 'seed' ? {stream: false, watermark: false, output_format: 'png',
        ...(/seedream-(?:4-|5-0-lite)/.test(model) ? {sequential_image_generation: 'disabled'} : {})} : {n: 1})})};
}
module.exports = {imageRequest};
