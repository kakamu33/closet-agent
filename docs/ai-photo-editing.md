# AI 修图部署与行为

客户端单品录入与批量录入的「AI 修图」使用独立云函数 `wardrobePhotoEdit`。它不复用 DeepSeek 文字模型、视觉识别密钥或 Poof 密钥。

## 部署

运行 `cd backend && npm run package`，上传 `build/wardrobePhotoEdit.zip`，选择普通云函数、Node.js 20+，入口 `index.main`，执行超时设为 120 秒，内存建议 512MB。调用方式与现有 wardrobeAgent 一致，无需创建 SQL 表或定时器。

环境变量：

| 名称 | 内容 |
| --- | --- |
| CLOUDBASE_ENV_ID | 与现有云函数相同的环境 ID |
| AGENT_ALLOWED_USERNAMES | 有权使用修图的登录用户名，逗号分隔 |
| IMAGE_EDIT_PROVIDER | openai（默认）、seed、qwen；DeepSeek 不提供图片编辑输出 |
| IMAGE_EDIT_API_KEY | 图片编辑服务的服务端密钥 |
| IMAGE_EDIT_MODEL | 该来源支持的图片编辑模型 ID；千问使用 qwen-image-3.0 / qwen-image-3.0-pro，Seed 使用 Seedream；不能填文字聊天模型 |
| IMAGE_EDIT_BASE_URL | 可选，不填按 IMAGE_EDIT_PROVIDER 选默认地址；填 HTTPS API 根地址，包含版本路径，不含具体接口路径 |

OpenAI 使用 multipart `/images/edits`；Seed / 千问使用 JSON `/images/generations`，传入源图片 Data URL，返回 `data[0].b64_json`。来源切换、基础地址和能力限制见 [模型来源切换](model-providers.md)。不要把密钥配置到 Flutter 或提交仓库。

协议依据：[官方图片编辑接口](https://developers.openai.com/api/reference/resources/images/methods/edit)。未在本地进行付费模型实测，实际效果和响应速度需部署配置后用真实照片验证。

## 用户流程

- 单品录入：点选一张缩略图，在下方工具栏点击「AI 修图」，只处理当前选中的照片。
- 批量录入：勾选单品，点击「AI 修图」，依次处理每件的封面图。
- 输入示例：“这件实物是天蓝色，请校正拍摄偏色，保留纹理和印花。”
- 可关闭任务面板继续操作，通过合并后的「图片任务」入口返回。结果显示原图和修图结果，支持使用、重新调整、放弃。
- 修图只替换照片，不改名称、颜色和其他属性。接受后的照片随正常录入流程同步，原图保留。

## 持久化与边界

- 任务和预览保存在当前账号、本机数据库；尚未接受的预览不跨设备同步。
- App 内离开页面不会终止队列；iOS 切后台可能挂起网络与 Dart 执行，不能保证持续运行。重新启动后未完成任务变为暂停，用户手动重试。
- 暂停/取消不再启动后续图片，并忽略及清理晚到结果；服务端已提交给模型的请求不保证能取消，也不保证免计费。取消后立即重试有可能再次产生供应商费用。
- 强制结束 App 时未返回的请求不自动重发；避免在用户不知情时重复扣费。
- 重新调整从原始任务输入照片开始，不反复叠加已生成图像的偏差。
- 草稿已录入、已删除或原照片被替换时，不覆盖现有内容；请放弃旧预览。
- 最多保留 100 个任务；串行请求降低并发压力。白名单不代表供应商无费用或无限并发。
