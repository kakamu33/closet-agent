'use strict';

const MAX_BYTES = 4 * 1024 * 1024;
const respond = (statusCode, payload) => ({statusCode,
  headers: {'Content-Type': 'application/json; charset=utf-8'}, body: JSON.stringify(payload)});

// Node.js 20+. No user-controlled destination URL and no credential logging.
exports.main = async (event) => {
  const env = process.env.CLOUDBASE_ENV_ID || process.env.TCB_ENV;
  const key = process.env.POOF_BG_API_KEY?.trim();
  if (!env || !/^[a-zA-Z0-9-]+$/.test(env)) return respond(503, {error: '请在 removeBackground 云函数配置 CLOUDBASE_ENV_ID'});
  if (!key) return respond(503, {error: '请在 removeBackground 云函数配置 POOF_BG_API_KEY'});
  if ((typeof event?.accessToken !== 'string' || !event.accessToken.trim() || event.accessToken.length > 8192)) return respond(401, {error: '请重新登录'});
  if (typeof event?.image !== 'string' || event.image.length > Math.ceil(MAX_BYTES / 3) * 4 ||
      !/^[A-Za-z0-9+/]+={0,2}$/.test(event.image)) {
    return respond(400, {error: '图片无效或超过 4MB'});
  }
  try {
    const auth = await fetch(`https://${env}.api.tcloudbasegateway.com/auth/v1/user/me`, {
      headers: {Authorization: `Bearer ${event.accessToken}`}, signal: AbortSignal.timeout(8000),
    });
    if (!auth.ok) return respond(auth.status >= 500 ? 503 : 401, {error: '暂时无法验证登录状态'});
    const bytes = Buffer.from(event.image, 'base64');
    if (!bytes.length || bytes.length > MAX_BYTES) return respond(400, {error: '图片大小不合法'});
    const form = new FormData();
    form.set('format', 'png');
    form.set('channels', 'rgba');
    form.set('file', new Blob([bytes]), 'image');
    const result = await fetch('https://api.poof.bg/v1/remove', {
      method: 'POST', headers: {'x-api-key': key}, body: form, signal: AbortSignal.timeout(20000),
    });
    if (!result.ok) {
      // Never echo provider response bodies: they may contain credentials or input.
      const message = {
        400: 'Poof 无法处理这张图片，请更换图片或先裁剪压缩',
        401: 'Poof API Key 无效，请在云函数中检查或更新 POOF_BG_API_KEY',
        402: 'Poof 可用额度不足，请到 Poof 控制台检查额度',
        403: 'Poof 拒绝访问，请检查 API Key 权限和账号状态',
        413: 'Poof 提示图片过大，请先裁剪或压缩',
        429: 'Poof 请求过于频繁，请稍后重试',
      }[result.status] || `Poof 抠图暂不可用（HTTP ${result.status}），请稍后重试`;
      return respond(result.status === 429 ? 429 : 502, {error: message});
    }
    if (!result.headers.get('content-type')?.startsWith('image/')) return respond(502, {error: '抠图结果格式不正确'});
    const output = Buffer.from(await result.arrayBuffer());
    if (output.length > MAX_BYTES) return respond(413, {error: '处理后的图片过大'});
    return respond(200, {image: output.toString('base64')});
  } catch (_) {
    return respond(503, {error: '抠图服务连接超时，请稍后重试'});
  }
};
