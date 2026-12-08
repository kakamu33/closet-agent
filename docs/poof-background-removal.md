# Poof 抠图云函数配置

`FUNCTIONS_NOT_FOUND / FunctionName parameter could not be found` 表示 CloudBase 网关未找到目标函数，尚未调用到 Poof，不能据此判断 Key 过期。

## 部署
1. 在 **App 使用的同一个 CloudBase 环境**创建「普通云函数」（事件型），名字必须为 `removeBackground`，大小写一致。不是 HTTP 云函数，不配置9000端口；也不要把 Poof Key 放到 `wardrobeAgent`。
2. 上传 `build/removeBackground.zip`。ZIP 根目录是 `index.js` 和 `package.json`，入口 `index.main`，运行环境 Node.js 20，内存建议256MB，执行超时60秒。
3. 在函数配置 → 环境变量中添加：

| key | value |
| --- | --- |
| CLOUDBASE_ENV_ID | 与 App 相同的云环境ID（不是环境显示名称） |
| POOF_BG_API_KEY | 你自己的 Poof API Key，填原值，不带引号或 Bearer 前缀 |

4. 保存配置并部署，在App中重新点「移除背景」。已有App调用路径就是 `/v1/functions/removeBackground`，部署正确后即可重试，无需为配置Key重新打包。

函数也兼容平台注入的 `TCB_ENV`，优先采用显式配置的 `CLOUDBASE_ENV_ID`。Poof Key 只在函数运行时读取，通过 x-api-key 请求 https://api.poof.bg/v1/remove。客户端只发送登录凭证和图片。

## 排查
- 未找到函数：检查名字和环境，不是Poof错误。
- 未配置POOF_BG_API_KEY：检查变量属于removeBackground，已保存并部署。
- Poof HTTP401：Key无效；检查是否撤销、复制错误或需要更新。无法仅凭401判定具体原因。
- Poof HTTP402：检查可用额度。
- Poof HTTP403：检查账号状态及Key权限。
- Poof HTTP429：请求频率受限。
- 连接超时：确认函数公网访问和网络；不是Key过期的证明。

本次未连接用户Poof账户，未消耗抠图额度，也未部署到云端。旧Key如曾打包到客户端，应在Poof控制台换新，再仅填入云函数环境变量。

参考：https://docs.cloudbase.net/cloud-function/function-configuration/env 、https://docs.poof.bg/introduction 。
