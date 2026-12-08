# 搭配 Agent 云函数部署（多服务商连续对话版）

## 当前模型配置（优先按此节）

通过 LLM_PROVIDER 显式选择服务商：openai、deepseek、seed 或 qwen。只改密钥和模型名不会切换请求地址。

DeepSeek 官方配置：

```text
LLM_PROVIDER=deepseek
LLM_API_KEY=你在DeepSeek官方平台创建的Key
LLM_MODEL=deepseek-flash
```

保留 CLOUDBASE_ENV_ID 和 AGENT_ALLOWED_USERNAMES。填好以上新变量后可以删除旧 OPENAI_API_KEY、OPENAI_MODEL；旧变量仅兼容读取，不应同时配置不同服务商密钥。OPENAI_BASE_URL 不参与配置；如需指定地域或业务空间地址，使用 LLM_BASE_URL。完整切换方法见 [模型来源切换](model-providers.md)。

DeepSeek 默认请求为 https://api.deepseek.com/responses，模型名填写账号实际可用的 ID，例如 deepseek-flash、deepseek-v4-pro，默认明确关闭思考以控制交互延迟；客户端及工具协议保持不变。若使用其他平台出售的 DeepSeek 模型 Key，需确认协议兼容，并配置该平台自己的 LLM_BASE_URL，不能将该 Key 发往官方默认接口。

OpenAI 配置使用 LLM_PROVIDER=openai、LLM_API_KEY、LLM_MODEL；默认 provider=openai 兼容历史部署。

需重新上传 build/wardrobeAgent.zip，不需要重跑数据库 SQL 或更新 App。模型 API 测试均为模拟请求，实际网络、余额和模型权限需部署后验证。

依据：https://api-docs.deepseek.com/api/create-response/


## 已实现的范围

`backend/src/adapters/cloudbase/handler.js` 是腾讯 CloudBase 普通事件云函数适配器（原 `cloudfunctions/wardrobeAgent` 目录仅保留本地兼容入口），入口 `index.main`，Node.js 20.19 或更高。无需 npm 运行时依赖，使用内置 fetch。OpenAI Responses API 适配和业务工具分开。

接口沿用项目云调用：`POST /v1/functions/wardrobeAgent`，Authorization 为 CloudBase 用户 access token，请求体为：

```json
{"accessToken":"当前用户的CloudBase登录凭证","message":"用我的蓝色衬衫搭配一套通勤穿搭","history":[]}
```

此处 accessToken 不是 OpenAI Key。用户身份由网关验证的 `/auth/v1/user/me` 决定，客户端传来的 user_id、items 不被采用。数据库查询使用用户 JWT 和已有快照 RPC，无管理员密钥。

返回 `message` 和 `proposals`；每个草稿含 id、title、reason、status=draft，以及真实单品及其 sync_version。草稿会随会话保存，但不自动创建正式搭配；不能把草稿 UUID 当作已保存记录。工具只有 list_categories、search_wardrobe、propose_outfit、respond_without_outfit，没有删除或新增正式业务数据的权限。

Flutter 搭配页右上角「帮我搭配」已连接独立对话页面。会话自动保存，支持历史重新打开、删除及继续对话；请求包含长度预算内的历史需求、回复、草稿单品ID和拒绝状态，失败时保留消息以便重试。账号变化时清空上下文，迟到回复不展示。

响应包含 protocol=2，旧版云函数缺少此字段时客户端明确提示更新，不静默丢失上下文。必须重新上传新版部署包；保留四个环境变量。

Agent 请求使用独立65秒超时，其他请求仍为25秒。对话前尝试同步衣物和分类，有待同步数据时提示仅使用云端单品。搭配卡片从本机当前衣物记录读取真实图片；尚未同步到本机／已删除记录显示提示。

用户点击保存并确认后，重新检查当前账号、本机单品存在性，使用草稿稳定UUID调用现有 OutfitController.save，重复点击与重试复用该ID；不把模型工具调用当作用户确认。搭配仍经过现有队列、云端归属／引用校验和版本化同步。此处不是新增服务端 confirm 接口；跨设备并发删除可能导致同步待处理，不能把本机保存视为已经云端落库。已支持从单品详情固定单品和跨页面会话历史；尚未接入天气、图像识别。

## 部署前提

1. 先部署 `database/migrations/003_versioned_sync.sql`，并确认当前用户衣物已同步到云端。仅本机尚未同步的数据不参与搭配。
2. 核实 OpenAI 对使用者及部署地域的支持。当前项目已有函数默认地域为 ap-shanghai，这不是新函数真实部署地域的证明；中国大陆不在目前 OpenAI API 支持地域列表。不要把上海函数配置一个 Key 就视为可用，也不要通过第三方转发规避地域限制。若产品服务于不受支持地域，选择适用于当地的模型服务商，替换 model_client.js，保留业务工具。
3. API 账号需要可用额度，以及支持 Responses function calling 的模型权限。

## 控制台配置位置

打开腾讯云 CloudBase 控制台，选择本项目对应环境：

**云函数 → 新建普通事件云函数 wardrobeAgent → 函数代码上传 → 函数配置 → 环境变量 → 编辑**

不同控制台界面按钮名称可能略有变化；核心是该函数的「函数配置 / 环境变量」，不是 App .env，也不是腾讯云账号 API 密钥。

上传项目生成的 `build/wardrobeAgent.zip`，zip 根目录直接是 index.js 等文件。运行时 Node.js 20.19+，入口 index.main，执行超时建议70秒，开启正常公网访问。沿用已有 `/v1/functions/{name}` 云调用方式，不要另外创建匿名公开 HTTP 触发器。

| 环境变量 | 内容 |
|---|---|
| OPENAI_API_KEY | 你自己创建的 OpenAI API Key，仅填在控制台 |
| OPENAI_MODEL | 你的 API 项目可调用、支持 Responses function calling 的模型 ID，不是 ChatGPT 展示名称 |
| CLOUDBASE_ENV_ID | 与 App CLOUDBASE_ENV_ID 一致的环境 ID |
| AGENT_ALLOWED_USERNAMES | 允许使用 Agent 的登录 username，多个用英文逗号分隔，例如 kakamu,alice；不区分大小写；为空时拒绝所有请求 |

username 在 App 个人页的 @ 后面或 CloudBase 身份认证／用户管理中查看，必须是登录用户名，不是昵称、邮箱或用户 ID。服务端只采用 Auth /user/me 已验证的 username，不接受客户端上报的 username。旧变量 AGENT_ALLOWED_USER_IDS 已停用，应删除。

白名单账号不设每日、每月、累计次数或产品 token 配额，模型供应商余额与速率限制仍然适用。修改名单并保存函数配置后，后续请求按新名单判断，无需重新登录 App。单次超时、对话长度、工具调用次数是请求保护，仍然保留。不要在聊天或工单中粘贴真实 Key、用户 token 或控制台完整环境变量截图。

保存配置并部署后，用测试账号自己的短期 access token，在控制台测试事件中提交上述请求。控制台测试事件也可能被保存，请测试后移除 token。不需要、也不应该在测试事件中提交 OpenAI Key。

当前 username 白名单用于控制开通权限；白名单账号不限累计额度，其他账号拒绝访问。后续公开非白名单用户时再单独增加普通用户额度策略；仍需关注并发和供应商费用监控。每次最多5轮模型请求、8次工具调用、3套草稿，每轮输出最多1800 token；总时限60秒，不自动重试模型请求。查询返回最多30件，关键词采用字面包含匹配，暂不支持语义向量搜索、图像识别或大衣橱分页。不会把图片、订单、登录凭证发给模型；检索结果会包含衣物名称、品牌、颜色、备注和分类信息。

## 验证及故障

```sh
npm --prefix backend test
npm --prefix backend run package
```

本地测试使用假模型和假网关，不读取真实 Key、不产生付费调用，也不证明腾讯云部署和网络可用。

- 503 尚未配置：检查四个环境变量。
- 401：更换当前账号有效的登录 token。
- 403 测试未开通：检查 AGENT_ALLOWED_USERNAMES 包含该账号的登录 username。
- 503 衣橱数据不可用：检查迁移003、用户身份和云端数据。
- 429：检查 API 额度或服务商限流。
- 凭证或地域不可用：检查真实 API Key、模型权限和支持地域。
- 超时：检查函数公网网络、地域和模型延迟。

函数不记录请求体、衣橱数据、Key 或登录凭证，上游报错也不原样回传。

## 依据

- OpenAI function calling：https://developers.openai.com/api/docs/guides/function-calling
- OpenAI 支持地域：https://developers.openai.com/api/docs/supported-countries
- 腾讯云环境变量：https://docs.cloudbase.net/cloud-function/function-configuration/env

## 连续对话的图片卡片协议
App中的单品照片由真实衣物ID关联，不依赖模型生成图片。每轮推荐/调整必须重新查询并调用propose_outfit；纯澄清、解释、无可行方案使用respond_without_outfit。
服务器不再把无草稿的纯文字推荐直接作为成功结果，会提示模型修复一次；仍不遵守协议则明确报错，避免悄悄丢失图片卡片。检索支持真实单品ID，方便后续对话重新验证历史草稿。
该修复只需更新现有wardrobeAgent函数的代码包，保留LLM_PROVIDER、LLM_MODEL、LLM_API_KEY及白名单等环境变量。无需修改模型名称、数据库或重装App。

会话持久化和006部署步骤见 [assistant-history.md](assistant-history.md)。


### 后端工程与打包

Agent 源码统一维护在 `backend/src/`，不要再把业务逻辑写入旧目录。执行 `npm --prefix backend run package`，将生成的 `build/wardrobeAgent.zip` 上传现有函数。**不要直接上传 `cloudfunctions/wardrobeAgent/` 文件夹**：其中的兼容入口依赖仓库内的后端路径。生成的 ZIP 包含完整后端源码，可脱离仓库独立加载；不包含测试、环境变量或密钥。函数名称、入口 `index.main`、环境变量和客户端协议不变，无需数据库迁移。
