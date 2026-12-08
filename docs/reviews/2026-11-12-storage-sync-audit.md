# 本地与云端存储审查（2026-11-12）

## 范围与结论

审查账号会话、SQLite / Web localStorage、图片 IndexedDB / 文件缓存、四类同步队列、CloudBase REST 仓库及仓库内两份 SQL 迁移。没有读取凭证、连接真实云数据库、调用生产接口或修改业务实现。

当前具备账号分区、持久化待同步队列和单实例写入串行化，但不能据此认为账号切换和多端并发已经安全。8 个复现用例成立，其中账号切换串写、删除复活、更新丢失和旧数据迁移丢失应优先修复。

重要限制：云端完整原始 DDL 不在仓库中，无法确认线上实际启用的 RLS、约束、触发器和存储桶配置。关于云端最终结果的复现使用与客户端请求一致的 upsert/delete 模型，不等同于实际 CloudBase 联调。

## 1. [P1] A 账号的未完成操作可能落入 B 账号队列

位置：`lib/core/sync/synced_controller.dart:12,38`；`lib/features/wardrobe/application/wardrobe_controllers.dart:21`；`lib/features/outfits/application/outfit_controllers.dart:25`。

真实控制器先 `await future`，再 `commit`；共享基类的 `collection` 在依赖重建时会变成新账号的 collection。旧方法的续体并未绑定最初账号/collection。`_generation` 只保护结果发布，而且在 commit 开始时才递增，不能阻止写入选错队列。

复现：阻塞 A 初始化 → 发起 A 保存 → 切换 B 并完成 B 初始化 → 释放 A。A 内容进入 B 的 applyLocal。用例使用真实 SyncedController / Riverpod 重建机制和与真实控制器一致的 save 包装。

影响：已确认本地串写；若是尚未上云的新增记录，B 的上传链路将使用 B 身份和 ownerId，可能把 A 的内容创建到 B 名下。若主键已被 A 占用，正确的云端 RLS 可能拒绝该写入，但这不能保护本地串写，也不能保护尚不存在的主键。

修复：所有入口在第一次 await 前捕获不可变的账号会话标识和 source；await 后检查仍为同一会话；只允许向捕获的 source 提交。不要在旧续体中重新选择当前账号的 collection。新增、修改、删除、标签操作均需覆盖。

## 2. [P1] 物理删除 + 无条件 upsert 导致删除复活

位置：`lib/features/wardrobe/data/cloudbase_wardrobe_repository.dart:83,86,95`；`lib/features/outfits/data/cloudbase_outfit_repository.dart:88,91,100`。

读取筛选 deleted_at，但删除实际发送 DELETE；保存则 merge-duplicates，且显式写 deleted_at:null。客户端没有区分新增与基于旧版本的更新。

复现：B 离线编辑记录 → A 删除并同步 → B 重连上传旧编辑 → 记录重新出现。标签也使用 upsert/delete，需一并考虑。

修复：服务端保留删除墓碑与版本号；新增和更新有不同契约；旧版本更新不可隐式新建或恢复已删除记录。单纯把 DELETE 改成软删除仍不够，因为现有保存会把 deleted_at 清空。

## 3. [P1] 多端不同字段的修改会互相覆盖

位置：两份云仓库的 saveItem/saveOutfit，以及 `lib/core/sync/sync_collection.dart:114`。

每次上传完整实体，updated_at 只是客户端字段，没有预期版本条件、冲突响应或合并。

复现：A 离线改备注，B 改名称并上传，A 重连后提交仍带旧名称的整条记录；B 的新名称丢失。不是只有“同时改同一个字段”才冲突。

修复：服务端 CAS / expected_version；冲突时保留本地版本并提示或合并；必要时保存字段级变更。比较客户端时间戳不能可靠解决设备时钟偏差。

## 4. [P1] 同账号多个标签页可覆盖待同步队列

位置：`lib/core/sync/sync_collection.dart:81,83`；`lib/core/database/app_database_web.dart:21,29`；`lib/core/database/browser_storage.dart:6`。

SerialExecutor 仅约束一个 Dart 实例。每个标签页各自读整个 pending 数组、追加、再写回共享 localStorage，缺少跨标签页事务或锁。

复现：两个独立 collection 使用同一个 journal，同时读取空队列，各追加一条；最终只剩一条 pending。用例对两个读取点加屏障，确定性模拟跨客户端调度，不依赖偶然时序。

影响：离线操作可能仅暂存在物化缓存，未进入队列；随后云端快照可能覆盖这条本地操作。

修复：Web 使用 IndexedDB 事务按 mutationId 逐条追加/确认；加入跨标签页同步协调与会话变更通知。只在当前对象加互斥锁不够。

## 5. [P1] 旧缓存迁移后未入队，第一次同步可清空迁入数据

位置：`lib/core/database/app_database_native.dart:62,86`；`lib/core/database/app_database_web.dart:45`；`lib/core/sync/sync_collection.dart:140,145`。

迁移复制业务数据，但没有为本地独有记录建立上传意图，也没有导入旧 pending。同步只上传 pending，之后以远端全量快照替换本地。

复现（真实临时 SQLite）：旧库有一条本地独有单品 → 迁入 A → 远端空列表 → synchronize 后本地单品消失，上传次数为零。

额外入口问题：`auth_controller.dart:18` 在无会话时仍以 signed-out 为 owner 执行迁移，可能先把旧数据认领到 signed-out 分区；随后 login 不调用迁移，真实账号看不到这些数据。

修复：迁移应有明确的归属确认与可重试状态机；业务数据和恢复队列一起迁移/重建。首次远端快照覆盖前，必须处理或备份未上云的迁入数据。

## 6. [P2] 分页读取不是一致快照，可能误删本地完整记录

位置：`lib/core/cloudbase/cloudbase_client.dart:145,152,157`；仓库查询按 updated_at 排序；`lib/core/sync/sync_collection.dart:145`。

使用 offset 在不断变化的数据集上翻页。另一个设备在读页间删除、创建或修改排序字段，会导致重复和遗漏；收集出的列表随后被当作完整快照覆盖本地。

复现：第一页返回 a,b；另端删除 a 后剩 b,c；第二页 offset=2 返回空，c 被漏读。无需 c 自身发生变化。

修复：服务端快照/有界变更序列更可靠；使用稳定游标、删除事件与同步水位线。仅去重无法找回漏项；仅换 keyset 而仍按可变 updated_at 翻页，也需要处理一致性边界。

## 7. [P2] 跨集合引用清理可被待同步命令重放撤销

位置：`lib/core/database/app_database_native.dart:474`；`lib/core/sync/sync_collection.dart:71,85`；`lib/core/sync/sync_providers.dart:128,136`；SQL 001 删除清理触发器。

删除单品会清理本地搭配中的 item_id，但 outfits 队列里仍保存旧的完整搭配。之后 load / mutate 重放 pending 时会恢复旧引用。标签与单品/搭配之间也存在同类风险。

复现（真实临时 SQLite）：搭配待同步并引用 item → deleteItem 将引用置空 → outfits.load 重放 → item_id 恢复，而单品仍不存在。

服务端删除触发器只清理删除发生时已有的引用，不能自动保证之后的 JSON upsert 不再写入失效引用。仓库缺少完整线上约束，需联调确认服务器是否另有写入校验。

修复：清理物化数据时同时规范化受影响的 pending；服务器校验 JSON 引用属于本人且仍存在。先明确保留历史快照与失效链接的产品语义。

## 8. [P2] 单条失败记录阻塞同集合内所有后续操作

位置：`lib/core/sync/sync_collection.dart:112,125`；`lib/core/sync/sync_providers.dart:105`；`lib/core/media/cloud_media_store.dart:29`。

同集合严格 FIFO；只有后续同实体操作能 supersede 失败命令。图片上传失败、永久校验错误会阻断后面其他实体的保存与删除。

复现：第一条带照片保存持续失败，第二条删除其他单品；同步后删除仍未发到远端，两条都滞留。用户可能看到本地已删，但其他设备仍存在。

修复：按实体/依赖排序，隔离永久失败记录；支持查看、修正/取消失败任务，区分暂时网络错误与永久拒绝。不可简单跳过父实体创建后直接提交依赖它的子记录。

## 已有保护与尚待真实环境验收

已有：按账号分库/分 key；云请求携带 token，sessionFor 在发起请求前核对身份；单实例队列和 mutationId 确认；请求超时恢复；内容寻址媒体上传；缓存 storage 引用时核对 owner；SQL 提供 restrictive owner RLS；注销业务数据使用单条事务 SQL。

这些保护不等于已验证线上部署。应在专用测试环境核对 pg_policies、权限角色、存储桶私有设置，做 A/B/匿名账号 CRUD 与图片访问矩阵，随后做双设备并发和请求丢失重试测试。

已知生命周期缺口：注销账号仅清业务/认证和当前分区元数据，没有媒体物理清理；Web IndexedDB / 原生文件和云对象可能残留。普通删除也没有引用计数与垃圾回收。不要直接删除共享照片，需考虑搭配快照、头像、白板、pending 的引用。

个人资料和白板本来就没有云同步，不属于当前同步失败；若产品承诺全数据多端一致，需要另立同步模型。

## 验证记录

- 原有 `flutter test --no-pub test/core`：27 项通过。
- 原有 `node --test test/cloudfunctions/functions.test.cjs`：5 项通过。
- 审查复现脚本：8 项复现成立。断言描述的是当前缺陷行为，**通过表示问题可复现，不是修复回归通过**。
- 复现脚本保存在 `docs/reviews/storage_sync_reproduction_test.dart.txt`，独立于常规 test 目录，避免将错误行为写成正常产品契约。
- 原始复现脚本按审查时版本归档；修复后以 `test/core/storage_sync_regression_test.dart` 的防回归断言为准。

## 推荐修复顺序

1. 先封闭账号会话边界与跨标签页持久化并发；保护现有离线队列，避免直接清缓存。
2. 设计服务端版本控制、新增/更新区分和删除墓碑，联动迁移旧队列格式。
3. 修正旧数据迁移、跨集合引用及失败任务恢复。
4. 改造快照/增量同步一致性，补真实云端隔离和并发验收。
5. 补媒体清理、导出备份和本机资料/白板的同步能力。
