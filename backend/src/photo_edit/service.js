'use strict';
const {ServiceError} = require('../shared/service_error');
const {imageRequest} = require('../providers/image_request');
const {measure} = require('../observability/model_usage');
const MAX = 4 * 1024 * 1024;
async function editImage({image,prompt,env,trace,fetchImpl=fetch}) {
  if(typeof prompt!=='string'||!prompt.trim()||prompt.length>1000) throw new ServiceError(400,'请填写 1000 字以内的修图要求');
  if(typeof image!=='string'||image.length>Math.ceil(MAX/3)*4||!/^[A-Za-z0-9+/]+={0,2}$/.test(image)) throw new ServiceError(400,'图片无效或超过 4MB');
  const bytes=Buffer.from(image,'base64');
  if(!bytes.length||bytes.length>MAX||!bytes.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]))) throw new ServiceError(400,'请上传 PNG 图片');
  if(!env.IMAGE_EDIT_MODEL?.trim()) throw new ServiceError(503,'请配置 IMAGE_EDIT_MODEL 和 IMAGE_EDIT_API_KEY（Seed 可用 SEED_API_KEY）');
  const promptText='编辑用户上传的真实衣物照片。仅按用户要求调整；保留衣物数量、轮廓、版型、印花文字、材质纹理和细节；未要求时不修改背景，不添加物品。用户要求：'+prompt.trim();
  const request=imageRequest(env,bytes,promptText);
  return measure(trace,{feature:'photo_edit',stage:'edit',provider:(env.IMAGE_EDIT_PROVIDER || 'openai').trim().toLowerCase(),model:env.IMAGE_EDIT_MODEL.trim(),inputImages:1},async report=>{
  const response=await fetchImpl(request.endpoint,{method:'POST',headers:request.headers,body:request.body,signal:AbortSignal.timeout(105000)});
  report({httpStatus:response.status,requestId:response.headers?.get?.('x-request-id')});
  if(!response.ok) throw new ServiceError(response.status===429?429:502,({401:'修图密钥无效，请检查云端配置',403:'修图服务未授权，请检查模型权限',404:'修图模型或接口不存在，请检查 IMAGE_EDIT_MODEL、BASE_URL 和模型开通状态',400:'修图请求参数被模型拒绝，请更新 wardrobePhotoEdit 云函数并检查服务日志',429:'修图服务限流或额度不足，请检查方舟额度后重试'})[response.status] || `修图模型请求失败（HTTP ${response.status}），请查看 wardrobePhotoEdit 服务日志`);
  // Accept inline output only: never fetch a URL returned by an arbitrary provider.
  const length=Number(response.headers.get('content-length'));
  if(length>6*1024*1024) throw new ServiceError(502,'修图结果过大，请更换输出配置');
  const reader=response.body.getReader(); const chunks=[]; let size=0;
  try { while(true) { const {done,value}=await reader.read(); if(done)break; size+=value.length; if(size>6*1024*1024)throw new ServiceError(502,'修图结果过大'); chunks.push(value); } } finally { await reader.cancel().catch(()=>{}); }
  const result=JSON.parse(Buffer.concat(chunks).toString());
  report({usage:result.usage,requestId:result.id});
  const output=result.data?.[0]?.b64_json;
  if(typeof output!=='string'||output.length>Math.ceil(MAX/3)*4||!/^[A-Za-z0-9+/]+={0,2}$/.test(output)) throw new ServiceError(502,'修图结果格式不正确，需要 b64_json 图片');
  report({outputImages:1});
  return {image:output};
  });
}
module.exports={editImage};
