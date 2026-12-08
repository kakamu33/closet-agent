'use strict';
const {ServiceError} = require('../shared/service_error');

async function cloudError(response, stage) {
  let payload;
  try { payload = await response.json(); } catch (_) { payload = {}; }
  // Never log raw upstream messages: they may contain SQL values or credentials.
  const candidate = payload?.code || payload?.error_code;
  const code = typeof candidate === 'string' && /^[A-Z0-9_]{1,40}$/i.test(candidate) ? candidate : 'UNKNOWN';
  const hint = [payload?.message, payload?.error, payload?.error_description]
    .filter(value => typeof value === 'string').join(' ').toLowerCase();
  const diagnostic = `HTTP ${response.status} / ${code}`;
  console.warn('[wardrobeAgent] cloud request failed', {stage, status: response.status, code});
  if (response.status === 401) return new ServiceError(401, '登录凭证已失效，请退出后重新登录');
  if (stage === 'auth') return new ServiceError(503, `无法验证登录状态（${diagnostic}），请核对云函数环境 ID`);
  if (['PGRST202', '42883'].includes(code) ||
      (hint.includes('closet_sync_snapshot') && /not find|not exist|schema cache/.test(hint))) {
    return new ServiceError(503, `衣橱同步接口尚未部署或未刷新（${diagnostic}）。请检查数据库迁移003和接口缓存`);
  }
  if (['42P01', '42703'].includes(code)) {
    return new ServiceError(503, `衣橱同步所需表或字段缺失（${diagnostic}），请检查数据库迁移是否完整`);
  }
  if (response.status === 403 || code === '42501') {
    return new ServiceError(503, `衣橱读取权限不足（${diagnostic}），请检查同步接口执行权限及账号策略`);
  }
  if (response.status === 404) {
    return new ServiceError(503, `未找到衣橱同步接口（${diagnostic}），请核对环境 ID 和迁移003部署`);
  }
  return new ServiceError(503, `衣橱读取失败（${diagnostic}），请查看 wardrobeAgent 云函数日志中的失败阶段`);
}
module.exports = {cloudError};
