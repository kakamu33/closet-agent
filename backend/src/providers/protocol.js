'use strict';

// Business workflows use one internal Responses-shaped representation. Only this
// boundary translates Chat Completions history, tool calls, images and usage.
function chatMessages(input, instructions) {
  const messages = instructions ? [{role: 'system', content: instructions}] : [];
  for (const item of input) {
    if (item.type === 'function_call') {
      const call = {id: item.call_id, type: 'function', function: {name: item.name, arguments: item.arguments}};
      const last = messages.at(-1);
      if (last?.role === 'assistant' && last.tool_calls) last.tool_calls.push(call);
      else messages.push({role: 'assistant', content: null, tool_calls: [call]});
    } else if (item.type === 'function_call_output') {
      messages.push({role: 'tool', tool_call_id: item.call_id, content: item.output});
    } else if (item.role || item.type === 'message') {
      const content = typeof item.content === 'string' ? item.content : (item.content || []).map(part => {
        if (part.type === 'input_image') return {type: 'image_url', image_url: {url: part.image_url, ...(part.detail ? {detail: part.detail} : {})}};
        return {type: 'text', text: part.text || ''};
      });
      messages.push({role: item.role || 'assistant', content});
    }
  }
  return messages;
}
function modelRequest(settings, {input, instructions, tools, max_output_tokens, json = false}) {
  if (settings.protocol === 'chat') return {
    model: settings.model, messages: chatMessages(input, instructions), max_tokens: max_output_tokens,
    enable_thinking: false,
    ...(json ? {response_format: {type: 'json_object'}} : {}),
    ...(tools?.length ? {tools: tools.map(({type, ...definition}) => ({type, function: definition})), parallel_tool_calls: false} : {}),
  };
  return {model: settings.model, input, store: false, max_output_tokens,
    ...(instructions ? {instructions} : {}),
    ...(tools?.length ? {tools, parallel_tool_calls: false} : {}),
    ...(json ? {text: {format: {type: 'json_object'}}} : {}),
    ...(settings.provider === 'deepseek' ? {reasoning: {effort: 'none'}} : {}),
    ...(settings.provider === 'seed' ? {thinking: {type: 'disabled'}} : {}),
  };
}
function modelResult(settings, result) {
  if (settings.protocol !== 'chat') return result;
  const choice = result.choices?.[0];
  const output = [];
  if (typeof choice?.message?.content === 'string' && choice.message.content) output.push({type: 'message', role: 'assistant', content: [{type: 'output_text', text: choice.message.content}]});
  for (const call of choice?.message?.tool_calls || []) {
    if (call.type !== 'function' || !call.id || !call.function?.name) continue;
    output.push({type: 'function_call', call_id: call.id, name: call.function.name, arguments: call.function.arguments});
  }
  return {status: ['stop', 'tool_calls'].includes(choice?.finish_reason) ? 'completed' : 'incomplete', output,
    usage: {input_tokens: result.usage?.prompt_tokens || 0, output_tokens: result.usage?.completion_tokens || 0}};
}
module.exports = {modelRequest, modelResult, chatMessages};
