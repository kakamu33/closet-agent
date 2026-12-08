'use strict';
const {ServiceError} = require('../shared/service_error');
const fields = ['name','color','garment_role','fit','pattern','sleeve_length','length','style','category_ids'];
const roles = ['top','bottom','one_piece','outerwear','shoes','accessory','set'];
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function inputPayload(event, owner, bucket) {
  if (!uuid.test(event.id || '') || typeof event.draft_id !== 'string' || event.draft_id.length>160 || !event.draft_id ||
      !/^[a-f0-9]{64}$/.test(event.revision || '') || !Array.isArray(event.image_refs) || !event.image_refs.length || event.image_refs.length>3 ||
      !Array.isArray(event.requested_fields) || !event.requested_fields.length || event.requested_fields.some(f=>!fields.includes(f))) {
    throw new ServiceError(400,'识别任务格式不正确');
  }
  for (const reference of event.image_refs) {
    if (typeof reference !== 'string' || reference !== `storage://${bucket}/${owner}/${reference.split('/').at(-1)}` ||
        !/^[a-f0-9]{64}$/.test(reference.split('/').at(-1))) throw new ServiceError(403,'图片不属于当前账号或不是允许的存储桶');
  }
  const known = {};
  for (const field of fields) if (typeof event.known_attributes?.[field] === 'string') known[field] = event.known_attributes[field].slice(0,120);
  const catalog = (Array.isArray(event.category_catalog) ? event.category_catalog : []).slice(0,200)
    .filter(t=>t && uuid.test(t.id || '') && typeof t.name==='string' && t.name.length<=20 && (t.parent_id==null || uuid.test(t.parent_id)))
    .map(t=>({id:t.id,name:t.name,parent_id:t.parent_id || null}));
  return {category_catalog:catalog,image_refs:event.image_refs, requested_fields:[...new Set(event.requested_fields)],known_attributes:known};
}
function suggestions(value, requested, catalog = []) {
  const result = {};
  const fieldStates = {};
  for (const key of requested) {
    const row = value?.suggestions?.[key];
    fieldStates[key] = ['recognized','uncertain','not_applicable'].includes(row?.status) ? row.status : row?.value != null ? 'recognized' : 'uncertain';
    if (key==='category_ids') {
      if(row && row.confidence==='high' && Array.isArray(row.value)) {
        const allowed=new Set(catalog.map(t=>t.id));
        const ids=[...new Set(row.value.filter(id=>allowed.has(id)))].slice(0,10);
        if(ids.length) result[key]={value:ids,confidence:'high'};
      }
      continue;
    }
    if (!row || typeof row.value !== 'string' || !row.value.trim() || row.value.length>80 ||
        !['high','medium','low'].includes(row.confidence)) continue;
    if (key==='garment_role' && !roles.includes(row.value)) continue;
    result[key] = {value:row.value.trim(),confidence:row.confidence};
  }
  return {suggestions:result,field_states:fieldStates};
}
module.exports = {fields,roles,uuid,inputPayload,suggestions};
