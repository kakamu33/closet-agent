'use strict';
const {createUsageTrace} = require('../observability/model_usage');
const {randomUUID} = require('node:crypto');
const {ServiceError} = require('../shared/service_error');
const {visionConfig,recognize} = require('./vision');
async function runJobs({gateway,env,fetchImpl=fetch,owner}) {
  const settings = visionConfig(env); // Fail configuration before claiming jobs.
  return Promise.all([0,1].map(async()=>{
    const lease_id=randomUUID();
    const job=await gateway.admin('claim',{lease_id,...(owner?{user_id:owner}:{})});
    if (!job) return false;
    const identity={id:job.id,lease_id};
    const trace=createUsageTrace({env,userId:job.user_id,jobId:job.id,sessionId:job.draft_id,fetchImpl});
    try {
      const urls=await Promise.all(job.payload.image_refs.map(ref=>gateway.imageUrl(ref,job.user_id)));
      if (!await gateway.admin('active',identity)) return false;
      const started=Date.now();
      const result=await recognize({settings,input:job.payload,urls,trace,fetchImpl});
      const accepted=await gateway.admin('finish',{...identity,result});
      trace.complete(accepted.accepted?'succeeded':'discarded');
      console.info('[recognition] completed',{accepted:accepted.accepted,duration_ms:Date.now()-started,input_tokens:result.usage.input_tokens,output_tokens:result.usage.output_tokens});
      return accepted.accepted;
    } catch(error) {
      await gateway.admin('finish',{...identity,error:error instanceof ServiceError?error.message:'识别网络失败，请重试'});
      return false;
    } finally { await trace.flush(); }
  }));
}
module.exports = {runJobs};
