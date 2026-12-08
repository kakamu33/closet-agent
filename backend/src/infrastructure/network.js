'use strict';
const {ServiceError} = require('../shared/service_error');

// Log only a known stage and a sanitized network code, never exception text.
function networkError(error, stage, providerLabel = 'OpenAI') {
  const raw = error?.cause?.code || error?.code;
  const code = typeof raw === 'string' && /^[A-Z0-9_]{1,40}$/.test(raw) ? raw : 'NETWORK_ERROR';
  const timedOut = ['TimeoutError', 'AbortError'].includes(error?.name) || ['UND_ERR_CONNECT_TIMEOUT','ETIMEDOUT'].includes(code);
  console.warn('[wardrobeAgent] network failure', {stage, code, timedOut});
  const target = stage === 'model' ? `${providerLabel} 模型服务` : '腾讯云衣橱服务';
  return new ServiceError(503, timedOut
    ? `连接${target}超时（${code}），请检查云函数公网访问和部署地域`
    : `无法连接${target}（${code}），请检查云函数公网网络与服务可用地域`);
}
module.exports = {networkError};
