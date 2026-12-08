'use strict';
const ROLES=new Set(['top','bottom','one_piece','outerwear','shoes','accessory','set']);
function details(item) {try {return typeof item.details_json==='string'?JSON.parse(item.details_json):item.details_json || {};}catch(_){return {};}}
function garmentRole(item,categories=[]) {
  let ids=item.tag_ids_json || [];
  try {if(typeof ids==='string') ids=JSON.parse(ids);}catch(_){ids=[];}
  const selected=categories.filter(c=>Array.isArray(ids)&&ids.includes(c.id)).map(c=>c.name).join(' ');
  // The user's category is authoritative; old visual tags cannot contradict it.
  const categoryRole=inferRole(selected);
  if(categoryRole) return categoryRole;
  const role=details(item).garment_role;
  if(ROLES.has(role)) return role;
  return inferRole(item.name || '');
}
function inferRole(names) {
  if(/连衣裙|连体[裤衣装]/u.test(names)) return 'one_piece';
  if(/半身裙|短裙|长裙|短裤|长裤|牛仔裤|小脚裤|阔腿裤|下装/u.test(names)) return 'bottom';
  if(/外套|风衣|羽绒服|大衣/u.test(names)) return 'outerwear';
  if(/T恤|上装|上衣|衬衫|背心|吊带|卫衣|毛衣/iu.test(names)) return 'top';
  if(/鞋|靴/u.test(names)) return 'shoes';
  if(/套装/u.test(names)) return 'set';
  if(/配饰|首饰|项链|围巾|帽子/u.test(names)) return 'accessory';
  return null;
}
function allowsBottomLayering(message) {
  return typeof message==='string' && /裙裤叠穿/u.test(message) && !/(不要|不想|禁止|避免).{0,8}裙裤叠穿/u.test(message);
}
function validateOutfit(items,categories,{allowBottomLayering=false}={}) {
  if(allowBottomLayering) return null;
  const roles=items.map(item=>garmentRole(item,categories));
  if(roles.filter(r=>r==='bottom').length>1) return '一套普通搭配只能有一件主下装，请在短裙、短裤等下装中选择一件';
  if(roles.includes('one_piece') && roles.includes('bottom')) return '连衣裙或连体装默认不搭配额外主下装，请调整';
  return null;
}
module.exports={garmentRole,validateOutfit,allowsBottomLayering};
