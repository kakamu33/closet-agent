'use strict';
const {ServiceError} = require('../shared/service_error');
function createGateway({env,fetchImpl=fetch}) {
  const id = env.CLOUDBASE_ENV_ID;
  if (!/^[a-zA-Z0-9-]+$/.test(id || '') || !env.RECOGNITION_SERVICE_KEY || !env.RECOGNITION_MEDIA_BUCKET) {
    throw new ServiceError(503,'请配置衣物识别云函数环境变量');
  }
  const base = `https://${id}.api.tcloudbasegateway.com`;
  async function request(path, token, body) {
    const r = await fetchImpl(base+path,{method:body?'POST':'GET',signal:AbortSignal.timeout(15000),
      headers:{Authorization:`Bearer ${token}`,'Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});
    if (!r.ok) {
      if (r.status===401) throw new ServiceError(401,'登录已失效，请重新登录');
      if (r.status===404) throw new ServiceError(503,'请部署衣物识别数据库迁移007并刷新接口');
      throw new ServiceError(503,'衣物识别任务服务暂不可用，请检查权限及迁移007');
    }
    return r.json();
  }
  return {
    async user(token) {
      const u = await request('/auth/v1/user/me',token);
      const p = u.user || u.data?.user || u.data || u;
      const id = p.sub || p.id || p.user_id;
      if (typeof id!=='string' || !id) throw new ServiceError(401,'请重新登录');
      return {...p,id};
    },
    own: (action,payload,token)=>request('/v1/rdb/rest/rpc/closet_recognition_tasks',token,{p_action:action,p_payload:payload}),
    admin: (action,payload)=>request('/v1/rdb/rest/rpc/closet_recognition_admin',env.RECOGNITION_SERVICE_KEY,{p_action:action,p_payload:payload}),
    async imageUrl(reference,owner) {
      const path = reference.slice('storage://'.length).split('/');
      if (path[0]!==env.RECOGNITION_MEDIA_BUCKET || path[1]!==owner || path.length!==3 || !/^[a-f0-9]{64}$/.test(path[2])) {
        throw new ServiceError(403,'识别图片归属不正确');
      }
      const result = await request('/v1/storages/object/sign/'+path.map(encodeURIComponent).join('/'),env.RECOGNITION_SERVICE_KEY,{expiresIn:300});
      if (typeof result.signedURL!=='string') throw new ServiceError(503,'无法读取识别图片');
      const url = new URL(result.signedURL.startsWith('/object/')?'/v1/storages'+result.signedURL:result.signedURL,base);
      if (url.protocol!=='https:') throw new ServiceError(503,'图片链接格式不正确');
      return url.href; // URL comes only from trusted storage sign API, never from a client.
    },
  };
}
module.exports = {createGateway};
