'use strict';
const {timingSafeEqual} = require('node:crypto');
const {createGateway} = require('../../recognition/gateway');
const {runJobs} = require('../../recognition/worker');
function createHandler({env=process.env,fetchImpl=fetch,gatewayFactory=createGateway}={}) {
 return async event=>{
  const secret=event?.secret || event?.TriggerName;
  const expected=env.RECOGNITION_WORKER_SECRET;
  if (typeof secret!=='string' || !expected || Buffer.byteLength(secret)!==Buffer.byteLength(expected) || !timingSafeEqual(Buffer.from(secret),Buffer.from(expected))) return {statusCode:403,body:'{"error":"Forbidden"}'};
  try {
   await runJobs({gateway:gatewayFactory({env,fetchImpl}),env,fetchImpl});
   return {statusCode:200,body:'{"ok":true}'};
  } catch(_) { console.warn('[recognition] worker failed'); return {statusCode:503,body:'{"error":"Worker unavailable"}'}; }
 };
}
exports.createHandler=createHandler;
exports.main=createHandler();
