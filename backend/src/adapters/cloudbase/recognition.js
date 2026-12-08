'use strict';
const {ServiceError} = require('../../shared/service_error');
const {requireAgentAccess} = require('../../access/access_policy');
const {createGateway} = require('../../recognition/gateway');
const {inputPayload,uuid} = require('../../recognition/schema');
const {visionConfig} = require('../../recognition/vision');
const {runJobs} = require('../../recognition/worker');
const respond=(statusCode,data)=>({statusCode,headers:{'Content-Type':'application/json'},body:JSON.stringify(data)});
function createHandler({env=process.env,fetchImpl=fetch,gatewayFactory=createGateway}={}) {
 return async event=>{
  try {
   const gateway=gatewayFactory({env,fetchImpl});
   if (typeof event?.accessToken!=='string' || !event.accessToken || event.accessToken.length>8192) throw new ServiceError(401,'请登录后使用衣物识别');
   const user=await gateway.user(event.accessToken);
   if (event.action==='create') {
    requireAgentAccess(user,env.AGENT_ALLOWED_USERNAMES); visionConfig(env);
    const input=inputPayload(event,user.id,env.RECOGNITION_MEDIA_BUCKET);
    return respond(200,await gateway.admin('enqueue',{id:event.id,user_id:user.id,draft_id:event.draft_id,revision:event.revision,input}));
   }
   if (event.action==='run') {
    requireAgentAccess(user,env.AGENT_ALLOWED_USERNAMES);
    await runJobs({gateway,env,fetchImpl,owner:user.id});
    return respond(200,{ok:true});
   }
   if (!['status','cancel'].includes(event.action) || !Array.isArray(event.ids) || event.ids.length>100 || event.ids.some(id=>!uuid.test(id))) throw new ServiceError(400,'识别任务参数不正确');
   return respond(200,await gateway.own(event.action,{ids:event.ids},event.accessToken));
  } catch(error) {
   if (error instanceof ServiceError) return respond(error.status,{error:error.message});
   console.warn('[recognition] request failed');
   return respond(503,{error:'衣物识别暂不可用，请检查部署配置；草稿已保留'});
  }
 };
}
exports.createHandler=createHandler;
exports.main=createHandler();
