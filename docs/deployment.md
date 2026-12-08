# 云端部署与验收

> 当前客户端采用版本化同步协议。新增部署必须阅读 [存储与同步升级说明](storage-sync-upgrade.md)，在 001、002 后执行 003，并配套升级客户端与 deleteAccount。旧版直接写入接口会被关闭。

本次代码修改未连接或修改生产环境。按以下顺序在测试环境部署后再发布客户端。

1. 备份现有 CloudBase PostgreSQL schema/数据，导出现有 RLS 和约束。仓库没有原始完整建表
   DDL，本次迁移以现有 `wardrobe_items / wardrobe_tags / outfits / outfit_tags / user_profiles`
   为前提；不能把它当成新环境完整初始化脚本。
2. 创建 PG 模式私有 Bucket `closet-private`，设置图片 MIME、大小限制及应用域名 CORS。
   在 `.env` 配置 `CLOUDBASE_MEDIA_BUCKET=closet-private`。不要把 Bucket 设为 public。
3. 依次执行 `database/migrations/001_sync_integrity.sql`、`002_owner_policies.sql`。
   001 提供标签事务排序和删除引用清理；002 在已有策略之外增加所有者限制。
   如果现有业务还有团队共享策略，这些私有衣橱限制会收紧访问，应先确认产品范围。
4. 部署 `cloudfunctions/removeBackground`，使用 Node.js 20+，配置 `TCB_ENV` 和新的
   `POOF_BG_API_KEY`，设置足够覆盖上游超时的函数超时及接口限流。旧 Key 曾出现在客户端
   源码中，应在 Poof 控制台轮换，避免继续使用已暴露的值。
5. 更新 `cloudfunctions/deleteAccount`，安装其 package.json 依赖，确认运行角色可以执行
   单条 PostgreSQL DO 语句及删除所需业务表；不要开放客户端直接调用管理 SQL。
6. 完成以下联调后再发布客户端。未部署 RPC 时标签排序会保留在本机并显示待同步，
   未配置存储时有照片的记录会保留在本机，不会上传无效路径。

## 必须完成的真实环境验收

- 两个测试账号分别执行 SELECT/INSERT/UPDATE/DELETE；A 不能读取或改动 B 的业务行和图片。
  匿名请求不能访问私有业务表和 Bucket，伪造 user_id / 对象路径必须失败。
- 上传图片，检查业务表只含 storage 引用；在另一台设备登录能看到照片；签名失效后能重新获取。
- 断网新增、修改、删除后重启；恢复联网后队列被确认，重复请求不产生重复记录。
- 标签排序中途模拟失败：整个事务回滚。删除标签/衣物后，关联 JSON 不再保留已删除引用。
- 模拟注销事务中某表删除失败：所有业务数据和账号仍然存在，客户端仍能重试。
- 注销成功后验证认证平台的 access token、refresh token、身份关联均不可继续使用。
  对象存储物理删除任务与本地媒体清理尚未实现，发布前需明确留存策略并补齐这部分。
- 配置 Poof 调用限流和预算；验证无效 token 不产生上游请求，日志不包含请求体和 token。

## 查询当前策略

```sql
SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
FROM pg_policies
WHERE schemaname IN ('public', 'storage')
ORDER BY schemaname, tablename, policyname;
```

## 接口依据

- [CloudBase PG 上传对象](https://docs.cloudbase.net/http-api/storage-pg/创建-上传对象)
- [CloudBase PG 签名下载](https://docs.cloudbase.net/http-api/storage-pg/获取预签名下载链接)
- [CloudBase 私有存储 RLS](https://docs.cloudbase.net/en/storage/pg/rls-patterns)

本地测试模拟了 HTTP 和管理 SDK；它们不能证明真实环境的 RLS、存储配置或事务网关权限。


## 个人资料同步

已部署001～003的环境，新增执行 [004_profile_sync.sql](../database/migrations/004_profile_sync.sql)。昵称、签名及头像改为版本化同步；见 [个人资料升级说明](profile-sync-upgrade.md)。云函数无需更新。
