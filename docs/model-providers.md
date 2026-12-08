# 模型来源切换

源码适配入口为 `backend/src/providers`。业务层保留统一工具调用、会话和视觉输出格式，不依赖服务商协议。切换已支持来源只需修改云函数环境变量并保存配置，不需修改代码或重新打 App 包。首次使用需先部署本次的新函数包。

## 配置分组

| 功能 | 云函数 | 来源 | 模型名称 | 密钥 | 可选基础地址 |
| --- | --- | --- | --- | --- | --- |
| 搭配主模型 | wardrobeAgent | LLM_PROVIDER | LLM_MODEL | LLM_API_KEY | LLM_BASE_URL |
| 候选视觉复核 | wardrobeAgent | VISION_LLM_PROVIDER | VISION_LLM_MODEL | VISION_LLM_API_KEY | VISION_LLM_BASE_URL |
| 衣物识别 | wardrobeRecognitionWorker | VISION_LLM_PROVIDER | VISION_LLM_MODEL | VISION_LLM_API_KEY | VISION_LLM_BASE_URL |
| AI 修图 | wardrobePhotoEdit | IMAGE_EDIT_PROVIDER | IMAGE_EDIT_MODEL | IMAGE_EDIT_API_KEY | IMAGE_EDIT_BASE_URL |

来源值统一为 `openai`、`deepseek`、`seed`、`qwen`，忽略首尾空格和大小写。模型名称必须是对应账号实际可调用的 API 模型 ID；Seed 也可以填该账号的推理接入点 ID。不硬编码聊天模型名称白名单，新版本如果继续兼容同一协议无需修改代码。

同一云函数的主模型和视觉模型可来自不同服务商；不同云函数也可以各自选型。显式设置 VISION_LLM_PROVIDER 后，必须填写 VISION_LLM_MODEL 和对应服务密钥，不会借用主模型的通用密钥或地址。Seed 功能可以统一读取 SEED_API_KEY。未指定视觉来源时允许回退 LLM_*；建议完整填写各组配置。视觉复核需 VISION_LLM_API_KEY，Seed 也可以通过 SEED_API_KEY 配合 VISION_LLM_MODEL 启用，AGENT_VISUAL_REVIEW=false 仍可关闭。

## 默认地址和协议

| 来源 | 默认 BASE_URL | 搭配/视觉协议 | 修图协议 |
| --- | --- | --- | --- |
| openai | https://api.openai.com/v1 | /responses | /images/edits，multipart |
| deepseek | https://api.deepseek.com | /responses | 不支持编辑后图片输出，配置时明确报错 |
| seed | https://ark.cn-beijing.volces.com/api/v3 | /responses | /images/generations，JSON + 图片 Data URL |
| qwen | https://dashscope.aliyuncs.com/compatible-mode/v1 | /chat/completions | /images/generations，JSON + 图片 Data URL |

BASE_URL 填基础地址，不含 `/responses`、`/chat/completions`、`/images/edits` 或 `/images/generations`。只允许无用户名、密码、查询参数和片段的 HTTPS 地址。千问推荐填控制台给出的业务空间专属地址，例如 `https://你的业务空间ID.cn-beijing.maas.aliyuncs.com/compatible-mode/v1`；地域、Key、模型需匹配。

切换来源时一起更新 MODEL 和 API_KEY；如曾自定义 BASE_URL，应删除使其采用新来源默认地址，或换为新来源地址。OPENAI_BASE_URL 不读取；旧 OPENAI_API_KEY / OPENAI_MODEL 只在来源为 openai 时兼容，不会泄漏到其他供应商。

## 当前选定方案：Seed 2.1 Lite + Seedream 5.0 Flash

识别、搭配对话与视觉复核统一使用 Seed 2.1 Lite；AI 修图使用 Seedream 5.0 Flash。模型仍由环境变量决定，代码不锁定来源或型号。以下版本 ID 需在方舟账号内开通；若控制台提供不同版本或接入点 ID（ep-…），使用该账号实际可调用的 ID。

wardrobeAgent：

```dotenv
LLM_PROVIDER=seed
LLM_MODEL=doubao-seed-2-1-lite-260915
LLM_API_KEY=填你的方舟密钥
VISION_LLM_PROVIDER=seed
VISION_LLM_MODEL=doubao-seed-2-1-lite-260915
VISION_LLM_API_KEY=填你的方舟密钥
AGENT_VISUAL_REVIEW=true
```

wardrobeRecognitionWorker：

```dotenv
VISION_LLM_PROVIDER=seed
VISION_LLM_MODEL=doubao-seed-2-1-lite-260915
VISION_LLM_API_KEY=填你的方舟密钥
```

wardrobePhotoEdit：

```dotenv
IMAGE_EDIT_PROVIDER=seed
IMAGE_EDIT_MODEL=doubao-seedream-5-0-flash-260915
IMAGE_EDIT_API_KEY=填你的方舟密钥
```

已有 CloudBase 环境、白名单、存储桶、识别 service_role 和定时器等配置保持原用途。wardrobeRecognition 入队函数不请求模型，无需为了切换模型更新它的模型变量。

## 其他来源示例

主模型可切换为：

| LLM_PROVIDER | LLM_MODEL 示例 | LLM_API_KEY 来源 |
| --- | --- | --- |
| deepseek | deepseek-flash | DeepSeek 开放平台 |
| openai | 账号已开通的支持 Responses 工具调用的模型 ID | OpenAI API 项目 |
| qwen | qwen3.7-plus | 阿里云百炼 |

视觉模型必须实际支持图像输入（例如 DeepSeek Flash；DeepSeek V4 Pro 不支持）。不能把纯文本模型填到视觉组，也不能把 Seedream 填到搭配组。

千问修图当前适配 `qwen-image-3.0` / `qwen-image-3.0-pro` 的内联 Base64 输出。旧 Edit / 2.1 系列仅返回 URL 的接口不在此适配范围内，会在上传前报清楚配置错误；服务端不会下载模型返回的任意 URL。OpenAI 修图需要支持 `/images/edits` 且返回 b64_json 的模型。

所有对话/视觉请求默认关闭深度思考：DeepSeek 使用 reasoning.effort=none，Seed 使用 thinking.type=disabled，千问使用 enable_thinking=false。工具调用 ID、多轮工具结果、图片输入和 Token 用量在适配层转换，用户身份与确认保存规则不改变。

## 更新与验证

```sh
npm --prefix backend test
npm --prefix backend run package
```

上传 `build/wardrobeAgent.zip`、`build/wardrobeRecognitionWorker.zip`、`build/wardrobePhotoEdit.zip` 到对应普通云函数，入口 `index.main`、Node.js 20+。打包也会生成 wardrobeRecognition.zip，但本次切换无需重部署该函数。仅切换来源无需 SQL 迁移或客户端更新。用量统计和多套搭配属于后续功能，其部署见 [用量与多套搭配](model-usage-and-outfits.md)。

本地测试使用模拟供应商响应，覆盖来源切换、多轮工具调用、视觉图片和 JSON 输出、用量转换、图片编辑和不支持的能力。未调用付费 API；部署后需分别验证一次搭配、连续调整、单张识别、修图预览，再切回旧来源验证。

协议参考：
- [方舟 Responses 工具](https://docs.volcengine.com/docs/ark/tools-overview?lang=zh)
- [方舟深度思考配置](https://docs.volcengine.com/docs/ark/responses-api-deep-thinking?lang=zh)
- [Seedream 图片 API](https://docs.volcengine.com/docs/ark/image-generation-api?lang=zh)
- [千问 Function Calling](https://help.aliyun.com/zh/model-studio/qwen-function-calling)
- [千问图片编辑协议和内联输出限制](https://help.aliyun.com/zh/model-studio/qwen-image-generation-and-editing-api-reference)
