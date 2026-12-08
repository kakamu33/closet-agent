'use strict';
const {ServiceError} = require('../shared/service_error');
const PROVIDERS = Object.freeze({
  openai: {label: 'OpenAI', baseUrl: 'https://api.openai.com/v1', protocol: 'responses'},
  deepseek: {label: 'DeepSeek', baseUrl: 'https://api.deepseek.com', protocol: 'responses'},
  seed: {label: 'Seed / 火山方舟', baseUrl: 'https://ark.cn-beijing.volces.com/api/v3', protocol: 'responses'},
  qwen: {label: '千问 / 百炼', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', protocol: 'chat'},
});
function providerConfig(value = 'openai', baseUrl) {
  const provider = value.trim().toLowerCase();
  if (!PROVIDERS[provider]) throw new ServiceError(503, '模型来源只支持 openai、deepseek、seed、qwen');
  let base;
  try { base = new URL(baseUrl?.trim() || PROVIDERS[provider].baseUrl); }
  catch (_) { throw new ServiceError(503, '模型 BASE_URL 配置不正确'); }
  if (base.protocol !== 'https:' || base.username || base.password || base.search || base.hash) throw new ServiceError(503, '模型 BASE_URL 必须是无凭证的 HTTPS 基础地址');
  const settings = {...PROVIDERS[provider], provider, baseUrl: base.href.replace(/\/$/, '')};
  return {...settings, endpoint: settings.baseUrl + (settings.protocol === 'chat' ? '/chat/completions' : '/responses')};
}
function modelConfig(env) {
  const settings = providerConfig(env.LLM_PROVIDER || 'openai', env.LLM_BASE_URL);
  // Legacy OpenAI settings must never become another provider's credentials.
  const legacy = settings.provider === 'openai';
  const key = providerApiKey(settings.provider, env, env.LLM_API_KEY || (legacy ? env.OPENAI_API_KEY : undefined));
  const model = (env.LLM_MODEL || (legacy && env.OPENAI_MODEL) || '').trim();
  if (!key || !model) throw new ServiceError(503, '请配置 LLM_API_KEY 和 LLM_MODEL');
  return {...settings, key, model};
}
function providerApiKey(provider, env, existingKey) {
  return (provider === 'seed' && env.SEED_API_KEY?.trim()) || existingKey?.trim() || '';
}
module.exports = {modelConfig, providerConfig, providerApiKey, PROVIDERS};
