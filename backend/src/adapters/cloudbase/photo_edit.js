'use strict';
const {createUsageTrace} = require('../../observability/model_usage');
const {ServiceError}=require('../../shared/service_error');
const {requireAgentAccess}=require('../../access/access_policy');
const {editImage}=require('../../photo_edit/service');
const respond=(statusCode,data)=>({statusCode,headers:{'Content-Type':'application/json'},body:JSON.stringify(data)});
function createHandler({env=process.env,fetchImpl=fetch}={}) { return async event=>{
 let trace;
 try {
  if(!/^[a-zA-Z0-9-]+$/.test(env.CLOUDBASE_ENV_ID||'')) throw new ServiceError(503,'请配置 CLOUDBASE_ENV_ID');
  if(typeof event?.accessToken!=='string'||!event.accessToken||event.accessToken.length>8192) throw new ServiceError(401,'请重新登录');
  const auth=await fetchImpl(`https://${env.CLOUDBASE_ENV_ID}.api.tcloudbasegateway.com/auth/v1/user/me`,{headers:{Authorization:`Bearer ${event.accessToken}`},signal:AbortSignal.timeout(8000)});
  if(!auth.ok)throw new ServiceError(auth.status>=500?503:401,'暂时无法验证登录状态');
  const data=await auth.json(); const user=data.user||data.data?.user||data.data||data;
  requireAgentAccess(user,env.AGENT_ALLOWED_USERNAMES);
  const id=user.sub || user.id || user.user_id;
  if(typeof id!=='string'||!id) throw new ServiceError(401,'无法验证当前账号');
  trace=createUsageTrace({env,userId:id,jobId:event.jobId,fetchImpl});
  const result=await editImage({image:event.image,prompt:event.prompt,env,trace,fetchImpl});
  trace.complete();
  return respond(200,result);
 } catch(e) { return respond(e instanceof ServiceError?e.status:503,{error:e instanceof ServiceError?e.message:'修图请求超时或失败，原图和草稿已保留，可稍后重试'}); } finally { await trace?.flush(); }
}; }
exports.createHandler=createHandler;
exports.main=createHandler();
