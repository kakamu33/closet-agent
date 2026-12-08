# 衣物图片识别：部署与验收

本功能与搭配 Agent 并列，源码在 backend/src/recognition。客户端本地保存草稿，云端持久队列只保存图片引用、请求字段和结果，不保存用户 access token 或图片 Base64。用户确认前不写正式衣物/分类。

## 1. 数据库

在现有 CloudBase PG 环境执行 [007_recognition_tasks.sql](../database/migrations/007_recognition_tasks.sql)，在已部署003的基础上追加，无需重跑旧迁移。识别属性的正式云端同步仍依赖既有005（details_json）迁移，007不替代它。迁移创建私有任务表及两个 RPC：

- closet_recognition_tasks：用户 JWT 只能查询/取消自己的任务。
- closet_recognition_admin：只向 service_role 授权，用于入队、领取、租约确认及完成。客户端不能直接创建计费任务或调用工作接口。

## 2. 生成与上传函数

仓库根执行 `npm --prefix backend run package`，分别上传：

- build/wardrobeRecognition.zip → 普通事件函数 wardrobeRecognition
- build/wardrobeRecognitionWorker.zip → 普通事件函数 wardrobeRecognitionWorker
- build/wardrobeAgent.zip → 现有搭配函数（可读取新增视觉属性）

入口均为 index.main，Node.js20+，识别两函数执行超时120秒、内存256MB起。当前无第三方 npm 运行时依赖。不要直接上传旧兼容源码目录。

识别两个函数均配置下列环境变量：

| 变量 | 值/来源 |
| --- | --- |
| CLOUDBASE_ENV_ID | 与App相同环境 |
| RECOGNITION_SERVICE_KEY | 该环境 **service_role** API Key，仅服务端；不是模型Key，不是publishable/anon Key |
| RECOGNITION_MEDIA_BUCKET | 当前私有图片桶，例如closet-private |
| VISION_LLM_PROVIDER | openai、deepseek、seed、qwen，见 [模型切换](model-providers.md) |
| VISION_LLM_MODEL | DeepSeek图片识别用deepseek-flash |
| VISION_LLM_API_KEY | 你自己的视觉模型Key |
| VISION_LLM_BASE_URL | 可选，视觉服务基础地址；不填则按来源选择默认地址 |
| AGENT_ALLOWED_USERNAMES | 复用现有Agent测试用户名白名单，逗号分隔 |

未指定 VISION_LLM_PROVIDER 时才允许回退现有 LLM_*；显式指定视觉来源后，模型名和密钥也必须填写，不跨服务商借用配置。建议显式配置视觉模型，避免搭配模型更换后影响识别。DeepSeek的deepseek-v4-pro在此适配中不作为视觉模型使用。所有Key都不能放到Flutter .env或代码仓库。

## 3. 定时工作函数（保证关闭App后仍继续）

为 **wardrobeRecognitionWorker** 配置一个强随机的、符合触发器名称规则的触发器名称，例如字母前缀加32字节随机十六进制串的截断值，总长度不超过60字符。可本地执行：

```sh
node -e "console.log('recog_' + require('crypto').randomBytes(24).toString('hex'))"
```

将生成的完整名称同时填入该函数环境变量 `RECOGNITION_WORKER_SECRET`。触发器配置示意（占位符请换成生成值，勿提交真实值）：

```json
{"triggers":[{"name":"替换为生成的随机名称","type":"timer","config":"*/15 * * * * * *"}]}
```

工作入口要求事件中的TriggerName与服务端秘密一致；不依赖客户端可伪造的Type=Timer。也支持管理员控制台测试事件 `{"secret":"同一随机值"}`。不要在日志、截图或公开文档泄漏这个随机名称。无需给App增加此秘密或开放匿名HTTP触发器。

定时器每15秒唤醒，前台另有经过登录和白名单校验的run动作优先领取当前用户任务，因此前台无需等待定时器。没有配置定时器时，前台仍可处理，但关闭App后任务不能及时开始。标准定时事件的TriggerName字段须在当前环境的触发日志中确认；如使用其他调度器，应安全传递secret。

## 4. 客户端行为

- 上传照片后自动入队，生成最长边1024像素的PNG识别副本，原图不变。每件衣物一任务，最多取前3张图片；现在一张照片仍对应一件衣物。
- 云端全局最多2件运行，前台轮询每3秒，任务创建请求ID固定，丢失创建响应后重试复用原任务ID，避免重复计费；确认服务端失败后才创建新任务。
- 仅高置信度、仍为空、未被用户改动的属性自动填写；明确清空也被保护。中低置信度暂不自动采用，不额外阻塞录入。
- 名称、颜色及视觉类型/版型/图案/袖长/衣长/风格可补充；不猜尺码、实际材质、品牌、价格、保暖程度。额外视觉属性可在草稿中点击修改。
- 分类只匹配提供的现有/本地草稿分类，不自动创建分类。二级建议附带父级，正式发布仍等待确认录入。
- 用户可先录入已有名称的部分草稿；本地先停止接受识别结果，后台尽力取消。已经开始的模型请求可能产生费用，但结果不会写回已录入/删除/换图的草稿。
- 单品结果即使页面关闭也保存在任务状态里，回来后按最新草稿字段安全合并。批量结果后台合并到未提交草稿。完成时显示站内5秒提示；不包含iOS系统推送。
- 尚未上传的任务需App运行时继续上传，已入队任务由定时函数处理。重新打开恢复查询；不保证卸载后恢复本地草稿。
- 网络/模型失败保留草稿，界面可手动重试。租约过期不自动再次计费，需用户重试；队列等待超过1天失败，云端终态结果保留7天。

## 5. 注销清理

同时更新 deleteAccount 云函数，源代码已加入任务表的可选清理。即使用户账号在模型执行时被注销，完成回调也不能恢复任务/衣物。既有环境若尚无007，注销兼容旧表结构。

## 6. 验收

1. 新增带图片的草稿，确认先暂存、后显示识别状态；检查名字和颜色自动填入。
2. 识别中手填/清空名称和颜色，结果返回后必须保留用户值。
3. 批量只确认其中几件，其余仍在草稿，返回/重启后可继续。
4. 在识别中正式录入、删除、换图，旧任务不得再修改数据。
5. App关闭后查看云函数/任务表状态；重新打开后结果可恢复。
6. 账号B不能查询/取消A的任务；白名单外不能创建或主动运行识别。
7. 检查日志只有用量/耗时，不含照片链接、Token、API Key或原始用户内容。

本地自动测试使用模拟模型和HTTP，不产生真实模型费用。代码和打包完成不代表已部署到你的云环境，仍需上述配置与真实图片验收。

参考：[CloudBase定时触发器](https://docs.cloudbase.net/cloud-function/timer-trigger)、[PG存储认证与service_role](https://docs.cloudbase.net/en/http-api/storage-pg/pg-storage-api)、[DeepSeek图片输入](https://api-docs.deepseek.com/guides/vision/)。
