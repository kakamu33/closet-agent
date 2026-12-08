# 模型用量日志与多套搭配

## 本次部署

1. 在 CloudBase PG 管理员 SQL 控制台执行 `database/migrations/010_model_usage.sql`。可重复执行，不修改已有衣物、草稿或会话数据。
2. 上传新版 `build/wardrobeAgent.zip`、`build/wardrobeRecognitionWorker.zip`、`build/wardrobePhotoEdit.zip`，入口均为 `index.main`。无需更新 `wardrobeRecognition` 入队函数或定时器。
3. 在这三个函数配置 `MODEL_USAGE_SERVICE_KEY`：值为同一个 CloudBase 环境的 **service_role API Key**，不是模型厂商的 Key。识别 Worker 已有 `RECOGNITION_SERVICE_KEY` 时可复用，代码会回退使用它。搭配和修图函数建议显式填写 MODEL_USAGE_SERVICE_KEY。
4. 各自的 `LLM_*`、`VISION_LLM_*`、`IMAGE_EDIT_*`、白名单和桶配置保留。本次未更换实际模型。
5. 客户端更新后显示套数入口，并将会话 ID、修图任务 ID 发给服务端关联日志。旧客户端仍可用自然语言要求多套，但日志没有完整客户端会话维度。

所有密钥只放云函数环境变量。云函数中的 service_role Key 只传给专用日志写入地址；衣橱查询和偏好读取继续使用用户 JWT，模型工具不持有此 Key，也不能调用日志管理接口。

## 记录的范围

每次用户请求生成一个 `operation_id`；每次实际模型 HTTP 调用生成一个唯一 `id`。一轮搭配中的检索模型调用、后续生成和候选视觉复核共享 operation_id。用户手动重试产生新的 operation_id，因为上次可能已经产生供应商消耗，不能把重试覆盖掉。

记录内容：

- 已验证的 user_id（不接受客户端 user_id）、会话 session_id、识别/修图 job_id。
- feature：styling / recognition / photo_edit；stage：agent / visual_review / extract / edit。
- provider、准确的 model ID、调用顺序、开始时间、耗时、HTTP 状态、供应商请求 ID。
- 模型调用 status：succeeded / failed / cancelled。operation_status 表示整个业务结果：succeeded / failed / discarded（例如识别返回后任务已取消，结果没有采用）。模型调用成功不代表业务结果一定成功。
- 输入、输出、缓存命中、推理和总 Token；图片输入/输出数量。meter 区分 tokens 和 images。

缓存 Token 通常是输入的子集，推理 Token 通常是输出的子集，不能再加到总量中。总量优先使用供应商 total_tokens，否则仅在输入、输出都已知时计算。缺失用量保留 NULL；不以 0 代表未知消耗。图片编辑按图片单独计量，不强行换算 Token。

## 调试日志

CloudBase 函数日志中可按以下事件和 operation_id 搜索：

- `[model_call_started]`：已开始的调用；如果函数进程意外终止，可能只有此事件。
- `[model_call_finished]`：每次调用的结果、已知用量和耗时。
- `[agent_tool]`：工具名称、耗时、是否通过验证，不记录参数和工具输出。
- `[model_operation]`：整次操作的调用数、已知输入/输出、未知用量调用数。
- `[model_usage_not_persisted]`：未配置写入 Key 或数据库写入失败。请检查新 SQL、Key 和 schema 缓存。

不会记录聊天原文、衣物备注、图片或 Base64、签名图片 URL、登录凭证、模型密钥和供应商原始错误内容。成功搭配响应携带 requestId，客户端保存在该条历史回复里，可与 operation_id 对应。

日志写库是独立的尽力写入，最多等待 3 秒；写入失败不替换原本成功的搭配/修图结果，结构化云日志仍保留。写入以调用 ID 去重。此记录用于调试和用量分析，不是账单的唯一依据：网络超时、客户端关闭或进程被杀时，供应商可能已计费但未返回 usage。不要把“未收到用量”当成免费，也不能据此宣称取消必然免计费。

## 在管理员 SQL 控制台查询

普通 App 用户、匿名角色不能写入或读取日志；三个管理 RPC 仅向 service_role 授权。后续如做运营后台，也必须通过服务端管理员鉴权，不能给客户端 service_role Key。

最近七天按日、功能、供应商、模型汇总：

```sql
SELECT public.closet_model_usage_report(
  now() - interval '7 days', now(),
  ARRAY['day','feature','provider','model']
);
```

查看某位用户，按会话和操作汇总：

```sql
SELECT public.closet_model_usage_report(
  now() - interval '7 days', now(),
  ARRAY['session','operation'],
  '替换为该用户ID'
);
```

查看失败和视觉复核开销：

```sql
SELECT public.closet_model_usage_report(
  now() - interval '7 days', now(),
  ARRAY['feature','stage','status','outcome']
);
```

排查具体请求每一轮：

```sql
SELECT id, operation_id, session_id, feature, stage, provider, model,
       sequence, status, operation_status, http_status, error_code,
       input_tokens, output_tokens, cached_input_tokens, reasoning_tokens,
       total_tokens, input_images, output_images, duration_ms, provider_request_id
FROM public.closet_model_usage
WHERE operation_id = '替换为请求UUID'::uuid
ORDER BY sequence;
```

可组合维度：day / week / month / user / session / operation / job / feature / stage / provider / model / status / outcome。时间分桶采用 Asia/Shanghai，统计区间为左闭右开，单次查询最多 93 天、最多 8 个维度；超过 1000 个分组会给出 truncated 提示，应缩小查询范围。不同分组的 operations 是组内去重，不应跨 stage 再相加当成全局独立操作数。

known_* 为已知消耗，unknown_usage_calls 以及 unknown_token_usage_calls / unknown_image_usage_calls 单独提示缺失。图片型调用缺少 Token 不算未知 Token 调用；只有未确认图片输出数量时计为未知图片调用。avg_call_ms 是单次模型调用平均耗时，不是用户请求端到端时长。

第一版不包含运营后台页面或固定价格换算，避免模型价格变化后历史费用被错误重算。

建议保留最近 90 天明细，管理员可定期执行（不会自动删除旧日志）：

```sql
SELECT public.closet_model_usage_purge(now() - interval '90 days');
```

删除 Auth 账号会同时删除该账号的数据库日志；云平台日志保留期需在 CloudBase 控制台单独管理。

## 一次多套搭配

- 默认 1 套；输入框上方的套数入口可选择 1、2、3 套或按描述决定。显式选择优先于文字。
- 自动模式理解“给我两套”“三套”“几套／多套”等；不会把“调整第二套”当成要两套。超过 3 套会在请求模型之前提示修改。
- `outfitCount` 是可选请求参数，1～3 的整数。后端把目标数量传给模型，并提供 `propose_outfits` 批量提交工具，共用一次检索结果；原有单套工具仍保留兼容。
- 每套验证真实已检索单品、穿着状态、主下装冲突、指定保留单品和拒绝组合。相同单品组合不重复返回；整批提交中任意方案无效时整批回滚，让模型纠正。
- 确实没有足够不同组合时返回有效的部分并说明，不编造或重复凑数。
- 多套卡片显示方案序号，每张有独立 ID，独立保存、不采用、评价和调整；调整/拒绝某张后默认只请求一套，其他历史卡片状态保留。
- 部分请求生成多套不保证消耗与单套相同；新日志可按 operation_id 检查实际调用轮数和总用量。

本次不增加对话意图卡控，不改变翻翻品牌/语气设定。
