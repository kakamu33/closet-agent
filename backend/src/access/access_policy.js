'use strict';
const {ServiceError} = require('../shared/service_error');
const normalizeUsername = value => typeof value === 'string' ? value.trim().toLowerCase() : '';

// Only the verified Auth username grants access. Never use event.username,
// display names, editable profile metadata, or the retired user-ID allowlist.
function requireAgentAccess(profile, configuredUsernames) {
  const allowed = new Set((configuredUsernames || '').split(/[,，;\s]+/u)
    .map(normalizeUsername).filter(Boolean));
  if (!allowed.size) throw new ServiceError(503, '请配置 AGENT_ALLOWED_USERNAMES 用户名白名单');
  const username = normalizeUsername(profile?.username);
  if (!username || !allowed.has(username)) {
    throw new ServiceError(403, '当前账号尚未开通 Agent，请联系管理员将登录用户名加入白名单');
  }
  // No daily, monthly, or cumulative product quota for allowlisted accounts.
  return {enabled: true, quota: 'unlimited'};
}
module.exports = {requireAgentAccess};
