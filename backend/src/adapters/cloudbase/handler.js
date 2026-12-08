'use strict';
const {createModelClient, ServiceError} = require('../../providers/model_client');
const {createVisualReview} = require('../../agent/visual_review');
const {outfitCount} = require('../../agent/outfit_count');
const {runAgent} = require('../../agent/orchestrator');
const {requireAgentAccess} = require('../../access/access_policy');
const {createWardrobeGateway} = require('../../infrastructure/wardrobe_gateway');
const {createUsageTrace} = require('../../observability/model_usage');
const {modelConfig} = require('../../providers/model_config');
const respond = (statusCode, payload) => ({statusCode,
  headers: {'Content-Type': 'application/json; charset=utf-8'}, body: JSON.stringify(payload)});

// Event function, Node.js 20+. Wardrobe reads use the user JWT; the optional
// service-role credential is restricted to the telemetry writer.
function createHandler({env = process.env, fetchImpl = fetch} = {}) {
  return async event => {
    let stage = 'configuration';
    let trace;
    try {
      if (!env.CLOUDBASE_ENV_ID || !/^[a-zA-Z0-9-]+$/.test(env.CLOUDBASE_ENV_ID)) {
        throw new ServiceError(503, '请先配置 Agent 云函数环境变量');
      }
      const modelSettings = modelConfig(env);
      const token = event?.accessToken;
      if (typeof token !== 'string' || !token || token.length > 8192) throw new ServiceError(401, '请重新登录');
      if (typeof event.message !== 'string' || !event.message.trim() || event.message.length > 1500) {
        throw new ServiceError(400, '请输入1500字以内的搭配需求');
      }
      const requestedCount = outfitCount(event.message, event.outfitCount);
      const history = event.history || [];
      if (!Array.isArray(history) || history.length > 40 || history.some(turn =>
          !turn || !['user', 'assistant'].includes(turn.role) ||
          typeof turn.content !== 'string' || !turn.content.trim() || turn.content.length > 6000) ||
          JSON.stringify(history).length > 60000) {
        throw new ServiceError(400, '对话过长或格式不正确，请开始新对话');
      }
      const signal = AbortSignal.timeout(60000);
      const wardrobe = createWardrobeGateway({environmentId: env.CLOUDBASE_ENV_ID, token, signal, fetchImpl, mediaBucket: env.CLOUDBASE_MEDIA_BUCKET});
      stage = 'authentication';
      const user = await wardrobe.currentUser();
      const profile = user.user || user.data?.user || user.data || user;
      const id = profile.sub || profile.id || profile.user_id;
      if (typeof id !== 'string') throw new ServiceError(401, '无法验证当前账号');
      const access = requireAgentAccess(profile, env.AGENT_ALLOWED_USERNAMES);
      trace = createUsageTrace({env,userId:id,sessionId:event.sessionId,fetchImpl});
      // User JWT + existing RLS/versioned snapshot; never accept a client user_id.
      stage = 'wardrobe';
      const [items, categories] = await Promise.all([wardrobe.snapshot('items'), wardrobe.snapshot('wardrobe_tags')]);
      if (items.length > 1000 || categories.length > 200) throw new ServiceError(422, '当前测试版暂不支持这么大的衣橱');
      if (!items.length) return respond(200, {protocol: 2, access, proposals: [],
        message: '云端衣橱里还没有可用单品。请先完成衣物同步，再来搭配；本机照片尚未上传的衣物暂时无法参与。'});
      if (event.requiredItemId != null && (typeof event.requiredItemId !== 'string' || !items.some(row => row.id === event.requiredItemId))) {
        throw new ServiceError(422, '指定单品尚未同步或已经删除，请先完成同步');
      }
      if (event.requiredItemId) {
        const row = items.find(row => row.id === event.requiredItemId);
        let d = row.details_json || {};
        try { if (typeof d === 'string') d = JSON.parse(d); } catch (_) { d = {}; }
        if (d.status && d.status !== 'ready') throw new ServiceError(422, '指定单品暂不可穿，请先调整衣物状态');
      }
      stage = 'preferences';
      const preferences = await wardrobe.preferences();
      stage = 'agent';
      const result = await runAgent({message: event.message.trim(), items, categories, signal, history, requiredItemId: event.requiredItemId, preferences, requestedCount, trace,
        visualReview: createVisualReview({env,wardrobe,owner:id,trace,fetchImpl}),
        model: createModelClient({...modelSettings, trace, fetchImpl})});
      trace.complete();
      return respond(200, {protocol: 2, access, requestId:trace.operationId, ...result});
    } catch (error) {
      if (error instanceof ServiceError) return respond(error.status, {error: error.message});
      console.error('[wardrobeAgent] unexpected failure', {stage});
      return respond(503, {error: `Agent 处理异常（阶段：${stage}），请查看云函数日志`});
    } finally {
      await trace?.flush();
    }
  };
}
exports.main = createHandler();
exports.createHandler = createHandler;
