'use strict';

const { providerConfig } = require('./model_config');
const { ServiceError } = require('../shared/service_error');

const defaultModel = 'doubao-seedream-5-5-261028';

function seedTryOnConfig(env, key) {
  const { baseUrl } = providerConfig('seed', env.TRY_ON_BASE_URL);
  const model = env.SEEDREAM_MODEL_ID?.trim() || defaultModel;
  return { endpoint: baseUrl + '/images/generations', key, model };
}

async function seedTryOn({ settings, modelUrl, garmentUrls, previousUrl, prompt, signal, fetchImpl }) {
  const instructions = previousUrl ? [
    '编辑图1，也就是上一张试穿结果。图2是原模特参考，图3及后续是原衣物与配饰参考。',
    '只按本次调整要求修改图1。保留未要求更改的衣物、模特脸和体型、姿势、背景、光线与全身取景。需要修正的衣物细节以原衣物参考图为准。',
    '只输出一张完整试穿照片，不要拼图或文字。',
    `本次调整要求：${prompt}`,
  ].filter(Boolean).join('\n') : [
    '生成一张写实的正面全身虚拟试穿预览图。图1是模特，后续图片中的每一件服装或配饰都是要穿戴的单品。参考图有多件衣物时，逐件辨认并穿到对应部位。',
    '保持图1模特的脸、体型、站姿、背景和全身取景。忠实保留参考衣物的颜色、纹理、领口、袖长、裤长、裙长、图案和版型。外套穿在内搭外，衬衫作为外搭时自然敞开。',
    '清除被替换的原服装可见部分，保留未替换部位的原衣物和鞋子。只输出一张试穿照片，不添加多余衣物、配饰、文字或拼图。',
    prompt ? `本次试穿穿法或细节要求：${prompt}` : null,
  ].filter(Boolean).join('\n');
  return generateSeedImage({
    settings, instructions, signal, fetchImpl,
    images: previousUrl ? [previousUrl, modelUrl, ...garmentUrls] : [modelUrl, ...garmentUrls],
  });
}

async function createSeedAvatar({ settings, description, background, signal, fetchImpl }) {
  return generateSeedImage({
    settings, signal, fetchImpl,
    instructions: [
      '生成一张虚构成年模特的写实试穿参考图。单人，正面平视站立，从头到鞋完整入镜，双臂自然垂下并稍离身体，穿无图案的素色短袖和长裤，柔和均匀光线。',
      `模特外观：${description}。背景：${background}。只生成一张照片，无文字或道具。`,
    ].join(' '),
  });
}

async function editSeedAvatar({ settings, images, backgroundMode, background, clothing, description, signal, fetchImpl }) {
  const scene = {
    keep: '保留原照片的背景和光照。',
    remove: '去掉原背景及背景杂物，换为干净的纯白底。',
    replace: `将背景替换为：${background?.trim() ?? ''}。`,
  }[backgroundMode];
  const outfit = {
    base: '将原衣服换成无图案、不透的素色贴身短袖和骑行短裤。',
    underwear: '为成年模特换上不透明、覆盖充分的运动内衣和运动短裤，呈现中性的试衣参考照。',
    keep: '保留原有衣服和鞋子。',
  }[clothing];
  return generateSeedImage({
    settings, signal, fetchImpl, images,
    instructions: [
      '根据参考照片生成一张正面全身试衣模特参考照。保留人物的脸、身份、肤色和发型，头顶到双脚完整入镜，保持自然站姿。',
      '图1是正面全身主照，以它为准确定站姿、全身构图和原背景。',
      images.length > 1 ? '图2及后续是同一个人的补充参考，用于核对脸部、发型和体型细节。保持图1人物身份，不采用补充图里的服装、姿势、背景或其他人物。' : '',
      scene, outfit,
      description ? `用户对体型比例或其他细节的调整要求：${description}。未指定的身体特征保持原样。` : '',
      '只输出一张写实照片，不添加文字。人物须始终穿着衣物。',
    ].filter(Boolean).join(' '),
  });
}

async function generateSeedImage({ settings, instructions, images, signal, fetchImpl }) {
  const response = await fetchImpl(settings.endpoint, {
    method: 'POST',
    signal,
    redirect: 'error',
    headers: { Authorization: `Bearer ${settings.key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model: settings.model,
      prompt: instructions,
      ...(images ? { image: images } : {}),
      size: /^doubao-seedream-4-(?:0|5)(?:-|$)/.test(settings.model) ? '2K' : '1024x1536',
      response_format: 'url',
      watermark: false,
      ...(/seedream-(?:4-|5-0-lite)/.test(settings.model) ? { sequential_image_generation: 'disabled' } : {}),
    }),
  });
  const result = await response.json().catch(() => null);
  const imageUrl = result?.data?.[0]?.url;
  if (!response.ok || typeof imageUrl !== 'string' || !imageUrl.startsWith('https://')) {
    const messages = {
      401: 'Seedream 试穿密钥无效，请检查 API_KEY',
      403: 'Seedream 试穿未授权，请检查方舟模型开通状态',
      429: 'Seedream 试穿限流或额度不足，请稍后重试',
    };
    const code = result?.error?.code ?? result?.data?.[0]?.error?.code;
    const detail = typeof code === 'string' && /^[\w.-]{1,80}$/.test(code)
      ? code : `HTTP ${response.status}`;
    throw new ServiceError(response.status === 429 ? 429 : 502,
      messages[response.status] || `Seedream 试穿失败（${detail}）`);
  }
  return imageUrl;
}

module.exports = { seedTryOnConfig, seedTryOn, createSeedAvatar, editSeedAvatar };
