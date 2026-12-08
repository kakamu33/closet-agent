# Agent 后端

独立 Node.js 20+ 工程，与 Flutter 客户端同仓库管理。目前以 CloudBase 普通事件云函数运行，不额外启动公开 HTTP 服务。无第三方运行时依赖。

## 维护边界

```text
src/
  adapters/cloudbase/handler.js  请求校验、鉴权、依赖组装、响应协议
  agent/orchestrator.js         模型工具循环、历史反馈、执行预算
  agent/tools.js                衣橱检索与搭配提案工具
  access/access_policy.js       认证用户名白名单
  providers/                    模型配置与调用适配
  infrastructure/               用户 JWT 数据网关及安全错误映射
  shared/service_error.js        跨层错误类型
```

流程层不依赖 Flutter 或云函数事件格式；模型通过函数参数注入，便于离线测试。CloudBase 数据访问集中在 wardrobe_gateway.js，仍使用当前用户 JWT 和已有 RLS/versioned snapshot，不能改成客户端指定 user_id 或管理员绕过鉴权。

工具目前只读衣橱并生成待确认提案，不直接写业务数据库。确认保存仍沿用客户端现有同步流程。搭配编排仍保持原行为；图片识别作为并列的持久任务模块，详见 [识别部署](../docs/recognition-deployment.md)。长期偏好记忆、推荐评分与搭配提速策略另行实现。后续按实际需求在 agent、providers 等层扩展，不提前创建空服务或微服务。

## 测试与部署

在仓库根目录执行：

```sh
npm --prefix backend test
npm --prefix backend run package
```

测试使用模拟网络，不调用付费模型、不读取本地 .env。打包脚本只包含 src、生成的 index.js 和部署 package.json，输出 ../build/wardrobeAgent.zip。测试还会解压真实产物并离线执行完整提案请求，检查部署闭包。

上传 ZIP 到现有 wardrobeAgent 普通云函数，入口 index.main，Node.js 20+。保留现有 CLOUDBASE_ENV_ID、LLM_PROVIDER、LLM_MODEL、LLM_API_KEY、AGENT_ALLOWED_USERNAMES。密钥仅配置在云端，不打包进 Flutter 或 ZIP。

旧 cloudfunctions/wardrobeAgent 入口只是兼容仓库内既有命令的转发模块，不是可直接上传的部署目录。唯一业务源码在本工程；移除兼容入口前需确认外部工具没有引用。

搭配功能本身无需数据库迁移；启用新增图片识别需追加007迁移及部署识别函数/定时器。识别采用数据库持久队列、租约和并发限制。当前仍是普通事件云函数，HTTP流式协议另行实现。

识别模块：`src/recognition/{schema,gateway,vision,worker}.js`；事件适配入口分别为 `adapters/cloudbase/recognition.js` 和 `recognition_worker.js`。打包命令同时生成三个ZIP，密钥均通过环境变量配置。

模型来源、环境变量与切换示例见 [模型来源切换](../docs/model-providers.md)。

用量日志部署、管理员统计查询及多套搭配行为见 [用量与多套搭配](../docs/model-usage-and-outfits.md)。

## Aidge 试衣间

打包后将 `build/wardrobeTryOn.zip` 上传至与 App 相同环境的 CloudBase 普通事件云函数 `wardrobeTryOn`，运行时 Node.js 20+，入口 `index.main`，超时设置为 120 秒。无需数据库迁移。云端环境变量如下。

| 变量 | 内容 |
| --- | --- |
| `CLOUDBASE_ENV_ID` | App 使用的云环境 ID |
| `CLOUDBASE_MEDIA_BUCKET` | App 使用的私有媒体桶 |
| `AGENT_ALLOWED_USERNAMES` | 允许使用试穿的 App 登录用户名，多个用户名用英文逗号分隔 |
| `API_KEY` | 所选来源的密钥。选 `aidge` 时用阿里云 Aidge Key，选 `seed` 时用火山方舟 Key。 |
| `TRY_ON_AVATARS` | JSON 数组，每项指定 `id`、`name`、`url`。例如 `[{"id":"straight","name":"模特 A","url":"https://example.com/model-a.jpg"}]`。用可授权使用、正面全身且阿里云可以直接读取的模特图片替换示例地址。 |

使用中国站 Aidge `AiTryOn`，先在 Aidge 开通虚拟试穿。App 用当前账号上传生成用的图片，云函数向 CloudBase 请求限时签名。多件试穿受接口两张商品图限制，超过两件时 App 先拼成一张商品参考图。记录保存在当前设备，可导出图片。等待期间可离开试衣间，App 进程需要继续运行。

### 切换试穿模型来源

在 `wardrobeTryOn` 云函数设置以下服务端变量。原有模特配置 `TRY_ON_AVATARS` 由两个来源共用。

| 变量 | 用途 |
| --- | --- |
| `TRY_ON_PROVIDER` | `aidge`（默认）走阿里云 AiTryOn，`seed` 走火山方舟 Seedream |
| `SEEDREAM_MODEL_ID` | Seedream 模型 ID 或推理接入点 ID，默认 `doubao-seedream-5-5-261028` |
| `TRY_ON_BASE_URL` | 可选，默认 `https://ark.cn-beijing.volces.com/api/v3` |


试穿要求和调整要求由 App 随每次请求提交。Seedream 会收到模特图和各件衣物的单独参考图。使用旧版 App 时，三件以上继续以合成参考图提交，已有试穿可点「重新生成」来使用切换后的来源。新版 App 会区分来源、Seedream 模型和提示词缓存。切换来源时同时把 `API_KEY` 换成对应平台的密钥。

「我的模特」使用现有试穿云函数和配置。用户全身照或生成的虚拟模特先保存在本机，参与试穿时上传到该账号的私有媒体路径，云函数签发短时链接供服务商读取。阿里云和 Seedream 均可使用用户照片，虚拟模特生成和背景选择使用 Seedream。当前仅提供正面试穿。
