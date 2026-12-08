'use strict';
const {ServiceError} = require('../shared/service_error');
const {cloudError} = require('./cloud_error');
const {networkError} = require('./network');

// All reads use the authenticated user's JWT and existing RLS snapshots.
function createWardrobeGateway({environmentId, token, signal, fetchImpl = fetch, mediaBucket}) {
  const gateway = `https://${environmentId}.api.tcloudbasegateway.com`;
  async function cloud(path, body) {
    let response;
    try {
      response = await fetchImpl(gateway + path, {
        method: body ? 'POST' : 'GET', signal,
        headers: {Authorization: `Bearer ${token}`, 'Content-Type': 'application/json'},
        ...(body ? {body: JSON.stringify(body)} : {}),
      });
    } catch (error) { throw networkError(error, 'cloudbase'); }
    if (!response.ok) throw await cloudError(response, body ? body.p_collection : 'auth');
    try { return await response.json(); } catch (error) {
      if (signal.aborted) throw networkError(error, 'cloudbase');
      throw new ServiceError(502, '腾讯云接口返回格式异常，请检查云函数日志');
    }
  }
  let wardrobeRows = [];
  return {
    currentUser: () => cloud('/auth/v1/user/me'),
    async image(id, owner) {
      if (!mediaBucket) return null;
      const row = wardrobeRows.find(i=>i.id===id);
      if (!row) return null;
      let paths;
      try { paths = typeof row.image_paths_json==='string' ? JSON.parse(row.image_paths_json) : row.image_paths_json; } catch (_) { paths=[]; }
      const reference = paths?.[0] || row.image_path;
      if (typeof reference!=='string' || !reference.startsWith('storage://')) return null;
      const uri = new URL(reference);
      const parts = uri.pathname.slice(1).split('/');
      if (uri.host!==mediaBucket || parts.length!==2 || parts[0]!==owner || !/^[a-f0-9]{64}$/.test(parts[1])) return null;
      // List thumbnails are created during upload. Never send arbitrary URLs or full originals.
      const key=[mediaBucket,owner,'thumbnails',parts[1]].map(encodeURIComponent).join('/');
      const data = await cloud('/v1/storages/object/sign/'+key,{expiresIn:120});
      if (typeof data.signedURL!=='string') return null;
      const url = new URL(data.signedURL.startsWith('/object/')?'/v1/storages'+data.signedURL:data.signedURL,gateway);
      return url.protocol==='https:' ? url.href : null;
    },
    async preferences() {
      const data = await cloud('/v1/rdb/rest/rpc/closet_profile_snapshot', {});
      const raw = data.rows?.[0]?.styling_preferences_json;
      try { return typeof raw === 'string' ? JSON.parse(raw) : raw || {}; } catch (_) { return {}; }
    },
    async snapshot(collection) {
      const result = await cloud('/v1/rdb/rest/rpc/closet_sync_snapshot', {p_collection: collection});
      if (!Array.isArray(result.rows)) throw new ServiceError(503, '请先部署数据库迁移003');
      if (collection === 'items') wardrobeRows = result.rows;
      return result.rows;
    },
  };
}
module.exports = {createWardrobeGateway};
