const {garmentRole,validateOutfit}=require('./outfit_policy');
'use strict';
const {randomUUID} = require('node:crypto');
const definition = (name, description, properties, required) => ({
  type: 'function', name, description, strict: true,
  parameters: {type: 'object', properties, required, additionalProperties: false},
});
const outfitProperties = {
  title: {type:'string', maxLength:60},
  item_ids: {type:'array', items:{type:'string'}, minItems:1, maxItems:12},
  reason: {type:'string', maxLength:800},
};
const tools = [
  definition('list_categories', '查询当前用户现有衣物分类', {}, []),
  definition('search_wardrobe', '搜索真实衣物，空关键词浏览衣橱，每次最多30件',
    {query: {type: 'string', maxLength: 100}}, ['query']),
  definition('browse_wardrobe','按穿着角色浏览并分页；offset从0开始，next_offset非空时可继续',{role:{type:'string',enum:['all','top','bottom','one_piece','outerwear','shoes','accessory','set']},offset:{type:'integer',minimum:0,maximum:1000}},['role','offset']),
  definition('respond_without_outfit', '仅用于澄清问题、解释原因或确实没有可行搭配。不能用它代替推荐/调整搭配；具体搭配必须提交 propose_outfit。App会展示草稿中单品的已有照片，不需要模型生成图片。', {
    kind: {type:'string', enum:['question','explanation','no_match']},
    message: {type:'string', minLength:1, maxLength:1500},
  }, ['kind','message']),
  definition('propose_outfit', '提交一套待用户确认的搭配草稿，不会保存为正式搭配', outfitProperties, ['title','item_ids','reason']),
  definition('propose_outfits', '一次提交本轮要求的多套搭配，组合须有区别；共用检索结果，每套独立待确认，不保存为正式搭配', {
    outfits: {type:'array', minItems:1, maxItems:3, items:{type:'object',properties:outfitProperties,required:['title','item_ids','reason'],additionalProperties:false}},
  }, ['outfits']),
];
function details(row) {
  try { const v = typeof row.details_json === 'string' ? JSON.parse(row.details_json) : row.details_json; return v && typeof v === 'object' && !Array.isArray(v) ? v : {}; } catch (_) { return {}; }
}
function createTools({items, categories, requiredItemId, rejected = [], allowBottomLayering = false, maxProposals = 3}) {
  items = items.filter(row => !details(row).status || details(row).status === 'ready');
  const seen = new Set();
  const proposals = [];
  let reply = null;
  const compact = row => ({id: row.id, name: row.name, brand: row.brand,
    color: row.color, garment_role:garmentRole(row,categories), notes: row.notes, sync_version: row.sync_version,
    warmth: details(row).warmth, seasons: details(row).seasons, size: details(row).size, material: details(row).material,
    ...Object.fromEntries(['fit','pattern','sleeve_length','length','style'].filter(key=>typeof details(row)[key]==='string').map(key=>[key,details(row)[key]])),
    category_ids: parseTags(row.tag_ids_json)});
  const allowed = new Map(tools.map(tool => [tool.name, tool.parameters]));
  async function execute(name, args) {
    const schema = allowed.get(name);
    if (!schema || !args || typeof args !== 'object' || Array.isArray(args) ||
        Object.keys(args).some(key => !schema.required.includes(key)) ||
        schema.required.some(key => !(key in args))) {
      return {error: '工具或参数不合法'};
    }
    if (name === 'propose_outfits') {
      if (!Array.isArray(args.outfits) || args.outfits.length<1 || args.outfits.length>maxProposals) return {error:'搭配数量不符合本轮要求'};
      const before=proposals.length;
      try {
        for (const outfit of args.outfits) {
          const result=await execute('propose_outfit',outfit);
          if (result.error) { proposals.splice(before); return result; }
        }
      } catch (error) { proposals.splice(before); throw error; }
      return {status:'draft',proposal_ids:proposals.slice(before).map(p=>p.id),message:'搭配草稿已生成，每套需用户独立确认'};
    }
    if (name === 'respond_without_outfit') {
      if (!['question','explanation','no_match'].includes(args.kind) || typeof args.message !== 'string' || !args.message.trim() || args.message.length>1500) return {error:'回复类型或内容不合法'};
      reply = {kind:args.kind, message:args.message.trim()};
      return {status:'ok'};
    }
    if (name === 'list_categories') return categories.map(({id, name, parent_id}) => ({id, name, parent_id}));
    if(name==='browse_wardrobe') {
      if(!['all','top','bottom','one_piece','outerwear','shoes','accessory','set'].includes(args.role) || !Number.isInteger(args.offset) || args.offset<0 || args.offset>1000) return {error:'分页参数不合法'};
      const matches=items.filter(row=>args.role==='all' || garmentRole(row,categories)===args.role);
      const rows=matches.slice(args.offset,args.offset+30);rows.forEach(row=>seen.add(row.id));
      return {items:rows.map(compact),total:matches.length,next_offset:args.offset+rows.length<matches.length?args.offset+rows.length:null};
    }
    if (name === 'search_wardrobe') {
      if (typeof args.query !== 'string' || args.query.length > 100) return {error: '搜索词不合法'};
      const query = args.query.trim().toLocaleLowerCase();
      const matches = items.filter(row => !query || [row.id, row.name, row.color, row.brand, row.notes, details(row).style, details(row).fit,details(row).pattern,
        ...categories.filter(tag => parseTags(row.tag_ids_json).includes(tag.id)).map(tag => tag.name)]
        .some(value => typeof value === 'string' && value.toLocaleLowerCase().includes(query)));
      const rows = matches.slice(0, 30);
      rows.forEach(row => seen.add(row.id));
      return {items: rows.map(compact), total: matches.length, truncated: matches.length > rows.length};
    }
    if (typeof args.title !== 'string' || !args.title.trim() || args.title.length > 60 ||
        typeof args.reason !== 'string' || args.reason.length > 800 || !Array.isArray(args.item_ids) ||
        args.item_ids.length < 1 || args.item_ids.length > 12 ||
        new Set(args.item_ids).size !== args.item_ids.length || args.item_ids.some(id => !seen.has(id))) {
      return {error: '搭配必须引用已查询的真实单品，且名称和说明符合长度限制'};
    }
    const violation=validateOutfit(args.item_ids.map(id=>items.find(row=>row.id===id)),categories,{allowBottomLayering});
    if(violation) return {error:violation};
    const combination = [...args.item_ids].sort().join('|');
    if(proposals.some(p=>p.items.map(item=>item.id).sort().join('|')===combination)) return {error:'本轮已推荐这套组合，请更换单品'};
    if (rejected.some(ids => [...ids].sort().join('|') === combination)) return {error:'用户已不采用这套单品组合，请结合拒绝原因更换搭配'};
    if (requiredItemId && !args.item_ids.includes(requiredItemId)) return {error: '搭配必须保留用户指定的单品'};
    if (proposals.length >= maxProposals) return {error:'已达到本轮请求的搭配数量，不要继续追加'};
    const proposal = {id: randomUUID(), title: args.title.trim(), reason: args.reason,
      items: args.item_ids.map(id => compact(items.find(row => row.id === id))), status: 'draft'};
    proposals.push(proposal);
    return {proposal_id: proposal.id, status: 'draft', message: '草稿已生成，尚未保存'};
  }
  return {execute, proposals, get reply() {return reply;}};
}
function parseTags(value) {
  if (Array.isArray(value)) return value;
  try { const parsed = JSON.parse(value || '[]'); return Array.isArray(parsed) ? parsed : []; }
  catch (_) { return []; }
}
module.exports = {tools, createTools};
