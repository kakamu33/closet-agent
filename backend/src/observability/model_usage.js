'use strict';
const {randomUUID} = require('node:crypto');

const count = value => Number.isSafeInteger(value) && value >= 0 ? value : null;
const identifier = value => typeof value === 'string' && /^[a-zA-Z0-9_/-]{1,120}$/.test(value) ? value : null;
function tokenUsage(usage) {
  const input = count(usage?.input_tokens ?? usage?.prompt_tokens);
  const output = count(usage?.output_tokens ?? usage?.completion_tokens);
  return {input_tokens: input, output_tokens: output,
    cached_input_tokens: count(usage?.input_tokens_details?.cached_tokens ?? usage?.prompt_tokens_details?.cached_tokens ?? usage?.prompt_cache_hit_tokens),
    reasoning_tokens: count(usage?.output_tokens_details?.reasoning_tokens ?? usage?.completion_tokens_details?.reasoning_tokens),
    total_tokens: count(usage?.total_tokens) ?? (input !== null && output !== null ? input + output : null)};
}
function createUsageTrace({env, userId, sessionId, operationId = randomUUID(), jobId, fetchImpl = fetch, logger = console}) {
  const rows = [];
  let sequence = 0;
  let outcome = 'failed';
  return {
    operationId,
    complete(status = 'succeeded') { outcome = status; },
    tool({name, durationMs, accepted}) { logger.info('[agent_tool]', {operation_id:operationId, tool:name, duration_ms:durationMs, accepted}); },
    async call({feature, stage, provider, model, inputImages = 0}, action) {
      const row = {id: randomUUID(), operation_id: operationId, session_id: identifier(sessionId), job_id: identifier(jobId),
        user_id: userId, feature, stage, provider, model, meter:feature==='photo_edit'?'images':'tokens', sequence: ++sequence,
        started_at: new Date().toISOString(), input_images: inputImages, output_images: null,
        ...tokenUsage(null), status: 'failed', error_code: null, http_status: null, provider_request_id: null};
      const start = Date.now();
      logger.info('[model_call_started]', {id:row.id, operation_id:operationId, feature, stage, provider, model});
      try {
        const value = await action(details => {
          if (details.usage) Object.assign(row, tokenUsage(details.usage));
          if (details.httpStatus) row.http_status = details.httpStatus;
          if (details.requestId) row.provider_request_id = identifier(details.requestId);
          if (details.outputImages !== undefined) row.output_images = count(details.outputImages);
        });
        row.status = 'succeeded';
        return value;
      } catch (error) {
        row.status = error?.name === 'AbortError' ? 'cancelled' : 'failed';
        row.error_code = identifier(error?.code) || (error?.status ? `SERVICE_${error.status}` : 'REQUEST_FAILED');
        throw error;
      } finally {
        row.duration_ms = Date.now() - start;
        rows.push(row);
        // Deliberately no prompts, tool arguments, responses, photos or credentials.
        logger.info('[model_call_finished]', row);
      }
    },
    async flush() {
      if (!rows.length) return;
      for (const row of rows) row.operation_status = outcome;
      logger.info('[model_operation]', {operation_id:operationId, status:outcome, user_id:userId, session_id:identifier(sessionId),
        calls:rows.length, known_input_tokens:rows.reduce((n,r)=>n+(r.input_tokens ?? 0),0),
        known_output_tokens:rows.reduce((n,r)=>n+(r.output_tokens ?? 0),0), unknown_usage_calls:rows.filter(r=>r.meter==='tokens' ? r.input_tokens===null || r.output_tokens===null : r.output_images===null).length});
      const key = env.MODEL_USAGE_SERVICE_KEY || env.RECOGNITION_SERVICE_KEY;
      if (!key) { logger.warn('[model_usage_not_persisted]', {operation_id:operationId, reason:'SERVICE_KEY_MISSING'}); return; }
      try {
        if (!/^[a-zA-Z0-9-]+$/.test(env.CLOUDBASE_ENV_ID || '')) throw Error();
        const response = await fetchImpl(`https://${env.CLOUDBASE_ENV_ID}.api.tcloudbasegateway.com/v1/rdb/rest/rpc/closet_model_usage_append`, {
          method:'POST', headers:{Authorization:`Bearer ${key}`, 'Content-Type':'application/json'},
          signal:AbortSignal.timeout(3000), body:JSON.stringify({p_rows:rows}),
        });
        if (!response.ok) throw Error();
      } catch (_) { logger.warn('[model_usage_not_persisted]', {operation_id:operationId, reason:'PERSIST_FAILED'}); }
    },
  };
}
// Callers without a trace retain the same behavior (e.g. tests and local tooling).
const measure = (trace, metadata, action) => trace ? trace.call(metadata, action) : action(()=>{});
module.exports = {createUsageTrace, tokenUsage, measure};
